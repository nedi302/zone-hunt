package com.zonehunt.app.net;

import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import org.eclipse.paho.client.mqttv3.IMqttDeliveryToken;
import org.eclipse.paho.client.mqttv3.MqttCallbackExtended;
import org.eclipse.paho.client.mqttv3.MqttClient;
import org.eclipse.paho.client.mqttv3.MqttConnectOptions;
import org.eclipse.paho.client.mqttv3.MqttException;
import org.eclipse.paho.client.mqttv3.MqttMessage;
import org.eclipse.paho.client.mqttv3.persist.MemoryPersistence;
import org.json.JSONException;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * One-time profile transfer over a public MQTT broker.
 *
 * <p>The source device publishes a retained JSON document under
 * {@code zonenjagd/v1/profile/<code>}. The code is 12 characters long and the
 * document expires after 24 hours. The target device subscribes to the topic,
 * reads the retained document and clears it after the profile has been
 * applied. Nothing is synchronised afterwards: both devices keep their own
 * local progress.</p>
 *
 * <p>This uses the public HiveMQ broker because the game broker (EMQX) does
 * not reliably store retained messages for anonymous clients. The IPv4-only
 * alias {@code mqtt-dashboard.com} is tried first, with
 * {@code broker.hivemq.com} as fallback. The game transport is unaffected.</p>
 */
public final class ProfileTransfer {

    private static final String TAG = "ProfileTransfer";
    // mqtt-dashboard.com is an IPv4-only alias of the HiveMQ public broker.
    // Some Android devices fail to connect to broker.hivemq.com because its
    // DNS answer contains unreachable IPv6 addresses.
    private static final String BROKER_URI = "ssl://mqtt-dashboard.com:8883";
    private static final String BROKER_FALLBACK_URI = "ssl://broker.hivemq.com:8883";
    private static final String TOPIC_ROOT = "zonenjagd/v1/profile/";
    private static final String ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    private static final int CODE_LENGTH = 12;
    private static final long TTL_MS = 24L * 60L * 60L * 1000L;
    private static final long FETCH_TIMEOUT_MS = 9_000L;
    private static final int QOS = 1;

    public static final int ERROR_CODE = 1;
    public static final int ERROR_NOT_FOUND = 2;
    public static final int ERROR_EXPIRED = 3;
    public static final int ERROR_INVALID = 4;
    public static final int ERROR_NETWORK = 5;

    private static final SecureRandom RANDOM = new SecureRandom();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final ExecutorService EXECUTOR = Executors.newSingleThreadExecutor(r -> {
        Thread thread = new Thread(r, "profile-transfer");
        thread.setDaemon(true);
        return thread;
    });

    public interface CreateCallback {
        void onCreated(String code, long expiresAt);

        void onError(int error);
    }

    public interface FetchCallback {
        void onFetched(Profile profile);

        void onError(int error);
    }

    public static final class Profile {
        public final String name;
        public final double distanceMeters;
        public final long expiresAt;

        Profile(String name, double distanceMeters, long expiresAt) {
            this.name = name;
            this.distanceMeters = distanceMeters;
            this.expiresAt = expiresAt;
        }
    }

    private ProfileTransfer() {
    }

    public static String generateCode() {
        StringBuilder builder = new StringBuilder(CODE_LENGTH);
        for (int i = 0; i < CODE_LENGTH; i++) {
            builder.append(ALPHABET.charAt(RANDOM.nextInt(ALPHABET.length())));
        }
        return builder.toString();
    }

    /**
     * Accepts pasted codes with spaces, dashes or lower-case letters.
     */
    public static String normalizeCode(String raw) {
        if (raw == null) {
            return "";
        }
        return raw.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "");
    }

    public static void create(String playerName, double distanceMeters, CreateCallback callback) {
        String name = playerName == null ? "" : playerName.trim();
        if (name.isEmpty()) {
            MAIN.post(() -> callback.onError(ERROR_INVALID));
            return;
        }
        final String code = generateCode();
        final long createdAt = System.currentTimeMillis();
        final long expiresAt = createdAt + TTL_MS;
        final double distance = sanitizeDistance(distanceMeters);

        EXECUTOR.execute(() -> {
            MqttClient client = null;
            try {
                JSONObject json = new JSONObject();
                json.put("v", 1);
                json.put("name", name);
                json.put("distance_m", distance);
                json.put("created_at", createdAt);
                json.put("expires_at", expiresAt);

                byte[] payload = json.toString().getBytes(StandardCharsets.UTF_8);
                client = connect();
                MqttMessage message = new MqttMessage(payload);
                message.setQos(QOS);
                message.setRetained(true);
                client.publish(TOPIC_ROOT + code, message);

                MAIN.post(() -> callback.onCreated(code, expiresAt));
            } catch (JSONException e) {
                Log.w(TAG, "Invalid profile data", e);
                MAIN.post(() -> callback.onError(ERROR_INVALID));
            } catch (Exception e) {
                Log.w(TAG, "Could not publish profile", e);
                MAIN.post(() -> callback.onError(ERROR_NETWORK));
            } finally {
                disconnectQuietly(client);
            }
        });
    }

    public static void fetch(String rawCode, FetchCallback callback) {
        final String code = normalizeCode(rawCode);
        if (code.length() != CODE_LENGTH) {
            MAIN.post(() -> callback.onError(ERROR_CODE));
            return;
        }

        EXECUTOR.execute(() -> {
            MqttClient client = null;
            try {
                client = connect();
                CountDownLatch latch = new CountDownLatch(1);
                AtomicReference<byte[]> received = new AtomicReference<>();

                client.setCallback(new MqttCallbackExtended() {
                    @Override
                    public void connectComplete(boolean reconnect, String serverURI) {
                    }

                    @Override
                    public void connectionLost(Throwable cause) {
                    }

                    @Override
                    public void messageArrived(String topic, MqttMessage message) {
                        byte[] payload = message.getPayload();
                        received.set(payload == null ? new byte[0] : payload.clone());
                        latch.countDown();
                    }

                    @Override
                    public void deliveryComplete(IMqttDeliveryToken token) {
                    }
                });

                client.subscribe(TOPIC_ROOT + code, QOS);
                if (!latch.await(FETCH_TIMEOUT_MS, TimeUnit.MILLISECONDS)) {
                    MAIN.post(() -> callback.onError(ERROR_NOT_FOUND));
                    return;
                }

                byte[] payload = received.get();
                if (payload == null || payload.length == 0) {
                    MAIN.post(() -> callback.onError(ERROR_NOT_FOUND));
                    return;
                }

                JSONObject json = new JSONObject(new String(payload, StandardCharsets.UTF_8));
                long expiresAt = json.optLong("expires_at", 0L);
                if (expiresAt <= System.currentTimeMillis()) {
                    MAIN.post(() -> callback.onError(ERROR_EXPIRED));
                    return;
                }

                String name = json.optString("name", "").trim();
                double distance = json.optDouble("distance_m", -1);
                if (name.isEmpty() || distance < 0 || !Double.isFinite(distance)) {
                    MAIN.post(() -> callback.onError(ERROR_INVALID));
                    return;
                }

                Profile profile = new Profile(name, distance, expiresAt);
                MAIN.post(() -> callback.onFetched(profile));
            } catch (Exception e) {
                Log.w(TAG, "Could not fetch profile", e);
                MAIN.post(() -> callback.onError(ERROR_NETWORK));
            } finally {
                disconnectQuietly(client);
            }
        });
    }

    /**
     * Clears the retained profile document so the code can only be used once.
     */
    public static void consume(String rawCode) {
        final String code = normalizeCode(rawCode);
        if (code.length() != CODE_LENGTH) {
            return;
        }
        EXECUTOR.execute(() -> {
            MqttClient client = null;
            try {
                client = connect();
                MqttMessage message = new MqttMessage(new byte[0]);
                message.setQos(QOS);
                message.setRetained(true);
                client.publish(TOPIC_ROOT + code, message);
            } catch (Exception e) {
                Log.w(TAG, "Could not clear profile code", e);
            } finally {
                disconnectQuietly(client);
            }
        });
    }

    private static double sanitizeDistance(double meters) {
        return Double.isFinite(meters) ? Math.max(0, meters) : 0;
    }

    private static MqttClient connect() throws MqttException {
        MqttException last = null;
        for (String uri : new String[]{BROKER_URI, BROKER_FALLBACK_URI}) {
            MqttClient client = null;
            try {
                client = connect(uri);
                return client;
            } catch (MqttException e) {
                last = e;
                Log.w(TAG, "Could not connect to " + uri, e);
                if (client != null) {
                    try {
                        client.close();
                    } catch (Exception ignored) {
                    }
                }
            }
        }
        throw last != null ? last : new MqttException(MqttException.REASON_CODE_CLIENT_EXCEPTION);
    }

    private static MqttClient connect(String uri) throws MqttException {
        String clientId = "zj-profile-" + UUID.randomUUID().toString().replace("-", "").substring(0, 18);
        MqttClient client = new MqttClient(uri, clientId, new MemoryPersistence());
        MqttConnectOptions options = new MqttConnectOptions();
        options.setCleanSession(true);
        options.setAutomaticReconnect(false);
        options.setConnectionTimeout(8);
        options.setKeepAliveInterval(30);
        client.connect(options);
        return client;
    }

    private static void disconnectQuietly(MqttClient client) {
        if (client == null) {
            return;
        }
        try {
            if (client.isConnected()) {
                client.disconnect();
            }
        } catch (Exception ignored) {
        }
        try {
            client.close();
        } catch (Exception ignored) {
        }
    }
}

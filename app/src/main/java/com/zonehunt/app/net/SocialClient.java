package com.zonehunt.app.net;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;

import androidx.core.content.ContextCompat;

import com.zonehunt.app.R;
import com.zonehunt.app.util.Geo;
import com.zonehunt.app.util.NotificationHelper;

import org.eclipse.paho.client.mqttv3.IMqttDeliveryToken;
import org.eclipse.paho.client.mqttv3.MqttCallbackExtended;
import org.eclipse.paho.client.mqttv3.MqttClient;
import org.eclipse.paho.client.mqttv3.MqttConnectOptions;
import org.eclipse.paho.client.mqttv3.MqttMessage;
import org.eclipse.paho.client.mqttv3.persist.MemoryPersistence;
import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Persistent social layer shared with the iOS client. It uses the public HiveMQ
 * broker (retained documents do not survive reliably on the public EMQX broker)
 * under {@code zonenjagd/v1/social/}. The game session client is untouched.
 */
public final class SocialClient {

    public static final int LOOKUP_OK = 0;
    public static final int LOOKUP_INVALID = 1;
    public static final int LOOKUP_NOT_FOUND = 2;
    public static final int LOOKUP_EXPIRED = 3;
    public static final int LOOKUP_NETWORK = 4;
    public static final int LOOKUP_SELF = 5;

    private static final String PREFS = "zonenjagd";
    private static final String PREF_UID = "social_user_id";
    private static final String PREF_CODE = "social_friend_code";
    private static final String PREF_CODE_EXPIRES = "social_friend_code_expires";
    private static final String PREF_NAME = "player_name";
    private static final String PREF_DM_MESSAGES_PREFIX = "social_dm_messages_";
    private static final String PREF_GROUP_MESSAGES_PREFIX = "social_group_messages_";
    private static final String PREF_DELETED_MESSAGE_IDS = "social_deleted_message_ids";
    private static final String ROOT = "zonenjagd/v1/social/";
    private static final String[] BROKER_URIS = {
            "ssl://mqtt-dashboard.com:8883",
            "ssl://broker.hivemq.com:8883"
    };
    private static final int QOS = 1;
    private static final long CODE_TTL_MS = 20L * 60L * 1000L;
    private static final long EVENT_WINDOW_BEFORE_MS = 30L * 60L * 1000L;
    private static final long EVENT_DELETE_AFTER_MS = 15L * 60L * 1000L;
    private static final long LOOKUP_TIMEOUT_MS = 4500L;
    private static final String CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    private static final int CODE_LENGTH = 8;
    private static final SecureRandom RANDOM = new SecureRandom();

    public interface LookupCallback {
        void onResult(int error, String name);
    }

    public static final class Friend {
        public final String uid;
        public final String name;

        Friend(String uid, String name) {
            this.uid = uid;
            this.name = name == null || name.isEmpty() ? "Player" : name;
        }
    }

    public static final class FriendRequest {
        public final String uid;
        public final String name;
        public final long ts;

        FriendRequest(String uid, String name, long ts) {
            this.uid = uid;
            this.name = name == null || name.isEmpty() ? "Player" : name;
            this.ts = ts;
        }
    }

    public static final class GroupMember {
        public final String uid;
        public final String name;

        GroupMember(String uid, String name) {
            this.uid = uid;
            this.name = name == null || name.isEmpty() ? "Player" : name;
        }
    }

    public static final class SocialGroup {
        public final String gid;
        public final String name;
        public final String ownerUid;
        public final List<GroupMember> members;

        SocialGroup(String gid, String name, String ownerUid, List<GroupMember> members) {
            this.gid = gid;
            this.name = name;
            this.ownerUid = ownerUid;
            this.members = Collections.unmodifiableList(new ArrayList<>(members));
        }
    }

    public static final class GroupEvent {
        public final String id;
        public final String gid;
        public final String title;
        public final long startsAt;
        public final double lat;
        public final double lng;
        public final int radiusMeters;
        public final String createdBy;
        public final String createdByName;

        GroupEvent(String id, String gid, String title, long startsAt, double lat, double lng,
                   int radiusMeters, String createdBy, String createdByName) {
            this.id = id;
            this.gid = gid;
            this.title = title;
            this.startsAt = startsAt;
            this.lat = lat;
            this.lng = lng;
            this.radiusMeters = radiusMeters;
            this.createdBy = createdBy;
            this.createdByName = createdByName;
        }
    }

    public static final class Rsvp {
        public final String uid;
        public final String name;
        public final boolean attending;
        public final long ts;

        Rsvp(String uid, String name, boolean attending, long ts) {
            this.uid = uid;
            this.name = name == null || name.isEmpty() ? "Player" : name;
            this.attending = attending;
            this.ts = ts;
        }
    }

    public static final class DirectMessage {
        public final String id;
        public final String threadId;
        public final String fromUid;
        public final String fromName;
        public final String toUid;
        public final String text;
        public final long ts;

        DirectMessage(String id, String threadId, String fromUid, String fromName,
                      String toUid, String text, long ts) {
            this.id = id;
            this.threadId = threadId;
            this.fromUid = fromUid;
            this.fromName = fromName;
            this.toUid = toUid;
            this.text = text;
            this.ts = ts;
        }
    }

    public static final class GroupMessage {
        public final String id;
        public final String gid;
        public final String fromUid;
        public final String fromName;
        public final String text;
        public final long ts;

        GroupMessage(String id, String gid, String fromUid, String fromName,
                     String text, long ts) {
            this.id = id;
            this.gid = gid;
            this.fromUid = fromUid;
            this.fromName = fromName;
            this.text = text;
            this.ts = ts;
        }
    }

    private static final class Checkin {
        final String uid;
        final String name;
        final long ts;

        Checkin(String uid, String name, long ts) {
            this.uid = uid;
            this.name = name;
            this.ts = ts;
        }
    }

    private static final class PendingLookup {
        final String code;
        final LookupCallback callback;

        PendingLookup(String code, LookupCallback callback) {
            this.code = code;
            this.callback = callback;
        }
    }

    private final Context appContext;
    private final SharedPreferences prefs;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor(r -> {
        Thread thread = new Thread(r, "social-mqtt");
        thread.setDaemon(true);
        return thread;
    });
    private final CopyOnWriteArrayList<Runnable> listeners = new CopyOnWriteArrayList<>();
    private final AtomicBoolean connecting = new AtomicBoolean(false);
    private final Object lookupLock = new Object();

    private volatile boolean connected;
    private volatile boolean started;
    private volatile MqttClient mqtt;
    private int uriIndex;
    private String myUid;
    private boolean codeExpired;

    private final Map<String, FriendRequest> requests = new HashMap<>();
    private final Map<String, Friend> friends = new HashMap<>();
    private final Set<String> myGroupIds = new HashSet<>();
    private final Map<String, SocialGroup> groupDocs = new HashMap<>();
    private final Map<String, GroupEvent> allEvents = new HashMap<>();
    private final Set<String> knownEventIds = new HashSet<>();
    private final Map<String, Map<String, Rsvp>> rsvps = new HashMap<>();
    private final Map<String, Map<String, Checkin>> checkins = new HashMap<>();
    private final Map<String, List<DirectMessage>> dmMessages = new HashMap<>();
    private final Map<String, List<GroupMessage>> groupMessages = new HashMap<>();
    private final Set<String> seenMessageIds = new HashSet<>();
    private final Set<String> deletedMessageIds = new HashSet<>();
    private final Set<String> eventWindowNotified = new HashSet<>();
    private final Set<String> notifiedCheckins = new HashSet<>();
    private final Map<String, Boolean> localInside = new HashMap<>();
    private final Map<String, PendingLookup> pendingLookups = new HashMap<>();
    private long initialSyncUntil;

    private Double lastLat;
    private Double lastLng;
    private LocationManager locationManager;
    private boolean locationTracking;

    private final Runnable tickRunnable = new Runnable() {
        @Override
        public void run() {
            if (!started) {
                return;
            }
            runTick();
            main.postDelayed(this, 5000L);
        }
    };

    private final Runnable reconnectRunnable = () -> connectAsync();

    private final LocationListener locationListener = new LocationListener() {
        @Override
        public void onLocationChanged(Location location) {
            if (location != null) {
                updateLocation(location.getLatitude(), location.getLongitude());
            }
        }

        @Override
        public void onStatusChanged(String provider, int status, Bundle extras) {
        }

        @Override
        public void onProviderEnabled(String provider) {
        }

        @Override
        public void onProviderDisabled(String provider) {
        }
    };

    public SocialClient(Context context) {
        appContext = context.getApplicationContext();
        prefs = appContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String stored = prefs.getString(PREF_UID, "");
        if (stored == null || stored.isEmpty()) {
            stored = UUID.randomUUID().toString().replace("-", "");
            prefs.edit().putString(PREF_UID, stored).apply();
        }
        myUid = stored;
        loadDeletedMessageIds();
        loadStoredMessages();
    }

    public void start() {
        if (started) {
            return;
        }
        started = true;
        main.post(tickRunnable);
        connectAsync();
    }

    public void addListener(Runnable listener) {
        if (listener != null && !listeners.contains(listener)) {
            listeners.add(listener);
        }
    }

    public void removeListener(Runnable listener) {
        if (listener != null) {
            listeners.remove(listener);
        }
    }

    private void notifyChanged() {
        for (Runnable listener : listeners) {
            try {
                listener.run();
            } catch (Exception ignored) {
            }
        }
    }

    public String getMyUid() {
        return myUid;
    }

    public String getMyName() {
        String name = prefs.getString(PREF_NAME, "");
        if (name == null) {
            name = "";
        }
        name = name.trim();
        return name.isEmpty() ? "Player" : name;
    }

    public boolean isConnected() {
        return connected;
    }

    // ------------------------------------------------------------------
    // Connection
    // ------------------------------------------------------------------

    private void connectAsync() {
        if (!started || connected || !connecting.compareAndSet(false, true)) {
            return;
        }
        io.execute(() -> {
            try {
                closeCurrentClient();
                String uri = BROKER_URIS[uriIndex % BROKER_URIS.length];
                String clientId = "zj-social-android-" + shortUid() + "-"
                        + (1000 + RANDOM.nextInt(9000));
                MqttClient client = new MqttClient(uri, clientId, new MemoryPersistence());
                MqttConnectOptions options = new MqttConnectOptions();
                options.setCleanSession(true);
                options.setAutomaticReconnect(false);
                options.setConnectionTimeout(8);
                options.setKeepAliveInterval(30);
                options.setMqttVersion(MqttConnectOptions.MQTT_VERSION_3_1_1);
                client.setCallback(new MqttCallbackExtended() {
                    @Override
                    public void connectComplete(boolean reconnect, String serverURI) {
                    }

                    @Override
                    public void connectionLost(Throwable cause) {
                        if (mqtt != client) {
                            return;
                        }
                        connected = false;
                        main.post(() -> {
                            notifyChanged();
                            scheduleReconnect(4000L);
                        });
                    }

                    @Override
                    public void messageArrived(String topic, MqttMessage message) {
                        if (mqtt != client) {
                            return;
                        }
                        String payload = message == null || message.getPayload() == null
                                ? "" : new String(message.getPayload(), StandardCharsets.UTF_8);
                        main.post(() -> handleMessage(topic, payload));
                    }

                    @Override
                    public void deliveryComplete(IMqttDeliveryToken token) {
                    }
                });
                mqtt = client;
                client.connect(options);
                uriIndex = 0;
                connected = true;
                initialSyncUntil = System.currentTimeMillis() + 4000L;
                subscribeAllBlocking(client);
                republishActiveCode();
                main.post(this::notifyChanged);
            } catch (Exception e) {
                connected = false;
                uriIndex++;
                main.post(() -> scheduleReconnect(4000L));
            } finally {
                connecting.set(false);
            }
        });
    }

    private void closeCurrentClient() {
        MqttClient old = mqtt;
        mqtt = null;
        if (old != null) {
            try {
                if (old.isConnected()) {
                    old.disconnectForcibly(300, 300);
                }
                old.close();
            } catch (Exception ignored) {
            }
        }
    }

    private void scheduleReconnect(long delayMs) {
        if (!started) {
            return;
        }
        main.removeCallbacks(reconnectRunnable);
        main.postDelayed(reconnectRunnable, delayMs);
    }

    private String shortUid() {
        return myUid.length() <= 8 ? myUid : myUid.substring(0, 8);
    }

    private void subscribeAllBlocking(MqttClient client) {
        String[] topics = new String[]{
                ROOT + "request/" + myUid + "/+",
                ROOT + "friend/" + myUid + "/+",
                ROOT + "mygroups/" + myUid + "/+",
                ROOT + "dmto/" + myUid,
                ROOT + "groupchat/+",
                ROOT + "group/+",
                ROOT + "event/+/+",
                ROOT + "rsvp/+/+/+",
                ROOT + "checkin/+/+/+",
                ROOT + "dmdelete/" + myUid + "/+",
                ROOT + "groupdelete/+/+",
                ROOT + "dmto/" + myUid + "/+"
        };
        int[] qos = new int[topics.length];
        for (int i = 0; i < qos.length; i++) {
            qos[i] = QOS;
        }
        try {
            client.subscribe(topics, qos);
        } catch (Exception ignored) {
        }
    }

    private boolean publishJson(String topic, JSONObject payload, boolean retained) {
        MqttClient client = mqtt;
        if (client == null || !connected) {
            return false;
        }
        try {
            byte[] bytes = payload.toString().getBytes(StandardCharsets.UTF_8);
            publishBytes(topic, bytes, retained);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private void publishClear(String topic, boolean retained) {
        publishBytes(topic, new byte[0], retained);
    }

    private void publishBytes(String topic, byte[] bytes, boolean retained) {
        io.execute(() -> {
            MqttClient client = mqtt;
            if (client == null || !client.isConnected()) {
                return;
            }
            try {
                MqttMessage message = new MqttMessage(bytes);
                message.setQos(QOS);
                message.setRetained(retained);
                client.publish(topic, message);
            } catch (Exception ignored) {
            }
        });
    }

    // ------------------------------------------------------------------
    // Friend codes & requests
    // ------------------------------------------------------------------

    public String getFriendCode() {
        long expires = getFriendCodeExpiresAt();
        String code = prefs.getString(PREF_CODE, "");
        if (code == null) {
            code = "";
        }
        if (code.isEmpty() || expires <= System.currentTimeMillis()) {
            return "";
        }
        return code;
    }

    public long getFriendCodeExpiresAt() {
        return prefs.getLong(PREF_CODE_EXPIRES, 0L);
    }

    public boolean isCodeExpired() {
        return codeExpired;
    }

    public String createFriendCode(boolean force) {
        long now = System.currentTimeMillis();
        String existing = prefs.getString(PREF_CODE, "");
        long existingExp = prefs.getLong(PREF_CODE_EXPIRES, 0L);
        if (!force && existing != null && !existing.isEmpty() && existingExp > now) {
            return existing;
        }
        if (existing != null && !existing.isEmpty()) {
            clearRetainedCode(existing);
        }
        String code = randomCode();
        long expiresAt = now + CODE_TTL_MS;
        prefs.edit()
                .putString(PREF_CODE, code)
                .putLong(PREF_CODE_EXPIRES, expiresAt)
                .apply();
        codeExpired = false;
        publishCodeDocument(code, expiresAt);
        notifyChanged();
        return code;
    }

    private void publishCodeDocument(String code, long expiresAt) {
        JSONObject o = new JSONObject();
        try {
            o.put("uid", myUid);
            o.put("name", getMyName());
            o.put("expiresAt", expiresAt);
            o.put("ts", System.currentTimeMillis());
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "code/" + code, o, true);
    }

    private void clearRetainedCode(String code) {
        publishClear(ROOT + "code/" + code, true);
    }

    private void republishActiveCode() {
        long now = System.currentTimeMillis();
        String code = prefs.getString(PREF_CODE, "");
        long expires = prefs.getLong(PREF_CODE_EXPIRES, 0L);
        if (code != null && !code.isEmpty() && expires > now) {
            publishCodeDocument(code, expires);
        }
    }

    public static String normalizeCode(String raw) {
        if (raw == null) {
            return "";
        }
        String upper = raw.toUpperCase(Locale.US);
        StringBuilder builder = new StringBuilder();
        for (int i = 0; i < upper.length(); i++) {
            char c = upper.charAt(i);
            if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
                builder.append(c);
            }
        }
        return builder.toString();
    }

    private static String randomCode() {
        StringBuilder builder = new StringBuilder(CODE_LENGTH);
        for (int i = 0; i < CODE_LENGTH; i++) {
            builder.append(CODE_ALPHABET.charAt(RANDOM.nextInt(CODE_ALPHABET.length())));
        }
        return builder.toString();
    }

    public void lookupAndRequest(String rawCode, LookupCallback callback) {
        final String code = normalizeCode(rawCode);
        if (code.length() != CODE_LENGTH) {
            callback.onResult(LOOKUP_INVALID, null);
            return;
        }
        if (!connected) {
            callback.onResult(LOOKUP_NETWORK, null);
            return;
        }
        synchronized (lookupLock) {
            pendingLookups.put(code, new PendingLookup(code, callback));
        }
        final String topic = ROOT + "code/" + code;
        io.execute(() -> {
            MqttClient client = mqtt;
            try {
                if (client != null && client.isConnected()) {
                    client.subscribe(topic, QOS);
                }
            } catch (Exception ignored) {
            }
        });
        main.postDelayed(() -> finishLookupTimeout(code), LOOKUP_TIMEOUT_MS);
    }

    private void finishLookupTimeout(String code) {
        PendingLookup pending;
        synchronized (lookupLock) {
            pending = pendingLookups.remove(code);
        }
        if (pending != null) {
            unsubscribeLookup(code);
            pending.callback.onResult(LOOKUP_NOT_FOUND, null);
        }
    }

    private void unsubscribeLookup(String code) {
        final String topic = ROOT + "code/" + code;
        io.execute(() -> {
            MqttClient client = mqtt;
            try {
                if (client != null && client.isConnected()) {
                    client.unsubscribe(topic);
                }
            } catch (Exception ignored) {
            }
        });
    }

    private void handleLookupMessage(String code, String payload) {
        PendingLookup pending;
        synchronized (lookupLock) {
            pending = pendingLookups.remove(code);
        }
        if (pending == null) {
            return;
        }
        unsubscribeLookup(code);
        if (payload == null || payload.trim().isEmpty()) {
            pending.callback.onResult(LOOKUP_NOT_FOUND, null);
            return;
        }
        JSONObject o;
        try {
            o = new JSONObject(payload);
        } catch (Exception e) {
            pending.callback.onResult(LOOKUP_NOT_FOUND, null);
            return;
        }
        long expires = o.optLong("expiresAt", 0L);
        long now = System.currentTimeMillis();
        if (expires <= now) {
            publishClear(ROOT + "code/" + code, true);
            pending.callback.onResult(LOOKUP_EXPIRED, null);
            return;
        }
        String targetUid = o.optString("uid", "");
        String targetName = o.optString("name", "Player");
        if (targetUid.isEmpty()) {
            pending.callback.onResult(LOOKUP_NOT_FOUND, null);
            return;
        }
        if (targetUid.equals(myUid)) {
            pending.callback.onResult(LOOKUP_SELF, null);
            return;
        }
        JSONObject request = new JSONObject();
        try {
            request.put("fromUid", myUid);
            request.put("fromName", getMyName());
            request.put("toUid", targetUid);
            request.put("ts", now);
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "request/" + targetUid + "/" + myUid, request, true);
        pending.callback.onResult(LOOKUP_OK, targetName);
    }

    public List<FriendRequest> getRequests() {
        List<FriendRequest> list = new ArrayList<>(requests.values());
        Collections.sort(list, (a, b) -> Long.compare(b.ts, a.ts));
        return list;
    }

    public List<Friend> getFriends() {
        List<Friend> list = new ArrayList<>(friends.values());
        Collections.sort(list, (a, b) ->
                a.name.toLowerCase(Locale.ROOT).compareTo(b.name.toLowerCase(Locale.ROOT)));
        return list;
    }

    public void acceptRequest(FriendRequest request) {
        if (request == null) {
            return;
        }
        long now = System.currentTimeMillis();
        JSONObject mine = new JSONObject();
        JSONObject theirs = new JSONObject();
        try {
            mine.put("uid", myUid);
            mine.put("friendUid", request.uid);
            mine.put("name", request.name);
            mine.put("ts", now);
            theirs.put("uid", request.uid);
            theirs.put("friendUid", myUid);
            theirs.put("name", getMyName());
            theirs.put("ts", now);
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "friend/" + myUid + "/" + request.uid, mine, true);
        publishJson(ROOT + "friend/" + request.uid + "/" + myUid, theirs, true);
        publishClear(ROOT + "request/" + myUid + "/" + request.uid, true);
        requests.remove(request.uid);
        friends.put(request.uid, new Friend(request.uid, request.name));
        notifyChanged();
    }

    public void declineRequest(FriendRequest request) {
        if (request == null) {
            return;
        }
        publishClear(ROOT + "request/" + myUid + "/" + request.uid, true);
        requests.remove(request.uid);
        notifyChanged();
    }

    public void removeFriend(Friend friend) {
        if (friend == null) {
            return;
        }
        friendRemoved(friend.uid);
        notifyChanged();
    }

    private void friendRemoved(String uid) {
        publishClear(ROOT + "friend/" + myUid + "/" + uid, true);
        publishClear(ROOT + "friend/" + uid + "/" + myUid, true);
        friends.remove(uid);
    }

    // ------------------------------------------------------------------
    // Groups
    // ------------------------------------------------------------------

    public List<SocialGroup> getGroups() {
        List<SocialGroup> list = new ArrayList<>();
        for (String gid : myGroupIds) {
            SocialGroup group = groupDocs.get(gid);
            if (group != null) {
                list.add(group);
            }
        }
        Collections.sort(list, (a, b) ->
                a.name.toLowerCase(Locale.ROOT).compareTo(b.name.toLowerCase(Locale.ROOT)));
        return list;
    }

    public SocialGroup getGroup(String gid) {
        if (gid == null || !myGroupIds.contains(gid)) {
            return null;
        }
        return groupDocs.get(gid);
    }

    public String getGroupName(String gid) {
        SocialGroup group = groupDocs.get(gid);
        return group == null ? "" : group.name;
    }

    public SocialGroup createGroup(String name, List<Friend> selectedFriends) {
        String clean = name == null ? "" : name.trim();
        if (clean.isEmpty()) {
            return null;
        }
        if (clean.length() > 40) {
            clean = clean.substring(0, 40);
        }
        String gid = "g" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
        List<GroupMember> members = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        members.add(new GroupMember(myUid, getMyName()));
        seen.add(myUid);
        if (selectedFriends != null) {
            for (Friend friend : selectedFriends) {
                if (friend != null && seen.add(friend.uid)) {
                    members.add(new GroupMember(friend.uid, friend.name));
                }
            }
        }
        SocialGroup group = new SocialGroup(gid, clean, myUid, members);
        groupDocs.put(gid, group);
        myGroupIds.add(gid);
        publishGroupDoc(group);
        for (GroupMember member : members) {
            publishGroupMarker(member.uid, gid, true);
        }
        notifyChanged();
        return group;
    }

    private void publishGroupDoc(SocialGroup group) {
        JSONObject o = new JSONObject();
        try {
            o.put("gid", group.gid);
            o.put("name", group.name);
            o.put("ownerUid", group.ownerUid);
            o.put("ownerName", getMyName());
            JSONArray array = new JSONArray();
            for (GroupMember member : group.members) {
                JSONObject m = new JSONObject();
                m.put("uid", member.uid);
                m.put("name", member.name);
                array.put(m);
            }
            o.put("members", array);
            o.put("updatedAt", System.currentTimeMillis());
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "group/" + group.gid, o, true);
    }

    private void publishGroupMarker(String uid, String gid, boolean present) {
        String topic = ROOT + "mygroups/" + uid + "/" + gid;
        if (!present) {
            publishClear(topic, true);
            return;
        }
        JSONObject o = new JSONObject();
        try {
            o.put("uid", uid);
            o.put("gid", gid);
            o.put("ts", System.currentTimeMillis());
        } catch (Exception ignored) {
        }
        publishJson(topic, o, true);
    }

    public void addGroupMember(SocialGroup group, Friend friend) {
        if (group == null || friend == null) {
            return;
        }
        List<GroupMember> members = new ArrayList<>(group.members);
        for (GroupMember member : members) {
            if (member.uid.equals(friend.uid)) {
                return;
            }
        }
        members.add(new GroupMember(friend.uid, friend.name));
        SocialGroup updated = new SocialGroup(group.gid, group.name, group.ownerUid, members);
        groupDocs.put(group.gid, updated);
        publishGroupDoc(updated);
        publishGroupMarker(friend.uid, group.gid, true);
        notifyChanged();
    }

    public void leaveGroup(SocialGroup group) {
        if (group == null) {
            return;
        }
        if (myUid.equals(group.ownerUid)) {
            deleteGroup(group);
            return;
        }
        List<GroupMember> remaining = new ArrayList<>();
        for (GroupMember member : group.members) {
            if (!member.uid.equals(myUid)) {
                remaining.add(member);
            }
        }
        if (!remaining.isEmpty()) {
            SocialGroup updated = new SocialGroup(group.gid, group.name, group.ownerUid, remaining);
            groupDocs.put(group.gid, updated);
            publishGroupDoc(updated);
        }
        publishGroupMarker(myUid, group.gid, false);
        myGroupIds.remove(group.gid);
        groupDocs.remove(group.gid);
        clearLocalGroupData(group.gid);
        notifyChanged();
    }

    public void deleteGroup(SocialGroup group) {
        if (group == null) {
            return;
        }
        publishClear(ROOT + "group/" + group.gid, true);
        for (GroupMember member : group.members) {
            publishGroupMarker(member.uid, group.gid, false);
        }
        publishGroupMarker(myUid, group.gid, false);
        myGroupIds.remove(group.gid);
        groupDocs.remove(group.gid);
        clearLocalGroupData(group.gid);
        notifyChanged();
    }

    private void clearLocalGroupData(String gid) {
        List<String> keys = new ArrayList<>();
        for (GroupEvent event : allEvents.values()) {
            if (event.gid.equals(gid)) {
                keys.add(eventKey(event.gid, event.id));
            }
        }
        for (String key : keys) {
            GroupEvent event = allEvents.remove(key);
            knownEventIds.remove(key);
            rsvps.remove(key);
            checkins.remove(key);
            eventWindowNotified.remove(key);
            localInside.remove(key);
            if (event != null) {
                notifiedCheckins.removeIf(s -> s.startsWith(key + "/"));
            }
        }
        groupMessages.remove(gid);
        clearStoredGroupMessages(gid);
    }

    // ------------------------------------------------------------------
    // Messages & mutes
    // ------------------------------------------------------------------

    public String threadIdFor(String otherUid) {
        String other = otherUid == null ? "" : otherUid;
        if (myUid.compareTo(other) <= 0) {
            return "dm_" + myUid + "_" + other;
        }
        return "dm_" + other + "_" + myUid;
    }

    public List<DirectMessage> getDirectMessages(String friendUid) {
        String thread = threadIdFor(friendUid);
        List<DirectMessage> list = dmMessages.get(thread);
        if (list == null) {
            return new ArrayList<>();
        }
        // Retained offline messages can arrive in any broker order; sort by
        // timestamp (stably) so the conversation reads chronologically.
        List<DirectMessage> sorted = new ArrayList<>(list);
        sorted.sort(Comparator.comparingLong(m -> m.ts));
        return sorted;
    }

    public boolean sendDM(String friendUid, String rawText) {
        String text = rawText == null ? "" : rawText.trim();
        if (friendUid == null || friendUid.isEmpty() || text.isEmpty() || !connected) {
            return false;
        }
        long now = System.currentTimeMillis();
        String threadId = threadIdFor(friendUid);
        String id = "m" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
        DirectMessage message = new DirectMessage(id, threadId, myUid, getMyName(),
                friendUid, text, now);
        JSONObject o = new JSONObject();
        try {
            o.put("id", id);
            o.put("threadId", threadId);
            o.put("fromUid", myUid);
            o.put("fromName", getMyName());
            o.put("toUid", friendUid);
            o.put("text", text);
            o.put("ts", now);
        } catch (Exception ignored) {
        }
        if (!publishJson(ROOT + "dmto/" + friendUid + "/" + id, o, true)) {
            return false;
        }
        // Legacy live topic keeps older app versions working while online.
        publishJson(ROOT + "dmto/" + friendUid, o, false);
        seenMessageIds.add(id);
        dmMessages.computeIfAbsent(threadId, k -> new ArrayList<>()).add(message);
        persistDirectMessages(threadId);
        notifyChanged();
        return true;
    }

    public List<GroupMessage> getGroupMessages(String gid) {
        List<GroupMessage> list = groupMessages.get(gid);
        return list == null ? new ArrayList<>() : new ArrayList<>(list);
    }

    public boolean sendGroupMessage(String gid, String rawText) {
        String text = rawText == null ? "" : rawText.trim();
        if (gid == null || gid.isEmpty() || text.isEmpty() || !connected
                || !myGroupIds.contains(gid)) {
            return false;
        }
        long now = System.currentTimeMillis();
        String id = "m" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
        GroupMessage message = new GroupMessage(id, gid, myUid, getMyName(), text, now);
        JSONObject o = new JSONObject();
        try {
            o.put("id", id);
            o.put("gid", gid);
            o.put("fromUid", myUid);
            o.put("fromName", getMyName());
            o.put("text", text);
            o.put("ts", now);
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "groupchat/" + gid, o, false);
        seenMessageIds.add(id);
        groupMessages.computeIfAbsent(gid, k -> new ArrayList<>()).add(message);
        persistGroupMessages(gid);
        notifyChanged();
        return true;
    }

    public boolean deleteDirectMessage(String friendUid, String messageId, boolean forEveryone) {
        if (friendUid == null || friendUid.isEmpty() || messageId == null || messageId.isEmpty()) {
            return false;
        }
        String thread = threadIdFor(friendUid);
        List<DirectMessage> list = dmMessages.get(thread);
        if (list == null) {
            return false;
        }
        DirectMessage target = null;
        for (DirectMessage message : list) {
            if (message.id.equals(messageId)) {
                target = message;
                break;
            }
        }
        if (target == null) {
            return false;
        }
        if (forEveryone) {
            if (!myUid.equals(target.fromUid) || !connected) {
                return false;
            }
            JSONObject o = new JSONObject();
            try {
                o.put("id", target.id);
                o.put("threadId", thread);
                o.put("fromUid", target.fromUid);
                o.put("fromName", target.fromName);
                o.put("toUid", friendUid);
                o.put("deletedBy", myUid);
                o.put("ts", System.currentTimeMillis());
            } catch (Exception ignored) {
            }
            if (!publishJson(ROOT + "dmdelete/" + friendUid + "/" + target.id, o, true)) {
                return false;
            }
            // Remove the retained mailbox copy so an offline recipient never
            // receives a message that was deleted for everyone.
            publishClear(ROOT + "dmto/" + friendUid + "/" + target.id, true);
        }
        deletedMessageIds.add(target.id);
        persistDeletedMessageIds();
        list.remove(target);
        if (list.isEmpty()) {
            dmMessages.remove(thread);
        }
        persistDirectMessages(thread);
        notifyChanged();
        return true;
    }

    public boolean deleteGroupMessage(String gid, String messageId, boolean forEveryone) {
        if (gid == null || gid.isEmpty() || messageId == null || messageId.isEmpty()) {
            return false;
        }
        List<GroupMessage> list = groupMessages.get(gid);
        if (list == null) {
            return false;
        }
        GroupMessage target = null;
        for (GroupMessage message : list) {
            if (message.id.equals(messageId)) {
                target = message;
                break;
            }
        }
        if (target == null) {
            return false;
        }
        if (forEveryone) {
            if (!myUid.equals(target.fromUid) || !connected || !myGroupIds.contains(gid)) {
                return false;
            }
            JSONObject o = new JSONObject();
            try {
                o.put("id", target.id);
                o.put("gid", gid);
                o.put("fromUid", target.fromUid);
                o.put("fromName", target.fromName);
                o.put("deletedBy", myUid);
                o.put("ts", System.currentTimeMillis());
            } catch (Exception ignored) {
            }
            if (!publishJson(ROOT + "groupdelete/" + gid + "/" + target.id, o, true)) {
                return false;
            }
        }
        deletedMessageIds.add(target.id);
        persistDeletedMessageIds();
        list.remove(target);
        if (list.isEmpty()) {
            groupMessages.remove(gid);
        }
        persistGroupMessages(gid);
        notifyChanged();
        return true;
    }

    public boolean isDMMuted(String threadId) {
        return prefs.getBoolean("social_mute_dm_" + threadId, false);
    }

    public void setDMMuted(String threadId, boolean muted) {
        prefs.edit().putBoolean("social_mute_dm_" + threadId, muted).apply();
        notifyChanged();
    }

    public boolean isGroupMuted(String gid) {
        return prefs.getBoolean("social_mute_group_" + gid, false);
    }

    public void setGroupMuted(String gid, boolean muted) {
        prefs.edit().putBoolean("social_mute_group_" + gid, muted).apply();
        notifyChanged();
    }

    // ------------------------------------------------------------------
    // Chat history persistence & message deletion
    // ------------------------------------------------------------------

    private void loadStoredMessages() {
        Map<String, ?> all = prefs.getAll();
        for (Map.Entry<String, ?> entry : all.entrySet()) {
            String key = entry.getKey();
            Object value = entry.getValue();
            if (!(value instanceof String)) {
                continue;
            }
            if (key.startsWith(PREF_DM_MESSAGES_PREFIX)) {
                String threadId = key.substring(PREF_DM_MESSAGES_PREFIX.length());
                try {
                    JSONArray array = new JSONArray((String) value);
                    List<DirectMessage> list = new ArrayList<>();
                    for (int i = 0; i < array.length(); i++) {
                        JSONObject o = array.optJSONObject(i);
                        if (o == null) {
                            continue;
                        }
                        String id = o.optString("id", "");
                        String fromUid = o.optString("fromUid", "");
                        String text = o.optString("text", "");
                        if (id.isEmpty() || fromUid.isEmpty() || text.isEmpty()
                                || deletedMessageIds.contains(id)) {
                            continue;
                        }
                        list.add(new DirectMessage(id, threadId, fromUid,
                                o.optString("fromName", "Player"),
                                o.optString("toUid", ""), text,
                                o.optLong("ts", 0L)));
                        seenMessageIds.add(id);
                    }
                    if (!list.isEmpty()) {
                        dmMessages.put(threadId, list);
                    }
                } catch (Exception ignored) {
                }
            } else if (key.startsWith(PREF_GROUP_MESSAGES_PREFIX)) {
                String gid = key.substring(PREF_GROUP_MESSAGES_PREFIX.length());
                try {
                    JSONArray array = new JSONArray((String) value);
                    List<GroupMessage> list = new ArrayList<>();
                    for (int i = 0; i < array.length(); i++) {
                        JSONObject o = array.optJSONObject(i);
                        if (o == null) {
                            continue;
                        }
                        String id = o.optString("id", "");
                        String fromUid = o.optString("fromUid", "");
                        String text = o.optString("text", "");
                        if (id.isEmpty() || fromUid.isEmpty() || text.isEmpty()
                                || deletedMessageIds.contains(id)) {
                            continue;
                        }
                        list.add(new GroupMessage(id, gid, fromUid,
                                o.optString("fromName", "Player"), text,
                                o.optLong("ts", 0L)));
                        seenMessageIds.add(id);
                    }
                    if (!list.isEmpty()) {
                        groupMessages.put(gid, list);
                    }
                } catch (Exception ignored) {
                }
            }
        }
    }

    private void persistDirectMessages(String threadId) {
        List<DirectMessage> list = dmMessages.get(threadId);
        if (list == null || list.isEmpty()) {
            prefs.edit().remove(PREF_DM_MESSAGES_PREFIX + threadId).apply();
            return;
        }
        JSONArray array = new JSONArray();
        try {
            for (DirectMessage message : list) {
                JSONObject o = new JSONObject();
                o.put("id", message.id);
                o.put("threadId", message.threadId);
                o.put("fromUid", message.fromUid);
                o.put("fromName", message.fromName);
                o.put("toUid", message.toUid);
                o.put("text", message.text);
                o.put("ts", message.ts);
                array.put(o);
            }
        } catch (Exception ignored) {
        }
        prefs.edit().putString(PREF_DM_MESSAGES_PREFIX + threadId, array.toString()).apply();
    }

    private void persistGroupMessages(String gid) {
        List<GroupMessage> list = groupMessages.get(gid);
        if (list == null || list.isEmpty()) {
            prefs.edit().remove(PREF_GROUP_MESSAGES_PREFIX + gid).apply();
            return;
        }
        JSONArray array = new JSONArray();
        try {
            for (GroupMessage message : list) {
                JSONObject o = new JSONObject();
                o.put("id", message.id);
                o.put("gid", message.gid);
                o.put("fromUid", message.fromUid);
                o.put("fromName", message.fromName);
                o.put("text", message.text);
                o.put("ts", message.ts);
                array.put(o);
            }
        } catch (Exception ignored) {
        }
        prefs.edit().putString(PREF_GROUP_MESSAGES_PREFIX + gid, array.toString()).apply();
    }

    private void loadDeletedMessageIds() {
        deletedMessageIds.clear();
        Set<String> stored = prefs.getStringSet(PREF_DELETED_MESSAGE_IDS, null);
        if (stored != null) {
            for (String id : stored) {
                if (id != null && !id.isEmpty()) {
                    deletedMessageIds.add(id);
                }
            }
        }
    }

    private void persistDeletedMessageIds() {
        prefs.edit().putStringSet(PREF_DELETED_MESSAGE_IDS,
                new HashSet<>(deletedMessageIds)).apply();
    }

    private void clearStoredGroupMessages(String gid) {
        prefs.edit().remove(PREF_GROUP_MESSAGES_PREFIX + gid).apply();
    }

    private boolean removeDirectMessageById(String id, String ownerUid, String threadHint) {
        List<String> threads = new ArrayList<>();
        if (threadHint != null && !threadHint.isEmpty() && dmMessages.containsKey(threadHint)) {
            threads.add(threadHint);
        } else {
            threads.addAll(dmMessages.keySet());
        }
        boolean removed = false;
        for (String thread : threads) {
            List<DirectMessage> list = dmMessages.get(thread);
            if (list == null) {
                continue;
            }
            for (int i = list.size() - 1; i >= 0; i--) {
                DirectMessage message = list.get(i);
                if (message.id.equals(id)
                        && (ownerUid == null || ownerUid.isEmpty()
                        || ownerUid.equals(message.fromUid))) {
                    list.remove(i);
                    removed = true;
                }
            }
            if (removed) {
                if (list.isEmpty()) {
                    dmMessages.remove(thread);
                }
                persistDirectMessages(thread);
                break;
            }
        }
        return removed;
    }

    private boolean removeGroupMessageById(String gid, String id, String ownerUid) {
        List<GroupMessage> list = groupMessages.get(gid);
        if (list == null) {
            return false;
        }
        boolean removed = false;
        for (int i = list.size() - 1; i >= 0; i--) {
            GroupMessage message = list.get(i);
            if (message.id.equals(id)
                    && (ownerUid == null || ownerUid.isEmpty()
                    || ownerUid.equals(message.fromUid))) {
                list.remove(i);
                removed = true;
            }
        }
        if (removed) {
            if (list.isEmpty()) {
                groupMessages.remove(gid);
            }
            persistGroupMessages(gid);
        }
        return removed;
    }

    // ------------------------------------------------------------------
    // Events & RSVP
    // ------------------------------------------------------------------

    public List<GroupEvent> getEvents() {
        long now = System.currentTimeMillis();
        List<GroupEvent> list = new ArrayList<>();
        for (GroupEvent event : allEvents.values()) {
            if (myGroupIds.contains(event.gid) && now <= event.startsAt + EVENT_DELETE_AFTER_MS) {
                list.add(event);
            }
        }
        Collections.sort(list, (a, b) -> Long.compare(a.startsAt, b.startsAt));
        return list;
    }

    public List<GroupEvent> getEventsForGroup(String gid) {
        List<GroupEvent> list = new ArrayList<>();
        for (GroupEvent event : getEvents()) {
            if (event.gid.equals(gid)) {
                list.add(event);
            }
        }
        return list;
    }

    public GroupEvent createEvent(String gid, String rawTitle, long startsAt,
                                  double lat, double lng, int radiusMeters) {
        String title = rawTitle == null ? "" : rawTitle.trim();
        if (gid == null || !myGroupIds.contains(gid) || title.isEmpty() || !connected) {
            return null;
        }
        if (title.length() > 60) {
            title = title.substring(0, 60);
        }
        int radius = Math.max(30, Math.min(5000, radiusMeters));
        String id = "e" + UUID.randomUUID().toString().replace("-", "").substring(0, 10);
        long now = System.currentTimeMillis();
        GroupEvent event = new GroupEvent(id, gid, title, startsAt, lat, lng, radius,
                myUid, getMyName());
        JSONObject o = new JSONObject();
        try {
            o.put("id", id);
            o.put("gid", gid);
            o.put("title", title);
            o.put("startsAt", startsAt);
            o.put("lat", lat);
            o.put("lng", lng);
            o.put("radiusMeters", radius);
            o.put("createdBy", myUid);
            o.put("createdByName", getMyName());
            o.put("createdAt", now);
        } catch (Exception ignored) {
        }
        String key = eventKey(gid, id);
        allEvents.put(key, event);
        knownEventIds.add(key);
        publishJson(ROOT + "event/" + gid + "/" + id, o, true);
        notifyChanged();
        return event;
    }

    public void deleteEvent(GroupEvent event) {
        if (event == null) {
            return;
        }
        String key = eventKey(event.gid, event.id);
        clearEventDocuments(event, key);
        allEvents.remove(key);
        knownEventIds.remove(key);
        rsvps.remove(key);
        checkins.remove(key);
        eventWindowNotified.remove(key);
        localInside.remove(key);
        notifiedCheckins.removeIf(s -> s.startsWith(key + "/"));
        notifyChanged();
    }

    private void clearEventDocuments(GroupEvent event, String key) {
        publishClear(ROOT + "event/" + event.gid + "/" + event.id, true);
        Map<String, Rsvp> eventRsvps = rsvps.get(key);
        if (eventRsvps != null) {
            for (String uid : eventRsvps.keySet()) {
                publishClear(ROOT + "rsvp/" + event.gid + "/" + event.id + "/" + uid, true);
            }
        }
        Map<String, Checkin> eventCheckins = checkins.get(key);
        if (eventCheckins != null) {
            for (String uid : eventCheckins.keySet()) {
                publishClear(ROOT + "checkin/" + event.gid + "/" + event.id + "/" + uid, true);
            }
        }
    }

    public List<Rsvp> getRsvps(GroupEvent event) {
        if (event == null) {
            return new ArrayList<>();
        }
        String key = eventKey(event.gid, event.id);
        Map<String, Rsvp> map = rsvps.get(key);
        if (map == null) {
            return new ArrayList<>();
        }
        List<Rsvp> list = new ArrayList<>(map.values());
        Collections.sort(list, (a, b) -> {
            if (a.attending != b.attending) {
                return a.attending ? -1 : 1;
            }
            return a.name.toLowerCase(Locale.ROOT)
                    .compareTo(b.name.toLowerCase(Locale.ROOT));
        });
        return list;
    }

    public Rsvp getMyRsvp(GroupEvent event) {
        if (event == null) {
            return null;
        }
        Map<String, Rsvp> map = rsvps.get(eventKey(event.gid, event.id));
        return map == null ? null : map.get(myUid);
    }

    public void setRsvp(GroupEvent event, boolean attending) {
        if (event == null || !connected) {
            return;
        }
        long now = System.currentTimeMillis();
        String key = eventKey(event.gid, event.id);
        Rsvp rsvp = new Rsvp(myUid, getMyName(), attending, now);
        rsvps.computeIfAbsent(key, k -> new HashMap<>()).put(myUid, rsvp);
        JSONObject o = new JSONObject();
        try {
            o.put("uid", myUid);
            o.put("name", getMyName());
            o.put("attending", attending);
            o.put("ts", now);
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "rsvp/" + event.gid + "/" + event.id + "/" + myUid, o, true);
        notifyChanged();
    }

    // ------------------------------------------------------------------
    // Location & geofence
    // ------------------------------------------------------------------

    public void startLocationTracking() {
        if (locationTracking) {
            return;
        }
        if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.ACCESS_FINE_LOCATION)
                != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        LocationManager manager = (LocationManager) appContext.getSystemService(
                Context.LOCATION_SERVICE);
        if (manager == null) {
            return;
        }
        locationManager = manager;
        try {
            if (manager.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                manager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 10000L, 5f,
                        locationListener, Looper.getMainLooper());
            }
            if (manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                manager.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 15000L, 10f,
                        locationListener, Looper.getMainLooper());
            }
            locationTracking = true;
            Location lastGps = manager.getLastKnownLocation(LocationManager.GPS_PROVIDER);
            Location lastNet = manager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER);
            Location best = null;
            if (lastGps != null && lastNet != null) {
                best = lastGps.getTime() > lastNet.getTime() ? lastGps : lastNet;
            } else if (lastGps != null) {
                best = lastGps;
            } else {
                best = lastNet;
            }
            if (best != null) {
                updateLocation(best.getLatitude(), best.getLongitude());
            }
        } catch (SecurityException ignored) {
        }
    }

    public void updateLocation(double lat, double lng) {
        lastLat = lat;
        lastLng = lng;
    }

    public boolean hasLocation() {
        return lastLat != null && lastLng != null;
    }

    public double getLastLat() {
        return lastLat == null ? 0.0 : lastLat;
    }

    public double getLastLng() {
        return lastLng == null ? 0.0 : lastLng;
    }

    // ------------------------------------------------------------------
    // Tick: expiry, event window, auto-delete, geofence, reconnect
    // ------------------------------------------------------------------

    private void runTick() {
        long now = System.currentTimeMillis();
        String code = prefs.getString(PREF_CODE, "");
        long expires = prefs.getLong(PREF_CODE_EXPIRES, 0L);
        if (code != null && !code.isEmpty() && expires <= now) {
            clearRetainedCode(code);
            prefs.edit().remove(PREF_CODE).remove(PREF_CODE_EXPIRES).apply();
            codeExpired = true;
            notifyChanged();
        }
        List<GroupEvent> events = new ArrayList<>(allEvents.values());
        boolean changed = false;
        for (GroupEvent event : events) {
            String key = eventKey(event.gid, event.id);
            long windowStart = event.startsAt - EVENT_WINDOW_BEFORE_MS;
            long deleteAt = event.startsAt + EVENT_DELETE_AFTER_MS;
            if (now > deleteAt) {
                clearEventDocuments(event, key);
                allEvents.remove(key);
                knownEventIds.remove(key);
                rsvps.remove(key);
                checkins.remove(key);
                eventWindowNotified.remove(key);
                localInside.remove(key);
                notifiedCheckins.removeIf(s -> s.startsWith(key + "/"));
                changed = true;
                continue;
            }
            if (!myGroupIds.contains(event.gid)) {
                continue;
            }
            if (now >= windowStart && now <= deleteAt) {
                if (eventWindowNotified.add(key)) {
                    changed = true;
                    if (!isInitialSync() && !isGroupMuted(event.gid)) {
                        notifyEventWindow(event);
                    }
                }
                checkGeofence(event, key, now);
            }
        }
        if (changed) {
            notifyChanged();
        }
        if (started && !connected && !connecting.get()) {
            scheduleReconnect(1500L);
        }
    }

    private void checkGeofence(GroupEvent event, String key, long now) {
        if (lastLat == null || lastLng == null) {
            return;
        }
        boolean inside = Geo.distanceMeters(lastLat, lastLng, event.lat, event.lng)
                <= Math.max(1, event.radiusMeters);
        Boolean previous = localInside.get(key);
        boolean wasInside = previous != null && previous;
        if (inside == wasInside) {
            return;
        }
        localInside.put(key, inside);
        JSONObject o = new JSONObject();
        try {
            o.put("uid", myUid);
            o.put("name", getMyName());
            o.put("gid", event.gid);
            o.put("eventId", event.id);
            o.put("inside", inside);
            o.put("ts", now);
        } catch (Exception ignored) {
        }
        publishJson(ROOT + "checkin/" + event.gid + "/" + event.id + "/" + myUid, o, true);
        if (inside) {
            notifiedCheckins.add(key + "/" + myUid + "/" + now);
            if (!isGroupMuted(event.gid)) {
                NotificationHelper.socialEvent(appContext,
                        notificationId(10000, key + myUid),
                        appContext.getString(R.string.notif_event_enter_title),
                        event.title);
            }
            notifyChanged();
        }
    }

    private boolean isInitialSync() {
        return System.currentTimeMillis() < initialSyncUntil;
    }

    // ------------------------------------------------------------------
    // Message routing
    // ------------------------------------------------------------------

    private void handleMessage(String topic, String payload) {
        if (topic == null || !topic.startsWith(ROOT)) {
            return;
        }
        String rest = topic.substring(ROOT.length());
        String[] parts = rest.split("/");
        if (parts.length == 2 && "code".equals(parts[0])) {
            handleLookupMessage(parts[1], payload);
            return;
        }
        boolean empty = payload == null || payload.trim().isEmpty();
        JSONObject o = null;
        if (!empty) {
            try {
                o = new JSONObject(payload);
            } catch (Exception e) {
                return;
            }
        }
        boolean changed = false;
        if (parts.length == 3 && "request".equals(parts[0])) {
            if (!myUid.equals(parts[1])) {
                return;
            }
            String fromUid = parts[2];
            if (empty) {
                changed = requests.remove(fromUid) != null;
            } else {
                long ts = o.optLong("ts", System.currentTimeMillis());
                String name = o.optString("fromName", "Player");
                requests.put(fromUid, new FriendRequest(fromUid, name, ts));
                changed = true;
            }
        } else if (parts.length == 3 && "friend".equals(parts[0])) {
            if (!myUid.equals(parts[1])) {
                return;
            }
            String friendUid = parts[2];
            if (empty) {
                changed = friends.remove(friendUid) != null;
            } else {
                String name = o.optString("name", friendUid);
                friends.put(friendUid, new Friend(friendUid, name));
                requests.remove(friendUid);
                changed = true;
            }
        } else if (parts.length == 3 && "mygroups".equals(parts[0])) {
            if (!myUid.equals(parts[1])) {
                return;
            }
            String gid = parts[2];
            if (empty) {
                changed = myGroupIds.remove(gid);
                if (changed) {
                    clearLocalGroupData(gid);
                }
            } else {
                changed = myGroupIds.add(gid);
            }
        } else if (parts.length == 2 && "group".equals(parts[0])) {
            String gid = parts[1];
            if (empty) {
                groupDocs.remove(gid);
                if (myGroupIds.remove(gid)) {
                    publishGroupMarker(myUid, gid, false);
                    clearLocalGroupData(gid);
                }
                changed = true;
            } else {
                SocialGroup group = parseGroup(gid, o);
                if (group != null) {
                    groupDocs.put(gid, group);
                    changed = true;
                }
            }
        } else if (parts.length == 3 && "dmdelete".equals(parts[0])) {
            if (!myUid.equals(parts[1]) || empty) {
                return;
            }
            String messageId = parts[2];
            String ownerUid = o.optString("fromUid", "");
            deletedMessageIds.add(messageId);
            persistDeletedMessageIds();
            changed = removeDirectMessageById(messageId, ownerUid,
                    o.optString("threadId", ""));
        } else if (parts.length == 3 && "groupdelete".equals(parts[0])) {
            if (empty) {
                return;
            }
            String gid = parts[1];
            String messageId = parts[2];
            String ownerUid = o.optString("fromUid", "");
            deletedMessageIds.add(messageId);
            persistDeletedMessageIds();
            changed = removeGroupMessageById(gid, messageId, ownerUid);
        } else if ((parts.length == 2 || parts.length == 3) && "dmto".equals(parts[0])) {
            if (!myUid.equals(parts[1]) || empty) {
                return;
            }
            // Every retained mailbox copy is acknowledged and cleared as soon
            // as it reaches the recipient, even when it is a duplicate.
            if (parts.length == 3) {
                publishClear(topic, true);
            }
            String fromUid = o.optString("fromUid", "");
            String fromName = o.optString("fromName", "Player");
            String toUid = o.optString("toUid", myUid);
            String text = o.optString("text", "");
            String threadId = o.optString("threadId", "");
            if (threadId.isEmpty()) {
                threadId = threadIdWith(fromUid, toUid);
            }
            String id = o.optString("id", "");
            if (id.isEmpty()) {
                id = "r" + o.optLong("ts", System.currentTimeMillis()) + fromUid;
            }
            if (o.optBoolean("deleted", false)) {
                deletedMessageIds.add(id);
                persistDeletedMessageIds();
                if (removeDirectMessageById(id, fromUid, threadId)) {
                    changed = true;
                }
                if (changed) {
                    notifyChanged();
                }
                return;
            }
            long ts = o.optLong("ts", System.currentTimeMillis());
            if (seenMessageIds.contains(id) || deletedMessageIds.contains(id)
                    || text.isEmpty() || fromUid.isEmpty()) {
                return;
            }
            seenMessageIds.add(id);
            DirectMessage message = new DirectMessage(id, threadId, fromUid, fromName,
                    toUid, text, ts);
            dmMessages.computeIfAbsent(threadId, k -> new ArrayList<>()).add(message);
            persistDirectMessages(threadId);
            changed = true;
            if (!fromUid.equals(myUid) && !isDMMuted(threadId)) {
                NotificationHelper.socialMessage(appContext,
                        notificationId(4000, threadId), fromName, text);
            }
        } else if (parts.length == 2 && "groupchat".equals(parts[0])) {
            if (empty) {
                return;
            }
            String gid = parts[1];
            if (!myGroupIds.contains(gid)) {
                return;
            }
            String fromUid = o.optString("fromUid", "");
            String fromName = o.optString("fromName", "Player");
            String text = o.optString("text", "");
            long ts = o.optLong("ts", System.currentTimeMillis());
            String id = o.optString("id", "");
            if (id.isEmpty()) {
                id = "r" + ts + fromUid;
            }
            if (o.optBoolean("deleted", false)) {
                deletedMessageIds.add(id);
                persistDeletedMessageIds();
                if (removeGroupMessageById(gid, id, fromUid)) {
                    changed = true;
                }
                if (changed) {
                    notifyChanged();
                }
                return;
            }
            if (seenMessageIds.contains(id) || deletedMessageIds.contains(id)
                    || text.isEmpty() || fromUid.isEmpty()) {
                return;
            }
            seenMessageIds.add(id);
            GroupMessage message = new GroupMessage(id, gid, fromUid, fromName, text, ts);
            groupMessages.computeIfAbsent(gid, k -> new ArrayList<>()).add(message);
            persistGroupMessages(gid);
            changed = true;
            if (!fromUid.equals(myUid) && !isGroupMuted(gid)) {
                String groupName = getGroupName(gid);
                String title = groupName.isEmpty() ? fromName : groupName + " \u00b7 " + fromName;
                NotificationHelper.socialMessage(appContext,
                        notificationId(5000, gid), title, text);
            }
        } else if (parts.length == 3 && "event".equals(parts[0])) {
            String gid = parts[1];
            String eventId = parts[2];
            String key = eventKey(gid, eventId);
            if (empty) {
                GroupEvent removed = allEvents.remove(key);
                if (removed != null) {
                    changed = true;
                }
                knownEventIds.remove(key);
                rsvps.remove(key);
                checkins.remove(key);
                eventWindowNotified.remove(key);
                localInside.remove(key);
                notifiedCheckins.removeIf(s -> s.startsWith(key + "/"));
            } else {
                GroupEvent event = parseEvent(gid, eventId, o);
                if (event != null) {
                    boolean isNew = knownEventIds.add(key);
                    allEvents.put(key, event);
                    changed = true;
                    if (isNew && myGroupIds.contains(gid) && !isInitialSync()
                            && !myUid.equals(event.createdBy) && !isGroupMuted(gid)) {
                        String groupName = getGroupName(gid);
                        NotificationHelper.socialEvent(appContext,
                                notificationId(7000, key),
                                appContext.getString(R.string.notif_event_new_title),
                                appContext.getString(R.string.notif_event_new_text,
                                        event.title, groupName));
                    }
                }
            }
        } else if (parts.length == 4 && "rsvp".equals(parts[0])) {
            String gid = parts[1];
            String eventId = parts[2];
            String uid = parts[3];
            String key = eventKey(gid, eventId);
            if (empty) {
                Map<String, Rsvp> map = rsvps.get(key);
                if (map != null && map.remove(uid) != null) {
                    changed = true;
                }
            } else {
                String name = o.optString("name", "Player");
                boolean attending = o.optBoolean("attending", false);
                long ts = o.optLong("ts", System.currentTimeMillis());
                rsvps.computeIfAbsent(key, k -> new HashMap<>())
                        .put(uid, new Rsvp(uid, name, attending, ts));
                changed = true;
            }
        } else if (parts.length == 4 && "checkin".equals(parts[0])) {
            String gid = parts[1];
            String eventId = parts[2];
            String uid = parts[3];
            String key = eventKey(gid, eventId);
            Map<String, Checkin> map = checkins.computeIfAbsent(key, k -> new HashMap<>());
            if (empty) {
                changed = map.remove(uid) != null;
            } else {
                boolean inside = o.optBoolean("inside", false);
                if (!inside) {
                    changed = map.remove(uid) != null;
                } else {
                    String name = o.optString("name", "Player");
                    long ts = o.optLong("ts", System.currentTimeMillis());
                    map.put(uid, new Checkin(uid, name, ts));
                    changed = true;
                    String ckey = key + "/" + uid + "/" + ts;
                    if (!uid.equals(myUid) && myGroupIds.contains(gid) && !isInitialSync()
                            && notifiedCheckins.add(ckey) && !isGroupMuted(gid)) {
                        GroupEvent event = allEvents.get(key);
                        String title = event == null ? "" : event.title;
                        NotificationHelper.socialEvent(appContext,
                                notificationId(10000, key + uid + ts),
                                appContext.getString(R.string.notif_event_member_title, name),
                                appContext.getString(R.string.notif_event_member_text, title));
                    }
                }
            }
        }
        if (changed) {
            notifyChanged();
        }
    }

    private SocialGroup parseGroup(String gid, JSONObject o) {
        String name = o.optString("name", "");
        if (name.isEmpty()) {
            return null;
        }
        String ownerUid = o.optString("ownerUid", "");
        List<GroupMember> members = new ArrayList<>();
        JSONArray array = o.optJSONArray("members");
        if (array != null) {
            for (int i = 0; i < array.length(); i++) {
                JSONObject m = array.optJSONObject(i);
                if (m == null) {
                    continue;
                }
                String uid = m.optString("uid", "");
                if (!uid.isEmpty()) {
                    members.add(new GroupMember(uid, m.optString("name", "Player")));
                }
            }
        }
        if (ownerUid.isEmpty() && !members.isEmpty()) {
            ownerUid = members.get(0).uid;
        }
        return new SocialGroup(gid, name, ownerUid, members);
    }

    private GroupEvent parseEvent(String gid, String id, JSONObject o) {
        String title = o.optString("title", "");
        if (title.isEmpty()) {
            return null;
        }
        long startsAt = o.optLong("startsAt", 0L);
        double lat = o.optDouble("lat", 0.0);
        double lng = o.optDouble("lng", 0.0);
        int radius = Math.max(30, Math.min(5000, o.optInt("radiusMeters", 150)));
        String createdBy = o.optString("createdBy", "");
        String createdByName = o.optString("createdByName", "Player");
        return new GroupEvent(id, gid, title, startsAt, lat, lng, radius,
                createdBy, createdByName);
    }

    private static String eventKey(String gid, String eventId) {
        return gid + "/" + eventId;
    }

    private String threadIdWith(String uidA, String uidB) {
        return uidA.compareTo(uidB) <= 0
                ? "dm_" + uidA + "_" + uidB
                : "dm_" + uidB + "_" + uidA;
    }

    private static int notificationId(int base, String key) {
        int hash = key == null ? 0 : key.hashCode();
        return base + (Math.abs(hash) % 1000);
    }

    private void notifyEventWindow(GroupEvent event) {
        String groupName = getGroupName(event.gid);
        NotificationHelper.socialEvent(appContext,
                notificationId(7000, eventKey(event.gid, event.id)),
                appContext.getString(R.string.notif_event_window_title, event.title),
                appContext.getString(R.string.notif_event_window_text, groupName));
    }
}

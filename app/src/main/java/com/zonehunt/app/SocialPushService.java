package com.zonehunt.app;

import android.app.Notification;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

import com.zonehunt.app.util.NotificationHelper;

/**
 * Keeps the social MQTT connection alive while the app is in the background so
 * incoming direct messages still trigger a notification without a push server.
 */
public final class SocialPushService extends Service {

    public static void ensureRunning(Context context) {
        if (context == null) {
            return;
        }
        try {
            Intent intent = new Intent(context, SocialPushService.class);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent);
            } else {
                context.startService(intent);
            }
        } catch (Exception ignored) {
        }
    }

    @Override
    public void onCreate() {
        super.onCreate();
        NotificationHelper.createChannels(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        try {
            Notification notification = NotificationHelper.buildBackgroundNotification(this);
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NotificationHelper.ID_BACKGROUND, notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING);
            } else {
                startForeground(NotificationHelper.ID_BACKGROUND, notification);
            }
        } catch (Exception ignored) {
        }
        try {
            ((App) getApplication()).social().start();
        } catch (Exception ignored) {
        }
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}

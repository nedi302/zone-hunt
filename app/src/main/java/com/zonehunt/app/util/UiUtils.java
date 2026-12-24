package com.zonehunt.app.util;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.util.TypedValue;
import android.view.View;
import android.view.inputmethod.InputMethodManager;
import android.widget.TextView;

import androidx.core.content.ContextCompat;

import com.zonehunt.app.R;

public final class UiUtils {

    private UiUtils() {
    }

    public static int dp(Context context, float dp) {
        return Math.round(dp * context.getResources().getDisplayMetrics().density);
    }

    public static void hideKeyboard(View view) {
        if (view == null) {
            return;
        }
        InputMethodManager imm = (InputMethodManager) view.getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) {
            imm.hideSoftInputFromWindow(view.getWindowToken(), 0);
        }
    }

    public static void copyToClipboard(Context context, String label, String text) {
        ClipboardManager clipboard = (ClipboardManager) context.getSystemService(Context.CLIPBOARD_SERVICE);
        if (clipboard != null) {
            clipboard.setPrimaryClip(ClipData.newPlainText(label, text));
        }
    }

    public static void vibrate(Context context, long... pattern) {
        Vibrator vibrator = (Vibrator) context.getSystemService(Context.VIBRATOR_SERVICE);
        if (vibrator == null || !vibrator.hasVibrator()) {
            return;
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1));
        } else {
            vibrator.vibrate(pattern, -1);
        }
    }

    public static void pill(TextView view, int backgroundRes, int colorRes) {
        view.setBackgroundResource(backgroundRes);
        view.setTextColor(pillTextColor(view.getContext(), backgroundRes, colorRes));
    }

    /**
     * Container colours need their matching "on" colour so text keeps enough
     * contrast. The passed colour stays as a fallback for custom backgrounds.
     */
    private static int pillTextColor(Context context, int backgroundRes, int fallbackRes) {
        if (backgroundRes == R.drawable.bg_pill_lime
                || backgroundRes == R.drawable.bg_scope_selected) {
            return attrColor(context, com.google.android.material.R.attr.colorOnPrimary);
        }
        if (backgroundRes == R.drawable.bg_pill_lime_soft) {
            return attrColor(context, com.google.android.material.R.attr.colorOnPrimaryContainer);
        }
        if (backgroundRes == R.drawable.bg_pill_mint_soft) {
            return attrColor(context, com.google.android.material.R.attr.colorOnSecondaryContainer);
        }
        if (backgroundRes == R.drawable.bg_pill_orange_soft) {
            return attrColor(context, com.google.android.material.R.attr.colorOnTertiaryContainer);
        }
        if (backgroundRes == R.drawable.bg_pill_red_soft) {
            return attrColor(context, com.google.android.material.R.attr.colorOnErrorContainer);
        }
        if (backgroundRes == R.drawable.bg_pill_neutral
                || backgroundRes == R.drawable.bg_scope_unselected) {
            return attrColor(context, com.google.android.material.R.attr.colorOnSurfaceVariant);
        }
        return ContextCompat.getColor(context, fallbackRes);
    }

    public static int attrColor(Context context, int attr) {
        TypedValue value = new TypedValue();
        if (context.getTheme().resolveAttribute(attr, value, true)) {
            if (value.resourceId != 0) {
                return ContextCompat.getColor(context, value.resourceId);
            }
            return value.data;
        }
        return Color.WHITE;
    }

    public static int onSurface(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorOnSurface);
    }

    public static int onSurfaceVariant(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorOnSurfaceVariant);
    }

    public static int outlineVariant(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorOutlineVariant);
    }

    public static int primary(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorPrimary);
    }

    public static int onPrimary(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorOnPrimary);
    }

    public static int surface(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorSurface);
    }

    public static int surfaceContainerHigh(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorSurfaceContainerHigh);
    }

    public static int surfaceContainerHighest(Context context) {
        return attrColor(context, com.google.android.material.R.attr.colorSurfaceContainerHighest);
    }

    public static void circleBackground(TextView avatar, int strokeColor, int fillColor) {
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(fillColor);
        bg.setStroke(dp(avatar.getContext(), 1.5f), strokeColor);
        avatar.setBackground(bg);
    }

    public static int color(Context c, int res) {
        return ContextCompat.getColor(c, res);
    }

    public static int withAlpha(int color, float alpha) {
        int a = Math.round(Color.alpha(color) * alpha);
        return Color.argb(a, Color.red(color), Color.green(color), Color.blue(color));
    }
}

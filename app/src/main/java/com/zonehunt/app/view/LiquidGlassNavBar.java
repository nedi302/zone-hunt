package com.zonehunt.app.view;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.TimeInterpolator;
import android.animation.ValueAnimator;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.AttributeSet;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewParent;
import android.view.animation.DecelerateInterpolator;
import android.view.animation.OvershootInterpolator;
import android.widget.LinearLayout;

import androidx.annotation.Nullable;

import com.example.liquidglass.LiquidGlassTabBar;
import com.example.liquidglass.LiquidGlassView;

import java.lang.reflect.Field;

/**
 * Liquid glass tab bar with a hold gesture on the selection droplet.
 *
 * <p>The library normally keeps the droplet inside the bar. While the bar is
 * held, this subclass grows the active droplet and lifts it slightly so it
 * rises out of the bar frame, then settles back when the finger is released.</p>
 */
public class LiquidGlassNavBar extends LiquidGlassTabBar {

    private static final long HOLD_DELAY_MS = 300L;
    private static final long HOLD_RETRY_MS = 48L;
    private static final long HOLD_GROW_MS = 240L;
    private static final long HOLD_SHRINK_MS = 180L;
    private static final float HOLD_SCALE = 1.22f;
    private static final float HOLD_LIFT_DP = 5f;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable holdRunnable = this::startHold;
    private final int touchSlop;
    private final float liftPx;

    private LiquidGlassView droplet;
    private LinearLayout tabsRow;
    private Field settleAnimatorField;
    private ValueAnimator holdAnimator;

    private float downX;
    private float baseTranslationY;
    private float currentScale = 1f;
    private float currentLift;
    private boolean pointerDown;
    private boolean horizontalDrag;
    private boolean holdActive;

    public LiquidGlassNavBar(Context context) {
        this(context, null);
    }

    public LiquidGlassNavBar(Context context, @Nullable AttributeSet attrs) {
        this(context, attrs, 0);
    }

    public LiquidGlassNavBar(Context context, @Nullable AttributeSet attrs, int defStyleAttr) {
        super(context, attrs, defStyleAttr);
        touchSlop = ViewConfiguration.get(context).getScaledTouchSlop();
        liftPx = HOLD_LIFT_DP * getResources().getDisplayMetrics().density;

        // The droplet is a child of the bar and must be allowed to overflow it.
        setClipChildren(false);
        setClipToPadding(false);
        // LiquidGlassView installs a hardware layer in its constructor. A
        // hardware layer is exactly as large as the view, so it would clip the
        // scaled/lifted droplet at the bar outline. Without the layer the
        // droplet can overhang the bar; the glass pipeline itself keeps using
        // RenderEffect / its own RenderNode on a hardware canvas.
        setLayerType(View.LAYER_TYPE_NONE, null);

        droplet = reflectView("droplet", LiquidGlassView.class);
        tabsRow = reflectView("tabsRow", LinearLayout.class);
        try {
            settleAnimatorField = LiquidGlassTabBar.class.getDeclaredField("settleAnimator");
            settleAnimatorField.setAccessible(true);
        } catch (NoSuchFieldException ignored) {
            settleAnimatorField = null;
        }
    }

    private <T extends View> T reflectView(String name, Class<T> type) {
        try {
            Field field = LiquidGlassTabBar.class.getDeclaredField(name);
            field.setAccessible(true);
            return type.cast(field.get(this));
        } catch (ReflectiveOperationException | ClassCastException ignored) {
            return null;
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        handler.removeCallbacks(holdRunnable);
        cancelHoldAnimation();
        detachHoldBackdrop();
        super.onDetachedFromWindow();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                pointerDown = true;
                horizontalDrag = false;
                downX = event.getX();
                if (holdActive) {
                    resetHoldNow();
                }
                handler.postDelayed(holdRunnable, HOLD_DELAY_MS);
                break;
            case MotionEvent.ACTION_MOVE:
                if (!horizontalDrag
                        && Math.abs(event.getX() - downX) > touchSlop) {
                    horizontalDrag = true;
                    handler.removeCallbacks(holdRunnable);
                    if (holdActive) {
                        // The library starts its drag scaling on the next move.
                        // Drop the lift first so it does not stick to the droplet.
                        resetHoldNow();
                    }
                }
                break;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL:
                pointerDown = false;
                handler.removeCallbacks(holdRunnable);
                if (holdActive) {
                    handleHoldRelease(event);
                    return true;
                }
                break;
            default:
                break;
        }
        return super.onTouchEvent(event);
    }

    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        super.onLayout(changed, left, top, right, bottom);
        if (holdActive && droplet != null) {
            // A layout pass re-syncs the droplet; restore the lifted state.
            baseTranslationY = droplet.getTranslationY();
            applyHoldTransform(currentScale, currentLift);
        }
    }

    private void startHold() {
        if (!pointerDown || horizontalDrag || holdActive || droplet == null) {
            return;
        }
        if (isSettleRunning()) {
            // Let a running tab-switch animation finish first; otherwise its
            // update listener would overwrite the hold transform.
            handler.postDelayed(holdRunnable, HOLD_RETRY_MS);
            return;
        }
        holdActive = true;
        baseTranslationY = droplet.getTranslationY();
        currentScale = droplet.getScaleX();
        currentLift = 0f;
        attachHoldBackdrop();
        animateHold(HOLD_SCALE, -liftPx, HOLD_GROW_MS,
                new OvershootInterpolator(1.1f), false);
        performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK);
    }

    /**
     * While the droplet overhangs the bar its normal backdrop (the bar itself)
     * would be transparent outside the frame and render black. Capture the
     * whole content view instead, but only for the duration of the hold.
     */
    private void attachHoldBackdrop() {
        ViewParent parent = getParent();
        if (droplet != null && parent instanceof View) {
            droplet.setBackdropSource((View) parent);
        }
    }

    private void detachHoldBackdrop() {
        if (droplet != null) {
            droplet.setBackdropSource(null);
        }
    }

    private boolean isSettleRunning() {
        if (settleAnimatorField == null) {
            return false;
        }
        try {
            ValueAnimator animator = (ValueAnimator) settleAnimatorField.get(this);
            return animator != null && animator.isRunning();
        } catch (IllegalAccessException ignored) {
            return false;
        }
    }

    private void handleHoldRelease(MotionEvent event) {
        if (event.getActionMasked() == MotionEvent.ACTION_UP) {
            int index = tabIndexAt(event.getX());
            if (index != getSelectedIndex()) {
                resetHoldNow();
                setSelectedIndex(index);
                return;
            }
        }
        animateHold(1f, 0f, HOLD_SHRINK_MS,
                new DecelerateInterpolator(1.6f), true);
    }

    private void animateHold(float targetScale, float targetLift, long duration,
                             TimeInterpolator interpolator, boolean finishHold) {
        if (droplet == null) {
            return;
        }
        cancelHoldAnimation();
        final float startScale = droplet.getScaleX();
        final float startLift = currentLift;
        ValueAnimator animator = ValueAnimator.ofFloat(0f, 1f);
        animator.setDuration(duration);
        animator.setInterpolator(interpolator);
        animator.addUpdateListener(animation -> {
            float t = (float) animation.getAnimatedValue();
            currentScale = startScale + (targetScale - startScale) * t;
            currentLift = startLift + (targetLift - startLift) * t;
            applyHoldTransform(currentScale, currentLift);
        });
        animator.addListener(new AnimatorListenerAdapter() {
            private boolean canceled;

            @Override
            public void onAnimationCancel(Animator animation) {
                canceled = true;
            }

            @Override
            public void onAnimationEnd(Animator animation) {
                if (holdAnimator == animation) {
                    holdAnimator = null;
                }
                if (!canceled && finishHold) {
                    resetHoldNow();
                }
            }
        });
        holdAnimator = animator;
        animator.start();
    }

    private void cancelHoldAnimation() {
        if (holdAnimator != null) {
            holdAnimator.cancel();
            holdAnimator = null;
        }
    }

    private void resetHoldNow() {
        cancelHoldAnimation();
        holdActive = false;
        currentScale = 1f;
        currentLift = 0f;
        if (droplet != null) {
            droplet.setScaleX(1f);
            droplet.setScaleY(1f);
            droplet.setTranslationY(baseTranslationY);
            droplet.invalidate();
        }
        detachHoldBackdrop();
    }

    private void applyHoldTransform(float scale, float lift) {
        if (droplet == null) {
            return;
        }
        droplet.setScaleX(scale);
        droplet.setScaleY(scale);
        droplet.setTranslationY(baseTranslationY + lift);
        droplet.invalidate();
    }

    private int tabIndexAt(float x) {
        if (tabsRow == null || tabsRow.getChildCount() == 0) {
            return getSelectedIndex();
        }
        float local = x - tabsRow.getLeft();
        for (int i = 0; i < tabsRow.getChildCount(); i++) {
            if (local < tabsRow.getChildAt(i).getRight()) {
                return i;
            }
        }
        return tabsRow.getChildCount() - 1;
    }
}

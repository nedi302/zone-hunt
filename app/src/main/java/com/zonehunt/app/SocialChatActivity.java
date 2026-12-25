package com.zonehunt.app;

import android.content.Intent;
import android.os.Bundle;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AppCompatActivity;

import com.google.android.material.button.MaterialButton;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import com.google.android.material.switchmaterial.SwitchMaterial;

import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import com.zonehunt.app.net.SocialClient;
import com.zonehunt.app.util.UiUtils;

public class SocialChatActivity extends AppCompatActivity {

    public static final String EXTRA_MODE = "chat_mode";
    public static final String EXTRA_ID = "chat_id";
    public static final String EXTRA_TITLE = "chat_title";

    private SocialClient social;
    private boolean groupMode;
    private String targetId;
    private EditText input;
    private ScrollView scroll;
    private LinearLayout messages;
    private SwitchMaterial switchMute;
    private String signature = "";

    private final Runnable listener = this::render;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_social_chat);
        social = ((App) getApplication()).social();
        Intent intent = getIntent();
        groupMode = "group".equals(intent.getStringExtra(EXTRA_MODE));
        targetId = intent.getStringExtra(EXTRA_ID);
        if (targetId == null) {
            targetId = "";
        }
        String title = intent.getStringExtra(EXTRA_TITLE);
        ((TextView) findViewById(R.id.txtChatTitle)).setText(title == null ? "" : title);
        input = findViewById(R.id.inputChatMessage);
        scroll = findViewById(R.id.chatScroll);
        messages = findViewById(R.id.chatMessages);
        switchMute = findViewById(R.id.switchChatMute);
        findViewById(R.id.btnChatBack).setOnClickListener(v -> finish());
        findViewById(R.id.btnChatSend).setOnClickListener(v -> send());

        switchMute.setChecked(groupMode
                ? social.isGroupMuted(targetId)
                : social.isDMMuted(social.threadIdFor(targetId)));
        switchMute.setOnCheckedChangeListener((buttonView, isChecked) -> {
            if (groupMode) {
                social.setGroupMuted(targetId, isChecked);
            } else {
                social.setDMMuted(social.threadIdFor(targetId), isChecked);
            }
            Toast.makeText(this, isChecked ? R.string.social_mute_on : R.string.social_mute_off,
                    Toast.LENGTH_SHORT).show();
        });
    }

    @Override
    protected void onStart() {
        super.onStart();
        social.addListener(listener);
        render();
    }

    @Override
    protected void onStop() {
        social.removeListener(listener);
        super.onStop();
    }

    private void send() {
        String text = input.getText() == null ? "" : input.getText().toString().trim();
        if (TextUtils.isEmpty(text)) {
            return;
        }
        boolean sent = groupMode
                ? social.sendGroupMessage(targetId, text)
                : social.sendDM(targetId, text);
        if (!sent) {
            Toast.makeText(this, R.string.social_offline, Toast.LENGTH_SHORT).show();
            return;
        }
        input.setText("");
        render();
    }

    private void render() {
        List<SocialClient.DirectMessage> dm = groupMode
                ? null : social.getDirectMessages(targetId);
        List<SocialClient.GroupMessage> gm = groupMode
                ? social.getGroupMessages(targetId) : null;
        String myUid = social.getMyUid();
        StringBuilder sig = new StringBuilder();
        if (groupMode) {
            for (SocialClient.GroupMessage m : gm) {
                sig.append(m.id).append('|');
            }
        } else {
            for (SocialClient.DirectMessage m : dm) {
                sig.append(m.id).append('|');
            }
        }
        if (sig.toString().equals(signature)) {
            return;
        }
        signature = sig.toString();
        messages.removeAllViews();
        DateFormat time = DateFormat.getTimeInstance(DateFormat.SHORT, Locale.getDefault());
        if (groupMode) {
            if (gm.isEmpty()) {
                addEmpty();
            }
            for (SocialClient.GroupMessage m : gm) {
                boolean mine = m.fromUid.equals(myUid);
                String meta = (mine ? getString(R.string.you) : m.fromName)
                        + " · " + time.format(new Date(m.ts));
                addBubble(meta, m.text, mine, m.id);
            }
        } else {
            if (dm.isEmpty()) {
                addEmpty();
            }
            for (SocialClient.DirectMessage m : dm) {
                boolean mine = m.fromUid.equals(myUid);
                addBubble(time.format(new Date(m.ts)), m.text, mine, m.id);
            }
        }
        scroll.post(() -> scroll.fullScroll(View.FOCUS_DOWN));
    }

    private void addEmpty() {
        TextView empty = new TextView(this);
        empty.setText(R.string.chat_empty);
        empty.setTextColor(UiUtils.onSurfaceVariant(this));
        empty.setTextSize(13f);
        empty.setGravity(Gravity.CENTER);
        empty.setPadding(0, UiUtils.dp(this, 32), 0, UiUtils.dp(this, 32));
        messages.addView(empty);
    }

    private void addBubble(String meta, String text, boolean mine, String messageId) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL | (mine ? Gravity.END : Gravity.START));
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowLp.bottomMargin = UiUtils.dp(this, 8);
        row.setLayoutParams(rowLp);

        ImageButton options = new ImageButton(this);
        options.setImageResource(R.drawable.ic_more);
        options.setBackgroundResource(R.drawable.bg_soft_field);
        options.setColorFilter(UiUtils.onSurfaceVariant(this));
        options.setContentDescription(getString(R.string.chat_message_actions));
        options.setPadding(UiUtils.dp(this, 6), UiUtils.dp(this, 6),
                UiUtils.dp(this, 6), UiUtils.dp(this, 6));
        LinearLayout.LayoutParams optionsLp = new LinearLayout.LayoutParams(
                UiUtils.dp(this, 34), UiUtils.dp(this, 34));
        if (mine) {
            optionsLp.setMarginEnd(UiUtils.dp(this, 4));
        } else {
            optionsLp.setMarginStart(UiUtils.dp(this, 4));
        }
        options.setOnClickListener(v -> showMessageMenu(mine, messageId));

        TextView bubble = new TextView(this);
        bubble.setText(meta + "\n" + text);
        bubble.setTextSize(14f);
        bubble.setTextColor(UiUtils.onSurface(this));
        bubble.setBackgroundResource(mine
                ? R.drawable.bg_pill_lime_soft : R.drawable.bg_soft_field);
        bubble.setPadding(UiUtils.dp(this, 12), UiUtils.dp(this, 8),
                UiUtils.dp(this, 12), UiUtils.dp(this, 8));
        bubble.setMaxWidth(UiUtils.dp(this, 270));
        bubble.setOnLongClickListener(v -> {
            showMessageMenu(mine, messageId);
            return true;
        });
        if (mine) {
            row.addView(options, optionsLp);
            row.addView(bubble);
        } else {
            row.addView(bubble);
            row.addView(options, optionsLp);
        }
        messages.addView(row);
    }

    private void showMessageMenu(boolean mine, String messageId) {
        List<String> labels = new ArrayList<>();
        labels.add(getString(R.string.chat_delete_for_me));
        if (mine) {
            labels.add(getString(R.string.chat_delete_for_everyone));
        }
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.chat_message_actions)
                .setItems(labels.toArray(new String[0]), (dialog, which) -> {
                    boolean forEveryone = mine && which == 1;
                    if (forEveryone) {
                        confirmDeleteForEveryone(messageId);
                    } else {
                        deleteMessage(messageId, false);
                    }
                })
                .setNegativeButton(R.string.cancel, null)
                .show();
    }

    private void confirmDeleteForEveryone(String messageId) {
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.chat_delete_confirm_title)
                .setMessage(R.string.chat_delete_for_everyone_message)
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.chat_delete_for_everyone,
                        (dialog, which) -> deleteMessage(messageId, true))
                .show();
    }

    private void deleteMessage(String messageId, boolean forEveryone) {
        if (forEveryone && !social.isConnected()) {
            Toast.makeText(this, R.string.social_offline, Toast.LENGTH_SHORT).show();
            return;
        }
        boolean deleted = groupMode
                ? social.deleteGroupMessage(targetId, messageId, forEveryone)
                : social.deleteDirectMessage(targetId, messageId, forEveryone);
        if (deleted) {
            Toast.makeText(this, R.string.chat_message_deleted, Toast.LENGTH_SHORT).show();
            render();
        } else {
            Toast.makeText(this, R.string.chat_delete_failed, Toast.LENGTH_SHORT).show();
        }
    }
}

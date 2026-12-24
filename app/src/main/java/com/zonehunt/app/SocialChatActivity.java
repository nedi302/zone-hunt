package com.zonehunt.app;

import android.content.Intent;
import android.os.Bundle;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AppCompatActivity;

import com.google.android.material.button.MaterialButton;
import com.google.android.material.switchmaterial.SwitchMaterial;

import java.text.DateFormat;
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
                addBubble(meta, m.text, mine);
            }
        } else {
            if (dm.isEmpty()) {
                addEmpty();
            }
            for (SocialClient.DirectMessage m : dm) {
                boolean mine = m.fromUid.equals(myUid);
                addBubble(time.format(new Date(m.ts)), m.text, mine);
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

    private void addBubble(String meta, String text, boolean mine) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(mine ? Gravity.END : Gravity.START);
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowLp.bottomMargin = UiUtils.dp(this, 8);
        row.setLayoutParams(rowLp);

        TextView bubble = new TextView(this);
        bubble.setText(meta + "\n" + text);
        bubble.setTextSize(14f);
        bubble.setTextColor(UiUtils.onSurface(this));
        bubble.setBackgroundResource(mine
                ? R.drawable.bg_pill_lime_soft : R.drawable.bg_soft_field);
        bubble.setPadding(UiUtils.dp(this, 12), UiUtils.dp(this, 8),
                UiUtils.dp(this, 12), UiUtils.dp(this, 8));
        bubble.setMaxWidth(UiUtils.dp(this, 280));
        row.addView(bubble);
        messages.addView(row);
    }
}

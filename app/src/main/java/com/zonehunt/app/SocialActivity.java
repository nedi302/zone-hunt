package com.zonehunt.app;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputFilter;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.ContextCompat;

import com.google.android.material.button.MaterialButton;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;

import org.osmdroid.tileprovider.tilesource.TileSourceFactory;
import org.osmdroid.util.GeoPoint;
import org.osmdroid.views.MapView;
import org.osmdroid.views.overlay.Marker;
import org.osmdroid.views.overlay.Polygon;

import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

import com.zonehunt.app.net.SocialClient;
import com.zonehunt.app.util.UiUtils;

/**
 * Friends, groups and the group events tab. All state lives in the shared
 * {@link SocialClient} so it survives navigation between screens.
 */
public class SocialActivity extends AppCompatActivity {

    private static final int TAB_FRIENDS = 0;
    private static final int TAB_GROUPS = 1;
    private static final int TAB_EVENTS = 2;

    private SocialClient social;
    private LinearLayout content;
    private TextView txtConnection;
    private TextView tabFriends;
    private TextView tabGroups;
    private TextView tabEvents;
    private TextView txtCodeInfo;
    private ActivityResultLauncher<String[]> permissionLauncher;
    private int selectedTab = TAB_FRIENDS;
    private String lastCode = "";
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final List<MapView> eventMaps = new ArrayList<>();
    private boolean resumed;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!resumed) {
                return;
            }
            updateCodeInfo();
            String active = social.getFriendCode();
            if (!active.equals(lastCode)) {
                render();
            }
            handler.postDelayed(this, 1000L);
        }
    };

    private final Runnable listener = this::render;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_social);
        social = ((App) getApplication()).social();
        content = findViewById(R.id.socialContent);
        txtConnection = findViewById(R.id.txtSocialConnection);
        tabFriends = findViewById(R.id.tabFriends);
        tabGroups = findViewById(R.id.tabGroups);
        tabEvents = findViewById(R.id.tabEvents);
        findViewById(R.id.btnSocialBack).setOnClickListener(v -> finish());
        tabFriends.setOnClickListener(v -> selectTab(TAB_FRIENDS));
        tabGroups.setOnClickListener(v -> selectTab(TAB_GROUPS));
        tabEvents.setOnClickListener(v -> selectTab(TAB_EVENTS));
        selectTab(TAB_FRIENDS);

        permissionLauncher = registerForActivityResult(
                new ActivityResultContracts.RequestMultiplePermissions(), result -> {
                    boolean fine = Boolean.TRUE.equals(
                            result.get(Manifest.permission.ACCESS_FINE_LOCATION));
                    if (fine) {
                        social.startLocationTracking();
                    }
                });
        List<String> needed = new ArrayList<>();
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION)
                != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.ACCESS_FINE_LOCATION);
            needed.add(Manifest.permission.ACCESS_COARSE_LOCATION);
        }
        if (android.os.Build.VERSION.SDK_INT >= 33
                && ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS);
        }
        if (!needed.isEmpty()) {
            permissionLauncher.launch(needed.toArray(new String[0]));
        }
    }

    @Override
    protected void onStart() {
        super.onStart();
        social.addListener(listener);
        render();
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        for (MapView map : eventMaps) {
            map.onResume();
        }
        handler.post(tick);
    }

    @Override
    protected void onPause() {
        resumed = false;
        handler.removeCallbacks(tick);
        for (MapView map : eventMaps) {
            map.onPause();
        }
        super.onPause();
    }

    @Override
    protected void onStop() {
        social.removeListener(listener);
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        detachEventMaps();
        super.onDestroy();
    }

    private void selectTab(int tab) {
        selectedTab = tab;
        styleTab(tabFriends, tab == TAB_FRIENDS);
        styleTab(tabGroups, tab == TAB_GROUPS);
        styleTab(tabEvents, tab == TAB_EVENTS);
        render();
    }

    private void styleTab(TextView tab, boolean selected) {
        tab.setBackgroundResource(selected ? R.drawable.bg_pill_lime_soft : R.drawable.bg_soft_field);
        tab.setTextColor(selected
                ? UiUtils.attrColor(this, com.google.android.material.R.attr.colorOnPrimaryContainer)
                : UiUtils.onSurfaceVariant(this));
    }

    private void render() {
        if (content == null || social == null) {
            return;
        }
        txtConnection.setText(social.isConnected()
                ? R.string.social_connected : R.string.social_connecting);
        txtConnection.setTextColor(social.isConnected()
                ? ContextCompat.getColor(this, R.color.mint)
                : UiUtils.onSurfaceVariant(this));
        lastCode = social.getFriendCode();
        detachEventMaps();
        content.removeAllViews();
        if (selectedTab == TAB_FRIENDS) {
            renderFriends();
        } else if (selectedTab == TAB_GROUPS) {
            renderGroups();
        } else {
            renderEvents();
        }
    }

    // ------------------------------------------------------------------
    // Views & styling helpers
    // ------------------------------------------------------------------

    private int dp(float value) {
        return UiUtils.dp(this, value);
    }

    private LinearLayout card() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setBackgroundResource(R.drawable.bg_card);
        box.setPadding(dp(16), dp(15), dp(16), dp(15));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(12);
        box.setLayoutParams(lp);
        return box;
    }

    private TextView heading(String text) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextColor(UiUtils.onSurfaceVariant(this));
        view.setTextSize(10f);
        view.setAllCaps(true);
        view.setLetterSpacing(0.14f);
        view.setPadding(0, 0, 0, dp(6));
        return view;
    }

    private TextView title(String text, int color) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextColor(color);
        view.setTextSize(17f);
        view.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
        return view;
    }

    private TextView body(String text) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextColor(UiUtils.onSurfaceVariant(this));
        view.setTextSize(13f);
        view.setLineSpacing(0, 1.1f);
        return view;
    }

    private EditText input(String hint) {
        EditText edit = new EditText(this);
        edit.setHint(hint);
        edit.setTextColor(UiUtils.onSurface(this));
        edit.setHintTextColor(UiUtils.onSurfaceVariant(this));
        edit.setTextSize(15f);
        edit.setBackgroundResource(R.drawable.bg_soft_field);
        edit.setPadding(dp(14), dp(11), dp(14), dp(11));
        edit.setSingleLine(true);
        edit.setFilters(new InputFilter[]{new InputFilter.LengthFilter(60)});
        return edit;
    }

    private MaterialButton button(String text, boolean primary) {
        MaterialButton b = new MaterialButton(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextSize(13f);
        b.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);
        b.setCornerRadius(dp(14));
        b.setInsetTop(0);
        b.setInsetBottom(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        b.setPadding(dp(12), dp(8), dp(12), dp(8));
        if (primary) {
            b.setBackgroundTintList(ColorStateList.valueOf(UiUtils.primary(this)));
            b.setTextColor(UiUtils.onPrimary(this));
        } else {
            b.setBackgroundTintList(ColorStateList.valueOf(UiUtils.surfaceContainerHigh(this)));
            b.setTextColor(UiUtils.onSurface(this));
            b.setStrokeColor(ColorStateList.valueOf(UiUtils.outlineVariant(this)));
            b.setStrokeWidth(dp(1));
        }
        return b;
    }

    private LinearLayout row() {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        return row;
    }

    private void addAction(LinearLayout row, MaterialButton button, boolean weight) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                weight ? 0 : ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, weight ? 1f : 0f);
        lp.setMarginStart(dp(6));
        row.addView(button, lp);
    }

    private void spacer(LinearLayout parent) {
        View v = new View(this);
        parent.addView(v, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(8)));
    }

    // ------------------------------------------------------------------
    // Friends
    // ------------------------------------------------------------------

    private void renderFriends() {
        // My code
        LinearLayout codeCard = card();
        codeCard.addView(heading(getString(R.string.social_my_code)));
        String code = social.getFriendCode();
        TextView txtCode = new TextView(this);
        txtCode.setText(code.isEmpty() ? getString(R.string.social_code_expired_or_none) : code);
        txtCode.setTextColor(code.isEmpty() ? UiUtils.onSurfaceVariant(this)
                : ContextCompat.getColor(this, R.color.mint));
        txtCode.setTextSize(code.isEmpty() ? 15f : 28f);
        txtCode.setTypeface(android.graphics.Typeface.MONOSPACE, android.graphics.Typeface.BOLD);
        txtCode.setLetterSpacing(code.isEmpty() ? 0f : 0.12f);
        txtCode.setTextIsSelectable(!code.isEmpty());
        codeCard.addView(txtCode);
        txtCodeInfo = new TextView(this);
        txtCodeInfo.setTextColor(UiUtils.onSurfaceVariant(this));
        txtCodeInfo.setTextSize(12f);
        txtCodeInfo.setPadding(0, dp(4), 0, 0);
        codeCard.addView(txtCodeInfo);
        updateCodeInfo();
        TextView codeNote = body(getString(R.string.social_code_note));
        codeNote.setPadding(0, dp(6), 0, dp(10));
        codeCard.addView(codeNote);
        MaterialButton btnCode = button(getString(code.isEmpty()
                ? R.string.social_code_create : R.string.social_code_regenerate), true);
        btnCode.setOnClickListener(v -> {
            social.createFriendCode(true);
            Toast.makeText(this, R.string.social_code_created, Toast.LENGTH_SHORT).show();
            render();
        });
        codeCard.addView(btnCode);
        content.addView(codeCard);

        // Add friend by code
        LinearLayout addCard = card();
        addCard.addView(heading(getString(R.string.social_add_friend)));
        EditText inputCode = input(getString(R.string.social_code_hint));
        inputCode.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
        inputCode.setFilters(new InputFilter[]{new InputFilter.LengthFilter(8),
                new InputFilter.AllCaps()});
        addCard.addView(inputCode);
        MaterialButton btnAdd = button(getString(R.string.social_add_friend_action), true);
        LinearLayout.LayoutParams addLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        addLp.topMargin = dp(8);
        addCard.addView(btnAdd, addLp);
        btnAdd.setOnClickListener(v -> {
            UiUtils.hideKeyboard(inputCode);
            final String raw = inputCode.getText() == null ? "" : inputCode.getText().toString();
            btnAdd.setEnabled(false);
            social.lookupAndRequest(raw, (error, name) -> {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                btnAdd.setEnabled(true);
                if (error == SocialClient.LOOKUP_OK) {
                    Toast.makeText(this, getString(R.string.social_request_sent, name),
                            Toast.LENGTH_LONG).show();
                    inputCode.setText("");
                    render();
                } else if (error == SocialClient.LOOKUP_INVALID) {
                    Toast.makeText(this, R.string.social_code_invalid, Toast.LENGTH_SHORT).show();
                } else if (error == SocialClient.LOOKUP_EXPIRED) {
                    Toast.makeText(this, R.string.social_code_lookup_expired, Toast.LENGTH_LONG).show();
                } else if (error == SocialClient.LOOKUP_SELF) {
                    Toast.makeText(this, R.string.social_code_self, Toast.LENGTH_SHORT).show();
                } else if (error == SocialClient.LOOKUP_NETWORK) {
                    Toast.makeText(this, R.string.social_offline, Toast.LENGTH_SHORT).show();
                } else {
                    Toast.makeText(this, R.string.social_code_not_found, Toast.LENGTH_LONG).show();
                }
            });
        });
        content.addView(addCard);

        // Incoming requests
        List<SocialClient.FriendRequest> requests = social.getRequests();
        LinearLayout reqCard = card();
        reqCard.addView(heading(getString(R.string.social_requests)));
        if (requests.isEmpty()) {
            reqCard.addView(body(getString(R.string.social_no_requests)));
        } else {
            for (SocialClient.FriendRequest req : requests) {
                LinearLayout row = row();
                TextView name = title(req.name, UiUtils.onSurface(this));
                row.addView(name, new LinearLayout.LayoutParams(0,
                        ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                MaterialButton accept = button(getString(R.string.social_accept), true);
                accept.setOnClickListener(v -> social.acceptRequest(req));
                addAction(row, accept, false);
                MaterialButton decline = button(getString(R.string.social_decline), false);
                decline.setOnClickListener(v -> social.declineRequest(req));
                addAction(row, decline, false);
                reqCard.addView(row);
                if (req != requests.get(requests.size() - 1)) {
                    spacer(reqCard);
                }
            }
        }
        content.addView(reqCard);

        // Friends
        List<SocialClient.Friend> friends = social.getFriends();
        LinearLayout friendsCard = card();
        friendsCard.addView(heading(getString(R.string.social_friends)));
        if (friends.isEmpty()) {
            friendsCard.addView(body(getString(R.string.social_no_friends)));
        } else {
            for (SocialClient.Friend friend : friends) {
                LinearLayout row = row();
                TextView name = title(friend.name, UiUtils.onSurface(this));
                row.addView(name, new LinearLayout.LayoutParams(0,
                        ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                MaterialButton chat = button(getString(R.string.chat_title), true);
                chat.setOnClickListener(v -> openChat("dm", friend.uid, friend.name));
                addAction(row, chat, false);
                MaterialButton remove = button(getString(R.string.social_remove), false);
                remove.setOnClickListener(v -> new MaterialAlertDialogBuilder(this)
                        .setTitle(R.string.social_remove_friend_title)
                        .setMessage(getString(R.string.social_remove_friend_message, friend.name))
                        .setNegativeButton(R.string.cancel, null)
                        .setPositiveButton(R.string.social_remove, (d, w) -> social.removeFriend(friend))
                        .show());
                addAction(row, remove, false);
                friendsCard.addView(row);
                if (friend != friends.get(friends.size() - 1)) {
                    spacer(friendsCard);
                }
            }
        }
        content.addView(friendsCard);
    }

    private void updateCodeInfo() {
        if (txtCodeInfo == null || social == null) {
            return;
        }
        String code = social.getFriendCode();
        if (code.isEmpty()) {
            txtCodeInfo.setText(R.string.social_code_expired);
            return;
        }
        long remaining = Math.max(0L, social.getFriendCodeExpiresAt() - System.currentTimeMillis());
        long seconds = remaining / 1000L;
        String clock = String.format(Locale.getDefault(), "%02d:%02d",
                seconds / 60L, seconds % 60L);
        txtCodeInfo.setText(getString(R.string.social_code_expires_in, clock));
    }

    // ------------------------------------------------------------------
    // Groups
    // ------------------------------------------------------------------

    private void renderGroups() {
        List<SocialClient.Friend> friends = social.getFriends();
        LinearLayout createCard = card();
        createCard.addView(heading(getString(R.string.social_create_group)));
        EditText inputName = input(getString(R.string.social_group_name_hint));
        createCard.addView(inputName);
        TextView hint = body(getString(R.string.social_pick_friends));
        hint.setPadding(0, dp(10), 0, dp(2));
        createCard.addView(hint);
        List<CheckBox> checks = new ArrayList<>();
        List<SocialClient.Friend> checkFriends = new ArrayList<>();
        if (friends.isEmpty()) {
            createCard.addView(body(getString(R.string.social_no_friends_hint)));
        } else {
            for (SocialClient.Friend friend : friends) {
                CheckBox check = new CheckBox(this);
                check.setText(friend.name);
                check.setTextColor(UiUtils.onSurface(this));
                check.setTextSize(14f);
                check.setTag(friend.uid);
                createCard.addView(check);
                checks.add(check);
                checkFriends.add(friend);
            }
        }
        MaterialButton create = button(getString(R.string.social_create_group_action), true);
        LinearLayout.LayoutParams createLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        createLp.topMargin = dp(10);
        createCard.addView(create, createLp);
        create.setOnClickListener(v -> {
            String name = inputName.getText() == null ? "" : inputName.getText().toString().trim();
            if (name.isEmpty()) {
                Toast.makeText(this, R.string.social_group_name_required, Toast.LENGTH_SHORT).show();
                return;
            }
            List<SocialClient.Friend> selected = new ArrayList<>();
            for (int i = 0; i < checks.size(); i++) {
                if (checks.get(i).isChecked()) {
                    selected.add(checkFriends.get(i));
                }
            }
            UiUtils.hideKeyboard(inputName);
            SocialClient.SocialGroup group = social.createGroup(name, selected);
            if (group == null) {
                Toast.makeText(this, R.string.social_offline, Toast.LENGTH_SHORT).show();
            } else {
                inputName.setText("");
                render();
            }
        });
        content.addView(createCard);

        List<SocialClient.SocialGroup> groups = social.getGroups();
        LinearLayout listCard = card();
        listCard.addView(heading(getString(R.string.social_my_groups)));
        if (groups.isEmpty()) {
            listCard.addView(body(getString(R.string.social_no_groups)));
        } else {
            for (int i = 0; i < groups.size(); i++) {
                SocialClient.SocialGroup group = groups.get(i);
                LinearLayout groupCard = new LinearLayout(this);
                groupCard.setOrientation(LinearLayout.VERTICAL);
                groupCard.setBackgroundResource(R.drawable.bg_soft_field);
                groupCard.setPadding(dp(12), dp(12), dp(12), dp(12));
                groupCard.addView(title(group.name, UiUtils.onSurface(this)));
                StringBuilder names = new StringBuilder();
                for (SocialClient.GroupMember member : group.members) {
                    if (names.length() > 0) {
                        names.append(", ");
                    }
                    names.append(member.uid.equals(social.getMyUid())
                            ? getString(R.string.you) : member.name);
                }
                TextView members = body(getString(R.string.social_group_members,
                        group.members.size(), names.toString()));
                members.setPadding(0, dp(3), 0, dp(8));
                groupCard.addView(members);

                LinearLayout actions = row();
                MaterialButton chat = button(getString(R.string.social_group_chat), true);
                chat.setOnClickListener(v -> openChat("group", group.gid, group.name));
                addAction(actions, chat, true);
                MaterialButton events = button(getString(R.string.social_tab_events), false);
                events.setOnClickListener(v -> {
                    selectedTab = TAB_EVENTS;
                    styleTab(tabFriends, false);
                    styleTab(tabGroups, false);
                    styleTab(tabEvents, true);
                    render();
                });
                addAction(actions, events, true);
                groupCard.addView(actions);

                LinearLayout actions2 = row();
                actions2.setPadding(0, dp(6), 0, 0);
                MaterialButton add = button(getString(R.string.social_add_member), false);
                add.setOnClickListener(v -> showAddMemberDialog(group));
                addAction(actions2, add, true);
                boolean owner = group.ownerUid.equals(social.getMyUid());
                MaterialButton leave = button(getString(owner
                        ? R.string.social_delete_group : R.string.social_leave_group), false);
                leave.setOnClickListener(v -> new MaterialAlertDialogBuilder(this)
                        .setTitle(owner ? R.string.social_delete_group : R.string.social_leave_group)
                        .setMessage(owner
                                ? getString(R.string.social_delete_group_message, group.name)
                                : getString(R.string.social_leave_group_message, group.name))
                        .setNegativeButton(R.string.cancel, null)
                        .setPositiveButton(owner ? R.string.social_delete_group
                                : R.string.social_leave_group, (d, w) -> {
                            if (owner) {
                                social.deleteGroup(group);
                            } else {
                                social.leaveGroup(group);
                            }
                        })
                        .show());
                addAction(actions2, leave, true);
                groupCard.addView(actions2);

                listCard.addView(groupCard, new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
                if (i < groups.size() - 1) {
                    View gap = new View(this);
                    LinearLayout.LayoutParams gapLp = new LinearLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT, dp(8));
                    listCard.addView(gap, gapLp);
                }
            }
        }
        content.addView(listCard);
    }

    private void showAddMemberDialog(SocialClient.SocialGroup group) {
        Set<String> memberIds = new HashSet<>();
        for (SocialClient.GroupMember member : group.members) {
            memberIds.add(member.uid);
        }
        final List<SocialClient.Friend> candidates = new ArrayList<>();
        for (SocialClient.Friend friend : social.getFriends()) {
            if (!memberIds.contains(friend.uid)) {
                candidates.add(friend);
            }
        }
        if (candidates.isEmpty()) {
            Toast.makeText(this, R.string.social_no_more_friends, Toast.LENGTH_SHORT).show();
            return;
        }
        CharSequence[] labels = new CharSequence[candidates.size()];
        for (int i = 0; i < candidates.size(); i++) {
            labels[i] = candidates.get(i).name;
        }
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.social_add_member)
                .setItems(labels, (dialog, which) -> social.addGroupMember(group, candidates.get(which)))
                .setNegativeButton(R.string.cancel, null)
                .show();
    }

    private void openChat(String mode, String id, String name) {
        Intent intent = new Intent(this, SocialChatActivity.class);
        intent.putExtra(SocialChatActivity.EXTRA_MODE, mode);
        intent.putExtra(SocialChatActivity.EXTRA_ID, id);
        intent.putExtra(SocialChatActivity.EXTRA_TITLE, name);
        startActivity(intent);
    }

    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    private void renderEvents() {
        LinearLayout top = card();
        top.addView(heading(getString(R.string.social_events_title)));
        top.addView(body(getString(R.string.social_events_note)));
        MaterialButton create = button(getString(R.string.social_event_new), true);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(10);
        top.addView(create, lp);
        create.setOnClickListener(v -> {
            if (social.getGroups().isEmpty()) {
                Toast.makeText(this, R.string.social_no_groups, Toast.LENGTH_SHORT).show();
                return;
            }
            startActivity(new Intent(this, EventEditActivity.class));
        });
        content.addView(top);

        List<SocialClient.GroupEvent> events = social.getEvents();
        if (events.isEmpty()) {
            LinearLayout empty = card();
            empty.addView(body(getString(R.string.social_no_events)));
            content.addView(empty);
            return;
        }
        long now = System.currentTimeMillis();
        DateFormat dateFormat = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT);
        for (SocialClient.GroupEvent event : events) {
            LinearLayout eventCard = card();
            eventCard.addView(title(event.title, UiUtils.onSurface(this)));
            String groupName = social.getGroupName(event.gid);
            TextView meta = body(getString(R.string.social_event_group) + ": " + groupName);
            meta.setPadding(0, dp(3), 0, 0);
            eventCard.addView(meta);
            TextView when = body(dateFormat.format(new Date(event.startsAt))
                    + "  ·  " + Math.round(event.lat * 10000.0) / 10000.0 + ", "
                    + Math.round(event.lng * 10000.0) / 10000.0
                    + "  ·  " + event.radiusMeters + " m");
            eventCard.addView(when);

            FrameLayout mapHolder = new FrameLayout(this);
            mapHolder.setBackgroundResource(R.drawable.bg_soft_field);
            mapHolder.setClipToOutline(true);
            mapHolder.addView(createEventMap(event), new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            View mapTap = new View(this);
            mapTap.setContentDescription(getString(R.string.social_event_map_desc, event.title));
            mapTap.setOnClickListener(v -> openEventInMaps(event));
            mapHolder.addView(mapTap, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            LinearLayout.LayoutParams mapLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(176));
            mapLp.topMargin = dp(8);
            eventCard.addView(mapHolder, mapLp);
            TextView mapHint = body(getString(R.string.social_event_map_hint));
            mapHint.setTextSize(11f);
            mapHint.setPadding(0, dp(5), 0, 0);
            eventCard.addView(mapHint);

            long windowStart = event.startsAt - 30L * 60L * 1000L;
            long deleteAt = event.startsAt + 15L * 60L * 1000L;
            String status;
            if (now < windowStart) {
                status = getString(R.string.social_event_opens_at,
                        dateFormat.format(new Date(windowStart)));
            } else if (now < event.startsAt) {
                status = getString(R.string.social_event_window_open);
            } else if (now <= deleteAt) {
                status = getString(R.string.social_event_running);
            } else {
                status = getString(R.string.social_event_ended);
            }
            TextView statusView = body(status);
            statusView.setTextColor(ContextCompat.getColor(this,
                    now >= windowStart ? R.color.mint : R.color.text_soft));
            statusView.setPadding(0, dp(4), 0, dp(6));
            eventCard.addView(statusView);

            LinearLayout rsvpRow = row();
            rsvpRow.addView(body(getString(R.string.social_event_rsvp)));
            MaterialButton going = button(getString(R.string.social_rsvp_going), false);
            MaterialButton decline = button(getString(R.string.social_rsvp_declined), false);
            SocialClient.Rsvp mine = social.getMyRsvp(event);
            boolean goingSel = mine != null && mine.attending;
            boolean declineSel = mine != null && !mine.attending;
            if (goingSel) {
                going.setBackgroundTintList(ColorStateList.valueOf(UiUtils.color(this, R.color.mint)));
                going.setTextColor(UiUtils.color(this, R.color.ink));
            }
            if (declineSel) {
                decline.setBackgroundTintList(ColorStateList.valueOf(UiUtils.color(this, R.color.red_soft)));
                decline.setTextColor(UiUtils.color(this, R.color.red));
            }
            going.setOnClickListener(v -> social.setRsvp(event, true));
            decline.setOnClickListener(v -> social.setRsvp(event, false));
            addAction(rsvpRow, going, false);
            addAction(rsvpRow, decline, false);
            eventCard.addView(rsvpRow);

            List<SocialClient.Rsvp> rsvps = social.getRsvps(event);
            StringBuilder attendingNames = new StringBuilder();
            StringBuilder declinedNames = new StringBuilder();
            for (SocialClient.Rsvp rsvp : rsvps) {
                StringBuilder target = rsvp.attending ? attendingNames : declinedNames;
                if (target.length() > 0) {
                    target.append(", ");
                }
                target.append(rsvp.uid.equals(social.getMyUid())
                        ? getString(R.string.you) : rsvp.name);
            }
            TextView attendees = body(getString(R.string.social_event_attending,
                    attendingNames.length() == 0 ? getString(R.string.social_event_none)
                            : attendingNames.toString()));
            attendees.setPadding(0, dp(8), 0, 0);
            eventCard.addView(attendees);
            if (declinedNames.length() > 0) {
                TextView declined = body(getString(R.string.social_event_declined,
                        declinedNames.toString()));
                declined.setPadding(0, dp(2), 0, 0);
                eventCard.addView(declined);
            }
            if (event.createdBy.equals(social.getMyUid())) {
                MaterialButton delete = button(getString(R.string.social_event_delete), false);
                LinearLayout.LayoutParams delLp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                delLp.topMargin = dp(8);
                delete.setOnClickListener(v -> new MaterialAlertDialogBuilder(this)
                        .setTitle(R.string.social_event_delete)
                        .setMessage(getString(R.string.social_event_delete_message, event.title))
                        .setNegativeButton(R.string.cancel, null)
                        .setPositiveButton(R.string.social_event_delete,
                                (d, w) -> social.deleteEvent(event))
                        .show());
                eventCard.addView(delete, delLp);
            }
            content.addView(eventCard);
        }
    }

    private MapView createEventMap(SocialClient.GroupEvent event) {
        MapView map = new MapView(this);
        map.setTileSource(TileSourceFactory.MAPNIK);
        map.setMultiTouchControls(false);
        map.setBuiltInZoomControls(false);
        map.setTilesScaledToDpi(true);
        map.setMinZoomLevel(3.0);
        map.setMaxZoomLevel(20.0);
        map.setBackgroundColor(Color.TRANSPARENT);
        GeoPoint point = new GeoPoint(event.lat, event.lng);
        map.getController().setZoom(eventPreviewZoom(event.lat, event.radiusMeters));
        map.getController().setCenter(point);

        Marker marker = new Marker(map);
        marker.setPosition(point);
        marker.setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_BOTTOM);
        marker.setIcon(ContextCompat.getDrawable(this, R.drawable.ic_location_pin));
        marker.setTitle(event.title);
        map.getOverlays().add(marker);

        Polygon radius = new Polygon(map);
        radius.setPoints(Polygon.pointsAsCircle(point, Math.max(30, event.radiusMeters)));
        radius.setFillColor(UiUtils.withAlpha(UiUtils.color(this, R.color.mint), 0.14f));
        radius.setStrokeColor(UiUtils.withAlpha(UiUtils.color(this, R.color.mint), 0.9f));
        radius.setStrokeWidth(dp(1.5f));
        map.getOverlays().add(radius);

        eventMaps.add(map);
        if (resumed) {
            map.onResume();
        }
        map.invalidate();
        return map;
    }

    private double eventPreviewZoom(double lat, int radiusMeters) {
        double heightPx = dp(176);
        double visibleMeters = Math.max(220.0, Math.max(30, radiusMeters) * 4.4);
        double cosLat = Math.max(0.2, Math.cos(Math.toRadians(lat)));
        double zoom = Math.log(156543.03392 * cosLat * heightPx / visibleMeters) / Math.log(2.0);
        return Math.max(3.0, Math.min(19.0, zoom));
    }

    private void openEventInMaps(SocialClient.GroupEvent event) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW,
                    Uri.parse("geo:" + event.lat + "," + event.lng + "?q="
                            + event.lat + "," + event.lng
                            + "(" + Uri.encode(event.title) + ")")));
            return;
        } catch (Exception ignored) {
        }
        try {
            startActivity(new Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://www.openstreetmap.org/?mlat=" + event.lat
                            + "&mlon=" + event.lng + "#map=17/" + event.lat + "/" + event.lng)));
        } catch (Exception e) {
            Toast.makeText(this, R.string.social_event_map_no_app, Toast.LENGTH_SHORT).show();
        }
    }

    private void detachEventMaps() {
        for (MapView map : eventMaps) {
            try {
                map.onPause();
                map.onDetach();
            } catch (Exception ignored) {
            }
        }
        eventMaps.clear();
    }
}

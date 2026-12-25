package com.zonehunt.app;

import android.Manifest;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.Editable;
import android.text.TextWatcher;
import android.view.View;
import android.widget.RadioGroup;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.OnBackPressedCallback;
import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AppCompatActivity;
import androidx.appcompat.app.AppCompatDelegate;
import androidx.core.content.ContextCompat;
import androidx.core.os.LocaleListCompat;

import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import com.example.liquidglass.LiquidGlassTabBar;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import com.google.android.material.radiobutton.MaterialRadioButton;
import com.google.android.material.textfield.TextInputEditText;
import com.google.android.material.textfield.TextInputLayout;

import com.zonehunt.app.net.GameClient;
import com.zonehunt.app.net.ProfileTransfer;
import com.zonehunt.app.util.PlayerStats;
import com.zonehunt.app.util.ReplayStore;
import com.zonehunt.app.util.UiUtils;

import kotlin.Unit;

public class MainActivity extends AppCompatActivity {

    private static final String PREFS = "zonenjagd";
    private static final String PREF_NAME = "player_name";
    private static final String PREF_TRANSFER_CODE = "profile_transfer_code";
    private static final String PREF_TRANSFER_EXPIRES = "profile_transfer_expires";
    private static final String STATE_TAB = "main_tab";
    private static final String DONATION_URL = "https://revolut.me/michae50eq";
    private static final String[] LANGUAGE_TAGS = {"", "en", "de", "es", "fr"};
    private static final int[] TAB_ITEM_IDS = {
            R.id.nav_home, R.id.nav_profile, R.id.nav_settings
    };

    private View pageHome;
    private View pageProfile;
    private View pageSettings;
    private LiquidGlassTabBar tabBar;

    private TextInputLayout nameLayout;
    private TextInputEditText inputName;
    private TextView btnReplays;
    private TextView txtTotalKm;
    private TextView txtTotalKcal;

    private TextView txtProfileInitial;
    private TextView txtProfileName;
    private TextView txtProfileKm;
    private TextView txtProfileKcal;
    private TextView txtProfileReplays;
    private TextView txtTransferCode;
    private TextView txtTransferExpiry;
    private TextView txtTransferStatus;
    private View transferCodeBox;
    private View transferProgress;
    private MaterialButton btnCreateCode;
    private MaterialButton btnCopyCode;
    private MaterialButton btnFetchProfile;
    private TextInputLayout transferCodeLayout;
    private TextInputEditText inputTransferCode;

    private TextView txtSettingsVersion;

    private ActivityResultLauncher<String[]> permissionLauncher;
    private Runnable pendingAction;
    private String appliedLocaleTag;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean applyingLanguage;
    private boolean transferBusy;
    private int selectedTab = R.id.nav_home;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);
        SocialPushService.ensureRunning(this);
        appliedLocaleTag = currentLanguageTag();
        if (savedInstanceState != null) {
            selectedTab = savedInstanceState.getInt(STATE_TAB, R.id.nav_home);
        }

        bindNavigation();
        bindHome();
        bindProfile();
        bindSettings();

        permissionLauncher = registerForActivityResult(new ActivityResultContracts.RequestMultiplePermissions(),
                result -> {
                    boolean fine = hasFineLocation()
                            || Boolean.TRUE.equals(result.get(Manifest.permission.ACCESS_FINE_LOCATION));
                    if (fine) {
                        ((App) getApplication()).social().startLocationTracking();
                        runWithLocationServiceCheck();
                    } else {
                        showPermissionDialog();
                    }
                });

        int startIndex = tabIndexForItemId(selectedTab);
        if (startIndex == 0) {
            showPage(TAB_ITEM_IDS[0]);
        } else {
            tabBar.setSelectedIndex(startIndex);
        }
        if (hasFineLocation()) {
            ((App) getApplication()).social().startLocationTracking();
        }
    }

    private void bindNavigation() {
        pageHome = findViewById(R.id.pageHome);
        pageProfile = findViewById(R.id.pageProfile);
        pageSettings = findViewById(R.id.pageSettings);
        tabBar = findViewById(R.id.bottomNav);
        tabBar.setTabs(buildTabs());
        tabBar.setOnTabSelected(index -> {
            showPage(TAB_ITEM_IDS[index]);
            return Unit.INSTANCE;
        });
        tabBar.setEnableDynamicBackground(true);

        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                if (selectedTab != R.id.nav_home) {
                    tabBar.setSelectedIndex(0);
                } else {
                    finish();
                }
            }
        });
    }

    private List<LiquidGlassTabBar.TabItem> buildTabs() {
        List<LiquidGlassTabBar.TabItem> tabs = new ArrayList<>();
        tabs.add(new LiquidGlassTabBar.TabItem(getString(R.string.nav_home),
                ContextCompat.getDrawable(this, R.drawable.ic_home)));
        tabs.add(new LiquidGlassTabBar.TabItem(getString(R.string.nav_profile),
                ContextCompat.getDrawable(this, R.drawable.ic_person)));
        tabs.add(new LiquidGlassTabBar.TabItem(getString(R.string.nav_settings),
                ContextCompat.getDrawable(this, R.drawable.ic_settings)));
        return tabs;
    }

    private int tabIndexForItemId(int itemId) {
        for (int i = 0; i < TAB_ITEM_IDS.length; i++) {
            if (TAB_ITEM_IDS[i] == itemId) {
                return i;
            }
        }
        return 0;
    }

    private void showPage(int itemId) {
        selectedTab = itemId;
        pageHome.setVisibility(itemId == R.id.nav_home ? View.VISIBLE : View.GONE);
        pageProfile.setVisibility(itemId == R.id.nav_profile ? View.VISIBLE : View.GONE);
        pageSettings.setVisibility(itemId == R.id.nav_settings ? View.VISIBLE : View.GONE);
        if (itemId == R.id.nav_home) {
            refreshHomeStats();
        } else if (itemId == R.id.nav_profile) {
            refreshProfile();
            loadStoredTransferCode();
        }
    }

    private void bindHome() {
        nameLayout = findViewById(R.id.nameLayout);
        inputName = findViewById(R.id.inputName);
        btnReplays = findViewById(R.id.btnReplays);
        txtTotalKm = findViewById(R.id.txtTotalKm);
        txtTotalKcal = findViewById(R.id.txtTotalKcal);

        btnReplays.setOnClickListener(v ->
                startActivity(new Intent(this, ReplayListActivity.class)));

        findViewById(R.id.btnDonate).setOnClickListener(v -> openDonationPage());

        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        String savedName = prefs.getString(PREF_NAME, "");
        inputName.setText(savedName);
        if (savedName.isEmpty()) {
            inputName.requestFocus();
        }

        inputName.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {
            }

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {
                nameLayout.setError(null);
            }

            @Override
            public void afterTextChanged(Editable s) {
            }
        });

        findViewById(R.id.btnCreate).setOnClickListener(v -> beginWithPermissions(this::openCreate));
        findViewById(R.id.btnJoin).setOnClickListener(v -> beginWithPermissions(this::openJoin));
        findViewById(R.id.btnSocial).setOnClickListener(v ->
                startActivity(new Intent(this, SocialActivity.class)));

        configureSteps();
    }

    private void openDonationPage() {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(DONATION_URL)));
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, R.string.main_donate_failed, Toast.LENGTH_SHORT).show();
        }
    }

    private void bindProfile() {
        txtProfileInitial = findViewById(R.id.txtProfileInitial);
        txtProfileName = findViewById(R.id.txtProfileName);
        txtProfileKm = findViewById(R.id.txtProfileKm);
        txtProfileKcal = findViewById(R.id.txtProfileKcal);
        txtProfileReplays = findViewById(R.id.txtProfileReplays);
        txtTransferCode = findViewById(R.id.txtTransferCode);
        txtTransferExpiry = findViewById(R.id.txtTransferExpiry);
        txtTransferStatus = findViewById(R.id.txtTransferStatus);
        transferCodeBox = findViewById(R.id.transferCodeBox);
        transferProgress = findViewById(R.id.transferProgress);
        btnCreateCode = findViewById(R.id.btnCreateCode);
        btnCopyCode = findViewById(R.id.btnCopyCode);
        btnFetchProfile = findViewById(R.id.btnFetchProfile);
        transferCodeLayout = findViewById(R.id.transferCodeLayout);
        inputTransferCode = findViewById(R.id.inputTransferCode);

        btnCreateCode.setOnClickListener(v -> createTransferCode());
        btnCopyCode.setOnClickListener(v -> {
            String code = txtTransferCode.getText().toString().trim();
            if (!code.isEmpty()) {
                UiUtils.copyToClipboard(this, getString(R.string.profile_transfer_code_label), code);
                Toast.makeText(this, R.string.profile_transfer_copied, Toast.LENGTH_SHORT).show();
            }
        });
        btnFetchProfile.setOnClickListener(v -> fetchProfile());

        inputTransferCode.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {
            }

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {
                transferCodeLayout.setError(null);
            }

            @Override
            public void afterTextChanged(Editable s) {
            }
        });
    }

    private void bindSettings() {
        txtSettingsVersion = findViewById(R.id.txtSettingsVersion);

        txtSettingsVersion.setText(getString(R.string.settings_version, BuildConfig.VERSION_NAME));

        RadioGroup group = findViewById(R.id.languageGroup);
        MaterialRadioButton[] buttons = new MaterialRadioButton[]{
                findViewById(R.id.langSystem),
                findViewById(R.id.langEnglish),
                findViewById(R.id.langGerman),
                findViewById(R.id.langSpanish),
                findViewById(R.id.langFrench)
        };

        String current = currentLanguageTag();
        int checked = 0;
        for (int i = 1; i < LANGUAGE_TAGS.length; i++) {
            if (LANGUAGE_TAGS[i].equals(current)) {
                checked = i;
                break;
            }
        }
        group.check(buttons[checked].getId());

        for (int i = 0; i < buttons.length; i++) {
            final String tag = LANGUAGE_TAGS[i];
            buttons[i].setOnClickListener(v -> chooseLanguage(tag));
        }
    }

    private void configureSteps() {
        setStep(findViewById(R.id.stepOne), "1",
                getString(R.string.main_step1_title), getString(R.string.main_step1_text));
        setStep(findViewById(R.id.stepTwo), "2",
                getString(R.string.main_step2_title), getString(R.string.main_step2_text));
        setStep(findViewById(R.id.stepThree), "3",
                getString(R.string.main_step3_title), getString(R.string.main_step3_text));
    }

    private void setStep(View root, String number, String title, String text) {
        if (root == null) {
            return;
        }
        ((TextView) root.findViewById(R.id.stepNumber)).setText(number);
        ((TextView) root.findViewById(R.id.stepTitle)).setText(title);
        ((TextView) root.findViewById(R.id.stepText)).setText(text);
    }

    private void beginWithPermissions(Runnable action) {
        if (!validateName()) {
            return;
        }
        UiUtils.hideKeyboard(inputName);
        persistName();
        pendingAction = action;
        boolean fine = hasFineLocation();
        boolean notifications = hasNotificationPermission();
        if (fine && notifications) {
            runWithLocationServiceCheck();
        } else {
            List<String> permissions = new ArrayList<>();
            if (!fine) {
                permissions.add(Manifest.permission.ACCESS_FINE_LOCATION);
                permissions.add(Manifest.permission.ACCESS_COARSE_LOCATION);
            }
            if (!notifications) {
                permissions.add(Manifest.permission.POST_NOTIFICATIONS);
            }
            permissionLauncher.launch(permissions.toArray(new String[0]));
        }
    }

    private boolean hasNotificationPermission() {
        if (Build.VERSION.SDK_INT < 33) {
            return true;
        }
        return ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                == PackageManager.PERMISSION_GRANTED;
    }

    private void runWithLocationServiceCheck() {
        if (!GameClient.isLocationEnabled(this)) {
            new MaterialAlertDialogBuilder(this)
                    .setTitle(R.string.location_off_title)
                    .setMessage(R.string.location_off_message)
                    .setPositiveButton(R.string.permission_settings, (d, w) -> {
                        try {
                            startActivity(new Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS));
                        } catch (Exception ignored) {
                        }
                    })
                    .setNegativeButton(R.string.cancel, null)
                    .show();
            return;
        }
        Runnable action = pendingAction;
        pendingAction = null;
        if (action != null) {
            action.run();
        }
    }

    private void openCreate() {
        Intent i = new Intent(this, CreateGameActivity.class);
        i.putExtra("player_name", currentName());
        startActivity(i);
    }

    private void openJoin() {
        Intent i = new Intent(this, JoinGameActivity.class);
        i.putExtra("player_name", currentName());
        startActivity(i);
    }

    private String currentName() {
        return inputName.getText() == null ? "" : inputName.getText().toString().trim();
    }

    private boolean validateName() {
        String n = currentName();
        if (n.length() < 2) {
            nameLayout.setError(getString(R.string.main_name_too_short));
            inputName.requestFocus();
            return false;
        }
        if (n.length() > 20) {
            nameLayout.setError(getString(R.string.main_name_too_long));
            return false;
        }
        return true;
    }

    private void persistName() {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .putString(PREF_NAME, currentName())
                .apply();
    }

    private boolean hasFineLocation() {
        return ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION)
                == PackageManager.PERMISSION_GRANTED;
    }

    private void showPermissionDialog() {
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.permission_title)
                .setMessage(R.string.permission_message)
                .setPositiveButton(R.string.permission_settings, (d, w) -> {
                    Intent i = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                    i.setData(android.net.Uri.parse("package:" + getPackageName()));
                    startActivity(i);
                })
                .setNegativeButton(R.string.cancel, null)
                .show();
    }

    private void refreshHomeStats() {
        if (btnReplays != null) {
            int count = ReplayStore.count(this);
            btnReplays.setText(count == 0
                    ? getString(R.string.main_replays)
                    : getString(R.string.main_replays_count, count));
        }
        if (txtTotalKm != null) {
            txtTotalKm.setText(PlayerStats.formatKilometers(this,
                    PlayerStats.totalDistanceMeters(this)) + " km");
        }
        if (txtTotalKcal != null) {
            txtTotalKcal.setText(PlayerStats.totalCalories(this) + " kcal");
        }
    }

    private void refreshProfile() {
        String name = currentName();
        if (name.isEmpty()) {
            name = getSharedPreferences(PREFS, MODE_PRIVATE).getString(PREF_NAME, "");
        }
        if (name.isEmpty()) {
            txtProfileName.setText(R.string.profile_no_name);
            txtProfileInitial.setText("?");
        } else {
            txtProfileName.setText(name);
            txtProfileInitial.setText(name.substring(0, 1).toUpperCase(Locale.getDefault()));
        }
        txtProfileKm.setText(PlayerStats.formatKilometers(this,
                PlayerStats.totalDistanceMeters(this)));
        txtProfileKcal.setText(String.valueOf(PlayerStats.totalCalories(this)));
        txtProfileReplays.setText(String.valueOf(ReplayStore.count(this)));
    }

    private void createTransferCode() {
        if (transferBusy) {
            return;
        }
        if (!validateName()) {
            tabBar.setSelectedIndex(0);
            return;
        }
        UiUtils.hideKeyboard(inputName);
        persistName();
        setTransferBusy(true, getString(R.string.profile_transfer_waiting));
        final String previousCode = getSharedPreferences(PREFS, MODE_PRIVATE)
                .getString(PREF_TRANSFER_CODE, "");

        ProfileTransfer.create(currentName(), PlayerStats.totalDistanceMeters(this),
                new ProfileTransfer.CreateCallback() {
                    @Override
                    public void onCreated(String code, long expiresAt) {
                        if (isFinishing() || isDestroyed()) {
                            return;
                        }
                        setTransferBusy(false, null);
                        if (!previousCode.isEmpty() && !previousCode.equals(code)) {
                            ProfileTransfer.consume(previousCode);
                        }
                        storeTransferCode(code, expiresAt);
                        showTransferCode(code, expiresAt);
                        Toast.makeText(MainActivity.this,
                                R.string.profile_transfer_created, Toast.LENGTH_LONG).show();
                    }

                    @Override
                    public void onError(int error) {
                        if (isFinishing() || isDestroyed()) {
                            return;
                        }
                        setTransferBusy(false, null);
                        showTransferError(error);
                    }
                });
    }

    private void fetchProfile() {
        if (transferBusy) {
            return;
        }
        final String code = ProfileTransfer.normalizeCode(
                inputTransferCode.getText() == null ? "" : inputTransferCode.getText().toString());
        if (code.length() != 12) {
            transferCodeLayout.setError(getString(R.string.profile_transfer_error_code));
            inputTransferCode.requestFocus();
            return;
        }
        UiUtils.hideKeyboard(inputTransferCode);
        transferCodeLayout.setError(null);
        setTransferBusy(true, getString(R.string.profile_transfer_waiting));

        ProfileTransfer.fetch(code, new ProfileTransfer.FetchCallback() {
            @Override
            public void onFetched(ProfileTransfer.Profile profile) {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                setTransferBusy(false, null);
                confirmTransfer(code, profile);
            }

            @Override
            public void onError(int error) {
                if (isFinishing() || isDestroyed()) {
                    return;
                }
                setTransferBusy(false, null);
                showTransferError(error);
            }
        });
    }

    private void confirmTransfer(String code, ProfileTransfer.Profile profile) {
        String current = PlayerStats.formatKilometers(this, PlayerStats.totalDistanceMeters(this));
        String incoming = PlayerStats.formatKilometers(this, profile.distanceMeters);
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.profile_transfer_overwrite_title)
                .setMessage(getString(R.string.profile_transfer_overwrite_message,
                        profile.name, incoming, current))
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.profile_transfer_overwrite_confirm,
                        (dialog, which) -> applyProfile(code, profile))
                .show();
    }

    private void applyProfile(String code, ProfileTransfer.Profile profile) {
        PlayerStats.setTotalDistanceMeters(this, profile.distanceMeters);
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .putString(PREF_NAME, profile.name)
                .apply();
        inputName.setText(profile.name);
        ProfileTransfer.consume(code);
        clearLocalTransferCode();
        refreshHomeStats();
        refreshProfile();

        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.profile_transfer_success_title)
                .setMessage(getString(R.string.profile_transfer_success_message,
                        profile.name, PlayerStats.formatKilometers(this, profile.distanceMeters)))
                .setPositiveButton(R.string.ok, null)
                .show();
    }

    private void setTransferBusy(boolean busy, String status) {
        transferBusy = busy;
        btnCreateCode.setEnabled(!busy);
        btnCopyCode.setEnabled(!busy);
        btnFetchProfile.setEnabled(!busy);
        transferProgress.setVisibility(busy ? View.VISIBLE : View.GONE);
        if (busy) {
            txtTransferStatus.setText(status == null
                    ? getString(R.string.profile_transfer_waiting) : status);
        }
    }

    private void showTransferError(int error) {
        int message;
        switch (error) {
            case ProfileTransfer.ERROR_CODE:
                message = R.string.profile_transfer_error_code;
                break;
            case ProfileTransfer.ERROR_NOT_FOUND:
                message = R.string.profile_transfer_error_not_found;
                break;
            case ProfileTransfer.ERROR_EXPIRED:
                message = R.string.profile_transfer_error_expired;
                break;
            case ProfileTransfer.ERROR_INVALID:
                message = R.string.profile_transfer_error_invalid;
                break;
            case ProfileTransfer.ERROR_NETWORK:
            default:
                message = R.string.profile_transfer_error_network;
                break;
        }
        new MaterialAlertDialogBuilder(this)
                .setTitle(R.string.profile_transfer_error_title)
                .setMessage(message)
                .setPositiveButton(R.string.ok, null)
                .show();
    }

    private void storeTransferCode(String code, long expiresAt) {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .putString(PREF_TRANSFER_CODE, code)
                .putLong(PREF_TRANSFER_EXPIRES, expiresAt)
                .apply();
    }

    private void clearStoredTransferCode() {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
                .remove(PREF_TRANSFER_CODE)
                .remove(PREF_TRANSFER_EXPIRES)
                .apply();
    }

    /**
     * A profile change makes a locally generated code stale, so it is cleared
     * and its retained broker document is removed.
     */
    private void clearLocalTransferCode() {
        String code = getSharedPreferences(PREFS, MODE_PRIVATE)
                .getString(PREF_TRANSFER_CODE, "");
        if (!code.isEmpty()) {
            ProfileTransfer.consume(code);
        }
        clearStoredTransferCode();
        transferCodeBox.setVisibility(View.GONE);
    }

    private void loadStoredTransferCode() {
        SharedPreferences prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        String code = prefs.getString(PREF_TRANSFER_CODE, "");
        long expiresAt = prefs.getLong(PREF_TRANSFER_EXPIRES, 0L);
        if (code.isEmpty() || expiresAt <= System.currentTimeMillis()) {
            if (!code.isEmpty()) {
                ProfileTransfer.consume(code);
                clearStoredTransferCode();
            }
            transferCodeBox.setVisibility(View.GONE);
            return;
        }
        showTransferCode(code, expiresAt);
    }

    private void showTransferCode(String code, long expiresAt) {
        txtTransferCode.setText(code);
        txtTransferExpiry.setText(getString(R.string.profile_transfer_expiry,
                formatExpiry(expiresAt)));
        transferCodeBox.setVisibility(View.VISIBLE);
    }

    private String formatExpiry(long expiresAt) {
        Locale locale = getResources().getConfiguration().getLocales().get(0);
        return DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, locale)
                .format(new Date(expiresAt));
    }

    private void chooseLanguage(String tag) {
        if (applyingLanguage) {
            return;
        }
        String current = currentLanguageTag();
        if (tag.equals(current)) {
            return;
        }
        applyingLanguage = true;
        if (tag.isEmpty()) {
            AppCompatDelegate.setApplicationLocales(LocaleListCompat.getEmptyLocaleList());
        } else {
            AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(tag));
        }
        // AppCompat and the platform usually recreate the activity themselves.
        // The delayed call only covers devices where this does not happen.
        handler.postDelayed(() -> {
            if (!isFinishing() && !isDestroyed()) {
                recreate();
            }
        }, 150);
    }

    @Override
    protected void onResume() {
        super.onResume();
        String localeTag = currentLanguageTag();
        if (!localeTag.equals(appliedLocaleTag)) {
            appliedLocaleTag = localeTag;
            recreate();
            return;
        }
        refreshHomeStats();
        if (selectedTab == R.id.nav_profile) {
            refreshProfile();
            loadStoredTransferCode();
        }
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        outState.putInt(STATE_TAB, selectedTab);
        super.onSaveInstanceState(outState);
    }

    @Override
    protected void onDestroy() {
        pendingAction = null;
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    private String currentLanguageTag() {
        LocaleListCompat locales = AppCompatDelegate.getApplicationLocales();
        String tags = locales.isEmpty() ? "" : locales.toLanguageTags();
        if (tags.isEmpty()) {
            return "";
        }
        int comma = tags.indexOf(',');
        String first = comma >= 0 ? tags.substring(0, comma) : tags;
        int separator = first.indexOf('-');
        if (separator < 0) {
            separator = first.indexOf('_');
        }
        return separator >= 0 ? first.substring(0, separator) : first;
    }
}

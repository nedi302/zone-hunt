package com.zonehunt.app;

import android.app.DatePickerDialog;
import android.app.TimePickerDialog;
import android.os.Bundle;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.SeekBar;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.ContextCompat;

import com.google.android.material.button.MaterialButton;
import com.google.android.material.textfield.TextInputEditText;
import com.google.android.material.textfield.TextInputLayout;

import org.osmdroid.events.MapEventsReceiver;
import org.osmdroid.tileprovider.tilesource.TileSourceFactory;
import org.osmdroid.util.GeoPoint;
import org.osmdroid.views.MapView;
import org.osmdroid.views.overlay.MapEventsOverlay;
import org.osmdroid.views.overlay.Marker;

import java.text.DateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Date;
import java.util.List;
import java.util.Locale;

import com.zonehunt.app.net.SocialClient;
import com.zonehunt.app.util.UiUtils;

public class EventEditActivity extends AppCompatActivity {

    private SocialClient social;
    private Spinner spinnerGroup;
    private List<SocialClient.SocialGroup> groups = new ArrayList<>();
    private TextInputLayout titleLayout;
    private TextInputEditText inputTitle;
    private MaterialButton btnDateTime;
    private TextView txtCoords;
    private TextView txtRadius;
    private SeekBar seekRadius;
    private MapView map;
    private Marker marker;
    private long startsAt;
    private boolean hasPoint;
    private double selectedLat;
    private double selectedLng;
    private final int radiusMeters = 150;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_event_edit);
        social = ((App) getApplication()).social();
        groups = social.getGroups();
        spinnerGroup = findViewById(R.id.spinnerEventGroup);
        titleLayout = findViewById(R.id.eventTitleLayout);
        inputTitle = findViewById(R.id.inputEventTitle);
        btnDateTime = findViewById(R.id.btnEventDateTime);
        txtCoords = findViewById(R.id.txtEventCoords);
        txtRadius = findViewById(R.id.txtEventRadius);
        seekRadius = findViewById(R.id.seekEventRadius);
        map = findViewById(R.id.eventMap);

        findViewById(R.id.btnEventBack).setOnClickListener(v -> finish());
        findViewById(R.id.btnCreateEvent).setOnClickListener(v -> createEvent());
        findViewById(R.id.btnEventUseLocation).setOnClickListener(v -> useCurrentLocation());

        setupGroupSpinner();
        setupDateTime();
        setupMap();
        setupRadius();
    }

    private void setupGroupSpinner() {
        List<String> names = new ArrayList<>();
        for (SocialClient.SocialGroup group : groups) {
            names.add(group.name);
        }
        ArrayAdapter<String> adapter = new ArrayAdapter<>(this,
                android.R.layout.simple_spinner_item, names);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        spinnerGroup.setAdapter(adapter);
    }

    private void setupDateTime() {
        Calendar cal = Calendar.getInstance();
        cal.add(Calendar.HOUR_OF_DAY, 1);
        cal.set(Calendar.SECOND, 0);
        cal.set(Calendar.MILLISECOND, 0);
        startsAt = cal.getTimeInMillis();
        updateDateButton();
        btnDateTime.setOnClickListener(v -> pickDate());
    }

    private void pickDate() {
        Calendar cal = Calendar.getInstance();
        cal.setTimeInMillis(startsAt);
        DatePickerDialog dateDialog = new DatePickerDialog(this, (view, year, month, day) -> {
            Calendar picked = Calendar.getInstance();
            picked.setTimeInMillis(startsAt);
            picked.set(Calendar.YEAR, year);
            picked.set(Calendar.MONTH, month);
            picked.set(Calendar.DAY_OF_MONTH, day);
            startsAt = picked.getTimeInMillis();
            pickTime();
        }, cal.get(Calendar.YEAR), cal.get(Calendar.MONTH), cal.get(Calendar.DAY_OF_MONTH));
        dateDialog.show();
    }

    private void pickTime() {
        Calendar cal = Calendar.getInstance();
        cal.setTimeInMillis(startsAt);
        TimePickerDialog timeDialog = new TimePickerDialog(this, (view, hour, minute) -> {
            Calendar picked = Calendar.getInstance();
            picked.setTimeInMillis(startsAt);
            picked.set(Calendar.HOUR_OF_DAY, hour);
            picked.set(Calendar.MINUTE, minute);
            picked.set(Calendar.SECOND, 0);
            picked.set(Calendar.MILLISECOND, 0);
            startsAt = picked.getTimeInMillis();
            updateDateButton();
        }, cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), true);
        timeDialog.show();
    }

    private void updateDateButton() {
        DateFormat format = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT);
        btnDateTime.setText(format.format(new Date(startsAt)));
    }

    private void setupMap() {
        map.setTileSource(TileSourceFactory.MAPNIK);
        map.setMultiTouchControls(true);
        map.setBuiltInZoomControls(false);
        map.setTilesScaledToDpi(true);
        map.setMinZoomLevel(3.0);
        map.setMaxZoomLevel(20.0);
        map.getController().setZoom(16.0);
        double lat = 52.5200;
        double lng = 13.4050;
        if (social.hasLocation()) {
            lat = social.getLastLat();
            lng = social.getLastLng();
        }
        map.getController().setCenter(new GeoPoint(lat, lng));

        marker = new Marker(map);
        marker.setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_BOTTOM);
        marker.setIcon(ContextCompat.getDrawable(this, R.drawable.ic_location_pin));
        marker.setEnabled(false);
        map.getOverlays().add(marker);

        MapEventsOverlay events = new MapEventsOverlay(new MapEventsReceiver() {
            @Override
            public boolean singleTapConfirmedHelper(GeoPoint p) {
                if (p != null) {
                    setPoint(p.getLatitude(), p.getLongitude());
                    return true;
                }
                return false;
            }

            @Override
            public boolean longPressHelper(GeoPoint p) {
                return false;
            }
        });
        map.getOverlays().add(events);
        map.invalidate();

        if (social.hasLocation()) {
            setPoint(social.getLastLat(), social.getLastLng());
        }
    }

    private void useCurrentLocation() {
        if (!social.hasLocation()) {
            Toast.makeText(this, R.string.social_event_location_missing, Toast.LENGTH_SHORT).show();
            return;
        }
        setPoint(social.getLastLat(), social.getLastLng());
        map.getController().animateTo(new GeoPoint(selectedLat, selectedLng));
    }

    private void setPoint(double lat, double lng) {
        selectedLat = lat;
        selectedLng = lng;
        hasPoint = true;
        marker.setPosition(new GeoPoint(lat, lng));
        marker.setEnabled(true);
        marker.setTitle(getString(R.string.social_event_location));
        txtCoords.setText(getString(R.string.social_event_coords,
                String.format(Locale.getDefault(), "%.5f", lat),
                String.format(Locale.getDefault(), "%.5f", lng)));
        map.invalidate();
    }

    private void setupRadius() {
        seekRadius.setProgress(12);
        updateRadius();
        seekRadius.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                updateRadius();
            }

            @Override
            public void onStartTrackingTouch(SeekBar seekBar) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar seekBar) {
            }
        });
    }

    private int currentRadius() {
        return 30 + seekRadius.getProgress() * 10;
    }

    private void updateRadius() {
        txtRadius.setText(getString(R.string.social_event_radius_value, currentRadius()));
    }

    private void createEvent() {
        String title = inputTitle.getText() == null ? "" : inputTitle.getText().toString().trim();
        if (title.isEmpty()) {
            titleLayout.setError(getString(R.string.social_event_title_required));
            inputTitle.requestFocus();
            return;
        }
        titleLayout.setError(null);
        if (groups.isEmpty() || spinnerGroup.getSelectedItemPosition() < 0) {
            Toast.makeText(this, R.string.social_no_groups, Toast.LENGTH_SHORT).show();
            return;
        }
        if (!hasPoint) {
            Toast.makeText(this, R.string.social_event_location_required, Toast.LENGTH_SHORT).show();
            return;
        }
        if (startsAt <= System.currentTimeMillis()) {
            Toast.makeText(this, R.string.social_event_time_past, Toast.LENGTH_SHORT).show();
            return;
        }
        UiUtils.hideKeyboard(inputTitle);
        SocialClient.SocialGroup group = groups.get(spinnerGroup.getSelectedItemPosition());
        SocialClient.GroupEvent created = social.createEvent(group.gid, title, startsAt,
                selectedLat, selectedLng, currentRadius());
        if (created == null) {
            Toast.makeText(this, R.string.social_offline, Toast.LENGTH_SHORT).show();
            return;
        }
        Toast.makeText(this, R.string.social_event_created, Toast.LENGTH_SHORT).show();
        setResult(RESULT_OK);
        finish();
    }
}

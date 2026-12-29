package com.beassuite.app;

import android.location.Address;
import android.location.Geocoder;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    // Reverse geocoding with the phone's own Google geocoder, so addresses
    // match Google Maps. It needs no API key.
    private final ExecutorService geocoderThread = Executors.newSingleThreadExecutor();

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "crm_saas/geocoder")
            .setMethodCallHandler((call, result) -> {
                if (!"reverse".equals(call.method)) {
                    result.notImplemented();
                    return;
                }
                final Double latitude = call.argument("latitude");
                final Double longitude = call.argument("longitude");
                if (latitude == null || longitude == null || !Geocoder.isPresent()) {
                    result.error("unavailable", "Geocoder is not available", null);
                    return;
                }
                geocoderThread.execute(() -> reverse(latitude, longitude, result));
            });
    }

    @SuppressWarnings("deprecation") // The listener variant needs Android 13.
    private void reverse(double latitude, double longitude, MethodChannel.Result result) {
        final Handler main = new Handler(Looper.getMainLooper());
        try {
            final List<Address> found = new Geocoder(this, Locale.ENGLISH)
                .getFromLocation(latitude, longitude, 5);
            final List<Map<String, String>> rows = new ArrayList<>();
            if (found != null) {
                for (Address address : found) {
                    final Map<String, String> row = new HashMap<>();
                    row.put("line", address.getAddressLine(0));
                    row.put("locality", address.getLocality());
                    row.put("subAdminArea", address.getSubAdminArea());
                    row.put("adminArea", address.getAdminArea());
                    row.put("postalCode", address.getPostalCode());
                    row.put("country", address.getCountryName());
                    rows.add(row);
                }
            }
            main.post(() -> result.success(rows));
        } catch (Exception error) {
            main.post(() -> result.error("failed", error.getMessage(), null));
        }
    }

    @Override
    protected void onDestroy() {
        geocoderThread.shutdown();
        super.onDestroy();
    }
}

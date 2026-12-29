import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter_android/google_maps_flutter_android.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';

import 'app.dart';
import 'core/roles/app_role.dart';
import 'services/api_service.dart';
import 'services/push_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize the Google Maps TLHC renderer. Without this, maps render blank
  // or glitchy on many Android devices with google_maps_flutter ^2.4.0+.
  final mapsImpl = GoogleMapsFlutterPlatform.instance;
  if (mapsImpl is GoogleMapsFlutterAndroid) {
    unawaited(() async {
      try {
        await mapsImpl.initializeWithRenderer(AndroidMapRenderer.latest);
      } catch (_) {
        if (kDebugMode) debugPrint('Maps renderer unavailable');
      }
    }());
  }

  // In release builds suppress stack-trace noise from the Flutter framework and
  // native platform errors — log a terse message only.
  if (!kDebugMode) {
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      return true;
    };
  }

  // Draw the app behind the status bar and system navigation bar so the
  // scaffold background fills edge-to-edge. SafeArea widgets on each screen
  // still inset content correctly regardless of nav type (gesture / buttons).
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Default to light icons — most screens have a dark-colored top bar.
  // Screens with light backgrounds annotate their own overlay style.
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  // Lock the app to portrait on phones; tablets can rotate freely via their
  // own widget-level handling.
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  final isMobile =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  await ApiService.restorePersistedAuthState();
  if (isMobile) await _startCrashReporting();
  final savedRole = AppRole.fromRaw(ApiService.savedRole);
  if (savedRole == AppRole.superAdmin) {
    await ApiService.clearLocalAuthState();
  }
  if (isMobile) await ApiService.enableOfflineCache();
  if (isMobile && (ApiService.accessToken ?? '').trim().isNotEmpty) {
    unawaited(PushNotificationService.instance.registerForSignedInUser());
  }
  runApp(const MyApp());
}

/// Reports crashes in release builds. Only the error type and stack trace are
/// sent: messages can contain customer data.
Future<void> _startCrashReporting() async {
  if (!kReleaseMode) return;
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    final crashlytics = FirebaseCrashlytics.instance;
    void report(Object error, StackTrace? stack, {bool fatal = false}) {
      unawaited(
        crashlytics.recordError(
          error.runtimeType.toString(),
          stack,
          fatal: fatal,
        ),
      );
    }

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      report(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, fatal: true);
      return true;
    };
  } catch (_) {
    // The app must start even if crash reporting is unavailable.
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const BeassuiteApp();
  }
}

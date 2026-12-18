import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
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
    unawaited(mapsImpl.initializeWithRenderer(AndroidMapRenderer.latest));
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
  if (isMobile) await Firebase.initializeApp();
  await ApiService.restorePersistedAuthState();
  final savedRole = AppRole.fromRaw(ApiService.savedRole);
  if (savedRole == AppRole.admin || savedRole == AppRole.superAdmin) {
    await ApiService.clearLocalAuthState();
  }
  if (isMobile) await PushNotificationService.instance.initialize();
  if (isMobile && (ApiService.accessToken ?? '').trim().isNotEmpty) {
    unawaited(PushNotificationService.instance.registerForSignedInUser());
  }
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const BeassuiteApp();
  }
}

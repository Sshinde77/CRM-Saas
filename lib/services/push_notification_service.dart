import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  // Notification payloads are displayed by Android/iOS automatically while
  // the app is backgrounded. Keep this handler for data-only messages and
  // future background processing.
  if (kDebugMode) debugPrint('[FCM] background message: ${message.messageId}');
}

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  static const _deviceIdKey = 'push.device_id';
  static const _tokenKey = 'push.fcm_token';
  static const _channelId = 'crm_notifications';

  // Firebase Messaging is mobile-only in this app. Keep it lazy so merely
  // accessing PushNotificationService on web does not require Firebase.app().
  FirebaseMessaging get _messaging => FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  // Retained so the token-refresh listener can be cancelled if lifecycle
  // management is added by the host application.
  // ignore: unused_field
  StreamSubscription<String>? _tokenSubscription;
  bool _initialized = false;
  bool _registrationInProgress = false;

  Future<void>? _initializing;
  Future<void> initialize() => _initializing ??= _initialize().whenComplete(() {
    _initializing = null;
  });
  Future<void> _initialize() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    if (_initialized) return;

    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    await (await SharedPreferences.getInstance()).remove(_tokenKey);

    await _localNotifications.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        if (kDebugMode) debugPrint('[FCM] notification tapped');
      },
    );

    const channel = AndroidNotificationChannel(
      _channelId,
      'CRM notifications',
      description: 'Notifications from Beassuite CRM',
      importance: Importance.high,
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(channel);

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    // A push usually means someone else changed something: reload what is open.
    FirebaseMessaging.onMessage.listen((message) {
      ApiService.notifyRemoteChange();
      _showForegroundNotification(message);
    });
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      ApiService.notifyRemoteChange();
      _handleOpenedMessage(message);
    });

    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) _handleOpenedMessage(initialMessage);

    _initialized = true;
    _tokenSubscription = _messaging.onTokenRefresh.listen((token) async {
      if ((ApiService.accessToken ?? '').trim().isNotEmpty) {
        await _registerToken(token);
      }
    });
  }

  Future<void> registerForSignedInUser() async {
    try {
      await _registerForSignedInUser();
    } catch (_) {
      if (kDebugMode) debugPrint('[FCM] Registration unavailable');
    }
  }

  Future<void> _registerForSignedInUser() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    if (kDebugMode) debugPrint('[FCM] signed-in registration started');
    await initialize();
    final authorizationStatus = await requestNotificationPermission();
    if (authorizationStatus != AuthorizationStatus.authorized &&
        authorizationStatus != AuthorizationStatus.provisional)
      return;

    // iOS may need a short delay before APNs returns its token.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      for (var attempt = 0; attempt < 5; attempt++) {
        if (await _messaging.getAPNSToken() != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }

    final token = await _messaging.getToken();
    if (kDebugMode)
      debugPrint(
        '[FCM] getToken result: ${token != null ? '<token received>' : '<null>'}',
      );
    if (token != null && token.trim().isNotEmpty) {
      await _registerToken(token);
    } else {
      if (kDebugMode)
        debugPrint('[FCM] no FCM token returned; registration API not called');
    }
  }

  /// Returns whether push notifications are currently permitted on this
  /// device. Always false on web, where push is not wired up.
  Future<bool> hasPermission() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return false;
    }
    await initialize();
    final settings = await _messaging.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  /// Requests notification permission after authentication.
  /// Denying permission does not block CRM login; it only prevents push alerts
  /// from being displayed by the operating system.
  Future<AuthorizationStatus> requestNotificationPermission() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return AuthorizationStatus.denied;
    }

    await initialize();
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    return settings.authorizationStatus;
  }

  Future<void> _registerToken(String token) async {
    if (_registrationInProgress || token.trim().isEmpty) return;
    if (!await hasPermission() || (ApiService.accessToken ?? '').isEmpty)
      return;
    if (_registrationInProgress) return;
    _registrationInProgress = true;
    try {
      final platform = defaultTargetPlatform == TargetPlatform.iOS
          ? 'ios'
          : 'android';
      debugPrint(
        '[FCM] POST /notifications/devices/register platform=$platform',
      );
      final response = await ApiService().registerPushDevice(
        token: token,
        platform: platform,
      );
      final deviceId = response['id']?.toString().trim();
      if (deviceId == null || deviceId.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_deviceIdKey, deviceId);
    } catch (error) {
      // Push registration must never prevent login or app startup.
    } finally {
      _registrationInProgress = false;
    }
  }

  Future<void> unregisterForSignedOutUser() async {
    final prefs = await SharedPreferences.getInstance();
    final deviceId = prefs.getString(_deviceIdKey)?.trim();
    if (deviceId != null &&
        deviceId.isNotEmpty &&
        (ApiService.accessToken ?? '').trim().isNotEmpty) {
      try {
        await ApiService().unregisterPushDevice(deviceId);
        debugPrint('[FCM] device unregister response: success');
      } catch (error) {}
    }
    await prefs.remove(_deviceIdKey);
    await prefs.remove(_tokenKey);
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;
    await _localNotifications.show(
      message.hashCode,
      notification.title ?? 'Beassuite',
      notification.body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'CRM notifications',
          channelDescription: 'Notifications from Beassuite CRM',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
    );
  }

  void _handleOpenedMessage(RemoteMessage message) {
    // data.type carries the event name (e.g. "order_created"), data.category
    // the in-app type, and data.action_url the screen to open -- see the
    // notification contract (2026-11-02). Routing per role is not wired yet.
  }
}

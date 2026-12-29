import 'dart:async';

import 'widgets/live_screen.dart';
import 'package:flutter/material.dart';

import 'screens/auth/login_screen.dart';
import 'core/roles/app_role.dart';
import 'providers/api_provider.dart';
import 'routes/app_router.dart';
import 'theme/app_theme.dart';
import 'services/api_service.dart';
import 'screens/shared/role_home_screen.dart';

class BeassuiteApp extends StatefulWidget {
  const BeassuiteApp({super.key});

  @override
  State<BeassuiteApp> createState() => _BeassuiteAppState();
}

class _BeassuiteAppState extends State<BeassuiteApp> {
  late final ApiProvider _apiProvider;

  static const double _baseMobileWidth = 375;
  static const double _minTextScale = 0.9;
  static const double _maxTextScale = 1.2;
  static const double _maxWidthTextScale = 1.15;

  Future<void>? _authRestoreFuture;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _apiProvider = ApiProvider();
    // On app restart with a saved session, fetch user details so provider.currentUser
    // is populated before the dashboard tries to read it.
    if ((ApiService.accessToken ?? '').trim().isNotEmpty) {
      _authRestoreFuture = _restoreSession();
    }
    ApiService.onSessionExpired = () {
      _apiProvider.forgetSession();
      _openAsRoot(const LoginScreen());
    };
  }

  /// Opens with the saved profile when there is one and checks it with the
  /// server in the background. Without one, waits for the server.
  Future<void> _restoreSession() async {
    final saved = await ApiService.peek(_apiProvider.service.fetchAuthMeDetails);
    if (saved != null) {
      _apiProvider.useSavedProfile(saved);
      unawaited(_verifySavedProfile(saved.user?.role, saved.fullAccess));
      return;
    }
    try {
      await _apiProvider.fetchAuthMe();
    } catch (_) {}
  }

  Future<void> _verifySavedProfile(String? role, bool fullAccess) async {
    try {
      final fresh = await _apiProvider.fetchAuthMe(force: true);
      if (fresh == null ||
          (fresh.user?.role == role && fresh.fullAccess == fullAccess)) {
        return;
      }
      _openAsRoot(RoleHomeScreen.forRole(fresh.user?.role));
    } catch (_) {
      // Offline: keep the saved profile. The server still checks every request.
    }
  }

  void _openAsRoot(Widget screen) {
    _navigator.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => screen),
      (_) => false,
    );
  }

  @override
  void dispose() {
    ApiService.onSessionExpired = null;
    _apiProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasSession = (ApiService.accessToken ?? '').trim().isNotEmpty;
    final savedRole = ApiService.savedRole;

    return ApiProviderScope(
      notifier: _apiProvider,
      child: MaterialApp(
        navigatorKey: _navigator,
        navigatorObservers: [appPages],
        debugShowCheckedModeBanner: false,
        title: 'Beassuite',
        theme: AppTheme.lightTheme,
        builder: (context, child) {
          final mediaQuery = MediaQuery.of(context);
          final textScaler = _responsiveTextScaler(mediaQuery);

          return MediaQuery(
            data: mediaQuery.copyWith(textScaler: textScaler),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: hasSession
            ? FutureBuilder<void>(
                future: _authRestoreFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Scaffold(
                      body: Center(child: CircularProgressIndicator()),
                    );
                  }
                  // fetchAuthMe completed (success or offline error) — show the
                  // dashboard now that provider.currentUser is populated.
                  final verified = _apiProvider.authMe;
                  final role = verified?.user?.role;
                  final resolved = AppRole.fromRaw(role ?? savedRole);
                  if (resolved == AppRole.superAdmin ||
                      (resolved == AppRole.admin &&
                          (verified?.fullAccess != true || role == null))) {
                    return const LoginScreen();
                  }
                  return RoleHomeScreen.forRole(role ?? savedRole);
                },
              )
            : const LoginScreen(),
        routes: AppRouter.routes,
        onGenerateRoute: AppRouter.onGenerateRoute,
      ),
    );
  }

  TextScaler _responsiveTextScaler(MediaQueryData mediaQuery) {
    final width = mediaQuery.size.width;
    final widthScale = (width / _baseMobileWidth)
        .clamp(_minTextScale, _maxWidthTextScale)
        .toDouble();
    final platformScale = mediaQuery.textScaler.scale(14) / 14;
    final combinedScale = (platformScale * widthScale)
        .clamp(_minTextScale, _maxTextScale)
        .toDouble();

    return TextScaler.linear(combinedScale);
  }
}

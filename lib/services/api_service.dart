import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';
import '../constants/google_auth_config.dart';
import '../models/api_response.dart';
import '../models/field_work.dart';
import '../models/admin_dashboard_model.dart';
import '../models/customer_activity_models.dart';
import '../models/customer_model.dart';
import '../models/customer_overview.dart';
import '../models/delivery_detail_model.dart';
import '../models/delivery_expense_model.dart';
import 'offline_cache.dart';
import '../models/auth_models.dart';
import '../models/app_user.dart';
import '../models/list_pagination.dart';
import '../models/plan_model.dart';
import '../models/role_model.dart';
import '../models/notification_model.dart';

dynamic _jsonDecodeIsolate(String body) => jsonDecode(body);

class ApiException implements Exception {
  final int? statusCode;
  final String message;
  final String? code;

  /// Raw error response, for callers that need structured details.
  final String? body;

  const ApiException({
    this.statusCode,
    required this.message,
    this.code,
    this.body,
  });

  @override
  String toString() => message;
}

class PaginatedResult<T> {
  final List<T> items;
  final int page;
  final int pageSize;
  final int total;
  final int totalPages;

  const PaginatedResult({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.total,
    required this.totalPages,
  });

  bool get hasPreviousPage => page > 1;
  bool get hasNextPage => page < totalPages;
  int get totalItems => total;
}

class ApiService {
  static String? _accessToken;
  static String? _refreshToken;
  static String? _savedRole;

  // Legacy keys are read only to migrate existing installs. New tokens are
  // never written to SharedPreferences.
  static const String _legacyPrefsAccessTokenKey = 'auth.access_token';
  static const String _legacyPrefsRefreshTokenKey = 'auth.refresh_token';
  static const String _prefsRoleKey = 'auth.role';
  static const String _secureAccessTokenKey = 'auth.access_token';
  static const String _secureRefreshTokenKey = 'auth.refresh_token';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  final http.Client _client;
  final String baseUrl;
  // API services are created by both the app-level provider and a handful of
  // individual screens. Keep GET responses shared so disposing a screen does
  // not throw away data that another screen (or a later visit) can reuse.
  static final Map<String, _CachedApiResponse> _responseCache = {};
  static final Map<String, Future<http.Response>> _inFlightGets = {};
  static int _cacheGeneration = 0;

  static const Duration _responseCacheTtl = Duration(minutes: 2);
  static const Duration _dashboardCacheTtl = Duration(minutes: 5);
  // Keep loaded list/detail/page responses available for the active app
  // session. Once fresh data expires, callers still receive the cached
  // response immediately while a background GET refreshes it.
  static const Duration _staleResponseTtl = Duration(hours: 24);
  static const Duration _assetCacheTtl = Duration(hours: 1);
  static const int _persistedBodyLimit = 512 * 1024;

  /// Increases when data may have changed: after a successful save, or when a
  /// push notification arrives. Visible screens listen and reload.
  static final ValueNotifier<int> dataChanges = ValueNotifier<int>(0);

  /// Called once when the server rejects the saved session.
  static VoidCallback? onSessionExpired;

  static Future<bool>? _refreshInFlight;

  /// Runs [load] using only saved responses, without touching the network.
  /// Returns null unless everything it needs was already saved. Screens use it
  /// to show the last known data while the real request is running.
  static Future<T?> peek<T>(Future<T> Function() load) async {
    if (_responseCache.isEmpty) return null;
    final probe = _CacheProbe();
    try {
      final value = await runZoned(load, zoneValues: {#apiPeek: probe});
      return probe.missed ? null : value;
    } catch (_) {
      return null;
    }
  }

  /// Turns on the encrypted on-device cache. Call after the session is restored.
  static Future<void> enableOfflineCache() async {
    final saved = await OfflineCache.instance.open();
    if ((_accessToken ?? '').isEmpty) {
      await OfflineCache.instance.clear();
      return;
    }
    final now = DateTime.now();
    for (final row in saved) {
      try {
        final storedAt = DateTime.fromMillisecondsSinceEpoch(row['t'] as int);
        if (now.difference(storedAt) >= _staleResponseTtl) continue;
        _responseCache[row['k'] as String] = _CachedApiResponse(
          response: http.Response.bytes(
            base64Decode(row['b'] as String),
            200,
            headers: Map<String, String>.from(row['h'] as Map),
          ),
          storedAt: storedAt,
          // Saved data is only for first paint, never served as fresh.
          restored: true,
        );
      } catch (_) {}
    }
  }

  static List<Map<String, dynamic>> _persistableCache() => [
    for (final entry in _responseCache.entries)
      if (!entry.key.startsWith('asset|') &&
          entry.value.response.bodyBytes.length <= _persistedBodyLimit)
        {
          'k': entry.key,
          't': entry.value.storedAt.millisecondsSinceEpoch,
          'h': entry.value.response.headers,
          'b': base64Encode(entry.value.response.bodyBytes),
        },
  ];

  /// Marks all cached data as out of date and tells open screens to reload.
  static void notifyRemoteChange() {
    markCacheStale();
    dataChanges.value++;
  }

  /// The next request for anything goes to the server. Saved data is kept for
  /// [peek].
  static void markCacheStale() {
    _cacheGeneration++;
    _inFlightGets.clear();
    for (final key in _responseCache.keys.toList()) {
      final entry = _responseCache[key]!;
      _responseCache[key] = _CachedApiResponse(
        response: entry.response,
        storedAt: entry.storedAt,
        restored: true,
      );
    }
  }
  static const int _responseCacheLimit = 100;

  ApiService({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      baseUrl = baseUrl ?? ApiConstants.baseUrl;

  Uri _apiUri(String endpoint, {Map<String, String>? queryParameters}) {
    return Uri.parse(
      '${baseUrl.replaceFirst(RegExp(r'/$'), '')}$endpoint',
    ).replace(
      queryParameters: queryParameters == null || queryParameters.isEmpty
          ? null
          : queryParameters,
    );
  }

  void close() {
    _client.close();
  }

  Future<Uint8List?> fetchRemoteBytes(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

    final cacheKey = 'asset|$uri';
    final now = DateTime.now();
    final cached = _responseCache[cacheKey];
    if (cached != null && now.difference(cached.storedAt) < _assetCacheTtl) {
      return cached.response.bodyBytes;
    }
    if (cached != null) _responseCache.remove(cacheKey);

    final existingRequest = _inFlightGets[cacheKey];
    if (existingRequest != null) {
      try {
        final response = await existingRequest;
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        return response.bodyBytes;
      } catch (_) {
        return null;
      }
    }

    final requestGeneration = _cacheGeneration;
    final request = _client.get(uri).timeout(ApiConstants.requestTimeout);
    _inFlightGets[cacheKey] = request;
    try {
      final response = await request;
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      if (requestGeneration == _cacheGeneration) {
        _storeCachedResponse(cacheKey, response);
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    } finally {
      if (identical(_inFlightGets[cacheKey], request))
        _inFlightGets.remove(cacheKey);
    }
  }

  Future<String> fetchHealthStatus() async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.health,
      requiresAuth: false,
    );

    final decoded = _tryDecodeBody(response.body);
    if (decoded is Map<String, dynamic>) {
      final status = decoded['status']?.toString().trim();
      if (status != null && status.isNotEmpty) {
        return status;
      }
    }

    return response.body.trim().isEmpty ? 'ok' : response.body.trim();
  }

  Future<AuthSession> login({required LoginRequest request}) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.authLogin,
      requiresAuth: false,
      body: request.toJson(),
      timeout: ApiConstants.loginRequestTimeout,
      retryOnTimeout: true,
    );

    return _saveLoginResponse(response);
  }

  Future<({String detail, int resendAfter})> sendPhoneOtp({
    required String phone,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.authPhoneSendOtp,
      requiresAuth: false,
      body: {'phone': phone},
      timeout: ApiConstants.loginRequestTimeout,
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid OTP response.',
    );
    final resendAfterRaw = decoded['resend_after'];
    final resendAfter = resendAfterRaw is num
        ? resendAfterRaw.toInt()
        : int.tryParse(resendAfterRaw?.toString() ?? '') ?? 30;
    final detail = decoded['detail'] is String
        ? decoded['detail'] as String
        : 'If this number is registered, an OTP has been sent.';
    return (detail: detail, resendAfter: resendAfter);
  }

  Future<AuthSession> verifyPhoneOtp({
    required String phone,
    required String code,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.authPhoneVerifyOtp,
      requiresAuth: false,
      body: {'phone': phone, 'code': code},
      timeout: ApiConstants.loginRequestTimeout,
    );
    return _saveLoginResponse(response);
  }

  Future<Map<String, dynamic>> registerPushDevice({
    required String token,
    required String platform,
    String? label,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.pushDevicesRegister,
      requiresAuth: true,
      body: {
        'token': token.trim(),
        'platform': platform,
        if (label != null && label.trim().isNotEmpty) 'label': label.trim(),
      },
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is! Map<String, dynamic>) {
      throw const ApiException(message: 'Invalid push device response.');
    }
    return decoded;
  }

  Future<void> unregisterPushDevice(String deviceId) async {
    try {
      await _send(
        method: 'DELETE',
        endpoint: ApiEndpoints.pushDeviceDelete(deviceId),
        requiresAuth: true,
      );
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
    }
  }

  Future<PaginatedResult<NotificationModel>> fetchNotifications({
    ListPagination? pagination,
    bool unreadOnly = false,
  }) async {
    final raw = await fetchPaginatedRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.notifications,
      queryParameters: {'unread_only': '$unreadOnly'},
      candidateKeys: const ['items', 'notifications', 'data', 'results'],
      fallbackMessage: 'Invalid notifications response.',
    );
    return PaginatedResult<NotificationModel>(
      items: raw.items.map(NotificationModel.fromJson).toList(),
      page: raw.page,
      pageSize: raw.pageSize,
      total: raw.total,
      totalPages: raw.totalPages,
    );
  }

  Future<int> fetchUnreadNotificationCount() async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.notificationsUnreadCount,
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is num) return decoded.toInt();
    if (decoded is Map) {
      for (final key in const ['count', 'unread_count', 'unreadCount']) {
        final value = int.tryParse('${decoded[key]}');
        if (value != null) return value;
      }
    }
    return 0;
  }

  Future<void> markNotificationRead(String notificationId) async {
    await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.notificationRead(notificationId),
      requiresAuth: true,
    );
    _invalidateResponseCache();
  }

  Future<void> markAllNotificationsRead() async {
    try {
      await _send(
        method: 'POST',
        endpoint: ApiEndpoints.notificationsReadAll,
        requiresAuth: true,
      );
    } on ApiException catch (error) {
      // Older deployments only expose PATCH; the backend contract accepts both.
      if (error.statusCode != 404 && error.statusCode != 405) rethrow;
      await _send(
        method: 'PATCH',
        endpoint: ApiEndpoints.notificationsReadAll,
        requiresAuth: true,
      );
    }
    _invalidateResponseCache();
  }

  Future<Map<String, dynamic>> sendPushTest() async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.pushDevicesTest,
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  Future<AuthSession> loginWithGoogle({required String idToken}) async {
    if (idToken.trim().isEmpty) {
      throw const ApiException(message: 'Google identity token is missing.');
    }
    try {
      final response = await _send(
        method: 'POST',
        endpoint: GoogleAuthConfig.loginEndpoint,
        requiresAuth: false,
        body: {'credential': idToken},
        timeout: ApiConstants.loginRequestTimeout,
      );
      if (_extractErrorCode(response.body) == 'registration_required') {
        throw const ApiException(code: 'registration_required', message: '');
      }
      return await _saveLoginResponse(response);
    } on ApiException catch (error) {
      final message = error.code == 'registration_required'
          ? 'No CRM account was found. Complete registration to continue.'
          : switch (error.statusCode) {
              409 =>
                'This Google account conflicts with an existing CRM account. Contact your administrator.',
              403 =>
                'Your CRM account is deactivated. Contact your administrator.',
              503 =>
                'Google sign-in is currently unavailable. Please use email sign-in or try again later.',
              _ => error.message,
            };
      throw ApiException(
        statusCode: error.statusCode,
        code: error.code,
        message: message,
      );
    }
  }

  Future<AuthSession> loginWithApple({
    required String identityToken,
    required String nonce,
    String? authorizationCode,
    String? email,
    String? givenName,
    String? familyName,
  }) async {
    if (identityToken.trim().isEmpty) {
      throw const ApiException(message: 'Apple identity token is missing.');
    }
    try {
      final response = await _send(
        method: 'POST',
        endpoint: '/auth/apple',
        requiresAuth: false,
        body: {
          'identity_token': identityToken,
          'nonce': nonce,
          if (authorizationCode != null)
            'authorization_code': authorizationCode,
          if (email != null) 'email': email,
          if (givenName != null) 'first_name': givenName,
          if (familyName != null) 'last_name': familyName,
        },
        timeout: ApiConstants.loginRequestTimeout,
      );
      if (_extractErrorCode(response.body) == 'registration_required') {
        throw const ApiException(code: 'registration_required', message: '');
      }
      return await _saveLoginResponse(response);
    } on ApiException catch (error) {
      if (error.code == 'registration_required') {
        throw const ApiException(
          code: 'registration_required',
          message:
              'No CRM account is linked to this Apple ID. Contact your administrator.',
        );
      }
      // 409 and 503 messages come from the backend and are shown as they are.
      final message = switch (error.statusCode) {
        400
            when error.message.trim().isEmpty ||
                error.message.startsWith('Invalid') =>
          'Apple did not share an email address. Sign in with your email and password.',
        401 => 'Apple sign-in failed. Please try again.',
        403 => 'Your account is deactivated. Contact your administrator.',
        422 => 'Apple sign-in failed. Please try again.',
        _ => error.message,
      };
      throw ApiException(
        statusCode: error.statusCode,
        code: error.code,
        message: message,
      );
    }
  }

  Future<AuthSession> _saveLoginResponse(http.Response response) async {
    final responseBody = response.body.trim();
    final decoded = _requireDecodedMap(
      responseBody,
      fallbackMessage: 'Invalid login response.',
    );

    final token = _extractToken(decoded);
    if (token == null || token.isEmpty) {
      throw const ApiException(message: 'Login token missing in response.');
    }
    final refreshToken = _extractRefreshToken(decoded);

    _invalidateResponseCache();
    _accessToken = token;
    _refreshToken = refreshToken?.trim();
    _savedRole = _extractSavedRole(
      decoded: decoded,
      fallback: _extractUserRole(decoded),
    );
    await _persistAuthState(
      accessToken: token,
      refreshToken: refreshToken,
      role: _savedRole,
    );
    return AuthSession(
      accessToken: token,
      refreshToken: refreshToken,
      message: _extractSuccessMessage(decoded, 'Login successful.'),
      user: _extractUserProfile(decoded),
    );
  }

  Future<ApiResponse<void>> registerOrganization({
    required RegisterOrganizationRequest request,
  }) async {
    http.Response response;
    try {
      response = await _send(
        method: 'POST',
        endpoint: ApiEndpoints.authRegister,
        requiresAuth: false,
        body: request.toJson(),
        timeout: ApiConstants.loginRequestTimeout,
        retryOnTimeout: true,
      );
    } on ApiException catch (error) {
      if (!_shouldRetryRegisterWithLegacyPayload(error, request)) {
        rethrow;
      }

      response = await _send(
        method: 'POST',
        endpoint: ApiEndpoints.authRegister,
        requiresAuth: false,
        body: request.toJson(includeExtendedFields: false),
        timeout: ApiConstants.loginRequestTimeout,
        retryOnTimeout: true,
      );
    }

    final responseBody = response.body.trim();
    final decoded = _tryDecodeBody(responseBody);
    final message = decoded is Map<String, dynamic>
        ? _extractSuccessMessage(decoded, 'Organization created successfully.')
        : 'Organization created successfully.';

    return ApiResponse<void>(
      success: true,
      statusCode: response.statusCode,
      message: message,
      rawBody: responseBody,
    );
  }

  bool _shouldRetryRegisterWithLegacyPayload(
    ApiException error,
    RegisterOrganizationRequest request,
  ) {
    final statusCode = error.statusCode;
    if (!request.hasExtendedFields) {
      return false;
    }

    return statusCode == 400 || statusCode == 422;
  }

  Future<CurrentUserProfile> fetchCurrentUserProfile() async {
    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.authMe,
      requiresAuth: true,
    );
    final responseBody = response.body.trim();
    final decoded = _requireDecodedMap(
      responseBody,
      fallbackMessage: 'Invalid profile response.',
    );
    final profile = _extractUserProfile(decoded);
    if (profile == null) {
      throw const ApiException(message: 'Invalid profile response.');
    }
    return profile;
  }

  Future<TrialStatus> fetchTrialStatus() async {
    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.authMe,
      requiresAuth: true,
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid trial status response.',
    );
    return TrialStatus.fromAuthMeJson(decoded);
  }

  Future<AuthMeResponse> fetchAuthMeDetails() async {
    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    // Never served as fresh (see _cacheTtlForEndpoint), only saved for peek.
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.authMe,
      requiresAuth: true,
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid profile response.',
    );
    return AuthMeResponse.fromJson(decoded);
  }

  Future<Map<String, dynamic>> fetchOrganizationMe() async {
    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.organizationsMe,
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const ApiException(message: 'Invalid organization me response.');
  }

  Future<Map<String, dynamic>> fetchOrganizationSettings() async {
    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.organizationsSettings,
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw const ApiException(
      message: 'Invalid organization settings response.',
    );
  }

  Future<Map<String, dynamic>> fetchOrganizationSettingsView() async {
    final results = await Future.wait([
      fetchOrganizationMe(),
      fetchOrganizationSettings(),
    ]);

    final merged = <String, dynamic>{};
    for (final result in results) {
      merged.addAll(result);
    }
    return merged;
  }

  Future<String?> uploadOrganizationSettingsFile({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.organizationsSettingsUploadFile,
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
    );
    return _extractUploadedUrl(_tryDecodeBody(response.body.trim()));
  }

  Future<String?> uploadFile({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.filesUpload,
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
    );
    return _extractUploadedUrl(_tryDecodeBody(response.body.trim()));
  }

  Future<UploadedFileReference> uploadGenericFile({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.filesUpload,
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid file upload response.',
    );
    return _extractUploadedFileReference(decoded);
  }

  Future<CustomerDocument> uploadCustomerDocument({
    required String customerId,
    required String documentType,
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.customersDocuments(id),
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
      fields: {'document_type': documentType},
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer document upload response.',
    );
    return CustomerDocument.fromJson(decoded);
  }

  Future<List<CustomerDocument>> fetchCustomerDocuments(
    String customerId, {
    String? documentType,
  }) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final type = documentType?.trim();
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.customersDocuments(id),
      requiresAuth: true,
      queryParameters: type == null || type.isEmpty
          ? null
          : {'document_type': type},
    );

    final decoded = _tryDecodeBody(response.body.trim());
    final rawDocuments = _extractGenericList(decoded, const [
      'documents',
      'data',
      'items',
      'results',
    ], fallbackMessage: 'Invalid customer documents response.');

    return rawDocuments
        .whereType<Map<String, dynamic>>()
        .map(CustomerDocument.fromJson)
        .toList();
  }

  Future<String?> uploadOrganizationLogo({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.organizationsSettingsLogo,
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
    );
    return _extractUploadedUrl(_tryDecodeBody(response.body.trim()));
  }

  Future<List<PlanModel>> fetchPlans() async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.plansList,
      requiresAuth: true,
    );

    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is! List) {
      throw const ApiException(message: 'Invalid plans response.');
    }

    return decoded
        .whereType<Map<String, dynamic>>()
        .map(PlanModel.fromJson)
        .toList();
  }

  Future<void> createWorkspaceRole(Map<String, dynamic> payload) async {
    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.rolesList,
      requiresAuth: true,
      body: payload,
    );
  }

  Future<dynamic> adminRead(String path, Map<String, String> query) async {
    if (!const {
      '/attendance',
      '/invoices',
      '/deliveries',
      '/expenses',
      '/sales-returns',
      '/roles',
      '/dashboard/admin',
      '/reports/sales',
      '/reports/purchase',
      '/reports/expense',
      '/reports/customer-outstanding',
      '/reports/supplier-outstanding',
      '/reports/gst-summary',
      '/reports/profit-loss',
      '/reports/payment-collection',
      '/reports/cash-collection',
      '/reports/daily-transaction',
      '/reports/sales-return',
      '/reports/purchase-return',
    }.contains(path)) {
      throw ArgumentError('Unknown report');
    }
    final response = await _sendUncached(
      method: 'GET',
      endpoint: path,
      requiresAuth: true,
      queryParameters: query,
    );
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<List<RoleModel>> fetchRoles() async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.rolesList,
      requiresAuth: true,
    );

    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is! List) {
      throw const ApiException(message: 'Invalid roles response.');
    }

    return decoded
        .whereType<Map<String, dynamic>>()
        .map(RoleModel.fromJson)
        .where(
          (role) => role.id.trim().isNotEmpty && role.name.trim().isNotEmpty,
        )
        .toList();
  }

  Future<List<AppUser>> fetchAssignableUsers() async {
    List<AppUser> assignableOnly(List<AppUser> users) {
      return users.where((user) {
        final role = (user.role ?? '').trim().toLowerCase();
        final systemRole = (user.systemRole ?? '').trim().toLowerCase();
        final roleName = user.roleDetail?.name.trim().toLowerCase();
        return role == 'sales_officer' ||
            role == 'admin' ||
            systemRole == 'staff' ||
            systemRole == 'admin' ||
            roleName == 'sales officer' ||
            roleName == 'admin' ||
            roleName == 'staff';
      }).toList();
    }

    try {
      final rawUsers = await fetchRawList(
        endpoint: ApiEndpoints.usersAssignable,
        candidateKeys: const ['users', 'staff', 'data', 'items', 'results'],
        fallbackMessage: 'Invalid assignable users response.',
      );
      return assignableOnly(rawUsers.map(AppUser.fromJson).toList());
    } on ApiException {
      return assignableOnly(await fetchUsers());
    }
  }

  Future<List<CustomerModel>> fetchCustomers({
    ListPagination? pagination,
    String? search,
    String? category,
    bool? isActive,
    String? assignedSalesOfficerId,
    bool? hasCollectable,
  }) async {
    final paginationKey = pagination?.requestKey;
    final query = CustomerListQuery(
      search: search,
      category: category,
      isActive: isActive,
      assignedSalesOfficerId: assignedSalesOfficerId,
      hasCollectable: hasCollectable,
    ).toQueryParameters();
    query['page'] = '1';
    query['page_size'] = '100';

    final response = await _send(
      pagination: pagination,
      method: 'GET',
      endpoint: ApiEndpoints.customersList,
      requiresAuth: true,
      queryParameters: query.isEmpty ? null : query,
    );

    final decoded = _tryDecodeBody(response.body.trim());
    final rawCustomers = _extractCustomersList(decoded);

    final items = rawCustomers
        .whereType<Map<String, dynamic>>()
        .map(CustomerModel.fromJson)
        .where((customer) => customer.name.trim().isNotEmpty)
        .toList();
    return pagination?.read(decoded, items, requestKey: paginationKey) ?? items;
  }

  Future<PaginatedResult<CustomerModel>> fetchPaginatedCustomers({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? category,
    bool? isActive,
    String? assignedSalesOfficerId,
  }) async {
    final raw = await fetchPaginatedRawList(
      endpoint: ApiEndpoints.customersList,
      queryParameters: _cleanQuery({
        'page': '$page',
        'page_size': '$pageSize',
        'search': search,
        'category': category,
        'is_active': isActive?.toString(),
        'assigned_sales_officer_id': assignedSalesOfficerId,
      }),
      candidateKeys: const ['customers', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid customers response.',
    );
    return PaginatedResult<CustomerModel>(
      items: raw.items.map(CustomerModel.fromJson).toList(),
      page: raw.page,
      pageSize: raw.pageSize,
      total: raw.total,
      totalPages: raw.totalPages,
    );
  }

  Future<List<Map<String, dynamic>>> fetchRawList({
    ListPagination? pagination,
    required String endpoint,
    Map<String, String>? queryParameters,
    List<String> candidateKeys = const ['data', 'items', 'results'],
    String fallbackMessage = 'Invalid list response.',
    Duration? timeout,
    bool retryOnTimeout = false,
  }) async {
    final result = await fetchPaginatedRawList(
      pagination: pagination,
      endpoint: endpoint,
      queryParameters: {'page': '1', 'page_size': '100', ...?queryParameters},
      candidateKeys: candidateKeys,
      fallbackMessage: fallbackMessage,
      timeout: timeout,
      retryOnTimeout: retryOnTimeout,
    );
    return result.items;
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedRawList({
    ListPagination? pagination,
    required String endpoint,
    Map<String, String>? queryParameters,
    List<String> candidateKeys = const ['data', 'items', 'results'],
    String fallbackMessage = 'Invalid list response.',
    Duration? timeout,
    bool retryOnTimeout = false,
  }) async {
    final paginationKey = pagination?.requestKey;
    queryParameters = {...?queryParameters, ...?pagination?.query};
    final response = await _send(
      pagination: pagination,
      method: 'GET',
      endpoint: endpoint,
      requiresAuth: true,
      queryParameters: queryParameters,
      timeout: timeout,
      retryOnTimeout: retryOnTimeout,
    );
    final decoded = await _tryDecodeBodyAsync(response.body.trim());
    final rawItems = _extractGenericList(
      decoded,
      candidateKeys,
      fallbackMessage: fallbackMessage,
    );
    final items = rawItems.whereType<Map<String, dynamic>>().toList();
    final pageItems =
        pagination?.read(decoded, items, requestKey: paginationKey) ?? items;
    final meta = decoded is Map<String, dynamic>
        ? _extractPaginationMeta(decoded)
        : const <String, dynamic>{};
    final requestedPage = int.tryParse(queryParameters['page'] ?? '') ?? 1;
    final requestedPageSize =
        int.tryParse(queryParameters['page_size'] ?? '') ?? items.length;
    final total = _readMetaInt(meta, const ['total', 'count'], items.length);
    final pageSize = _readMetaInt(meta, const [
      'page_size',
      'pageSize',
      'per_page',
      'perPage',
      'limit',
    ], requestedPageSize);
    return PaginatedResult<Map<String, dynamic>>(
      items: pageItems,
      page: _readMetaInt(meta, const ['page', 'current_page'], requestedPage),
      pageSize: pageSize,
      total: total,
      totalPages: _readMetaInt(meta, const [
        'total_pages',
        'totalPages',
        'pages',
      ], total == 0 || pageSize == 0 ? 0 : (total / pageSize).ceil()),
    );
  }

  Future<AdminDashboardData> fetchAdminDashboard({
    String? dateFrom,
    String? dateTo,
    String? customerId,
    String? supplierId,
    String? warehouseId,
    String? branchId,
  }) async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.adminDashboard,
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'date_from': dateFrom,
        'date_to': dateTo,
        'customer_id': customerId,
        'supplier_id': supplierId,
        'warehouse_id': warehouseId,
        'branch_id': branchId,
      }),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid admin dashboard response.',
    );
    return AdminDashboardData.fromJson(decoded);
  }

  Future<Map<String, dynamic>> fetchSalesDashboard({
    String period = 'today',
    String? dateFrom,
    String? dateTo,
  }) async {
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.salesDashboard,
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'period': period,
        'date_from': dateFrom,
        'date_to': dateTo,
      }),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid sales dashboard response.',
    );
  }

  Future<Map<String, dynamic>> fetchDeliveryDashboard({
    String period = 'today',
    String? dateFrom,
    String? dateTo,
  }) async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.deliveryDashboard,
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'period': period,
        'date_from': dateFrom,
        'date_to': dateTo,
      }),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid delivery dashboard response.',
    );
  }

  Future<Map<String, dynamic>> fetchDeliveryPartnerDashboard() async {
    http.Response response;
    try {
      response = await _send(
        method: 'GET',
        endpoint: ApiEndpoints.deliveryPartnerDashboard,
        requiresAuth: true,
      );
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
      response = await _send(
        method: 'GET',
        endpoint: '${ApiEndpoints.deliveryPartnerDashboard}/',
        requiresAuth: true,
      );
    }

    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid delivery partner dashboard response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryPartnerCompanyOrders({
    ListPagination? pagination,
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? search,
    int limit = 50,
    int offset = 0,
  }) async {
    final queryParameters = _cleanQuery({
      'status': status,
      'fulfilment_status': fulfilmentStatus,
      'customer_id': customerId,
      'search': search,
      'limit': '${pagination?.pageSize ?? limit}',
      'offset':
          '${pagination == null ? offset : (pagination.page - 1) * pagination.pageSize}',
    });
    const candidateKeys = ['orders', 'data', 'items', 'results'];
    const fallbackMessage = 'Invalid delivery partner company orders response.';

    // Same unfiltered tenant order list as the Orders screen. No assignee exclusion.
    try {
      return await fetchRawList(
        pagination: pagination,
        endpoint: ApiEndpoints.ordersList,
        queryParameters: queryParameters,
        candidateKeys: candidateKeys,
        fallbackMessage: fallbackMessage,
      );
    } on ApiException catch (error) {
      if (![403, 404].contains(error.statusCode)) rethrow;
      // Delivery-only roles can use their dedicated authorized company list.
    }
    try {
      return await fetchRawList(
        pagination: pagination,
        endpoint: ApiEndpoints.deliveryPartnerDashboardOrders,
        queryParameters: queryParameters,
        candidateKeys: candidateKeys,
        fallbackMessage: fallbackMessage,
      );
    } on ApiException catch (error) {
      if (error.statusCode != 404) rethrow;
      return fetchRawList(
        pagination: pagination,
        endpoint: '${ApiEndpoints.deliveryPartnerDashboardOrders}/',
        queryParameters: queryParameters,
        candidateKeys: candidateKeys,
        fallbackMessage: fallbackMessage,
      );
    }
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryPartnerDeliveries({
    ListPagination? pagination,
    required String deliveryPartnerId,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.deliveriesList,
      queryParameters: _cleanQuery({'delivery_partner_id': deliveryPartnerId}),
      candidateKeys: const ['deliveries', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid deliveries response.',
      timeout: const Duration(seconds: 60),
      retryOnTimeout: true,
    );
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryCollections({
    ListPagination? pagination,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.deliveryCollections,
      candidateKeys: const ['collections', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid delivery collections response.',
      timeout: const Duration(seconds: 60),
      retryOnTimeout: true,
    );
  }

  /// Posts a pending field collection to the customer's balance.
  Future<void> confirmDeliveryCollection(String collectionId) async {
    final id = collectionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing collection id.');
    }
    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveryCollectionReconcile(id),
      requiresAuth: true,
      body: const {},
    );
  }

  Future<Map<String, dynamic>> fetchDeliveryCollectionsView({
    required String view,
    String? status,
    ListPagination? pagination,
  }) async {
    final paginationKey = pagination?.requestKey;
    final queryParameters = {
      'view': view,
      if (status != null) 'status': status,
      ...?_cleanQuery({}),
      ...?pagination?.query,
    };
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.deliveryCollections,
      requiresAuth: true,
      queryParameters: queryParameters,
      timeout: const Duration(seconds: 60),
      retryOnTimeout: true,
    );
    final decoded = await _tryDecodeBodyAsync(response.body.trim());
    final rawItems = _extractGenericList(decoded, const [
      'items',
      'collections',
      'data',
      'results',
    ], fallbackMessage: 'Invalid delivery collections response.');
    final items = rawItems.whereType<Map<String, dynamic>>().toList();
    final pageItems =
        pagination?.read(decoded, items, requestKey: paginationKey) ?? items;
    final summary =
        (decoded is Map<String, dynamic> ? decoded['summary'] : null)
            as Map<String, dynamic>?;
    return {'items': pageItems, 'summary': summary ?? {}, 'view': view};
  }

  Future<Map<String, dynamic>> recordCustomerCollection({
    required String customerId,
    required double amount,
    required String paymentMethod,
    required String paymentDate,
    String? reference,
    String? notes,
    String? paymentProofUrl,
  }) async {
    final trimmedReference = reference?.trim() ?? '';
    final trimmedNotes = notes?.trim() ?? '';
    final trimmedPaymentProofUrl = paymentProofUrl?.trim() ?? '';
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.customerPaymentCollections,
      requiresAuth: true,
      body: {
        'customer_id': customerId,
        'amount': amount,
        'payment_method': paymentMethod,
        'payment_date': paymentDate,
        'source': 'delivery_partner',
        if (trimmedReference.isNotEmpty) 'reference': trimmedReference,
        if (trimmedNotes.isNotEmpty) 'notes': trimmedNotes,
        if (trimmedPaymentProofUrl.isNotEmpty)
          'payment_proof_url': trimmedPaymentProofUrl,
      },
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer collection response.',
    );
  }

  Future<Map<String, dynamic>> recordOrderPayment({
    required String orderId,
    required Map<String, dynamic> payload,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersPayments(id),
      requiresAuth: true,
      body: payload,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid order payment response.',
    );
  }

  Future<Map<String, dynamic>> confirmOrderPickup({
    required String orderId,
    required Map<String, dynamic> payload,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersPickupConfirm(id),
      requiresAuth: true,
      body: payload,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid pickup confirmation response.',
    );
  }

  Future<Map<String, dynamic>> fetchOrderWhatsAppHistory(String orderId) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    // Always bypass the GET cache: automatic rows are created by other endpoints
    // (/deliveries, /customers) so the cache would hide new rows.
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.ordersWhatsappHistory(id),
      requiresAuth: true,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Unable to load WhatsApp history.',
    );
  }

  Future<List<int>> downloadInvoicePdf(
    String invoiceId, {
    String format = 'detailed',
  }) async {
    final id = invoiceId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing invoice id.');
    }
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.invoicesPdf(id),
      requiresAuth: true,
      queryParameters: {'format': format},
      timeout: const Duration(seconds: 60),
    );
    if (response.statusCode != 200) {
      final detail = _extractDetailText(
        response.body,
        'The invoice PDF could not be loaded.',
      );
      throw ApiException(statusCode: response.statusCode, message: detail);
    }
    return response.bodyBytes;
  }

  Future<List<int>> downloadPaymentReceiptPdf(
    String orderId,
    String paymentId,
  ) async {
    final oid = orderId.trim();
    final pid = paymentId.trim();
    if (oid.isEmpty) throw const ApiException(message: 'Missing order id.');
    if (pid.isEmpty) throw const ApiException(message: 'Missing payment id.');
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.ordersPaymentReceiptPdf(oid, pid),
      requiresAuth: true,
      timeout: const Duration(seconds: 60),
    );
    if (response.statusCode != 200) {
      final detail = _extractDetailText(
        response.body,
        'The receipt PDF could not be loaded.',
      );
      throw ApiException(statusCode: response.statusCode, message: detail);
    }
    return response.bodyBytes;
  }

  String _extractDetailText(String body, String fallback) {
    try {
      final d = _tryDecodeBody(body.trim());
      if (d is Map) {
        final detail = d['detail'];
        if (detail is String && detail.isNotEmpty) return detail;
        if (detail is Map && detail['message'] is String)
          return detail['message'] as String;
        if (detail is List) {
          final msgs = detail
              .map((e) => e is Map ? '${e['msg']}' : '$e')
              .where((s) => s.isNotEmpty);
          if (msgs.isNotEmpty) return msgs.join(', ');
        }
        final msg = d['message'];
        if (msg is String && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return fallback;
  }

  // Sends the latest invoice (or a specific one when invoiceId is supplied).
  // HTTP 200 can still carry status "failed" or "skipped" — check "status"/"error".
  Future<Map<String, dynamic>> resendOrderInvoice({
    required String orderId,
    String? invoiceId,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersWhatsappInvoice(id),
      requiresAuth: true,
      body: invoiceId != null ? {'invoice_id': invoiceId} : {},
      timeout: const Duration(seconds: 60),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Failed to send invoice on WhatsApp.',
    );
  }

  // Delivery-partner invoice resend (restricted route). Same response shape as
  // resendOrderInvoice. 429 RESEND_TOO_SOON = one send per order per 30 s.
  Future<Map<String, dynamic>> resendDeliveryOrderInvoice({
    required String orderId,
    String? invoiceId,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveryOrdersWhatsappInvoice(id),
      requiresAuth: true,
      body: invoiceId != null ? {'invoice_id': invoiceId} : {},
      timeout: const Duration(seconds: 60),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Failed to send invoice on WhatsApp.',
    );
  }

  // Returns the WhatsApp history row. HTTP 200 can still carry status "failed"
  // or "skipped" — always check the returned map's "status" and "error" fields.
  Future<Map<String, dynamic>> resendOrderReceipt({
    required String orderId,
    required String paymentId,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersWhatsappReceipt(id),
      requiresAuth: true,
      body: {'payment_id': paymentId},
      timeout: const Duration(seconds: 60),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Failed to resend receipt on WhatsApp.',
    );
  }

  Future<DeliveryDetail> fetchDeliveryById(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.deliveriesDetail(id),
      requiresAuth: true,
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid delivery detail response.',
    );
    return DeliveryDetail.fromJson(decoded);
  }

  Future<List<int>> downloadDeliveryChallan(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.deliveriesChallanPdf(id),
      requiresAuth: true,
    );
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> acceptDelivery(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesAccept(id),
      requiresAuth: true,
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid accept delivery response.',
    );
  }

  Future<Map<String, dynamic>> rejectDelivery({
    required String deliveryId,
    required String reason,
  }) async {
    final id = deliveryId.trim();
    final trimmedReason = reason.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }
    if (trimmedReason.isEmpty) {
      throw const ApiException(message: 'Missing rejection reason.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesReject(id),
      requiresAuth: true,
      body: {'reason': trimmedReason},
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid reject delivery response.',
    );
  }

  Future<Map<String, dynamic>> confirmDelivery({
    required String deliveryId,
    required Map<String, dynamic> payload,
  }) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesConfirm(id),
      requiresAuth: true,
      body: payload,
      timeout: const Duration(seconds: 60),
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid confirm delivery response.',
    );
  }

  Future<DeliveryCapacity> fetchDeliveryCapacity(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.deliveriesAppCapacity(id),
      requiresAuth: true,
    );
    final payload = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid delivery capacity response.',
    );
    return DeliveryCapacity.fromJson(payload);
  }

  Future<Map<String, dynamic>> confirmAppDelivery({
    required String deliveryId,
    required Map<String, dynamic> payload,
  }) async {
    final id = deliveryId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesAppConfirm(id),
      requiresAuth: true,
      body: payload,
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid app delivery confirmation response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchOrders({
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? assignedDeliveryPartnerId,
    String? search,
  }) {
    return fetchRawList(
      endpoint: ApiEndpoints.ordersList,
      queryParameters: _cleanQuery({
        'status': status,
        'fulfilment_status': fulfilmentStatus,
        'customer_id': customerId,
        'assigned_delivery_partner_id': assignedDeliveryPartnerId,
        'search': search,
      }),
      candidateKeys: const ['orders', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid orders response.',
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedOrders({
    int page = 1,
    int limit = 10,
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? assignedDeliveryPartnerId,
    String? search,
  }) async {
    final paging = ListPagination()
      ..page = page < 1 ? 1 : page
      ..pageSize = limit < 1 ? 10 : limit;
    try {
      final result = await fetchPaginatedRawList(
        pagination: paging,
        endpoint: ApiEndpoints.ordersList,
        queryParameters: _cleanQuery({
          'status': status,
          'fulfilment_status': fulfilmentStatus,
          'customer_id': customerId,
          'assigned_delivery_partner_id': assignedDeliveryPartnerId,
          'search': search,
        }),
        candidateKeys: const ['orders', 'data', 'items', 'results'],
        fallbackMessage: 'Invalid orders response.',
      );
      return PaginatedResult<Map<String, dynamic>>(
        items: result.items,
        page: paging.page,
        pageSize: paging.pageSize,
        total: paging.total,
        totalPages: paging.totalPages,
      );
    } finally {
      paging.dispose();
    }
  }

  Future<Map<String, dynamic>> fetchOrderById(String orderId) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }

    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.ordersDetail(id),
      requiresAuth: true,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid order detail response.',
    );
  }

  Future<Map<String, dynamic>> createOrder({
    required Map<String, dynamic> request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersList,
      requiresAuth: true,
      body: request,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid create order response.',
    );
  }

  /// Creates the order and completes its delivery in one request. Retrying
  /// with the same [idempotencyKey] and body never creates a second order.
  Future<Map<String, dynamic>> createOrderAndDeliver({
    required Map<String, dynamic> request,
    required String idempotencyKey,
  }) async {
    final response = await _sendUncached(
      method: 'POST',
      endpoint: ApiEndpoints.ordersCreateAndDeliver,
      requiresAuth: true,
      body: request,
      timeout: const Duration(seconds: 60),
      extraHeaders: {'Idempotency-Key': idempotencyKey},
    );
    // The new order changes orders, stock, deliveries and balances.
    _invalidateCacheForEndpoint(ApiEndpoints.ordersList);
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid create order response.',
    );
  }

  Future<CustomerOverview> fetchCustomerOverview(String customerId) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    // Uncached: photo and document links in the response expire.
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.customersOverview(id),
      requiresAuth: true,
    );
    return CustomerOverview.fromJson(
      _requireDecodedMap(
        response.body.trim(),
        fallbackMessage: 'Invalid customer overview response.',
      ),
    );
  }

  Future<Map<String, dynamic>> updateOrder({
    required String orderId,
    required Map<String, dynamic> request,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.ordersDetail(id),
      requiresAuth: true,
      body: request,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid update order response.',
    );
  }

  Future<Map<String, dynamic>> assignOrderDeliveryPartner({
    required String orderId,
    required String deliveryPartnerId,
  }) async {
    final id = orderId.trim();
    final partnerId = deliveryPartnerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }
    if (partnerId.isEmpty) {
      throw const ApiException(message: 'Missing delivery partner id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.ordersAssignDeliveryPartner(id),
      requiresAuth: true,
      body: {'delivery_partner_id': partnerId},
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid assign delivery partner response.',
    );
  }

  Future<Map<String, dynamic>> confirmOrder(String orderId) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.ordersConfirm(id),
      requiresAuth: true,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid confirm order response.',
    );
  }

  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    required String reason,
    String? notes,
  }) async {
    final id = orderId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing order id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.ordersCancel(id),
      requiresAuth: true,
      body: _cleanQuery({'reason': reason, 'notes': notes}),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid cancel order response.',
    );
  }

  Future<Map<String, dynamic>?> fetchCurrentVehicleStock(
    String deliveryPartnerId,
  ) async {
    final id = deliveryPartnerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery partner id.');
    }

    http.Response response;
    try {
      response = await _sendUncached(
        method: 'GET',
        endpoint: ApiEndpoints.vehicleStockCurrent(id),
        requiresAuth: true,
      );
    } on ApiException catch (error) {
      if (error.statusCode == 404) {
        return null;
      }
      rethrow;
    }
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded == null) {
      if (response.statusCode == 204 || response.body.trim() == 'null')
        return null;
      throw const ApiException(
        message: 'Could not verify current vehicle stock.',
      );
    }
    if (decoded is Map<String, dynamic>) {
      if (decoded.containsKey('data') &&
          decoded['data'] == null &&
          decoded.length == 1)
        return null;
      final data = decoded['data'];
      if (data is Map<String, dynamic>) return data;
      final session = decoded['session'];
      if (session is Map<String, dynamic>) return session;
      final stock = decoded['vehicle_stock'];
      if (stock is Map<String, dynamic>) return stock;
      return decoded;
    }
    throw const ApiException(message: 'Invalid vehicle stock response.');
  }

  Future<List<Map<String, dynamic>>> fetchVehicleStockSessions({
    ListPagination? pagination,
    String? status,
    String? deliveryPartnerId,
  }) async {
    final paginationKey = pagination?.requestKey;
    final response = await _send(
      pagination: pagination,
      method: 'GET',
      endpoint: ApiEndpoints.vehicleStock,
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'status': status,
        'delivery_partner_id': deliveryPartnerId,
      }),
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is List) {
      return pagination?.read(
            decoded,
            decoded.whereType<Map<String, dynamic>>().toList(),
            requestKey: paginationKey,
          ) ??
          decoded.whereType<Map<String, dynamic>>().toList();
    }
    if (decoded is Map<String, dynamic>) {
      for (final key in const [
        'vehicle_stock',
        'vehicleStock',
        'sessions',
        'data',
        'items',
        'results',
      ]) {
        final value = decoded[key];
        if (value is List) {
          return pagination?.read(
                decoded,
                value.whereType<Map<String, dynamic>>().toList(),
                requestKey: paginationKey,
              ) ??
              value.whereType<Map<String, dynamic>>().toList();
        }
      }
      return pagination?.read(decoded, [decoded], requestKey: paginationKey) ??
          [decoded];
    }
    throw const ApiException(message: 'Invalid vehicle stock response.');
  }

  /// Confirms a draft/pending load. Safe to repeat; returns the full run.
  Future<Map<String, dynamic>> confirmVehicleStock(String sessionId) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.vehicleStockConfirm(id),
      requiresAuth: true,
      body: const {},
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid confirm load response.',
    );
  }

  Future<Map<String, dynamic>> addExtraVehicleStock({
    required String sessionId,
    required List<Map<String, dynamic>> items,
  }) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }
    if (items.isEmpty) {
      throw const ApiException(message: 'Add at least one product to load.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.vehicleStockExtraLoad(id),
      requiresAuth: true,
      body: {
        'items': items
            .map(
              (item) => {
                'product_id': item['product_id'] ?? item['productId'],
                if ((item['variant_id'] ?? item['variantId']) != null)
                  'variant_id': item['variant_id'] ?? item['variantId'],
                'quantity': item['quantity'] ?? item['loaded_qty'] ?? 0,
              },
            )
            .toList(),
      },
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid extra vehicle load response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchVehicleStockReconciliations(
    String sessionId,
  ) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }
    return fetchRawList(
      endpoint: ApiEndpoints.vehicleStockReconciliations(id),
      candidateKeys: const ['reconciliations', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid vehicle stock reconciliations response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchAssignedVehicles(
    String deliveryPartnerId,
  ) {
    final id = deliveryPartnerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery partner id.');
    }
    return fetchRawList(
      endpoint: ApiEndpoints.vehiclesList,
      queryParameters: {'default_driver_id': id, 'status': 'active'},
      candidateKeys: const ['vehicles', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid vehicles response.',
    );
  }

  Future<Map<String, dynamic>> loadDeliveryBatch(
    List<String> deliveryIds,
  ) async {
    final ids = deliveryIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) {
      throw const ApiException(
        message: 'Select at least one delivery to load.',
      );
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesLoadBatch,
      requiresAuth: true,
      body: {'delivery_ids': ids},
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid batch loading response.',
    );
  }

  Future<Map<String, dynamic>> loadVehicleStock({
    required String deliveryPartnerId,
    required DateTime date,
    required List<Map<String, dynamic>> items,
  }) async {
    final id = deliveryPartnerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing delivery partner id.');
    }
    if (items.isEmpty) {
      throw const ApiException(message: 'Add at least one product to load.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.vehicleStockLoading,
      requiresAuth: true,
      body: {
        'delivery_partner_id': id,
        'date': _formatApiDate(date),
        'items': items
            .map(
              (item) => {
                'product_id': item['product_id'] ?? item['productId'],
                'loaded_qty': item['loaded_qty'] ?? item['loadedQty'] ?? 0,
              },
            )
            .toList(),
      },
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid vehicle loading response.',
    );
  }

  Future<Map<String, dynamic>> submitEndOfDayReturn({
    required String sessionId,
    required List<Map<String, dynamic>> items,
  }) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.vehicleStockEndOfDay(id),
      requiresAuth: true,
      body: {'items': items},
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid end of day return response.',
    );
  }

  /// The shared Customer Type values and Category suggestions.
  Future<Map<String, dynamic>> fetchCustomerTypes() async {
    final response = await _send(
      method: 'GET',
      endpoint: '${ApiEndpoints.customersList}/types',
      requiresAuth: true,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer types response.',
    );
  }

  /// Every load waiting for closure approval (Admin / Accountant).
  Future<List<Map<String, dynamic>>> fetchPendingClosures() async {
    final response = await _send(
      method: 'GET',
      endpoint: '${ApiEndpoints.vehicleStock}/closures/pending',
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is! List) {
      throw const ApiException(message: 'Invalid closure list response.');
    }
    return decoded.whereType<Map<String, dynamic>>().toList();
  }

  /// Approves a closure request, or rejects it when [rejectReason] is given.
  Future<void> reviewVehicleStockClosure({
    required String sessionId,
    String? rejectReason,
  }) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }
    await _send(
      method: 'POST',
      endpoint: rejectReason == null
          ? ApiEndpoints.vehicleStockApprove(id)
          : ApiEndpoints.vehicleStockReject(id),
      requiresAuth: true,
      body: {'reason': ?rejectReason},
    );
  }

  Future<Map<String, dynamic>> reconcileVehicleStock({
    required String sessionId,
    required Map<String, dynamic> payload,
  }) async {
    final id = sessionId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing vehicle stock session id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.vehicleStockReconcile(id),
      requiresAuth: true,
      body: payload,
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid vehicle stock reconciliation response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchMyAttendance({
    ListPagination? pagination,
  }) async {
    final paginationKey = pagination?.requestKey;
    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.attendanceMe,
      requiresAuth: true,
      queryParameters: {'page': '1', 'page_size': '100', ...?pagination?.query},
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is List) {
      return pagination?.read(
            decoded,
            decoded.whereType<Map<String, dynamic>>().toList(),
            requestKey: paginationKey,
          ) ??
          decoded.whereType<Map<String, dynamic>>().toList();
    }
    if (decoded is Map<String, dynamic>) {
      for (final key in const [
        'attendance',
        'records',
        'data',
        'items',
        'results',
      ]) {
        final value = decoded[key];
        if (value is List) {
          return pagination?.read(
                decoded,
                value.whereType<Map<String, dynamic>>().toList(),
                requestKey: paginationKey,
              ) ??
              value.whereType<Map<String, dynamic>>().toList();
        }
        if (value is Map<String, dynamic>) {
          return pagination?.read(decoded, [
                value,
              ], requestKey: paginationKey) ??
              [value];
        }
      }
      return pagination?.read(decoded, [decoded], requestKey: paginationKey) ??
          [decoded];
    }
    throw const ApiException(message: 'Invalid attendance response.');
  }

  /// Company Admin correction for a staff member who forgot to log out.
  Future<void> setAttendanceLogout(String recordId, DateTime logout) async {
    final id = recordId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing attendance record id.');
    }
    await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.attendanceRecord(id),
      requiresAuth: true,
      body: {'final_check_out': logout.toUtc().toIso8601String()},
    );
  }

  Future<Map<String, dynamic>> checkInAttendance(String type) async {
    final checkpointType = type.trim();
    if (checkpointType.isEmpty) {
      throw const ApiException(message: 'Missing attendance checkpoint type.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.attendanceCheckIn,
      requiresAuth: true,
      body: {'type': checkpointType},
    );
    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) return data;
      final attendance = decoded['attendance'];
      if (attendance is Map<String, dynamic>) return attendance;
      return decoded;
    }
    return const <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> fetchMyLeaves({
    ListPagination? pagination,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.leavesMe,
      candidateKeys: const ['leaves', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid leaves response.',
    );
  }

  Future<Map<String, dynamic>> createLeave({
    required String leaveType,
    required DateTime startDate,
    required DateTime endDate,
    required String reason,
  }) async {
    final type = leaveType.trim();
    final trimmedReason = reason.trim();
    if (type.isEmpty) {
      throw const ApiException(message: 'Leave type is required.');
    }
    if (trimmedReason.isEmpty) {
      throw const ApiException(message: 'Leave reason is required.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.leavesList,
      requiresAuth: true,
      body: {
        'leave_type': type,
        'start_date': _formatApiDate(startDate),
        'end_date': _formatApiDate(endDate),
        'reason': trimmedReason,
      },
    );

    return _extractLeavePayload(
      response.body.trim(),
      fallbackMessage: 'Invalid create leave response.',
    );
  }

  Future<void> deleteLeave(String leaveId) async {
    final id = leaveId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing leave id.');
    }

    await _send(
      method: 'DELETE',
      endpoint: ApiEndpoints.leaveDetail(id),
      requiresAuth: true,
    );
  }

  Future<void> shareMyLocation({
    required double latitude,
    required double longitude,
    double? accuracyMeters,
    String? label,
    DateTime? capturedAt,
  }) async {
    final payload = <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
    };
    if (accuracyMeters != null) {
      payload['accuracy_meters'] = accuracyMeters;
    }
    final trimmedLabel = label?.trim();
    if (trimmedLabel != null && trimmedLabel.isNotEmpty) {
      payload['label'] = trimmedLabel;
    }
    if (capturedAt != null) {
      payload['captured_at'] = capturedAt.toUtc().toIso8601String();
    }

    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.usersMeLocation,
      requiresAuth: true,
      body: payload,
    );
  }

  Future<List<String>> fetchExpenseCategories() async {
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.expenseCategories,
      requiresAuth: true,
    );
    final decoded = _tryDecodeBody(response.body.trim());
    return _extractExpenseCategories(decoded);
  }

  Future<List<DeliveryExpense>> fetchExpenses({
    ListPagination? pagination,
    String? submittedBy,
  }) async {
    final paginationKey = pagination?.requestKey;
    final response = await _send(
      pagination: pagination,
      method: 'GET',
      endpoint: ApiEndpoints.expensesList,
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'page': '1',
        'page_size': '100',
        'submitted_by': submittedBy,
      }),
    );
    final decoded = _tryDecodeBody(response.body.trim());
    final items = _extractExpensesList(
      decoded,
    ).map((item) => DeliveryExpense.fromJson(item)).toList();
    return pagination?.read(decoded, items, requestKey: paginationKey) ?? items;
  }

  Future<DeliveryExpense> createExpense(DeliveryExpenseRequest request) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.expensesList,
      requiresAuth: true,
      body: request.toJson(),
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid create expense response.',
    );
    return DeliveryExpense.fromJson(_extractExpenseMap(decoded));
  }

  Future<DeliveryExpense> updateExpense({
    required String expenseId,
    required DeliveryExpenseRequest request,
  }) async {
    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.expenseDetail(expenseId),
      requiresAuth: true,
      body: request.toJson(),
    );
    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid update expense response.',
    );
    return DeliveryExpense.fromJson(_extractExpenseMap(decoded));
  }

  Future<void> deleteExpense(String expenseId) async {
    await _send(
      method: 'DELETE',
      endpoint: ApiEndpoints.expenseDetail(expenseId),
      requiresAuth: true,
    );
  }

  Future<String?> uploadExpenseReceipt({
    required String expenseId,
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final response = await _sendMultipart(
      method: 'POST',
      endpoint: ApiEndpoints.expenseReceipt(expenseId),
      requiresAuth: true,
      fileBytes: fileBytes,
      fileName: fileName,
    );
    return _extractUploadedUrl(_tryDecodeBody(response.body.trim()));
  }

  Future<List<Map<String, dynamic>>> fetchLeads({
    ListPagination? pagination,
    String? status,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.leadsList,
      queryParameters: _cleanQuery({'status': status}),
      candidateKeys: const ['leads', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid leads response.',
    );
  }

  Future<Map<String, dynamic>> fetchLeadById(String leadId) async {
    final id = leadId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing lead id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.leadsDetail(id),
      requiresAuth: true,
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid lead detail response.',
    );

    final leadPayload = decoded['lead'];
    if (leadPayload is Map<String, dynamic>) {
      return leadPayload;
    }

    final dataPayload = decoded['data'];
    if (dataPayload is Map<String, dynamic>) {
      return dataPayload;
    }

    return decoded;
  }

  Future<Map<String, dynamic>> createLead({
    required Map<String, dynamic> request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.leadsList,
      requiresAuth: true,
      body: request,
    );

    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid lead create response.',
    );
  }

  Future<Map<String, dynamic>> updateLead({
    required String leadId,
    required Map<String, dynamic> request,
  }) async {
    final id = leadId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing lead id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.leadsDetail(id),
      requiresAuth: true,
      body: request,
    );

    final body = response.body.trim();
    if (body.isEmpty) return const <String, dynamic>{};

    return _requireDecodedMap(
      body,
      fallbackMessage: 'Invalid lead update response.',
    );
  }

  Future<Map<String, dynamic>> convertLeadToCustomer({
    required String leadId,
    required Map<String, dynamic> request,
  }) async {
    final id = leadId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing lead id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.leadsConvert(id),
      requiresAuth: true,
      body: request,
    );

    final body = response.body.trim();
    if (body.isEmpty) return const <String, dynamic>{};
    return _requireDecodedMap(
      body,
      fallbackMessage: 'Invalid lead conversion response.',
    );
  }

  Future<List<FieldRow>> fieldActivity({required bool visits}) => readActivity(
    visits,
    (query) async {
      final response = await _sendUncached(
        method: 'GET',
        endpoint: visits ? ApiEndpoints.visitsList : ApiEndpoints.followUpsList,
        requiresAuth: true,
        queryParameters: query,
      );
      return jsonDecode(utf8.decode(response.bodyBytes));
    },
  );

  Future<void> completeFieldActivity(
    bool visit,
    String id,
    String feedback,
  ) async {
    final key = safeWorkId(id);
    await _send(
      method: visit ? 'PATCH' : 'POST',
      requiresAuth: true,
      endpoint: visit
          ? '${ApiEndpoints.visitsList}/$key'
          : '${ApiEndpoints.followUpsList}/$key/complete',
      body: visit
          ? {'status': 'completed', 'outcome': feedback}
          : {'outcome_notes': feedback},
    );
  }

  Future<Map<String, dynamic>> createVisit({
    required Map<String, dynamic> request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.visitsList,
      requiresAuth: true,
      body: request,
    );

    final body = response.body.trim();
    if (body.isEmpty) return const <String, dynamic>{};
    return _requireDecodedMap(
      body,
      fallbackMessage: 'Invalid visit create response.',
    );
  }

  Future<Map<String, dynamic>> createFollowUp({
    required Map<String, dynamic> request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.followUpsList,
      requiresAuth: true,
      body: request,
    );

    final body = response.body.trim();
    if (body.isEmpty) return const <String, dynamic>{};
    return _requireDecodedMap(
      body,
      fallbackMessage: 'Invalid follow-up create response.',
    );
  }

  Future<Map<String, dynamic>> createVisitFollowUp({
    required String visitId,
    required Map<String, dynamic> request,
  }) async {
    final id = visitId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing visit id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.visitFollowUps(id),
      requiresAuth: true,
      body: request,
    );

    final body = response.body.trim();
    if (body.isEmpty) return const <String, dynamic>{};
    return _requireDecodedMap(
      body,
      fallbackMessage: 'Invalid visit follow-up response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchQuotations({
    ListPagination? pagination,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.quotationsList,
      candidateKeys: const ['quotations', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid quotations response.',
    );
  }

  Future<Map<String, dynamic>> createQuotation({
    required Map<String, dynamic> request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.quotationsList,
      requiresAuth: true,
      body: request,
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid quotation create response.',
    );

    return decoded;
  }

  Future<Map<String, dynamic>> fetchQuotationById(String quotationId) async {
    final id = quotationId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing quotation id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.quotationsDetail(id),
      requiresAuth: true,
    );

    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid quotation detail response.',
    );
  }

  Future<Map<String, dynamic>> updateQuotationStatus({
    required String quotationId,
    required String status,
  }) async {
    final id = quotationId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing quotation id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.quotationsDetail(id),
      requiresAuth: true,
      body: {'status': status},
    );

    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid quotation status response.',
    );
  }

  Future<List<int>> downloadQuotationPdf(String quotationId) async {
    final id = quotationId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing quotation id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.quotationsPdf(id),
      requiresAuth: true,
    );

    return response.bodyBytes;
  }

  Future<List<Map<String, dynamic>>> fetchWarehouses({bool? isActive}) {
    return fetchRawList(
      endpoint: ApiEndpoints.warehousesList,
      queryParameters: isActive == null
          ? null
          : {'is_active': isActive.toString()},
      candidateKeys: const ['warehouses', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid warehouses response.',
    );
  }

  Future<Map<String, dynamic>> convertQuotationToOrder({
    required String quotationId,
    required Map<String, dynamic> request,
  }) async {
    final id = quotationId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing quotation id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.quotationsConvert(id),
      requiresAuth: true,
      body: request,
    );

    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid quotation conversion response.',
    );
  }

  Future<void> deleteQuotation(String quotationId) async {
    final id = quotationId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing quotation id.');
    }

    await _send(
      method: 'DELETE',
      endpoint: ApiEndpoints.quotationsDetail(id),
      requiresAuth: true,
    );
  }

  Future<List<Map<String, dynamic>>> fetchSuppliers({
    ListPagination? pagination,
    String? search,
    String? category,
    bool? isActive,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.suppliersList,
      queryParameters: _cleanQuery({
        'search': search,
        'category': category,
        'is_active': isActive?.toString(),
      }),
      candidateKeys: const ['suppliers', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid suppliers response.',
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedSuppliers({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? category,
    bool? isActive,
  }) {
    return fetchPaginatedRawList(
      endpoint: ApiEndpoints.suppliersList,
      queryParameters: _cleanQuery({
        'page': '$page',
        'page_size': '$pageSize',
        'search': search,
        'category': category,
        'is_active': isActive?.toString(),
      }),
      candidateKeys: const ['suppliers', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid suppliers response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchCategories({
    ListPagination? pagination,
    String? search,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.categoriesList,
      queryParameters: _cleanQuery({'search': search}),
      candidateKeys: const ['categories', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid categories response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchBrands({String? search}) {
    return fetchRawList(
      endpoint: ApiEndpoints.brandsList,
      queryParameters: _cleanQuery({'search': search}),
      candidateKeys: const ['brands', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid brands response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchPurchases({String? supplierId}) {
    return fetchRawList(
      endpoint: ApiEndpoints.purchasesList,
      queryParameters: _cleanQuery({'supplier_id': supplierId}),
      candidateKeys: const ['purchases', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid purchases response.',
    );
  }

  Future<void> createPurchase(Map<String, dynamic> body) async {
    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.purchasesList,
      requiresAuth: true,
      body: body,
    );
  }

  Future<Map<String, dynamic>> productForOrder(String id) async {
    final response = await _send(
      method: 'GET',
      endpoint: '${ApiEndpoints.productsList}/${Uri.encodeComponent(id)}',
      requiresAuth: true,
    );
    final raw = _requireDecodedMap(
      utf8.decode(response.bodyBytes),
      fallbackMessage: 'Invalid product details',
    );
    final body = raw['data'] is Map<String, dynamic>
        ? raw['data'] as Map<String, dynamic>
        : raw;
    return body['product'] is Map<String, dynamic>
        ? {...body, ...(body['product'] as Map<String, dynamic>)}
        : body;
  }

  Future<List<Map<String, dynamic>>> fetchProducts({
    ListPagination? pagination,
    String? search,
    String? categoryId,
    bool? isActive,
    String? barcode,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.productsList,
      queryParameters: _cleanQuery({
        'search': search,
        'category_id': categoryId,
        'is_active': isActive?.toString(),
        'barcode': barcode,
      }),
      candidateKeys: const ['products', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid products response.',
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedProducts({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? categoryId,
    bool? isActive,
    String? barcode,
  }) {
    return fetchPaginatedRawList(
      endpoint: ApiEndpoints.productsList,
      queryParameters: _cleanQuery({
        'page': '$page',
        'page_size': '$pageSize',
        'search': search,
        'category_id': categoryId,
        'is_active': isActive?.toString(),
        'barcode': barcode,
      }),
      candidateKeys: const ['products', 'data', 'items', 'results'],
      fallbackMessage: 'Invalid products response.',
    );
  }

  Future<List<Map<String, dynamic>>> fetchStockBoard({
    ListPagination? pagination,
    String? search,
    String? categoryId,
    bool? isActive,
    String? warehouseId,
  }) {
    return fetchRawList(
      pagination: pagination,
      endpoint: ApiEndpoints.inventoryList,
      queryParameters: _cleanQuery({
        'search': search,
        'category_id': categoryId,
        'is_active': isActive?.toString(),
        'warehouse_id': warehouseId,
      }),
      candidateKeys: const [
        'inventory',
        'stock',
        'products',
        'data',
        'items',
        'results',
      ],
      fallbackMessage: 'Invalid inventory response.',
    );
  }

  Future<CustomerModel> fetchCustomerById(String customerId) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _sendUncached(
      method: 'GET',
      endpoint: ApiEndpoints.customersDetail(id),
      requiresAuth: true,
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer response.',
    );

    return CustomerModel.fromJson(decoded);
  }

  Future<CustomerLedger> fetchCustomerLedger(String customerId) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.customersLedger(id),
      requiresAuth: true,
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer ledger response.',
    );

    return CustomerLedger.fromJson(decoded);
  }

  Future<List<CustomerOrderRecord>> fetchCustomerOrders(
    String customerId,
  ) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.ordersList,
      requiresAuth: true,
      queryParameters: {'customer_id': id},
    );

    final decoded = _tryDecodeBody(response.body.trim());
    final rawOrders = _extractGenericList(decoded, const [
      'orders',
      'data',
      'results',
      'items',
    ], fallbackMessage: 'Invalid customer orders response.');

    return rawOrders
        .whereType<Map<String, dynamic>>()
        .map(CustomerOrderRecord.fromJson)
        .toList();
  }

  Future<List<CustomerPaymentRecord>> fetchCustomerPayments(
    String customerId,
  ) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.customersPayments(id),
      requiresAuth: true,
    );

    final decoded = _tryDecodeBody(response.body.trim());
    final rawPayments = _extractGenericList(decoded, const [
      'collections',
      'payments',
      'data',
      'results',
      'items',
    ], fallbackMessage: 'Invalid customer collections response.');

    return rawPayments
        .whereType<Map<String, dynamic>>()
        .map(CustomerPaymentRecord.fromJson)
        .toList();
  }

  Future<Map<String, dynamic>> fetchCustomerPendingPayments(
    String customerId, {
    String? fromDate,
    String? toDate,
    String? dueFrom,
    String? dueTo,
    bool? overdue,
    String? paymentStatus,
    bool? excludeAwaitingApproval,
    String? search,
    int page = 1,
    int pageSize = 20,
    String? sortBy,
    String? sortOrder,
  }) async {
    final id = customerId.trim();
    if (id.isEmpty) throw const ApiException(message: 'Missing customer id.');
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.customersPendingPayments(id),
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'from_date': fromDate,
        'to_date': toDate,
        'due_from': dueFrom,
        'due_to': dueTo,
        'overdue': overdue?.toString(),
        'payment_status': paymentStatus,
        'exclude_awaiting_approval': excludeAwaitingApproval?.toString(),
        'search': search,
        'page': '$page',
        'page_size': '$pageSize',
        'sort_by': sortBy,
        'sort_order': sortOrder,
      }),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid pending payments response.',
    );
  }

  Future<Map<String, dynamic>> fetchCustomerCollectedPayments(
    String customerId, {
    String? fromDate,
    String? toDate,
    String? paymentMode,
    String? paymentStatus,
    String? search,
    int page = 1,
    int pageSize = 20,
    String? sortBy,
    String? sortOrder,
  }) async {
    final id = customerId.trim();
    if (id.isEmpty) throw const ApiException(message: 'Missing customer id.');
    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.customersCollectedPayments(id),
      requiresAuth: true,
      queryParameters: _cleanQuery({
        'from_date': fromDate,
        'to_date': toDate,
        'payment_mode': paymentMode,
        'payment_status': paymentStatus,
        'search': search,
        'page': '$page',
        'page_size': '$pageSize',
        'sort_by': sortBy,
        'sort_order': sortOrder,
      }),
    );
    return _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid collected payments response.',
    );
  }

  Future<List<CustomerVisitRecord>> fetchCustomerVisits(
    String customerId,
  ) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.visitsList,
      requiresAuth: true,
      queryParameters: {'customer_id': id},
    );
    final decoded = _tryDecodeBody(response.body.trim());
    final rawVisits = _extractGenericList(decoded, const [
      'visits',
      'data',
      'results',
      'items',
    ], fallbackMessage: 'Invalid customer visits response.');
    return rawVisits
        .whereType<Map<String, dynamic>>()
        .map(CustomerVisitRecord.fromJson)
        .toList();
  }

  Future<CustomerModel> createCustomer({
    required CustomerCreateRequest request,
  }) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.customersCreate,
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer create response.',
    );

    return CustomerModel.fromJson(decoded);
  }

  Future<CustomerModel> updateCustomer({
    required String customerId,
    required CustomerUpdateRequest request,
  }) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.customersUpdate(id),
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid customer update response.',
    );

    return CustomerModel.fromJson(decoded);
  }

  Future<void> deleteCustomer(String customerId) async {
    final id = customerId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing customer id.');
    }

    await _send(
      method: 'DELETE',
      endpoint: ApiEndpoints.customersDelete(id),
      requiresAuth: true,
    );
  }

  Future<void> deleteUser(String userId) async {
    final id = userId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing user id.');
    }

    await _send(
      method: 'DELETE',
      endpoint: ApiEndpoints.usersDelete(id),
      requiresAuth: true,
    );
  }

  Future<List<AppUser>> fetchUsers({ListPagination? pagination}) async {
    final paginationKey = pagination?.requestKey;
    final response = await _send(
      pagination: pagination,
      method: 'GET',
      endpoint: ApiEndpoints.usersList,
      requiresAuth: true,
      queryParameters: const {'page': '1', 'page_size': '100'},
    );

    final decoded = _tryDecodeBody(response.body.trim());
    final rawUsers = _extractUsersList(decoded);

    final items = rawUsers
        .whereType<Map<String, dynamic>>()
        .map(AppUser.fromJson)
        .where(
          (user) => user.name.trim().isNotEmpty || user.email.trim().isNotEmpty,
        )
        .toList();
    return pagination?.read(decoded, items, requestKey: paginationKey) ?? items;
  }

  Future<List<AppUser>> fetchDeliveryPartners() async {
    Future<List<AppUser>> load(
      String endpoint, {
      bool dedicated = false,
    }) async {
      final rows = <Map<String, dynamic>>[];
      final pages = ListPagination()..pageSize = 100;
      try {
        while (true) {
          final current = pages.page;
          final batch = await fetchRawList(
            pagination: pages,
            endpoint: endpoint,
            candidateKeys: const [
              'partners',
              'users',
              'staff',
              'data',
              'items',
              'results',
            ],
            fallbackMessage: 'Invalid delivery partners response.',
          );
          if (current != pages.page ||
              (batch.isEmpty && rows.length < pages.total)) {
            throw const ApiException(
              message: 'Incomplete delivery partner directory.',
            );
          }
          rows.addAll(batch);
          if (current >= pages.totalPages) break;
          if (current >= 100)
            throw const ApiException(
              message: 'Delivery partner directory too large.',
            );
          pages.page++;
        }
      } finally {
        pages.dispose();
      }
      final ids = <String>{};
      return rows.map(AppUser.fromJson).where((user) {
        final active =
            user.isActive != false &&
            !{
              'inactive',
              'disabled',
              'suspended',
              'deleted',
              'blocked',
            }.contains(user.status?.trim().toLowerCase());
        final driver = [user.role, user.systemRole, user.roleDetail?.name].any(
          (v) =>
              v?.trim().toLowerCase().replaceAll(' ', '_') ==
              'delivery_partner',
        );
        return active &&
            (dedicated || driver) &&
            user.id.trim().isNotEmpty &&
            user.name.trim().isNotEmpty &&
            ids.add(user.id);
      }).toList();
    }

    try {
      return await load(ApiEndpoints.deliveriesPartners, dedicated: true);
    } on ApiException catch (error) {
      if (![403, 404, 405].contains(error.statusCode)) rethrow;
      return load(ApiEndpoints.usersAssignable);
    }
  }

  Future<Map<String, dynamic>> pickDelivery({
    required String deliveryId,
    required List<Map<String, dynamic>> items,
  }) async {
    final id = deliveryId.trim();
    if (id.isEmpty || items.isEmpty) {
      throw const ApiException(message: 'Missing delivery id or picked items.');
    }
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesPick(id),
      requiresAuth: true,
      body: {'items': items},
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid pick delivery response.',
    );
  }

  Future<Map<String, dynamic>> markDeliveryReady(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) throw const ApiException(message: 'Missing delivery id.');
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesReady(id),
      requiresAuth: true,
      body: const {},
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid ready delivery response.',
    );
  }

  Future<Map<String, dynamic>> loadDelivery(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) throw const ApiException(message: 'Missing delivery id.');
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.deliveriesLoad(id),
      requiresAuth: true,
    );
    return _extractDeliveryPayload(
      response.body.trim(),
      fallbackMessage: 'Invalid load delivery response.',
    );
  }

  Future<Map<String, dynamic>> dispatchDelivery(String deliveryId) async {
    final id = deliveryId.trim();
    if (id.isEmpty) throw const ApiException(message: 'Missing delivery id.');
    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.deliveriesDetail(id),
      requiresAuth: true,
      body: const {'status': 'in_transit'},
    );
    // 200 is always a success — the backend is idempotent for in_transit.
    // Don't fail on unexpected response bodies.
    try {
      return _extractDeliveryPayload(
        response.body.trim(),
        fallbackMessage: 'Invalid dispatch delivery response.',
      );
    } catch (_) {
      return const {};
    }
  }

  Future<AppUser> fetchUserById(String userId) async {
    final id = userId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing user id.');
    }

    final response = await _send(
      method: 'GET',
      endpoint: ApiEndpoints.usersDetail(id),
      requiresAuth: true,
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid user response.',
    );

    return AppUser.fromJson(decoded);
  }

  Future<AppUser> createUser({required CreateUserRequest request}) async {
    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.usersCreate,
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid create user response.',
    );

    return AppUser.fromJson(decoded);
  }

  Future<Map<String, dynamic>> updateOrganizationSettings({
    required OrganizationSettingsRequest request,
  }) async {
    final response = await _send(
      method: 'PUT',
      endpoint: ApiEndpoints.organizationsSettings,
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _tryDecodeBody(response.body.trim());
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    return const {};
  }

  Future<AppUser> updateUser({
    required String userId,
    required UpdateUserRequest request,
  }) async {
    final id = userId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing user id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.usersUpdate(id),
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid update user response.',
    );

    return AppUser.fromJson(decoded);
  }

  Future<AppUser> updateUserStatus({
    required String userId,
    required UpdateUserStatusRequest request,
  }) async {
    final id = userId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing user id.');
    }

    final response = await _send(
      method: 'PATCH',
      endpoint: ApiEndpoints.usersStatus(id),
      requiresAuth: true,
      body: request.toJson(),
    );

    final decoded = _requireDecodedMap(
      response.body.trim(),
      fallbackMessage: 'Invalid status update response.',
    );

    return AppUser.fromJson(decoded);
  }

  Future<void> resetUserPassword({
    required String userId,
    required ResetUserPasswordRequest request,
  }) async {
    final id = userId.trim();
    if (id.isEmpty) {
      throw const ApiException(message: 'Missing user id.');
    }

    final response = await _send(
      method: 'POST',
      endpoint: ApiEndpoints.usersResetPassword(id),
      requiresAuth: true,
      body: request.toJson(),
    );

    final body = response.body.trim();
    if (body.isEmpty) {
      return;
    }

    final decoded = _tryDecodeBody(body);
    if (decoded is Map<String, dynamic>) {
      return;
    }
  }

  Future<void> changePassword({required ChangePasswordRequest request}) async {
    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.authChangePassword,
      requiresAuth: true,
      body: request.toJson(),
    );
  }

  Future<void> logout() async {
    final accessToken = _accessToken?.trim();
    final refreshToken = (_refreshToken ?? _accessToken)?.trim();
    if (accessToken == null || accessToken.isEmpty) {
      _clearTokens();
      return;
    }

    await _send(
      method: 'POST',
      endpoint: ApiEndpoints.authLogout,
      requiresAuth: true,
      body: <String, dynamic>{
        'access_token': accessToken,
        'refresh_token': refreshToken ?? accessToken,
      },
    );
    _clearTokens();
    await _clearPersistedAuthState();
  }

  static String? get accessToken => _accessToken;
  static String? get refreshToken => _refreshToken;
  static String? get savedRole => _savedRole;
  static void clearAccessToken() => _clearTokens();
  static void setAccessToken(String? token) {
    _invalidateResponseCache();
    _accessToken = token?.trim();
  }

  static void setRefreshToken(String? token) => _refreshToken = token?.trim();

  /// Clears only the local session state. Used when the API accepted a login
  /// but this client does not support the returned role.
  static Future<void> clearLocalAuthState() async {
    _clearTokens();
    await _clearPersistedAuthState();
  }

  static Future<bool> restorePersistedAuthState() async {
    _invalidateResponseCache();
    final prefs = await SharedPreferences.getInstance();
    var accessToken = await _secureStorage.read(key: _secureAccessTokenKey);
    var refreshToken = await _secureStorage.read(key: _secureRefreshTokenKey);
    accessToken ??= prefs.getString(_legacyPrefsAccessTokenKey);
    refreshToken ??= prefs.getString(_legacyPrefsRefreshTokenKey);
    if (accessToken != null && accessToken.trim().isNotEmpty) {
      await _secureStorage.write(
        key: _secureAccessTokenKey,
        value: accessToken.trim(),
      );
      await prefs.remove(_legacyPrefsAccessTokenKey);
    }
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      await _secureStorage.write(
        key: _secureRefreshTokenKey,
        value: refreshToken.trim(),
      );
      await prefs.remove(_legacyPrefsRefreshTokenKey);
    }
    accessToken = accessToken?.trim();
    refreshToken = refreshToken?.trim();
    final role = prefs.getString(_prefsRoleKey)?.trim();

    _accessToken = accessToken?.isEmpty == true ? null : accessToken;
    _refreshToken = refreshToken?.isEmpty == true ? null : refreshToken;
    _savedRole = role?.isEmpty == true ? null : role;
    return (_accessToken ?? '').isNotEmpty;
  }

  static void _clearTokens() {
    _invalidateResponseCache();
    _accessToken = null;
    _refreshToken = null;
    _savedRole = null;
  }

  static Future<void> _persistAuthState({
    required String accessToken,
    String? refreshToken,
    String? role,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final tokenValue = accessToken.trim();
    if (tokenValue.isEmpty) {
      await _clearPersistedAuthState();
      return;
    }

    await _secureStorage.write(key: _secureAccessTokenKey, value: tokenValue);
    if (refreshToken != null && refreshToken.trim().isNotEmpty) {
      await _secureStorage.write(
        key: _secureRefreshTokenKey,
        value: refreshToken.trim(),
      );
    } else {
      await _secureStorage.delete(key: _secureRefreshTokenKey);
    }

    if (role != null && role.trim().isNotEmpty) {
      await prefs.setString(_prefsRoleKey, role.trim());
    } else {
      await prefs.remove(_prefsRoleKey);
    }
  }

  static Future<void> _clearPersistedAuthState() async {
    final prefs = await SharedPreferences.getInstance();
    await _secureStorage.delete(key: _secureAccessTokenKey);
    await _secureStorage.delete(key: _secureRefreshTokenKey);
    await prefs.remove(_legacyPrefsAccessTokenKey);
    await prefs.remove(_legacyPrefsRefreshTokenKey);
    await prefs.remove(_prefsRoleKey);
  }

  static String? _extractToken(Map<String, dynamic> decoded) {
    final directCandidates = [
      decoded['token'],
      decoded['access_token'],
      decoded['accessToken'],
    ];

    for (final candidate in directCandidates) {
      if (candidate is String && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }

    final nestedData = decoded['data'];
    if (nestedData is Map<String, dynamic>) {
      final nestedCandidates = [
        nestedData['token'],
        nestedData['access_token'],
        nestedData['accessToken'],
      ];
      for (final candidate in nestedCandidates) {
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
    }

    final nestedTokens = decoded['tokens'];
    if (nestedTokens is Map<String, dynamic>) {
      final tokenCandidates = [
        nestedTokens['token'],
        nestedTokens['access_token'],
        nestedTokens['accessToken'],
      ];
      for (final candidate in tokenCandidates) {
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
    }

    return null;
  }

  static String? _extractRefreshToken(Map<String, dynamic> decoded) {
    final directCandidates = [
      decoded['refresh_token'],
      decoded['refreshToken'],
    ];

    for (final candidate in directCandidates) {
      if (candidate is String && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }

    final nestedData = decoded['data'];
    if (nestedData is Map<String, dynamic>) {
      final nestedCandidates = [
        nestedData['refresh_token'],
        nestedData['refreshToken'],
      ];
      for (final candidate in nestedCandidates) {
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
    }

    final nestedTokens = decoded['tokens'];
    if (nestedTokens is Map<String, dynamic>) {
      final tokenCandidates = [
        nestedTokens['refresh_token'],
        nestedTokens['refreshToken'],
      ];
      for (final candidate in tokenCandidates) {
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
    }

    return null;
  }

  static String? _extractUserRole(Map<String, dynamic> decoded) {
    final candidates = [decoded['user'], decoded['data'], decoded];

    for (final candidate in candidates) {
      if (candidate is Map<String, dynamic>) {
        final nestedUser = candidate['user'];
        if (nestedUser is Map<String, dynamic>) {
          final role = nestedUser['role']?.toString().trim();
          if (role != null && role.isNotEmpty) {
            return role;
          }
        }

        final role = candidate['role']?.toString().trim();
        if (role != null && role.isNotEmpty) {
          return role;
        }
      }
    }

    return null;
  }

  static String? _extractSavedRole({
    required Map<String, dynamic> decoded,
    String? fallback,
  }) {
    final direct = _extractUserRole(decoded);
    if (direct != null && direct.trim().isNotEmpty) {
      return direct.trim();
    }
    final fallbackValue = fallback?.trim();
    return fallbackValue == null || fallbackValue.isEmpty
        ? null
        : fallbackValue;
  }

  static String? _extractUploadedUrl(dynamic decoded) {
    if (decoded is String && decoded.trim().isNotEmpty) {
      return decoded.trim();
    }

    if (decoded is Map<String, dynamic>) {
      final candidates = [
        decoded['url'],
        decoded['file_url'],
        decoded['fileUrl'],
        decoded['path'],
        decoded['location'],
      ];

      for (final candidate in candidates) {
        final value = candidate?.toString().trim();
        if (value != null && value.isNotEmpty) {
          return value;
        }
      }

      final nestedData = decoded['data'];
      if (nestedData is Map<String, dynamic>) {
        return _extractUploadedUrl(nestedData);
      }
    }

    return null;
  }

  static UploadedFileReference _extractUploadedFileReference(
    Map<String, dynamic> decoded,
  ) {
    try {
      return UploadedFileReference.fromJson(decoded);
    } on FormatException {
      final nestedData = decoded['data'];
      if (nestedData is Map<String, dynamic>) {
        return _extractUploadedFileReference(nestedData);
      }
      rethrow;
    }
  }

  CurrentUserProfile? _extractUserProfile(Map<String, dynamic> decoded) {
    final candidates = [decoded['user'], decoded['data'], decoded];

    for (final candidate in candidates) {
      if (candidate is Map<String, dynamic>) {
        final nestedUser = candidate['user'];
        if (nestedUser is Map<String, dynamic>) {
          return CurrentUserProfile.fromJson(nestedUser);
        }

        final hasName =
            candidate['name'] != null ||
            candidate['full_name'] != null ||
            candidate['admin_name'] != null;
        if (hasName) {
          return CurrentUserProfile.fromJson(candidate);
        }
      }
    }

    return null;
  }

  String _extractSuccessMessage(Map<String, dynamic> decoded, String fallback) {
    final candidates = [
      decoded['message'],
      decoded['detail'],
      decoded['status'],
    ];

    for (final candidate in candidates) {
      if (candidate is String && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }

    return fallback;
  }

  Map<String, String>? _cleanQuery(Map<String, String?> values) {
    final query = <String, String>{};
    for (final entry in values.entries) {
      final value = entry.value?.trim();
      if (value != null && value.isNotEmpty) {
        query[entry.key] = value;
      }
    }
    return query.isEmpty ? null : query;
  }

  String _formatApiDate(DateTime value) {
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  List<dynamic> _extractUsersList(dynamic decoded) {
    if (decoded is List) {
      return decoded;
    }

    if (decoded is Map<String, dynamic>) {
      final candidates = [
        decoded['users'],
        decoded['data'],
        decoded['results'],
        decoded['items'],
      ];
      for (final candidate in candidates) {
        if (candidate is List) {
          return candidate;
        }
      }
    }

    throw const ApiException(message: 'Invalid users response.');
  }

  List<dynamic> _extractCustomersList(dynamic decoded) {
    if (decoded is List) {
      return decoded;
    }

    if (decoded is Map<String, dynamic>) {
      final candidates = [
        decoded['customers'],
        decoded['data'],
        decoded['results'],
        decoded['items'],
      ];
      for (final candidate in candidates) {
        if (candidate is List) {
          return candidate;
        }
      }
    }

    throw const ApiException(message: 'Invalid customers response.');
  }

  List<dynamic> _extractGenericList(
    dynamic decoded,
    List<String> candidateKeys, {
    required String fallbackMessage,
  }) {
    if (decoded is List) {
      return decoded;
    }

    if (decoded is Map<String, dynamic>) {
      for (final key in candidateKeys) {
        final candidate = decoded[key];
        if (candidate is List) {
          return candidate;
        }
      }
    }

    throw ApiException(message: fallbackMessage);
  }

  List<Map<String, dynamic>> _extractExpensesList(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        return _extractExpensesList(data);
      }
    }

    final list = _extractGenericList(decoded, const [
      'expenses',
      'data',
      'items',
      'results',
    ], fallbackMessage: 'Invalid expenses response.');
    return list.whereType<Map<String, dynamic>>().toList();
  }

  Map<String, dynamic> _extractExpenseMap(Map<String, dynamic> decoded) {
    for (final key in const ['expense', 'data', 'item', 'result']) {
      final value = decoded[key];
      if (value is Map<String, dynamic>) return value;
    }
    return decoded;
  }

  List<String> _extractExpenseCategories(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        return _extractExpenseCategories(data);
      }
    }

    final raw = _extractGenericList(decoded, const [
      'categories',
      'data',
      'items',
      'results',
    ], fallbackMessage: 'Invalid expense categories response.');
    return raw
        .map((item) {
          if (item is Map<String, dynamic>) {
            return (item['name'] ?? item['category'] ?? item['label'])
                ?.toString()
                .trim();
          }
          return item.toString().trim();
        })
        .whereType<String>()
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList();
  }

  Map<String, dynamic> _requireDecodedMap(
    String body, {
    required String fallbackMessage,
  }) {
    final decoded = _tryDecodeBody(body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw ApiException(message: fallbackMessage);
  }

  Map<String, dynamic> _extractDeliveryPayload(
    String body, {
    required String fallbackMessage,
  }) {
    final decoded = _requireDecodedMap(body, fallbackMessage: fallbackMessage);
    for (final key in const ['delivery', 'data', 'item', 'result']) {
      final value = decoded[key];
      if (value is Map<String, dynamic>) {
        return value;
      }
    }
    return decoded;
  }

  Map<String, dynamic> _extractLeavePayload(
    String body, {
    required String fallbackMessage,
  }) {
    final decoded = _requireDecodedMap(body, fallbackMessage: fallbackMessage);
    for (final key in const ['leave', 'data', 'item', 'result']) {
      final value = decoded[key];
      if (value is Map<String, dynamic>) {
        return value;
      }
    }
    return decoded;
  }

  dynamic _tryDecodeBody(String body) {
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _tryDecodeBodyAsync(String body) async {
    if (body.isEmpty) return null;
    // Only pay the isolate-spawn overhead for genuinely large payloads.
    if (body.length < 32768) {
      try {
        return jsonDecode(body);
      } catch (_) {
        return null;
      }
    }
    try {
      return await compute(_jsonDecodeIsolate, body);
    } catch (_) {
      return null;
    }
  }

  Future<http.Response> _send({
    ListPagination? pagination,
    required String method,
    required String endpoint,
    bool requiresAuth = false,
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    bool retryOnTimeout = false,
  }) async {
    queryParameters = {...?queryParameters, ...?pagination?.query};
    final normalizedMethod = method.toUpperCase();
    final probe = Zone.current[#apiPeek];
    if (probe is _CacheProbe) {
      final saved = normalizedMethod == 'GET'
          ? _responseCache[_getCacheKey(
              _apiUri(endpoint, queryParameters: queryParameters),
              requiresAuth: requiresAuth,
            )]
          : null;
      if (saved != null) return saved.response;
      probe.missed = true;
      throw const ApiException(message: 'Not cached.');
    }
    if (normalizedMethod != 'GET') {
      final response = await _sendUncached(
        method: normalizedMethod,
        endpoint: endpoint,
        requiresAuth: requiresAuth,
        body: body,
        queryParameters: queryParameters,
        timeout: timeout,
        retryOnTimeout: retryOnTimeout,
      );
      _invalidateCacheForEndpoint(endpoint);
      if (_changesData(endpoint)) dataChanges.value++;
      return response;
    }

    final uri = _apiUri(endpoint, queryParameters: queryParameters);
    final cacheKey = _getCacheKey(uri, requiresAuth: requiresAuth);
    final now = DateTime.now();
    final cached = _responseCache[cacheKey];
    final cacheTtl = _cacheTtlForEndpoint(endpoint);
    // An expired entry stays until replaced, so peek() can still show it.
    if (cached != null &&
        !cached.restored &&
        now.difference(cached.storedAt) < cacheTtl) {
      return cached.response;
    }

    final existingRequest = _inFlightGets[cacheKey];
    if (existingRequest != null) return existingRequest;

    final requestGeneration = _cacheGeneration;
    final request = _sendUncached(
      method: normalizedMethod,
      endpoint: endpoint,
      requiresAuth: requiresAuth,
      body: body,
      queryParameters: queryParameters,
      timeout: timeout,
      retryOnTimeout: retryOnTimeout,
    );
    _inFlightGets[cacheKey] = request;
    try {
      final response = await request;
      if (requestGeneration == _cacheGeneration) {
        _storeCachedResponse(cacheKey, response);
      }
      return response;
    } finally {
      if (identical(_inFlightGets[cacheKey], request))
        _inFlightGets.remove(cacheKey);
    }
  }

  static bool _changesData(String endpoint) =>
      !endpoint.startsWith('/auth') && !endpoint.startsWith('/push');

  static Duration _cacheTtlForEndpoint(String endpoint) {
    // Deliveries are always requested again.
    if (endpoint == ApiEndpoints.deliveriesList ||
        endpoint == ApiEndpoints.authMe) {
      return Duration.zero;
    }
    if (endpoint.startsWith('/orders') ||
        endpoint.startsWith('/dashboard') ||
        endpoint.startsWith('/inventory') ||
        endpoint.startsWith('/products') ||
        endpoint.startsWith('/customers') ||
        endpoint.startsWith('/attendance'))
      return const Duration(seconds: 3);
    if (endpoint == ApiEndpoints.salesDashboard ||
        endpoint == ApiEndpoints.deliveryDashboard) {
      return _dashboardCacheTtl;
    }
    return _responseCacheTtl;
  }

  Future<http.Response> _sendUncached({
    required String method,
    required String endpoint,
    bool requiresAuth = false,
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Duration? timeout,
    bool retryOnTimeout = false,
    Map<String, String> extraHeaders = const {},
  }) async {
    final probe = Zone.current[#apiPeek];
    if (probe is _CacheProbe) {
      probe.missed = true;
      throw const ApiException(message: 'Not cached.');
    }
    final uri = _apiUri(endpoint, queryParameters: queryParameters);
    final encodedBody = body == null ? null : jsonEncode(body);

    final attempts = retryOnTimeout ? 2 : 1;
    final effectiveTimeout = timeout ?? ApiConstants.requestTimeout;
    var headers = {
      ..._buildHeaders(requiresAuth: requiresAuth),
      ...extraHeaders,
    };
    var unauthorizedRetryUsed = false;

    var attempt = 1;
    while (attempt <= attempts) {
      _logRequest(
        method: method,
        uri: uri,
        headers: headers,
        attempt: attempt,
        timeout: effectiveTimeout,
        body: encodedBody,
      );

      try {
        final response = await _dispatch(
          method: method,
          uri: uri,
          headers: headers,
          body: encodedBody,
        ).timeout(effectiveTimeout);

        _logResponse(
          method: method,
          uri: uri,
          statusCode: response.statusCode,
          attempt: attempt,
          body: response.body,
        );

        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 401 &&
              requiresAuth &&
              !unauthorizedRetryUsed) {
            unauthorizedRetryUsed = true;
            final sentToken = headers.entries
                .where((e) => e.key.toLowerCase() == 'authorization')
                .map((e) => e.value)
                .join();
            final refreshed =
                (_accessToken != null &&
                    sentToken.isNotEmpty &&
                    !sentToken.endsWith(_accessToken!)) ||
                await _refreshAccessToken();
            if (refreshed) {
              headers = {
                ..._buildHeaders(requiresAuth: requiresAuth),
                ...extraHeaders,
              };
              if (kDebugMode) {
                debugPrint(
                  '[API RETRY] $method ${_safeUriForLog(uri)} -> retrying after token refresh',
                );
              }
              continue;
            }
          }

          throw ApiException(
            statusCode: response.statusCode,
            code: _extractErrorCode(response.body),
            message: _resolveMessage(
              response.statusCode,
              _extractErrorMessage(response.body.trim()),
            ),
            body: response.body,
          );
        }

        return response;
      } on TimeoutException catch (error) {
        _logTransportError(
          method: method,
          uri: uri,
          error: error,
          attempt: attempt,
        );

        if (attempt < attempts) {
          if (kDebugMode) {
            debugPrint(
              '[API RETRY] $method ${_safeUriForLog(uri)} -> retrying after timeout',
            );
          }
          attempt++;
          continue;
        }

        throw const ApiException(
          message:
              'The request timed out. Check your internet connection and try again.',
        );
      } on http.ClientException catch (error) {
        _logTransportError(
          method: method,
          uri: uri,
          error: error,
          attempt: attempt,
        );
        throw ApiException(
          message: kIsWeb
              ? 'The API rejected this browser origin (${Uri.base.origin}). Add this exact origin to the API CORS allowlist, then retry login.'
              : 'Could not connect to the API. Check your network connection and try again.',
        );
      } catch (error) {
        _logTransportError(
          method: method,
          uri: uri,
          error: error,
          attempt: attempt,
        );
        if (error is ApiException) {
          rethrow;
        }
        throw ApiException(message: 'Network request failed: $error');
      }
    }

    throw const ApiException(message: 'API request failed.');
  }

  // The whole cache is cleared whenever the signed-in user changes, so the key
  // does not need the token (which changes on every refresh).
  String _getCacheKey(Uri uri, {required bool requiresAuth}) =>
      '${requiresAuth ? 'auth' : 'public'}|$uri';

  void _storeCachedResponse(String key, http.Response response) {
    final now = DateTime.now();
    _responseCache.removeWhere(
      (_, entry) => now.difference(entry.storedAt) >= _staleResponseTtl,
    );
    while (_responseCache.length >= _responseCacheLimit) {
      _responseCache.remove(_responseCache.keys.first);
    }
    _responseCache[key] = _CachedApiResponse(response: response, storedAt: now);
    OfflineCache.instance.scheduleSave(_persistableCache);
  }

  static void _invalidateResponseCache() {
    _cacheGeneration++;
    _inFlightGets.clear();
    _responseCache.clear();
    unawaited(OfflineCache.instance.clear());
  }

  // Removes only cache entries relevant to the mutated endpoint, leaving
  // unrelated data intact so other screens don't pay a re-fetch cost.
  static void _invalidateCacheForEndpoint(String endpoint) {
    final segment = endpoint.split('/').where((p) => p.isNotEmpty).firstOrNull;
    if (segment == null) {
      _invalidateResponseCache();
      return;
    }
    // Domains that share data with the dashboard summaries — when these
    // change, also purge the dashboard caches so counts stay accurate.
    const dashboardRelated = {
      'orders',
      'deliveries',
      'customers',
      'leads',
      'quotations',
      'attendance',
      'vehicle-stock',
      'customer-payments',
    };
    final domains = <String>{segment};
    if ({'visits', 'follow-ups', 'orders', 'deliveries'}.contains(segment)) {
      domains.addAll([
        'dashboard',
        'customers',
        'orders',
        'deliveries',
        'leads',
      ]);
    }
    if (dashboardRelated.contains(segment)) domains.add('dashboard');

    if (segment == 'orders') domains.addAll(['inventory', 'products']);
    _cacheGeneration++;
    _inFlightGets.removeWhere(
      (key, _) => domains.any((d) => key.contains('/$d')),
    );
    _responseCache.removeWhere(
      (key, _) => domains.any((d) => key.contains('/$d')),
    );
    OfflineCache.instance.scheduleSave(_persistableCache);
  }

  Future<http.Response> _sendMultipart({
    required String method,
    required String endpoint,
    required bool requiresAuth,
    required Uint8List fileBytes,
    required String fileName,
    Map<String, String>? fields,
    Duration? timeout,
    bool retryOnTimeout = false,
  }) async {
    final uri = _apiUri(endpoint);
    final attempts = retryOnTimeout ? 2 : 1;
    final effectiveTimeout = timeout ?? ApiConstants.requestTimeout;
    var headers = _buildMultipartHeaders(requiresAuth: requiresAuth);
    var unauthorizedRetryUsed = false;

    var attempt = 1;
    while (attempt <= attempts) {
      _logMultipartRequest(
        method: method,
        uri: uri,
        headers: headers,
        attempt: attempt,
        timeout: effectiveTimeout,
        fields: fields,
        fileName: fileName,
      );

      try {
        final request = http.MultipartRequest(method.toUpperCase(), uri);
        request.headers.addAll(headers);
        if (fields != null && fields.isNotEmpty) {
          request.fields.addAll(fields);
        }
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            fileBytes,
            filename: fileName,
            contentType: _mediaTypeForFileName(fileName),
          ),
        );

        final streamedResponse = await request.send().timeout(effectiveTimeout);
        final response = await http.Response.fromStream(streamedResponse);

        _logResponse(
          method: method,
          uri: uri,
          statusCode: response.statusCode,
          attempt: attempt,
          body: response.body,
        );

        if (response.statusCode < 200 || response.statusCode >= 300) {
          if (response.statusCode == 401 &&
              requiresAuth &&
              !unauthorizedRetryUsed) {
            unauthorizedRetryUsed = true;
            final sentToken = headers.entries
                .where((e) => e.key.toLowerCase() == 'authorization')
                .map((e) => e.value)
                .join();
            final refreshed =
                (_accessToken != null &&
                    sentToken.isNotEmpty &&
                    !sentToken.endsWith(_accessToken!)) ||
                await _refreshAccessToken();
            if (refreshed) {
              headers = _buildMultipartHeaders(requiresAuth: requiresAuth);
              if (kDebugMode) {
                debugPrint(
                  '[API RETRY] $method ${_safeUriForLog(uri)} -> retrying after token refresh',
                );
              }
              continue;
            }
          }

          throw ApiException(
            statusCode: response.statusCode,
            message: _resolveMessage(
              response.statusCode,
              _extractErrorMessage(response.body.trim()),
            ),
          );
        }

        _invalidateResponseCache();
        dataChanges.value++;
        return response;
      } on TimeoutException catch (error) {
        _logTransportError(
          method: method,
          uri: uri,
          error: error,
          attempt: attempt,
        );

        if (attempt < attempts) {
          if (kDebugMode) {
            debugPrint(
              '[API RETRY] $method ${_safeUriForLog(uri)} -> retrying after timeout',
            );
          }
          attempt++;
          continue;
        }

        throw const ApiException(
          message:
              'The upload timed out. Check your internet connection and try again.',
        );
      } catch (error) {
        _logTransportError(
          method: method,
          uri: uri,
          error: error,
          attempt: attempt,
        );
        if (error is ApiException) {
          rethrow;
        }
        throw ApiException(message: 'Network request failed: $error');
      }
    }

    throw const ApiException(message: 'API request failed.');
  }

  Future<bool> _refreshAccessToken() =>
      _refreshInFlight ??= _performTokenRefresh().whenComplete(() {
        _refreshInFlight = null;
      });

  Future<bool> _performTokenRefresh() async {
    final refreshToken = _refreshToken?.trim();
    if (refreshToken == null || refreshToken.isEmpty) {
      await _expireSession();
      return false;
    }

    final uri = _apiUri(ApiEndpoints.authRefresh);
    final headers = Map<String, String>.from(ApiConstants.defaultHeaders);
    final body = jsonEncode(<String, dynamic>{'refresh_token': refreshToken});

    _logRequest(
      method: 'POST',
      uri: uri,
      headers: headers,
      attempt: 1,
      timeout: ApiConstants.requestTimeout,
      body: body,
    );

    try {
      final response = await _dispatch(
        method: 'POST',
        uri: uri,
        headers: headers,
        body: body,
      ).timeout(ApiConstants.requestTimeout);

      _logResponse(
        method: 'POST',
        uri: uri,
        statusCode: response.statusCode,
        attempt: 1,
        body: response.body,
      );

      // A newer login or a logout happened while we were waiting.
      if (_refreshToken?.trim() != refreshToken) return false;
      if (const [400, 401, 403].contains(response.statusCode)) {
        await _expireSession();
        return false;
      }
      // Server or network trouble: keep the session and try again later.
      if (response.statusCode < 200 || response.statusCode >= 300) return false;

      final decoded = _requireDecodedMap(
        response.body.trim(),
        fallbackMessage: 'Invalid refresh token response.',
      );
      final newAccessToken = _extractToken(decoded);
      if (newAccessToken == null || newAccessToken.isEmpty) return false;

      final newRefreshToken = _extractRefreshToken(decoded);
      _accessToken = newAccessToken;
      _refreshToken = (newRefreshToken ?? refreshToken).trim();
      await _persistAuthState(
        accessToken: _accessToken!,
        refreshToken: _refreshToken,
        role: _savedRole,
      );
      return true;
    } on TimeoutException catch (error) {
      _logTransportError(method: 'POST', uri: uri, error: error, attempt: 1);
      return false;
    } catch (error) {
      _logTransportError(method: 'POST', uri: uri, error: error, attempt: 1);
      if (error is ApiException) {
        return false;
      }
      return false;
    }
  }

  static Future<void> _expireSession() async {
    final hadSession = (_accessToken ?? '').isNotEmpty;
    _clearTokens();
    try {
      await _clearPersistedAuthState();
    } catch (_) {}
    if (hadSession) onSessionExpired?.call();
  }

  Map<String, String> _buildHeaders({required bool requiresAuth}) {
    if (!requiresAuth) {
      return Map<String, String>.from(ApiConstants.defaultHeaders);
    }

    final token = _accessToken;
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(message: 'Missing access token.');
    }

    return ApiConstants.authorizedHeaders(token);
  }

  Map<String, String> _buildMultipartHeaders({required bool requiresAuth}) {
    final headers = <String, String>{
      ApiConstants.acceptHeader: ApiConstants.jsonMimeType,
    };
    if (requiresAuth) {
      final token = _accessToken;
      if (token == null || token.trim().isEmpty) {
        throw const ApiException(message: 'Missing access token.');
      }
      headers[ApiConstants.authorizationHeader] =
          '${ApiConstants.bearerPrefix} $token';
    }
    return headers;
  }

  Future<http.Response> _dispatch({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? body,
  }) {
    switch (method.toUpperCase()) {
      case 'GET':
        return _client.get(uri, headers: headers);
      case 'POST':
        return _client.post(uri, headers: headers, body: body);
      case 'PUT':
        return _client.put(uri, headers: headers, body: body);
      case 'PATCH':
        return _client.patch(uri, headers: headers, body: body);
      case 'DELETE':
        return _client.delete(uri, headers: headers, body: body);
      default:
        throw ApiException(message: 'Unsupported HTTP method: $method');
    }
  }

  MediaType _mediaTypeForFileName(String fileName) {
    final extension = fileName.trim().split('.').last.toLowerCase();
    return switch (extension) {
      'png' => MediaType('image', 'png'),
      'jpg' || 'jpeg' => MediaType('image', 'jpeg'),
      'webp' => MediaType('image', 'webp'),
      'gif' => MediaType('image', 'gif'),
      'bmp' => MediaType('image', 'bmp'),
      'svg' => MediaType('image', 'svg+xml'),
      'pdf' => MediaType('application', 'pdf'),
      'doc' => MediaType('application', 'msword'),
      'docx' => MediaType(
        'application',
        'vnd.openxmlformats-officedocument.wordprocessingml.document',
      ),
      'xls' => MediaType('application', 'vnd.ms-excel'),
      'xlsx' => MediaType(
        'application',
        'vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ),
      'txt' => MediaType('text', 'plain'),
      'csv' => MediaType('text', 'csv'),
      _ => MediaType('application', 'octet-stream'),
    };
  }

  void _logRequest({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    required int attempt,
    required Duration timeout,
    String? body,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '[API REQUEST] $method ${_safeUriForLog(uri)} (attempt $attempt)',
    );
  }

  void _logMultipartRequest({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    required int attempt,
    required Duration timeout,
    Map<String, String>? fields,
    String? fileName,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '[API REQUEST] $method ${_safeUriForLog(uri)} (attempt $attempt)',
    );
  }

  void _logResponse({
    required String method,
    required Uri uri,
    required int statusCode,
    required int attempt,
    String? body,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '[API RESPONSE] $method ${_safeUriForLog(uri)} -> $statusCode (attempt $attempt)',
    );
  }

  void _logTransportError({
    required String method,
    required Uri uri,
    required Object error,
    required int attempt,
  }) {
    if (!kDebugMode) return;
    final detail = error is ApiException
        ? 'HTTP ${error.statusCode ?? 'unknown'}'
        : error.runtimeType.toString();
    debugPrint(
      '[API ERROR] $method ${_safeUriForLog(uri)} -> $detail (attempt $attempt)',
    );
  }

  String _safeUriForLog(Uri uri) {
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      path: '/${uri.pathSegments.firstOrNull ?? ""}',
    ).toString();
  }

  String? _extractErrorCode(String body) {
    final decoded = _tryDecodeBody(body);
    if (decoded is! Map<String, dynamic>) return null;
    String? readCode(Map<String, dynamic> value) {
      if (value['registration_required'] == true) {
        return 'registration_required';
      }
      for (final key in const ['code', 'status', 'error', 'detail']) {
        final field = value[key];
        if (field is String && field == 'registration_required') return field;
        if (field is Map<String, dynamic>) {
          final nested = readCode(field);
          if (nested != null) return nested;
        }
      }
      return value['code'] is String ? value['code'] as String : null;
    }

    return readCode(decoded);
  }

  String _extractErrorMessage(String body) {
    if (body.isEmpty) return '';

    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        final candidates = [
          decoded['message'],
          if (detail is Map) detail['message'],
          detail,
          decoded['error'],
        ];
        for (final candidate in candidates) {
          if (candidate is String && candidate.trim().isNotEmpty) {
            return candidate.trim();
          }
          if (candidate is List) {
            final messages = candidate
                .whereType<Map>()
                .map((item) => item['msg']?.toString().trim() ?? '')
                .where((message) => message.isNotEmpty)
                .toList();
            if (messages.isNotEmpty) return messages.join('\n');
          }
        }
      }
    } catch (_) {}

    // Don't surface raw HTML, raw JSON, very long bodies, or plain HTTP
    // status-line text — all of those are technical noise for users.
    final trimmed = body.trim();
    if (trimmed.startsWith('<') ||
        trimmed.startsWith('{') ||
        trimmed.startsWith('[') ||
        trimmed.length > 300) {
      return '';
    }
    return trimmed;
  }

  /// Maps an HTTP status code to a user-friendly sentence shown in the UI
  /// when the response body carries no readable error message.
  static String _codeToMessage(int statusCode) {
    return switch (statusCode) {
      400 => 'Invalid request. Please check your input and try again.',
      401 => 'Your session has expired. Please sign in again.',
      403 => 'You don\'t have permission to perform this action.',
      404 => 'The requested item was not found.',
      408 || 504 =>
        'The request timed out. Please check your connection and try again.',
      409 => 'This action conflicts with an existing record.',
      422 => 'Invalid data submitted. Please check your input.',
      429 => 'Too many requests. Please wait a moment and try again.',
      500 => 'Something went wrong on our end. Please try again.',
      502 ||
      503 => 'Service temporarily unavailable. Please try again shortly.',
      _ when statusCode >= 500 =>
        'Something went wrong on our end. Please try again.',
      _ when statusCode >= 400 =>
        'The request could not be completed. Please try again.',
      _ => 'Something went wrong. Please try again.',
    };
  }

  /// Returns the best human-readable message for a failed response.
  /// Prefers the backend's own message; falls back to a status-code sentence.
  String _resolveMessage(int statusCode, String extracted) {
    if (extracted.isNotEmpty) return extracted;
    return _codeToMessage(statusCode);
  }
}

class _CacheProbe {
  bool missed = false;
}

class _CachedApiResponse {
  final http.Response response;
  final DateTime storedAt;

  final bool restored;

  const _CachedApiResponse({
    required this.response,
    required this.storedAt,
    this.restored = false,
  });
}

Map<String, dynamic> _extractPaginationMeta(Map<String, dynamic> decoded) {
  for (final key in const ['meta', 'pagination', 'page_info', 'pageInfo']) {
    final value = decoded[key];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return decoded;
}

int _readMetaInt(Map<String, dynamic> source, List<String> keys, int fallback) {
  for (final key in keys) {
    final value = source[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final parsed = int.tryParse(value.trim());
      if (parsed != null) return parsed;
    }
  }
  return fallback;
}

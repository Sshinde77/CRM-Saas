import 'dart:convert';

import 'package:crm_saas/services/api_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ApiService _service(http.Response Function(http.Request) handler) {
  final service = ApiService(
    baseUrl: 'https://example.test',
    client: MockClient((request) async => handler(request)),
  );
  addTearDown(service.close);
  return service;
}

Future<ApiException> _failure(ApiService service) async {
  try {
    await service.loginWithApple(identityToken: 'jwt', nonce: 'raw');
  } on ApiException catch (error) {
    return error;
  }
  fail('expected an ApiException');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.clearAccessToken();
  });
  tearDown(ApiService.clearAccessToken);

  test('sends the raw nonce and identity token without auth header', () async {
    final service = _service((request) {
      expect(request.url.path, '/auth/apple');
      expect(request.headers.containsKey('Authorization'), isFalse);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['identity_token'], 'jwt');
      expect(body['nonce'], 'raw');
      expect(body['first_name'], 'Asha');
      return http.Response(
        jsonEncode({
          'user': {'id': 'u1', 'system_role': 'admin'},
          'tokens': {'access_token': 'a', 'refresh_token': 'r'},
        }),
        200,
      );
    });
    final session = await service.loginWithApple(
      identityToken: 'jwt',
      nonce: 'raw',
      givenName: 'Asha',
    );
    expect(session.accessToken, 'a');
  });

  test('registration_required carries the registration code', () async {
    final error = await _failure(
      _service(
        (_) => http.Response(
          jsonEncode({
            'status': 'registration_required',
            'registration_code': 'code-123',
          }),
          200,
        ),
      ),
    );
    expect(error.code, 'registration_required');
    expect(error.registrationCode, 'code-123');
  });

  test('401, 403 and 409 map to the documented messages', () async {
    final unauthorized = await _failure(
      _service(
        (_) => http.Response(
          jsonEncode({'detail': 'Invalid Apple identity token'}),
          401,
        ),
      ),
    );
    expect(unauthorized.message, 'Apple sign-in failed. Please try again.');

    final deactivated = await _failure(
      _service(
        (_) => http.Response(
          jsonEncode({'detail': 'Account is deactivated'}),
          403,
        ),
      ),
    );
    expect(deactivated.message, contains('deactivated'));

    final conflict = await _failure(
      _service(
        (_) => http.Response(
          jsonEncode({
            'detail': {
              'error': 'apple_identity_conflict',
              'message': 'Linked to a different Apple ID.',
            },
          }),
          409,
        ),
      ),
    );
    expect(conflict.message, 'Linked to a different Apple ID.');
  });

  test('complete registration posts the code and returns a session', () async {
    final service = _service((request) {
      expect(request.url.path, '/auth/google/complete-registration');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['registration_code'], 'code-123');
      expect(body['organization_name'], 'Acme');
      expect(body['admin_name'], 'Asha');
      return http.Response(
        jsonEncode({
          'user': {'id': 'u1', 'system_role': 'admin'},
          'tokens': {'access_token': 'a', 'refresh_token': 'r'},
        }),
        201,
      );
    });
    final session = await service.completeSocialRegistration(
      registrationCode: 'code-123',
      organizationName: 'Acme',
      adminName: 'Asha',
      password: 'abcd1234',
    );
    expect(session.accessToken, 'a');
  });
}

# Mobile OTP Login: Flutter Integration Guide

## 1. Read this first: what changed

The SMS provider changed from **Twilio Verify** to **MSG91 SendOTP**. This happened on the backend only.

**The app never talks to MSG91 (or Twilio) directly.** It calls two endpoints on our backend, and the backend sends and checks the code.

| How your current app does OTP | What you need to do |
|---|---|
| It already calls our `/auth/phone/send-otp` and `/auth/phone/verify-otp` | **Nothing has to change.** Paths, request bodies, responses and status codes are the same as in the Twilio version. Use section 11 to retest. |
| It calls Twilio directly (SDK, REST API or its own Twilio server) | Remove all of that and call our two endpoints as described below. |

You do **not** need an MSG91 account, SDK, widget, AuthKey or template ID. Do not add `sendotp_flutter_sdk` or any other OTP provider package.

---

## 2. How it works

```
Flutter app                      Our backend                         MSG91
    |  POST /auth/phone/send-otp      |                                |
    |-------------------------------->| validate number, rate limit    |
    |                                 | find ONE active staff account  |
    |                                 |------ send 6-digit code ------>|--> SMS
    |<-- 200 {detail, resend_after} --|                                |
    |                                 |                                |
    |  POST /auth/phone/verify-otp    |                                |
    |-------------------------------->| rate limit, find the account   |
    |                                 |------ check the code --------->|
    |<-- 200 {user, organization,     |                                |
    |         tokens}                 |                                |
```

- MSG91 generates the code, sends it, expires it and checks it.
- The code is **6 digits** and is valid for **10 minutes**.
- A successful verify returns the same session as email/password login.

---

## 3. Who can log in with OTP

- **Staff accounts only** (for example sales, delivery, accountant).
- **Admins and super admins cannot.** They use email/password or Google.
- The account must be **active**, belong to an organization, and its mobile number must belong to exactly one such staff account.
- OTP login **never creates an account**. An admin adds the staff member and their mobile number first.

For an unknown or ineligible number, `send-otp` still returns **200** with a generic message and **no SMS is sent**. This is deliberate, so nobody can discover which numbers are registered. Show the server's `detail` text and do not claim that an SMS was definitely sent.

---

## 4. Base URL

```
https://crm-saas-backend.bsmart.workers.dev
```

Send JSON (`Content-Type: application/json`). Neither OTP endpoint needs an `Authorization` header.

---

## 5. Send OTP

`POST /auth/phone/send-otp`

```json
{ "phone": "+919876543210" }
```

Indian mobile numbers only. The server also accepts `9876543210`, `09876543210` and `+91 98765-43210`. We recommend sending `+91` followed by the 10 digits.

**200 OK**

```json
{ "detail": "If this number is registered, an OTP has been sent.", "resend_after": 30 }
```

`resend_after` is in seconds. Disable "Resend" for that long. There is no separate resend endpoint: call `send-otp` again.

| Status | Meaning | What the app should do |
|---|---|---|
| 422 | `Enter a valid 10-digit Indian mobile number` | Show it under the phone field |
| 429 | Too many requests | Show `detail`, keep the button disabled for a while, never retry automatically |
| 400 | `Invalid phone number or OTP` (the provider rejected the number) | Ask the user to check the number |
| 502 | `Phone login is temporarily unavailable` | Show it and offer email login |
| 503 | `Phone login not configured` | Hide or disable OTP login |

---

## 6. Verify OTP

`POST /auth/phone/verify-otp`

```json
{ "phone": "+919876543210", "code": "123456" }
```

Use the same number you sent the code to. `code` is a **string** of exactly 6 digits (a leading zero matters).

**200 OK** (shortened; `user` and `organization` have many more fields)

```json
{
  "user": { "id": "…", "organization_id": "…", "name": "…", "phone": "…", "phone_verified": true, "system_role": "staff", "is_active": true },
  "organization": { "id": "…", "name": "…", "status": "…" },
  "tokens": { "access_token": "…", "refresh_token": "…", "token_type": "bearer" }
}
```

Note that the tokens are inside `tokens`, not at the top level.

| Status | Meaning | What the app should do |
|---|---|---|
| 400 | `Invalid or expired OTP` (wrong, expired, already used, or number not eligible) | Show it, let the user retype or resend |
| 422 | Invalid mobile number | Go back to the phone step |
| 429 | 5 failed attempts for this number in 15 minutes | Show it and stop; requesting a new code does not reset this |
| 502 / 503 | Provider or configuration problem | Show it and offer email login |

A wrong code is **400, never 401**. Do not treat it as an expired session.

### Error body format

Usually `detail` is a string:

```json
{ "detail": "Invalid or expired OTP" }
```

For a malformed request (for example a missing field) it is a list:

```json
{ "detail": [ { "type": "missing", "loc": ["body", "phone"], "msg": "Field required" } ] }
```

Handle both.

---

## 7. Limits (enforced by the server)

| Limit | Value |
|---|---|
| Send, per phone number | 1 per 30 seconds, 5 per 15 minutes, 10 per day |
| Send, per IP address | 30 per hour |
| Failed verifications, per phone number | 5 per 15 minutes |

Every send request counts, including ones for unregistered numbers.

---

## 8. After login: session handling

| Purpose | Request | Notes |
|---|---|---|
| Profile and permissions | `GET /auth/me` with `Authorization: Bearer <access_token>` | Call right after login. `role.workspace` decides which dashboard to open, `permissions` decides which screens and buttons to show |
| New access token | `POST /auth/refresh` body `{ "refresh_token": "…" }` | Returns `{access_token, refresh_token, token_type}` |
| Logout | `POST /auth/logout` body `{ "refresh_token": "…" }` | Then delete the stored tokens |

- Access token lifetime: **30 minutes**. Refresh token lifetime: **30 days** (current backend defaults).
- The refresh token is not extended by refreshing, so the user signs in again after 30 days.
- On a **401** from a protected endpoint: refresh once, repeat the request once. If the refresh itself returns 401, clear the tokens and show the login screen.
- A network error during refresh is **not** a logout.
- Store tokens in secure storage, not in `SharedPreferences`.

---

## 9. Flutter implementation

Reference code. Adapt it to your app's state management and design.

```yaml
# pubspec.yaml
dependencies:
  http: ^1.2.0
  flutter_secure_storage: ^9.0.0
```

### `auth_api.dart`

```dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.statusCode, this.message);

  /// 0 means there was no response (network problem or timeout).
  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class AuthApi {
  AuthApi({http.Client? client}) : _client = client ?? http.Client();

  static const _baseUrl = 'https://crm-saas-backend.bsmart.workers.dev';
  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';

  final http.Client _client;
  final _storage = const FlutterSecureStorage();
  Future<void>? _refreshing;

  /// Returns the server message and the resend cooldown in seconds.
  Future<({String detail, int resendAfter})> sendOtp(String phone) async {
    final data = await _request('POST', '/auth/phone/send-otp', body: {'phone': phone});
    return (
      detail: data['detail'] as String? ?? '',
      resendAfter: (data['resend_after'] as num?)?.toInt() ?? 30,
    );
  }

  /// Signs the user in and stores the tokens.
  Future<Map<String, dynamic>> verifyOtp(String phone, String code) async {
    final data = await _request('POST', '/auth/phone/verify-otp', body: {'phone': phone, 'code': code});
    await _saveTokens(data['tokens'] as Map<String, dynamic>);
    return data;
  }

  Future<Map<String, dynamic>> me() => authorizedGet('/auth/me');

  /// GET with the access token; refreshes once if the token has expired.
  Future<Map<String, dynamic>> authorizedGet(String path) async {
    try {
      return await _request('GET', path, accessToken: await _storage.read(key: _accessKey));
    } on ApiException catch (e) {
      if (e.statusCode != 401) rethrow;
      // One refresh at a time, shared by all requests that failed together.
      await (_refreshing ??= _refresh().whenComplete(() => _refreshing = null));
      return _request('GET', path, accessToken: await _storage.read(key: _accessKey));
    }
  }

  Future<void> logout() async {
    final refresh = await _storage.read(key: _refreshKey);
    try {
      if (refresh != null) {
        await _request('POST', '/auth/logout', body: {'refresh_token': refresh});
      }
    } on ApiException {
      // Sign out on this device even if the server could not be reached.
    } finally {
      await _clearTokens();
    }
  }

  Future<void> _refresh() async {
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null) throw ApiException(401, 'Please sign in again.');
    try {
      await _saveTokens(await _request('POST', '/auth/refresh', body: {'refresh_token': refresh}));
    } on ApiException catch (e) {
      if (e.statusCode == 401) await _clearTokens(); // your app: go to the login screen
      rethrow;
    }
  }

  Future<void> _saveTokens(Map<String, dynamic> tokens) async {
    await _storage.write(key: _accessKey, value: tokens['access_token'] as String);
    await _storage.write(key: _refreshKey, value: tokens['refresh_token'] as String);
  }

  Future<void> _clearTokens() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? accessToken,
  }) async {
    final request = http.Request(method, Uri.parse('$_baseUrl$path'));
    request.headers['Accept'] = 'application/json';
    if (accessToken != null) request.headers['Authorization'] = 'Bearer $accessToken';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    const timeout = Duration(seconds: 30);
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(timeout)).timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'The server took too long to respond. Please try again.');
    } on http.ClientException {
      throw ApiException(0, 'No internet connection. Please try again.');
    }

    var data = <String, dynamic>{};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) data = decoded;
    } on FormatException {
      // Not JSON (for example a gateway error page).
    }

    if (response.statusCode >= 200 && response.statusCode < 300) return data;
    throw ApiException(response.statusCode, _errorMessage(data['detail']));
  }

  String _errorMessage(Object? detail) {
    if (detail is String) return detail;
    if (detail is List && detail.isNotEmpty && detail.first is Map) {
      return (detail.first as Map)['msg']?.toString() ?? 'Please check your input.';
    }
    return 'Something went wrong. Please try again.';
  }
}
```

### `phone_otp_screen.dart`

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_api.dart';

class PhoneOtpScreen extends StatefulWidget {
  const PhoneOtpScreen({super.key, required this.onSignedIn});

  final void Function(Map<String, dynamic> session) onSignedIn;

  @override
  State<PhoneOtpScreen> createState() => _PhoneOtpScreenState();
}

class _PhoneOtpScreenState extends State<PhoneOtpScreen> {
  final _api = AuthApi();
  final _phone = TextEditingController();
  final _code = TextEditingController();

  String? _sentTo;
  String? _error;
  String? _info;
  bool _busy = false;
  int _secondsLeft = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _timer?.cancel();
    setState(() => _secondsLeft = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_secondsLeft <= 1) timer.cancel();
      if (mounted) setState(() => _secondsLeft = _secondsLeft > 0 ? _secondsLeft - 1 : 0);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return; // blocks double taps
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
        if (e.statusCode == 429 && _sentTo != null) _startCooldown(30);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendOtp() async {
    final digits = _phone.text.trim();
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
      setState(() => _error = 'Enter a valid 10-digit mobile number');
      return;
    }
    await _run(() async {
      final result = await _api.sendOtp('+91$digits');
      if (!mounted) return;
      setState(() {
        _sentTo = '+91$digits';
        _info = result.detail;
        _code.clear();
      });
      _startCooldown(result.resendAfter);
    });
  }

  Future<void> _verify() async {
    final code = _code.text;
    if (code.length != 6) {
      setState(() => _error = 'Enter the 6-digit OTP');
      return;
    }
    await _run(() async {
      final session = await _api.verifyOtp(_sentTo!, code);
      if (mounted) widget.onSignedIn(session);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sent = _sentTo != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Mobile login')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Mobile login is for staff accounts. Admins use email or Google.'),
            const SizedBox(height: 16),
            if (!sent)
              TextField(
                key: const ValueKey('phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
                decoration: InputDecoration(labelText: 'Mobile number', prefixText: '+91 ', errorText: _error),
              )
            else
              TextField(
                key: const ValueKey('otp'),
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                decoration: InputDecoration(labelText: '6-digit OTP', errorText: _error),
                onChanged: (value) {
                  if (value.length == 6) _verify();
                },
              ),
            if (_info != null && sent) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_info!)),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : (sent ? _verify : _sendOtp),
              child: Text(sent ? 'Verify & sign in' : 'Send OTP'),
            ),
            if (sent) ...[
              TextButton(
                onPressed: _busy || _secondsLeft > 0 ? null : _sendOtp,
                child: Text(_secondsLeft > 0 ? 'Resend OTP in ${_secondsLeft}s' : 'Resend OTP'),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _sentTo = null;
                          _error = null;
                          _code.clear();
                        }),
                child: const Text('Change number'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
```

---

## 10. Removing the old Twilio code

Only if your app talks to Twilio directly:

- Remove Twilio packages, API calls and any OTP generation or checking inside the app.
- Remove any Twilio Account SID, Auth Token or Verify Service SID from the code, assets and env files. If any of these were ever shipped inside an app build, tell us so they can be revoked.
- Never put an OTP provider key in the app.

Do not request SMS read permissions. Users type the code or pick it from the keyboard suggestion where the phone offers one. Do not rely on automatic SMS reading.

---

## 11. Test checklist

Ask us for a **staff test account whose mobile number is a phone you hold**. Real SMS messages cost money and count against the limits in section 7.

| # | Test | Expected |
|---|---|---|
| 1 | Number `12345` | 422, validation message |
| 2 | Registered staff number | 200, SMS arrives |
| 3 | Correct code | 200, tokens, app opens the right dashboard |
| 4 | Wrong code | 400 `Invalid or expired OTP` |
| 5 | Reuse an already used code | 400 |
| 6 | Code older than 10 minutes | 400 |
| 7 | Resend before 30 seconds | Button disabled; the API would answer 429 |
| 8 | Unregistered number | 200 generic message, no SMS |
| 9 | Admin's number | 200 generic message, no SMS |
| 10 | No internet | Friendly error, no crash |
| 11 | Reopen the app after 30+ minutes | Token refreshes, user stays signed in |
| 12 | Logout | Tokens removed, login screen |

Quick check without the app (this sends no SMS):

```bash
curl -X POST https://crm-saas-backend.bsmart.workers.dev/auth/phone/send-otp \
  -H "Content-Type: application/json" \
  -d '{"phone":"12345"}'
# {"detail":"Enter a valid 10-digit Indian mobile number"}
```

Live API reference: `https://crm-saas-backend.bsmart.workers.dev/openapi.json`

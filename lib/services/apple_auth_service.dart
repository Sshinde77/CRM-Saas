import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'api_service.dart';

/// Result of a successful native Sign in with Apple.
class AppleCredentialResult {
  final String identityToken;
  final String rawNonce;
  final String? authorizationCode;
  final String? email;
  final String? givenName;
  final String? familyName;

  const AppleCredentialResult({
    required this.identityToken,
    required this.rawNonce,
    this.authorizationCode,
    this.email,
    this.givenName,
    this.familyName,
  });
}

class AppleAuthService {
  /// Sign in with Apple is offered on iOS only (App Store guideline 4.8).
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Returns null when the user cancels.
  Future<AppleCredentialResult?> signIn() async {
    if (!isSupported) {
      throw const ApiException(
        message: 'Sign in with Apple is available on iOS only.',
      );
    }
    final rawNonce = _randomNonce();
    final hashedNonce = sha256.convert(utf8.encode(rawNonce)).toString();
    try {
      final credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: hashedNonce,
      );
      final token = credential.identityToken;
      if (token == null || token.isEmpty) {
        throw const ApiException(
          message: 'Apple did not return an identity token. Please try again.',
        );
      }
      return AppleCredentialResult(
        identityToken: token,
        rawNonce: rawNonce,
        authorizationCode: credential.authorizationCode,
        email: credential.email,
        givenName: credential.givenName,
        familyName: credential.familyName,
      );
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) return null;
      throw const ApiException(
        message: 'Sign in with Apple failed. Please try again.',
      );
    }
  }

  static String _randomNonce([int length = 32]) {
    const chars =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(length, (_) => chars[random.nextInt(chars.length)])
        .join();
  }
}

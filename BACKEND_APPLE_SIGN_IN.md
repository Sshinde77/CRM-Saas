# Backend: Sign in with Apple (`POST /auth/apple`)

Needed for App Store guideline 4.8. Mirrors `POST /auth/google`.

## Request (no auth header)
```json
{
  "identity_token": "<Apple JWT>",
  "nonce": "<raw nonce>",
  "authorization_code": "optional",
  "email": "only on the user's FIRST Apple sign-in",
  "first_name": "only on first sign-in",
  "last_name": "only on first sign-in"
}
```

## Verify the identity token
1. Fetch Apple's public keys from https://appleid.apple.com/auth/keys (cache them) and verify the JWT signature (RS256) using the key matching the token's `kid`.
2. `iss` must be `https://appleid.apple.com`.
3. `aud` must be the iOS bundle ID `com.beassuite.app`.
4. `exp` must be in the future.
5. `nonce` claim must equal `sha256_hex(request.nonce)` (the app sends the raw nonce and gives Apple its SHA-256 hex).
6. Read `sub` (stable Apple user id) and `email` / `email_verified` from the token.

Docs: https://developer.apple.com/documentation/sign_in_with_apple/sign_in_with_apple_rest_api/verifying_a_user

## Account matching
- Look up the user by stored `apple_sub`. If found, log in.
- Else, if `email` matches an existing CRM user, link `apple_sub` to it and log in.
  (Email may be an `@privaterelay.appleid.com` relay address if the user hides it.)
- Else return the same `registration_required` error code used by `/auth/google`.
- Save email/name only on first sign-in: Apple sends them just once.

## Response
Same shape as `/auth/google` (token, refresh token, user, message).
Errors: 403 deactivated user, 409 account conflict, 503 Apple unavailable.

## Account deletion
Apple also requires in-app account deletion for apps with account creation. If users can be created through this flow, make sure deletion is available.

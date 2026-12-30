---
paths:
  - "mobile/**"
---

# Mobile Capture Rules

The app is built with Flutter, Android first, with iOS to follow.

## Keeping iOS possible

- Keep screens, manifest, queue and API code in shared Dart, with no platform checks.
- Put key storage, signing and attestation behind one Dart interface, with a native implementation per platform: Android Keystore and Play Integrity; Secure Enclave and App Attest.
- Choose plugins that support both Android and iOS.

## Signing

- Generate an ECDSA P-256 key in hardware-backed storage and mark it non-exportable. Never put a private key in app files, preferences or logs.
- `device_id_hash` is the lowercase hex SHA-256 of the public key in DER SubjectPublicKeyInfo form (uncompressed point).
- `phone_id_hash` is made in `PhoneId.kt`. Never send, store or log the raw `ANDROID_ID`.
- Build the canonical manifest string once. Sign, store and send that same string.
- Test the canonical JSON code against `backend/tests/manifest_v1.json`.
- Clean the photo with `cleanJpeg` first, then hash that final file, and upload and share it unchanged. Any later resize, rotation or metadata edit breaks the match.

## Capture

- Use the live camera only. Offer no gallery, file picker or share-in route. `flutter_file_dialog` can also pick files: use only its `saveFile`.
- Report mock location truthfully in `is_mock_location`; the server labels it.
- Show the current GPS accuracy, and block capture when it is worse than 50 m, since the server will reject it.
- Capture time is UTC in the form `2026-01-10T04:00:00Z`.

## Offline queue

- With no connection, set `nonce` to null and tell the user that the capture is lower trust and will not count toward public status.
- Never add a nonce to a capture that is already signed.
- If the server refuses an online capture with `nonce_invalid`, sign it again with a null nonce and send it as offline. This is safe only because the server looks for an identical capture before it refuses the nonce; keep that order in `submit_capture`.
- Resend an identical submission after a timeout. The server returns the original receipt with status 200.
- Retry network errors, 5xx, 429 and any response not in the API's error format (it may come from a proxy). A 4xx refusal in the API's format is final: show it to the user.
- Keep photos in private app storage, also after sending, until the person deletes them. At startup, delete camera photos that were never signed (`camera_cache.dart`) and copies made for sharing (`photo_export.dart`).
- Offer sharing and saving only once the server has the capture. Never show another app the internal file name, which holds the exact time.

## Tests

- Cover queue and signing changes in `test/`, with a fake `DeviceTrust`. Test both sides of every limit.
- `integration_test/` needs a device or emulator and the running backend. Say when you did not run it.
- Public wording follows the hard rules in `CLAUDE.md`; `test/wording_test.dart` checks it.

## Attestation

- Bind the Play Integrity or App Attest request to the SHA-256 of the manifest string.
- Ask for a new token at each sending. Google clears the verdict of a token that is decoded again.
- When the phone cannot get a token, send the capture without one. Never hold back or drop a capture for that.

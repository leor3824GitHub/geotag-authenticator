# GeoTag Capture

The Flutter app that takes signed, on-site photos. Android first; iOS is not set up yet.

## Run

Start the backend from the repository root with `docker compose up --build api`, then from this folder:

```bash
flutter run                                                    # emulator
adb reverse tcp:8000 tcp:8000                                  # phone over USB: share the PC's port, then
flutter run --dart-define=API_BASE_URL=http://localhost:8000
```

Release builds need an `https://` address in `API_BASE_URL` and refuse phones without hardware-backed keys.

## Test

```bash
flutter analyze
flutter test
flutter test integration_test    # needs a device or emulator, and the running backend
```

The integration test needs the app in English, and takes a real photo. Allow camera and precise location when the phone asks, and on an emulator set a location first, for example `adb emu geo fix 120.8 14.5` (longitude first).

## Layout

| File | Holds |
| --- | --- |
| `lib/manifest.dart` | The signed manifest; must match `backend/manifest.py` |
| `lib/capture_queue.dart` | Signing, private storage, sending and retries |
| `lib/device_trust.dart` | Interface to each platform's signing key and attestation |
| `lib/api.dart` | Server calls |
| `lib/language.dart` | Filipino text, and the languages the app supports |
| `lib/home_screen.dart`, `lib/capture_screen.dart` | Screens |
| `android/.../DeviceKey.kt` | Android Keystore signing key |

## Language

The app shows English or Filipino, following the phone's settings. On Android 13 and later, the language button opens the phone's selector for this app alone. Older versions only have one language for the whole phone.

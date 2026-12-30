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

## Release signing

Release builds are signed with the key named in `android/key.properties`, which git ignores. Without that file they are left unsigned, and phones refuse them.

```properties
storeFile=C:/path/outside/this/repository/geotag-release.jks
storePassword=...
keyAlias=geotag
keyPassword=...
```

Keep a backup of the key and its password somewhere safe, away from this computer. Without them, an installed app can never be updated, only removed and installed again, which deletes the photos kept in it. Never commit or share either one.

Keep the same key: Android's ID for the app, and so `phone_id_hash`, depends on it. With Play App Signing, Google signs the app that people get, so that copy has another ID than one you install yourself.

## Play Integrity

Without this, captures are labeled as coming from an unchecked phone and never count toward a project's status. It needs a Google Play developer account. Not yet tried with real credentials.

1. In Play Console, create the app with the application ID in `android/app/build.gradle.kts`, and link a Google Cloud project to it in its Play Integrity settings. Enable the Play Integrity API in that Cloud project.
2. In the Cloud project, create a service account and a JSON key for it. Keep the key outside this repository, or in the git-ignored `secrets/` folder.
3. Set `PLAY_INTEGRITY_KEY_FILE` in the repository's `.env` to the key's path, and start the server with `docker compose -f docker-compose.yml -f docker-compose.play.yml up --build api`. It stops at startup when the key is missing. If you changed the application ID, also pass `ANDROID_PACKAGE` to the server.
4. Build the app with your own release signing key and the project's **number**, then upload it to a test track in Play Console and install it from there:

   ```bash
   flutter build appbundle --dart-define=API_BASE_URL=https://... --dart-define=PLAY_CLOUD_PROJECT=123456789012
   ```

**Only the app that Google Play distributes can pass.** With the number set, a copy built or signed elsewhere is recognized as changed, and the server refuses its captures. Leave the number out of such builds, and they are labeled as unchecked instead. The project number is not a secret; the service account key is.

If a release turns out to have a security problem, set `MIN_APP_VERSION` in `.env` to the version code of the fixed one (the number after `+` in `pubspec.yaml`). Photos from older versions are then stored as unchecked, and never count.

## Test

```bash
flutter analyze
flutter test
flutter test integration_test    # needs a device or emulator, and the running backend
```

The integration test needs the app in English, and takes a real photo. Allow camera and precise location when the phone asks, and on an emulator set a location first, for example `adb emu geo fix 120.8878 14.4319` (longitude first). The second test needs that place, where the sample seed has `SAMPLE-0001`.

## Layout

| File | Holds |
| --- | --- |
| `lib/manifest.dart` | The signed manifest; must match `backend/manifest.py` |
| `lib/capture_queue.dart` | Signing, private storage, sending and retries |
| `lib/photo_file.dart` | Removing hidden details from a photo before it is signed |
| `lib/photo_export.dart` | Sharing and saving the exact signed photo |
| `lib/device_trust.dart` | Interface to each platform's signing key and attestation |
| `android/.../PlayIntegrity.kt` | Google Play's check of the phone and app |
| `lib/api.dart` | Server calls |
| `lib/language.dart` | Filipino text, and the languages the app supports |
| `lib/home_screen.dart` | The two tabs and the camera button |
| `lib/nearby_screen.dart`, `lib/filter_sheet.dart`, `lib/project_choice.dart` | Map and list of projects, filters, and choosing a project or typing an ID |
| `lib/my_photos_screen.dart`, `lib/capture_screen.dart` | Captures with their codes, and the camera |
| `lib/project_match.dart`, `lib/project_picker.dart` | Suggesting the project at the camera's position, and searching for another |
| `lib/theme.dart`, `lib/marks.dart` | Light and dark colors, the saved choice between them, and the marks shared by the map and lists |
| `lib/saved_projects.dart` | The last list of projects nearby, for use offline |
| `lib/location.dart`, `lib/geo.dart` | The phone's location, and rounding it before it is sent |
| `android/.../DeviceKey.kt` | Android Keystore signing key |

## Map and location

- The app never asks for location when it opens, only after "Use my location" or when the camera starts.
- Only places rounded to about 1 km go to the server. Exact distances are calculated on the phone.
- The nearest 100 projects are saved in private storage for offline use. Each set replaces the last one.
- The camera compares its position with those saved projects on the phone, so a suggestion sends nothing. `backend/tests/geofence_v1.json` checks that the phone and the server agree near the edge of an area.
- Map images come from OpenStreetMap's public servers, which are [not meant for heavy use](https://operations.osmfoundation.org/policies/tiles/). Choose another tile provider before a large public launch.

## Photos

- Before signing, the app removes hidden details from the photo file, such as the exact time, phone model and thumbnail. It keeps only what is needed to show the picture, such as the rotation and color profile, and does not compress the picture again.
- A sent photo stays in the app's private storage until the person deletes it. Removing the app deletes it too.
- Sharing and saving give away the exact signed file, named after its code, and need no storage permission. Only sent photos can be shared.
- Many chat apps compress photos. To keep an exact match, save the photo and send it as a file or document.

## Light and dark

The app follows the phone, or the choice in the menu at the top. The camera is always dark, and QR codes always sit on white so that they can be scanned. Take colors from `context.colors` or the theme, never as fixed values in a screen.

## Language

The app shows English or Filipino, following the phone's settings. On Android 13 and later, the language button opens the phone's selector for this app alone. Older versions only have one language for the whole phone.

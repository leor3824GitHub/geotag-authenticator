---
name: run-checks
description: Run the GeoTag Authenticator tests and check the running API and web verifier. Use after changing backend, web, mobile or Docker files, and before calling work finished.
argument-hint: "[test file]"
---

# Run Checks

## 1. Backend and web tests

```bash
docker compose run --build --rm test
```

For one file:

```bash
docker compose run --build --rm test python -m pytest -q -p no:cacheprovider tests/test_consensus.py
```

`--build` matters: source files are copied into the image, so without it you test old code. Each run creates its own empty database and drops it afterwards.

## 2. Running app

```bash
docker compose up -d --build --wait api
```

`--wait` returns once the API answers `/healthz`.

Open http://localhost:8000. If you changed `web/index.html`, check these in a browser at desktop and phone widths:

- an exact copy, a resized copy and an unrelated photo
- a code lookup, an unknown code and the Back button
- a capture with cautions, such as offline or mock location

To create those captures and photos, run this in PowerShell:

```powershell
$out = (New-Item -ItemType Directory -Force "$env:TEMP\geotag-demo").FullName
docker compose run --build --rm -v "${out}:/out" test python tools/demo_capture.py --url http://api:8000 --out /out
```

It prints a code for each capture and saves `exact.jpg`, `resized.jpg` and `unrelated.jpg` in `$out`. The captures stay in the local database.

The browser console should show no script errors.

## 3. Mobile

Only if `mobile/` or the shared manifest changed. Run from `mobile/`:

```bash
flutter analyze
flutter test
```

If `flutter` is not on the PATH, the SDK folder is `flutter.sdk` in `mobile/android/local.properties`; run `bin/flutter` there.

For camera, location, key storage or upload changes, also run `flutter test integration_test`. It needs a device or emulator and the running backend.

## 4. UI tests

After changing a screen, run `npm run test:web` from `e2e/`. With a phone connected, and after telling the user, also run `npm run build:android` and `npm run test:android`; they change the phone's location while they run. See `e2e/README.md`.

## 5. Report

Give the actual pass and fail counts, and say what you did not check. Do not run `docker compose down -v` without asking: it deletes the local database.

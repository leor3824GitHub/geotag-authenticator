# UI tests

Playwright tests of the web verifier (desktop and phone widths) and of the Android app on a real phone. They start their own server on port 8031 with an empty database and the synthetic sample projects, and remove it afterwards. The development server and its data are not used.

## Setup (once)

Needs Docker and Node 24 or later. From this folder:

```bash
npm install
npx playwright install chromium
```

## Run

```bash
npm run test:web          # no phone needed, under a minute
npm run build:android     # after every change to mobile/
npm run test:android      # one unlocked phone with USB debugging, about 3 minutes
npm test                  # both
```

A failed web test leaves a screenshot and a trace in `test-results/`. A failed phone test lists what was on the screen instead, because a phone screenshot could show something personal.

## On the phone

Playwright cannot drive a Flutter app directly, so `lib/phone.ts` uses adb: it finds controls by the labels a screen reader would say.

- The tests install a second copy of the app, with `.uitest` at the end of its ID, and remove it afterwards. The real app and its photos are not touched.
- **While they run, the whole phone reports a pretend location**, so every app sees it. It is put back at the end. After an interrupted run, use `npm run phone:restore`.
- One test takes a real photo and sends it only to the test server, which hashes it and discards it. It also opens the share sheet, but sends the photo to no app, and saves the photo once and deletes it again. If the test is interrupted while saving, look for a `VT-….jpg` in the phone's Downloads and delete it. Point the phone at something neutral.
- The app must be in English. `ANDROID_SERIAL` picks a phone when several are connected.
- `build:android` replaces `app-debug.apk` in `mobile/build/` with the test copy. `flutter run` builds the normal one again.

The camera never suggests a project at a simulated location, so that suggestion can only be tested by `mobile/test/` or at a real site.

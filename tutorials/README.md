# Tutorial videos

Narrated walkthroughs recorded with Playwright, adapted from AMIS102's `tutorials/`. They run their own server on
port 8032 with an empty database, synthetic projects and drawn sample pictures, and remove it afterwards.

## Setup (once)

Needs Docker, Node 24 or later, `ffmpeg` and `edge-tts` (`pip install edge-tts`). From this folder:

```bash
npm install
npx playwright install chromium
```

## Record

```bash
npm run dry-run            # checks the flow and prepares the voice clips
npm run record             # every video
npm run record -- 01       # one video
```

Video 4 is filmed on a real Android phone over USB, with `scrcpy` installed (`winget install Genymobile.scrcpy`):

```bash
npm run build:android      # after every change to mobile/
npm run phone:record
```

While it runs, the phone reports a pretend location and Do Not Disturb is on; both are put back at the end.
If a run is killed, nothing is put back: restart the phone to drop the pretend location, turn off Do Not Disturb,
"Show taps" and "Stay awake" yourself, and uninstall the test app.
**The camera's view is in the video**, so point it at something neutral and watch the result before publishing.

`output/` then holds each `.mp4` (1080p), its `.srt` captions and a `.chapters.txt` for the YouTube description.

The voice is made by Microsoft's service through `edge-tts`, so never put anything private in a narration line.
Everything on screen must be sample data: never record real projects, photos or contributors.

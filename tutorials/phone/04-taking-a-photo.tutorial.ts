// How to take a signed photo with the Android app, on a real phone. The phone reports a pretend location.
import { test } from '@playwright/test';
import { rm } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { synthesize, type Chapter, type Cue } from '../lib/narration';
import { Phone } from '../lib/phone';
import { compose } from '../lib/phone-compose';
import { PhoneRecorder } from '../lib/phone-recorder';
import { prepare } from '../lib/phone-state';
import { dataDir } from '../lib/server';
import type { TutorialOptions } from '../lib/tutorial';

const tutorial = test.extend<TutorialOptions>({ tutorialMode: ['dry-run', { option: true }] });
const root = path.resolve(__dirname, '..');
const voice = { name: process.env.NARRATOR_VOICE || 'en-US-AndrewMultilingualNeural', rate: '+0%', pitch: '+0Hz' };

tutorial('How to take a signed photo', async ({ tutorialMode }) => {
  tutorial.setTimeout(30 * 60_000);
  const recording = tutorialMode === 'record';
  const phone = await Phone.connect();
  const cues: Cue[] = [];
  const chapters: Chapter[] = [];
  let recorder: PhoneRecorder | undefined;
  let busyUntil = 0;
  let restore: (() => Promise<void>) | undefined;
  const clock = () => recorder?.clockMs ?? 0;
  const taps: number[] = [];
  const shell = phone.shell.bind(phone);
  phone.shell = command => {
    if (recorder && command.startsWith('input ')) taps.push(clock());
    return shell(command);
  };
  const speak = async (line: string, { wait = true } = {}) => {
    const clip = await synthesize(line, voice, path.join(root, '.tts-cache'), { refreshTimings: !recording });
    if (!recording) return console.log(`  [say ${(clip.durationMs / 1000).toFixed(1)}s] ${line}`);
    await sleep(Math.max(0, busyUntil - clock()));
    cues.push({ ...clip, atMs: clock(), text: line });
    busyUntil = clock() + clip.durationMs + 400;
    if (wait) await sleep(clip.durationMs + 400);
  };
  const chapter = (title: string) => chapters.push({ atMs: clock(), title });
  const screen = path.join(dataDir, 'phone.mkv');

  try {
    await phone.install();
    restore = await prepare(phone);
    await phone.stayAt(14.4319, 120.8878); // SAMPLE-0001
    // The app is in front before the recording starts, so the home screen is never filmed.
    await phone.open('CAMERA', 'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION');
    await phone.see(/^23 projects/, { timeout: 60_000 });
    // Light, like the web videos.
    await phone.tap('Appearance');
    await phone.tap('Light');
    if (recording) recorder = await PhoneRecorder.start(phone, screen);

    chapter('Nearby projects');
    await speak('In this video, we will take a signed photo with the Android app. The app opens on Nearby, a map and a list of projects.');
    await speak('The projects in this video are made up samples. Tap Use my location to see the nearest ones first.', { wait: false });
    if (!(await phone.controls()).some(c => c.label.includes('nearest first'))) await phone.tap('Use my location');
    await phone.see(/nearest first/);
    await speak('Your location is rounded to about one kilometer before it is used to find projects.');

    chapter('Choosing a project');
    await speak('Open the Camera.', { wait: false });
    await phone.tap(/^Camera\n/);
    await phone.see(/reporting a simulated location/);
    await speak('For this video, the phone reports a pretend location. The app notices, and warns that the location is simulated.');
    await speak('Normally the app suggests projects whose area you are standing in. Here we choose one ourselves.', { wait: false });
    await phone.tap('Choose project');
    await phone.tap(/^Synthetic sample: flood control structure\n.*SAMPLE-0001/);
    await phone.see('Take photo');
    await speak('A project is never linked unless you tap it.');

    chapter('Taking the photo');
    await speak('There is no gallery here. The app takes photos only with the live camera. Avoid faces and license plates.');
    await speak('Tap Take photo.', { wait: false });
    await phone.tap('Take photo');
    await phone.see('Sign and send');
    await speak('Check the photo. Then tap Sign and send. The phone signs the photo, with its location, time, and project.', { wait: false });
    await phone.tap('Sign and send');
    const { label } = await phone.see(/VT-\w{4}-\w{4}/, { timeout: 60_000 });
    const code = /VT-\w{4}-\w{4}/.exec(label)![0];
    console.log(`  Sent as ${code}`);

    chapter('Your code');
    await speak('The server checks it, and gives the photo a code. Anyone can look up that code on the website.');
    await speak('With a real connection the photo is sent at once. Without one, it waits on the phone, and is labeled as offline.');
    await speak('A sent photo stays in the app until you delete it, so you can share it or save it.', { wait: false });
    await phone.tap('Share photo');
    await phone.see(/Look for faces/);
    await speak('Before sharing, the app reminds you to look for faces and license plates. It does not blur them for you.');
    await phone.back();
    await speak('Because this location was simulated, this photo is labeled, and will never count toward a project status.');
    await speak('In the next video, we will look at what the results and cautions mean.');

    await sleep(Math.max(0, busyUntil - clock()));
    if (!recorder) return;
    const lengthMs = await recorder.stop(phone);
    recorder = undefined;
    await compose({
      screen, base: path.join(root, 'output', '04-taking-a-photo'), title: 'How to take a signed photo',
      chapters, cues, taps, lengthMs,
    });
  } finally {
    await recorder?.stop(phone).catch(() => {});
    await restore?.();
    await phone.restore();
    // The raw screen recording shows what the camera saw; only the finished video is kept.
    await rm(screen, { force: true });
  }
});

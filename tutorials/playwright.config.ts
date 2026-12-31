import { defineConfig, devices } from '@playwright/test';
import { SERVER } from './lib/server';
import type { TutorialOptions } from './lib/tutorial';

export default defineConfig<TutorialOptions>({
  testDir: './scripts',
  testMatch: '**/*.tutorial.ts',
  globalSetup: './lib/global-setup',
  // Recordings: one at a time, so a busy CPU never makes a take stutter.
  workers: 1,
  retries: 0,
  timeout: 10 * 60_000,
  expect: { timeout: 30_000 },
  reporter: 'list',
  use: {
    ...devices['Desktop Chrome'],
    channel: 'chromium',
    launchOptions: { args: ['--enable-gpu', '--ignore-gpu-blocklist', '--use-angle=d3d11'] },
    baseURL: SERVER,
    // 1280x720 stays readable on a phone; the merge upscales to 1080p.
    viewport: { width: 1280, height: 720 },
    deviceScaleFactor: 1,
    video: { mode: 'on', size: { width: 1280, height: 720 } },
    // The page allows only its own styles; the cursor and slides add theirs.
    bypassCSP: true,
    locale: 'en-PH',
    timezoneId: 'Asia/Manila',
    colorScheme: 'light',
  },
  projects: [
    { name: 'record', use: { tutorialMode: 'record' } },
    { name: 'dry-run', use: { tutorialMode: 'dry-run', video: 'off' } },
    // A real Android phone over USB (phone/): build the app first.
    { name: 'phone-record', testDir: './phone', use: { tutorialMode: 'record', video: 'off' } },
    { name: 'phone-dry-run', testDir: './phone', use: { tutorialMode: 'dry-run', video: 'off' } },
  ],
});

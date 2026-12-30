import { defineConfig, devices } from '@playwright/test';
import { SERVER } from './lib/server.ts';

export default defineConfig({
  globalSetup: './lib/global-setup.ts',
  fullyParallel: true,
  workers: 4,
  retries: 0,
  timeout: 30_000,
  expect: { timeout: 10_000 },
  reporter: 'list',
  use: {
    baseURL: SERVER,
    locale: 'en-PH',
    timezoneId: 'Asia/Manila',
    colorScheme: 'light',
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    { name: 'web', testDir: './web', use: { ...devices['Desktop Chrome'], viewport: { width: 1366, height: 800 } } },
    { name: 'web-phone', testDir: './web', use: { ...devices['Pixel 7'] } },
    // A real phone over USB, driven with adb; there is only one, so its tests take turns.
    { name: 'android', testDir: './android', fullyParallel: false, workers: 1, timeout: 90_000 },
  ],
});

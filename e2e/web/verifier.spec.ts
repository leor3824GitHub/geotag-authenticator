import { expect, type Page, test as base } from '@playwright/test';
import { codes, photo } from '../lib/server.ts';

/** Every test also fails on a script error. */
const test = base.extend<{ page: Page }>({
  page: async ({ page }, use) => {
    const errors: string[] = [];
    page.on('pageerror', (error) => errors.push(error.message));
    // Map images are not under test, and OpenStreetMap's servers are not for automated use.
    await page.route('**/*.tile.openstreetmap.org/**', (route) => route.abort());
    await page.route('https://tile.openstreetmap.org/**', (route) => route.abort());
    await use(page);
    expect(errors, 'script errors').toEqual([]);
  },
});

const headline = (page: Page) => page.locator('#headline');

/** On phones the list is a sheet that starts partly closed. */
async function openList(page: Page): Promise<void> {
  const pull = page.locator('#pull');
  if ((await pull.isVisible()) && (await pull.getAttribute('aria-expanded')) !== 'true') await pull.click();
}

test.describe('checking a photo', () => {
  for (const [name, result] of [
    ['exact', 'Exact copy of a signed photo'],
    ['resized', 'Looks like a signed photo'],
    ['unrelated', 'No matching signed photo'],
  ] as const) {
    test(`${name} photo`, async ({ page }) => {
      await page.goto('/');
      await page.setInputFiles('#file', photo(name));
      await expect(headline(page)).toHaveText(result);
      await expect(headline(page)).toBeFocused();
      await expect(page.locator('#preview')).toBeVisible();
    });
  }
});

test('a code opens its capture, an unknown one says so, and Back returns', async ({ page }) => {
  await page.goto('/');
  await page.fill('#code', codes().online.replaceAll('-', '').toLowerCase());
  await page.keyboard.press('Enter');
  await expect(page.locator('.siteline')).toBeVisible();
  await page.fill('#code', 'VT-0000-00');
  await page.keyboard.press('Enter');
  await expect(headline(page)).toHaveText('Code not found');
  await page.goBack();
  await expect(page.locator('.siteline')).toBeVisible();
  await page.goBack();
  await expect(page.locator('#guide')).toBeVisible();
});

test('cautions are always shown', async ({ page }) => {
  const caution = page.locator('.checks li.caution');
  await page.goto(`/v/${codes().offline}`);
  await expect(caution.filter({ hasText: 'offline' })).toBeVisible();
  await page.goto(`/v/${codes()['mock location']}`);
  await expect(caution.filter({ hasText: 'simulated' })).toBeVisible();
  await page.goto(`/v/${codes().duplicate}`);
  await expect(caution.filter({ hasText: 'earlier capture' })).toBeVisible();
});

test('filters narrow the list, and survive opening a project', async ({ page }) => {
  await page.goto('/projects');
  await expect(page.locator('#count')).toContainText('23');
  await page.click('#toggle');
  await page.selectOption('#region', 'Sample Region V');
  await expect(page.locator('#count')).toContainText('1 project');
  await expect(page.locator('#chips button')).toHaveCount(1);
  await openList(page);
  await page.locator('#list a').first().click();
  await expect(page.locator('#back')).toBeVisible();
  await page.click('#back');
  await expect(page.locator('#count')).toContainText('1 project');
  await page.locator('#chips button').click();
  await expect(page.locator('#count')).toContainText('23');
});

test('search finds a project by its words', async ({ page }) => {
  await page.goto('/projects');
  await page.fill('#q', 'flood control');
  await openList(page);
  await expect(page.locator('#list a').first()).toContainText('flood control');
});

test.describe('near me', () => {
  test.use({ geolocation: { latitude: 14.431987, longitude: 120.887812 }, permissions: ['geolocation'] });
  test('sorts by distance and sends only a rounded place', async ({ page }) => {
    const calls: string[] = [];
    page.on('request', (request) => calls.push(request.url()));
    await page.goto('/projects');
    await page.click('#near');
    await openList(page);
    await expect(page.locator('#list .away').first()).toBeVisible();
    await expect(page.locator('#list a').first()).toContainText('flood control');
    expect(calls.some((url) => url.includes('lat='))).toBe(true);
    expect(calls.filter((url) => /431987|887812|14\.43\d|120\.88\d/.test(url))).toEqual([]);
  });
});

test('dark mode follows the device until someone chooses', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'dark' });
  await page.goto('/');
  const html = page.locator('html');
  await expect(html).toHaveAttribute('data-theme', 'dark');
  await page.click('#theme');
  await expect(html).toHaveAttribute('data-theme', 'light');
  await page.reload();
  await expect(html).toHaveAttribute('data-theme', 'light');
});

test('results read without the map library', async ({ page }) => {
  await page.route('**/unpkg.com/**', (route) => route.abort());
  await page.goto(`/v/${codes().online}`);
  await expect(page.locator('.siteline')).toBeVisible();
});

test.describe('in Filipino on a very small phone', () => {
  test.use({ locale: 'fil-PH', viewport: { width: 320, height: 640 } });
  test('nothing runs off the side', async ({ page }) => {
    for (const path of ['/', '/projects', `/v/${codes().offline}`, '/projects/SAMPLE-0001']) {
      await page.goto(path);
      await page.waitForLoadState('networkidle');
      await expect(page.locator('html')).toHaveAttribute('lang', 'fil');
      expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth), path).toBeLessThanOrEqual(0);
    }
  });
});

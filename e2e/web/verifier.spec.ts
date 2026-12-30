import { type APIRequestContext, expect, type Page, test as base } from '@playwright/test';
import { codes, photo } from '../lib/server.ts';

/** Every test also fails on a script error. */
const test = base.extend<{ page: Page }>({
  page: async ({ page }, use) => {
    const errors: string[] = [];
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('console', (message) => {
      if (message.text().includes('Content Security Policy')) errors.push(message.text());
    });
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

test('a photo that was signed again later shows the original, and links to the later capture', async ({ page, request }) => {
  const later = codes().duplicate;
  // Only the server's tests can make this case, because it needs a photo signed by someone else.
  const { capture } = await (await request.get(`/v1/verify/${codes().online}`)).json();
  await page.route('**/v1/verify/image', (route) =>
    route.fulfill({ json: { status: 'DERIVED_MATCH', message: '', hamming_distance: 0, capture, later_copy: later } }));
  await page.goto('/');
  await page.setInputFiles('#file', photo('resized'));
  await expect(headline(page)).toHaveText('Looks like a signed photo');
  const caution = page.locator('.checks li.caution').filter({ hasText: 'later capture of this exact file' });
  await expect(caution).toBeVisible();
  await caution.getByRole('link', { name: later }).click();
  await expect(page).toHaveURL(`/v/${later}`);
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

test.describe('comparing a photo with a code', () => {
  const result = (page: Page) => page.locator('#compared');
  const choose = async (page: Page, name: 'exact' | 'resized' | 'unrelated', code = codes().online) => {
    await page.goto(`/v/${code}`);
    await expect(page.getByRole('heading', { name: 'Is this the photo you have?' })).toBeVisible();
    await expect(page.locator('#drop')).toBeHidden(); // only one place for a photo
    await page.setInputFiles('#compare', photo(name));
  };

  for (const [name, text, filipino] of [
    ['exact', 'This file is the signed photo. The phone and app were not', 'Ang file na ito ang signed photo.'],
    ['resized', 'It may be a resized copy, an edited one, or another photo', 'Kamukha ito ng signed photo, pero hindi ito ang mismong file.'],
    ['unrelated', 'this does not mean that it is false', 'Hindi tugma ang photo sa code na ito.'],
  ] as const) {
    test(`${name} photo`, async ({ page }) => {
      await choose(page, name);
      await expect(result(page)).toContainText(text);
      await expect(result(page)).toBeFocused();
      await expect(result(page).locator('.caution')).toHaveCount(1); // these phones were not checked
      await expect(page).toHaveURL(`/v/${codes().online}`);
      await expect(page.locator('.siteline')).toBeVisible(); // the record stays
      await expect(page.locator('#details > .checks li.caution').filter({ hasText: 'could have been faked' })).toBeVisible();
      await page.locator('#lang').click();
      await expect(page.getByRole('heading', { name: 'Ito ba ang photo na hawak mo?' })).toBeVisible();
      await expect(result(page)).toContainText(filipino);
    });
  }

  test('a photo of another code links to that one', async ({ page }) => {
    await choose(page, 'exact', codes().offline);
    await expect(result(page)).toContainText('matches a different capture');
    await result(page).getByRole('link', { name: codes().online }).click();
    await expect(page).toHaveURL(`/v/${codes().online}`);
    await expect(headline(page)).toBeVisible();
    await expect(result(page)).toHaveCount(0); // the photo was compared with the other code
  });

  test('the exact file of a later copy says that it resembles an earlier capture', async ({ page, request }) => {
    const { capture } = await (await request.get(`/v1/verify/${codes().online}`)).json();
    await page.route('**/v1/verify/image', (route) => route.fulfill({
      json: { status: 'DERIVED_MATCH', message: '', hamming_distance: 0, capture, later_copy: codes().duplicate },
    }));
    await choose(page, 'exact', codes().duplicate);
    await expect(result(page)).toContainText('closely resembles an earlier capture');
    await expect(result(page).getByRole('link', { name: codes().online })).toBeVisible();
  });

  /** Answers a photo check with the online capture, changed as given. */
  const answerPhoto = async (page: Page, request: APIRequestContext, status: string, laterCopy: string | null, changes = {}) => {
    const { capture } = await (await request.get(`/v1/verify/${codes().online}`)).json();
    await page.route('**/v1/verify/image', (route) => route.fulfill({
      json: { status, message: '', hamming_distance: 0, capture: { ...capture, ...changes }, later_copy: laterCopy },
    }));
  };

  test('a file that was also signed later links to that capture', async ({ page, request }) => {
    await answerPhoto(page, request, 'DERIVED_MATCH', codes().duplicate);
    await choose(page, 'resized');
    await expect(result(page)).toContainText('It looks like the signed photo');
    await expect(result(page)).toContainText('later capture of this exact file');
    await expect(result(page).getByRole('link', { name: codes().duplicate })).toBeVisible();
  });

  test('a photo that only resembles another code does not claim a match', async ({ page, request }) => {
    await answerPhoto(page, request, 'DERIVED_MATCH', codes().duplicate);
    await choose(page, 'resized', codes().offline);
    await expect(result(page)).toContainText('looks like the one in a different capture');
    await expect(result(page).getByRole('link', { name: codes().online })).toBeVisible();
    await expect(result(page).getByRole('link', { name: codes().duplicate })).toBeVisible();
  });

  test('a copy of a photo that resembles an earlier one may be of either', async ({ page, request }) => {
    await answerPhoto(page, request, 'DERIVED_MATCH', null);
    await choose(page, 'resized', codes().duplicate);
    await expect(result(page)).toContainText('may be a copy of either');
  });

  test('one file signed under two codes is the photo of both', async ({ page, request }) => {
    const { capture } = await (await request.get(`/v1/verify/${codes().offline}`)).json();
    expect(capture.image_sha256).toMatch(/^[0-9a-f]{64}$/);
    await answerPhoto(page, request, 'CRYPTO_VERIFIED', null, { image_sha256: capture.image_sha256 });
    await choose(page, 'exact', codes().offline);
    await expect(result(page)).toContainText('an earlier capture holds the same file');
    await expect(result(page).getByRole('link', { name: codes().online })).toBeVisible();
  });

  /** Holds back the answers for a URL until the returned function is called. */
  const hold = async (page: Page, url: string) => {
    let release = () => {};
    const released = new Promise<void>((resolve) => { release = resolve; });
    await page.route(url, async (route) => { await released; await route.continue(); });
    return () => release();
  };

  test('a photo chosen while the code loads is compared with that code', async ({ page }) => {
    const release = await hold(page, '**/v1/verify/VT-*');
    await page.goto(`/v/${codes().offline}`);
    await page.setInputFiles('#file', photo('exact'));
    await expect(page.locator('#busy')).toContainText('once the code has loaded');
    release();
    await expect(result(page)).toContainText('matches a different capture');
    await expect(page).toHaveURL(`/v/${codes().offline}`);
  });

  test('a photo chosen for an unknown code is not checked without saying so', async ({ page }) => {
    const release = await hold(page, '**/v1/verify/VT-*');
    await page.goto('/v/VT-0000-00');
    await page.setInputFiles('#file', photo('exact'));
    release();
    await expect(headline(page)).toHaveText('Code not found');
    await expect(page.locator('#busy')).toContainText('was not compared with this code');
  });

  test('changing the language while a code loads does not bring the last one back', async ({ page }) => {
    await choose(page, 'exact');
    await expect(result(page)).toBeVisible();
    const release = await hold(page, `**/v1/verify/${codes().offline}`);
    await page.fill('#code', codes().offline);
    await page.keyboard.press('Enter');
    await page.locator('#lang').click();
    await page.setInputFiles('#compare', photo('exact'));
    release();
    await expect(result(page)).toContainText('Tugma ang photo sa ibang capture');
    await expect(page).toHaveURL(`/v/${codes().offline}`);
  });

  test('an outdated comparison does not move the focus', async ({ page }) => {
    await choose(page, 'exact');
    await expect(result(page)).toBeFocused();
    const releasePhoto = await hold(page, '**/v1/verify/image');
    const releaseCode = await hold(page, `**/v1/verify/${codes().offline}`);
    await page.setInputFiles('#compare', photo('resized'));
    await page.fill('#code', codes().offline);
    await page.keyboard.press('Enter');
    const answered = page.waitForResponse('**/v1/verify/image');
    releasePhoto();
    await (await answered).finished();
    await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 100)));
    await expect(page.locator('#code')).toBeFocused();
    releaseCode();
    await expect(headline(page)).toBeFocused();
  });

  test('a failed check keeps the record, and can be tried again', async ({ page }) => {
    let fails = true;
    await page.route('**/v1/verify/image', (route) => fails
      ? route.fulfill({ status: 503, json: { detail: { code: 'server_busy', message: 'Many photos are being checked. Try again in a minute.' } } })
      : route.continue());
    await choose(page, 'exact');
    await expect(result(page).getByRole('alert')).toHaveText('Many photos are being checked. Try again in a minute.');
    await expect(page.locator('.siteline')).toBeVisible();
    fails = false;
    await page.setInputFiles('#compare', photo('exact'));
    await expect(result(page)).toContainText('This file is the signed photo.');
  });

  test('a hidden photo cannot be compared', async ({ page, request }) => {
    const answer = await (await request.get(`/v1/verify/${codes().online}`)).json();
    Object.assign(answer.capture, { hidden: true, hidden_reason: 'Synthetic reason' });
    await page.route('**/v1/verify/VT-*', (route) => route.fulfill({ json: answer }));
    await page.goto(`/v/${codes().online}`);
    await expect(page.locator('.checks li.caution').filter({ hasText: 'Synthetic reason' })).toBeVisible();
    await expect(page.locator('#compare')).toHaveCount(0);
    await expect(page.locator('#drop')).toBeVisible();
  });

  test('leaving the code goes back to the usual photo check', async ({ page }) => {
    await choose(page, 'exact');
    await expect(result(page)).toBeVisible();
    await page.evaluate(() => { document.body.dataset.sameLoad = 'yes'; });
    await page.locator('a[data-nav=check]').first().click();
    await expect(page.locator('#details')).toBeEmpty(); // the photo is not kept
    await page.setInputFiles('#file', photo('exact'));
    await expect(headline(page)).toHaveText('Exact copy of a signed photo');
    await expect(page.locator('#compare')).toHaveCount(0);
    await expect(page.locator('body')).toHaveAttribute('data-same-load', 'yes'); // a reload would prove nothing
  });
});

test('a capture shows only a rough place and the day', async ({ page }) => {
  await page.goto(`/v/${codes().online}`);
  const details = page.locator('#details');
  await expect(details).toContainText('rounded to about 1 km');
  await expect(details).toContainText('The exact place and time are not shown');
  await expect(details).not.toContainText('(Manila)');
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

test.describe('the account page', () => {
  const ways = [{ label: 'GitHub', url: 'http://localhost:8031/auth/github/login' }];
  const answer = (page: Page, account: object | null, sign_in: object[] = ways) =>
    page.route('**/v1/me', (route) => route.fulfill({ json: { sign_in, account } }));

  test('offers sign-in, and says when it did not work', async ({ page }) => {
    await answer(page, null);
    await page.goto('/account?problem=cancelled');
    await expect(page.getByRole('alert')).toHaveText('Sign-in was cancelled.');
    await expect(page.getByRole('button', { name: 'Sign in with GitHub' })).toBeVisible();
    await page.locator('#lang').click();
    await expect(page.getByRole('button', { name: 'Mag-sign in gamit ang GitHub' })).toBeVisible();
  });

  test('says when sign-in is not set up', async ({ page }) => {
    await answer(page, null, []);
    await page.goto('/account');
    await expect(page.getByText('Sign-in is not set up on this server.')).toBeVisible();
  });

  test('saves the public name, starting from the username', async ({ page }) => {
    await answer(page, { id: 'github:1', provider: 'GitHub', username: 'synthetic-user', public_name: null, is_maintainer: false });
    let sent;
    await page.route('**/v1/me/name', (route) => {
      sent = route.request().postDataJSON();
      return route.fulfill({ json: {} });
    });
    await page.goto('/account');
    await expect(page.getByLabel('Public name')).toHaveValue('synthetic-user');
    await page.getByLabel('Public name').fill('Other name');
    await page.getByRole('button', { name: 'Save' }).click();
    await expect(page.locator('#busy')).toHaveText('Your changes are saved.');
    expect(sent).toEqual({ public_name: 'Other name' });
  });
});

test.describe('contributed project data', () => {
  const person = { name: 'Helper', provider: 'GitHub', name_is_username: true };
  const record = { contract_id: 'UP-1', name: 'Synthetic new name', latitude: 14.6, longitude: 120.8, location_note: null };
  const upload = {
    id: 7, state: 'PENDING', revision: 3, uploaded_at: '2026-01-02T03:00:00Z', source_retrieved: '2026-01-01',
    file_sha256: 'ab'.repeat(32), added: 1, changed: 1, pins_moved: 1, flagged: 2, unchanged: 5, not_in_export: 2,
    reviewed_at: null, review_reason: null, undone_at: null, uploaded_by: person, reviewed_by: null, undone_by: null,
    self_reviewed: false,
    changes: [
      { contract_id: 'UP-1', name: record.name, added: false, flags: ['pin_moved'], related: [], new: record,
        fields: { name: ['Synthetic old name', record.name], latitude: [14.5, 14.6] } },
      { contract_id: 'UP-2', name: 'Synthetic other', added: true, flags: ['same_name'], related: ['UP-9'],
        new: { ...record, contract_id: 'UP-2', name: 'Synthetic other', cities: ['SAMPLE TOWN'] }, fields: {} },
    ],
  };
  const signIn = (page: Page, is_maintainer: boolean, public_name: string | null = 'Helper') =>
    page.route('**/v1/me', (route) => route.fulfill({
      json: { sign_in: [], account: { id: 'github:1', provider: 'GitHub', username: 'helper', public_name, is_maintainer } },
    }));

  test('a maintainer hides a photo, and everyone can read why', async ({ page, request }) => {
    await signIn(page, true);
    const code = codes().online;
    const real = await (await request.get(`/v1/verify/${code}`)).json();
    let hidden = false;
    let sent;
    await page.route(`**/v1/verify/${code}`, (route) => route.fulfill({
      json: { ...real, capture: { ...real.capture, hidden, hidden_reason: hidden ? 'Synthetic spam' : null } },
    }));
    await page.route(`**/v1/captures/${code}/hide`, (route) => {
      sent = route.request().postDataJSON();
      hidden = true;
      return route.fulfill({ json: { verification_code: code, hidden } });
    });
    await page.route('**/v1/capture-log?offset=0', (route) => route.fulfill({
      json: { reviews: [{ verification_code: code, hidden: true, reason: 'Synthetic spam', reviewed_at: '2026-01-05T04:00:00Z', reviewed_by: person }] },
    }));
    await page.goto(`/v/${code}`);
    await page.getByLabel('Reason, which everyone will see').fill('Synthetic spam');
    await page.getByRole('button', { name: 'Hide this photo' }).click();
    await expect(page.locator('#busy')).toHaveText('The photo is hidden.');
    expect(sent).toEqual({ reason: 'Synthetic spam' });
    await expect(page.getByText('A maintainer hid this photo, so it is not listed or counted. Reason: Synthetic spam')).toBeVisible();
    await expect(page.getByRole('button', { name: 'Show this photo again' })).toBeVisible();
    await page.setViewportSize({ width: 320, height: 640 });
    expect((await page.locator('#reason').boundingBox())!.width).toBeGreaterThan(150);
    await page.getByRole('link', { name: 'Hidden photos' }).click();
    await expect(page.getByText('Hidden: Synthetic spam')).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
  });

  test('visitors see no controls to hide a photo', async ({ page }) => {
    await page.goto(`/v/${codes().online}`);
    await expect(page.locator('#details dl').first()).toBeVisible();
    await expect(page.getByRole('heading', { name: 'For maintainers' })).toHaveCount(0);
    await page.goto('/hidden-photos');
    await expect(page.getByText('No photo has been hidden.')).toBeVisible();
  });

  test('asks visitors to sign in, and people without a name to choose one', async ({ page }) => {
    await page.goto('/contribute');
    await expect(page.getByText('Sign in to upload or review project data.')).toBeVisible();
    await signIn(page, false, null);
    await page.route('**/v1/uploads', (route) => route.fulfill({ json: { uploads: [] } }));
    await page.reload();
    await expect(page.getByText('Choose a public name before you upload.')).toBeVisible();
    await expect(page.locator('#export')).toHaveCount(0);
  });

  test('uploads a file and opens its preview, without review buttons', async ({ page }) => {
    await signIn(page, false);
    let refuse = true;
    await page.route('**/v1/uploads', (route) => {
      if (route.request().method() === 'GET') return route.fulfill({ json: { uploads: [] } });
      if (refuse) return route.fulfill({ status: 422, json: { detail: { code: 'export_invalid', message: 'The export holds no usable projects.' } } });
      return route.fulfill({ status: 201, json: upload });
    });
    await page.route('**/v1/uploads/7', (route) => route.fulfill({ json: upload }));
    await page.goto('/contribute');
    await page.setInputFiles('#export', { name: 'export.zip', mimeType: 'application/zip', buffer: Buffer.from('synthetic') });
    await page.getByRole('button', { name: 'Upload and preview' }).click();
    await expect(page.locator('#busy')).toHaveText('The export holds no usable projects.');
    refuse = false;
    await page.getByRole('button', { name: 'Upload and preview' }).click();
    await expect(page).toHaveURL(/\/contribute\/7$/);
    await expect(page.locator('.changes del').first()).toHaveText('Synthetic old name');
    await expect(page.locator('.changes ins').first()).toHaveText('Synthetic new name');
    await expect(page.getByText('The location moved by 11.1 km.')).toBeVisible();
    await expect(page.getByText('Compare with: UP-9')).toBeVisible();
    await expect(page.getByRole('button', { name: 'Approve' })).toHaveCount(0);
  });

  test('a maintainer approves the preview they saw', async ({ page }) => {
    await signIn(page, true);
    let question = '';
    let shown: object = { ...upload, added: 41 };
    let sent;
    await page.route('**/v1/uploads/7', (route) => route.fulfill({ json: shown }));
    await page.route('**/v1/uploads/7/approve', (route) => {
      sent = route.request().postDataJSON();
      shown = { ...upload, state: 'APPROVED', reviewed_by: person, reviewed_at: upload.uploaded_at, self_reviewed: true };
      return route.fulfill({ json: shown });
    });
    page.on('dialog', (dialog) => {
      question = dialog.message();
      return dialog.accept();
    });
    await page.goto('/contribute/7');
    await page.getByRole('button', { name: 'Approve' }).click();
    await expect(page.locator('#busy')).toHaveText('The upload is approved, and the projects are updated.');
    expect(sent).toEqual({ revision: 3 });
    expect(question).toContain('40 changes are not shown on this page yet.');
    await expect(page.getByText('The same person uploaded and approved this.')).toBeVisible();
    await expect(page.getByRole('button', { name: 'Undo this upload' })).toBeVisible();
  });

  test('an outdated preview is replaced and says so', async ({ page }) => {
    await signIn(page, true);
    await page.route('**/v1/uploads/7', (route) => route.fulfill({ json: upload }));
    await page.route('**/v1/uploads/7/approve', (route) => route.fulfill({
      status: 409, json: { detail: { code: 'preview_outdated', message: 'This is not the latest preview. Review the new one.' } },
    }));
    page.on('dialog', (dialog) => dialog.accept());
    await page.goto('/contribute/7');
    await page.getByRole('button', { name: 'Approve' }).click();
    await expect(page.locator('#busy')).toHaveText('This is not the latest preview. Review the new one.');
    await expect(page.getByRole('button', { name: 'Approve' })).toBeVisible();
  });

  test('everyone can open the log, from any page, and in Filipino it fits a small phone', async ({ page }) => {
    const done = { ...upload, state: 'APPROVED', reviewed_by: person, reviewed_at: upload.uploaded_at };
    await page.route('**/v1/upload-log', (route) => route.fulfill({ json: { uploads: [done] } }));
    await page.route('**/v1/upload-log/7', (route) => route.fulfill({
      json: { ...done, changes: [{ contract_id: 'UP-1', added: false, fields: ['latitude', 'name'] }, { contract_id: 'UP-2', added: true, fields: [] }] },
    }));
    await page.goto('/');
    await page.getByRole('link', { name: 'Changes to project data' }).click();
    await page.getByRole('link', { name: /Export of/ }).click();
    await expect(page.getByText('Changed details: Latitude, Name')).toBeVisible();
    await expect(page.getByText('Helper (GitHub username)').first()).toBeVisible();
    await page.setViewportSize({ width: 320, height: 640 });
    await page.locator('#lang').click();
    await expect(page.getByText('Mga binagong detalye: Latitude, Pangalan')).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
  });

  test('the review page can be read', async ({ page }) => {
    await signIn(page, true);
    await page.route('**/v1/uploads/7', (route) => route.fulfill({ json: upload }));
    await page.goto('/contribute/7');
    await expect(page.getByRole('heading', { name: 'Review this upload' })).toBeVisible();
  });
});

test('a withdrawn project warns, and shows no source or status', async ({ page }) => {
  await page.route('**/v1/projects/SAMPLE-0001', async (route) => {
    const project = await (await route.fetch()).json();
    await route.fulfill({ json: { ...project, withdrawn: true, latitude: null, longitude: null, location_note: null } });
  });
  await page.goto('/projects/SAMPLE-0001');
  await expect(page.getByText('This project was withdrawn: the upload that added it was undone.')).toBeVisible();
  await expect(page.getByText('Open the source record')).toHaveCount(0);
  await expect(page.locator('#details').getByText('No public status')).toHaveCount(0);

  await page.route('**/v1/verify/*', async (route) => {
    const receipt = await (await route.fetch()).json();
    Object.assign(receipt.capture, { project_withdrawn: true, claimed_latitude: null, claimed_longitude: null, distance_m: null, within_geofence: null });
    await route.fulfill({ json: receipt });
  });
  await page.goto(`/v/${codes().online}`);
  await expect(page.locator('.checks li.caution').filter({ hasText: 'This project was withdrawn' })).toBeVisible();
  await expect(page.getByText('Open the source record')).toHaveCount(0);
});

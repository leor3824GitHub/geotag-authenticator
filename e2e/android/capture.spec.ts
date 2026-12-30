import { expect, test } from '@playwright/test';
import { Phone } from '../lib/phone.ts';
import { SERVER } from '../lib/server.ts';

let phone: Phone;

test.beforeAll(async () => {
  test.setTimeout(180_000);
  phone = await Phone.connect();
  await phone.install();
  await phone.stayAt(14.4319, 120.8878); // SAMPLE-0001
});
test.afterAll(async () => {
  await phone?.restore();
});
// No screenshots: they could show the person's notifications, or what the camera sees.

test('opens on Nearby without asking for location', async () => {
  await phone.open();
  await phone.see('23 projects');
  await phone.see('An independent tool, not an official government portal.');
  expect((await phone.controls()).some((c) => c.label.includes('nearest first'))).toBe(false);
});

test('filters narrow the list, and clear again', async () => {
  await phone.open();
  await phone.see('23 projects');
  await phone.tap('Filters');
  await phone.tap(/^Region\n/);
  await phone.tap(/^Sample Region V \(1\)/);
  await phone.see(/^Region\nSample Region V /);
  await phone.tap('Show projects');
  await phone.see(/^1 project(\n|$)/);
  await phone.tap('Clear search and filters');
  await phone.see('23 projects');
});

test('search finds a project, and its card shows the record', async () => {
  await phone.open();
  await phone.see('23 projects');
  await phone.tap(/Search projects/, { className: 'EditText' });
  await phone.type('flood control structure');
  await phone.see(/^1 project(\n|$)/);
  await phone.back(); // the keyboard
  await phone.tap('Show or hide the list');
  await phone.tap(/^Synthetic sample: flood control structure\nSAMPLE TOWN/);
  await phone.see(/Project code SAMPLE-0001/);
  await phone.see('Take photo');
});

test('dark mode is remembered', async () => {
  await phone.open();
  await phone.tap('Appearance');
  await phone.tap('Dark');
  await phone.tap('Appearance');
  expect((await phone.see('Dark')).checked).toBe(true);
});

test('takes, signs and sends a photo, labeled as simulated', async ({ request }) => {
  test.setTimeout(180_000); // many steps, each read over USB
  await phone.open('CAMERA', 'ACCESS_FINE_LOCATION', 'ACCESS_COARSE_LOCATION');
  await phone.see(/nearest first/);
  await phone.tap(/^Camera\n/);
  // The phone is at SAMPLE-0001, but a simulated place must not suggest a project.
  await phone.see(/reporting a simulated location/);
  await phone.see('No project chosen');
  await phone.tap('Choose project');
  await phone.tap(/^Synthetic sample: flood control structure\n.*SAMPLE-0001/);
  await phone.tap('Take photo');
  await phone.tap('Sign and send');
  const { label } = await phone.see(/VT-\w{4}-\w{4}/);
  const code = /VT-\w{4}-\w{4}/.exec(label)![0];

  const { capture } = await (await request.get(`${SERVER}/v1/verify/${code}`)).json();
  expect(capture).toMatchObject({
    contract_id: 'SAMPLE-0001', capture_mode: 'ONLINE', is_mock_location: true, attestation_status: 'UNAVAILABLE',
  });

  // The shared file is the signed one, without the details a camera adds.
  await phone.tap('Share photo');
  await phone.see(/Look for faces/);
  await phone.tap('Continue');
  await phone.seeShareSheet();
  const shared = await phone.sharedPhoto();
  await phone.back();
  expect(shared.name).toBe(`${code}.jpg`);
  const check = await request.post(`${SERVER}/v1/verify/image`, {
    multipart: { image: { name: shared.name, mimeType: 'image/jpeg', buffer: shared.bytes } },
  });
  expect(await check.json()).toMatchObject({ status: 'CRYPTO_VERIFIED', capture: { verification_code: code } });
  expect(shared.bytes.includes(new Date().getFullYear() + ':')).toBe(false); // how EXIF writes a time

  // The saved file is the same one. "Photo saved." may be gone before the screen can be read; mobile/test checks it.
  await phone.tap('Save photo');
  const saved = await phone.saveInSystemScreen(`${code}.jpg`);
  expect(saved.equals(shared.bytes)).toBe(true);

  await phone.tap('Delete or remove');
  await phone.tap('Delete photo, keep code');
  await phone.tap('Delete');
  await phone.see(new RegExp(code));
  expect((await phone.controls()).some((c) => c.label.includes('Share photo'))).toBe(false);
});

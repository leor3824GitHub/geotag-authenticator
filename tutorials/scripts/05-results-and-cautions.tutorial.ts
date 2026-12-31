// What the results and cautions mean, using one sample capture for each.
import { codes, photo } from '../lib/server';
import { slide } from '../lib/slides';
import { expect, test } from '../lib/tutorial';

test('Understanding results and cautions', async ({ page, speak, narrator, ui }) => {
  const headline = page.locator('#headline');
  const open = async (code: string) => {
    await page.locator('#code').fill(''); // it still holds the last code
    await ui.type(page.locator('#code'), code);
    const answered = page.waitForResponse(`**/v1/verify/${code}`);
    await ui.click(page.locator('#lookup button'));
    await answered;
    await expect(page.locator('body.waiting')).toHaveCount(0);
    await expect(page.locator('#details dl').first()).toBeVisible();
    await narrator.pause(600);
  };
  const cautions = () => page.locator('#details .checks').first();
  await page.goto('/');
  await slide(page, `<h1>Results and cautions</h1><p>What each one means, and what it does not mean</p>
    <small>Technical checks only, not legal findings. All data in this video is made up.</small>`);
  narrator.startHere();

  narrator.chapter('Cautions');
  await speak('A result tells you whether a photo matches a signed one. Cautions tell you how far to trust that record. Read both.');
  await slide(page, null);
  await open(codes()['river-wall']);
  await ui.point(cautions(), { holdMs: 2500 });
  await speak('Unchecked phone means that the phone and app were not verified. The photo and its location could have been faked.');

  narrator.chapter('Offline photos');
  await open(codes().hall);
  await ui.point(cautions(), { holdMs: 2500 });
  await speak('This photo was taken without a connection, and sent later. Its time is only what the phone claims, so it never counts toward a project status.');

  narrator.chapter('Simulated location');
  await open(codes().site);
  await ui.point(cautions(), { holdMs: 2500 });
  await speak('Here the phone reported a simulated GPS location. The record is kept and labeled, but it never counts toward a project status.');

  narrator.chapter('Resembles an earlier photo');
  await open(codes()['road-copy']);
  await ui.point(cautions(), { holdMs: 2500 });
  await speak('This one closely resembles a photo that was submitted before. It may be a reused photo, or a new shot of the same view. Compare the two.');

  narrator.chapter('No match');
  await ui.click(page.locator('a[data-nav="check"]'));
  await expect(page.locator('#guide')).toBeVisible();
  await ui.drop(page.locator('#drop'), page.locator('#file'), photo('not-submitted'));
  await expect(headline).toHaveText('No matching signed photo');
  await ui.point(headline, { holdMs: 2000 });
  await speak('And no matching signed photo means only that nothing here can be compared with it. It does not mean that the photo is false.');

  narrator.chapter('Project statuses');
  await slide(page, `<h1>Project statuses</h1><ul>
    <li><b>Corroborated:</b> matching reports from 3 or more phones, over 2 or more days</li>
    <li><b>Discrepancy flagged:</b> reports of no project or substandard work from 2 or more phones, over 2 or more days. It asks for a manual review</li></ul>
    <small>Neither is a finding about any person or company. No project has a status today.</small>`);
  await speak('A project can be marked corroborated when at least three phones, over two or more days, report that it matches its record.');
  await speak('It can be flagged for a discrepancy when at least two phones, over two or more days, report a problem. That only asks for a manual review.');
  await speak('Only eligible captures from checked phones count. The phone check is not yet proven, so no project has either status today.');
});

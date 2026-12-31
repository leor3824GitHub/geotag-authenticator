// How to check a photo: the three results, looking up a code, and comparing a photo with a code.
import { codes, photo } from '../lib/server';
import { expect, test } from '../lib/tutorial';

test('How to check a project photo', async ({ page, speak, narrator, ui }) => {
  const headline = page.locator('#headline');
  const check = async (file: Parameters<typeof photo>[0], result: string) => {
    await ui.drop(page.locator('#drop'), page.locator('#file'), photo(file));
    await expect(headline).toHaveText(result);
    await ui.point(headline, { holdMs: 1800 });
  };
  const compare = async (file: Parameters<typeof photo>[0]) => {
    const answered = page.waitForResponse('**/v1/verify/image');
    await ui.drop(page.locator('.compare .drop'), page.locator('#compare'), photo(file));
    await answered;
    await expect(page.locator('body.waiting')).toHaveCount(0);
    await ui.point(page.locator('#compared'), { holdMs: 2000 });
  };
  await page.goto('/');
  await expect(page.locator('#guide')).toBeVisible();
  narrator.startHere();

  narrator.chapter('An exact copy');
  await speak('In this video, we will check a project photo. Open the website. It starts on Check a photo, and you do not need an account.');
  await speak('Drop or paste a photo here, or click to choose one. The photo is sent to the server to be compared, and is not stored.');
  await check('river-wall', 'Exact copy of a signed photo');
  await speak('This one is an exact copy. The file is identical to a photo that was signed on a phone.');
  await speak('Below are the details of the signed capture: the project, the day, and how far from the recorded location it was taken.');
  await speak('Always read the cautions. An exact copy from an unchecked phone does not prove that the photo or its location is genuine.');

  narrator.chapter('A resized or edited copy');
  await speak('Now a smaller, compressed copy of the same picture, like one passed around in a chat.', { wait: false });
  await check('river-wall-copy', 'Looks like a signed photo');
  await speak('It looks like a signed photo. It may be a resized copy, an edited one, or another photo of a similar view.');
  await speak('So compare the details yourself before you rely on it, especially signs, numbers, and damage.');

  narrator.chapter('No match');
  await check('not-submitted', 'No matching signed photo');
  await speak('Here there is no matching signed photo. This does not mean that the photo is false. There is simply nothing to compare it with.');

  narrator.chapter('Looking up a code');
  await speak('If a photo comes with a code, enter it here. Capital letters and dashes are not required.', { wait: false });
  await ui.type(page.locator('#code'), codes()['river-wall'].replaceAll('-', '').toLowerCase());
  await ui.click(page.locator('#lookup button'));
  await expect(page.locator('.compare')).toBeVisible();
  await speak('The page shows the record for that code, with its project and its place on the map.');

  narrator.chapter('Comparing with a code');
  await speak('Anyone can copy a code and put it next to another picture. So compare your photo with the code.');
  await compare('not-submitted');
  await speak('This picture is not the one signed under this code.');
  await compare('river-wall');
  await speak('And this one is. That is how you check that a code really belongs to the photo in front of you.');
});

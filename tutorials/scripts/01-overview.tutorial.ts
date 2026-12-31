// The "start here" video: what the tool is for, a short tour, and what it does not claim.
import { photo } from '../lib/server';
import { slide } from '../lib/slides';
import { expect, test } from '../lib/tutorial';

test('GeoTag Authenticator overview', async ({ page, speak, narrator, ui }) => {
  await page.goto('/');
  await slide(page, `<h1>GeoTag Authenticator</h1>
    <p>Checking photos of Philippine public infrastructure projects</p>
    <small>Independent and open source. Not an official portal or audit determination of COA, DBM, DPWH or any government agency.</small>`);
  narrator.startHere();

  narrator.chapter('Why it exists');
  await speak('This is GeoTag Authenticator, an open source tool for checking photos of public works projects in the Philippines.');
  await speak('It is an independent project. It is not an official portal of COA, DBM, DPWH, or any government agency.');
  await slide(page, `<h1>A photo alone proves little</h1><ul>
    <li>It can be reused from an earlier report</li><li>Its location can be false</li>
    <li>The details hidden in the file can be edited</li></ul>`);
  await speak('Photos are often used to show the progress of a project. But a photo can be used again, its location can be false, and the details hidden inside the file are easy to edit.');

  narrator.chapter('How it works');
  await slide(page, `<h1>Signed when it is taken</h1><ol>
    <li>Take the photo with the app's live camera</li><li>The phone signs the photo, place, time and project</li>
    <li>The server checks them and gives the photo a code</li><li>Anyone can look up the code, or compare a photo</li></ol>`);
  await speak('So this tool signs a photo at the moment it is taken. The app uses only the live camera. You cannot pick a photo from the gallery.');
  await speak('The phone signs the photo together with the location, the time, and the project. The server checks them, and gives the photo a code.');
  await speak('After that, anyone can look up the code, or check a copy of the photo. No account is needed.');

  narrator.chapter('Finding a project');
  await page.click('a[data-nav="projects"]');
  await expect(page.locator('#count')).toContainText('project');
  await slide(page, null);
  await speak('On the website, Find a project shows the projects on a list and a map. The projects in this video are made up samples.');
  await ui.type(page.locator('#q'), 'flood control structure');
  const pull = page.locator('#pull');
  if (await pull.isVisible()) await ui.click(pull);
  const first = page.locator('#list a').first();
  await expect(first).toContainText('flood control structure');
  await speak('Search by name, agency, or contract ID, then open a project.', { wait: false });
  await ui.click(first);
  await expect(page.locator('#back')).toBeVisible();
  await expect(page.getByText(/^\d+ signed photos$/)).toBeVisible();
  await narrator.pause(1500);
  await speak('The map shows the recorded location, and the area around it. The panel lists the signed photos, each with its code and any cautions.');
  await speak('The website does not show the photos themselves, because the server checks them and then discards them.');

  narrator.chapter('Checking a photo');
  await ui.click(page.locator('a[data-nav="check"]'));
  await speak('To check a photo you received, open Check a photo, and drop the file here. This one is a smaller, compressed copy of a signed sample.');
  await ui.drop(page.locator('#drop'), page.locator('#file'), photo('river-wall-copy'));
  await expect(page.locator('#headline')).toHaveText('Looks like a signed photo');
  await ui.point(page.locator('#headline'), { holdMs: 2000 });
  await speak('It looks like a signed photo. That is not the same as an exact copy, so compare the details yourself.');
  await speak('Read the cautions too. Here, the phone and app were not checked, so the photo and its location could have been faked.');
  await ui.drop(page.locator('#drop'), page.locator('#file'), photo('not-submitted'));
  await expect(page.locator('#headline')).toHaveText('No matching signed photo');
  await ui.point(page.locator('#headline'), { holdMs: 2000 });
  await speak('This other picture has no match. That does not mean it is false. There is simply nothing to compare it with.');

  narrator.chapter('What it cannot tell you');
  await slide(page, `<h1>Evidence, not a verdict</h1><ul>
    <li>It cannot prove that the scene is real</li><li>It cannot say whether a project is well built or lawful</li>
    <li>It is a working prototype: the phone integrity check is not yet tried with Google's service</li></ul>
    <small>Status labels describe technical checks, not legal findings. All projects and pictures in this video are samples.</small>`);
  await speak('Remember what this tool cannot do. It cannot prove that a scene is real. Someone could still take a picture of a screen or a printout.');
  await speak('It does not decide whether a project is complete, well built, or lawful. It gives evidence for people to review.');
  await speak('It is still a working prototype, and the check of the phone itself has not yet been tried with Google\'s real service.');
  await speak('In the next video, we will check a photo step by step.');
});

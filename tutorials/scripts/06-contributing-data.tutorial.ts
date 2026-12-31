// How to contribute project data: sign in, upload an export, review by a maintainer, and the public log.
import { signInAs } from '../lib/accounts';
import { exportZip } from '../lib/server';
import { slide } from '../lib/slides';
import { expect, test } from '../lib/tutorial';

test('Contributing project data', async ({ page, context, speak, narrator, ui }) => {
  page.on('dialog', dialog => void dialog.accept());
  await page.goto('/account');
  await expect(page.getByRole('button', { name: 'Sign in with GitHub' })).toBeVisible();
  await slide(page, `<h1>Contributing project data</h1><p>Upload an export, a maintainer reviews it, and the change is logged in public</p>
    <small>Made-up accounts and projects.</small>`);
  narrator.startHere();

  narrator.chapter('Signing in');
  await speak('People can help keep the project records up to date. Checking and taking photos never needs an account, but contributing data does.');
  await slide(page, null);
  await speak('You sign in with GitHub or Google. The server keeps only your account ID, and the name you choose.', { wait: false });
  await ui.point(page.getByRole('button', { name: 'Sign in with GitHub' }), { holdMs: 3000 });
  await speak('For this video, we are signed in with a made up account.');
  await signInAs(context, 'helper');
  await page.reload();
  await expect(page.locator('#public-name')).toBeVisible();
  await speak('First, choose a public name. Everyone will see it beside your uploads. It does not have to be your real name.', { wait: false });
  await page.locator('#public-name').fill('');
  await ui.type(page.locator('#public-name'), 'Sample Helper');
  await ui.click(page.getByRole('button', { name: 'Save' }));

  narrator.chapter('Uploading an export');
  await speak('Then open Upload project data.', { wait: false });
  await ui.click(page.locator('#profile').getByRole('link', { name: 'Upload project data' }));
  await expect(page.locator('#export')).toBeVisible();
  await speak('Upload the ZIP file that you exported from Project DIME. This one is made up.', { wait: false });
  await ui.drop(page.locator('#export'), page.locator('#export'), exportZip);
  await ui.click(page.getByRole('button', { name: 'Upload and preview' }));
  await expect(page).toHaveURL(/\/contribute\/\d+$/);
  const preview = new URL(page.url()).pathname;
  await speak('Nothing has changed yet. You see a preview of the projects that would be added or changed.');
  await ui.point(page.locator('.records.changes'), { holdMs: 2500 });
  await speak('Watch for moved locations. Old and new values are shown side by side, and the map joins the old place to the new one.');

  narrator.chapter('Review by a maintainer');
  await slide(page, `<h1>A maintainer reviews it</h1><p>No project changes until a maintainer approves the preview</p>`);
  await signInAs(context, 'maintainer');
  await page.goto(preview);
  await expect(page.getByRole('button', { name: 'Approve' })).toBeVisible();
  await speak('A maintainer now checks the upload, comparing it with their own copy of the export.');
  await slide(page, null);
  await speak('They can reject it with a reason, or approve it.', { wait: false });
  await ui.point(page.locator('#reason'), { holdMs: 2000 });
  await ui.click(page.getByRole('button', { name: 'Approve' }));
  await expect(page.locator('#busy')).toContainText('approved');
  await speak('Once approved, the projects are updated. If something turns out to be wrong, a maintainer can undo the upload.');

  narrator.chapter('The public log');
  await speak('Every approved change is listed in a public log, with who uploaded it, who approved it, and what changed.', { wait: false });
  await page.goto('/upload-log');
  await ui.click(page.getByRole('link', { name: /Export of/ }).first());
  await narrator.pause(5000);
  await speak('That way, anyone can see where the project data came from.');
});

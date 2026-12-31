// How to find a project: list and map, search, filters, near me, the project page, and Filipino.
import { expect, test } from '../lib/tutorial';

test.use({ geolocation: { latitude: 14.4319, longitude: 120.8878 }, permissions: ['geolocation'] });

test('How to find a project', async ({ page, speak, narrator, ui }) => {
  const count = page.locator('#count');
  const openList = async () => {
    if (await page.locator('#pull').isVisible()) await ui.click(page.locator('#pull'));
  };
  await page.goto('/projects');
  await expect(count).toContainText('project');
  await page.waitForTimeout(1500);
  narrator.startHere();

  narrator.chapter('The list and the map');
  await speak('This video shows how to find a project. Open Find a project, at the top of the page.');
  await speak('You see a list of projects, and a map. A number on the map stands for several projects. Select it to zoom in.');
  await speak('The projects here are made up samples. Real records are copied from public sources, and may be wrong or out of date.');

  narrator.chapter('Search and filters');
  await speak('Type words from the project name, the agency, or the contract ID.', { wait: false });
  await ui.type(page.locator('#q'), 'road');
  await openList();
  await narrator.pause(1500);
  await page.locator('#q').fill('');
  await speak('To narrow the list, open Filters. You can choose a region, province, project type, contract status, and more.', { wait: false });
  await ui.click(page.locator('#toggle'));
  await ui.point(page.locator('#region'), { holdMs: 1200 });
  await page.locator('#region').selectOption('Sample Region IV-A');
  await expect(count).toContainText('1 project');
  await narrator.pause(2000);
  await ui.click(page.locator('#toggle'));
  await speak('Each filter you choose appears as a small button. Select it to remove that filter.', { wait: false });
  await ui.click(page.locator('#chips button').first());
  await expect(count).not.toContainText(/^1 project/);

  narrator.chapter('Near me');
  await speak('Near me sorts the list by distance. Your location is rounded to about one kilometer before it is sent.', { wait: false });
  await ui.click(page.locator('#near'));
  await narrator.pause(3000);

  narrator.chapter('The project page');
  await openList();
  const first = page.locator('#list a').filter({ hasText: 'flood control structure' }).first();
  await speak('Select a project to open its page.', { wait: false });
  await ui.click(first);
  await expect(page.locator('#back')).toBeVisible();
  await speak('Photo evidence shows the project status, the area around the recorded location, and the signed photos.');
  await ui.click(page.locator('#details summary').first());
  await speak('A project gets a status only from several phones, on two or more days. Today no project has one, because the phone check is not yet proven.');
  await ui.point(page.locator('#details .source').first(), { holdMs: 1500 });
  await speak('From the source record shows what the public record says, and where it came from.');
  await speak('Use Copy link to share this page.', { wait: false });
  await ui.point(page.getByRole('button', { name: 'Copy link' }), { holdMs: 2000 });

  narrator.chapter('Filipino and dark mode');
  await speak('You can read the website in Filipino.', { wait: false });
  await ui.click(page.locator('#lang'));
  await narrator.pause(3000);
  await ui.click(page.locator('#lang'));
  await speak('There is also a dark mode. In the next video, we will take a signed photo.', { wait: false });
  await ui.click(page.locator('#theme'));
  await narrator.pause(5000);
});

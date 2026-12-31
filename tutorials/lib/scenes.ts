/** Drawn sample photos, so that no video shows a real project, person or vehicle. */
import { chromium } from '@playwright/test';
import path from 'node:path';

const sky = '<rect width="1200" height="900" fill="#b9d7ea"/>';

const SCENES: Record<string, string> = {
  'river-wall': `${sky}<path d="M0 330 250 210 520 330 800 190 1200 320V900H0Z" fill="#6f8f5f"/>
    <path d="M0 430 1200 620V900H0Z" fill="#5b8a9a"/><path d="M0 330 1200 520V650L0 450Z" fill="#b8b4aa"/>
    <path d="M120 350v110M360 390v110M600 428v110M840 466v110M1080 505v110" stroke="#85817a" stroke-width="12"/>`,
  'road': `${sky}<rect y="380" width="1200" height="520" fill="#7d9a5c"/><path d="M540 380h120l420 520H120Z" fill="#8d8a86"/>
    <path d="M600 420v60M600 540v100M600 720v140" stroke="#f4f1e8" stroke-width="16"/>
    <circle cx="200" cy="330" r="110" fill="#4f7345"/><rect x="188" y="400" width="24" height="90" fill="#6b4f36"/>`,
  'hall': `${sky}<rect y="640" width="1200" height="260" fill="#a89878"/><rect x="210" y="300" width="780" height="360" fill="#e8dcc0"/>
    <path d="M170 310 600 130l430 180Z" fill="#9a4f3c"/><rect x="540" y="500" width="120" height="160" fill="#5c4634"/>
    <path d="M270 380h110v90H270zM420 380h110v90H420zM670 380h110v90H670zM820 380h110v90H820z" fill="#52708a"/>`,
  'site': `${sky}<rect y="600" width="1200" height="300" fill="#b08a5a"/><path d="M150 600V150h40v450ZM190 180h520v30H190Z" fill="#d9a520"/>
    <path d="M640 210v180" stroke="#333" stroke-width="6"/><rect x="600" y="390" width="80" height="60" fill="#777"/>
    <path d="M760 600l140-190 160 190Z" fill="#8a6b45"/>`,
  'not-submitted': `<rect width="1200" height="900" fill="#e9b97e"/><circle cx="930" cy="190" r="90" fill="#fbe7a8"/>
    <rect y="560" width="1200" height="340" fill="#46566b"/><path d="M0 520h1200v60H0z" fill="#3c3a39"/>
    <path d="M80 580q170-260 340 0 170-260 340 0 170-260 340 0" fill="none" stroke="#3c3a39" stroke-width="44"/>`,
};

export async function drawScenes(dir: string): Promise<void> {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1200, height: 900 } });
  for (const [name, shapes] of Object.entries(SCENES)) {
    await page.setContent(`<body style="margin:0"><svg width="1200" height="900" style="display:block">${shapes}
      <rect x="30" y="820" width="520" height="55" rx="8" fill="#000a"/>
      <text x="50" y="858" font="28px sans-serif" font-size="30" font-family="sans-serif" fill="#fff">SAMPLE ILLUSTRATION, NOT A PHOTO</text></svg>`);
    await page.screenshot({ path: path.join(dir, `${name}.jpg`), type: 'jpeg', quality: 90 });
  }
  await browser.close();
}

/** Full-screen cards shown over the live page, and the "Sample data" label. */
import type { Page } from '@playwright/test';

const CSS = `
  #__slide { position: fixed; inset: 0; z-index: 2147483000; background: #f4f6f4; color: #13343b; opacity: 0;
    transition: opacity .5s ease; pointer-events: none; display: flex; flex-direction: column; justify-content: center;
    padding: 0 110px; font-family: system-ui, sans-serif; }
  #__slide h1 { font-size: 50px; margin: 0 0 30px; line-height: 1.15; }
  #__slide p, #__slide li { font-size: 27px; line-height: 1.45; margin: 0 0 16px; }
  #__slide ul, #__slide ol { padding-left: 34px; margin: 0; }
  #__slide small { font-size: 19px; color: #506669; margin-top: 30px; display: block; }
  html.__slide-on #__tutorial-cursor { opacity: 0; }`;

export async function slide(page: Page, html: string | null): Promise<void> {
  await page.evaluate(({ css, html }) => {
    if (!document.getElementById('__slide-css')) {
      document.head.appendChild(Object.assign(document.createElement('style'), { id: '__slide-css', textContent: css }));
    }
    let card = document.getElementById('__slide');
    if (!card) card = document.body.appendChild(Object.assign(document.createElement('div'), { id: '__slide' }));
    if (html !== null) card.innerHTML = html;
    void card.offsetWidth; // so that a new card fades in
    document.documentElement.classList.toggle('__slide-on', html !== null);
    card.style.opacity = html === null ? '0' : '1';
  }, { css: CSS, html });
  await page.waitForTimeout(600);
}

/** Keeps the "Sample data only" label on every page. Serialized into the browser, so self-contained. */
export function installSampleLabel(): void {
  if (window.top !== window) return;
  const label = Object.assign(document.createElement('div'), { id: '__sample', textContent: 'Sample data only' });
  label.style.cssText = 'position:fixed;top:16px;left:50%;transform:translateX(-50%);z-index:2147483001;'
    + 'padding:5px 14px;border-radius:6px;background:#13343b;color:#fff;font:600 14px system-ui,sans-serif;pointer-events:none';
  setInterval(() => { if (!label.isConnected) document.documentElement?.appendChild(label); }, 200);
}

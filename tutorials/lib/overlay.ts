/**
 * Injected into every page (context.addInitScript). Playwright videos do not show the mouse,
 * so this draws a cursor dot with click feedback, plus a highlight box the `ui.point()` helper
 * uses to call out a control. Everything is pointer-events:none, so it never intercepts clicks.
 *
 * This function is serialized into the browser, so it must stay self-contained.
 */
export interface TutorialOverlayApi {
  highlight(rect: { x: number; y: number; width: number; height: number }, ms: number, dim: boolean): void;
  /** Shows a keyboard-shortcut badge (e.g. "Ctrl + K") at the bottom of the screen. */
  showKeys(label: string, ms: number): void;
}

export function installTutorialOverlay(): void {
  if (window.top !== window) return;
  const host = window as unknown as { __tutorial?: TutorialOverlayApi };
  if (host.__tutorial) return;

  const ACCENT = '255, 61, 0';
  const POSITION_KEY = '__tutorial_cursor';

  const style = document.createElement('style');
  style.textContent = `
    #__tutorial-cursor {
      position: fixed; left: 0; top: 0; width: 24px; height: 24px; margin: -12px 0 0 -12px;
      border-radius: 50%; background: rgba(${ACCENT}, .30); border: 2px solid rgba(${ACCENT}, .95);
      box-shadow: 0 0 0 2px rgba(255, 255, 255, .85);
      pointer-events: none; z-index: 2147483647; transition: transform .12s ease, background .12s ease;
    }
    #__tutorial-cursor.down { transform: scale(.65); background: rgba(${ACCENT}, .65); }
    #__tutorial-spot {
      position: fixed; pointer-events: none; z-index: 2147483646; border-radius: 8px;
      border: 3px solid rgb(${ACCENT}); opacity: 0; transition: opacity .25s ease;
    }
    #__tutorial-keys {
      position: fixed; left: 50%; bottom: 48px; transform: translateX(-50%);
      padding: 10px 22px; border-radius: 12px; background: rgba(20, 20, 28, .88); color: #fff;
      font: 600 26px/1.2 system-ui, sans-serif; letter-spacing: .02em;
      pointer-events: none; z-index: 2147483647; opacity: 0; transition: opacity .2s ease;
    }`;

  const cursor = document.createElement('div');
  cursor.id = '__tutorial-cursor';
  const spot = document.createElement('div');
  spot.id = '__tutorial-spot';
  const keys = document.createElement('div');
  keys.id = '__tutorial-keys';

  const place = (x: number, y: number) => {
    cursor.style.left = `${x}px`;
    cursor.style.top = `${y}px`;
  };

  // Survive full page loads: the cursor reappears where the mouse was, not at 0,0.
  try {
    const saved = JSON.parse(sessionStorage.getItem(POSITION_KEY) ?? 'null') as { x: number; y: number } | null;
    if (saved) place(saved.x, saved.y);
    else place(-100, -100);
  } catch {
    place(-100, -100);
  }

  // Keep the overlay attached if the page rebuilds itself.
  const ensureAttached = () => {
    const root = document.documentElement;
    if (!root) return;
    for (const el of [style, spot, keys, cursor]) if (!el.isConnected) root.appendChild(el);
  };
  ensureAttached();
  document.addEventListener('DOMContentLoaded', ensureAttached);
  setInterval(ensureAttached, 250);

  window.addEventListener('mousemove', e => {
    place(e.clientX, e.clientY);
    try { sessionStorage.setItem(POSITION_KEY, JSON.stringify({ x: e.clientX, y: e.clientY })); } catch { /* storage blocked */ }
  }, { capture: true, passive: true });
  window.addEventListener('mousedown', () => cursor.classList.add('down'), true);
  window.addEventListener('mouseup', () => cursor.classList.remove('down'), true);

  let hideTimer: number | undefined;
  let keysTimer: number | undefined;
  host.__tutorial = {
    showKeys(label, ms) {
      ensureAttached();
      keys.textContent = label;
      keys.style.opacity = '1';
      window.clearTimeout(keysTimer);
      keysTimer = window.setTimeout(() => { keys.style.opacity = '0'; }, ms);
    },
    highlight(rect, ms, dim) {
      ensureAttached();
      const pad = 6;
      spot.style.left = `${rect.x - pad}px`;
      spot.style.top = `${rect.y - pad}px`;
      spot.style.width = `${rect.width + pad * 2}px`;
      spot.style.height = `${rect.height + pad * 2}px`;
      spot.style.boxShadow = dim ? '0 0 0 100vmax rgba(0, 0, 0, .35)' : 'none';
      spot.style.opacity = '1';
      window.clearTimeout(hideTimer);
      hideTimer = window.setTimeout(() => { spot.style.opacity = '0'; }, ms);
    },
  };
}

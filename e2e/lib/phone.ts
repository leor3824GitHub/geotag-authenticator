import { execFile } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { promisify } from 'node:util';
import { dataDir, PORT, root } from './server.ts';

/** The test copy. The real app has no ".uitest", and is never touched. */
export const APP = 'io.github.geotagauthenticator.geotag_capture.uitest';

type Label = string | RegExp;

export interface Control {
  /** What a screen reader says; Flutter joins the lines of one control with line breaks. */
  label: string;
  className: string;
  checked: boolean;
  enabled: boolean;
  x: number;
  y: number;
  width: number;
  height: number;
}

function adbPath(): string {
  if (process.env.ADB_PATH) return process.env.ADB_PATH;
  const properties = path.join(root, 'mobile', 'android', 'local.properties');
  const sdk = existsSync(properties)
    ? /^sdk\.dir=(.+)$/m.exec(readFileSync(properties, 'utf8'))?.[1].trim().replace(/\\\\/g, '/').replace(/\\:/g, ':')
    : undefined;
  return sdk ? path.join(sdk, 'platform-tools', 'adb') : 'adb';
}

const decode = (value: string) =>
  value
    .replace(/&#(\d+);/g, (_, code) => String.fromCodePoint(Number(code)))
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');

/** One Android phone over USB, driven with adb and read through its accessibility tree. */
export class Phone {
  private moving: NodeJS.Timeout | undefined;
  private saved = ''; // the name of a photo that may still be in the phone's shared storage
  private readonly serial: string;

  private constructor(serial: string) {
    this.serial = serial;
  }

  /** ANDROID_SERIAL picks a phone when several are connected. */
  static async connect(): Promise<Phone> {
    const { stdout } = await promisify(execFile)(adbPath(), ['devices']);
    const ready = [...stdout.matchAll(/^(\S+)\tdevice\r?$/gm)].map((m) => m[1]);
    const wanted = process.env.ANDROID_SERIAL;
    if (wanted ? !ready.includes(wanted) : ready.length !== 1) {
      throw new Error(`Connect one phone with USB debugging, or set ANDROID_SERIAL. Ready: ${ready.join(', ') || 'none'}.`);
    }
    return new Phone(wanted ?? ready[0]);
  }

  async adb(...args: string[]): Promise<string> {
    const { stdout } = await promisify(execFile)(adbPath(), ['-s', this.serial, ...args], {
      maxBuffer: 32 << 20, timeout: 120_000, windowsHide: true,
    });
    return stdout;
  }

  shell(command: string): Promise<string> {
    return this.adb('shell', command);
  }

  async install(): Promise<void> {
    const apk = path.join(dataDir, 'app.apk');
    if (!existsSync(apk)) throw new Error('Build the test app first: npm run build:android');
    await this.adb('install', '-r', apk);
    await this.adb('reverse', `tcp:${PORT}`, `tcp:${PORT}`);
  }

  /** Opens the test app as if newly installed. */
  async open(...permissions: string[]): Promise<void> {
    await this.shell('input keyevent KEYCODE_WAKEUP');
    if (/isKeyguardShowing=true/.test(await this.shell('dumpsys window'))) throw new Error('Unlock the phone first.');
    await this.shell(`pm clear ${APP}`);
    for (const permission of permissions) await this.shell(`pm grant ${APP} android.permission.${permission}`);
    await this.shell(`monkey -p ${APP} -c android.intent.category.LAUNCHER 1`);
  }

  // Reading the screen

  async controls(): Promise<Control[]> {
    for (let attempt = 1; ; attempt++) {
      // Fails while something on the screen keeps moving.
      const xml = await this.adb('exec-out', 'uiautomator', 'dump', '/dev/tty').catch(String);
      if (xml.includes('<hierarchy')) {
        return [...xml.matchAll(/<node\s[^>]*>/g)].flatMap(([node]) => {
          const attr = (name: string) => decode(new RegExp(`\\s${name}="([^"]*)"`).exec(node)?.[1] ?? '');
          const [x1, y1, x2, y2] = [...attr('bounds').matchAll(/-?\d+/g)].map(Number);
          // Android's own dialogs may be on top, but nothing from other apps should be read.
          if (attr('package') !== APP || x2 <= x1 || y2 <= y1) return [];
          const label = [attr('content-desc'), attr('text'), attr('hint')].filter(Boolean).join('\n');
          return [{
            label, className: attr('class'), checked: attr('checked') === 'true', enabled: attr('enabled') === 'true',
            x: (x1 + x2) / 2, y: (y1 + y2) / 2, width: x2 - x1, height: y2 - y1,
          }];
        });
      }
      if (attempt === 4) throw new Error(`The screen could not be read: ${xml.slice(0, 200)}`);
      await sleep(400);
    }
  }

  /** Waits for a control. A string must be one whole line of its label. */
  async see(label: Label, { timeout = 20_000, className = '' } = {}): Promise<Control> {
    const end = Date.now() + timeout;
    for (;;) {
      const controls = await this.controls();
      const found = controls.find(
        (c) =>
          c.className.endsWith(className) &&
          (typeof label === 'string' ? c.label.split('\n').includes(label) : label.test(c.label)),
      );
      if (found) return found;
      if (Date.now() > end) {
        throw new Error(`Not on the screen: ${label}\nThe screen shows:\n${controls.map((c) => c.label).filter(Boolean).join('\n---\n')}`);
      }
      await sleep(250);
    }
  }

  /** The name and content of the photo last handed to the share sheet. Only debug builds allow this. */
  async sharedPhoto(): Promise<{ name: string; bytes: Buffer }> {
    const name = (await this.shell(`run-as ${APP} ls cache/share_plus`)).trim();
    const text = await this.shell(`run-as ${APP} base64 cache/share_plus/${name}`);
    return { name, bytes: Buffer.from(text, 'base64') };
  }

  /** Waits until Android's share sheet is in front. */
  async seeShareSheet(): Promise<void> {
    const end = Date.now() + 15_000;
    while (!/topResumedActivity=.*Chooser/i.test(await this.shell('dumpsys activity activities'))) {
      if (Date.now() > end) throw new Error('The share sheet did not open.');
      await sleep(250);
    }
  }

  /** Presses Save on Android's own screen, and takes the saved file away again. Uses only the button found there. */
  async saveInSystemScreen(name: string): Promise<Buffer> {
    const end = Date.now() + 30_000;
    try {
      return await this.pressSave(name, end);
    } finally {
      await this.removeSaved().catch(() => {}); // restore() tries again
    }
  }

  private async findSaved(name: string): Promise<string> {
    const found = (await this.shell(`find /sdcard/ -name '${name}' 2>/dev/null; true`)).trim();
    return found.includes('\n') ? '' : found; // several files: not surely ours
  }

  private async removeSaved(): Promise<void> {
    if (!this.saved) return;
    const file = await this.findSaved(this.saved);
    if (!file) return; // it may still appear, so restore() looks again
    await this.shell(`rm '${file}'`);
    this.saved = '';
  }

  private async pressSave(name: string, end: number): Promise<Buffer> {
    let size = '';
    for (let pressed = false; ; ) {
      const xml = pressed ? '' : await this.adb('exec-out', 'uiautomator', 'dump', '/dev/tty').catch(String);
      const button = /<node\s[^>]*text="save"[^>]*documentsui[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/i.exec(xml);
      if (button) {
        const [x1, y1, x2, y2] = button.slice(1).map(Number);
        this.saved = name;
        await this.shell(`input tap ${(x1 + x2) >> 1} ${(y1 + y2) >> 1}`);
        pressed = true;
      }
      const file = pressed ? await this.findSaved(name) : '';
      if (file) {
        const now = (await this.shell(`stat -c %s '${file}'`)).trim();
        if (now !== '0' && now === size) return Buffer.from(await this.shell(`base64 '${file}'`), 'base64');
        size = now; // read it once it stops growing
      }
      if (Date.now() > end) throw new Error(pressed ? 'The photo was not saved.' : 'The save screen did not open.');
      await sleep(500);
    }
  }

  // Acting

  async tap(label: Label, options?: { timeout?: number; className?: string }): Promise<void> {
    let control = await this.see(label, options);
    // Sheets and pages slide in, so wait until it rests.
    for (let i = 0; i < 5; i++) {
      const again = await this.see(label, options);
      const still = again.x === control.x && again.y === control.y;
      control = again;
      if (still) break;
    }
    await this.shell(`input tap ${Math.round(control.x)} ${Math.round(control.y)}`);
  }

  async type(text: string): Promise<void> {
    if (!/^[\w -]+$/.test(text)) throw new Error('Only plain text can be typed.');
    await this.shell(`input text '${text.replaceAll(' ', '%s')}'`);
  }

  async back(): Promise<void> {
    await this.shell('input keyevent KEYCODE_BACK');
  }

  // A pretend place, so that the tests neither need GPS indoors nor use where the phone really is

  async stayAt(latitude: number, longitude: number): Promise<void> {
    await this.shell('appops set com.android.shell android:mock_location allow');
    for (const provider of ['gps', 'network', 'fused']) {
      await this.shell(`cmd location providers add-test-provider ${provider}`);
      await this.shell(`cmd location providers set-test-provider-enabled ${provider} true`);
    }
    const send = () =>
      this.shell(
        ['gps', 'network', 'fused']
          .map((p) => `cmd location providers set-test-provider-location ${p} --location ${latitude},${longitude} --accuracy 5`)
          .join('; '),
      );
    await send();
    this.moving = setInterval(() => void send().catch(() => {}), 2000); // the camera refuses an old position
  }

  /** Gives the phone its own location back, and removes the test app. Safe to repeat. */
  async restore(): Promise<void> {
    clearInterval(this.moving);
    await sleep(500);
    const steps = [
      () => this.removeSaved(),
      ...['gps', 'network', 'fused'].map((p) => () => this.shell(`cmd location providers remove-test-provider ${p}`)),
      () => this.shell('appops set com.android.shell android:mock_location default'),
      () => this.adb('reverse', '--remove', `tcp:${PORT}`),
      () => this.adb('uninstall', APP),
    ];
    for (const step of steps) await step().catch(() => {}); // already undone
  }
}

/**
 * Narrated video fixtures, adapted from AMIS102's tutorials/lib/tutorial.ts. speak() voices a line with
 * edge-tts and stamps it on the video timeline; the teardown merges the voice into
 * output/<script>.mp4 and writes .srt captions and a chapter list beside it.
 *
 * edge-tts sends the narration text to Microsoft, so never put anything private in a line.
 */
import { test as base, expect, type Locator, type Page } from '@playwright/test';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { chapterProblems, mergeNarration, synthesize, toChapters, toSrt, type Chapter, type Cue } from './narration';
import { installTutorialOverlay, type TutorialOverlayApi } from './overlay';
import { installSampleLabel } from './slides';

const ROOT = path.resolve(__dirname, '..');
const VOICE = {
  name: process.env.NARRATOR_VOICE || 'en-US-AndrewMultilingualNeural',
  rate: process.env.NARRATOR_RATE || '+0%',
  pitch: process.env.NARRATOR_PITCH || '+0Hz',
};

/** Words the voice says wrong. Only the audio changes; captions keep the written word. */
const spoken = (line: string) =>
  line.replace(/\bCOA\b/g, 'Cowa').replace(/\b(DPWH|DBM)\b/g, word => word.split('').join(' '));

export type TutorialMode = 'record' | 'dry-run';
export interface TutorialOptions { tutorialMode: TutorialMode }

export interface Narrator {
  speak(line: string, options?: { wait?: boolean }): Promise<void>;
  chapter(title: string): void;
  pause(ms?: number): Promise<void>;
  /** The video starts here: page loading before it is cut. */
  startHere(): void;
}

export interface Ui {
  point(target: Locator, options?: { dim?: boolean; holdMs?: number }): Promise<void>;
  click(target: Locator): Promise<void>;
  type(target: Locator, text: string): Promise<void>;
  /** Glide to a drop zone, then give the file input the file, as a drop would. */
  drop(zone: Locator, input: Locator, file: string): Promise<void>;
}

class Session implements Narrator, Ui {
  readonly cues: Cue[] = [];
  readonly chapters: Chapter[] = [];
  trimMs = 0;
  private busyUntilMs = 0;
  private mouse = { x: 640, y: 360 };
  private readonly startedAt = Date.now();

  constructor(private readonly page: Page, private readonly recording: boolean) {}

  elapsedMs(): number {
    return Date.now() - this.startedAt - this.trimMs;
  }

  get talkingUntilMs(): number {
    return this.busyUntilMs;
  }

  speak = async (line: string, { wait = true } = {}) => {
    const clip = await synthesize(spoken(line), VOICE, path.join(ROOT, '.tts-cache'), { refreshTimings: !this.recording });
    if (!this.recording) {
      console.log(`  [say ${(clip.durationMs / 1000).toFixed(1)}s] ${line}`);
      return;
    }
    await sleep(Math.max(0, this.busyUntilMs - this.elapsedMs()));
    const atMs = this.elapsedMs();
    this.cues.push({ ...clip, atMs, text: line });
    this.busyUntilMs = atMs + clip.durationMs + 400;
    if (wait) await sleep(clip.durationMs + 400);
  };

  chapter = (title: string) => {
    this.chapters.push({ atMs: this.elapsedMs(), title });
  };

  pause = async (ms = 800) => {
    if (this.recording) await sleep(ms);
  };

  startHere = () => {
    this.trimMs = Date.now() - this.startedAt;
  };

  private async glideTo(target: Locator): Promise<void> {
    await expect(target).toBeVisible();
    await target.scrollIntoViewIfNeeded();
    const box = await target.boundingBox();
    if (!box) return;
    const to = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
    const steps = this.recording ? 30 : 1;
    for (let i = 1; i <= steps; i++) {
      const ease = (1 - Math.cos((Math.PI * i) / steps)) / 2;
      await this.page.mouse.move(this.mouse.x + (to.x - this.mouse.x) * ease, this.mouse.y + (to.y - this.mouse.y) * ease);
      await this.pause(16);
    }
    this.mouse = to;
  }

  point = async (target: Locator, { dim = false, holdMs = 1500 } = {}) => {
    await this.glideTo(target);
    const rect = await target.boundingBox();
    if (rect) {
      await this.page.evaluate(
        ({ rect, holdMs, dim }) =>
          (window as unknown as { __tutorial?: TutorialOverlayApi }).__tutorial?.highlight(rect, holdMs, dim),
        { rect, holdMs, dim },
      );
    }
    await this.pause(holdMs);
  };

  click = async (target: Locator) => {
    await this.glideTo(target);
    await this.pause(200);
    await target.click();
  };

  type = async (target: Locator, text: string) => {
    await this.click(target);
    await target.pressSequentially(text, { delay: this.recording ? 90 : 0 });
  };

  drop = async (zone: Locator, input: Locator, file: string) => {
    await this.point(zone, { holdMs: 900 });
    await input.setInputFiles(file);
  };
}

interface Fixtures {
  _session: Session;
  narrator: Narrator;
  speak: Narrator['speak'];
  ui: Ui;
}

export const test = base.extend<Fixtures & TutorialOptions>({
  tutorialMode: ['dry-run', { option: true }],

  _session: async ({ context, page, tutorialMode }, use, info) => {
    const recording = tutorialMode === 'record';
    await context.addInitScript(installTutorialOverlay);
    await context.addInitScript(installSampleLabel);
    const session = new Session(page, recording);
    await use(session);
    if (!recording) return;

    await sleep(Math.max(0, session.talkingUntilMs - session.elapsedMs()));
    const recordedMs = session.elapsedMs();
    const video = page.video();
    await page.close();
    if (!video || info.status !== info.expectedStatus) return;

    const base = path.join(ROOT, 'output', path.basename(info.file, '.tutorial.ts'));
    await mkdir(path.dirname(base), { recursive: true });
    await mergeNarration({
      video: await video.path(), cues: session.cues, out: `${base}.mp4`, offsetMs: 0,
      size: { width: 1920, height: 1080 }, fps: 30, trimStartMs: session.trimMs, recordedMs, tailMs: 1500,
    });
    await writeFile(`${base}.srt`, toSrt(session.cues, 0), 'utf8');
    await writeFile(`${base}.chapters.txt`, toChapters(session.chapters, 0), 'utf8');
    for (const problem of chapterProblems(session.chapters, recordedMs)) console.warn(`  Chapters: ${problem}.`);
    console.log(`  Video: ${base}.mp4 (${Math.round(recordedMs / 1000)} s)`);
  },

  narrator: async ({ _session }, use) => use(_session),
  speak: async ({ _session }, use) => use(_session.speak),
  ui: async ({ _session }, use) => use(_session),
});

export { expect };

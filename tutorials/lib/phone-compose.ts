/** Lays the phone's screen on a 16:9 page with the title and chapters, and adds the voice. */
import { chromium } from '@playwright/test';
import { mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { exec, narrationAudio, toChapters, toSrt, videoEncoderArgs, type Chapter, type Cue } from './narration';

export async function compose(options: {
  screen: string; base: string; title: string; chapters: Chapter[]; cues: Cue[]; lengthMs: number;
}): Promise<void> {
  const { screen, base, title, chapters, cues, lengthMs } = options;
  await mkdir(path.dirname(base), { recursive: true });

  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1920, height: 1080 } });
  const cards: string[] = [];
  for (let current = 0; current < chapters.length; current++) {
    await page.setContent(`<body style="margin:0;height:1080px;background:#f4f6f4;color:#13343b;font-family:system-ui,sans-serif">
      <div style="position:absolute;left:760px;top:170px;width:1040px">
        <span style="background:#13343b;color:#fff;border-radius:8px;padding:8px 18px;font:600 24px system-ui">Sample data only</span>
        <h1 style="font-size:64px;margin:36px 0 50px">${title}</h1>
        ${chapters.map((c, i) => `<p style="font-size:36px;margin:0 0 26px;${i === current ? 'font-weight:700' : 'opacity:.4'}">${i + 1}. ${c.title}</p>`).join('')}
        <p style="font-size:24px;opacity:.7;margin-top:60px">GeoTag Authenticator. Not an official government portal.</p>
      </div></body>`);
    cards.push(`${base}.card${current}.png`);
    await page.screenshot({ path: cards[current] });
  }
  await browser.close();

  const totalMs = Math.max(lengthMs, ...cues.map(cue => cue.atMs + cue.durationMs)) + 1500;
  const inputs = ['-i', screen, ...cards.flatMap(card => ['-i', card])];
  // Each card covers the one before it from its chapter's start; the phone goes on top.
  const graph = [`[0:v]fps=30,scale=-2:1000:flags=lanczos,tpad=stop_mode=clone:stop=-1[phone]`];
  let last = '1:v';
  for (let i = 1; i < cards.length; i++) {
    graph.push(`[${last}][${i + 1}:v]overlay=enable='gte(t,${(chapters[i].atMs / 1000).toFixed(3)})'[c${i}]`);
    last = `c${i}`;
  }
  graph.push(`[${last}]fps=30[bg]`, `[bg][phone]overlay=x=150+(520-w)/2:y=40,format=yuv420p[v]`);
  const audio = narrationAudio(cues, 0, 1 + cards.length);
  await exec('ffmpeg', [
    '-y', '-hide_banner', '-loglevel', 'error', ...inputs, ...audio.inputs,
    '-filter_complex', [...graph, ...audio.graph].join(';'), '-map', '[v]', '-map', '[a]',
    ...(await videoEncoderArgs()), '-c:a', 'aac', '-b:a', '192k',
    '-t', (totalMs / 1000).toFixed(3), '-movflags', '+faststart', `${base}.mp4`,
  ]);
  await writeFile(`${base}.srt`, toSrt(cues, 0), 'utf8');
  await writeFile(`${base}.chapters.txt`, toChapters(chapters, 0), 'utf8');
}

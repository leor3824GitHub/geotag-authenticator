/** Lays the phone's screen on a 16:9 page with the title and chapters, and adds the voice. */
import { chromium } from '@playwright/test';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { exec, narrationAudio, toChapters, toSrt, videoEncoderArgs, type Chapter, type Cue } from './narration';

/**
 * Reading the phone's screen takes seconds, so only the moments that are narrated, or show a tap, are kept.
 * Returns the kept spans, and where a time of the recording falls after the cuts.
 */
function cut(cues: Cue[], taps: number[], lengthMs: number) {
  const wanted = [
    ...cues.map(cue => [cue.atMs - 200, cue.atMs + cue.durationMs + 500]),
    ...taps.map(at => [at - 600, at + 2500]),
    [lengthMs - 1500, lengthMs],
  ].sort((a, b) => a[0] - b[0]);
  const spans: [number, number][] = [];
  for (const [from, to] of wanted) {
    const last = spans.at(-1);
    if (last && from <= last[1]) last[1] = Math.max(last[1], to);
    else spans.push([Math.max(0, from), to]);
  }
  const after = (ms: number) =>
    spans.reduce((sum, [from, to]) => sum + Math.max(0, Math.min(ms, to) - from), 0);
  return { spans, after };
}

export async function compose(options: {
  screen: string; base: string; title: string; chapters: Chapter[]; cues: Cue[]; taps: number[]; lengthMs: number;
}): Promise<void> {
  const { screen, base, title } = options;
  const { spans, after } = cut(options.cues, options.taps, options.lengthMs);
  const cues = options.cues.map(cue => ({ ...cue, atMs: after(cue.atMs) }));
  const chapters = options.chapters.map(chapter => ({ ...chapter, atMs: after(chapter.atMs) }));
  const lengthMs = after(options.lengthMs);
  const keep = spans.map(([from, to]) => `between(t,${(from / 1000).toFixed(3)},${(to / 1000).toFixed(3)})`).join('+');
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
  const inputs = ['-i', screen, ...cards.flatMap(card => ['-loop', '1', '-framerate', '30', '-i', card])];
  // Each card covers the one before it from its chapter's start; the phone goes on top.
  const graph = [`[0:v]fps=30,select='${keep}',setpts=N/30/TB,scale=-2:1000:flags=lanczos,tpad=stop_mode=clone:stop=-1[phone]`];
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
  for (const card of cards) await rm(card);
  await writeFile(`${base}.srt`, toSrt(cues, 0), 'utf8');
  await writeFile(`${base}.chapters.txt`, toChapters(chapters, 0), 'utf8');
}

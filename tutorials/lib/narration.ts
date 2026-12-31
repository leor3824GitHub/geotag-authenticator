/**
 * Narration engine: edge-tts clip synthesis (cached), duration probing, and the ffmpeg
 * merge that lays every clip onto the recorded video at the moment it was spoken.
 *
 * External tools (override the paths with env vars when they are not on PATH):
 *   edge-tts  EDGE_TTS_PATH   pip install edge-tts
 *   ffmpeg    FFMPEG_PATH     winget install Gyan.FFmpeg
 *   ffprobe   FFPROBE_PATH    (ships with ffmpeg)
 */
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { mkdir, readFile, rename, rm } from 'node:fs/promises';
import path from 'node:path';

export interface Voice {
  /** edge-tts voice, e.g. en-US-AndrewMultilingualNeural, en-PH-RosaNeural, fil-PH-AngeloNeural. */
  name: string;
  /** Speaking rate, e.g. "+0%", "-10%", "+8%". */
  rate: string;
  /** Pitch, e.g. "+0Hz", "-2Hz". */
  pitch: string;
}

export interface Clip {
  file: string;
  durationMs: number;
  /** The text the voice was given (after pronunciation rewrites). */
  spokenText?: string;
  /** When each sentence starts and ends in the clip, from edge-tts. Captions are timed from these. */
  sentences?: TimedSpan[];
  /** True when the clip had to be generated (it was not in the cache). */
  generated?: boolean;
}

/** A span of the spoken text, by character offset, and when the voice says it. */
export interface TimedSpan {
  fromChar: number;
  toChar: number;
  fromMs: number;
  toMs: number;
}

export interface SynthesizeOptions {
  /** Generate the clip again when it is cached without sentence timings (dry-run does this). */
  refreshTimings?: boolean;
}

/** A narration clip placed on the video timeline. */
export interface Cue extends Clip {
  /** Milliseconds from the start of the video recording. */
  atMs: number;
  text: string;
}

export interface Chapter {
  atMs: number;
  title: string;
}

type Tool = 'edge-tts' | 'ffmpeg' | 'ffprobe';

const TOOL_ENV: Record<Tool, string> = {
  'edge-tts': 'EDGE_TTS_PATH',
  ffmpeg: 'FFMPEG_PATH',
  ffprobe: 'FFPROBE_PATH',
};

const INSTALL_HINT: Record<Tool, string> = {
  'edge-tts': 'Install it with "pip install edge-tts", or set EDGE_TTS_PATH.',
  ffmpeg: 'Install it with "winget install Gyan.FFmpeg" (then reopen the terminal), or set FFMPEG_PATH.',
  ffprobe: 'It ships with ffmpeg: "winget install Gyan.FFmpeg", or set FFPROBE_PATH.',
};

export function exec(tool: Tool, args: string[]): Promise<string> {
  const file = process.env[TOOL_ENV[tool]]?.trim() || tool;
  return new Promise((resolve, reject) => {
    execFile(file, args, { windowsHide: true, maxBuffer: 32 * 1024 * 1024 }, (error, stdout, stderr) => {
      if (!error) {
        resolve(stdout);
        return;
      }
      const notFound = (error as NodeJS.ErrnoException).code === 'ENOENT';
      reject(new Error(notFound
        ? `${tool} was not found ("${file}"). ${INSTALL_HINT[tool]}`
        : `${tool} failed: ${stderr?.trim() || error.message}`));
    });
  });
}

/**
 * Turns a line of narration into an mp3. Clips are cached by voice + text, so re-recording a
 * video only calls the TTS service for lines you changed (and the take has no TTS dead air).
 * Next to each mp3 sits edge-tts's sentence timing (.srt), which times the captions.
 */
export async function synthesize(text: string, voice: Voice, cacheDir: string, options: SynthesizeOptions = {}): Promise<Clip> {
  const key = createHash('sha256')
    .update(JSON.stringify([voice.name, voice.rate, voice.pitch, text]))
    .digest('hex')
    .slice(0, 24);
  const file = path.join(cacheDir, `${key}.mp3`);
  const timings = path.join(cacheDir, `${key}.srt`);

  const missing = !existsSync(file) || (options.refreshTimings === true && !existsSync(timings));
  if (missing) {
    await mkdir(cacheDir, { recursive: true });
    const partial = `${file}.${process.pid}.part`;
    const partialTimings = `${timings}.${process.pid}.part`;
    // "--opt=value" form so text or a negative rate starting with "-" is never read as a flag.
    const args = [
      `--voice=${voice.name}`,
      `--rate=${voice.rate}`,
      `--pitch=${voice.pitch}`,
      `--text=${text}`,
      `--write-media=${partial}`,
      `--write-subtitles=${partialTimings}`,
    ];
    // The free service throttles bursts ("closed the connection before sending any audio"), so back off patiently.
    await withRetry(() => exec('edge-tts', args), 10);
    await rename(partial, file);
    if (existsSync(partialTimings)) await rename(partialTimings, timings);
  }

  const sentences = existsSync(timings) ? locateSentences(text, await readFile(timings, 'utf8')) : undefined;
  return { file, durationMs: await probeDurationMs(file), spokenText: text, sentences, generated: missing };
}

/** Finds each edge-tts subtitle sentence in the spoken text, so its timing has a character position. */
function locateSentences(text: string, srt: string): TimedSpan[] | undefined {
  const spans: TimedSpan[] = [];
  let cursor = 0;
  for (const block of srt.replace(/\r/g, '').split(/\n\s*\n/)) {
    const lines = block.trim().split('\n');
    const time = lines.find(line => line.includes('-->'));
    if (!time) continue;
    const [from, to] = time.split('-->').map(part => parseSrtTime(part.trim()));
    const said = lines.slice(lines.indexOf(time) + 1).join(' ').trim();
    if (!said) continue;
    const at = text.indexOf(said, cursor);
    if (at < 0) return undefined; // the service rewrote the text: fall back to timing by length
    spans.push({ fromChar: at, toChar: at + said.length, fromMs: from, toMs: to });
    cursor = at + said.length;
  }
  return spans.length > 0 ? spans : undefined;
}

function parseSrtTime(value: string): number {
  const match = /(\d+):(\d+):(\d+)[,.](\d+)/.exec(value);
  if (!match) return 0;
  const [, h, m, s, ms] = match.map(Number);
  return ((h * 60 + m) * 60 + s) * 1000 + ms;
}

async function withRetry<T>(action: () => Promise<T>, attempts: number): Promise<T> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await action();
    } catch (error) {
      // A missing binary will not fix itself; a flaky network call to the TTS service might.
      if (attempt >= attempts || String(error).includes('was not found')) throw error;
      // 5, 10, 20, 40, then 60 s each: the service's rate limit can take several minutes to lift.
      await new Promise(resolve => setTimeout(resolve, Math.min(60_000, 5000 * 2 ** (attempt - 1))));
    }
  }
}

export async function probeDurationMs(file: string): Promise<number> {
  const out = await exec('ffprobe', [
    '-v', 'error',
    '-show_entries', 'format=duration',
    '-of', 'default=noprint_wrappers=1:nokey=1',
    file,
  ]);
  const seconds = Number.parseFloat(out.trim());
  if (!Number.isFinite(seconds)) throw new Error(`ffprobe could not read the duration of ${file}`);
  return Math.round(seconds * 1000);
}

/**
 * Timestamp of the last video frame. Playwright's .webm has no reliable duration header, so read the
 * frame timestamps themselves.
 */
export async function probeLastFrameMs(file: string): Promise<number> {
  const out = await exec('ffprobe', [
    '-v', 'error',
    '-select_streams', 'v:0',
    '-show_entries', 'packet=pts_time',
    '-of', 'csv=p=0',
    file,
  ]);
  const last = Math.max(...out.split('\n').map(line => Number.parseFloat(line)).filter(Number.isFinite));
  if (!Number.isFinite(last)) throw new Error(`ffprobe found no video frames in ${file}`);
  return Math.round(last * 1000);
}

export interface MergeOptions {
  /** Playwright's raw recording (.webm). */
  video: string;
  cues: Cue[];
  /** Final .mp4 path. */
  out: string;
  /** Added to every cue; nudge it if the voice leads (+) or lags (-) the picture. */
  offsetMs: number;
  /** Upscale target; YouTube streams 1080p uploads at a much higher bitrate than 720p. */
  size?: { width: number; height: number };
  fps: number;
  /** Cut this much off the start of the recording (sign-in/loading). Cue times are already relative to the cut. */
  trimStartMs: number;
  /** Wall-clock length of the kept part (Playwright's .webm has no reliable duration header). */
  recordedMs: number;
  /** Hold the last frame this long after the recording or the last word, whichever ends later. */
  tailMs: number;
}

// NVIDIA hardware encoder. -b:v 0 lets -cq alone set the quality (otherwise it caps at 2 Mbps).
const NVENC_ARGS = ['-c:v', 'h264_nvenc', '-preset', 'p5', '-rc', 'vbr', '-cq', '19', '-b:v', '0'];
const X264_ARGS = ['-c:v', 'libx264', '-preset', 'medium', '-crf', '18'];

let encoderProbe: Promise<string[]> | undefined;

/**
 * NVENC where it works, otherwise the CPU encoder. ffmpeg lists h264_nvenc even on machines
 * with no usable NVIDIA card, so the only reliable check is a tiny trial encode.
 */
export function videoEncoderArgs(): Promise<string[]> {
  encoderProbe ??= exec('ffmpeg', [
    '-hide_banner', '-loglevel', 'error',
    '-f', 'lavfi', '-i', 'color=size=256x256:duration=0.1',
    ...NVENC_ARGS, '-f', 'null', '-',
  ]).then(() => NVENC_ARGS, () => X264_ARGS);
  return encoderProbe;
}

/**
 * The narration as one audio stream: each clip delayed to its timestamp and mixed over an endless
 * silent bed (so the audio never runs out before the picture). `firstInput` is the ffmpeg input index
 * the clips start at; the graph ends in the label [a].
 */
export function narrationAudio(cues: Cue[], offsetMs: number, firstInput: number): { inputs: string[]; graph: string[] } {
  const inputs: string[] = [];
  for (const cue of cues) inputs.push('-i', cue.file);
  // Silent bed: gives amix at least one input and keeps the audio running to the end.
  inputs.push('-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo');
  const silenceInput = firstInput + cues.length;

  const graph: string[] = [];
  cues.forEach((cue, i) => {
    const delayMs = Math.max(0, Math.round(cue.atMs + offsetMs));
    graph.push(`[${firstInput + i}:a]aformat=sample_rates=48000:channel_layouts=stereo,adelay=${delayMs}:all=1[n${i}]`);
  });
  const mixInputs = cues.map((_, i) => `[n${i}]`).join('') + `[${silenceInput}:a]`;
  graph.push(`${mixInputs}amix=inputs=${cues.length + 1}:duration=longest:dropout_transition=0:normalize=0[a]`);
  return { inputs, graph };
}

/**
 * One ffmpeg pass: each clip is delayed to its timestamp, all clips are mixed over a silent
 * bed, and the video is re-encoded to a YouTube-friendly H.264/AAC mp4 (constant frame rate,
 * yuv420p, faststart).
 */
export async function mergeNarration(options: MergeOptions): Promise<void> {
  const { video, cues, out, offsetMs, size, fps, trimStartMs, recordedMs, tailMs } = options;

  const lastWordMs = Math.max(0, ...cues.map(cue => cue.atMs + offsetMs + cue.durationMs));
  const totalSeconds = ((Math.max(recordedMs, lastWordMs) + tailMs) / 1000).toFixed(3);

  const args = ['-y', '-hide_banner', '-loglevel', 'error'];
  // Input-side seek: frame-accurate here because the video is re-encoded anyway.
  if (trimStartMs > 0) args.push('-ss', (trimStartMs / 1000).toFixed(3));
  args.push('-i', video);
  const audio = narrationAudio(cues, offsetMs, 1);
  args.push(...audio.inputs);

  // Video and audio are both open-ended here (last frame cloned forever, endless silent bed);
  // the output-side -t below is the single, reliable end point. (-shortest does not stop a
  // filter_complex fed by an infinite lavfi source.)
  const videoFilters = [`fps=${fps}`];
  if (size) videoFilters.push(`scale=${size.width}:${size.height}:flags=lanczos`);
  videoFilters.push('tpad=stop_mode=clone:stop=-1', 'format=yuv420p');

  const graph = [`[0:v]${videoFilters.join(',')}[v]`, ...audio.graph];

  args.push(
    '-filter_complex', graph.join(';'),
    '-map', '[v]', '-map', '[a]',
    ...(await videoEncoderArgs()),
    '-c:a', 'aac', '-b:a', '192k',
    '-t', totalSeconds,
    '-movflags', '+faststart',
    out,
  );

  await mkdir(path.dirname(out), { recursive: true });
  await rm(out, { force: true });
  await exec('ffmpeg', args);
}

/**
 * YouTube-ready captions: one per sentence, long sentences split into balanced ≤84-char pieces.
 * Each piece is timed from edge-tts's sentence timings (by length within a sentence); clips cached
 * before timings were kept fall back to timing by length across the whole line.
 */
export function toSrt(cues: Cue[], offsetMs: number): string {
  const blocks: string[] = [];
  for (const cue of cues) {
    const start = cue.atMs + offsetMs;
    const timeAt = clockFor(cue);
    for (const piece of splitCaption(cue.text)) {
      const fromMs = timeAt(piece.fromChar);
      const toMs = Math.max(fromMs + 400, timeAt(piece.toChar));
      blocks.push(`${blocks.length + 1}\n${srtTime(start + fromMs)} --> ${srtTime(start + toMs)}\n${piece.text}\n`);
    }
  }
  return blocks.join('\n');
}

const MAX_CAPTION_CHARS = 84;

/** Maps a character position in the written line to when the voice reaches it. */
function clockFor(cue: Cue): (char: number) => number {
  const length = cue.text.length || 1;
  const spoken = cue.spokenText?.length || length;
  // Pronunciation rewrites ("AMIS" → "Ahmis") change the length slightly; scale written → spoken.
  const toSpoken = (char: number) => (char * spoken) / length;
  const points: [number, number][] = [[0, 0]];
  for (const span of cue.sentences ?? []) points.push([span.fromChar, span.fromMs], [span.toChar, span.toMs]);
  if (!cue.sentences) points.push([spoken, cue.durationMs]);
  points.sort((a, b) => a[0] - b[0]);

  return char => {
    const at = toSpoken(char);
    for (let i = 1; i < points.length; i++) {
      const [c0, t0] = points[i - 1];
      const [c1, t1] = points[i];
      if (at <= c1) return Math.round(c1 === c0 ? t1 : t0 + ((t1 - t0) * (at - c0)) / (c1 - c0));
    }
    return points[points.length - 1][1];
  };
}

/** Splits at sentence ends, then splits any sentence over the limit into equal-length pieces. */
function splitCaption(text: string): { text: string; fromChar: number; toChar: number }[] {
  const words = [...text.matchAll(/\S+/g)].map(m => ({ word: m[0], at: m.index ?? 0 }));
  const sentences: (typeof words)[] = [];
  let current: typeof words = [];
  for (const word of words) {
    current.push(word);
    if (/[.!?]$/.test(word.word)) {
      sentences.push(current);
      current = [];
    }
  }
  if (current.length > 0) sentences.push(current);

  const pieces: { text: string; fromChar: number; toChar: number }[] = [];
  for (const sentence of sentences) {
    const first = sentence[0];
    const last = sentence[sentence.length - 1];
    const sentenceLength = last.at + last.word.length - first.at;
    const parts = Math.ceil(sentenceLength / MAX_CAPTION_CHARS);
    const target = sentenceLength / parts;
    let group: typeof words = [];
    let made = 0;
    const flush = () => {
      made++;
      const end = group[group.length - 1];
      pieces.push({
        text: group.map(w => w.word).join(' '),
        fromChar: group[0].at,
        toChar: end.at + end.word.length,
      });
      group = [];
    };
    for (const word of sentence) {
      if (group.length > 0) {
        const groupStart = group[0].at;
        const withWord = word.at + word.word.length - groupStart;
        // Break before the limit, or once the piece has reached its share of a long sentence.
        if (withWord > MAX_CAPTION_CHARS || (made < parts - 1 && withWord > target + 4)) flush();
      }
      group.push(word);
    }
    if (group.length > 0) flush();
  }
  return pieces;
}

function srtTime(ms: number): string {
  const clamped = Math.max(0, Math.round(ms));
  const h = Math.floor(clamped / 3_600_000);
  const m = Math.floor(clamped / 60_000) % 60;
  const s = Math.floor(clamped / 1000) % 60;
  const pad = (n: number, width = 2) => String(n).padStart(width, '0');
  return `${pad(h)}:${pad(m)}:${pad(s)},${pad(clamped % 1000, 3)}`;
}

/**
 * Chapter list to paste into the YouTube description. YouTube needs the first chapter at 0:00,
 * at least three chapters, and each at least 10 seconds long.
 */
export function toChapters(chapters: Chapter[], offsetMs: number): string {
  return chapters
    .map((chapter, i) => `${youtubeTime(i === 0 ? 0 : chapter.atMs + offsetMs)} ${chapter.title}`)
    .join('\n') + '\n';
}

/** Reasons YouTube would ignore this chapter list (it then shows no chapters at all). */
export function chapterProblems(chapters: Chapter[], totalMs: number): string[] {
  const problems: string[] = [];
  if (chapters.length < 3) problems.push(`only ${chapters.length} chapter(s); YouTube needs at least 3`);
  chapters.forEach((chapter, i) => {
    const startMs = i === 0 ? 0 : chapter.atMs;
    const endMs = i + 1 < chapters.length ? chapters[i + 1].atMs : totalMs;
    if (endMs - startMs < 10_000) {
      problems.push(`"${chapter.title}" is ${((endMs - startMs) / 1000).toFixed(1)}s long; each chapter needs at least 10s`);
    }
  });
  return problems;
}

function youtubeTime(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(total / 3600);
  const m = Math.floor(total / 60) % 60;
  const s = String(total % 60).padStart(2, '0');
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${s}` : `${m}:${s}`;
}

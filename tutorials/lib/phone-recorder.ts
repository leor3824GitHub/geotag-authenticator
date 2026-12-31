/**
 * Records the phone screen with scrcpy (https://github.com/Genymobile/scrcpy): no time limit, the phone's
 * own hardware encoder, H.264 in a Matroska file. Time zero of the recording is the moment scrcpy reports
 * "Recording started", which is when the clock below starts.
 *
 * Stopping: Windows cannot send Ctrl+C to a child process, and killing scrcpy loses the file. Ending the
 * scrcpy server on the phone makes scrcpy see a disconnect and close the recording cleanly.
 *
 *   SCRCPY_PATH   scrcpy.exe (default: the winget install, then PATH). winget install Genymobile.scrcpy
 */
import { spawn, type ChildProcess } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { adbPath, type Phone } from './phone';

function scrcpyPath(): string {
  const configured = process.env.SCRCPY_PATH?.trim();
  if (configured) return configured;
  const local = process.env.LOCALAPPDATA;
  if (local) {
    const packages = path.join(local, 'Microsoft', 'WinGet', 'Packages');
    if (existsSync(packages)) {
      for (const dir of readdirSync(packages).filter(d => d.startsWith('Genymobile.scrcpy'))) {
        for (const inner of readdirSync(path.join(packages, dir)).sort().reverse()) {
          const exe = path.join(packages, dir, inner, 'scrcpy.exe');
          if (existsSync(exe)) return exe;
        }
      }
    }
  }
  return 'scrcpy';
}

export class PhoneRecorder {
  private exited: Promise<number | null>;
  private log = '';

  private constructor(private readonly child: ChildProcess, private readonly startedAt: number, readonly file: string) {
    this.exited = new Promise(resolve => child.once('exit', code => resolve(code)));
  }

  /** Milliseconds since the first frame of the recording. */
  get clockMs(): number {
    return Date.now() - this.startedAt;
  }

  /** Starts recording to `file` (.mkv) and resolves once scrcpy has started writing it. */
  static start(device: Phone, file: string): Promise<PhoneRecorder> {
    const args = [
      `--serial=${device.serial}`,
      '--no-window', '--no-audio', '--no-control', '--no-clipboard-autosync',
      `--record=${file}`, '--record-format=mkv',
      '--max-fps=30', '--video-bit-rate=20M',
    ];
    // Use the same adb as the driver: two different adb versions keep restarting each other's server.
    const child = spawn(scrcpyPath(), args, {
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe'],
      env: { ...process.env, ADB: adbPath() },
    });
    return new Promise((resolve, reject) => {
      let output = '';
      const timer = setTimeout(() => fail(new Error(`scrcpy did not start recording within 30 s:\n${output}`)), 30_000);
      const fail = (error: Error) => {
        clearTimeout(timer);
        child.kill();
        reject(error);
      };
      const onData = (chunk: Buffer) => {
        output += chunk.toString();
        if (/Recording started/.test(output)) {
          clearTimeout(timer);
          const recorder = new PhoneRecorder(child, Date.now(), file);
          recorder.log = output;
          child.stdout?.off('data', onData);
          child.stderr?.off('data', onData);
          const keep = (c: Buffer) => { recorder.log += c.toString(); };
          child.stdout?.on('data', keep);
          child.stderr?.on('data', keep);
          resolve(recorder);
        }
      };
      child.stdout?.on('data', onData);
      child.stderr?.on('data', onData);
      child.once('error', error => fail((error as NodeJS.ErrnoException).code === 'ENOENT'
        ? new Error('scrcpy was not found. Install it with "winget install Genymobile.scrcpy", or set SCRCPY_PATH.')
        : error));
      child.once('exit', code => fail(new Error(`scrcpy exited (${code}) before recording:\n${output}`)));
    });
  }

  /** Stops the recording cleanly and returns its length on the clock. */
  async stop(device: Phone): Promise<number> {
    const stoppedAt = this.clockMs;
    await device.shell('pkill -f com.genymobile.scrcpy.Server').catch(() => {});
    const timeout = new Promise<'timeout'>(resolve => setTimeout(() => resolve('timeout'), 20_000));
    if ((await Promise.race([this.exited, timeout])) === 'timeout') {
      this.child.kill();
      throw new Error(`scrcpy did not finish the recording within 20 s:\n${this.log}`);
    }
    if (!/Recording complete/.test(this.log)) console.warn(`  scrcpy did not confirm the recording:\n${this.log}`);
    return stoppedAt;
  }
}

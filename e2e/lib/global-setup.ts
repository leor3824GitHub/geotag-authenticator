import { mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { compose, dataDir } from './server.ts';

/** Starts an empty server from the current code, adds four synthetic captures, and removes it all afterwards. */
export default function setup(): () => void {
  mkdirSync(dataDir, { recursive: true });
  const stop = () => void compose('--profile', 'test', 'down', '-v', '--remove-orphans');
  stop(); // left by an interrupted run
  try {
    compose('--profile', 'test', 'build', 'api', 'test');
    compose('up', '-d', '--wait', 'api');
    const out = compose(
      'run', '--rm', '-v', `${dataDir}:/out`, 'test',
      'python', 'tools/demo_capture.py', '--url', 'http://api:8000', '--out', '/out',
    );
    const codes = Object.fromEntries([...out.matchAll(/^(.+): (VT-\S+)$/gm)].map((m) => [m[1], m[2]]));
    writeFileSync(path.join(dataDir, 'codes.json'), JSON.stringify(codes));
  } catch (error) {
    stop();
    throw error;
  }
  return stop;
}

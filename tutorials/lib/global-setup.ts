import { copyFileSync, mkdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { drawScenes } from './scenes';
import { compose, dataDir } from './server';

/** Starts an empty server from the current code, adds sample captures, and removes it all afterwards. */
export default async function setup(): Promise<() => void> {
  mkdirSync(dataDir, { recursive: true });
  const stop = () => void compose('--profile', 'test', 'down', '-v', '--remove-orphans');
  stop(); // left by an interrupted run
  try {
    await drawScenes(dataDir);
    copyFileSync(path.join(__dirname, 'seed.py'), path.join(dataDir, 'seed.py'));
    compose('--profile', 'test', 'build', 'api', 'test');
    compose('up', '-d', '--wait', 'api');
    const out = compose('run', '--rm', '-v', `${dataDir}:/out`, 'test', 'python', '/out/seed.py');
    const found = Object.fromEntries([...out.matchAll(/^(.+): (VT-\S+)$/gm)].map(m => [m[1], m[2]]));
    writeFileSync(path.join(dataDir, 'codes.json'), JSON.stringify(found));
  } catch (error) {
    stop();
    throw error;
  }
  return stop;
}

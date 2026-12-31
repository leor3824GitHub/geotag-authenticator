import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

export const PORT = 8032;
export const SERVER = `http://localhost:${PORT}`;
// The npm scripts run in tutorials/. This file is loaded both by Playwright and by plain node.
export const root = path.resolve(process.cwd(), '..');
export const dataDir = path.join(root, 'tutorials', '.data');

/** Docker Compose for the videos' own server, apart from the development and test databases. */
export function compose(...args: string[]): string {
  return execFileSync(
    'docker',
    ['compose', '-p', 'geotag-tutorial', '-f', 'docker-compose.yml', '-f', 'tutorials/docker-compose.yml', ...args],
    { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true },
  );
}

export const photo = (name: 'river-wall' | 'river-wall-copy' | 'not-submitted') => path.join(dataDir, `${name}.jpg`);
export const exportZip = path.join(dataDir, 'export.zip');

/** Verification codes of the sample captures made by seed.py. */
export function codes(): Record<'river-wall' | 'hall' | 'site' | 'road-copy', string> {
  return JSON.parse(readFileSync(path.join(dataDir, 'codes.json'), 'utf8'));
}

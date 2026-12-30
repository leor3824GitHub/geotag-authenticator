import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';

export const PORT = 8031;
export const SERVER = `http://localhost:${PORT}`;
export const root = path.resolve(import.meta.dirname, '..', '..');
export const dataDir = path.join(root, 'e2e', '.data');

/** Docker Compose for the tests' own server. Its project name keeps it apart from the development database. */
export function compose(...args: string[]): string {
  return execFileSync(
    'docker',
    ['compose', '-p', 'geotag-e2e', '-f', 'docker-compose.yml', '-f', 'e2e/docker-compose.yml', ...args],
    { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true },
  );
}

export const photo = (name: 'exact' | 'resized' | 'unrelated') => path.join(dataDir, `${name}.jpg`);

/** Verification codes of the captures made by backend/tools/demo_capture.py. */
export function codes(): Record<'online' | 'offline' | 'mock location' | 'duplicate', string> {
  return JSON.parse(readFileSync(path.join(dataDir, 'codes.json'), 'utf8'));
}

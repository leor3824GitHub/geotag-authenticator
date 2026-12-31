/** Made-up accounts on the videos' own server. Sign-in is written to its database, so no real account is used. */
import { createHash, randomBytes } from 'node:crypto';
import type { BrowserContext } from '@playwright/test';
import { compose, SERVER } from './server';

const PEOPLE = {
  helper: { id: '202', username: 'sample-helper', name: null },
  maintainer: { id: '101', username: 'sample-maintainer', name: 'Sample Maintainer' },
};

export async function signInAs(context: BrowserContext, who: keyof typeof PEOPLE): Promise<void> {
  const { id, username, name } = PEOPLE[who];
  const token = randomBytes(32).toString('base64url');
  const hash = createHash('sha256').update(token).digest('hex');
  const publicName = name ? `'${name}'` : 'NULL';
  compose('exec', '-T', 'db', 'psql', '-U', 'geotag', '-d', 'geotag', '-v', 'ON_ERROR_STOP=1', '-c',
    `WITH a AS (INSERT INTO accounts (provider, provider_account_id, public_name) VALUES ('github', '${id}', ${publicName})
       ON CONFLICT (provider, provider_account_id) DO UPDATE SET provider = 'github' RETURNING id)
     INSERT INTO sessions (token_sha256, account_id, username, expires_at)
     SELECT '${hash}', id, '${username}', now() + interval '1 hour' FROM a`);
  await context.addCookies([{ name: 'session', value: token, url: SERVER, httpOnly: true, sameSite: 'Lax' }]);
}

/** Builds the test copy of the app, which has its own ID and talks only to the videos' server. */
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { dataDir, root, SERVER } from './server.ts';

const mobile = path.join(root, 'mobile');
const properties = path.join(mobile, 'android', 'local.properties');
const sdk = existsSync(properties)
  ? /^flutter\.sdk=(.+)$/m.exec(readFileSync(properties, 'utf8'))?.[1].trim().replace(/\\\\/g, '/')
  : undefined;
const flutter = sdk ? `"${path.join(sdk, 'bin', 'flutter')}"` : 'flutter';
execFileSync(
  `${flutter} build apk --debug --target-platform android-arm64 --dart-define=API_BASE_URL=${SERVER} --dart-define=HIDE_DEBUG_BANNER=true --android-project-arg=appIdSuffix=.uitest`,
  { cwd: mobile, stdio: 'inherit', shell: true },
);
mkdirSync(dataDir, { recursive: true });
copyFileSync(path.join(mobile, 'build/app/outputs/flutter-apk/app-debug.apk'), path.join(dataDir, 'app.apk'));

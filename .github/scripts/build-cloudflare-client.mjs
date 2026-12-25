import { copyFile, mkdir } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const outputDirectory = join(repoRoot, 'dist');

await mkdir(join(outputDirectory, 'assets'), { recursive: true });
await copyFile(
  join(repoRoot, 'client-index.html'),
  join(outputDirectory, 'index.html'),
);
await copyFile(
  join(repoRoot, 'client-trades.html'),
  join(outputDirectory, 'client-trades.html'),
);
await copyFile(
  join(repoRoot, 'assets', 'icon-only.png'),
  join(outputDirectory, 'assets', 'icon-only.png'),
);
for (const size of [180, 192, 512]) {
  await copyFile(
    join(repoRoot, 'assets', `pwa-icon-${size}.png`),
    join(outputDirectory, 'assets', `pwa-icon-${size}.png`),
  );
}
for (const file of ['manifest.webmanifest', 'pwa.js', 'sw.js']) {
  await copyFile(join(repoRoot, file), join(outputDirectory, file));
}

const injection = spawnSync(
  process.execPath,
  [join(repoRoot, '.github', 'scripts', 'configure-supabase.mjs'), outputDirectory],
  { cwd: repoRoot, env: process.env, stdio: 'inherit' },
);

if (injection.error) {
  throw injection.error;
}

if (injection.status !== 0) {
  process.exit(injection.status ?? 1);
}

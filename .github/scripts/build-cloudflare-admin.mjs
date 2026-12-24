import { copyFile, mkdir } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const outputDirectory = join(repoRoot, 'cloudflare-admin', 'dist');

await mkdir(join(outputDirectory, 'assets'), { recursive: true });
await copyFile(
  join(repoRoot, 'admin-index.html'),
  join(outputDirectory, 'index.html'),
);
await copyFile(
  join(repoRoot, 'assets', 'icon-only.png'),
  join(outputDirectory, 'assets', 'icon-only.png'),
);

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

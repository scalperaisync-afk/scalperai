import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const outputDirectory = join(repoRoot, 'cloudflare-admin', 'dist');

await mkdir(join(outputDirectory, 'assets'), { recursive: true });
const adminHtml = await readFile(join(repoRoot, 'admin-index.html'), 'utf8');
const closingHead = '</head>';
const closingHeadIndex = adminHtml.indexOf(closingHead);

if (
  closingHeadIndex === -1 ||
  adminHtml.indexOf(closingHead, closingHeadIndex + closingHead.length) !== -1
) {
  throw new Error('Expected exactly one closing head tag in admin-index.html');
}

const pwaHead = `
<meta name="theme-color" content="#050f1a">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="SCALPIN ADMIN">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<link rel="manifest" href="/manifest.webmanifest">
<link rel="apple-touch-icon" href="/assets/pwa-icon-180.png">
<script src="/pwa.js" defer></script>
<style>@media(max-width:380px){header{gap:7px}.brand small{display:none}#admin-install{width:28px;height:28px}}</style>
`;

await writeFile(
  join(outputDirectory, 'index.html'),
  adminHtml.replace(closingHead, `${pwaHead}${closingHead}`),
  'utf8',
);
await copyFile(
  join(repoRoot, 'assets', 'icon-only.png'),
  join(outputDirectory, 'assets', 'icon-only.png'),
);

for (const icon of ['pwa-icon-180.png', 'pwa-icon-192.png', 'pwa-icon-512.png']) {
  await copyFile(
    join(repoRoot, 'assets', icon),
    join(outputDirectory, 'assets', icon),
  );
}

for (const file of ['manifest.webmanifest', 'pwa.js', 'sw.js']) {
  await copyFile(
    join(repoRoot, 'cloudflare-admin', file),
    join(outputDirectory, file),
  );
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

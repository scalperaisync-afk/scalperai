import { readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

const supabaseUrl = process.env.SUPABASE_URL?.replace(/\/+$/, '');
const supabaseAnonKey = process.env.SUPABASE_ANON_KEY;
const webDirectories = process.argv.slice(2);

if (!supabaseUrl?.startsWith('https://')) {
  throw new Error('SUPABASE_URL must be an https:// URL.');
}
if (!supabaseAnonKey) {
  throw new Error('SUPABASE_ANON_KEY must be set.');
}
if (webDirectories.length === 0) {
  throw new Error('Pass at least one web directory containing index.html.');
}

for (const webDirectory of webDirectories) {
  const indexPath = join(webDirectory, 'index.html');
  let html = await readFile(indexPath, 'utf8');

  if (!html.includes('__SB_URL__') || !html.includes('__SB_KEY__')) {
    throw new Error(`Supabase placeholders are missing from ${indexPath}.`);
  }

  html = html
    .replaceAll('__SB_URL__', () => supabaseUrl)
    .replaceAll('__SB_KEY__', () => supabaseAnonKey);

  if (html.includes('__SB_')) {
    throw new Error(`Supabase placeholders remain in ${indexPath}.`);
  }

  await writeFile(indexPath, html);
}

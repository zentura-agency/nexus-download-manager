// Entry point used when the test directory itself is passed to `node --test`
// (Node resolves the directory through package.json "main"). Loads every *.test.mjs here.
import { readdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const dir = dirname(fileURLToPath(import.meta.url));
for (const name of readdirSync(dir).filter((f) => f.endsWith('.test.mjs')).sort()) {
  await import(pathToFileURL(`${dir}/${name}`).href);
}

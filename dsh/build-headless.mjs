import { build } from 'esbuild'
import { readFile, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'

const path = name => fileURLToPath(new URL(name, import.meta.url))

await build({
  entryPoints: [path('headless-entry.ts')],
  outfile: path('lib/dsh-headless.mjs'),
  platform: 'node',
  target: 'node24',
  format: 'esm',
  bundle: true,
  define: { 'process.env.NODE_ENV': '"production"' },
  loader: { '.css': 'empty' },
  inject: [path('headless-frame-clock.mjs')],
  legalComments: 'linked',
})

const licenses = await Promise.all([
  ['DeepSeek Harness', 'node_modules/@deepseek-ai/dsh-client-ui-chat/LICENSE'],
  ['Immer', 'node_modules/immer/LICENSE'],
  ['Zustand', 'node_modules/zustand/LICENSE'],
].map(async ([title, source]) => `${title}\n\n${await readFile(path(source), 'utf8')}`))
await writeFile(path('lib/THIRD-PARTY-LICENSES.txt'), licenses.join('\n\n'))

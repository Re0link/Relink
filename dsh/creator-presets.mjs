import { readFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import { parseEntryYaml } from '@deepseek-ai/cordis-plugin-include'

export const name = 'relink-presets'
export const inject = ['agentPresets']

export async function creatorPlugins() {
  const url = new URL(import.meta.resolve('@deepseek-ai/dsh-sdk-preset/presets/cordis.patch.yml'))
  const rows = parseEntryYaml(await readFile(url, 'utf8'))
  const cordis = rows.flatMap(row => row.insert ?? []).find(row => row.id === 'preset-cordis')
  const selected = ['tool-cordis', 'skill-filesystem', 'tool-skill', 'tool-plugin-manager', 'tool-plugin-market']
  const plugins = selected.map(id => {
    const row = cordis.config.plugins.find(row => row.id === id)
    if (!row) throw new Error('Missing Cordis preset entry: ' + id)
    if (id === 'tool-skill') return { ...row, name: new URL('./scoped-skill.mjs', import.meta.url).href }
    if (id === 'skill-filesystem') return {
      ...row, config: { ...row.config, customSkillDirs: [
        fileURLToPath(new URL('skills/', import.meta.resolve('@deepseek-ai/dsh-agent-preset/package.json'))),
      ] },
    }
    return row
  })
  plugins.push({
    id: 'relink-development', name: '@deepseek-ai/dsh-skill-filesystem',
    config: { providerName: 'relink-development', includeDefaultRoots: false,
      watch: false, bundledSkillDir: fileURLToPath(new URL('./skills/', import.meta.url)) },
  })
  return plugins
}

export async function apply(ctx) {
  // Load the SDK definitions once. Session restrictions select the active tools.
  const plugins = await creatorPlugins()
  for (const id of ['relink-chat', 'relink-create']) {
    ctx.effect(() => ctx.agentPresets.register({ id, plugins }))
  }
}

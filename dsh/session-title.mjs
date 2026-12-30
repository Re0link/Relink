import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import z from '@deepseek-ai/schemastery'

export const name = 'relink-session-title'
export const inject = ['settings','sessionTitle']
export const Config = z.object({ enabled: z.boolean().default(false).volatile() })

export function apply(ctx, config) {
  let active, pending = Promise.resolve()
  async function sync() {
    if (config.enabled.get() === !!active) return
    if (active) {
      await active.dispose()
      active = undefined
      return
    }
    const base = createRequire(import.meta.resolve('@deepseek-ai/dsh-base/package.json'))
    const provider = await import(pathToFileURL(base.resolve('@deepseek-ai/dsh-session-title-first-prompt-llm')).href)
    active = await ctx.plugin(provider, {
      targetWords:5, targetCjkCharacters:10, maxInputBytes:4096, maxOutputTokens:4096, timeoutMs:60000,
    })
  }
  ctx.on('settings/document-updated', ns => {
    if (ns === name) pending = pending.then(sync).catch(error => {
      ctx.logger.warn('Session title provider update failed: %s', error.name)
    })
  })
  return pending = pending.then(sync)
}

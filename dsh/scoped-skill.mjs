import { apply as registerSkill } from '@deepseek-ai/dsh-tool-skill'
export { name, inject, Config } from '@deepseek-ai/dsh-tool-skill'

// The SDK runs two pre-step hooks even when the schema is denied. Skip both
// before filesystem discovery, catalog hashing and history scans when off.
// Keep the SDK's own registration and disposal on the preset context.
export function apply(ctx, config) {
  function on(event, handler, ...options) {
    if (event !== 'agent/pre-step') return ctx.on(event, handler, ...options)
    return ctx.on(event, (step, next) => ctx.tools.get('skill', step.agent)
      ? handler(step, next) : next(), ...options)
  }
  return registerSkill(new Proxy(ctx, {
    get: (target, key) => key === 'on' ? on : target[key],
  }), config)
}

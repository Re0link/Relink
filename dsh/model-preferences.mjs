import z from '@deepseek-ai/schemastery'

export const name = 'relink-model-preferences'
export const inject = ['settings', 'llm']
export const Config = z.object({
  providers: z.any().default({}).volatile(),
})

const sessionPreferences = new WeakMap()

export async function prepareChatModel(ctx, sessionId, requested, modelParameters) {
  const agent = ctx.agents.get(sessionId)
  if (!agent) return
  const current = agent.model.current()
  const route = requested ?? ctx.get('agentDefaultModel')?.currentSelection() ?? current
  if (!route) return
  const { provider, model } = route
  const configured = ctx.get('relinkModelPreferences')?.parameters(provider, model)?.reasoningEffort
  const usingConfigured = requested?.reasoningEffort === undefined && typeof configured === 'string'
  let effort = usingConfigured ? configured : route.reasoningEffort
  const same = () => current?.provider === provider && current.model === model && current.reasoningEffort === effort
  if (same()) {
    setSessionPreferences(agent, provider, model, modelParameters)
    return
  }
  const selected = () => ({ provider, model, ...(effort === undefined ? {} : { reasoningEffort: effort }) })
  try {
    await ctx.llm.resolveCallConfig(selected())
  } catch (error) {
    if (!usingConfigured || error.code !== 'UNSUPPORTED_REASONING_EFFORT') throw error
    effort = route.reasoningEffort === configured ? undefined : route.reasoningEffort
  }
  if (!same()) agent.model.select(selected())
  setSessionPreferences(agent, provider, model, modelParameters)
}

function setSessionPreferences(agent, provider, model, entries) {
  const parameters = entries?.[JSON.stringify([provider, model])]
  if (parameters == null || typeof parameters !== 'object') {
    sessionPreferences.delete(agent)
    return
  }
  const { temperature, topP, maxTokens, compactAt, contextWindow } = parameters
  const context = Number.isSafeInteger(contextWindow) && contextWindow > 0 ? contextWindow : undefined
  const threshold = Number.isSafeInteger(compactAt) && compactAt > 0
    ? Math.min(compactAt, context ?? compactAt)
    : context === undefined ? undefined : Math.max(1, Math.floor(context * 0.8))
  sessionPreferences.set(agent, {
    provider, model, threshold,
    temperature: typeof temperature === 'number' && temperature >= 0 && temperature <= 2 ? temperature : undefined,
    topP: typeof topP === 'number' && topP >= 0 && topP <= 1 ? topP : undefined,
    maxTokens: Number.isSafeInteger(maxTokens) && maxTokens > 0 ? maxTokens : undefined,
  })
}

export function apply(ctx, config) {
  const parameters = (provider, model) => config.providers.get()?.[provider]?.parameters?.[model]
  const toolSettings = ({provider,model}) => config.providers.get()?.[provider]?.toolOverrides?.['@'+model]
  let saving = Promise.resolve()
  function updateTools(route, operations) {
    const write = saving.then(async () => {
      const {provider,model} = route
      const ops = operations(['providers',provider,'toolOverrides','@'+model],toolSettings(route))
      if (!ops.length || !ctx.llm.listProviders().some(row => row.id === provider)) return false
      await ctx.settings.mutate(name, ops)
      return true
    })
    saving = write.catch(() => {})
    return write
  }
  ctx.provide('relinkModelPreferences', {
    parameters,
    toolSettings,
    saveTools(route, scope, keys) {
      return updateTools(route, path => [{op:'set', path:[...path,scope], value:keys}])
    },
    disableTools(route, scope) {
      return updateTools(route, (path, current) => [
        {op:'set', path:[...path,'disabled'], value:true},
        ...(current?.[scope] ? [{op:'unset', path:[...path,scope]}] : []),
      ])
    },
    recoverTools(route) {
      return updateTools(route, (path, current) => current?.disabled
        ? [{op:'unset', path:[...path,'disabled']}] : [])
    },
  })
  ctx.effect(() => ctx.settings.configure({ auto: false }, ctx.fiber))
  ctx.inject(['compaction'], (child) => {
    const owner = child.compaction.ctx?.fiber
    if (owner?.entry?.options.id === 'compaction-basic') {
      child.effect(() => child.settings.configure({ auto: false }, owner))
    }
  })
  // DSH already measures the routed history before each step. Supply only the
  // session limit here so an early compact and native pressure share one decision.
  ctx.on('compaction/threshold', ({ agent, target }, next) => {
    const current = sessionPreferences.get(agent)
    return current?.provider === target.provider && current.model === target.model
      ? current.threshold ?? next() : next()
  })
  // Apply sampling when DSH prepares a request. Read this
  // model's live config in constant time and preserve the request by identity
  // when it has no sampling overrides.
  ctx.on('agent/created', ({ agent }) => {
    let previousControls
    const overrides = ({ provider, model }) => {
      const current = sessionPreferences.get(agent)
      return current?.provider === provider && current.model === model ? current : undefined
    }
    agent.ctx.on('agent/request', async (_, next) => {
      const request = await next()
      const params = parameters(request.provider, request.model)
      const patch = overrides(request)
      if (!params && !patch && !previousControls) return request
      const temperature = patch?.temperature ?? params?.temperature
      const topP = patch?.topP ?? params?.topP
      const maxTokens = patch?.maxTokens
      const controls = {
        ...(typeof temperature === 'number' && temperature >= 0 && temperature <= 2 ? { temperature } : {}),
        ...(typeof topP === 'number' && topP >= 0 && topP <= 1 ? { topP } : {}),
        ...(maxTokens === undefined ? {} : { maxTokens }),
      }
      const hadControls = previousControls
      const hasControls = Object.keys(controls).length > 0
      if (!hadControls && !hasControls) return request
      const result = { ...request, ...controls }
      if (hadControls) {
        for (const key of Object.keys(hadControls)) {
          if (!Object.hasOwn(controls, key)) delete result[key]
        }
      }
      previousControls = hasControls ? controls : undefined
      return result
    })
  })
}

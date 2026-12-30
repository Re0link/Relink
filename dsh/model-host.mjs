import { Context } from '@deepseek-ai/cordis'
import { credentialRef } from '@deepseek-ai/dsh-credentials'
import { LlmRuntime } from '@deepseek-ai/dsh-llm'
import * as deepSeek from '@deepseek-ai/dsh-llm-deepseek-api-key'
import * as piAi from '@deepseek-ai/dsh-llm-pi-ai'
import { registerRelinkRpc } from './host-rpc.mjs'

const deepSeekId = 'deepseek-official'
const deepSeekNs = 'llm-deepseek'
const piAiNs = 'llm-pi-ai'

// Discover models in a disposable Cordis scope with the
// official adapter, current form fields, and a read-only temporary credential.
export function installModelDiscovery(owner) {
  const removeDiscovery = registerRelinkRpc(owner.connection, 'relinkModels/discover', async (args, signal) => {
    const { provider, api, baseURL, apiKey, headers } = args ?? {}
    const fail = message => ({ ok: false, error: { code: 'relink/models-discovery', message } })
    if (typeof provider !== 'string' || !/^[a-z0-9][a-z0-9._-]*$/.test(provider)) return fail('请填写有效的 Provider ID')
    if (owner.llm.listConfigurableProviders().some(row=>row.provider===provider && row.settingsNs==='relink-chat-platforms')) {
      try {
        const value = await owner.llm.discoverModels('relink-chat-platforms',{provider,baseURL},signal)
        return {ok:true,value}
      } catch { return fail('请重新打开对话平台') }
    }
    const dedicated = provider === deepSeekId
    const namespace = owner.settings.describe().find(row => row.ns === (dedicated ? deepSeekNs : piAiNs))
    const saved = dedicated ? namespace?.value : namespace?.value?.providers?.[provider]
    const ref = saved?.apiKeyEnv ?? (dedicated ? 'DEEPSEEK_API_KEY' : `${provider.toUpperCase().replace(/[^A-Z0-9]+/g, '_')}_API_KEY`)
    const url = baseURL || saved?.baseURL
    const protocol = api || saved?.api
    const scope = new Context()
    try {
      const key = typeof apiKey === 'string' && apiKey.trim() || (await owner.credentials.resolve(credentialRef(ref)))?.value
      if (dedicated && !key) return fail('读取 DeepSeek 目录前请填写 API Key')
      scope.provide('credentials', {
        resolve: async () => key ? { value: key, source: 'discovery' } : undefined,
        describe: async () => ({ configured: Boolean(key), writable: false, source: 'discovery' }),
      })
      await scope.plugin(LlmRuntime)
      if (dedicated) {
        await scope.plugin(deepSeek, { apiKeyEnv: 'RELINK_PROBE_KEY', ...(url ? { baseURL: url } : {}) })
      } else if (!protocol) {
        const registered = owner.llm.listConfigurableProviders().some(row => row.provider === provider && row.settingsNs === piAiNs)
        if (!registered) return fail('请选择接口格式')
        await scope.plugin(piAi, { providers: { [provider]: {} } })
      } else {
        if (!url) return fail('请填写 API 地址')
        const probe = 'relink-discovery-probe'
        await scope.plugin(piAi, {
          providers: { [probe]: { apiKeyEnv: 'RELINK_PROBE_KEY', api: protocol, baseURL: url, headers: headers ?? saved?.headers ?? {}, models: [] } },
        })
        const value = await scope.llm.discoverModels(piAiNs, { provider: probe, api: protocol, baseURL: url, ...(key ? { apiKey: key } : {}) }, signal)
        return { ok: true, value }
      }
      const models = await scope.llm.listModels(provider, signal)
      const value = await Promise.all(models.map(async ({ id, name }) => {
        const info = await scope.llm.resolveModelInfo(provider, id)
        return { id, name, contextWindow: info.context?.contextWindow, maxTokens: info.defaultMaxTokens,
          inputModalities: info.inputModalities, reasoningEffort: info.reasoning?.defaultEffort }
      }))
      return { ok: true, value }
    } catch {
      return fail('未能读取目录，请检查 API 地址、接口格式和密钥')
    } finally {
      await scope.fiber.dispose()
    }
  })
  const removeReveal = registerRelinkRpc(owner.connection, 'relinkModels/revealKey', async (args) => {
    const { provider } = args ?? {}
    const declared = owner.llm.listConfigurableProviders().find(row => row.provider === provider)
    if (declared) {
      const namespace = owner.settings.describe().find(row => row.ns === declared.settingsNs)
      const config = declared.settingsPath.reduce((value, segment) => value?.[segment], namespace?.value)
      if (config) {
        const ref = config.apiKeyEnv ?? `${provider.toUpperCase().replace(/[^A-Z0-9]+/g, '_')}_API_KEY`
        const key = await owner.credentials.resolve(credentialRef(ref))
        if (key) return { ok: true, value: { key: key.value } }
      }
    }
    return { ok: false, error: { code: 'relink/model-key', message: '此提供商没有已保存的 API Key' } }
  })
  return () => Promise.all([removeDiscovery(), removeReveal()])
}

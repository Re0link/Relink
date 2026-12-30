import { Service } from '@deepseek-ai/cordis'
import { credentialRef } from '@deepseek-ai/dsh-credentials'
import { LlmAdapter, attributionHeaders } from '@deepseek-ai/dsh-llm'
import z from '@deepseek-ai/schemastery'
import { createHash } from 'node:crypto'
import { platformRequest } from './media-platforms.mjs'

export const name = 'relink-chat-platforms'
export const inject = ['settings','llm','credentials']
export const Config = z.object({providers:z.any().default({}).volatile()})

class ChatPlatforms extends Service {
  constructor(ctx, entries, attach) {
    super(ctx,'relinkChatPlatforms')
    this.entries = entries
    this.attach = attach
    this.version = 1
  }
  *platforms() {
    for (const [provider, {label,baseURL,models}] of this.entries) {
      if (models.length) yield {provider,kind:'chat',label,baseURL,model:models[0].id}
    }
  }
  register(definition) {
    return this.attach(this.ctx.fiber.entry?.options.name,definition)
  }
}

export function apply(ctx,config) {
  ctx.effect(()=>ctx.settings.configure({auto:false},ctx.fiber))
  const entries = new Map()
  ctx.llm.registerModelDiscovery(name,async ({provider,baseURL})=>{
    const entry = entries.get(provider)
    if (!entry || baseURL && baseURL!==entry.baseURL) throw Error('平台已变化')
    return entry.models
  })
  new ChatPlatforms(ctx,entries,(owner,{providerId,label,baseURL,models,stream,apiKeyHeader})=>{
    const base = new URL(baseURL)
    if (!owner || !providerId || typeof stream!=='function') throw Error('缺少插件身份或对话实现')
    if (base.protocol!=='https:' || base.username || base.password || base.search || base.hash) throw Error('请提供不含凭据的 HTTPS 根地址')
    label ||= providerId
    baseURL = base.href.replace(/\/+$/,'')
    const provider = 'relink-' + createHash('sha256').update(JSON.stringify([owner,providerId,baseURL])).digest('hex').slice(0,24)
    if(entries.has(provider)) throw Error('对话平台重复')
    const offered = new Map(models.map(row=>{
      const {id,name=id,contextWindow,maxTokens} = typeof row==='string' ? {id:row} : row
      return [id,{id,name,contextWindow,maxTokens}]
    }))
    const directoryModels = [...offered.values()]
    const ref = credentialRef(provider.toUpperCase().replace('-','_')+'_API_KEY')
    const lifetime = new AbortController()
    const prefix = new URL(baseURL+'/')
    const profile = () => config.providers.get()?.[provider]
    class Adapter extends LlmAdapter {
      providerInfo() { return {id:provider,name:label} }
      async listModels() {
        const saved = profile()
        if (!saved || !(await ctx.credentials.describe(ref)).configured) return []
        return directoryModels.map(({id,name})=>({id,provider,name}))
      }
      async resolveModel(route,id) {
        const model = offered.get(id)
        if (!model) throw Error('插件未提供这个模型')
        return {id,provider,name:model.name,...(model.contextWindow && {context:{contextWindow:model.contextWindow}}),defaultMaxTokens:model.maxTokens}
      }
      async *stream(opts) {
        const signal = AbortSignal.any([lifetime.signal,...(opts.signal?[opts.signal]:[])])
        signal.throwIfAborted()
        const key = (await ctx.credentials.resolve(ref))?.value
        if (!key || !profile()) throw Error('请在模型页配置账号')
        const request = platformRequest(prefix,apiKeyHeader,key,signal,attributionHeaders())
        try {
          for await (const chunk of stream({...opts,signal,request})) {
            signal.throwIfAborted()
            yield chunk
          }
        } catch {
          signal.throwIfAborted()
          throw Error('对话插件请求失败')
        }
      }
    }
    const directory = ctx.llm.registerConfigurableProviders([{
      provider,displayName:label,settingsNs:name,settingsPath:['providers',provider],declared:false,defaultBaseURL:baseURL,
    }])
    let route
    try {
      route = ctx.llm.registerAdapter([provider],new Adapter())
    } catch(error) {
      directory()
      throw error
    }
    entries.set(provider,{label,baseURL,models:directoryModels})
    return ()=>{
      if (lifetime.signal.aborted) return
      lifetime.abort()
      entries.delete(provider)
      route()
      directory()
    }
  })
}

import { Service } from '@deepseek-ai/cordis'
import { randomUUID } from 'node:crypto'

export function platformRequest(prefix, apiKeyHeader, key, signal, extra = {}) {
  return (path, init = {}) => {
    signal.throwIfAborted()
    if (typeof path !== 'string' || /^(?:[a-z]+:|[\/\\])/i.test(path)) throw Error('请使用相对路径')
    const target = new URL(path, prefix)
    if (target.origin !== prefix.origin || target.username || target.password ||
        !target.pathname.startsWith(prefix.pathname)) throw Error('请求超出已确认的服务地址')
    const headers = new Headers(init.headers)
    headers.set(apiKeyHeader ?? 'Authorization', apiKeyHeader ? key : 'Bearer ' + key)
    for (const [name,value] of Object.entries(extra)) headers.set(name,value)
    return fetch(target, { ...init, headers, signal, redirect:'error' })
  }
}

export class MediaPlatforms extends Service {
  constructor(ctx, attach, lookup) {
    super(ctx, 'relinkMediaPlatforms')
    this.attach = attach
    this.lookup = lookup
    this.version = 1
  }

  voice(provider,base) {
    const item = this.lookup(provider)
    return item?.info.kind === 'voice' && item.info.baseURL === base ? item : undefined
  }

  register({ providerId, kind, label, baseURL, model, generate, apiKeyHeader, settingsHtml, voices }) {
    const owner = this.ctx.fiber.entry?.options.name
    const url = new URL(baseURL)
    label ||= providerId
    if (!owner || !providerId ||
        !['image', 'video','voice'].includes(kind) || typeof generate !== 'function' ||
        (kind === 'voice' && (typeof voices !== 'function' || settingsHtml != null)) ||
        !model ||
        url.protocol !== 'https:' || url.username || url.password || url.search || url.hash ||
        (settingsHtml != null && (typeof settingsHtml !== 'string' || Buffer.byteLength(settingsHtml) > 256 * 1024 ||
          !/<html[\s>]/i.test(settingsHtml) || !/(<form[\s>]|imageSettings\.review\s*\()/i.test(settingsHtml) ||
          /type\s*=\s*["']?password/i.test(settingsHtml)))) throw Error('无效的媒体平台声明')
    const provider = 'plugin:' + owner + ':' + providerId + ':' + kind
    const base = url.href.replace(/\/+$/, '')
    const prefix = new URL(base + '/')
    const info = Object.freeze({ provider, kind, label:label.trim(), baseURL:base, model,
      platformRevision:randomUUID(), hasPage:!!settingsHtml })
    const lifetime = new AbortController()
    const invoke = (run,input,account,key) => {
        const signal = AbortSignal.any([input.signal,lifetime.signal])
        signal.throwIfAborted()
        const request = platformRequest(prefix,apiKeyHeader,key,signal)
        return run({ ...input, signal, model:account.model, size:account.size, request })
    }
    // Bind to the calling plugin even when it ignores the returned disposer.
    // Explicit removal and unload share one idempotent Cordis effect.
    const dispose = this.ctx.effect(() => {
      const release = this.attach({
        info, settingsHtml,
        generate: (input,account,key)=>invoke(generate,input,account,key),
        voices: (input,account,key)=>invoke(voices,input,account,key),
        remove: () => dispose(),
      })
      return () => { lifetime.abort(); release() }
    })
    return dispose
  }
}

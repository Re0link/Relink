import { createRequire } from 'node:module'
import { credentialRef } from '@deepseek-ai/dsh-credentials'
import { createHash, randomUUID } from 'node:crypto'
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { registerRelinkRpc } from './host-rpc.mjs'
import { readWorkPage } from './resource-library.mjs'
import { videoExtension } from './video-containers.mjs'

import { imageProviders, videoProviders, voiceProviders } from './media-providers.mjs'
import { MediaPlatforms } from './media-platforms.mjs'

const require = createRequire(import.meta.url)
function offer(turn, spec) {
  const id = randomUUID().replaceAll('-', '').slice(0, 12)
  const cards = turn.dialogCards ??= new Map()
  cards.set(id, { type: 'model-key', id, ...spec })
  return { marker: `【富消息:${id}】` }
}

function checkedAddress(baseURL) {
  if (typeof baseURL !== 'string' || baseURL.includes('\\')) throw Error('invalid')
  const url = new URL(baseURL)
  if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash ||
      url.href.includes('?') || url.href.includes('#')) throw Error('invalid')
  return url.href.replace(/\/+$/, '')
}
function checkedModel(model) {
  if (typeof model !== 'string' || !/^[a-zA-Z0-9_./:-]{1,140}$/.test(model) ||
      model.split('/').some(part => !part || part === '.' || part === '..')) throw Error('invalid')
  return model
}
function endpoint({label,baseURL,model}, keyOnly = false) {
  if (typeof label !== 'string' || !label.trim() || label.length > 64 ||
      /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|【/u.test(label)) throw Error('invalid')
  return { label: label.trim(), baseURL: checkedAddress(baseURL), model: keyOnly ? '' : checkedModel(model) }
}
function profile(args, video = false, platform, before) {
  const { provider = 'openai-compatible', size = '', steps, options } = args
  const keyOnly = !platform && provider === 'openai-compatible' &&
    (before ? before.model === '' && args.model === '' : args.direct === true && !args.id && args.model == null)
  const { label, baseURL, model } = endpoint(args, keyOnly)
  if ((!platform && !(video ? videoProviders : imageProviders).includes(provider)) || (provider !== 'openai-compatible' && steps != null) ||
      typeof size !== 'string' || (size && !/^(auto|[1-9]\d{1,4}x[1-9]\d{1,4})$/.test(size)) ||
      steps !== undefined && !(Number.isInteger(steps) && steps > 0 && steps <= 200)) throw Error('invalid')
  if (platform) {
    if (baseURL !== platform.info.baseURL || platform.info.kind !== (video ? 'video' : 'image') ||
        options != null) throw Error('invalid platform')
    return { provider, label: label.trim(), baseURL, model, ...(video ? { video:true } : { size }) }
  }
  const extra = {}
  if (options !== undefined) {
    const rules = require('./media-catalog.json')[video ? 'video' : 'image'][provider]?.models[model]
    if (!rules || !options || Array.isArray(options) || typeof options !== 'object') throw Error('unsupported options')
    for (const [key, value] of Object.entries(options)) {
      if (!Object.hasOwn(rules, key) || !rules[key].includes(value)) throw Error('invalid option')
    }
    if (Object.keys(options).length) extra.options = options
  }
  if (video) return { provider, label: label.trim(), baseURL: baseURL.replace(/\/videos$/, ''), model, video: true, ...extra }
  return { provider, label: label.trim(), baseURL: baseURL.replace(/\/images\/generations$/, ''), model, size, ...extra, ...(steps ? { steps } : {}) }
}

const secret = item => credentialRef((item.video ? 'RELINK_VIDEO_' : 'RELINK_IMAGE_') + createHash('sha256')
  .update(item.id + '\0' + item.baseURL + '\0' + item.revision).digest('hex').slice(0, 32).toUpperCase())

export function installMediaProfiles(ctx, media, turns, dir = join(resolveDshHome(), 'relink-images'), accountSources) {
  const file = join(dir, 'profiles.json')
  let items = []
  const pageFile = token => join(dir, token + '.html')
  const discardPage = token => token && rm(pageFile(token), { force: true }).catch(() => {})
  const revisionOf = item => item.draftPage ?? item.revision
  const pageOf = item => item?.draftPage ?? item?.page
  async function writePage(html) {
    const page = randomUUID()
    await mkdir(dir, { recursive: true, mode: 0o700 })
    await writeFile(pageFile(page), html, { mode: 0o600, flag: 'wx' })
    return page
  }
  const registered = new Map()
  const platforms = new Map()
  let projected, catalog
  const activePlatform = item => {
    const platform = platforms.get(item.provider)
    return platform?.info.baseURL === item.baseURL ? platform : undefined
  }
  const enable = item => {
    const platform = activePlatform(item)
    if (item.pending || registered.has(item.id) || (item.provider.startsWith('plugin:') && !platform)) return
    registered.set(item.id, media.register({
      id: item.id, label: item.label, capabilities: [item.video ? 'video' : 'image'],
      modelMode: item.provider === 'openai-compatible' ? (item.model ? 'optional' : 'required') : undefined,
      videoInput: item.video && item.provider === 'topaz',
      async generate(request) {
        const key = (await ctx.credentials.resolve(secret(item)))?.value
        if (!key) throw Error('missing key')
        request.signal.throwIfAborted()
        if (platform) return platform.generate(request, item, key)
        // Tool discovery and chat streaming never need the generation SDK.
        const { generateMedia } = await import('./media-sdk.mjs')
        const target = request.model ? { ...item, model: checkedModel(request.model) } : item
        const bytes = await generateMedia(target, key, request)
        return { bytes, ext: item.video ? videoExtension(bytes) : media.imageExtension(bytes) }
      },
    }))
  }
  let disposed = false
  new MediaPlatforms(ctx, platform => {
    const { provider } = platform.info
    if (disposed || platforms.has(provider)) throw Error('平台已经登记')
    platforms.set(provider, platform)
    projected = undefined
    const release = () => {
      if (platforms.get(provider) !== platform) return
      platforms.delete(provider)
      projected = undefined
      for (const item of items) if (item.provider === provider) {
        registered.get(item.id)?.()
        registered.delete(item.id)
      }
    }
    try {
      for (const item of items) if (item.provider === provider) enable(item)
    } catch (error) {
      release()
      throw error
    }
    return release
  }, provider => platforms.get(provider))
  const ready = readFile(file, 'utf8').then(raw => {
    items = JSON.parse(raw)
    if (!disposed) for (const item of items) enable(item)
  }, error => { if (error.code !== 'ENOENT') throw error })
  ready.catch(() => {})
  const accounts = async kind => {
    await ready
    if (disposed) return []
    const result = []
    for (const item of items) {
      const registration = registered.get(item.id)
      if (!registration || item.pending || !!item.video !== (kind === 'video') ||
          item.provider.startsWith('plugin:')) continue
      result.push({
        id:item.id, label:item.label, provider:item.provider, model:item.model,
        baseURL:item.baseURL, ref:secret(item),
        current:() => !disposed && registered.get(item.id) === registration,
      })
    }
    return result
  }
  if (accountSources) accountSources.media = accounts
  let tail = Promise.resolve()
  const serialize = fn => {
    const running = tail.then(() => ready).then(fn)
    tail = running.catch(() => {})
    return running
  }
  async function save(next) {
    await mkdir(dir, { recursive: true, mode: 0o700 })
    const temp = file + '.' + randomUUID()
    try {
      await writeFile(temp, JSON.stringify(next), { mode: 0o600, flag: 'wx' })
      await rename(temp, file)
      items = next
    } finally { await rm(temp, { force: true }) }
  }
  // Resolve against the live registry only on a key-card request. Listing tools
  // or streaming tokens must not scan platforms or create pending accounts.
  async function prepareKey(title, service, config, {agent,signal}) {
    const owner = turns.get(agent)
    await ready
    signal.throwIfAborted()
    const turn = turns.get(agent)
    if (disposed || !turn?.requestId || owner !== turn) return { error: '对话已结束' }
    if (!config) {
      const normalize = value => value.toLowerCase().replace(/\s+/g, '')
      const name = normalize(title)
      const matches = []
      const match = info => {
        if (service && info.kind !== service) return
        const label = normalize(info.label)
        if (label === name || (name === 'nai' && label === 'novelai') ||
            new URL(info.baseURL).hostname === name || info.provider === title) matches.push(info)
      }
      for (const { info } of platforms.values()) match(info)
      if (!service || service === 'chat') {
        for (const info of ctx.get('relinkChatPlatforms')?.platforms() ?? []) match(info)
      }
      if (matches.length > 1) return { error:'请指定服务类型或域名', choices:matches.map(p=>[p.kind,new URL(p.baseURL).hostname]) }
      if (matches.length === 1) {
        const { label, kind, provider, baseURL, model } = matches[0]
        return offer(turn, { title:label, kind, provider, baseURL, model })
      }
    }
    if ((!service || service === 'image' || service === 'video') && !config?.baseURL &&
        !config?.settingsPath && !config?.settingsHtml && (!config?.provider || config.provider === 'openai-compatible')) {
      const matches = items.filter(i => !i.pending && i.provider === 'openai-compatible' &&
        (!service || !!i.video === (service === 'video')) && i.label.toLowerCase() === title.toLowerCase())
      if (matches.length === 1) return {status:'密钥已保存，生成时可直接传 model',serviceId:matches[0].id}
      if (matches.length) return {error:'同名服务有多个，请指定接口地址。'}
    }
    if (!service) return { error:'请补上 service。第三方生图用 image，视频用 video。' }
    if ((service === 'image' || service === 'video') &&
        (config?.provider ?? 'openai-compatible') === 'openai-compatible' &&
        config?.settingsHtml == null && config?.settingsPath == null) {
      try {
        if (Object.keys(config ?? {}).some(k => !['provider','baseURL','model','size','steps'].includes(k))) throw Error('invalid')
        let address = config?.baseURL === undefined ? undefined : checkedAddress(config.baseURL)
        if (address?.length > 1024) throw Error('invalid')
        if (address) {
          address = address.replace(service === 'video' ? /\/videos$/ : /\/images\/generations$/, '')
          const existing = items.find(i => !i.pending && !!i.video === (service === 'video') &&
            i.provider === 'openai-compatible' && i.baseURL === address && i.label.toLowerCase() === title.toLowerCase())
          if (existing) return { status:'密钥已保存，生成时可直接传 model', serviceId:existing.id }
        }
        return offer(turn, { title, kind:service, provider:'openai-compatible', direct:true,
          ...(address && {baseURL:address}) })
      } catch { return { error:'请只提供 HTTPS 接口地址，不要传密钥。' } }
    }
    if (!config) return { error:'请提供该服务的 config，包含协议、HTTPS 根地址和模型 ID，切勿填写密钥。' }
    const args = { ...config, label:title }
    if (service === 'image' || service === 'video') return prepareMedia(service === 'video',args,turn,agent,signal)
    const kind = service
    const voice = kind === 'voice'
    const protocols = voice ? voiceProviders : ['openai-completions','openai-responses','anthropic-messages','google-generative-ai']
    const fields = new Set(['provider','label','baseURL','model', ...(voice ? ['voice'] : [])])
    try {
      const { provider, voice: sound } = args
      if (!protocols.includes(provider) || (['mistral','assemblyai'].includes(provider) && !sound) ||
          Object.keys(args).some(k => !fields.has(k)) ||
          sound != null && (typeof sound !== 'string' || !/^[\w.:-]{1,140}$/.test(sound))) throw Error('invalid')
      const { label, baseURL, model } = endpoint(args)
      if (baseURL.length > (voice ? 500 : 1024)) throw Error('invalid')
      return offer(turn, { kind, title:label, provider, baseURL, model, ...(sound && { voice:sound }) })
    } catch { return { error: '请核对服务名称、协议、HTTPS 根地址和模型参数' } }
  }
  if (accountSources) accountSources.prepareKey = prepareKey
  function prepareMedia(video,args,turn,agent,signal) {
    return serialize(async () => {
      signal.throwIfAborted()
      if (!turn?.requestId || turns.get(agent) !== turn) return { error: '对话已结束' }
      let data
      try { data = profile(args, video) } catch { return { error: '请核对服务名称、接口根地址和模型参数' } }
      const same = items.find(i => !!i.video === video && i.provider === data.provider && i.baseURL === data.baseURL && i.model === data.model &&
        i.size === data.size && i.steps === data.steps)
      const card = item => offer(turn, { kind:video ? 'video' : 'image', title:item.label, provider:item.provider,
        profileId:item.id, revision:item.revision })
      if (args.settingsHtml == null && args.settingsPath == null) {
        if (same) return same.pending ? card(same) : { status: '已经配置' }
        const {label:title,provider,baseURL,model,size,steps} = data
        if (baseURL.length > 1024) return {error:'接口地址过长'}
        return offer(turn, { kind:video ? 'video' : 'image', title, provider, baseURL, model, direct:true,
          ...(size && {size}), ...(steps && {steps}) })
      }
      if (!same && items.filter(i => i.pending).length >= 12) return { error:'请先在模型页处理未保存的自定义页面' }
      if (args.settingsHtml != null && args.settingsPath != null) return { error: '设置页只能提供一种来源' }
      let pending = same
      let html = args.settingsHtml
      const limit = 256 * 1024
      if (args.settingsPath != null) {
        try { html = (await readWorkPage(turn, args.settingsPath, limit, signal)).html }
        catch { return { error: '请使用当前工作区内的独立网页（最大 256 KB）' } }
      }
      if (typeof html !== 'string' || Buffer.byteLength(html) > limit || !/<html[\s>]/i.test(html) ||
          !/(<form[\s>]|imageSettings\.review\s*\()/i.test(html) || /type\s*=\s*["']?password|(?:sk-|uai_)[\w-]{16,}/i.test(html))
        return { error: '请提交完整配置网页，包含 form 或 imageSettings.review，不含密钥或密码框，最大 256 KB。' }
      signal.throwIfAborted()
      if (turns.get(agent) !== turn) return { error: '对话已结束' }
      const old = pageOf(same)
      if (!old || await readFile(pageFile(old), 'utf8').catch(() => null) !== html) {
        const page = await writePage(html)
        // A proposed UI revision must not rotate the active credential or
        // restart the service until the user confirms the new settings.
        const draft = same && !same.pending ? { ...same, draftPage: page } :
          { ...data, createdAt: same ? same.createdAt : Date.now(), pending: true, id: same?.id ?? (video ? 'video.' : 'image.') + randomUUID(), revision: randomUUID(), page }
        pending = draft
        try {
          signal.throwIfAborted()
          if (turns.get(agent) !== turn) throw Error('expired')
          await save(same ? items.map(i => i === same ? draft : i) : [...items, draft])
        } catch (error) { await discardPage(page); throw error }
        await discardPage(same?.pending ? old : same?.draftPage)
      } else if (!same.pending && !same.draftPage) {
        return { serviceId: same.id, status: '已经配置' }
      }
      if (same && !same.pending) return { status: '已生成设置页', next: '原服务仍可用。请在模型页检查并保存新页面。' }
      return card(pending)
    })
  }
  // Repeated list_services calls share the same projection until load/save
  // replaces items. Page bodies are read only when the editor opens.
  const removeProfiles = media.setProfiles(async () => {
    await ready
    if (projected === items) return catalog
    const summaries = []
    for (const { page, draftPage, ...item } of items) {
      const platform = activePlatform(item)
      if (item.provider.startsWith('plugin:') && !platform) continue
      summaries.push({
        ...item, ...(page || draftPage || platform?.settingsHtml ? { hasPage: true } : {}),
        ...(platform ? { platformRevision:platform.info.platformRevision } : {}),
        ...(draftPage ? { revision: draftPage, pendingPage: true } : {}),
      })
    }
    catalog = { imageProfiles: summaries.filter(i => !i.video), videoProfiles: summaries.filter(i => i.video),
      platforms: [...platforms.values()].map(p => p.info) }
    projected = items
    return catalog
  })
  const removePlatform = registerRelinkRpc(ctx.connection, 'relinkMedia/removePlatform', args => serialize(async () => {
    const platform = platforms.get(args?.provider)
    if (!platform) return { ok: true, value: {} }
    if (args.platformRevision !== platform.info.platformRevision ||
        items.some(item => activePlatform(item) === platform)) {
      return { ok: false, error: { code: 'platform-changed', message: '模型配置已变化，请刷新后重试' } }
    }
    await platform.remove()
    return { ok: true, value: {} }
  }))
  const removePage = registerRelinkRpc(ctx.connection, 'relinkMedia/imagePage', args => serialize(async () => {
    const platform = platforms.get(args.id)
    if (platform?.settingsHtml && platform.info.platformRevision === args.revision) {
      return { ok: true, value: { html: platform.settingsHtml } }
    }
    const item = items.find(i => i.id === args.id && revisionOf(i) === args.revision)
    if (!pageOf(item)) throw Error('stale')
    return { ok: true, value: { html: await readFile(pageFile(pageOf(item)), 'utf8') } }
  }).catch(() => ({ ok: false, error: { code: 'image-page', message: '无法读取配置页面' } })))
  const edit = (method, video) => registerRelinkRpc(ctx.connection, method, args => serialize(async () => {
    const before = items.find(i => i.id === args.id)
    if (args.remove && !before) throw Error('missing profile')
    if (args.id && (!before || !!before.video !== video || revisionOf(before) !== args.revision)) throw Error('stale')
    let next
    if (!args.remove) {
      const platform = platforms.get(args.provider)
      if (platform && platform.info.platformRevision !== args.platformRevision) throw Error('stale')
      const data = profile(args, video, platform, before)
      if (before && !before.pending && (data.baseURL !== before.baseURL || data.provider !== before.provider)) throw Error('locked')
      if (!before && args.direct === true && items.some(i => !i.pending && !!i.video === video &&
          i.provider === data.provider && i.baseURL === data.baseURL &&
          (data.model ? i.model === data.model && i.size === data.size && i.steps === data.steps : i.label.toLowerCase() === data.label.toLowerCase()))) {
        return {ok:false,error:{code:'duplicate-profile',message:'该服务已保存密钥，请在模型服务中查看'}}
      }
      const key = args.apiKey?.trim()
      if (!key && (!before || before.pending || before.baseURL !== data.baseURL)) throw Error('missing key')
      next = { ...data, ...(pageOf(before) && { page: pageOf(before) }),
        createdAt: before ? before.createdAt : Date.now(),
        id: before?.id ?? (video ? 'video.' : 'image.') + randomUUID(), revision: randomUUID(), pending: false }
      const value = key || (await ctx.credentials.resolve(secret(before)))?.value
      if (!value) throw Error('missing key')
      await ctx.credentials.set(secret(next), value)
    } else if (!before) throw Error('missing')
    try {
      await save(!next ? items.filter(i => i !== before) :
        before ? items.map(i => i === before ? next : i) : [...items, next])
    } catch (error) {
      if (next) await ctx.credentials.unset(secret(next))
      throw error
    }
    if (before && !before.pending) {
      registered.get(before.id)?.()
      registered.delete(before.id)
      await ctx.credentials.unset(secret(before))
    }
    if (next) enable(next)
    if (before?.page !== next?.page) await discardPage(before?.page)
    if (!next) await discardPage(before.draftPage)
    return { ok: true, value: {} }
  }).catch(() => ({ ok: false, error: { code: video ? 'video-profile' : 'image-profile', message: '未能保存，请检查配置或重新打开模型页' } })))
  const removeEdit = edit('relinkMedia/saveImage', false)
  const removeVideo = edit('relinkMedia/saveVideo', true)
  return async () => {
    disposed = true
    if (accountSources?.media === accounts) delete accountSources.media
    if (accountSources?.prepareKey === prepareKey) delete accountSources.prepareKey
    await Promise.all([removeEdit(), removeVideo(), removePlatform(), removePage(), removeProfiles()])
    await tail
    for (const remove of registered.values()) remove()
  }
}

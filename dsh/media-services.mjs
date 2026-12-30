import { resourceLibrary } from './resource-library.mjs'
import { matchesVideo, videoMimes } from './video-containers.mjs'
import { randomBytes, randomUUID } from 'node:crypto'
import { mkdir, mkdtemp, open, rename, rm, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import { Readable } from 'node:stream'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { registerRelinkRpc } from './host-rpc.mjs'

const kinds = ['image', 'video', 'speech']
const limits = { image: 32 << 20, video: 128 << 20, speech: 16 << 20 }
const formats = {
  png: ['image', 'image/png', b => b.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))],
  jpg: ['image', 'image/jpeg', b => b[0] === 255 && b[1] === 216 && b[2] === 255],
  webp: ['image', 'image/webp', b => b.toString('ascii', 0, 4) === 'RIFF' && b.toString('ascii', 8, 12) === 'WEBP'],
  gif: ['image', 'image/gif', b => /^GIF8[79]a$/.test(b.toString('ascii', 0, 6))],
  bmp: ['image', 'image/bmp', b => b.toString('ascii', 0, 2) === 'BM'],
  heic: ['image', 'image/heic', b => /^ftyp(heic|heix|mif1)$/.test(b.toString('ascii', 4, 12))],
  ...Object.fromEntries(Object.entries(videoMimes).map(([ext, mime]) => [ext, ['video', mime, bytes => matchesVideo(bytes, ext)]])),
  wav: ['speech', 'audio/wav', b => b.toString('ascii', 0, 4) === 'RIFF' && b.toString('ascii', 8, 12) === 'WAVE'],
  mp3: ['speech', 'audio/mpeg', b => b.toString('ascii', 0, 3) === 'ID3' || (b[0] === 255 && (b[1] & 224) === 224)],
}
const imageTypes = Object.keys(formats).filter(ext => formats[ext][0] === 'image')
const imageExtension = bytes => imageTypes.find(ext => formats[ext][2](bytes))
const serviceId = /^[a-z0-9][a-z0-9._-]{0,79}$/
const resourceId = new RegExp('^([0-9a-f]{32})\\.(' + Object.keys(formats).join('|') + ')$')
const output = {
  schema: { type: 'object' },
  render: (_, result) => [{ type: 'text', text: JSON.stringify(result) }],
}
const fail = error => ({ ok: false, error })
const descriptions = {
  image: '根据提示生成一张图片，可引用本轮生成或从 relink_resources 查到的图片。',
  video: '生成一段视频，可用本轮生成或从 relink_resources 查到的图片作为首帧。等待任务完成，不要重复提交。',
  speech: '把指定文本合成为语音文件。仅在用户要求制作音频时使用，不要重复发送语音条。',
}

function resourceFile(root, id) {
  const match = typeof id === 'string' && resourceId.exec(id)
  if (!match) return null
  return { path: join(root, 'media-' + match[1], id), format: formats[match[2]] }
}

async function publish(root, kind, result, check, final) {
  const { bytes, ext } = result ?? {}
  const format = typeof ext === 'string' && Object.hasOwn(formats, ext) && formats[ext]
  if (!format || format[0] !== kind || !(bytes instanceof Uint8Array) ||
      bytes.length < 12 || bytes.length > limits[kind]) return fail('服务返回的格式或大小无效')
  const data = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  if (!format[2](data)) return fail('文件内容与格式不匹配')
  const id = randomUUID().replaceAll('-', '') + '.' + ext
  await mkdir(root, { recursive: true, mode: 0o700 })
  if (!final) {
    const archive = root + '-chat'
    await mkdir(archive, { recursive: true, mode: 0o700 })
    const path = join(archive, id)
    check()
    try {
      await writeFile(path, data, { mode: 0o600 })
      check()
      return { ok: true, resourceId: id, mime: format[1], size: data.length, inLibrary: false }
    } catch (error) {
      await rm(path, { force: true })
      throw error
    }
  }
  const temp = await mkdtemp(join(dirname(root), '.media-'))
  const destination = dirname(resourceFile(root, id).path)
  let published = false
  try {
    await writeFile(join(temp, id), data, { mode: 0o600 })
    check()
    await rename(temp, destination)
    published = true
    check()
    return { ok: true, resourceId: id, mime: format[1], size: data.length, inLibrary: true }
  } catch (error) {
    await rm(published ? destination : temp, { recursive: true, force: true })
    throw error
  }
}

export function installMediaServices(ctx, turns,
  root = process.env.RELINK_MEDIA_ROOT || join(resolveDshHome(), 'relink-media'), preferences) {
  const services = new Map()
  const snapshots = new WeakMap()
  const requests = new WeakMap()
  let version = 0
  let stopped = false
  function register({ id, label, capabilities, generate, available, modelMode, videoInput = false }) {
    if (stopped || typeof id !== 'string' || !serviceId.test(id) || services.has(id) ||
        typeof label !== 'string' || !label.trim() || label.length > 80 ||
        !Array.isArray(capabilities) || !capabilities.length || !capabilities.every(k => kinds.includes(k)) ||
        typeof generate !== 'function' || (available != null && typeof available !== 'function')) {
      throw new Error('无效或重复的媒体服务')
    }
    const lifetime = new AbortController()
    const entry = { info: { id, label, ...(modelMode && { modelMode }), ...(videoInput && { reference: 'video' }), capabilities: [...new Set(capabilities)] }, generate, available, lifetime }
    services.set(id, entry)
    version++
    return () => {
      if (services.get(id) !== entry) return
      services.delete(id)
      version++
      lifetime.abort()
    }
  }
  const turnOf = agent => {
    const turn = agent && turns.get(agent)
    return turn?.requestId ? turn : undefined
  }
  const profileOf = turn => turn === global ? undefined : preferences?.forWork(turn.work, turn.role?.id, turn.model)
  const library = resourceLibrary(root, turnOf, output, formats, limits, imageExtension, profileOf)
  // DSH asks for declarations at every model step. Reuse immutable definitions
  // and the turn's service list until providers or media switches change.
  function snapshot(turn) {
    const cached = snapshots.get(turn)
    const profile = profileOf(turn)
    const allowed = profile?.media
    const browse = !allowed || allowed.has('space') ? library.tool :
      allowed.size || profile.enabled('forms') ? library.mediaTool : null
    if (cached?.version === version && cached.allowed === allowed) {
      if (cached.browse === browse) return cached
      // Toggling forms alone changes the media browser, not the available providers.
      cached.definitions = browse ? [browse] : []
      cached.browse = browse
      return cached
    }
    const list = []
    const enabled = new Set()
    for (const { info, available } of services.values()) {
      if (available && !available(turn)) continue
      const capabilities = allowed ? info.capabilities.filter(k => allowed.has(k)) : info.capabilities
      if (!capabilities.length) continue
      list.push(capabilities.length === info.capabilities.length ? info : { ...info, capabilities })
      for (const kind of capabilities) enabled.add(kind)
    }
    const definitions = []
    if (browse) definitions.push(browse)
    if (!allowed || allowed.has('space')) definitions.push(library.publishSpace)
    if (list.length) definitions.push(catalog, ...kinds.filter(k => enabled.has(k)).map(k => tools[k]))
    const value = { version, allowed, browse, list, definitions }
    snapshots.set(turn, value)
    return value
  }

  async function generate(kind, args, { agent, signal, callId }) {
    signal.throwIfAborted()
    const turn = turnOf(agent)
    if (!turn || !callId) return fail('需要有效的对话请求')
    const service = services.get(args.serviceId)
    if (preferences && !preferences.forWork(turn.work, turn.role?.id, turn.model).media.has(kind)) {
      const name = {image:'图片生成',video:'视频生成',speech:'语音生成'}[kind]
      return fail(`请点输入框旁的「＋」→「工具箱」→「更多工具」→「${name}」，打开后再生成。`)
    }
    if (!service?.info.capabilities.includes(kind) || (service.available && !service.available(turn))) {
      return fail('服务不可用，请重新查询 list_services')
    }
    if (args.model !== undefined && (!service.info.modelMode || kind === 'speech')) return fail('此服务使用固定模型')
    if (args.model !== undefined && (typeof args.model !== 'string' || !args.model.trim())) return fail('模型 ID 无效')
    if (service.info.modelMode === 'required' && !args.model) return fail('密钥已保存。请在本次生成传入 model，无需重新填密钥。')
    if (!['final', 'preview', 'intermediate'].includes(args.purpose)) return fail('请标明用途，成品用 final，候选或试作用 preview')
    const input = kind === 'speech' ? args.text : args.prompt
    if (typeof input !== 'string' || !input.trim() || input.length > (kind === 'speech' ? 300 : 4000)) {
      return fail('生成内容为空或过长')
    }
    const reference = args.referenceId == null ? null : resourceFile(root, args.referenceId)
    const required = service.info.reference ?? 'image'
    if (required === 'video' && !reference) return fail('视频增强需要提供 MP4 资源')
    const listed = reference && library.reference(turn, args.referenceId, required)
    if (args.referenceId != null && (kind === 'speech' || reference?.format[0] !== required || !listed)) {
      return fail('参考资源格式不符或未在本轮列出')
    }
    let calls = requests.get(turn)
    if (!calls) requests.set(turn, calls = new Map())
    const previous = calls.get(callId)
    if (previous) return previous.service === service && previous.kind === kind &&
      previous.input === input && previous.model === args.model && previous.purpose === args.purpose && previous.referenceId === args.referenceId
      ? previous.result : fail('调用标识冲突')
    const active = AbortSignal.any([signal, service.lifetime.signal])
    const check = () => {
      active.throwIfAborted()
      if (turnOf(agent) !== turn || (service.available && !service.available(turn))) throw new Error('expired')
    }
    const result = (async () => {
      let image, videoInput
      if (reference) {
        const file = await library.current(listed)
        try {
          if ((await file.stat()).size > limits[required]) return fail('参考资源过大')
          const bytes = await file.readFile({ signal: active })
          if (required === 'video') {
            if (!formats.mp4[2](bytes)) return fail('需要 MP4 文件')
            videoInput = bytes
          } else {
            const ext = imageExtension(bytes)
            if (!ext) return fail('无法识别参考图格式')
            image = { bytes, mime: formats[ext][1] }
          }
        } finally { await file.close() }
      }
      check()
      const generated = await service.generate({ kind, input: input.trim(), image, videoInput, ...(args.model && {model:args.model}),
        requestId: turn.requestId, callId, signal: active }, turn)
      check()
      const saved = await publish(root, kind, generated, check, args.purpose === 'final')
      if (saved.inLibrary) library.invalidate(turn)
      if (saved.ok) {
        await library.generated(turn, saved, saved.inLibrary
          ? resourceFile(root, saved.resourceId).path : join(library.archive, saved.resourceId))
        if (args.purpose !== 'intermediate') {
          check()
          // The original remains playable if a full disk prevents a durable chat copy.
          if (saved.inLibrary) await turn.pinResource(saved.resourceId, active).catch(() => {
            saved.warning = '聊天副本保存失败，请保留资源库原件'
          })
          check()
          const id = randomBytes(9).toString('base64url')
          const media = turn.generatedMedia ??= new Map()
          media.set(id, { type:'media', id, kind, title: { image:'图片', video:'视频', speech:'语音' }[kind], options:[saved.resourceId] })
          saved.marker = '【富消息:' + id + '】'
        }
      }
      return saved
    })().catch(() => {
      signal.throwIfAborted()
      return fail(active.aborted ? '服务已停用' : '生成失败，请检查服务及参考图')
    })
    calls.set(callId, { service, kind, input, model:args.model, purpose: args.purpose, referenceId: args.referenceId, result })
    return result
  }

  const catalog = {
    name: 'list_services', description: '列出本轮可用的图片、视频与语音服务，生成时使用对应 id。',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    output,
    async execute(_, { agent, signal }) {
      signal.throwIfAborted()
      const turn = turnOf(agent)
      return { services: turn ? snapshot(turn).list : [], imageProfiles: preferences && !preferences.forWork(turn?.work, turn?.role?.id, turn?.model).enabled('image') ? [] : (await profiles()).imageProfiles }
    },
  }
  const tools = Object.fromEntries(kinds.map(kind => [kind, {
    name: 'generate_' + kind, description: descriptions[kind] + ' 先查 list_services。成品和预览自动显示在聊天里，可把返回的 marker 单独成段放在想展示的位置。不要发资源编号、路径或重复生成。需要用户选择时只发选择卡的 marker。',
    parameters: {
      type: 'object', additionalProperties: false,
      properties: {
        serviceId: { type: 'string', description: 'list_services 返回的服务 id' },
        purpose: { type: 'string', enum: ['final', 'preview', 'intermediate'],
          description: '用户直接要的成品（图片、视频、音频）选 final，自动保存到全局资源库。头像、封面、试音、候选和测试选 preview，仅在聊天显示。不展示的中间素材选 intermediate。' },
        ...(kind === 'speech' ? { text: { type: 'string', minLength: 1, maxLength: 300 } } : {
          model: { type:'string', minLength:1, maxLength:140, description:'仅本次生成使用。modelMode 为 required 必填、optional 可换，未标注则省略。' },
          prompt: { type: 'string', minLength: 1, maxLength: 4000 },
          referenceId: { type: 'string', description: '可选，本轮图片的 resourceId。服务标记 reference 为 video 时必填本轮 MP4 的 resourceId' },
        }),
      },
      required: ['serviceId', 'purpose', kind === 'speech' ? 'text' : 'prompt'],
    },
    output, execute: (args, execution) => generate(kind, args, execution),
  }]))
  const global = {}
  const visible = agent => {
    const turn = agent === undefined ? global : turnOf(agent)
    return turn ? snapshot(turn).definitions : []
  }
  const removeTools = ctx.tools.include({
    get: (name, agent) => visible(agent).find(tool => tool.name === name),
    getAll: visible,
  })
  const emptyProfiles = () => ({ imageProfiles: [], videoProfiles: [] })
  let profiles = emptyProfiles
  const removeCatalog = registerRelinkRpc(ctx.connection, 'relinkMedia/catalog', async args => {
    const agent = typeof args?.sessionId === 'string' ? ctx.agents.get(args.sessionId) : undefined
    const turn = args?.sessionId == null ? global : turnOf(agent)
    try {
      const data = await profiles()
      return { ok: true, value: { services: turn ? snapshot(turn).list : [], ...data } }
    } catch {
      return { ok: false, error: { code: 'media-profiles', message: '读取媒体服务失败' } }
    }
  })
  const removeFile = ctx.connection.fetch.register({
    path: '/api/relinkMedia/resource', methods: ['GET'], requestBody: 'buffered',
    async fetch(request) {
      const id = new URL(request.url).searchParams.get('id')
      const file = resourceFile(root, id)
      if (!file) return new Response(null, { status: 404 })
      let handle
      try {
        handle = await open(join(library.archive, id), 'r').catch(error => {
          if (error.code !== 'ENOENT') throw error
          return open(file.path, 'r')
        })
        const { size } = await handle.stat()
        const range = request.headers.get('range')
        const match = range && /^bytes=(\d+)-(\d*)$/.exec(range)
        const start = match ? Number(match[1]) : 0
        const end = match?.[2] ? Math.min(Number(match[2]), size - 1) : size - 1
        if (start > end || size > limits[file.format[0]]) {
          await handle.close()
          return new Response(null, { status: 416, headers: { 'content-range': 'bytes */' + size } })
        }
        return new Response(Readable.toWeb(handle.createReadStream({ start, end })), {
          status: match ? 206 : 200,
          headers: {
            'content-type': file.format[1], 'cache-control': 'private, no-store', 'x-content-type-options': 'nosniff',
            'accept-ranges': 'bytes', 'content-length': String(end - start + 1),
            ...(match ? { 'content-range': `bytes ${start}-${end}/${size}` } : {}),
          },
        })
      } catch {
        await handle?.close()
        return new Response(null, { status: 404 })
      }
    },
  })
  return {
    register, imageExtension, library,
    setProfiles(read) {
      profiles = read
      return () => { if (profiles === read) profiles = emptyProfiles }
    },
    async dispose() {
      stopped = true
      for (const entry of services.values()) entry.lifetime.abort()
      services.clear()
      version++
      await Promise.all([removeTools(), removeFile(), removeCatalog()])
    },
  }
}

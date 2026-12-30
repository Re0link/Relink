import { createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto'
import { mkdir, open, readdir, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { registerRelinkRpc } from './host-rpc.mjs'
import { includeScopedTool } from './scoped-tool.mjs'

export const stickerTool = 'relink_sticker_search'
const assetId = /^[a-f0-9]{32}$/
const proofPattern = /^[\w-]{22}$/
const maxImageMiB = 32
const maxImageBytes = maxImageMiB * 1024 * 1024
const guide = '用 relink_sticker_search 搜表情包。选中后将 marker 原样单独成段，前后各空一行。文件和目录名仅作标签。不合适就不发。'
const pageSize = 6
const ok = value => ({ ok: true, value })
const fail = (code, message) => ({ ok: false, error: { code: `stickers/${code}`, message } })
const tooLarge = fail('size', `单张表情包不能超过 ${maxImageMiB} MB`)
const unsupportedImage = fail('image', '请选择 PNG、JPG、GIF、WebP 或 BMP 图片')
const sizeError = new Error('Sticker exceeds the size limit')
const imageError = new Error('Unsupported sticker image')

function imageMime(bytes) {
  if (bytes.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex'))) return 'image/png'
  if (bytes.subarray(0, 3).equals(Buffer.from('ffd8ff', 'hex'))) return 'image/jpeg'
  if (/^GIF8[79]a$/.test(bytes.toString('ascii', 0, 6))) return 'image/gif'
  if (bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP') return 'image/webp'
  if (bytes.length >= 26 && bytes.toString('ascii', 0, 2) === 'BM') return 'image/bmp'
}

const searchName = value => value.normalize('NFKC').toLowerCase()

export async function installStickers(ctx, chatTurns, directory = join(resolveDshHome(), 'relink-stickers'),
  smartFor = () => false) {
  const indexes = join(directory, 'roles')
  const settings = join(indexes, 'settings.json')
  const libraries = new Map()
  // A reply must use the numbering it actually saw, even if the library changes mid-turn.
  const menus = new WeakMap()
  const owners = new Map()
  const retired = new Set()
  const validRole = id => typeof id === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(id) && !retired.has(id)
  const invalidRole = fail('role', '请选择有效角色')
  let enabled = true
  let writes = Promise.resolve()

  function enqueue(operation) {
    const next = writes.then(operation)
    writes = next.catch(() => {})
    return next
  }

  async function writeJson(path, data) {
    const temporary = join(directory, randomUUID() + '.tmp')
    try {
      await writeFile(temporary, JSON.stringify(data), { mode: 0o600 })
      await rename(temporary, path)
    } finally {
      await rm(temporary, { force: true })
    }
  }

  await mkdir(indexes, { recursive: true, mode: 0o700 })
  const files = await readdir(indexes)
  if (files.includes('settings.json')) enabled = JSON.parse(await readFile(settings, 'utf8')).enabled
  for (const file of files) {
    const roleId = /^role-([a-zA-Z0-9_-]{1,128})\.json$/.exec(file)?.[1]
    if (roleId) library(roleId, JSON.parse(await readFile(join(indexes, file), 'utf8')))
  }

  // Model steps only check the current role's index. Never enumerate assets
  // or allocate a library when probing tool availability.
  function turnFor(agent) {
    const turn = enabled && agent && chatTurns.get(agent)
    return turn?.stickers && libraries.get(turn.role?.id)?.hasItems() &&
      smartFor(turn.role.id, turn.work, turn.model) ? turn : undefined
  }

  const remove = [includeScopedTool(ctx.tools, {
    name: stickerTool,
    description: '仅列出表情包目录和候选图片。用户要资源库素材时请用 relink_resources。空参数浏览根目录，传入 folderId 打开指定文件夹。',
    parameters: {
      type: 'object',
      properties: {
        folderId: { type: 'string', description: '目录返回的文件夹 id。' },
        query: { type: 'string', maxLength: 120, description: '可选的文件名关键词。未指定文件夹时搜索整个图库。' },
        offset: { type: 'integer', minimum: 0, description: '翻页时使用上一页返回的 nextOffset。' },
      },
      additionalProperties: false,
    },
    output: {
      schema: {
        type: 'object',
        properties: {
          items: {
            type: 'array',
            items: {
              type: 'object',
              properties: { name: { type: 'string' }, marker: { type: 'string' } },
              required: ['name', 'marker'],
            },
          },
          folders: {
            type: 'array',
            items: {
              type: 'object',
              properties: { id: { type: 'string' }, name: { type: 'string' }, count: { type: 'integer' } },
              required: ['id', 'name', 'count'],
            },
          },
          nextOffset: { type: 'integer' },
        },
        required: ['items'],
      },
      render: (_, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute({ query = '', folderId, offset = 0 }, { agent, signal }) {
      signal.throwIfAborted()
      const turn = turnFor(agent)
      if (!turn) return { items: [] }
      return libraries.get(turn.role.id).search(turn.stickers, query, folderId, offset)
    },
  }, agent => !!turnFor(agent))]
  const api = (endpoint, handler) => remove.push(registerRelinkRpc(ctx.connection, `relinkStickers/${endpoint}`, async (args, signal) => {
    try {
      return await handler(args ?? {}, signal)
    } catch (error) {
      if (signal.aborted) throw error
      ctx.logger?.warn('Sticker storage: %s', error.message)
      return fail('storage', '无法读取或保存表情包')
    }
  }))
  api('settings', () => ok({ enabled }))
  api('setEnabled', args => enqueue(async () => {
    if (typeof args.enabled !== 'boolean') return fail('invalid', '无效的表情包开关')
    if (enabled !== args.enabled) {
      await writeJson(settings, { enabled: args.enabled })
      enabled = args.enabled
    }
    return ok({ enabled })
  }))
  for (const method of ['catalog', 'setSending', 'setFolder', 'removeFolder', 'rename', 'move', 'moveMany', 'upload', 'remove', 'removeMany']) {
    api(method, (args, signal) => validRole(args.roleId)
      ? library(args.roleId).handlers[method](args, signal)
      : invalidRole)
  }
  api('resolve', (args, signal) => {
    if (!enabled) return ok({})
    if (args.number === undefined) return libraries.get(owners.get(args.id))?.handlers.resolve(args, signal) ?? ok({})
    const { sessionId, requestId, number } = args
    if (typeof sessionId !== 'string' || !Number.isSafeInteger(number) || number < 1) return ok({})
    const turn = chatTurns.get(ctx.agents.get(sessionId))
    const scope = turn?.stickers
    if (!scope || scope.sessionId !== sessionId || scope.requestId !== requestId) return ok({})
    const id = menus.get(scope)?.ids[number - 1]
    if (!id || owners.get(id) !== turn.role.id) return ok({})
    return libraries.get(turn.role.id).handlers.resolve({ id }, signal, true)
  })
  api('deleteRole', ({ roleId }) => enqueue(async () => {
    if (retired.has(roleId)) return ok({})
    if (!validRole(roleId)) return invalidRole
    await libraries.get(roleId)?.purge()
    retired.add(roleId)
    libraries.delete(roleId)
    return ok({})
  }))
  remove.push(ctx.connection.fetch.register({
    path: '/api/relinkStickers/uploadBinary',
    methods: ['POST'],
    requestBody: 'streaming',
    async fetch(request) {
      const query = new URL(request.url).searchParams
      const roleId = query.get('roleId')
      if (!validRole(roleId)) return Response.json(invalidRole)
      let result
      try {
        result = Number(request.headers.get('content-length')) > maxImageBytes
          ? tooLarge
          : request.body
            ? await library(roleId).storeImage(query.get('filename'), request.body, query.get('folderId'), request.signal)
            : unsupportedImage
      } catch (error) {
        if (request.signal.aborted) throw error
        ctx.logger?.warn('Sticker storage: %s', error.message)
        result = fail('storage', '无法读取或保存表情包')
      }
      return Response.json(result, { headers: { 'cache-control': 'no-store' } })
    },
  }))

  remove.push(ctx.connection.fetch.register({
    path: '/api/relinkStickers/image',
    methods: ['GET'],
    requestBody: 'buffered',
    async fetch(request) {
      const id = new URL(request.url).searchParams.get('id')
      const asset = id && assetId.test(id) ? libraries.get(owners.get(id))?.asset(id) : undefined
      if (!asset) return new Response(null, { status: 404 })
      try {
        const file = await open(join(directory, id), 'r')
        return new Response(Readable.toWeb(file.createReadStream()), {
          headers: { 'content-type': asset.mime, 'cache-control': 'private, max-age=86400', 'x-content-type-options': 'nosniff' },
        })
      } catch (error) {
        if (error.code !== 'ENOENT') ctx.logger?.warn('Sticker image: %s', error.message)
        return new Response(null, { status: 404 })
      }
    },
  }))
  return {
    enabled: () => enabled,
    forCreator: roleId => validRole(roleId) ? library(roleId) : undefined,
    guideFor(agent) {
      if (!enabled) return ''
      const turn = chatTurns.get(agent)
      const scope = turn?.stickers
      const lib = libraries.get(turn?.role?.id)
      if (!scope || !lib?.hasItems()) return ''
      if (smartFor(turn.role.id, turn.work, turn.model)) return guide
      if (turn.work) return ''
      if (!menus.has(scope)) menus.set(scope, lib.choices())
      return menus.get(scope).text
    },
    async dispose() {
      await Promise.all(remove.map(dispose => dispose()))
      await writes
    },
  }

  function library(roleId, catalog = null) {
    if (libraries.has(roleId)) return libraries.get(roleId)
    const index = join(indexes, 'role-' + roleId + '.json')
    catalog ??= { secret: randomBytes(32).toString('hex'), assets: {} }
    const update = operation => enqueue(() => retired.has(roleId) ? invalidRole : operation())
    const handlers = {}
    const api = (name, handler) => { handlers[name] = handler }
    const key = Buffer.from(catalog.secret, 'hex')
    // Prompt preparation runs on every model step. Only changes to ids or labels
    // invalidate the full list, never moving a file or saving its first reference.
    let menu
    function choices() {
      if (menu) return menu
      const ids = []
      const names = []
      for (const { id, name } of entries.values()) {
        ids.push(id)
        names.push(ids.length + ':' + JSON.stringify(name))
      }
      menu = { ids, text: '普通表情包可直接发（名称仅作标签）。按编号另起一段，如【表情包:1】，前后各空一行。不合适就不发。\n' + names.join('、') }
      return menu
    }
    const entries = new Map()
    const byFolder = new Map()
    for (const [id, asset] of Object.entries(catalog.assets)) updateEntry(id, asset)

    function updateEntry(id, asset) {
      if (asset) owners.set(id, roleId)
      else owners.delete(id)
      const previous = entries.get(id)
      if (previous?.name !== asset?.name || asset?.removed) menu = undefined
      const folderId = asset?.folderId ?? null
      if (previous && (!asset || asset.removed || previous.folderId !== folderId)) {
        byFolder.get(previous.folderId).delete(id)
      }
      if (!asset || asset.removed) {
        entries.delete(id)
        return
      }
      const search = previous?.name === asset.name ? previous.search : searchName(asset.name)
      const item = { id, name: asset.name, search, folderId }
      if (!byFolder.has(folderId)) byFolder.set(folderId, new Map())
      byFolder.get(folderId).set(id, item)
      entries.set(id, item)
    }

    const folderExists = id => typeof id === 'string' && assetId.test(id) && Object.hasOwn(catalog.folders ?? {}, id)
    const folderSize = id => byFolder.get(id)?.size ?? 0
    const describeEntry = ({ id, name, folderId }) => ({ id, name, ...(folderId ? { folderId } : {}) })

    async function save(next, changedEntries = []) {
      await writeJson(index, next)
      for (const id of changedEntries) updateEntry(id, next.assets[id])
      catalog = next
    }

    const proofOf = (session, request, id) => createHmac('sha256', key)
      .update(JSON.stringify([session, request, id])).digest().subarray(0, 16).toString('base64url')
    function search(turn, query, folderId, offset) {
      if (folderId !== undefined && !folderExists(folderId)) return { items: [] }
      const terms = searchName(query).trim().split(/\s+/).filter(Boolean)
      let remaining = offset
      const items = []
      const folders = []
      const page = more => ({
        items,
        ...(folders.length ? { folders } : {}),
        ...(more ? { nextOffset: offset + pageSize } : {}),
      })
      if (!terms.length && folderId === undefined) {
        for (const [id, name] of Object.entries(catalog.folders ?? {})) {
          const count = folderSize(id)
          if (remaining > 0) { remaining--; continue }
          if (folders.length === pageSize) return page(true)
          folders.push({ id, name, count })
        }
      }
      const scope = terms.length && folderId === undefined
        ? entries.values()
        : byFolder.get(folderId ?? null)?.values() ?? []
      for (const { id, name, search } of scope) {
        if (!terms.every(term => search.includes(term))) continue
        if (remaining > 0) { remaining--; continue }
        if (items.length + folders.length === pageSize) return page(true)
        items.push({ name, marker: `【表情包:${id}:${proofOf(turn.sessionId, turn.requestId, id)}】` })
      }
      return page(false)
    }

    api('setSending', ({ allow }) => update(async () => {
      if (typeof allow !== 'boolean') return fail('invalid', '无效的表情包开关')
      if (allow !== (catalog.allow !== false)) await save({ ...catalog, allow })
      return ok({ allow })
    }))
    api('catalog', () => ok({
      enabled, allow: catalog.allow !== false, smart: smartFor(roleId, false),
      folders: Object.entries(catalog.folders ?? {}).map(([id, name]) => ({ id, name })),
      items: [...entries.values()].map(describeEntry),
    }))
    api('setFolder', ({ id, name }) => update(async () => {
      const label = typeof name === 'string' ? name.trim() : ''
      if (!label || label.length > 40) return fail('folder-name', '文件夹名称需要 1 至 40 个字')
      if (id !== undefined && !folderExists(id)) return fail('folder', '文件夹不存在')
      const key = id ?? randomUUID().replaceAll('-', '')
      const folders = catalog.folders ?? {}
      if (Object.entries(folders).some(([other, value]) => other !== key && searchName(value) === searchName(label))) {
        return fail('folder-name', '已有同名文件夹')
      }
      if (folders[key] !== label) await save({ ...catalog, folders: { ...folders, [key]: label } })
      return ok({ id: key, name: label })
    }))
    api('removeFolder', ({ id, withContents }) => update(async () => {
      if (!folderExists(id)) return ok({})
      const ids = [...(byFolder.get(id)?.keys() ?? [])]
      if (ids.length && withContents !== true) return fail('folder-in-use', '请先移出文件夹中的图片')
      const folders = { ...catalog.folders }
      delete folders[id]
      await removeAssets(ids, folders)
      byFolder.delete(id)
      return ok({})
    }))
    const changed = (item, before) => before && (!item || before.name !== item.name || before.folderId !== item.folderId)
    api('rename', ({ id, name, before }) => update(async () => {
      const item = entries.get(id)
      if (changed(item,before)) return fail('conflict','表情包已变化')
      if (!item) return fail('image', '图片已从图库移除')
      const label = typeof name === 'string' ? name.trim() : ''
      if (!label || label.length > 120) return fail('image-name', '表情包名称需要 1 至 120 个字')
      if (label !== item.name) {
        await save({ ...catalog, assets: { ...catalog.assets, [id]: { ...catalog.assets[id], name: label } } }, [id])
      }
      return ok(describeEntry(entries.get(id)))
    }))
    api('move', ({ id, folderId, before }) => update(async () => {
      if (changed(entries.get(id),before)) return fail('conflict','表情包已变化')
      const result = await moveAssets([id], folderId)
      return result.ok ? ok(result.value.items[0]) : result
    }))
    api('moveMany', ({ ids, folderId }) => update(() => moveAssets(ids, folderId)))

    async function moveAssets(ids, folderId) {
      if (!Array.isArray(ids) || !ids.length || ids.some(id => !entries.has(id))) {
        return fail('image', '图片已从图库移除')
      }
      if (folderId !== null && !folderExists(folderId)) return fail('folder', '文件夹不存在')
      const unique = [...new Set(ids)]
      const changed = unique.filter(id => entries.get(id).folderId !== folderId)
      if (changed.length) {
        const assets = { ...catalog.assets }
        for (const id of changed) {
          const { folderId: _, ...asset } = assets[id]
          assets[id] = folderId ? { ...asset, folderId } : asset
        }
        await save({ ...catalog, assets }, changed)
      }
      return ok({ items: unique.map(id => describeEntry(entries.get(id))) })
    }
    api('upload', ({ filename, data, folderId = null }, signal) => {
      if (typeof data !== 'string') return unsupportedImage
      if (data.length > 4 * Math.ceil(maxImageBytes / 3)) return tooLarge
      const bytes = Buffer.from(data, 'base64')
      return storeImage(filename, [bytes], folderId, signal)
    })

    async function storeImage(filename, chunks, folderId, signal) {
      if (folderId !== null && !folderExists(folderId)) return fail('folder', '文件夹不存在')
      const name = typeof filename === 'string' ? filename.replace(/\.[^.]+$/, '').trim().slice(0, 120) : ''
      const id = randomUUID().replaceAll('-', '')
      const path = join(directory, id)
      const header = Buffer.alloc(26)
      let mime
      let committed = false

      // Read only the format header and count bytes as they pass through.
      // Large images never enter the catalog until the original file is complete.
      async function* inspect() {
        let headerLength = 0
        let size = 0
        for await (const chunk of chunks) {
          size += chunk.byteLength
          if (size > maxImageBytes) throw sizeError
          if (headerLength < header.length) {
            const bytes = Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength)
            headerLength += bytes.copy(header, headerLength)
            if (headerLength === header.length) {
              mime = imageMime(header)
            }
          }
          if (mime || headerLength < header.length) yield chunk
        }
        mime ??= imageMime(header.subarray(0, headerLength))
        if (!mime) throw imageError
      }

      await mkdir(indexes, { recursive: true, mode: 0o700 })
      const file = await open(path, 'wx', 0o600)
      try {
        await pipeline(inspect(), file.createWriteStream(), { signal })
        return await update(async () => {
          signal.throwIfAborted()
          if (folderId !== null && !folderExists(folderId)) return fail('folder', '文件夹不存在')
          const asset = { name: name || '表情包', mime, ...(folderId ? { folderId } : {}) }
          await save({ ...catalog, assets: { ...catalog.assets, [id]: asset } }, [id])
          committed = true
          return ok(describeEntry(entries.get(id)))
        })
      } catch (error) {
        if (error === sizeError) return tooLarge
        if (error === imageError) return unsupportedImage
        throw error
      } finally {
        await file.close()
        if (!committed) await rm(path, { force: true })
      }
    }
    api('remove', ({ id }) => update(async () => {
      if (entries.has(id)) await removeAssets([id])
      return ok({})
    }))
    api('removeMany', ({ ids }) => update(async () => {
      if (!Array.isArray(ids)) return fail('image', '无效的表情包选择')
      const active = [...new Set(ids)].filter(id => entries.has(id))
      if (active.length) await removeAssets(active)
      return ok({})
    }))

    async function removeAssets(ids, folders = catalog.folders) {
      const assets = { ...catalog.assets }
      for (const id of ids) {
        if (assets[id].referenced) assets[id] = { ...assets[id], removed: true }
        else delete assets[id]
      }
      await save({ ...catalog, folders, assets }, ids)
      for (const id of ids) {
        if (assets[id]) continue
        await rm(join(directory, id), { force: true }).catch(error => {
          ctx.logger?.warn('Sticker cleanup: %s', error.message)
        })
      }
    }
    api('resolve', ({ sessionId, requestId, id, proof }, signal, fromMenu = false) => update(async () => {
      const item = typeof id === 'string' && assetId.test(id) ? catalog.assets[id] : undefined
      if (!enabled || !item || item.removed || catalog.allow === false) return ok({})
      if (!fromMenu && (typeof sessionId !== 'string' || typeof requestId !== 'string' ||
          typeof proof !== 'string' || !proofPattern.test(proof) ||
          !timingSafeEqual(Buffer.from(proof), Buffer.from(proofOf(sessionId, requestId, id))))) return ok({})
      signal.throwIfAborted()
      // Only the first confirmed message retains this image after library deletion.
      if (!item.referenced) {
        await save({ ...catalog, assets: { ...catalog.assets, [id]: { ...item, referenced: true } } })
      }
      return ok({ id })
    }))

    async function purge() {
      await rm(index, { force: true })
      for (const id of Object.keys(catalog.assets)) {
        owners.delete(id)
        await rm(join(directory, id), { force: true }).catch(error => ctx.logger?.warn('Sticker cleanup: %s', error.message))
      }
    }

    const instance = { handlers, storeImage, search, choices, hasItems: () => catalog.allow !== false && entries.size > 0, asset: id => catalog.assets[id],
      describe: id => entries.has(id) ? describeEntry(entries.get(id)) : undefined,
      folderName: id => folderExists(id) ? catalog.folders[id] : undefined, purge }
    libraries.set(roleId, instance)
    return instance
  }
}

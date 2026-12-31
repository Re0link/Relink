import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { Context } from '@deepseek-ai/cordis'
import { setTimeout as delay } from 'node:timers/promises'
import { mkdtemp, readdir, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { openChatMirror, RemoteStreamCarrierError } from './chat-mirror.mjs'
import { approvalCommand, trackDelegation } from './chat-host.mjs'
import { MessageReactions, PortraitReactions, portraitGuide, scanPortraitText } from './portrait-reactions.mjs'
import { ChatMarkdown } from './chat-markdown.mjs'
import { initializeLocalProfile, updateProfilePatch } from './profile-patch.mjs'
import { deliverFlutterFrame, waitForFlutterFrame, turnProcessAlwaysOpen } from './lib/dsh-headless.mjs'
import { installVoiceOutput, voiceOutputGuide, voiceProfile } from './voice-output.mjs'
import { installStickers, stickerTool } from './stickers.mjs'
import { installRichMessages, richCardTool } from './rich-messages.mjs'
import { installCoDraw } from './co-draw.mjs'

const baseRequire = createRequire(import.meta.resolve('@deepseek-ai/dsh-base'))
const { ToolsService } = baseRequire('@deepseek-ai/dsh-tools')
const { NativeToolRegistry, ToolStep } = baseRequire('@deepseek-ai/dsh-tools/pipeline')
const toolCtx = new Context()
toolCtx.provide('systemPrompt', { tools() {} })
const tools = new ToolsService(toolCtx)
const detachRoot = tools.setRoot(new NativeToolRegistry())
function declared(name, agent) {
  const step = ToolStep.capture(tools, agent)
  const selected = step.declarations.filter(tool => tool.name === name)
  assert.ok(selected.length <= 1)
  assert.equal(tools.get(name, agent), selected[0])
  return selected.length === 1
}

const richDirectory = await mkdtemp(join(tmpdir(), 'relink-rich-test-'))
const richRoutes = new Map()
const richAgent = {}
const richTurn = { requestId: 'reply-one', cards: new Map() }
const richRoles = new WeakMap([[richAgent, { richMessages: richTurn }]])
const richCtx = {
  agents: { get: id => id === 'room' ? richAgent : undefined },
  tools,
  connection: { fetch: { register(route) {
    richRoutes.set(route.path, route)
    return () => richRoutes.delete(route.path)
  } } },
}
const richCall = async (endpoint, args = {}) => {
  const method = `relinkRich/${endpoint}`
  const path = `/api/${method}`
  const req = new Request(`http://localhost${path}`, {
    method: 'POST', body: JSON.stringify({ type: 'client-request', method, rpcId: 'rich', payload: { args } }),
  })
  return (await (await richRoutes.get(path).fetch(req)).json()).result
}
await writeFile(join(richDirectory, 'settings.json'), JSON.stringify({
  enabled: false,
  templates: {
    gift: { id: 'gift', name: '礼物', description: '送一份聊天里的虚拟礼物', action: 'reveal' },
  },
}))
let richPlugin = await installRichMessages(richCtx, richRoles, richDirectory)
try {
  const definition = tools.get(richCardTool)
  const exec = { agent: richAgent, signal: new AbortController().signal }
  assert.equal(definition.name, richCardTool)
  assert.equal(declared(richCardTool, richAgent), false)
  assert.equal(richPlugin.guideFor(richAgent), '')
  assert.equal((await richCall('setEnabled', { enabled: true })).ok, true)
  assert.deepEqual((await richCall('settings')).value.templates, [])
  assert.equal(richPlugin.canSend(), false)
  assert.equal(declared(richCardTool, richAgent), false)
  assert.equal(richPlugin.guideFor(richAgent), '')
  assert.equal((await richCall('setTemplateActive', { id: 'listen', active: true })).ok, false)
  assert.equal((await richCall('addTemplate', { id: 'redpacket' })).value.template.active, true)
  assert.equal(richPlugin.canSend(), true)
  assert.deepEqual((await definition.execute({}, exec)).templates.map(t => t.id), ['redpacket'])
  await assert.rejects(definition.execute({ templateId: 'listen', title: '测试' }, exec), /启用的模板/)
  assert.equal(declared(richCardTool, richAgent), true)
  assert.equal(declared(richCardTool, {}), false)
  assert.match(richPlugin.guideFor(richAgent), /relink_rich_card/)
  assert.deepEqual((await richCall('settings')).value.templates.map(({ id }) => id), ['redpacket'])
  const catLine = { tool: 'pen', color: 0x2b2b33, width: 3, points: [[0.31, 0.44], [0.37, 0.26]] }
  await assert.rejects(definition.execute({ templateId: 'draw', title: '一起画吧', strokes: [catLine] }, exec), /启用的模板/)
  assert.equal((await richCall('addTemplate', { id: 'draw' })).value.template.action, 'co-draw')
  assert.equal((await richCall('addTemplate', { id: 'draw' })).ok, true)
  assert.equal((await richCall('settings')).value.templates.filter(({ id }) => id === 'draw').length, 1)
  assert.deepEqual((await definition.execute({}, exec)).templates.find(t => t.id === 'draw').fields, ['strokes'])
  await assert.rejects(definition.execute({ templateId: 'draw', title: '画吧', strokes: [{ ...catLine, tool: 'eraser' }] }, exec), /笔迹格式/)
  const drawing = await definition.execute({ templateId: 'draw', title: '一起画吧', note: '这是一只小猫', strokes: [catLine] }, exec)
  const drawRef = { sessionId: 'room', requestId: richTurn.requestId, id: drawing.marker.slice(5, -1) }
  assert.deepEqual((await richCall('resolve', drawRef)).value.message.drawing, { note: '这是一只小猫', strokes: [catLine] })
  await richCall('hideTemplate', { id: 'draw' })
  assert.equal((await definition.execute({}, exec)).templates.some(t => t.id === 'draw'), false)
  richTurn.cards.clear()
  await assert.rejects(definition.execute({ templateId: 'gift', title: '一束花' }, exec), /启用的模板/)
  const html = '<strong>{{title}}</strong>'
  const { value: { template } } = await richCall('saveTemplate', {
    name: '旅行纪念卡', description: '记录故事里的地点', html,
    pendingStatus: '正在找照片',
  })
  assert.deepEqual((await definition.execute({}, exec)).templates.map(({ id }) => id), ['redpacket', template.id])
  assert.equal((await richCall('addTemplate', { id: 'listen' })).ok, false)
  assert.equal((await richCall('saveTemplate', {
    name: '测试', description: '', html, action: 'listen-together',
  })).ok, false)
  assert.equal(richTurn.cards.size, 0)
  assert.equal(JSON.stringify(await definition.execute({}, exec)).includes(html), false)
  const { marker, pendingStatus } = await definition.execute({ templateId: template.id, title: '雨里的车站', note: '第一站' }, exec)
  assert.equal(pendingStatus, '正在找照片')
  assert.match(marker, /^【富消息:[\w-]{12}】$/)
  const id = marker.slice(5, -1)
  const reference = { sessionId: 'room', requestId: richTurn.requestId, id }
  assert.deepEqual((await richCall('resolve', { ...reference, requestId: 'reply-two' })).value, {})
  assert.deepEqual((await richCall('resolve', { ...reference, sessionId: 'another-room' })).value, {})
  assert.deepEqual((await richCall('resolve', reference)).value.message, {
    type: 'html-card', id, templateId: template.id, name: '旅行纪念卡',
    title: '雨里的车站', note: '第一站', action: 'none',
  })
  assert.equal((await richCall('template', { id: 'gift' })).value.template.name, '礼物')
  const editedPacket = await richCall('saveTemplate', {
    id: 'redpacket', name: '红包', description: '安慰对方时送', html,
  })
  assert.equal(editedPacket.value.template.action, 'red-packet')
  assert.equal(editedPacket.value.template.example, '买杯热奶茶，别冻着')
  assert.equal((await definition.execute({}, exec)).templates.find(t => t.id === 'redpacket').description, '安慰对方时送')
  assert.deepEqual((await definition.execute({}, exec)).templates[0].fields, ['amount'])
  const packet = await definition.execute({ templateId: 'redpacket', title: '带一杯你喜欢的奶茶', amount: '18.5' }, exec)
  assert.equal(packet.templateName, '红包')
  assert.equal(Object.hasOwn(packet, 'pendingStatus'), false)
  const resolvedPacket = await richCall('resolve', { ...reference, id: packet.marker.slice(5, -1) })
  assert.equal(resolvedPacket.value.message.title, '带一杯你喜欢的奶茶')
  assert.equal(resolvedPacket.value.message.amount, '18.50')
  assert.equal((await richCall('setTemplateActive', { id: 'redpacket', active: false })).ok, true)
  assert.equal((await richCall('settings')).value.templates.find(t => t.id === 'redpacket').active, false)
  assert.deepEqual((await definition.execute({}, exec)).templates.map(({ id }) => id), [template.id])
  await assert.rejects(definition.execute({ templateId: 'redpacket', title: '祝福', amount: '18' }, exec))
  assert.deepEqual((await richCall('resolve', { ...reference, id: packet.marker.slice(5, -1) })).value, {})
  assert.equal((await richCall('template', { id: 'redpacket' })).value.template.html, html)
  await richCall('setTemplateActive', { id: template.id, active: false })
  assert.equal(declared(richCardTool, richAgent), false)
  assert.equal(richPlugin.guideFor(richAgent), '')
  await richCall('setEnabled', { enabled: false })
  assert.equal(declared(richCardTool, richAgent), false)
  assert.equal(richPlugin.guideFor(richAgent), '')
  assert.deepEqual((await richCall('resolve', reference)).value, {})
  await richPlugin.dispose()
  richPlugin = await installRichMessages(richCtx, richRoles, richDirectory)
  assert.equal(richPlugin.enabled(), false)
  const { active: savedActive, ...savedTemplate } = template
  assert.equal(savedActive, true)
  assert.deepEqual((await richCall('template', { id: template.id })).value.template, savedTemplate)
  assert.equal((await richCall('settings')).value.templates.find(t => t.id === 'redpacket').active, false)
  await richPlugin.dispose()
  const freshDirectory = join(richDirectory, 'fresh')
  richPlugin = await installRichMessages(richCtx, richRoles, freshDirectory)
  assert.deepEqual((await richCall('settings')).value, { enabled: false, templates: [] })
  await richCall('setEnabled', { enabled: true })
  assert.equal(declared(richCardTool, richAgent), false)
  await richCall('addTemplate', { id: 'draw' })
  const selected = tools.get(richCardTool, richAgent)
  for (let i = 0; i < 10; i++) {
    assert.equal(declared(richCardTool, richAgent), true)
    assert.equal(tools.get(richCardTool, richAgent), selected)
    assert.equal(declared(richCardTool, {}), false)
  }
  await richCall('setEnabled', { enabled: false })
  assert.equal(declared(richCardTool, richAgent), false)
  assert.equal(richPlugin.guideFor(richAgent), '')
  await assert.rejects(selected.execute({}, exec), /互动卡片已关闭/)
  await richCall('setEnabled', { enabled: true })
  assert.equal(tools.get(richCardTool, richAgent), selected)
  assert.deepEqual((await selected.execute({}, exec)).templates.map(t => t.id), ['draw'])
  await richPlugin.dispose()
  const file = join(freshDirectory, 'settings.json')
  const saved = JSON.parse(await readFile(file, 'utf8'))
  saved.addedTemplates.push('listen')
  for (const id of ['listen', '0123456789abcdef']) {
    saved.templates[id] = { id, name: '测试', html, action: id === 'listen' ? 'reveal' : 'listen-together' }
  }
  await writeFile(file, JSON.stringify(saved))
  richPlugin = await installRichMessages(richCtx, richRoles, freshDirectory)
  for (const id of Object.keys(saved.templates)) assert.deepEqual((await richCall('template', { id })).value, {})
  assert.deepEqual((await tools.get(richCardTool, richAgent).execute({}, exec)).templates.map(t => t.id), ['draw'])
  assert.deepEqual((await richCall('settings')).value.templates.map(t => t.id), ['draw'])
  await richCall('hideTemplate', { id: 'draw' })
  assert.deepEqual((await richCall('settings')).value.templates, [])
  assert.equal(richPlugin.canSend(), false)
} finally {
  await richPlugin.dispose()
  await rm(richDirectory, { recursive: true, force: true })
}

let modelCalls = 0
let drawingEnabled = true
let drawingMode = 'tool'
let drawingModalities
let savedPreviews = 0
let rejectDrawingPreview = false
let expectedImage = false
const previewRef = { attachmentId: 'test-board-preview', mediaType: 'image/png' }
const relayContext = {
  connection: richCtx.connection,
  agents: { get: id => id === 'room' ? { model: { current: () => ({ provider: 'synthetic', model: 'fixture', reasoningEffort: 'high' }) } } : undefined },
  get: name => name === 'attachments' ? { async saveImage({ data, mediaType }) {
    savedPreviews++
    assert.equal(mediaType, 'image/png')
    assert.equal(data.length, 68)
    if (rejectDrawingPreview) throw new Error('Cannot prepare drawing preview')
    return previewRef
  } } : undefined,
  llm: { async resolveModelInfo() { return { inputModalities: drawingModalities } }, async prepareCall(route, signal, configure) {
    assert.deepEqual(route, { provider: 'synthetic', model: 'fixture' })
    assert.equal(signal.aborted, false)
    const reasoning = drawingMode === 'plain' ? undefined : { efforts: [{ id: 'off' }, { id: 'high' }], defaultEffort: 'high' }
    const config = { ...route, ...configure({}, { reasoning, defaultMaxTokens: 8192 }) }
    return { config, inputModalities: drawingModalities, async *stream(options) {
      modelCalls++
      assert.equal(options.reasoningEffort, reasoning ? 'off' : undefined)
      assert.equal(options.maxTokens, 4096)
      assert.equal(JSON.parse(options.messages[0].content[0].text).strokes[0].mine, true)
      assert.deepEqual(options.messages[0].content.slice(1), expectedImage ? [{ type: 'image', attachment: previewRef }] : [])
      assert.equal(options.tools[0].name, 'relink_draw_strokes')
      const drawing = '{"note":"续画完成","strokes":[{"tool":"pen","color":44232,"width":3,"points":[[0.1,0.4],[0.2,0.3]]}]}'
      if (drawingMode === 'tool') {
        yield { type: 'reasoning-delta', index: 0, text: '模型思考不属于画作内容' }
        yield { type: 'block-end', index: 1, block: { type: 'tool-call', id: 'draw-1', name: 'relink_draw_strokes', arguments: drawing } }
        yield { type: 'finish', reason: { kind: 'tool-calls' } }
      } else if (drawingMode === 'plain') {
        yield { type: 'text-delta', index: 0, text: `画好了。\n\`\`\`json\n${drawing}\n\`\`\`` }
        yield { type: 'finish', reason: { kind: 'stop' } }
      } else if (drawingMode === 'truncated') {
        yield { type: 'text-delta', index: 0, text: drawing.slice(0, 45) }
        yield { type: 'finish', reason: { kind: 'max-tokens' } }
      } else {
        yield { type: 'finish', reason: { kind: 'error', failure: { status: 401, code: 'ACCOUNT_SIGN_IN_REQUIRED' } } }
      }
    } }
  } },
}
const stopDrawing = installCoDraw(relayContext, () => drawingEnabled)
try {
  const callDraw = async (method, args) => {
    const endpoint = `/api/${method}`
    return (await (await richRoutes.get(endpoint).fetch(new Request(`http://localhost${endpoint}`, {
      method: 'POST', body: JSON.stringify({ type: 'client-request', method, rpcId: 'draw', payload: { args } }),
    }))).json()).result
  }
  const callRelay = args => callDraw('relinkCoDraw/relay', args)
  const canSee = () => callDraw('relinkCoDraw/capability', { sessionId: 'room' })
  const request = { sessionId: 'room', role: '角色', description: '', note: '一起画', strokes: [
    { tool: 'pen', color: 0x2b2b33, width: 3, points: [[0.31, 0.44], [0.37, 0.26]], mine: true },
  ], previewPng: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jP1sAAAAASUVORK5CYII=' }
  assert.equal((await canSee()).value.image, false)
  assert.equal((await callRelay(request)).value.note, '续画完成')
  assert.equal(savedPreviews, 0)
  drawingModalities = ['text', 'image']
  assert.equal((await canSee()).value.image, true)
  expectedImage = true
  assert.equal((await callRelay(request)).value.note, '续画完成')
  assert.equal(savedPreviews, 1)
  rejectDrawingPreview = true
  expectedImage = false
  assert.equal((await callRelay(request)).value.note, '续画完成')
  assert.equal(savedPreviews, 2)
  drawingModalities = ['text']
  assert.equal((await canSee()).value.image, false)
  drawingMode = 'plain'
  assert.equal((await callRelay(request)).value.strokes.length, 1)
  drawingMode = 'truncated'
  assert.equal((await callRelay(request)).error.code, 'coDraw/truncated')
  drawingMode = 'auth'
  assert.equal((await callRelay(request)).error.code, 'coDraw/auth')
  drawingEnabled = false
  assert.equal((await callRelay(request)).error.code, 'coDraw/disabled')
  assert.equal(modelCalls, 6)
} finally {
  await stopDrawing()
}

const stickerDirectory = await mkdtemp(join(tmpdir(), 'relink-stickers-test-'))
const stickerRoutes = new Map()
const stickerAgent = {}
const stickerTurn = { sessionId: 'sticker-session', requestId: 'sticker-turn' }
const stickerRoles = new WeakMap([[stickerAgent, { role: { id: 'alice' }, stickers: stickerTurn }]])
const stickerContext = {
  agents: new Map([[stickerTurn.sessionId, stickerAgent]]),
  tools,
  connection: { fetch: { register(route) {
    stickerRoutes.set(route.path, route)
    return () => stickerRoutes.delete(route.path)
  } } },
}
const smartRoles = new Set()
let stickers = await installStickers(stickerContext, stickerRoles, stickerDirectory, id => smartRoles.has(id))
const stickerRpc = async (endpoint, args = {}) => {
  if (!['settings', 'setEnabled', 'resolve'].includes(endpoint)) args = { roleId: 'alice', ...args }
  const method = `relinkStickers/${endpoint}`
  const path = `/api/${method}`
  const request = new Request(`http://localhost${path}`, {
    method: 'POST', body: JSON.stringify({ type: 'client-request', method, rpcId: 'stickers', payload: { args } }),
  })
  const result = (await (await stickerRoutes.get(path).fetch(request)).json()).result
  assert.equal(result.ok, true, JSON.stringify(result))
  return result.value
}
const readStickerImage = id => {
  const path = '/api/relinkStickers/image'
  return stickerRoutes.get(path).fetch(new Request(`http://localhost${path}?id=${id}`))
}
const uploadStickerBinary = async (filename, body, headers) => {
  const path = '/api/relinkStickers/uploadBinary'
  const route = stickerRoutes.get(path)
  assert.equal(route.requestBody, 'streaming')
  const request = new Request(`http://localhost${path}?${new URLSearchParams({ filename, roleId: 'alice' })}`, {
    method: 'POST', body, headers, duplex: 'half',
  })
  return (await route.fetch(request)).json()
}
try {
  const definition = tools.get(stickerTool)
  const signal = new AbortController().signal
  const { agent } = { agent: stickerAgent }
  const exec = { agent, signal }
  const image = 'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'
  assert.equal(definition.name, stickerTool)
  assert.equal((await stickerRpc('catalog')).allow, true)
  assert.equal((await stickerRpc('catalog')).enabled, true)
  assert.equal((await stickerRpc('catalog')).smart, false)
  const roleId = 'labels'
  const library = stickers.forCreator(roleId)
  const turn = { role: { id: roleId }, stickers: { sessionId: 'labels', requestId: 'initial' } }
  const labelsAgent = {}
  stickerContext.agents.set('labels', labelsAgent)
  stickerRoles.set(labelsAgent, turn)
  assert.equal(stickers.guideFor(labelsAgent), '')
  const items = []
  for (let i = 1; i <= 40; i++) {
    const filename = i <= 2 ? '委屈巴巴.gif' : '开心猫猫' + i + '.gif'
    items.push(await stickerRpc('upload', { roleId, filename, data: image }))
  }
  const snapshots = new Set()
  for (let i = 0; i < 10; i++) {
    turn.stickers = { sessionId: 'labels', requestId: 'labels-' + i }
    const text = stickers.guideFor(labelsAgent)
    assert.match(text, /1:"委屈巴巴"、2:"委屈巴巴"/)
    assert.match(text, /40:"开心猫猫40"/)
    assert.match(text, /普通表情包可直接发/)
    assert.doesNotMatch(text, /relink_sticker_search|\.gif/)
    assert.equal(text, stickers.guideFor(labelsAgent))
    snapshots.add(library.choices())
  }
  assert.equal(snapshots.size, 1)
  assert.equal(declared(stickerTool, labelsAgent), false)
  await stickerRpc('setEnabled', { enabled: false })
  assert.equal(stickers.guideFor(labelsAgent), '')
  assert.deepEqual(await stickerRpc('resolve', { ...turn.stickers, number: 2 }), {})
  await stickerRpc('setEnabled', { enabled: true })
  const choose = (number, extra) => stickerRpc('resolve', { ...turn.stickers, number, ...extra })
  assert.deepEqual(await choose(2, { sessionId: 'foreign' }), {})
  assert.deepEqual(await choose(2, { requestId: 'labels-8' }), {})
  assert.deepEqual(await choose(41), {})
  assert.deepEqual(await choose(2), { id: items[1].id })
  assert.ok(snapshots.has(library.choices()))
  await stickerRpc('remove', { roleId, id: items[0].id })
  assert.deepEqual(await choose(1), {})
  assert.deepEqual(await choose(2), { id: items[1].id })
  await stickerRpc('rename', { roleId, id: items[1].id, name: '害羞捂脸' })
  turn.stickers = { sessionId: 'labels', requestId: 'new' }
  assert.match(stickers.guideFor(labelsAgent), /1:"害羞捂脸"/)
  assert.ok(!snapshots.has(library.choices()))
  await stickerRpc('setSending', { roleId, allow: false })
  assert.equal(stickers.guideFor(labelsAgent), '')
  assert.deepEqual(await choose(1), {})
  await stickerRpc('deleteRole', { roleId })
  await stickerRpc('setEnabled', { enabled: true })
  assert.equal(declared(stickerTool, agent), false)
  assert.equal(stickers.guideFor(agent), '')
  smartRoles.add('alice')
  smartRoles.add('bob')
  const first = await stickerRpc('upload', { filename: '猫猫点头.gif', data: image })
  assert.equal(declared(stickerTool, agent), true)
  await stickerRpc('setEnabled', { enabled: false })
  const cats = await stickerRpc('setFolder', { name: '猫猫' })
  const dogs = await stickerRpc('setFolder', { name: '小狗' })
  const second = await stickerRpc('upload', { filename: '小狗鼓掌.gif', data: image, folderId: dogs.id })
  assert.equal(declared(stickerTool, agent), false)
  assert.deepEqual(await definition.execute({ query: '' }, exec), { items: [] })
  await stickerRpc('setEnabled', { enabled: true })
  assert.equal(declared(stickerTool, agent), true)
  assert.equal(declared(stickerTool, {}), false)
  assert.match(stickers.guideFor(agent), /relink_sticker_search/)
  assert.doesNotMatch(stickers.guideFor(agent), /猫猫点头/)
  smartRoles.delete('alice')
  assert.match(stickers.guideFor(agent), /猫猫点头.*小狗鼓掌/)
  assert.equal(declared(stickerTool, agent), false)
  smartRoles.add('alice')
  assert.doesNotMatch(stickers.guideFor(agent), /换词|继续找/)
  const root = await definition.execute({}, exec)
  assert.deepEqual(root.folders, [{ ...cats, count: 0 }, { ...dogs, count: 1 }])
  assert.deepEqual(root.items.map(item => item.name), ['猫猫点头'])
  const bob = {}
  stickerRoles.set(bob, { role: { id: 'bob' }, stickers: { sessionId: 'b', requestId: 'r' } })
  assert.equal(declared(stickerTool, bob), false)
  assert.equal(stickers.guideFor(bob), '')
  assert.deepEqual((await stickerRpc('catalog', { roleId: 'bob' })).items, [])
  const otherFolder = await stickerRpc('setFolder', { roleId: 'bob', name: '猫猫' })
  const otherImage = await stickerRpc('upload', { roleId: 'bob', filename: '小鸟.gif', data: image, folderId: otherFolder.id })
  assert.equal(declared(stickerTool, bob), true)
  const bobSearch = args => definition.execute(args, { agent: bob, signal })
  assert.deepEqual((await bobSearch({})).folders, [{ ...otherFolder, count: 1 }])
  assert.deepEqual(await bobSearch({ folderId: dogs.id }), { items: [] })
  assert.deepEqual(await bobSearch({ query: '猫猫点头' }), { items: [] })
  assert.deepEqual(await definition.execute({ query: '小鸟' }, exec), { items: [] })
  const other = await bobSearch({ folderId: otherFolder.id })
  assert.deepEqual(other.items.map(item => item.name), ['小鸟'])
  for (const [operation, args] of [
    ['catalog', { roleId: null }],
    ['rename', { id: otherImage.id, name: '改名' }],
    ['move', { id: first.id, folderId: otherFolder.id }],
    ['moveMany', { ids: [first.id, otherImage.id], folderId: cats.id }],
    ['setFolder', { id: otherFolder.id, name: '改名' }],
    ['upload', { filename: '错误.gif', folderId: otherFolder.id, data: image }],
  ]) await assert.rejects(stickerRpc(operation, args), /stickers\//)
  await stickerRpc('removeMany', { ids: [otherImage.id] })
  await stickerRpc('removeFolder', { id: otherFolder.id, withContents: true })
  assert.deepEqual((await stickerRpc('catalog', { roleId: 'bob' })).items, [otherImage])
  const extraFolders = []
  for (let i = 1; i <= 5; i++) {
    extraFolders.push(await stickerRpc('setFolder', { name: `文件夹 ${i}` }))
  }
  const firstPage = await definition.execute({}, exec)
  assert.equal(firstPage.folders.length, 6)
  assert.deepEqual(firstPage.items, [])
  const followingPage = await definition.execute({ offset: firstPage.nextOffset }, exec)
  assert.deepEqual(followingPage.folders, [{ ...extraFolders.at(-1), count: 0 }])
  assert.deepEqual(followingPage.items.map(item => item.name), ['猫猫点头'])
  assert.equal(followingPage.nextOffset, undefined)
  for (const folder of extraFolders) await stickerRpc('removeFolder', folder)
  assert.deepEqual(await definition.execute({ query: '不存在的名称' }, exec), { items: [] })
  assert.deepEqual(await stickerRpc('move', { id: first.id, folderId: cats.id }), {
    ...first, folderId: cats.id,
  })
  assert.deepEqual((await definition.execute({}, exec)).items, [])
  const catPage = await definition.execute({ folderId: cats.id }, exec)
  assert.deepEqual(catPage.items.map(item => item.name), ['猫猫点头'])
  assert.deepEqual((await definition.execute({ folderId: cats.id, query: '鼓掌' }, exec)).items, [])
  const search = await definition.execute({ query: '点头' }, exec)
  assert.deepEqual(search, catPage)
  assert.deepEqual(search.items.map(item => item.name), ['猫猫点头'])
  const [id, proof] = search.items[0].marker.slice(5, -1).split(':')
  assert.equal(id, first.id)
  const renamed = await stickerRpc('rename', { id, name: '猫猫示意' })
  assert.equal(renamed.name, '猫猫示意')
  assert.deepEqual(await definition.execute({ query: '点头' }, exec), { items: [] })
  assert.deepEqual((await definition.execute({ query: '示意' }, exec)).items, [
    { name: renamed.name, marker: search.items[0].marker },
  ])
  assert.deepEqual(await stickerRpc('resolve', { ...stickerTurn, id: second.id, proof }), {})
  assert.deepEqual(await stickerRpc('resolve', { ...stickerTurn, id, proof, requestId: 'another-turn' }), {})
  assert.deepEqual(await stickerRpc('resolve', { ...stickerTurn, id, proof }), { id })
  const movedTogether = await stickerRpc('moveMany', { ids: [id, second.id], folderId: cats.id })
  assert.deepEqual(movedTogether.items.map(item => item.folderId), [cats.id, cats.id])
  const forBatchDelete = await stickerRpc('upload', { filename: '临时.gif', data: image, folderId: cats.id })
  await stickerRpc('removeMany', { ids: [second.id, forBatchDelete.id] })
  assert.equal((await readStickerImage(second.id)).status, 404)
  assert.equal((await readStickerImage(forBatchDelete.id)).status, 404)
  await stickerRpc('removeFolder', { id: cats.id, withContents: true })
  assert.equal((await stickerRpc('catalog')).items.length, 0)
  assert.deepEqual(await stickerRpc('resolve', { ...stickerTurn, id, proof }), {})
  assert.deepEqual(Buffer.from(await (await readStickerImage(id)).arrayBuffer()), Buffer.from(image, 'base64'))

  const originalGif = Buffer.from('R0lGODlhAgACAIEAAACq/wAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQADQAAACwAAAAAAgACAAAIBgABCAQQEAAh+QQBDQABACwAAAAAAgACAIH/eAAAAAAAAAAAAAAIBgABCAQQEAA7', 'base64')
  const comment = Buffer.alloc(256 * 10000 + 3, 46)
  comment.set([0x21, 0xfe])
  for (let offset = 2; offset < comment.length - 1; offset += 256) comment[offset] = 255
  comment[comment.length - 1] = 0
  const largeGif = Buffer.concat([originalGif.subarray(0, -1), comment, originalGif.subarray(-1)])
  const gif = await uploadStickerBinary('大动图.gif', new ReadableStream({
    start(controller) {
      controller.enqueue(largeGif.subarray(0, 4))
      for (let offset = 4; offset < largeGif.length; offset += 65536) {
        controller.enqueue(largeGif.subarray(offset, offset + 65536))
      }
      controller.close()
    },
  }))
  assert.equal(gif.ok, true)
  const downloaded = await readStickerImage(gif.value.id)
  assert.equal(downloaded.headers.get('content-type'), 'image/gif')
  assert.equal(Buffer.from(await downloaded.arrayBuffer()).compare(largeGif), 0)

  const jpgBytes = Buffer.from('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAX/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAABv/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKIA8Xv/2Q==', 'base64')
  const jpg = await uploadStickerBinary('大写扩展名.JPG', jpgBytes)
  assert.equal(jpg.ok, true)
  const jpgResponse = await readStickerImage(jpg.value.id)
  assert.equal(jpgResponse.headers.get('content-type'), 'image/jpeg')
  assert.equal(Buffer.from(await jpgResponse.arrayBuffer()).compare(jpgBytes), 0)
  const bmpBytes = Buffer.from('Qk06AAAAAAAAADYAAAAoAAAAAQAAAAEAAAABABgAAAAAAAQAAADEDgAAxA4AAAAAAAAAAAAAUHjcAA==', 'base64')
  const bmp = await uploadStickerBinary('位图.bmp', bmpBytes)
  assert.equal(bmp.ok, true)
  const bmpResponse = await readStickerImage(bmp.value.id)
  assert.equal(bmpResponse.headers.get('content-type'), 'image/bmp')
  assert.equal(Buffer.from(await bmpResponse.arrayBuffer()).compare(bmpBytes), 0)

  const beforeRejection = (await readdir(stickerDirectory)).sort()
  const declaredOversize = await uploadStickerBinary('太大.gif', originalGif, {
    'content-length': String(32 * 1024 * 1024 + 1),
  })
  assert.equal(declaredOversize.error.code, 'stickers/size')
  let remaining = 33
  const megabyte = Buffer.alloc(1024 * 1024)
  originalGif.copy(megabyte)
  const unannouncedOversize = await uploadStickerBinary('太大.gif', new ReadableStream({
    pull(controller) {
      if (remaining-- > 0) controller.enqueue(megabyte)
      else controller.close()
    },
  }))
  assert.equal(unannouncedOversize.error.code, 'stickers/size')
  const wrongType = await uploadStickerBinary('错误扩展名.jpg', Buffer.from('text only'))
  assert.equal(wrongType.error.code, 'stickers/image')
  assert.deepEqual((await readdir(stickerDirectory)).sort(), beforeRejection)
  await stickerRpc('removeMany', { ids: [gif.value.id, jpg.value.id, bmp.value.id] })
  const saved = await stickerRpc('upload', { filename: '新的表情.gif', data: image, folderId: dogs.id })
  await stickerRpc('setEnabled', { enabled: false })
  assert.equal(declared(stickerTool, agent), false)
  stickerRoles.get(agent).stickers = { ...stickerTurn, requestId: 'next' }
  assert.equal(stickers.guideFor(agent), '')
  await stickerRpc('setSending', { allow: false })
  await stickers.dispose()
  stickers = await installStickers(stickerContext, stickerRoles, stickerDirectory)
  assert.equal((await readStickerImage(first.id)).status, 200)
  assert.equal((await stickerRpc('catalog')).enabled, false)
  assert.deepEqual((await stickerRpc('catalog')).items, [saved])
  assert.deepEqual((await stickerRpc('catalog', { roleId: 'bob' })).items, [otherImage])
  await stickerRpc('deleteRole', { roleId: 'bob' })
  assert.equal((await readStickerImage(otherImage.id)).status, 404)
  assert.deepEqual((await stickerRpc('catalog')).items, [saved])
  await stickerRpc('setEnabled', { enabled: true })
  assert.equal(stickers.guideFor(agent), '')
  await stickerRpc('setSending', { allow: true })
  assert.match(stickers.guideFor(agent), /新的表情/)
} finally {
  await stickers.dispose()
  await rm(stickerDirectory, { recursive: true, force: true })
}

assert.deepEqual(tools.getAll(), [])
detachRoot()
console.log('DSH native tool registry: card and sticker scopes, activation and disposal passed')

const eleven = { id: 'a'.repeat(32), protocol: 'elevenlabs', model: 'eleven_v3', voice: 'test-voice', base: '' }
const miniMax = { ...eleven, protocol: 'minimax', model: 'speech-2.8-turbo' }
assert.match(voiceOutputGuide(voiceProfile(eleven)), /【语音:\[happy\]】/)
assert.match(voiceOutputGuide(voiceProfile(miniMax)), /【语音:happy】/)
assert.doesNotMatch(voiceOutputGuide(voiceProfile(miniMax)), /\bwhisper\b|\[happy\]/)
assert.match(voiceOutputGuide(voiceProfile({ ...miniMax, model: 'speech-2.6-turbo' })), /\bwhisper\b/)
assert.doesNotMatch(voiceOutputGuide(voiceProfile({ ...eleven, model: 'eleven_flash_v2_5' })), /原生标签/)
assert.equal(voiceOutputGuide(voiceProfile(null)), '')
assert.equal(voiceProfile({ ...eleven, base: 'https://user:pass@voice.example/v1' }), null)

const voiceRoutes = new Map()
let credentialReads = 0
const credential = 'fake-test-key'
const fetchRequests = []
const actualFetch = globalThis.fetch
const mp3 = Buffer.from('494433', 'hex')
const removeVoiceRoute = installVoiceOutput({
  connection: { fetch: { register(route) { voiceRoutes.set(route.path, route); return () => { voiceRoutes.delete(route.path) } } } },
  credentials: { async resolve(ref) { credentialReads++; assert.equal(ref, `RELINK_VOICE_${eleven.id.toUpperCase()}`); return { value: credential } } },
})
try {
  globalThis.fetch = async (url, request) => {
    fetchRequests.push({ url, ...request, body: request.body && JSON.parse(request.body) })
    if (url.includes('/v2/voices?')) return Response.json({ voices: [{ voice_id: 'account-voice', name: 'Studio', category: 'cloned', labels: { gender: 'female', language: 'zh', descriptive: 'warm', other: 'ignored' }, settings: { stability: 1, speed: 1.2 } }], has_more: true, next_page_token: 'page-two' })
    if (url.endsWith('/get_voice')) return Response.json({ system_voice: [{ voice_id: 'official', voice_name: 'Official' }], voice_cloning: [{ voice_id: 'cloned-id' }], base_resp: { status_code: 0 } })
    return url.endsWith('/t2a_v2')
      ? Response.json({ data: { audio: mp3.toString('hex') }, base_resp: { status_code: 0 } })
      : new Response(mp3, { headers: { 'content-type': 'audio/mpeg' } })
  }
  const callVoice = async (method, args) => {
    const request = new Request(`https://localhost/api/${method}`, {
      method: 'POST', body: JSON.stringify({ type: 'client-request', method, rpcId: 'voice', payload: { args } }),
    })
    return (await (await voiceRoutes.get(`/api/${method}`).fetch(request)).json()).result
  }
  const say = (profile, emotion) => callVoice('relinkVoice/synthesize', { profile, emotion, text: '你终于回来啦！' })
  assert.equal((await say(eleven, '开心')).ok, false)
  assert.equal((await say(miniMax, '[happy]')).ok, false)
  assert.equal(credentialReads, 0)
  assert.equal((await say({ ...eleven, base: 'https://voice.example/api' }, '[happy]')).value.audio, mp3.toString('base64'))
  assert.equal((await say(miniMax, 'happy')).value.audio, mp3.toString('base64'))
  assert.equal(credentialReads, 2)
  assert.equal(fetchRequests.length, 2)
  assert.match(fetchRequests[0].url, /^https:\/\/voice\.example\/api\/text-to-speech\//)
  assert.equal(fetchRequests[0].headers['xi-api-key'], credential)
  assert.equal(fetchRequests[0].body.text, '[happy] 你终于回来啦！')
  assert.equal(fetchRequests[1].headers.authorization, `Bearer ${credential}`)
  assert.equal(fetchRequests[1].body.text, '你终于回来啦！')
  assert.equal(fetchRequests[1].body.voice_setting.emotion, 'happy')
  const elevenCatalog = await callVoice('relinkVoice/catalog', { profile: { ...eleven, voice: '' }, cursor: 'first-token' })
  assert.match(fetchRequests[2].url, /^https:\/\/api\.elevenlabs\.io\/v2\/voices\?.*next_page_token=first-token$/)
  assert.equal(fetchRequests[2].body, undefined)
  assert.equal(elevenCatalog.value.cursor, 'page-two')
  assert.deepEqual(elevenCatalog.value.voices[0].settings, { stability: 1 })
  assert.deepEqual(elevenCatalog.value.voices[0].tags, { gender: 'female', language: 'zh', tone: 'warm' })
  assert.deepEqual(elevenCatalog.value.controls.map(control => control.id), ['stability'])
  const miniCatalog = await callVoice('relinkVoice/catalog', { profile: miniMax })
  assert.deepEqual(fetchRequests[3].body, { voice_type: 'all' })
  assert.deepEqual(miniCatalog.value.voices.map(voice => voice.id), ['cloned-id', 'official'])
  assert.deepEqual(miniCatalog.value.controls.map(control => control.id), ['speed', 'vol', 'pitch'])
  await say({ ...eleven, voice: 'account-voice', settings: { stability: 1, speed: 1.2 } }, '[happy]')
  assert.match(fetchRequests[4].url, /text-to-speech\/account-voice\?/)
  assert.deepEqual(fetchRequests[4].body.voice_settings, { stability: 1 })
  await say({ ...miniMax, voice: 'cloned-id', settings: { speed: 1.2, vol: 0.8, pitch: -3, stability: 1 } }, 'happy')
  assert.deepEqual(fetchRequests[5].body.voice_setting, { voice_id: 'cloned-id', speed: 1.2, vol: 0.8, pitch: -3, emotion: 'happy' })
} finally {
  globalThis.fetch = actualFetch
  await removeVoiceRoute()
}

const markdown = new ChatMarkdown()
const markdownNode = (text, status = 'running') => ({ key: 'reply', kind: 'assistant-step', visibility: 'visible', data: {
  status, blocks: [{ kind: 'text', text }],
} })
const longMarkdown = '# 标题\n\n**加粗**，`/data/workspace`\n\n- 选项\n\n最后一段'
assert.equal(markdown.update(markdownNode(longMarkdown))[0].blocks[0].type, 'heading')
assert.equal(markdown.update(markdownNode(longMarkdown)), undefined)
const extended = markdown.update(markdownNode(`${longMarkdown}，继续`))[0]
assert.ok(extended.retain >= 1)
assert.ok(extended.blocks.every(block => block.type !== 'heading'))
const settled = markdown.update(markdownNode(`${longMarkdown}\n\n$$x^2$$`, 'settled'))[0]
assert.equal(settled.retain, 0)
assert.equal(settled.blocks.at(-1).type, 'math')

const large = '雨声不断'.repeat(1024)
for (const input of [large, `\x60\x60\x60dart\n${large}`]) {
  const doc = new ChatMarkdown()
  doc.update(markdownNode(input))
  const patch = JSON.stringify(doc.update(markdownNode(`${input}，尾声`)))
  assert.ok(!patch.includes(large))
  assert.match(patch, /"append":"，尾声"/)
  assert.ok(JSON.stringify(doc.snapshot()).includes(`${large}，尾声`))
}

const oldPath = 'file:///data/data/app.rp.preview.flutterdev/no_backup/dsh/runtime/51cf132b16507f9a70ef/app/'
const mcpBundle = '@deepseek-ai/dsh-client-ui-connectors'
const freshManifest = initializeLocalProfile({ private: true })
assert.deepEqual(freshManifest.dsh.profile.bundles, ['@deepseek-ai/dsh-base', mcpBundle])
const existing = initializeLocalProfile({
  dependencies: { 'user-bundle': '1.0.0' },
  dsh: { profile: { bundles: ['@deepseek-ai/dsh-base', 'user-bundle'] } },
})
assert.deepEqual(existing.dsh.profile.bundles, ['@deepseek-ai/dsh-base', 'user-bundle', mcpBundle])
assert.deepEqual(existing.dependencies, { 'user-bundle': '1.0.0' })
assert.equal(initializeLocalProfile(existing), existing)
existing.dsh.profile.bundles.pop()
assert.deepEqual(initializeLocalProfile(existing).dsh.profile.bundles, ['@deepseek-ai/dsh-base', 'user-bundle', mcpBundle])
const paths = { 'relink-ui': `${oldPath}index.js`, 'relink-model-preferences': `${oldPath}model-preferences.mjs` }
const managed = `- insert:\n    - id: relink-ui\n      name: "${paths['relink-ui']}"\n      config: { modelEditor: true, plainChat: true }\n- id: agent-instructions\n  disabled: true\n- id: tool-skill\n  disabled: true\n- id: session-title-llm\n  disabled: true\n`
const corrupted = `${managed.replace('app/index.js"\n', 'app/index.js"\n        2b16507f9a70ef/app/index.js"\n')}- insert:\n    - id: relink-model-preferences\n      name: "${paths['relink-model-preferences']}"\n        2b16507f9a70ef/app/model-preferences.mjs"\n- id: relink-model-preferences\n  name: "${paths['relink-model-preferences']}"\n  config:\n    providers:\n      deepseek-official: { name: User model }\n`
const fixed = updateProfilePatch(corrupted, managed, paths)
assert.match(fixed, /User model/)
assert.ok(!fixed.includes('\n        2b16507f9a70ef'))
assert.equal(updateProfilePatch(fixed, managed, paths), fixed)
const oldProfile = `${managed.split('- id: agent-instructions')[0].replace(', plainChat: true', '')}    - id: session-controller\n      name: '@deepseek-ai/dsh-api-session-controller'\n      config: { nativeOpen: false, listWorkSliceMs: 10 }\n- id: tool-skill\n  disabled: false\n  config: { catalogDescriptionMaxLength: 100 }\n`
const upgradedProfile = updateProfilePatch(oldProfile, managed, paths)
assert.match(upgradedProfile, /plainChat: true/)
assert.doesNotMatch(upgradedProfile, /nativeOpen/)
assert.match(upgradedProfile, /listWorkSliceMs: 10/)
assert.match(upgradedProfile, /id: tool-skill\n  disabled: true\n  config: \{ catalogDescriptionMaxLength: 100 \}/)
assert.match(upgradedProfile, /id: agent-instructions\n  disabled: true/)
assert.match(upgradedProfile, /id: session-title-llm\n  disabled: true/)
assert.equal(updateProfilePatch(upgradedProfile, managed, paths), upgradedProfile)
const withSpeech = updateProfilePatch(upgradedProfile, managed, paths, new Set(), '/voice')
assert.equal(updateProfilePatch(withSpeech, managed, paths, new Set(), '/voice'), withSpeech)
assert.equal(withSpeech.match(/id: speech-to-text-sensevoice/g)?.length, 1)
assert.match(withSpeech, /defaultProvider: sensevoice-local/)
assert.match(withSpeech, /id: api-speech-to-text/)

const removed = new Set()
const retired = '    - id: relink-spatial-wallpaper\n      name: "' + oldPath + 'spatial-wallpaper/index.mjs"\n'
const personal = '- insert:\n    - id: personal\n      name: user-module\n'
const cleaned = updateProfilePatch(fixed + '- insert:\n' + retired + personal, managed, paths, removed)
assert.deepEqual([...removed], ['relink-spatial-wallpaper'])
assert.ok(!cleaned.includes('relink-spatial-wallpaper'))
assert.match(cleaned, /user-module/)
assert.match(cleaned, /User model/)
assert.ok(!cleaned.includes('insert: []'))
removed.clear()
assert.equal(updateProfilePatch(cleaned, managed, paths, removed), cleaned)
assert.equal(removed.size, 0)

const sessionId = 'relink-replay'
const attempt = 'attempt-1'
const history = { type: 'event', event: { type: 'user/message', seq: 0, time: 0, surfaceOp: 'append', data: {
  id: 'history', role: 'user', content: [{ type: 'text', text: '旧正文' }], source: { kind: 'user' },
} } }
const opening = (cursor, records, assistantStream) => ({
  type: 'snapshot', header: { version: 4, id: sessionId, createdAt: 0, isSeeded: false },
  cursor, records, hasMore: false, projections: { asOfSeq: cursor, values: {} }, assistantStream,
})
const event = (type, seq, data, extra = {}) => ({ type: 'event', event: { type, seq, time: seq, data, ...extra } })
const live = frame => ({ type: 'assistant-stream', frame })
const turn = event('turn/start', 1, { turn: 1 })
const step = event('step/start', 2, { turn: 1, step: 1 })
const written = event('assistant/message', 3, {
  turn: 1, step: 1, id: 'saved', stream: [],
  message: { role: 'assistant', content: [{ type: 'text', text: '第一段，继续。' }], source: { kind: 'model', provider: 'fixture', model: 'fixture' } },
}, { surfaceOp: 'append' })
const end = event('turn/end', 4, { turn: 1, reason: { kind: 'completed' } })

const received = []
const actions = []
const frames = []
let release, followCount = 0
function checkpoint(signal) {
  return new Promise(resolve => {
    const done = () => { signal.removeEventListener('abort', done); resolve() }
    release = done
    if (signal.aborted) done()
    else signal.addEventListener('abort', done, { once: true })
  })
}
function note(frame) { frames.push(frame); return frame }

const mirror = await openChatMirror(sessionId, {
  session: {
    async *follow(request, signal) {
      received.push(request)
      if (++followCount === 1) {
        yield note(opening(0, [history], { revision: 0 }))
        await checkpoint(signal)
        if (signal.aborted) return
        yield note(turn)
        yield note(step)
        yield note(live({ type: 'start', attemptId: attempt, revision: 1, startedAfterSeq: 2, turn: 1, step: 1 }))
        yield note(live({ type: 'chunk', attemptId: attempt, revision: 2, index: 0, time: 3, chunk: { type: 'block-start', index: 0, blockType: 'text' } }))
        yield note(live({ type: 'chunk', attemptId: attempt, revision: 3, index: 1, time: 3, chunk: { type: 'text-delta', index: 0, text: '第一段' } }))
        await checkpoint(signal)
        if (!signal.aborted) throw new RemoteStreamCarrierError('fixture link interrupted')
      } else {
        yield note(opening(2, [history, turn, step], { revision: 4, activeAttempt: {
          attemptId: attempt, startedAfterSeq: 2, turn: 1, step: 1, nextIndex: 3,
          stream: [
            { type: 'chunk', time: 3, chunk: { type: 'block-start', index: 0, blockType: 'text' } },
            { type: 'text-chunks', time0: 3, index: 0, dt: [1], texts: ['第一段', '，继续'] },
          ],
        } }))
        await checkpoint(signal)
        if (signal.aborted) return
        yield note(live({ type: 'chunk', attemptId: attempt, revision: 5, index: 3, time: 5, chunk: { type: 'text-delta', index: 0, text: '。' } }))
        yield note(written)
        yield note(live({ type: 'end', attemptId: attempt, revision: 6, index: 4, outcome: { kind: 'committed', eventType: 'assistant/message', seq: 3 } }))
        yield note(end)
        await checkpoint(signal)
      }
    },
  },
})

function readOfficial() {
  const { order, nodes } = mirror.official
  return JSON.parse(JSON.stringify({ order, rows: order.map(key => {
    const node = nodes.get(key)
    return {
      node, process: nodes.processSource(key).getSnapshot() ?? null, bottom: nodes.bottomSource(key).getSnapshot(),
      ...(node.kind === 'turn-process' ? { processAlwaysOpen: turnProcessAlwaysOpen(node) } : {}),
    }
  }) }))
}

let cursor
let frameTime = 0
async function pulse(signal = AbortSignal.timeout(150)) {
  const frame = await waitForFlutterFrame(signal)
  if (frame == null) return false
  frameTime += 11111
  assert.equal(deliverFlutterFrame(frame, frameTime), true)
  assert.equal(deliverFlutterFrame(frame, frameTime), false)
  return true
}
async function checkControls(mirror, cursor) {
  // No open turn remains. Only the owning session should wake, even if
  // two workers finish out of order or a lifecycle event is repeated.
  const events = new Context()
  let wakes = 0
  const delegated = trackDelegation(events, id => {
    if (id !== sessionId) return
    wakes++
    mirror.controlChanged('delegation')
  })
  const first = { parentSessionId: sessionId, runId: 'one' }
  const other = { parentSessionId: 'elsewhere', runId: 'one' }
  events.emit('subagent/start', other)
  events.emit('subagent/start', first)
  events.emit('subagent/start', first)
  events.emit('subagent/start', { ...first, runId: 'two' })
  assert.equal(delegated.count(sessionId), 2)
  const change = await mirror.read(cursor, undefined, false)
  assert.equal(change.delegationChanged, true)
  assert.equal(change.reviewChanged, undefined)
  mirror.controlChanged('review')
  const decision = await mirror.read(change.cursor, undefined, false)
  assert.equal(decision.reviewChanged, true)
  assert.equal(decision.delegationChanged, undefined)
  events.emit('subagent/end', { ...first, runId: 'two', stopReason: 'interrupted' })
  events.emit('subagent/end', first)
  events.emit('subagent/end', first)
  assert.equal(wakes, 4)
  assert.equal(delegated.count(sessionId), 0)
  assert.equal(delegated.count('elsewhere'), 1)
  delegated.dispose()
  events.emit('subagent/start', first)
  assert.equal(wakes, 4)
  const calls = new Map(['one', 'two', 'invalid'].map(callId => [callId, {
    kind: 'tool-call', data: { root: { phase: 'start', callId,
      argsRaw: callId === 'invalid' ? '{' : JSON.stringify({ command: 'echo ' + callId, extra: 'private' }) } }
  }]))
  const snapshot = { order: [...calls.keys()], nodes: calls }
  assert.equal(approvalCommand(snapshot, 'one'), 'echo one')
  assert.equal(approvalCommand(snapshot, 'invalid'), undefined)
  assert.equal(approvalCommand(snapshot, 'unknown'), undefined)
}

async function sample(stage) {
  const result = await mirror.read(cursor)
  cursor = result.cursor
  actions.push({ stage, frameCount: frames.length, carrier: result, expected: readOfficial() })
  return actions.at(-1).expected
}

async function until(predicate, driveFrames = true) {
  const limit = performance.now() + 3000
  while (!predicate()) {
    if (performance.now() > limit) throw Error('fixture did not reach expected state')
    if (driveFrames) await pulse(AbortSignal.timeout(12))
    else await delay(1)
  }
}

const text = row => JSON.stringify(row.node.data.blocks)
try {
  const first = await sample('snapshot')
  assert.equal(first.rows.length, 1)
  const historyKey = first.order[0]
  const historySource = mirror.official.nodes.source(historyKey)
  let historyUpdates = 0
  const stop = historySource.subscribe(() => historyUpdates++)
  release()
  const replyIsPublished = () => readOfficial().rows.some(row => row.node.kind === 'assistant-step' && text(row).includes('第一段'))
  await until(() => frames.at(-1)?.frame?.chunk?.type === 'text-delta', false)
  assert.equal(replyIsPublished(), false)
  for (let i = 0; i < 2; i++) {
    assert.equal(await pulse(), true)
    assert.equal(replyIsPublished(), false)
  }
  assert.equal(await pulse(), true)
  assert.equal(replyIsPublished(), true)
  const liveState = await sample('live')
  const assistantKey = liveState.rows.find(row => row.node.kind === 'assistant-step').node.key
  assert.equal(historyUpdates, 0)
  release()
  await until(() => followCount === 2 && readOfficial().rows.some(row => row.node.key === assistantKey && text(row).includes('，继续')))
  await sample('reconnected')
  const resumed = actions.at(-1).carrier.changes.flatMap(change => change.upserts)
    .findLast(row => row.node.key === assistantKey)
  assert.deepEqual(resumed.node.data.blocks[0].text, { retain: 3, append: '，继续' })
  release()
  await until(() => readOfficial().rows.some(row => row.node.key === assistantKey && row.node.data.finalNode))
  const final = await sample('committed')
  assert.equal(actions.at(-1).carrier.changes.at(-1).openTurn, null)
  assert.equal(final.rows.filter(row => row.node.key === assistantKey).length, 1)
  assert.match(text(final.rows.find(row => row.node.key === assistantKey)), /第一段，继续。/)
  assert.ok(final.order.includes(historyKey))
  assert.equal(received.length, 2)
  assert.ok(received.every(request => request.assistantStream === true && request.activate === true))
  const recovered = await mirror.read(null)
  assert.equal(recovered.snapshot.nodes.find(row => row.node.key === assistantKey).node.data.blocks[0].text, '第一段，继续。')
  assert.ok(recovered.snapshot.flow.some(entry => entry.key === assistantKey && entry.groupPart === 'response'))
  await checkControls(mirror, recovered.cursor)
  stop()
  if (process.argv[2]) {
    const { epoch } = actions[0].carrier.cursor
    const { version: dsh } = createRequire(import.meta.url)('@deepseek-ai/dsh/package.json')
    await writeFile(process.argv[2], JSON.stringify({ dsh, frames, actions }, (_key, value) => value === epoch ? 'replay' : value, 2) + '\n')
  }
  console.log(`DSH official replay: ${actions.length} checkpoints, ${received.length} transport generations, stable assistant key ${assistantKey}`)
} finally {
  await mirror.close()
}

// Reactions are delivered before the final text and never reappear on restore.
assert.equal(portraitGuide(''), undefined)
assert.equal(portraitGuide(undefined), undefined)
assert.equal(portraitGuide('开心,\n指令'), undefined)
assert.match(portraitGuide('害羞'), /仅限害羞/)
const cue = '[[情绪:害羞]]'
for (let i = 1; i < cue.length; i++) {
  const split = scanPortraitText('前' + cue.slice(0, i), true)
  assert.equal(split.text, '前')
  assert.equal(split.emotion, undefined)
  const next = scanPortraitText(split.rest + cue.slice(i) + '后', true)
  assert.equal(next.emotion, '害羞')
  assert.equal(next.text, '后')
}
assert.equal(scanPortraitText('[链接](url) [[普通文本]]', true).text, '[链接](url) [[普通文本]]')
const replyCue = '[[反应:🧑🏽‍🎨]]'
{
  // The closing marker and both paragraph separators can arrive in the
  // same chunk. Preserve the source text for clients outside the sheet.
  const projection = new PortraitReactions()
  let raw = '', previous
  for (const delta of ['[[', '反应', ':', '🎨', ']]\n\n', '正在', '整理。']) {
    raw += delta
    const source = { kind: 'assistant-step', data: { status: 'running', blocks: [{ kind: 'text', text: raw }] } }
    const step = projection.project(source, previous)
    if (raw.includes(']]')) assert.equal(step.badge, '🎨')
    previous = step.node
  }
  const replay = projection.project({ kind: 'assistant-step', data: {
    status: 'settled', blocks: [{ kind: 'text', text: raw }]
  } })
  assert.equal(replay.badge, '🎨')
  assert.equal(replay.node.data.blocks[0].text, '\n\n正在整理。')
  assert.deepEqual(previous.data.blocks, replay.node.data.blocks)
}
for (const icon of ['🎄','❤️','🫶🏻','🧑🏽‍🎨','🇨🇳','1️⃣']) {
  const token = '[[反应:' + icon + ']]'
  for (let i = 1; i < token.length; i++) {
    const start = scanPortraitText(token.slice(0, i), true)
    assert.equal(start.text, '')
    assert.equal(start.badge, undefined)
    const next = scanPortraitText(start.rest + token.slice(i) + '好', true)
    assert.equal(next.text, '好')
    assert.equal(next.badge, icon)
  }
}
for (const icon of ['abc','🔥🌴','单个Emoji','8','']) {
  const value = scanPortraitText('[[反应:' + icon + ']]嗯', false)
  assert.equal(value.badge, undefined)
  assert.equal(value.text, '嗯')
}
const badges = new MessageReactions()
const rows = new Map()
for (let turn = 1; turn <= 500; turn++) {
  rows.set('u'+turn, {node:{key:'u'+turn, kind:'user', visibility:'visible', data:{source:{rpcId:'r'+turn}}}})
  rows.set('a'+turn, {node:{kind:'assistant-step', visibility:'visible', data:{turn}}, badge: '🎄'})
}
const keys = [...rows.keys()]
badges.update(keys, rows, 0)
assert.equal(Object.keys(badges.snapshot()).length, 167)
assert.equal(badges.snapshot().r2, undefined)
assert.equal(badges.snapshot().r4, '🎄')
let visits = 0
const tracked = {get(key) { visits++; return rows.get(key) }}
for (let i=0; i<100; i++) badges.update(keys, tracked, keys.length)
assert.equal(visits, 0)
rows.get('a500').badge = '😘'
badges.update(keys, tracked, keys.length-1)
assert.equal(visits, 1)
assert.equal(badges.update(keys.slice(0,-3), rows, keys.length-3).r499, null)
const reacting = await openChatMirror(sessionId, { session: {
  async *follow(_, signal) {
    yield opening(0, [history], { revision: 0 })
    await checkpoint(signal)
    yield turn
    yield step
    yield live({type:'start', attemptId: attempt, revision:1, startedAfterSeq:2, turn:1, step:1})
    yield live({type:'chunk', attemptId:attempt, revision:2, index:0, time:3, chunk:{type:'block-start', index:0, blockType:'text'}})
    for (const [i, text] of [replyCue + '[[情绪:害', '羞]]前', '后'].entries()) {
      yield live({type:'chunk', attemptId:attempt, revision:3+i, index:1+i, time:4+i, chunk:{type:'text-delta', index:0, text}})
      await checkpoint(signal)
    }
    yield event('assistant/message', 3, { ...written.event.data, message: {
      ...written.event.data.message, content:[{type:'text',text:replyCue + cue + '前后'}],
    } }, {surfaceOp:'append'})
    yield live({type:'end', attemptId:attempt, revision:6, index:4, outcome:{kind:'committed', eventType:'assistant/message',seq:3}})
    yield end
    await checkpoint(signal)
  },
} })
try {
  let {cursor: at} = await reacting.read(null, undefined, false)
  for (const [i, text] of [replyCue + '[[情绪:害',replyCue + cue + '前', replyCue + cue + '前后', null].entries()) {
    release()
    await until(() => {
      const {nodes,order} = reacting.official
      return order.some(k => {
        const row = nodes.get(k)
        return row.kind === 'assistant-step' && (text ? row.data.blocks[0]?.text === text : row.data.status !== 'running')
      })
    })
    await delay(1)
    const delta = await reacting.read(at, undefined, false)
    at = delta.cursor
    assert.deepEqual(delta.changes.flatMap(c => c.reaction ?? []), i === 1 ? [{turn:1,emotion:'害羞'}] : [])
    const {snapshot} = await reacting.read(null, undefined, false)
    const body = snapshot.nodes.find(r => r.node.kind === 'assistant-step').node.data.blocks[0].text
    assert.equal(body, ['', '前', '前后', '前后'][i])
    assert.ok(!JSON.stringify(snapshot.markdown).includes('情绪'))
    assert.equal(snapshot.reaction, undefined)
    assert.deepEqual(Object.values(snapshot.messageReactions), ['🧑🏽‍🎨'])
    assert.deepEqual(delta.changes.flatMap(c => Object.values(c.messageReactions ?? {})), i === 0 ? ['🧑🏽‍🎨'] : [])
    assert.ok(!JSON.stringify(snapshot.markdown).includes('反应'))
  }
} finally { await reacting.close() }
console.log('DSH portrait reaction: split cue, one live event, clean text and replay')

const input = event('user/message', 2, {
  id: 'work-input', role: 'user', source: { kind: 'user', rpcId: 'work-request' },
  content: [{ type: 'text', text: '开始创作' }],
}, { surfaceOp: 'append' })
const report = (seq, step, id, blocks) => event('assistant/message', seq, {
  turn: 1, step, stream: [], id,
  usage: {inputTokens: 20, cacheReadTokens: 70, cacheWriteTokens: 10, outputTokens: 15, totalTokens: 115},
  message: { role: 'assistant', content: blocks, source: { kind: 'model', provider: 'fixture', model: 'fixture' } },
}, { surfaceOp: 'append' })
const tool = { type: 'tool-call', id: 'work-tool', name: 'read', arguments: { path: 'brief.md' } }
const work = [
  turn, input, event('step/start', 3, { turn: 1, step: 1 }),
  report(4, 1, 'progress', [{ type: 'text', text: '我先看看工作区。' }, tool]),
  event('tool/call', 5, { turn: 1, step: 1, callId: tool.id, name: tool.name, arguments: JSON.stringify(tool.arguments) }),
  event('tool/result', 6, { turn: 1, step: 1, message: {
    id: 'result', role: 'tool', source: { callId: tool.id },
    content: [{ type: 'text', text: '这是测试文件。' }],
  } }, { surfaceOp: 'append' }),
  event('step/end', 7, { turn: 1, step: 1 }),
  event('step/start', 8, { turn: 1, step: 2 }),
  report(9, 2, 'answer', [{ type: 'text', text: '已经写完了。' }]),
  event('step/end', 10, { turn: 1, step: 2 }),
]
for (const reason of [undefined, { kind: 'completed' }, { kind: 'max-tokens' }, { kind: 'aborted', reason: { kind: 'user' } }]) {
  const records = reason === undefined ? work : [...work, event('turn/end', 11, { turn: 1, reason })]
  const projected = await openChatMirror(sessionId, { session: {
    async *follow(_, signal) {
      const page = opening(records.at(-1).event.seq, records, { revision: 0 })
      page.projections.values = {
        contextPressure: { pressureTokens: 100, projectedTokens: 115, contextWindow: 5000 },
        contextBreakdown: { systemTokens: 25, toolsTokens: 10, messageTokens: 80 },
      }
      yield page
      await checkpoint(signal)
    },
  } })
  try {
    const { snapshot, cursor } = await projected.read(null, undefined, false)
    assert.deepEqual(snapshot.contextMeter,{used:115,capacity:5000,system:25,tools:10,messages:80})
    if (reason?.kind === 'completed') {
      const usage=snapshot.nodes.find(r=>r.node.kind==='turn-tail').node.data.tokenUsage
      assert.equal(usage.totalTokens,230)
      assert.equal(usage.cacheReadTokens,140)
      assert.equal(usage.uncachedInputTokens,40)
    }
    const projections=projected.session.projections
    projections.apply('contextPressure',{pressureTokens:120,contextWindow:5000},20)
    projections.apply('contextPressure',{pressureTokens:100,contextWindow:5000},19)
    const packet=await projected.read(cursor,undefined,false)
    assert.equal(packet.changes.length,1)
    assert.equal(packet.changes[0].contextMeter.used,120)
    assert.deepEqual(packet.changes[0].upserts,[])
    assert.equal(packet.changes[0].order,undefined)
    const first = snapshot.nodes.find(row => row.node.kind === 'assistant-step' && row.node.data.step === 1)
    const last = snapshot.nodes.find(row => row.node.kind === 'assistant-step' && row.node.data.step === 2)
    const control = snapshot.nodes.find(row => row.node.kind === 'turn-process')
    const toolGroup = snapshot.groups.find(group => group.members.some(member =>
      snapshot.nodes.some(row => row.node.key === member.key && row.node.kind === 'tool-call')))
    const before = snapshot.flow.findIndex(entry => entry.key === first.node.key && entry.groupPart === 'response')
    const middle = snapshot.flow.findIndex(entry => entry.key === toolGroup.key)
    const after = snapshot.flow.findIndex(entry => entry.key === last.node.key && entry.groupPart === 'response')
    assert.ok(before >= 0 && middle > before && after > middle)
    if (reason?.kind === 'max-tokens') {
      const order = snapshot.flow.map(entry => entry.key)
      const notices = snapshot.nodes.filter(row => row.node.kind === 'turn-max-tokens')
      const tail = snapshot.nodes.find(row => row.node.kind === 'turn-tail')
      assert.equal(notices.length, 1)
      assert.equal(notices[0].node.data.step, 2)
      assert.equal(notices[0].node.data.seq, 11)
      const notice = order.indexOf(notices[0].node.key)
      assert.ok(after < notice && notice < order.indexOf(tail.node.key))
    }
    assert.equal(control.process.turnClosed, reason !== undefined)
    assert.equal(control.processAlwaysOpen, reason === undefined || reason.kind === 'aborted')
    if (reason?.kind === 'completed') assert.equal(control.process.spec.answerStep, 2)
  } finally {
    await projected.close()
  }
}
console.log('DSH work replay: response/tool/response order, open, completed, output limit and stopped')

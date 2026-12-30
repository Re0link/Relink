import { createHash, randomBytes } from 'node:crypto'
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { registerRelinkRpc } from './host-rpc.mjs'
import { includeScopedTool } from './scoped-tool.mjs'
import { drawingDescription, drawingFields, drawingStrokesSchema, readDrawingStrokes } from './co-draw.mjs'

export const richCardTool = 'relink_rich_card'
const guide = `互动卡片（也叫美化卡片）是在聊天里发送的虚拟互动，例如红包、礼物、一起画画。由你根据角色和当前对话决定是否发送。
你想发卡，或需要确认对方提到的卡片有哪些样式时，用 relink_rich_card 查看模板。选定后，用模板 id 和你为这一次互动写的标题、可选正文准备卡片。红包的标题就是你这次写的祝福语。
决定发出时，把工具返回的 marker 原样放在单独一段，前后各空一行。应用用玩家保存的模板绘制卡片。纯文本、字符画或自己写的 HTML 不会变成互动卡片。`
const gift = { id: 'gift', name: '礼物', description: '送一份聊天里的虚拟礼物', action: 'reveal' }
const builtins = {
  gift,
  redpacket: { id: 'redpacket', name: '红包', description: '节日、发零花钱或哄对方开心时发红包', action: 'red-packet', example: '买杯热奶茶，别冻着', pendingStatus: '正在包红包' },
  draw: { id: 'draw', name: '一起画画', description: '闲聊解闷时发起涂鸦接龙，在同一张画板上共创', action: 'co-draw', example: '先画了只小猫，你帮它添点什么？', pendingStatus: '正在画小涂鸦' },
}
const templateIdPattern = /^(?:gift|redpacket|draw|[a-f0-9]{16})$/
const plaza = new Set(['redpacket', 'draw'])
const ok = value => ({ ok: true, value })
const fail = (code, message) => ({ ok: false, error: { code: `rich/${code}`, message } })
const actions = {
  none: {},
  reveal: {},
  'red-packet': { fields: ['amount'] },
  'co-draw': { fields: drawingFields },
}

function catalogFor(config) {
  const hidden = new Set(config.hidden)
  const disabled = new Set(config.disabledTemplates)
  const added = new Set(config.addedTemplates)
  const templates = Object.values({ ...builtins, ...config.templates })
    .filter(({ id, html }) => !hidden.has(id) && (id !== 'gift' || (typeof html === 'string' && html.trim().length > 0)) &&
      (!plaza.has(id) || added.has(id) || Object.hasOwn(config.templates, id)))
  const entries = templates.map(({ id, name, description, action, example, html, pendingStatus }) =>
    ({ id, name, description, action, example, pendingStatus, customized: typeof html === 'string', active: !disabled.has(id) }))
  const enabled = templates.filter(({ id }) => !disabled.has(id))
  return {
    entries, disabled,
    visible: new Set(templates.map(({ id }) => id)),
    enabled: new Map(enabled.map(template => [template.id, template])),
    choices: enabled.map(({ id, name, description, action }) =>
      ({ id, name, description, ...(actions[action]?.fields ? { fields: actions[action].fields } : {}) })),
  }
}

export async function installRichMessages(ctx, chatTurns, directory = join(resolveDshHome(), 'relink-rich-messages'), preferences) {
  const settings = join(directory, 'settings.json')
  let config = { enabled: false, templates: {} }
  try {
    config = JSON.parse(await readFile(settings, 'utf8'))
    // Validate persisted templates once at startup, outside tool selection and chat turns.
    for (const [id, saved] of Object.entries(config.templates)) {
      if (saved?.id !== id || !templateIdPattern.test(id) || !Object.hasOwn(actions, saved.action)) {
        delete config.templates[id]
      }
    }
  } catch (error) {
    if (error.code !== 'ENOENT') throw error
  }
  let writes = Promise.resolve()
  let catalog = catalogFor(config)
  const activeTurn = agent => config.enabled && agent && (!preferences || preferences.enabledForAgent(agent, 'cards')) ? chatTurns.get(agent)?.richMessages : undefined
  const toolTurn = agent => catalog.enabled.size > 0 ? activeTurn(agent) : undefined
  const template = id => typeof id === 'string' && templateIdPattern.test(id)
    ? config.templates[id] ?? builtins[id] : undefined
  // Only explicit editor reads and conditional writes need a content revision.
  const inspect = id => {
    if (!catalog.visible.has(id)) return
    const current = { ...template(id), active: !catalog.disabled.has(id) }
    return { ...current, revision: createHash('sha256').update(JSON.stringify(current)).digest('hex') }
  }
  const conflict = () => ({ value:fail('conflict', '卡片已变化，请重新查看') })
  const remove = []
  remove.push(includeScopedTool(ctx.tools, {
    name: richCardTool,
    description: '查看聊天里可发送的互动卡片模板，或按选中的模板准备虚拟红包、礼物、一起画画等卡片。空参数列出模板及适用场景。传 templateId 和你本次写的 title 准备卡片。',
    parameters: {
      type: 'object',
      properties: {
        templateId: { type: 'string', description: '目录里的模板 id' },
        title: { type: 'string', minLength: 1, maxLength: 32, description: '你为本次互动写的标题，例如发红包时的祝福语' },
        note: { type: 'string', maxLength: 160, description: '可选的卡片正文' },
        amount: { type: 'string', description: '模板列出 amount 字段时，填写你这次决定发的虚拟金额，例如 52.00' },
        strokes: { ...drawingStrokesSchema, description: drawingDescription },
        offset: { type: 'integer', minimum: 0, description: '浏览模板时的翻页位置' },
      },
      additionalProperties: false,
    },
    output: {
      schema: {
        type: 'object',
        properties: {
          marker: { type: 'string' },
          templateName: { type: 'string' },
          pendingStatus: { type: 'string' },
          templates: {
            type: 'array',
            items: {
              type: 'object',
              properties: { id: { type: 'string' }, name: { type: 'string' }, description: { type: 'string' }, fields: { type: 'array', items: { type: 'string' } } },
            },
          },
          nextOffset: { type: 'integer' },
        },
      },
      render: (_, value) => [{ type: 'text', text: JSON.stringify(value) }],
    },
    async execute({ templateId, title, note = '', amount, strokes, offset = 0 }, { agent, signal }) {
      signal.throwIfAborted()
      const turn = toolTurn(agent)
      if (!config.enabled) throw new Error('互动卡片已关闭')
      if (!catalog.enabled.size) throw new Error('暂无已添加并启用的互动卡片')
      if (!turn) throw new Error('当前对话未启用互动卡片')
      if (templateId === undefined) {
        const { choices } = catalog
        const end = offset + 6
        return {
          templates: choices.slice(offset, end),
          ...(end < choices.length ? { nextOffset: end } : {}),
        }
      }
      const selected = catalog.enabled.get(templateId)
      const name = typeof title === 'string' ? title.trim() : ''
      if (!selected || !name || name.length > 32 || typeof note !== 'string' || note.length > 160) {
        throw new Error('请使用目录里启用的模板，并填写卡片标题')
      }
      const fields = actions[selected.action]?.fields
      if (fields?.includes('amount') && (typeof amount !== 'string' || !/^\d{1,6}(?:\.\d{1,2})?$/.test(amount) || Number(amount) <= 0)) {
        throw new Error('请填写本次红包的虚拟金额，例如 52.00')
      }
      if (turn.cards.size >= 8) throw new Error('本轮准备的卡片已达上限')
      const drawing = selected.action === 'co-draw' ? readDrawingStrokes(strokes ?? []) : null
      if (drawing === undefined) throw new Error('画板笔迹格式无效，请检查颜色、笔宽和坐标')
      const id = randomBytes(9).toString('base64url')
      turn.cards.set(id, { type: 'html-card', id, templateId, name: selected.name,
        action: selected.action, title: name, note: note.trim(),
        ...(fields?.includes('amount') ? { amount: Number(amount).toFixed(2) } : {}),
        ...(drawing ? { drawing: { note: note.trim() || name, strokes: drawing } } : {}) })
      return { marker: `【富消息:${id}】`, templateName: selected.name,
        ...(selected.pendingStatus ? { pendingStatus: selected.pendingStatus } : {}) }
    },
  }, agent => !!toolTurn(agent)))
  const rpc = (endpoint, handle) => remove.push(registerRelinkRpc(ctx.connection, `relinkRich/${endpoint}`, handle))
  function update(signal, next) {
    const result = writes.then(async () => {
      signal.throwIfAborted()
      const { value, state } = next()
      if (state) {
        await mkdir(directory, { recursive: true, mode: 0o700 })
        const temporary = settings + '.tmp'
        await writeFile(temporary, JSON.stringify(state), { mode: 0o600 })
        await rename(temporary, settings)
        if (state.templates !== config.templates || state.hidden !== config.hidden || state.disabledTemplates !== config.disabledTemplates || state.addedTemplates !== config.addedTemplates) {
          catalog = catalogFor(state)
        }
        config = state
      }
      return value
    })
    writes = result.catch(() => {})
    return result.catch(() => fail('storage', '无法保存富消息设置'))
  }
  rpc('settings', () => ok({ enabled: config.enabled, templates: catalog.entries }))
  rpc('template', args => {
    const found = template(args?.id)
    return ok(found ? { template: found } : {})
  })
  rpc('saveTemplate', (args, signal) => {
    const { id, name, description, html, action, example, pendingStatus } = args ?? {}
    const label = typeof name === 'string' ? name.trim() : ''
    if (!label || label.length > 32 || typeof description !== 'string' || description.length > 120 ||
        typeof html !== 'string' || !html.trim() || Buffer.byteLength(html) > 256 * 1024 ||
        (example !== undefined && (typeof example !== 'string' || example.length > 80)) ||
        (pendingStatus !== undefined && (typeof pendingStatus !== 'string' || pendingStatus.length > 48 || /[\r\n]/.test(pendingStatus))) ||
        (action !== undefined && (typeof action !== 'string' || !Object.hasOwn(actions, action)))) return fail('template', '卡片模板无效')
    return update(signal, () => {
      if (id !== undefined && !template(id)) return { value: fail('template', '卡片模板不存在') }
      if (args.expectedRevision !== undefined && args.expectedRevision !== inspect(id)?.revision) return conflict()
      const key = id ?? randomBytes(8).toString('hex')
      const previewExample = example?.trim() ?? template(key)?.example
      const saved = { id: key, name: label, description: description.trim(), html,
        action: template(key)?.action ?? action ?? 'none',
        ...(pendingStatus === undefined ? (args.expectedRevision && template(key)?.pendingStatus
          ? { pendingStatus:template(key).pendingStatus } : {}) : { pendingStatus: pendingStatus.trim() }),
        ...(previewExample === undefined ? {} : { example: previewExample }) }
      return { value: ok({ template: { ...saved, active: !catalog.disabled.has(key) } }), state: { ...config,
        hidden: config.hidden?.filter(id => id !== key) ?? [],
        templates: { ...config.templates, [key]: saved } } }
    })
  })
  rpc('hideTemplate', (args, signal) => update(signal, () => {
    const id = args?.id
    return { value: ok({}), state: catalog.visible.has(id)
      ? { ...config, hidden: [...(config.hidden ?? []), id] } : undefined }
  }))
  rpc('addTemplate', (args, signal) => update(signal, () => {
    const id = args?.id
    if (!plaza.has(id)) return { value: fail('template', '广场模板不存在') }
    const found = template(id)
    if (catalog.visible.has(id)) return { value: ok({ template: { ...found, active: !catalog.disabled.has(id) } }) }
    const state = { ...config,
      hidden: config.hidden?.filter(key => key !== id) ?? [],
      addedTemplates: [...new Set([...(config.addedTemplates ?? []), id])],
      disabledTemplates: [...catalog.disabled].filter(key => key !== id) }
    return { value: ok({ template: { ...found, active: true } }), state }
  }))
  rpc('setTemplateActive', (args, signal) => update(signal, () => {
    const { id, active } = args ?? {}
    if (!catalog.visible.has(id) || typeof active !== 'boolean') {
      return { value: fail('template', '卡片模板不存在或开关无效') }
    }
    const disabled = catalog.disabled.has(id)
    if (args.expectedRevision !== undefined && args.expectedRevision !== inspect(id)?.revision) return conflict()
    return {
      value: ok({ active }),
      state: disabled === !active ? undefined : { ...config, disabledTemplates: active
        ? [...catalog.disabled].filter(key => key !== id)
        : [...catalog.disabled, id] },
    }
  }))
  rpc('setEnabled', (args, signal) => {
    const value = args?.enabled
    if (typeof value !== 'boolean') return fail('invalid', '无效的富消息开关')
    return update(signal, () => ({
      value: ok({ enabled: value }),
      state: value === config.enabled ? undefined : { ...config, enabled: value },
    }))
  })
  rpc('resolve', args => {
    const { sessionId, requestId, id } = args ?? {}
    if (typeof sessionId !== 'string' || typeof requestId !== 'string' || typeof id !== 'string') return ok({})
    const agent = ctx.agents.get(sessionId)
    const current = chatTurns.get(agent)
    const reply = current?.requestId === requestId && (current.dialogCards?.get(id) ?? current.generatedMedia?.get(id))
    if (reply) return ok({ message: reply })
    const turn = activeTurn(agent)
    const message = turn?.requestId === requestId ? turn.cards.get(id) : undefined
    return ok(message && catalog.enabled.has(message.templateId) ? { message } : {})
  })
  return {
    inspect,
    list: () => catalog.entries,
    enabled: () => config.enabled,
    canSend: () => config.enabled && catalog.enabled.size > 0,
    guideFor: agent => toolTurn(agent) ? guide : '',
    async dispose() {
      await Promise.all(remove.map(stop => stop()))
      await writes
    },
  }
}

import { registerRelinkRpc } from './host-rpc.mjs'

export const drawingFields = ['strokes']
export const drawingDescription = '用于画板模板。可以用 1–24 笔画出开场涂鸦。每笔含 tool（pen 或 highlight）、RGB 整数 color、1–12 的 width 和一组 [x,y] 坐标（0–1，左上为原点）。'
export const drawingStrokesSchema = {
  type: 'array', maxItems: 24,
  items: {
    type: 'object', required: ['tool', 'color', 'width', 'points'], additionalProperties: false,
    properties: {
      tool: { type: 'string', enum: ['pen', 'highlight'] },
      color: { type: 'integer', minimum: 0, maximum: 0xffffff },
      width: { type: 'number', minimum: 1, maximum: 12 },
      points: { type: 'array', minItems: 1, maxItems: 72, items: {
        type: 'array', minItems: 2, maxItems: 2, items: { type: 'number', minimum: 0, maximum: 1 },
      } },
    },
  },
}

export function readDrawingStrokes(list, { local = false } = {}) {
  if (!Array.isArray(list) || list.length > 24) return undefined
  const strokes = []
  for (const entry of list) {
    const { tool, color, width, points, mine } = entry ?? {}
    if ((tool !== 'pen' && tool !== 'highlight' && !(local && tool === 'eraser')) ||
        !Number.isInteger(color) || color < 0 || color > 0xffffff ||
        typeof width !== 'number' || !(width >= 1 && width <= 12) ||
        !Array.isArray(points) || points.length < 1 || points.length > 72 ||
        !points.every(point => Array.isArray(point) && point.length === 2 && point.every(n => typeof n === 'number' && n >= 0 && n <= 1))) {
      return undefined
    }
    strokes.push({ tool, color, width, points, ...(local && mine === true ? { mine: true } : {}) })
  }
  return strokes
}

const relayTool = {
  name: 'relink_draw_strokes',
  description: '提交这次续画新增的笔迹和给玩家的留言。',
  parameters: {
    type: 'object', required: ['note', 'strokes'], additionalProperties: false,
    properties: {
      note: { type: 'string', maxLength: 160 },
      strokes: { ...drawingStrokesSchema, minItems: 1, maxItems: 8 },
    },
  },
}

const relayPrompt = `你正在和玩家涂鸦接龙。根据已有画作添几笔，保留原有主体。坐标 0–1，左上角为原点，mine=true 是玩家笔迹。
调用 relink_draw_strokes 提交 1–8 笔新增笔迹和一句符合角色的短留言。画笔用 pen 或 highlight，颜色是 RGB 整数，笔宽 1–12，每笔尽量控制在 12 个点以内。
如果只能回复文字，直接返回这个格式的 JSON 对象：{"note":"短留言","strokes":[{"tool":"pen","color":15100763,"width":3,"points":[[0.2,0.4],[0.3,0.5]]}]}。`

const maxPreviewBytes = 128 * 1024
const sessionPattern = /^[\w.:-]{1,200}$/

function drawingReply(raw) {
  const first = raw.indexOf('{')
  const last = raw.lastIndexOf('}')
  if (first < 0 || last <= first) return undefined
  try {
    const reply = JSON.parse(raw.slice(first, last + 1))
    const strokes = readDrawingStrokes(reply.strokes)
    if (!strokes?.length) return undefined
    const note = typeof reply.note === 'string' ? reply.note.trim().slice(0, 160) : ''
    return { note, strokes }
  } catch {
    return undefined
  }
}

export function installCoDraw(ctx, enabled) {
  const pending = new Set()
  const stopped = new AbortController()
  const fail = (code, message) => ({ ok: false, error: { code: `coDraw/${code}`, message } })
  const modelFor = id => typeof id === 'string' && sessionPattern.test(id)
    ? ctx.agents.get(id)?.model.current() : undefined
  const attachmentStore = () => ctx.get?.('attachments')
  const capability = registerRelinkRpc(ctx.connection, 'relinkCoDraw/capability', async (args, signal) => {
    const model = modelFor(args?.sessionId)
    if (!enabled() || !model || !attachmentStore()) return { ok: true, value: { image: false } }
    try {
      const info = await ctx.llm.resolveModelInfo(model.provider, model.model, signal)
      return { ok: true, value: { image: info.inputModalities?.includes('image') === true } }
    } catch {
      return { ok: true, value: { image: false } }
    }
  })
  function modelFailure(failure) {
    if (failure?.status === 429) return fail('rate', '模型服务限流，稍后再续画')
    if (failure?.status === 401 || failure?.code === 'ACCOUNT_SIGN_IN_REQUIRED' || failure?.code === 'INVALID_CREDENTIAL') {
      return fail('auth', '模型授权已失效，请在「模型」里重新连接')
    }
    if (failure?.code === 'TIMEOUT') return fail('timeout', '模型续画超时，请重试')
    return fail('provider', '模型服务未完成续画，请重试')
  }
  const dispose = registerRelinkRpc(ctx.connection, 'relinkCoDraw/relay', async (args, signal) => {
    const { sessionId, role, description, note, strokes, previewPng } = args ?? {}
    const board = readDrawingStrokes(strokes, { local: true })
    if (!enabled()) return fail('disabled', '请先启用互动卡片')
    if (typeof sessionId !== 'string' || !sessionPattern.test(sessionId) ||
        typeof role !== 'string' || role.length > 120 || typeof description !== 'string' || description.length > 800 ||
        typeof note !== 'string' || note.length > 160 || !board) return fail('input', '画板内容无效')
    const model = modelFor(sessionId)
    if (!model) return fail('model', '请先为这段对话选择模型')
    if (pending.has(sessionId)) return fail('busy', 'TA 正在续画')
    pending.add(sessionId)
    const timeout = AbortSignal.timeout(45_000)
    const requestSignal = AbortSignal.any([signal, stopped.signal, timeout])
    try {
      const call = await ctx.llm.prepareCall({ provider: model.provider, model: model.model }, requestSignal, (_, info) => {
        const levels = info.reasoning?.efforts ?? []
        const effort = levels.find(level => level.id === 'off') ?? levels[0]
        return {
          maxTokens: Math.min(4096, info.defaultMaxTokens ?? 4096),
          ...(effort ? { reasoningEffort: effort.id } : {}),
        }
      })
      let text = ''
      let drawing
      let truncated = false
      const input = JSON.stringify({ role, description, note, strokes: board })
      const content = [{ type: 'text', text: input }]
      const attachments = previewPng && call.inputModalities?.includes('image') ? attachmentStore() : undefined
      if (attachments && typeof previewPng === 'string' && previewPng.length <= Math.ceil(maxPreviewBytes / 3) * 4 &&
          /^[A-Za-z0-9+/]+={0,2}$/.test(previewPng)) {
        const data = Buffer.from(previewPng, 'base64')
        if (data.length <= maxPreviewBytes) {
          try {
            const attachment = await attachments.saveImage({ data, mediaType: 'image/png' })
            content.push({ type: 'image', attachment })
          } catch {
            // Coordinate input is sufficient when the optional image cannot be prepared.
          }
        }
      }
      requestSignal.throwIfAborted()
      for await (const chunk of call.stream({
        ...call.config, signal: requestSignal,
        tools: [relayTool], system: content.length === 2
          ? `${relayPrompt}\n附图是当前整张画布。用它看整体构图，参考坐标选择落笔位置。`
          : relayPrompt,
        messages: [{ role: 'user', content }],
      })) {
        if (chunk.type === 'block-end' && chunk.block.type === 'tool-call' && chunk.block.name === relayTool.name) {
          drawing ??= drawingReply(chunk.block.arguments)
        } else if (chunk.type === 'text-delta') {
          text += chunk.text
          if (text.length > 32_000) return fail('reply', '模型返回的笔迹太长，请再试一次')
        } else if (chunk.type === 'finish') {
          switch (chunk.reason.kind) {
            case 'aborted': requestSignal.throwIfAborted(); return fail('aborted', '续画已取消')
            case 'error': return modelFailure(chunk.reason.failure)
            case 'max-tokens': truncated = true; break
          }
        }
      }
      requestSignal.throwIfAborted()
      drawing ??= drawingReply(text)
      if (drawing) return { ok: true, value: { note: drawing.note || note, strokes: drawing.strokes } }
      return truncated ? fail('truncated', '模型的笔迹输出到一半被截断，请重试') : fail('reply', 'TA 没有返回可画出的笔迹')
    } catch (error) {
      if (timeout.aborted) return fail('timeout', '模型续画超时，请重试')
      if (requestSignal.aborted) return fail('aborted', '续画已取消')
      return modelFailure(error)
    } finally {
      pending.delete(sessionId)
    }
  })
  return async () => {
    stopped.abort()
    await Promise.all([capability(), dispose()])
  }
}

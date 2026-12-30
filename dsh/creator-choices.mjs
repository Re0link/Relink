import { includeScopedTool } from './scoped-tool.mjs'
import { MediaError } from './resource-library.mjs'
import { randomBytes } from 'node:crypto'

const choiceKinds = { image: '图片', avatar: '选择头像', cover: '选择角色封面', video: '视频', speech: '语音', voice: '选择声音' }

function formCard(id, { title, intro, outro, fields, prompt }) {
  const valid = (s, n) => typeof s === 'string' && s && s.trim() === s && s.length <= n &&
    !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|【(?:富消息|表情包|语音):/u.test(s)
  const card = { type:'prompt-form', id }
  if (prompt !== undefined && typeof prompt !== 'boolean') throw new Error('prompt 必须为布尔值')
  if (prompt) card.prompt = true
  if (!valid(title, 48) || !Array.isArray(fields) || !fields.length || fields.length > 8 ||
      [intro, outro].some(s => s !== undefined && !valid(s, 320))) throw new Error('填空卡需要标题和 1 至 8 个字段')
  const labels = new Set()
  card.title = title
  if (intro) card.intro = intro
  if (outro) card.outro = outro
  card.fields = fields.map(({ label, hint, initial, options, optional }) => {
    if (!valid(label, 24) || labels.has(label) || hint !== undefined && !valid(hint, 80) ||
        initial !== undefined && !valid(initial, 120) || optional !== undefined && typeof optional !== 'boolean' ||
        options !== undefined && (!Array.isArray(options) || options.length < 2 || options.length > 12 ||
          !options.every(s => valid(s, 48)) || new Set(options).size !== options.length)) throw new Error('字段名称、选项或默认值无效')
    if (/(?:密钥|密码|访问令牌|api[ _-]?key|access[ _-]?token|^token$)/i.test(label))
      throw new Error('请改用 kind=model-key 并只提供服务信息，不要在填空卡中收集凭证')
    labels.add(label)
    return { label, hint, initial, options, optional }
  })
  return card
}

function choiceTool(chatTurns, sources, preferences) {
  const line = maxLength => ({ type: 'string', minLength: 1, maxLength })
  const config = {
    provider: { type:'string', description:'聊天协议 openai-completions、openai-responses、anthropic-messages、google-generative-ai。绘图、视频默认 openai-compatible。' },
    baseURL: { type:'string', description:'HTTPS 根地址，不带凭证' }, model: line(140),
    voice: line(140), size: line(32), steps:{type:'integer'},
    settingsHtml:{type:'string'}, settingsPath:{type:'string'},
  }
  return {
    name: 'relink_choices',
    description: '对话卡。model-key 用 title 指定已装平台，第三方兼容生图或视频只传 service 和已知的 config.baseURL。非敏感资料用 form，点选回答用 reply。' +
      '单独发图、视频或音频用 image、video、speech。选择头像、封面用 avatar、cover，试听并选择角色音色用 voice。' + '将返回的 marker 原样单独成段发出，等用户操作。',
    parameters: {
      type:'object', additionalProperties:false, required:['kind','title'],
      properties: {
        kind: { type:'string', enum:['reply','form','model-key',...Object.keys(choiceKinds)] },
        title: line(160),
        options: { type:'array', maxItems:4, items:line(64), description:'reply 用 2 至 4 条用户原话。' +
          '媒体传本轮生成或 relink_resources 查到的 1 至 4 个同类 resourceId，voice 省略。' },
        replies: {type:'array',minItems:2,maxItems:4,items:line(64),description:'让用户从图片、视频或音频中选择并回复时，按 options 顺序提供对应的简短回复。仅展示时省略。'},
        prompt: { type:'boolean', description:'仅在 form 用于编写创作提示词时设为 true，可整段自定义和复制。收集普通资料时省略，只提交填写的字段。' },
        intro:line(320), outro:line(320),
        fields: { type: 'array', minItems: 1, maxItems: 8, items: {
          type: 'object', additionalProperties: false, required: ['label'],
          properties: {
            label: line(24), hint: line(80), initial: line(120), optional: { type: 'boolean' },
            options: { type: 'array', minItems: 2, maxItems: 12, items: line(48) },
          },
        } },
        service: { type:'string', enum:['image','video','voice','chat'], description:'model-key 的服务类型，插件可省略' },
        config: { type:'object', additionalProperties:false, properties:config,
          description:'兼容生图和视频在生成时传模型，换模型不发卡。其他协议需要 provider、baseURL 和 model。已装插件省略。永远不填密钥。仅用户要求自定义设置页时才提供 settingsHtml 或 settingsPath。' },
      },
    },
    output: { schema:{type:'object'}, render:(_,result)=>[{type:'text',text:JSON.stringify(result)}] },
    async execute(args, context) {
      const { agent, signal, callId } = context
      signal.throwIfAborted()
      const current = chatTurns.get(agent)
      if (!current?.requestId || !callId) throw new Error('请在对话中使用选项卡')
      const { kind, title, options = [] } = args
      if (typeof title !== 'string' || !title.trim() || title.length > 160 ||
          /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]|【(?:富消息|表情包|语音):/u.test(title)) throw new Error('选项卡标题无效')
      const enabled = key => !preferences || preferences.forWork(current.work, current.role?.id, current.model).enabled(key)
      if (!enabled('forms')) throw new Error(current.work ? '请先开启创作辅助，点输入框旁的「＋」→「工具箱」→「更多工具」→「创作辅助」。' : '请先开启创作辅助，点输入框旁的「＋」→「工具箱」→「创作辅助」。')
      if (kind === 'reply' || kind === 'form' || kind === 'model-key') {
        const calls = current.dialogCalls ??= new Map()
        if (calls.has(callId)) return calls.get(callId)
        if (calls.size >= 8) throw new Error('本轮选项卡已达上限')
        if (kind === 'model-key') {
          if (title.length > 64 || Object.keys(args).some(k=>!['kind','title','service','config'].includes(k)) ||
              (args.service != null && !['image','video','voice','chat'].includes(args.service)) ||
              (args.config && Object.keys(args.config).some(k=>!Object.hasOwn(config,k)))) return { error:'密钥卡只接受服务参数，密钥由用户在应用内填写' }
          if (!sources?.prepareKey) return { error:'模型服务尚未就绪' }
          const result = sources.prepareKey(title.trim(),args.service,args.config,context)
          calls.set(callId,result)
          return result
        }
        if (kind === 'reply' && (!Array.isArray(options) || options.length < 2 || options.length > 4 ||
            !options.every(v=>typeof v === 'string' && v.trim() && v.length <= 64))) throw new Error('快捷回复需要 2 至 4 个选项')
        const id = randomBytes(9).toString('base64url')
        const card = kind === 'form' ? formCard(id,args) : {type:'choices', id, kind, title:title.trim(), options}
        const cards = current.dialogCards ??= new Map()
        cards.set(id,card)
        const result = { marker:'【富消息:' + id + '】' }
        calls.set(callId,result)
        return result
      }
      const turn = current
      const previous = turn.mediaCalls?.get(callId)
      if (previous) return previous
      const valid = (text, max) => typeof text === 'string' && text.trim() && text.length <= max &&
        !/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/u.test(text)
      if (typeof kind !== 'string' || !Object.hasOwn(choiceKinds, kind) || !valid(title, 48) || /【(?:富消息|表情包|语音):/u.test(title) ||
          !Array.isArray(options) || options.length > 4 || !options.every(item => valid(item, 64)) ||
          (kind === 'voice' ? options.length !== 0 : options.length < 1)) {
        throw new Error('选项数量或内容错误')
      }
      const items = options.map(item => item.trim())
      if (new Set(items).size !== items.length || items.some(item => turn.mediaKinds?.get(item) !== (kind === 'avatar' || kind === 'cover' ? 'image' : kind))) {
        throw new Error('请使用本轮生成或查到的不同同类资源')
      }
      const { replies } = args
      if (replies !== undefined && (!['image','video','speech'].includes(kind) || !Array.isArray(replies) ||
          replies.length < 2 || replies.length !== items.length || !replies.every(item => valid(item,64) &&
          !/【(?:富消息|表情包|语音):/u.test(item)) || new Set(replies.map(v=>v.trim())).size !== items.length))
        throw new Error('请给每个媒体选项配一条不同的回复')
      let optionsToShow = items
      const skipped = []
      if (turn.pinResource && kind !== 'voice') {
        const pinned = await Promise.allSettled(items.map(item => turn.pinResource(item, signal)))
        signal.throwIfAborted()
        optionsToShow = []
        for (const [index, entry] of pinned.entries()) {
          if (entry.status === 'fulfilled') optionsToShow.push(entry.value)
          else {
            const error = entry.reason
            const reason = error instanceof MediaError ? error.message :
              error?.code === 'ENOENT' ? '文件已移除，请刷新资源库' :
              error?.code === 'ENOSPC' ? '存储空间不足' : '无法读取或保存聊天副本'
            skipped.push({ resourceId: items[index], reason })
          }
        }
        if (!optionsToShow.length || (replies && skipped.length)) throw new Error(skipped[0].reason)
        if (turn !== chatTurns.get(agent) || !enabled('forms')) throw new Error('对话已结束')
        if (turn.mediaCalls?.has(callId)) return turn.mediaCalls.get(callId)
      }
      const calls = turn.mediaCalls ??= new Map()
      if (calls.size >= 8) throw new Error('本轮准备的卡片已达上限')
      const id = randomBytes(9).toString('base64url')
      const cards = turn.dialogCards ??= new Map()
      const direct = ['image','video','speech'].includes(kind) && optionsToShow.length === 1
      cards.set(id, { type: direct ? 'media' : 'choices', id, title: title.trim(), kind, options: optionsToShow, ...(replies && { replies }) })
      const result = { marker: `【富消息:${id}】`, templateName: choiceKinds[kind] }
      if (skipped.length) result.skipped = skipped
      calls.set(callId, result)
      return result
    },
  }
}

export function installCreatorChoices(ctx, chatTurns, sources, preferences) {
  return includeScopedTool(ctx.tools, choiceTool(chatTurns, sources, preferences),
    agent => !!chatTurns.get(agent)?.requestId && (!preferences || preferences.enabledForAgent(agent, 'forms')))
}

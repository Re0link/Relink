import { z } from 'zod'
import { includeScopedTool } from './scoped-tool.mjs'

const input = z.strictObject({
  action: z.enum(['roles','read','resources','avatar','cover','mode','setClip','crop','removeClip']),
  role: z.string().trim().min(1).max(128).optional().describe('目标角色全名，省略为当前角色。roles 查询可用角色。'),
  type: z.enum(['image','video']).optional().describe('resources 必填，可用 query 搜索素材，offset 翻页。'),
  query: z.string().max(128).optional(),
  offset: z.int().nonnegative().optional(),
  resourceId: z.string().regex(/^[a-f0-9]{32}\.[a-z0-9]+$/).optional().describe('本轮生成或查到的资源。avatar 静态头像、cover 封面用图片，setClip 用 MP4/WebM/MOV/M4V/MKV/GIF/WebP 或 4×4 PNG 精灵图。'),
  slot: z.string().trim().min(1).max(32).optional().describe('动作键，read 返回标准动作和已用键。setClip 可新建。crop 调整已有视频，removeClip 移除指定动作。'),
  mode: z.enum(['static','dynamic']).optional().describe('mode 切换已有形象。avatar 默认切静态，setClip 默认切动态。'),
  zoom: z.number().min(1).max(5).optional(),
  x: z.number().min(-1).max(1).optional().describe('取景左右位置，-1 最左，0 居中，1 最右'),
  y: z.number().min(-1).max(1).optional().describe('取景上下位置，-1 顶部，1 底部'),
  startMs: z.int().nonnegative().optional(),
  endMs: z.int().positive().nullable().optional().describe('视频结束毫秒，null 到片尾。仅修改传入项。'),
})
const parameters = z.toJSONSchema(input, { target:'draft-7', io:'input' })
const invalid = message => ({ status:'invalid', message })
const unavailable = {status:'unavailable'}
const pose = ['zoom','x','y']
const trim = [...pose,'startMs','endMs']
const fields = {
  roles: [], resources: ['type','query','offset'], read: ['role'],
  avatar: ['role','resourceId','mode',...pose], cover: ['role','resourceId',...pose],
  mode: ['role','mode'], setClip: ['role','resourceId','slot','mode',...trim],
  crop: ['role','slot',...trim], removeClip: ['role','slot'],
}

export function installPortraitTools(ctx, turns, review, library) {
  const lifetime = new AbortController()
  const writes = new WeakMap()
  // Tool declarations are captured on every model step. Only execute reads roles or opens media.
  const enabled = agent => {
    const turn = turns.get(agent)
    return !!(turn?.requestId && turn.role?.id && !lifetime.signal.aborted)
  }
  const remove = includeScopedTool(ctx.tools, {
    name: 'relink_portrait',
    description: '管理自己或其他角色的形象。read 查形象，resources 查已有图片或视频。按用户要求更换头像、封面、切换模式、增删动作或裁剪视频。保存由用户确认，只有 applied 才已生效。',
    parameters,
    output: {schema:{type:'object'},render:(_,result)=>[{type:'text',text:JSON.stringify(result)}]},
    async execute(raw, {agent, signal, callId}) {
      signal.throwIfAborted()
      if (!enabled(agent)) return unavailable
      const parsed = input.safeParse(raw)
      if (!parsed.success) return invalid('请检查动作、素材编号和裁剪参数')
      const {action, ...draft} = parsed.data
      if (Object.keys(draft).some(key => !fields[action].includes(key))) return invalid('该操作不支持所传参数')
      const turn = turns.get(agent)
      const until = AbortSignal.any([signal,lifetime.signal])
      const active = () => !until.aborted && turn === turns.get(agent)
      const ask = async (tool, args, before) => {
        if (!active()) return unavailable
        const value = await review(agent.session.id, {
          kind:'creator', tool:'portrait.' + tool, roleId:turn.role.id, workId:turn.role.workId,
          read:tool !== 'apply', draft:args, before,
        }, until)
        return typeof value === 'string' ? {status:value} : value
      }
      if (action === 'roles') return ask('roles', {})
      if (action === 'read') return ask('read', draft)
      if (action === 'resources') {
        if (!draft.type) return invalid('请指定 image 或 video')
        return library()?.tool.execute(draft, {agent,signal:until}) ?? unavailable
      }
      if (!callId) return unavailable
      if (['setClip','crop','removeClip'].includes(action) && !draft.slot) return invalid('缺少动作键 slot')
      if (action === 'mode' && !draft.mode) return invalid('请指定 static 或 dynamic')
      if (action === 'crop' && !trim.some(key => key in draft)) return invalid('请指定取景或时段')
      let calls = writes.get(turn)
      if (!calls) writes.set(turn,calls=new Map())
      if (calls.has(callId)) return calls.get(callId)
      const apply = async () => {
        const media = library()
        const file = draft.resourceId && media?.selected(turn,draft.resourceId)
        if (['avatar','cover','setClip'].includes(action)) {
          if (!file || !(action === 'setClip' ? ['video','image'] : ['image']).includes(file.info.kind))
            return invalid('请先从本轮生成结果或 resources 选择匹配的素材')
        }
        const current = await ask('read', {role:draft.role})
        if (current.status !== 'applied') return current
        if (!active()) return unavailable
        let staged
        try {
          if (draft.resourceId) {
            try {
              staged = await media.stagePortrait(turn,draft.resourceId,until)
            } catch {
              return active() ? invalid('素材不可用，请重新查找') : unavailable
            }
            const {id} = staged
            const video = file.info.kind === 'video'
            if (action === 'setClip' && !video && (!/\.(gif|png|webp)$/.test(id) || trim.some(k => k in draft)))
              return invalid('动态图片须为 GIF、WebP 或 4×4 PNG，仅视频支持取景和时段')
            draft.resourceId = id
          }
          return await ask('apply', {...draft,action,role:current.data.name},current.data)
        } finally {
          await staged?.release?.()
        }
      }
      const result = Promise.resolve().then(apply)
      calls.set(callId,result)
      return result
    },
  }, enabled)
  return () => { lifetime.abort(); return remove() }
}

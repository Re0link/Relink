import { randomUUID } from 'node:crypto'
import { describeWorkFont } from './resource-library.mjs'
import { Service } from '@deepseek-ai/cordis'
import { z } from 'zod'
import { installAccountAccess } from './creator-accounts.mjs'
import { includeScopedTool } from './scoped-tool.mjs'

const object = z.strictObject
const id = z.string().min(1)
const text = z.string()
const revision = { expectedRevision:id }
const changes = fields => object(fields).partial().refine(v => Object.keys(v).length > 0)
const role = {description:text, opening:text}
const card = {
  name:z.string().trim().min(1).max(32), description:z.string().max(120),
  html:z.string().trim().min(1).max(262144).refine(s => Buffer.byteLength(s) <= 262144),
  action:z.enum(['none','reveal','red-packet','co-draw']).optional(),
  example:z.string().max(80).optional(), pendingStatus:z.string().max(48).regex(/^[^\r\n]*$/).optional(),
}
const appearance = {
  replyToolbar:z.boolean().describe('助手模式下显示回复功能栏，关闭后长按回复操作'),
  bubbles:z.boolean(), names:z.boolean(), timeMode:z.enum(['smart','inline','off']),
  fontSize:z.number().min(13).max(20), avatarSize:z.number().min(28).max(52),
  lineHeight:z.number().min(1.2).max(2.2), letterSpacing:z.number().min(0).max(3),
}
const connector = object({
  name:z.string().regex(/^[a-zA-Z0-9_-]{1,32}$/),
  url:z.url({protocol:/^https?$/}).refine(value => {
    const url = new URL(value)
    return !url.username && !url.password && !url.search && !url.hash
  }).optional(),
  command:z.string().trim().min(1).max(512).regex(/^[^\r\n]+$/).optional(),
  args:z.array(z.string().max(512).regex(/^[^\r\n]*$/)).max(32).optional(),
}).refine(v => v.url ? !v.command && !v.args : !!v.command)

const schema = input => JSON.parse(JSON.stringify(z.toJSONSchema(input, {target:'draft-7', io:'input'})))
const conflict = {status:'conflict', message:'请重新读取当前版本再提交'}
const unavailable = {status:'unavailable'}
const limit = 12000

class CreatorService extends Service {
  constructor(ctx,attach) {
    super(ctx,'relinkCreator')
    this.version = 1
    this.attach = attach
  }
  register(definition) {
    const owner = this.ctx.fiber.entry?.options.name
    if (!owner) throw Error('需要已安装的包')
    return this.attach(owner,definition)
  }
}

// Declarations and JSON schemas live for one plugin installation. DSH rechecks
// visibility on each model step, without loading role data or walking the library.
export function installCreatorTools(ctx, turns, review, cards, preferences, library, stickers, mediaAccounts) {
  const groups = new Map()
  const operations = new Map()
  const states = new WeakMap()
  const visible = agent => {
    const turn = turns.get(agent)
    if (!turn?.requestId || !turn.role?.id) return false
    const preset = ctx.get('agentPresets')?.composedPreset(agent.ctx)
    return preset === 'relink-chat' || preset === 'relink-create'
  }
  function group(key, name, enabled = () => true) {
    const entries = []
    groups.set(key, {name,enabled,entries})
    return (action, description, input, write, run, confirmation = write ? 'client' : 'none') => {
      const capability_id = key + '.' + action
      if (operations.has(capability_id)) throw Error('Duplicate action ' + capability_id)
      entries.push({capability_id,description,parameters:schema(input),confirmation})
      operations.set(capability_id, {enabled,input,write,run})
    }
  }
  const requestAccount = installAccountAccess(ctx,group,preferences,library,mediaAccounts)
  const roles = group('role','角色资料，读取当前角色原稿或新建角色，保留 {{char}} 和 {{user}}，不改记忆')
  const spaces = group('space','已入库空间，创建及更新网页请用 relink_publish_space', turn => preferences.forWork(turn.work, turn.role.id, turn.model).enabled('space'))
  const display = group('display','当前聊天模式的全局外观')
  const beauty = group('beauty','全局聊天美化，选择已安装的样式')
  const fonts = group('font','全局字体，可换界面、双方聊天或仅角色回复，支持下载及工作区导入')
  const settings = group('settings','应用主题，仅限跟随系统、浅色、深色')
  const templates = group('card','互动卡片库，发送另用 relink_rich_card', () => !!cards())
  const resources = group('resource','查找和引用用 relink_resources，选好后可导入媒体',()=>!!library())
  const emoji = group('sticker','当前角色的表情包管理，不会开启发送开关',()=>!!stickers())
  async function hostEdit(c,tool,draft,commit) {
    const reply = await c.ask(tool,draft)
    if (reply.status !== 'approved') return reply
    if (!c.active()) return unavailable
    try {
      const result = await commit()
      return {operationId:reply.operationId,...result}
    } catch {
      c.signal.throwIfAborted()
      return {operationId:reply.operationId,status:'unknown',message:'请先核对目录，勿重复提交'}
    }
  }
  resources('import','将 relink_resources 本轮查到的工作区媒体复制进资源库',object({resourceId:id}),true,async(c,args)=>{
    const owner = library()
    const file = owner.selected(c.turn,args.resourceId)
    if (file?.info.source !== 'workspace' || !file.info.kind) return unavailable
    return hostEdit(c,'resource.import',file.info,async()=> owner !== library() ? unavailable :
      {status:'applied',data:await owner.importWorkspace(c.turn,file,c.signal)})
  })
  const folderId = z.string().regex(/^[a-f0-9]{32}$/)
  const sticker = c => stickers()?.forCreator(c.turn.role.id)
  const outcome = result => result.ok ? {status:'applied',data:result.value} :
    {status:result.error.code.endsWith('conflict')?'conflict':'failed',message:result.error.message}
  emoji('list','列出文件夹、表情包名称及 ID',object({}),false,c=>sticker(c)?.handlers.catalog().value ?? unavailable)
  emoji('createFolder','新建表情包文件夹',object({name:z.string().trim().min(1).max(40)}),true,(c,args)=>{
    const owner = sticker(c)
    return hostEdit(c,'sticker.createFolder',args,async()=> !owner || owner!==sticker(c) ? unavailable :
      outcome(await owner.handlers.setFolder(args)))
  })
  emoji('import','从本轮资源或生成结果导入图片',object({resourceId:id,folderId:folderId.optional()}),true,(c,args)=>{
    const source = library()
    const file = source?.reference(c.turn,args.resourceId,'image')
    const owner = sticker(c)
    const folder = args.folderId ? owner?.folderName(args.folderId) : '根目录'
    if (!file || !owner || !folder) return unavailable
    const name = file.info.name ?? args.resourceId
    return hostEdit(c,'sticker.import',{name,folder,resourceId:args.resourceId},async()=>{
      if (source !== library() || owner!==sticker(c) || args.folderId && owner.folderName(args.folderId)!==folder) return conflict
      const fd = await source.current(file)
      try {
        return outcome(await owner.storeImage(name,fd.createReadStream({end:file.info.size-1}),args.folderId ?? null,c.signal))
      } finally { await fd.close() }
    })
  })
  for (const [action,label,fields] of [['rename','重命名',{name:z.string().trim().min(1).max(120)}],
    ['move','移动到文件夹，null 为根目录',{folderId:folderId.nullable()}]]) {
    emoji(action,label,object({id,...fields}),true,(c,args)=>{
      const owner = sticker(c)
      const before = owner?.describe(args.id)
      const folder = args.folderId ? owner?.folderName(args.folderId) : '根目录'
      if (!before || !folder) return unavailable
      return hostEdit(c,'sticker.'+action,{original:before.name,...args,...(action==='move'?{folder}:{})},async()=>{
        if (owner!==sticker(c) || args.folderId && owner.folderName(args.folderId)!==folder) return conflict
        return outcome(await owner.handlers[action]({...args,before}))
      })
    })
  }
  async function snapshot(call, key, action) {
    const reply = await call.ask(action, {}, true)
    if (reply.status !== 'applied' || !reply.data) return reply
    const store = (key, value) => {
      const revision = randomUUID()
      call.state.before.set(key,{revision,value})
      return {...value,revision}
    }
    if (key === 'space') return {items:reply.data.items.map(item=>store('space:'+item.id,item)),icons:reply.data.icons}
    return store(key,reply.data)
  }
  async function patch(call, key, action, args) {
    const before = call.state.before.get(key)
    if (!before || before.revision !== args.expectedRevision) return conflict
    const reply = await call.ask(action,args,false,before.value)
    if (reply.status !== 'rejected') call.state.before.delete(key)
    return reply
  }
  roles('read','读取当前角色人设和开场白原稿',object({}),false, c=>snapshot(c,'role','role.read'))
  roles('create','新建角色，不切换会话',object({name:z.string().trim().min(1).max(64),...role,opening:text.optional()}),true,
    (c,args)=>c.ask('role.create',args))
  roles('patch','先 role.read，只提交要改的字段',object({roleId:id,...revision,changes:changes(role)}),true,
    (c,args)=>args.roleId === c.turn.role.id ? patch(c,'role','role.patch',args) : conflict)
  spaces('list','查询已入库空间及可用图标，不读取存档',object({}),false,c=>snapshot(c,'space','space.list'))
  spaces('patch','修改空间名称、图标或侧栏入口',object({id,...revision,changes:changes({
    title:z.string().trim().min(1).max(64),icon:z.string().min(1).max(16),sidebar:z.boolean(),
  })}),true,(c,args)=>patch(c,'space:'+args.id,'space.patch',args))
  display('read','读取当前模式显示设置',object({}),false,c=>snapshot(c,'display','display.read'))
  display('patch','调整当前模式外观',object({...revision,changes:changes(appearance)}),true,
    (c,args)=>patch(c,'display','display.patch',args))
  beauty('list','读取当前选择和各部件样式 ID',object({}),false,c=>snapshot(c,'beauty','beauty.list'))
  beauty('apply','按部件选择已有样式，空字符串还原默认。将重置所选部件的调色，其他部件不变',object({
    ...revision,changes:changes(Object.fromEntries(['composer','userBubble','replyBubble','frame'].map(k=>[k,z.string().max(256)]))),
  }),true,(c,args)=>patch(c,'beauty','beauty.apply',args))
  fonts('list','查询已装字体、可下载字体和全局选择。happy 是内置圆润字体，system 为系统默认，聊天 inherit 跟随界面。',object({}),false,c=>snapshot(c,'font','font.list'))
  const fontId = id.max(64)
  const target = z.enum(['ui','chat','reply','both','library'])
  fonts('apply','先 font.list。选已装字体，ui 改界面，chat 改聊天，repliesOnly 仅替换角色回复。换全套设 ui 且 chat 为 inherit。',object({...revision,changes:changes({ui:fontId,chat:fontId,repliesOnly:z.boolean()})}),true,
    (c,args)=>{
      const state = c.state.before.get('font')?.value
      if (!state) return conflict
      const {ui,chat} = args.changes
      if ((ui && !Object.hasOwn(state.installed,ui)) || (chat && chat!=='inherit' && !Object.hasOwn(state.installed,chat))) return unavailable
      return patch(c,'font','font.apply',args)
    })
  fonts('download','先 font.list。下载 downloads 中的字体。target 为 ui 界面、chat 双方聊天、reply 仅角色、both 全套、library 仅添加。',object({...revision,id:fontId,target}),true,
    (c,args)=>Object.hasOwn(c.state.before.get('font')?.value.downloads??{},args.id)?patch(c,'font','font.download',args):unavailable)
  fonts('import','先 font.list。从当前创造工作区导入 TTF/OTF 相对路径，最大 32 MB。target 与 font.download 相同。',object({...revision,path:text.max(512).regex(/^[^\x00-\x1f\u202a-\u202e\u2066-\u2069]+\.(ttf|otf)$/i),target}),true,
    async(c,args)=>{
      if(c.state.before.get('font')?.revision!==args.expectedRevision)return conflict
      let file
      try {file=await describeWorkFont(c.turn,args.path,c.signal)} catch {c.signal.throwIfAborted();return unavailable}
      return patch(c,'font','font.import',{...args,...file})
    })
  settings('read','读取全局明暗主题',object({}),false,c=>snapshot(c,'settings','settings.read'))
  settings('patch','选择应用主题',object({...revision,changes:object({theme:z.enum(['system','light','dark'])})}),true,
    (c,args)=>patch(c,'settings','settings.patch',args))
  templates('list','列出卡片及开关',object({}),false,()=>({enabled:cards().enabled(),items:cards().list()}))
  templates('read','读取模板源码和版本',object({id}),false,(_,args)=>cards().inspect(args.id) ?? unavailable)
  templates('preview','仅预览，不保存',object(card),true,(c,args)=>c.ask('card.preview',args))
  function editCard(c,args,action) {
    const before = cards().inspect(args.id)
    if (!before || before.revision !== args.expectedRevision || args.action && args.action !== before.action) return conflict
    return c.ask(action,{...args,...(action === 'card.save' ? {action:before.action} : {})},false,before)
  }
  templates('save','新增卡片省略 id，更新须先 read 并保留原动作。提交完整模板，用户预览确认后保存',
    z.union([object(card),object({...card,id,...revision})]),true,
    (c,args)=>args.id ? editCard(c,args,'card.save') : c.ask('card.save',args))
  templates('setEnabled','只改指定卡片的开关',object({id,...revision,active:z.boolean()}),true,
    (c,args)=>editCard(c,args,'card.setEnabled'))

  const remove = []
  if (ctx.fiber) {
    const installed = new Set()
    remove.push(()=>{ for (const release of installed) release() })
    new CreatorService(ctx,(owner,{id:local,name,operations:actions})=>{
      const key = 'plugin:' + owner + ':' + id.parse(local)
      if (groups.has(key)) throw Error('能力组已登记')
      const lifetime = new AbortController()
      const entries = []
      const pending = new Map()
      const title = name || local
      for (const item of actions) {
        const capability_id = key + '.' + id.parse(item.id)
        const {execute,write} = item
        const description = item.description || item.id
        if (pending.has(capability_id) || operations.has(capability_id) || typeof execute!=='function' ||
            typeof write!=='boolean' || item.parameters?.type!=='object' || item.output?.type!=='object') throw Error('插件操作无效')
        const input = z.fromJSONSchema({...item.parameters,additionalProperties:false})
        const output = z.fromJSONSchema({...item.output,additionalProperties:false})
        entries.push({capability_id,description,parameters:schema(input),output:schema(output),confirmation:write?'client':'none'})
        pending.set(capability_id,{input,write,enabled:()=>!lifetime.signal.aborted,async run(c,args){
          const signal = AbortSignal.any([c.signal,lifetime.signal])
          let operationId
          if (write) {
            const decision = await c.ask('plugin.run',{owner,capability_id,description,arguments:args},false,undefined,signal)
            if (decision.status!=='approved') return decision
            operationId = decision.operationId
          }
          if (signal.aborted || !c.active()) return unavailable
          const finished = write && new AbortController()
          try {
            const options = {signal}
            if (write) {
              const until = AbortSignal.any([signal,finished.signal])
              options.request = input => requestAccount({...c,signal:until},input)
            }
            const data = output.parse(await execute(args,options))
            return {status:'applied',operationId,data}
          } catch {
            return {status:write?'unknown':'failed',operationId}
          } finally {
            if (finished) finished.abort()
          }
        }})
      }
      groups.set(key,{name:title,entries,enabled:()=>!lifetime.signal.aborted})
      for (const [name,operation] of pending) operations.set(name,operation)
      const release = ()=>{
        if (!installed.delete(release)) return
        groups.delete(key)
        for (const name of pending.keys()) operations.delete(name)
        lifetime.abort()
      }
      installed.add(release)
      return release
    })
  }
  function tool(name,description,input,run) {
    remove.push(includeScopedTool(ctx.tools,{
      name,description,parameters:schema(input),
      output:{schema:{type:'object'},render:(_,value)=>[{type:'text',text:JSON.stringify(value)}]},
      async execute(args,{agent,signal,callId}) {
        signal.throwIfAborted()
        if (!visible(agent)) return unavailable
        const parsed = input.safeParse(args)
        if (!parsed.success) return {status:'invalid',executed:false,parameters:schema(input)}
        const turn = turns.get(agent)
        let state = states.get(turn)
        if (!state) states.set(turn,state={before:new Map(),writes:new Map(),pages:new Map()})
        const once = fn => {
          if (!callId) return unavailable
          if (!state.writes.has(callId)) state.writes.set(callId,Promise.resolve().then(fn))
          return state.writes.get(callId)
        }
        const ask = async (tool,draft,read=false,before,until=signal) => {
          if (turns.get(agent) !== turn || !visible(agent)) return unavailable
          const reply = await review(agent.session.id,{kind:'creator',tool,roleId:turn.role.id,workId:turn.role.workId,draft,before,read},until)
          return typeof reply === 'string' ? {status:reply} : reply
        }
        return run({turn,state,once,ask,signal,active:()=>!signal.aborted && turns.get(agent)===turn && visible(agent)},parsed.data)
      },
    },visible))
  }
  tool('relink_list_toolsets','查询当前对话可用的 Relink 能力组。',object({}),({turn})=>({
    toolsets:[...groups].filter(([,g])=>g.enabled(turn)).map(([id,g])=>({id,name:g.name,count:g.entries.length})),
  }))
  tool('relink_describe_toolset','查询操作参数、影响和确认方式。',object({
    toolset_id:id,operation_ids:z.array(id).optional(),
  }),({turn},{toolset_id,operation_ids})=>{
    const group = groups.get(toolset_id)
    return group?.enabled(turn) ? {operations:group.entries.filter(e=>!operation_ids || operation_ids.includes(e.capability_id))} : unavailable
  })
  tool('relink_call_capability','按说明执行，确认方式见各操作声明。续读只传 result。未知结果先核对，禁止重复提交。',
    object({capability_id:id.optional(),arguments:z.record(z.string(),z.unknown()).optional(),result:id.optional()}),
    async (c,args)=>{
      const pages = c.state.pages
      const profile = preferences.forWork(c.turn.work,c.turn.role.id,c.turn.model)
      const access = args.capability_id?.startsWith('account.') ? 'forms' : 'creator'
      function page(content, owner) {
        if (content.length <= limit) return {content}
        const result = randomUUID()
        if (pages.size >= 8) pages.delete(pages.keys().next().value)
        pages.set(result,{owner,content:content.slice(limit)})
        return {content:content.slice(0,limit),result}
      }
      if (args.result) {
        if (Object.keys(args).length !== 1 || !pages.has(args.result)) return unavailable
        const {owner,content} = pages.get(args.result)
        pages.delete(args.result)
        return profile.enabled(owner) ? page(content,owner) : unavailable
      }
      if (!profile.enabled(access)) return unavailable
      const op = operations.get(args.capability_id)
      if (!op?.enabled(c.turn)) return unavailable
      const parsed = op.input.safeParse(args.arguments ?? (op.write ? undefined : {}))
      if (!parsed.success) return {status:'invalid',executed:false,parameters:schema(op.input)}
      const run = async () => {
        const value = await op.run(c,parsed.data)
        const content = JSON.stringify(value)
        return content.length > limit ? page(content,access) : JSON.parse(content)
      }
      return op.write ? c.once(run) : run()
    })
  tool('relink_open_connector','请求打开 DSH 官方 MCP 添加页，由用户确认并填写密钥。传名称及 url 或 command 和 args，禁止包含凭据。',
    connector,(c,args)=>c.once(()=>c.ask('mcp.add',args)))
  return () => Promise.all(remove.map(stop=>stop()))
}

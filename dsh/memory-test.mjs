import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { access, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { Context } from '@deepseek-ai/cordis'
import { createUserMessage } from '@deepseek-ai/dsh-llm'
import { parseDelivery } from './memory-compaction.mjs'
import { applyChanges, profile, openMemory, readPortrait } from './memory-store.mjs'
import { installRoleMemory } from './role-memory.mjs'

const load = createRequire(import.meta.resolve('@deepseek-ai/dsh-base'))
const { BasicCompactionEngine } = load('@deepseek-ai/dsh-compaction-basic')
const { Session } = load('@deepseek-ai/dsh-session-store')
const { ArraySessionData } = createRequire(load.resolve('@deepseek-ai/dsh-session-store'))('@deepseek-ai/dsh-session-data')
const { ToolsService } = load('@deepseek-ai/dsh-tools')
const { NativeToolRegistry, ToolStep } = load('@deepseek-ai/dsh-tools/pipeline')
const root = await mkdtemp(join(tmpdir(), 'relink-memory-'))
const ctx = new Context()
let memoryEnabled = true
ctx.provide('relinkFeatures',{memory:{get:()=>memoryEnabled}})
const routes = new Map()
ctx.provide('connection', { fetch: { register(spec) {
  routes.set(spec.path, spec)
  return () => routes.delete(spec.path)
} } })
ctx.provide('systemPrompt', { tools() {} })
const tools = new ToolsService(ctx)
const detach = tools.setRoot(new NativeToolRegistry())
const session = Session.fromData(new ArraySessionData({ header: { id: 'a' }, events: [], inheritedEventCount: 0 },
  { getState: () => undefined }), { mode: 'create' })
ctx.provide('sessions', { get: id => id === 'a' ? session : undefined })
const agent = { session, model: { current: () => ({ provider: 'test', model: 'dialogue' }) } }
const signal = new AbortController().signal
const calls = []
const empty = { moments: [], summary: '在等雨停', about_me: '', about_you: '' }
let answer = empty
let during
let failure
ctx.provide('llm', {
  resolveModelInfo: async () => ({ defaultMaxTokens: 4096 }),
  async *stream(options) {
    calls.push(options)
    if (during) await during()
    if (failure && options.tools) {
      if (failure instanceof Error) throw failure
      yield { type: 'finish', reason: { kind: 'error', failure } }
      return
    }
    const block = typeof answer === 'string' ? { type: 'text', text: answer } :
      { type: 'tool-call', id: 't1', name: 'submit_compaction', arguments: JSON.stringify(answer) }
    yield { type: 'block-end', index: 0, block }
    yield { type: 'finish', reason: { kind: block.type === 'text' ? 'stop' : 'tool-calls' } }
  },
})
let size = 100
ctx.provide('tokenMeter', {
  measure: s => ({ nodes: s.surface.nodes.map(seq => ({ seq, tokens: 500, heuristicTokens: 500 })) }),
  estimateMessage: () => size,
})
ctx.provide('sessionProjections', { register: () => Promise.resolve() })
const engine = new BasicCompactionEngine(ctx, { auto: false, quoteTokens: 0 })
let native = 0
engine.summarize = async () => {
  native++
  return { provider: 'test', model: 'dialogue', summary: [{ type: 'text', text: '默认摘要' }] }
}
function say(text) {
  return session.append('user/message', createUserMessage({ content: [{ type: 'text', text }], source: { kind: 'user' } }), { surfaceOp: 'append' })
}
async function rpc(action, args = {}) {
  const method = 'relinkMemory/' + action
  const request = new Request('http://localhost/api/' + method, {
    method: 'POST', body: JSON.stringify({ type: 'client-request', method, rpcId: '1', payload: { args: { sessionId: 'a', roleId: 'role-a', ...args } } }),
  })
  const { result } = await (await routes.get('/api/' + method).fetch(request)).json()
  assert.equal(result.ok, true, JSON.stringify(result.error))
  return result.value
}
const compact = () => engine.compactRegion(session.surface.nodes[0], session.surface.nodes.at(-2), agent, signal)
const chats = new WeakMap()
let allowMemory = false
const preferences = {
  enabledForAgent: (owner, key) => owner === agent && key === 'memory' && allowMemory,
  forWork: (work, id) => ({ enabled: key => !work && id === 'role-a' && key === 'memory' && allowMemory }),
}
let plugin = await installRoleMemory(ctx, chats, preferences, root)
try {
  const store = await openMemory(root)
  const firstSettings = store.settings('one')
  for (let i=0; i<100; i++) assert.equal(store.settings('one'), firstSettings)
  await store.configure('two', {enabled:false})
  await store.configure('one', {enabled:true})
  assert.equal(store.settings('one'), firstSettings)
  await store.configure('one', {model:{provider:'test',model:'organize'}})
  assert.notEqual(store.settings('one'), firstSettings)
  assert.deepEqual(await store.settings('two'), {enabled:false,model:null})
  await store.purgeRole('one')
  assert.deepEqual(await store.settings('one'), {enabled:true,model:null})
  const workspace = (await rpc('workspace')).directory
  assert.equal((await rpc('workspace', {sessionId:'second'})).directory, workspace)
  const separate = (await rpc('workspace', {roleId:'role-b'})).directory
  assert.notEqual(workspace, separate)
  await access(workspace)
  await assert.rejects(store.workspace('../outside'))
  const template = '- **{{char}}** 和 {{user}} {{other}}'
  await store.document('names', 0, [{ section: '关于你', page: 0, text: template }], () => {})
  const named = store.prompt('names', { name: '纸鸢', userName: '小雨' })
  for (let i = 0; i < 100; i++) assert.equal(store.prompt('names', { name: '纸鸢', userName: '小雨' }), named)
  assert.match(await named, /纸鸢\*\* 和 小雨 \{\{other\}\}/)
  assert.match(await store.prompt('names', { name: '纸鸢' }), /纸鸢\*\* 和 User /)
  assert.match(await store.prompt('names', { name: '白鸢', userName: '{{char}}' }), /白鸢\*\* 和 \{\{char\}\}/)
  assert.equal((await store.load('names')).entries[0].text, template)
  const firstRead = store.prompt('cached')
  for (let i=0; i<100; i++) assert.equal(store.prompt('cached'), firstRead)
  await firstRead
  await store.save('cached', {revision:1,entries:[]}, ()=>{}, [], {sessionId:'a',through:5})
  assert.notEqual(store.prompt('cached'), firstRead)
  assert.equal(await store.progress('a'), 5)
  assert.equal(await store.progress('second'), -1)
  await assert.rejects(store.save('cached', {revision:2,entries:[]}, ()=>{throw Error('abort')}, [], {sessionId:'a',through:10}), /abort/)
  assert.equal(await store.progress('a'), 5)
  await store.clearProgress('a')
  // Bulk edits and reopening must work past the former per-entry, per-batch and document caps.
  const day = '2026-12-20'
  const long = '雨'.repeat(5001)
  const additions = Array.from({length:100}, (_, i) => ({
    section: i % 2 ? '关于你' : '关于我', text: i === 0 ? long : '晴天散步' + i,
  }))
  const moments = Array.from({length:70}, (_, i) => ({day,title:'傍晚'.repeat(40) + i,text:'听歌'.repeat(300)}))
  const initial = {revision:0,entries:[]}
  const deliver = (changes, core = initial) => parseDelivery(JSON.stringify({...empty,...changes}), core, [day])
  const bulk = deliver({summary:'摘要'.repeat(3100),about_me:'我喜欢安静。', about_you:long, moments})
  assert.equal(bulk.changed, 2)
  assert.equal(bulk.summary.length, 6200)
  assert.equal(await store.save('bulk',bulk.core,()=>{},bulk.moments),70)
  assert.equal(await store.save('bulk',bulk.core,()=>{},bulk.moments),0)
  const reopened = await openMemory(root)
  const before = await reopened.load('bulk')
  assert.equal(readPortrait(before).about_you,long)
  const onlyDay = deliver({moments:[{day,title:'摸头',text:'你摸了摸我的头。'}]},before)
  assert.equal(onlyDay.changed,0)
  assert.strictEqual(onlyDay.core,before)
  assert.strictEqual(deliver({about_me:'我喜欢安静。'},before).core,before)
  const revised = deliver({about_you:long+'。'},before)
  assert.equal(revised.changed,1)
  assert.strictEqual(revised.core.entries[0],before.entries[0])
  assert.equal(revised.core.entries[1].id,before.entries[1].id)
  assert.equal(revised.core.entries.length,2)
  assert.throws(()=>deliver({about_me:'- 我喜欢安静。\n- 我喜欢树。'},before), /完整/)
  assert.throws(()=>deliver({about_you:null},before))
  const pagesToSave = additions.map(({section,text},page)=>({section,text:text+'。',page}))
  await reopened.document('bulk',before.revision,pagesToSave,()=>{})
  const reloaded = await (await openMemory(root)).load('bulk')
  assert.deepEqual(reloaded.entries.map(({section,text,page})=>({section,text,page})),pagesToSave)
  assert.equal(reloaded.entries[0].text.length,5002)
  let reads = 0
  const tracked = reloaded.entries.map(entry=>({...entry,get text(){reads++;return entry.text}}))
  const viewed = readPortrait({...reloaded,entries:tracked})
  assert.equal(reads,100)
  assert.equal(viewed.about_you.split('\n').length,50)
  const selfRevision = deliver({about_me:'我更愿意主动表达自己的感受。'},reloaded)
  assert.equal(selfRevision.core.entries.filter(e=>e.section==='关于我').length,1)
  assert.equal(readPortrait(selfRevision.core).about_you,viewed.about_you)
  const complete = deliver({about_you:'你喜欢散步。'},selfRevision.core)
  assert.equal(complete.core.entries.length,2)
  assert.equal((await reopened.archive('bulk','2026/12/20.md')).text.split('\n## ').length,71)
  await reopened.purgeRole('bulk')
  const samples = [
    {day:'2025-12-31', title:'跨年', text:'听完一首歌。'},
    {day:'2026-01-01', title:'新年', text:'一起看日出。'},
  ]
  const archiveCore = { revision:1, entries:[] }
  assert.equal(await store.save('dates',archiveCore,()=>{},samples),2)
  const again = await openMemory(root)
  assert.deepEqual((await again.archive('dates','')).names, ['2026','2025'])
  assert.deepEqual((await again.archive('dates','2025')).names, ['12'])
  assert.deepEqual((await again.archive('dates','2026/01')).names, ['01.md'])
  const page = () => again.archive('dates','2026/01/01.md')
  const originalPage = await page()
  assert.match(originalPage.text,/一起看日出/)
  assert.equal(await again.save('dates',archiveCore,()=>{},samples),0)
  const more = [...samples, {...samples[1],title:'下午',text:'去散步。'}]
  await assert.rejects(again.save('dates',archiveCore,()=>{throw Error('cancel')}, [...more, {...samples[0],day:'2027-01-01'}]),/cancel/)
  assert.deepEqual((await again.archive('dates','')).names, ['2026','2025'])
  assert.deepEqual(await page(),originalPage)
  assert.equal(await again.save('dates',archiveCore,()=>{},more),1)
  assert.match((await page()).text,/看日出[\s\S]*去散步/)
  await again.purgeRole('dates')
  assert.deepEqual((await again.archive('dates','')).names, [])
  session.append('turn/start', { turn: 1 })
  say('第一个输入')
  say('保留这句话')
  await compact()
  await rpc('configure', { enabled: true, model: { provider: 'test', model: 'small' } })
  assert.equal(tools.get('memory_read', agent), undefined)
  await compact()
  assert.equal(native, 2)
  assert.equal(calls.length, 0)
  chats.set(agent, { role: { id: 'role-a', name: '桃', userName: '小明' } })
  assert.equal(tools.get('memory_read', agent), undefined)
  allowMemory = true
  const reader = tools.get('memory_read', agent)
  for (let i = 0; i < 20; i++) {
    const step = ToolStep.capture(tools, agent)
    assert.equal(step.declarations.filter(t => t === reader).length, 1)
  }
  assert.equal(calls.length, 0)
  say('聊天尾巴')
  answer = { ...empty, about_you: '喜欢草莓' }
  during = () => rpc('configure', {roleId:'role-b', enabled:false})
  await compact()
  during = undefined
  assert.equal(calls.length, 1)
  assert.match(JSON.stringify(calls[0].messages),/【聊天日期 /)
  assert.deepEqual(JSON.parse((await reader.execute({archive:''}, {agent,signal})).result), {names:[]})
  assert.equal(calls[0].model, 'small')
  const instructions = calls[0].messages.at(-1).content[0].text
  assert.match(instructions, /允许两段长期不变/)
  assert.match(instructions, /关于我[：:].+\n关于你[：:]/)
  assert.match(instructions, /不要列举行为/)
  assert.doesNotMatch(instructions, /64 条|4000 字/)
  assert.doesNotMatch(JSON.stringify(calls[0].tools), /maxItems|maxLength/)
  assert.equal(tools.get('memory_write', agent).parameters.properties.text.maxLength, undefined)
  assert.deepEqual(Object.keys(calls[0].tools[0].parameters.properties), ['summary','about_me','about_you','moments'])
  assert.equal(tools.get('memory_write', agent).parameters.properties.op,undefined)
  const unrelated = { id:'x', section:'重要回忆', text:'红包', locked:true }
  const changed = applyChanges({ revision:0, entries:[unrelated] }, [{op:'add', section:'关于你',text:'生日是冬至'}])
  assert.equal(changed.entries.includes(unrelated),true)
  assert.deepEqual(profile(changed).entries.map(e => e.text), ['生日是冬至'])
  assert.deepEqual(calls[0].tools.map(t => t.name), ['submit_compaction'])
  let core = await rpc('core')
  assert.equal(core.entries.length, 1)
  const { id } = core.entries[0]
  const change = { op: 'update', id, section: '关于你', text: '{{char}}记得{{user}}喜欢橘子', locked: true }
  await rpc('edit', { revision: core.revision, change })
  say('新的尾巴')
  answer = { ...empty, summary: '准备回家', about_you: '桃记得小明喜欢橘子' }
  await compact()
  assert.equal(calls.length, 2)
  assert.doesNotMatch(JSON.stringify(calls[1].messages), /喜欢草莓/)
  assert.match(JSON.stringify(calls[1].messages), /桃记得小明喜欢橘子/)
  assert.equal((await rpc('core')).entries[0].text, change.text)
  assert.match(JSON.stringify(calls[1].messages), /在等雨停/)
  const current = session.deriveMessages()
  assert.equal(current.length, 2)
  assert.equal(current[1].content[0].text, '新的尾巴')
  assert.doesNotMatch(JSON.stringify(current), /在等雨停|喜欢草莓|一起躲雨/)
  assert.doesNotMatch(JSON.stringify(current), /喜欢橘子/)
  assert.match(await plugin.prompt(agent), /桃记得小明喜欢橘子/)
  memoryEnabled = false
  assert.equal(await plugin.prompt(agent), '')
  assert.equal(tools.get('memory_read', agent), undefined)
  assert.equal(tools.get('memory_write', agent), undefined)
  memoryEnabled = true
  assert.equal(tools.get('memory_read', agent), reader)
  assert.match(await plugin.prompt(agent), /桃记得小明喜欢橘子/)
  const secondAgent = {session:{id:'second'}}
  const otherRole = {session:{id:'separate'}}
  chats.set(secondAgent, {role:{id:'role-a',name:'桃子'}})
  chats.set(otherRole, {role:{id:'role-b'}})
  assert.match(await plugin.prompt(secondAgent), /桃子记得User喜欢橘子/)
  assert.equal(await plugin.prompt(otherRole), '')
  assert.equal((await rpc('core', { roleId: 'role-b' })).entries.length, 0)
  const exec = { agent, signal }
  const readBack = JSON.parse((await reader.execute({}, exec)).result)
  assert.equal(readBack.about_you, '桃记得小明喜欢橘子')
  assert.deepEqual(readBack.lockedSections,['关于你'])
  assert.equal(readBack.entries,undefined)
  core = await rpc('core')
  const writer = tools.get('memory_write', agent)
  await writer.execute({ section:'关于你', text:readBack.about_you, revision:core.revision }, exec)
  assert.deepEqual(await rpc('core'), core)
  await assert.rejects(writer.execute({ section:'关于你', text:'', clear:true, revision: core.revision }, exec), /锁定/)
  for (const section of ['关于我们', '重要回忆', '重要约定']) {
    await assert.rejects(writer.execute({revision:core.revision,section,text:'发了红包'},exec))
  }
  const writeSelf = (revision,text) => writer.execute({revision,section:'关于我',text},exec)
  await writeSelf(core.revision, '喜欢晚风')
  assert.match(await plugin.prompt(secondAgent), /喜欢晚风/)
  await assert.rejects(writeSelf(core.revision,'旧版'), /变化/)
  core = await rpc('core')
  await writeSelf(core.revision,'我喜欢傍晚的风。')
  core = await rpc('core')
  assert.equal(core.entries.length,2)
  assert.equal(readPortrait(core).about_me,'我喜欢傍晚的风。')
  await writeSelf(core.revision,'我喜欢傍晚的风。')
  assert.deepEqual(await rpc('core'),core)
  await assert.rejects(writeSelf(core.revision,''))
  core = await rpc('core')
  say('测试冲突')
  const original = session.surface.nodes.slice()
  answer = { ...empty, about_you: '错误覆盖' }
  await assert.rejects(compact(), /锁定/)
  answer = { summary: '不完整' }
  await assert.rejects(compact())
  answer = empty
  size = 99999
  await assert.rejects(compact(), /not smaller/)
  size = 100
  assert.deepEqual(await rpc('core'), core)
  const stop = new AbortController()
  during = () => stop.abort()
  await assert.rejects(engine.compactRegion(session.surface.nodes[0], session.surface.nodes.at(-2), agent, stop.signal),
    error => error.name === 'AbortError')
  assert.deepEqual(session.surface.nodes, original)
  assert.deepEqual(await rpc('core'), core)
  during = () => rpc('configure', {enabled:false})
  await assert.rejects(compact(), /整理设置已变化/)
  await rpc('configure', {enabled:true})
  assert.deepEqual(session.surface.nodes, original)
  assert.deepEqual(await rpc('core'), core)
  during = () => rpc('edit', { revision: core.revision, change: { ...change, text: '喜欢苹果' } })
  await assert.rejects(compact(), /整理期间/)
  during = undefined
  assert.deepEqual(session.surface.nodes, original)
  assert.equal((await rpc('core')).entries[0].text, '喜欢苹果')
  const beforeFallback = await rpc('core')
  const count = calls.length
  answer = '纯文本摘要'
  await compact()
  assert.equal(calls.length, count + 1)
  assert.deepEqual(await rpc('summary'), { text: '纯文本摘要' })
  answer = empty
  await compact()
  assert.equal(native, 2)
  assert.equal(calls.length, count + 2)
  assert.deepEqual(calls.at(-1).tools.map(t => t.name), ['submit_compaction'])
  assert.deepEqual(await rpc('summary'), { text: empty.summary })
  for (failure of [
    { code: 'BAD_REQUEST', status: 400, message: 'Model does not support tools' },
    new Error('当前模型不支持工具调用'),
  ]) {
    const start = calls.length
    answer = '当次交接'
    await compact()
    assert.equal(calls.length, start + 2)
    const [structured, plain] = calls.slice(start)
    assert.deepEqual(structured.tools.map(t => t.name), ['submit_compaction'])
    assert.equal('tools' in plain, false)
    assert.equal(plain.model, structured.model)
    assert.deepEqual(plain.messages.slice(0,-1), structured.messages.slice(0,-1))
    assert.doesNotMatch(JSON.stringify(plain.messages.at(-1)), /submit_compaction|MEMORY.md/)
    assert.deepEqual(await rpc('summary'), { text: '当次交接' })
    assert.deepEqual(await rpc('core'), beforeFallback)
  }
  for (failure of [
    { code: 'BAD_REQUEST', status: 400, message: 'Invalid messages' },
    { code: 'UNAUTHORIZED', status: 401, message: 'Tools not supported' },
    { code: 'RATE_LIMIT', status: 429, message: 'Too many requests' },
  ]) {
    const start = calls.length
    await assert.rejects(compact())
    assert.equal(calls.length, start + 1)
  }
  failure = new Error('Tools are not supported')
  const cancelled = new AbortController()
  during = () => cancelled.abort()
  const beforeCancel = calls.length
  await assert.rejects(engine.compactRegion(session.surface.nodes[0], session.surface.nodes.at(-2), agent, cancelled.signal),
    error => error.name === 'AbortError')
  assert.equal(calls.length, beforeCancel + 1)
  during = () => { if (!calls.at(-1).tools) throw failure }
  const start = calls.length
  await assert.rejects(compact())
  assert.equal(calls.length, start + 2)
  during = failure = undefined
  assert.equal('unsupported' in await rpc('settings'), false)
  answer = empty
  await compact()
  assert.equal(calls.length, start + 3)
  assert.deepEqual(calls.at(-1).tools.map(t => t.name), ['submit_compaction'])
  assert.deepEqual(await rpc('core'), beforeFallback)
  const revision = (await rpc('core')).revision
  const updated = await rpc('section', {revision,section:'关于我',text:'喜欢散步\n喜欢画画',locked:true})
  assert.equal(updated.entries.filter(e=>e.section==='关于我').length,2)
  assert.deepEqual(updated.lockedSections,['关于我'])
  await assert.rejects(writer.execute({revision:updated.revision,section:'关于我',text:'爱写字'},exec), /锁定/)
  await assert.rejects(rpc('section', {revision,section:'关于我',text:'冲突',locked:false}),/变化/)
  const second = await rpc('section', {revision:updated.revision, section:'关于我', page:1, text:'爱写字',locked:false})
  const first = await rpc('section', {revision:second.revision, section:'关于我', page:0, text:'喜欢散步',locked:false})
  assert.deepEqual(first.entries.filter(e => e.section === '关于我').map(e=>[e.page,e.text]), [[0,'喜欢散步'],[1,'爱写字']])
  const pages = first.entries.map(e => ({section:e.section,page:e.page ?? 0,text:e.text}))
  const editedPages = [{section:'关于你',page:0,text:'喜欢下雨'},...pages.filter(e=>e.section==='关于我')]
  const doc = await rpc('document',{revision:first.revision,pages:editedPages})
  assert.ok(Number.isFinite(Date.parse(doc.savedAt)))
  assert.equal(doc.revision,first.revision+1)
  assert.equal(doc.entries[2].id,first.entries.find(e=>e.page===1).id)
  await assert.rejects(rpc('document',{revision:first.revision,pages:[]}),/变化/)
  await assert.rejects(rpc('document',{revision:doc.revision,pages:[...editedPages,editedPages[0]]}),/两次/)
  assert.deepEqual(await rpc('core'),doc)
  const cleared = await rpc('document',{revision:doc.revision,pages:[]})
  assert.deepEqual(cleared.entries,[])
  await rpc('document',{revision:cleared.revision,pages})
  const extra = first.entries.find(e=>e.page===1)
  const edited = applyChanges(first, [{op:'update',id:extra.id,section:extra.section,text:'爱写诗'}])
  assert.equal(edited.entries.find(e=>e.id===extra.id).page,1)
  await rpc('configure', { enabled: false })
  assert.equal(tools.get('memory_read', agent), reader)
  assert.equal(tools.get('memory_write', agent), writer)
  await reader.execute({}, exec)
  allowMemory = false
  assert.equal(tools.get('memory_read', agent), undefined)
  await assert.rejects(reader.execute({}, exec), /记忆工具未开启/)
  await assert.rejects(writer.execute({}, exec), /记忆工具未开启/)
  plugin.dispose()
  plugin = await installRoleMemory(ctx, chats, preferences, root)
  assert.equal((await rpc('settings')).enabled, false)
  assert.equal((await rpc('core')).entries[0].text, '喜欢苹果')
  const years = await rpc('archive',{path:''})
  await plugin.clearSessions(['a'])
  assert.deepEqual(await rpc('archive',{sessionId:'second',path:''}),years)
  await access(workspace)
  assert.equal((await rpc('core')).entries[0].text, '喜欢苹果')
  await rpc('deleteRole')
  await assert.rejects(access(workspace), {code:'ENOENT'})
  await access(separate)
  plugin.dispose()
  plugin = await installRoleMemory(ctx, chats, preferences, root)
  assert.equal((await rpc('core')).entries.length, 0)
  assert.deepEqual(await rpc('settings'), {enabled:true,model:null,tools:false})
  console.log('Role memory: 20 stable tool captures, two successive checkpoints, edits, locks, conflicts, native fallback, reopen and purge passed')
} finally {
  plugin.dispose()
  detach()
  await rm(root, { recursive: true, force: true })
}

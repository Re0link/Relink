import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { SESSION_LOG_EXPORT_PATH, SESSION_LOG_FILENAME } from '@deepseek-ai/dsh-session-log-export'
import { spawn } from 'node:child_process'
import { mkdtemp, mkdir, rm, writeFile, readFile, symlink } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { pathToFileURL, fileURLToPath } from 'node:url'
import { setTimeout as wait } from 'node:timers/promises'

import { apply as installScopedSkill } from './scoped-skill.mjs'

// Exercise the actual SDK hooks, including tool continuations. A disabled
// group should cost no discovery or history work, even on a long session.
{
  let registrations = 0, snapshots = 0, historyReads = 0, active = false, skill
  const handlers = []
  const step = {agent:{session:{seq:0,surface:{get nodes(){ historyReads++; return [] }}}},
    messages:[], signal:new AbortController().signal}
  installScopedSkill({
    get:()=>undefined,
    tools:{register(tool){ registrations++; skill=tool },get:()=>active ? skill : undefined},
    workingDirectory:{host:()=>undefined,ensure:()=>'.'},
    skills:{snapshot(){ snapshots++; return {skills:[],complete:true} }},
    on(event,hook){ if (event==='agent/pre-step') handlers.push(hook) },
  })
  const run = handlers.reduceRight((next,hook)=>()=>hook(step,next),()=>({kind:'accept',messages:[]}))
  for (let i=0;i<50;i++) await run()
  assert.deepEqual([registrations,snapshots,historyReads],[1,0,0])
  active=true
  await run()
  active=false
  for (let i=0;i<50;i++) await run()
  assert.deepEqual([registrations,snapshots,historyReads],[1,1,1])
}

const home = await mkdtemp(join(tmpdir(), 'relink-memory-host-'))
const profile = join(home, 'profiles', 'relink')
const fixture = join(home, 'adapter.mjs')
const calls = join(home, 'calls.jsonl')
const creatorCalls = join(home, 'creator-calls.json')
const protocolCalls = join(home,'provider.jsonl')
const stdio = join(home,'weather.mjs')
await writeFile(join(home,'.claude.json'),JSON.stringify({mcpServers:{
  localimport:{command:process.execPath,args:[stdio]},
}}))
await writeFile(stdio,`
import { createInterface } from 'node:readline'
for await (const line of createInterface({input:process.stdin})) {
  const {id,method,params} = JSON.parse(line)
  if (id == null) continue
  const result = method === 'initialize'
    ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:'offline',version:'1'}}
    : method === 'tools/list' ? {tools:[{name:'weather',description:'offline',inputSchema:{type:'object',properties:{}}}]}
    : method === 'tools/call' ? {content:[{type:'text',text:'clear-sky-4242'}]} : {}
  console.log(JSON.stringify({jsonrpc:'2.0',id,result}))
}
`)
await mkdir(profile, { recursive: true })
await mkdir(join(home, 'relink-stickers', 'roles'), {recursive: true})
await writeFile(join(home, 'relink-stickers', 'roles', 'role-shared.json'), JSON.stringify({
  secret: 'ab'.repeat(32), assets: { ['ab'.repeat(16)]: { name: '开心' } },
}))
await writeFile(fixture, `
import { LlmAdapter } from '${import.meta.resolve('@deepseek-ai/dsh-llm')}'
import { registerRelinkRpc } from '${import.meta.resolve('./host-rpc.mjs')}'
import { appendFile, readFile } from 'node:fs/promises'
export const name = 'memory-fixture'
export const inject = ['llm', 'web', 'tools','connection','connectors','tokenMeter']
export function apply(ctx) {
  const measurements = new Map()
  ctx.effect(() => {
    const meter = Object.getPrototypeOf(ctx.tokenMeter)
    const measure = meter.measure
    meter.measure = function(session, header) {
      measurements.set(session.id, (measurements.get(session.id) ?? 0) + 1)
      return measure.call(this, session, header)
    }
    return () => { meter.measure = measure }
  })
  ctx.effect(() => registerRelinkRpc(ctx.connection, 'fixture/measurements', async ({ sessionId }) =>
    ({ ok:true, value:measurements.get(sessionId) ?? 0 })))
  const realFetch = globalThis.fetch
  globalThis.fetch = async (url, options) => {
    if (String(url).startsWith('https://edge.microsoft.com/translate/')) {
      const lang = new URL(url).searchParams.get('to')
      return Response.json([{ translations:[{text:'bing-'+lang+'-'+JSON.parse(options.body)[0]}] }])
    }
    if (String(url).startsWith('https://translate.googleapis.com/')) {
      const form = new URLSearchParams(options.body)
      return Response.json([[['google-'+form.get('tl')+'-'+form.get('q')]]])
    }
    if (String(url)==='https://studio.invalid/talk/reply') {
      const valid = options.headers.get('authorization')==='Bearer chat-test' && options.headers.get('user-agent')
        && options.redirect==='error' && JSON.parse(options.body).model==='story-v1'
      return Response.json(valid ? ['离线回复','-4242'] : ['协议错误'])
    }
    if (String(url)==='https://studio.invalid/clip/render') {
      if (options.headers.get('authorization')!=='Bearer clip-secret' || options.body!=='rain') throw Error('bad request')
      // One silent 16x16 blue frame, generated with ffmpeg.
      return new Response(Buffer.from('AAAAHGZ0eXBpc29tAAACAGlzb21pc28ybXA0MQAAAAhmcmVlAAAAHG1kYXQAAAGzABAHAAABthYFGCobYHgFrwAAAwttb292AAAAbG12aGQAAAAAAAAAAAAAAAAAAAPoAAAD6AABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAACWnRyYWsAAABcdGtoZAAAAAMAAAAAAAAAAAAAAAEAAAAAAAAD6AAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAEAAAABAAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAA+gAAAAAAAEAAAAAAdJtZGlhAAAAIG1kaGQAAAAAAAAAAAAAAAAAAEAAAABAAFXEAAAAAAAtaGRscgAAAAAAAAAAdmlkZQAAAAAAAAAAAAAAAFZpZGVvSGFuZGxlcgAAAAF9bWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAABPXN0YmwAAADZc3RzZAAAAAAAAAABAAAAyW1wNHYAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAEAAQAEgAAABIAAAAAAAAAAEKTGF2YyBtcGVnNAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAY//8AAABPZXNkcwAAAAADgICAPgABAASAgIAwIBEAAAAAAw1AAAAAoAWAgIAeAAABsAEAAAG1iRMAAAEAAAABIADEjYgADQCEAhRjBoCAgAECAAAAEHBhc3AAAAABAAAAAQAAABRidHJ0AAAAAAADDUAAAACgAAAAGHN0dHMAAAAAAAAAAQAAAAEAAEAAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAABAAAAAQAAABRzdHN6AAAAAAAAABQAAAABAAAAFHN0Y28AAAAAAAAAAQAAACwAAAA9dWR0YQAAADVtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAAAhpbHN0','base64'))
    }
    if (String(url) !== 'https://studio.invalid/api/paint') return realFetch(url,options)
    const valid = options.headers.get('x-studio-key')==='second-secret' && !options.headers.has('authorization')
      && options.redirect === 'error' && options.method === 'POST' && options.signal instanceof AbortSignal
    const body = JSON.parse(options.body)
    await appendFile(${JSON.stringify(protocolCalls)},JSON.stringify({valid,body})+'\\n')
    return Response.json({art:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='})
  }
  ctx.effect(()=>()=>{globalThis.fetch=realFetch})
  ctx.effect(()=>registerRelinkRpc(ctx.connection,'fixture/servers',async (_,signal)=>{
    for await (const snapshot of ctx.connectors.watchServers(signal)) return {ok:true,value:snapshot}
  }))
  let removeProbe
  ctx.effect(()=>registerRelinkRpc(ctx.connection,'fixture/probe',async ({install})=>{
    if (install) removeProbe=ctx.tools.register({
      name:'relink_new_probe',description:'toolbox fixture',parameters:{},
      output:{schema:{type:'string'},render:()=>[]},
      execute(){ throw new Error('Unexpected tool call') },
    })
    else await removeProbe()
    return {ok:true,value:{}}
  }))
  ctx.tools.register({
    name: 'mcp__notes__read', description: 'fixture', parameters: {},
    output: { schema: { type: 'string' }, render: () => [] },
    execute() { throw new Error('Unexpected MCP call') },
  })
  ctx.web.registerSearchProvider({
    id: 'fixture', description: 'offline test', available: () => true, ready: () => true,
    search() { throw new Error('Unexpected search') },
  })
  let batches = 0
  let rejected = 0
  class Fixture extends LlmAdapter {
    async resolveModel(provider, id) {
      return { provider, id, name: id, context: { contextWindow: id === 'pressure' ? 40000 : 200000 }, defaultMaxTokens: 4096 }
    }
    async listModels(provider) { return [await this.resolveModel(provider, 'talk')] }
    async *stream(opts) {
      const compact = opts.purpose === 'compaction'
      const names = opts.tools?.map(t => t.name) ?? []
      const submitted = compact && names.includes('submit_compaction')
      await appendFile(${JSON.stringify(calls)}, JSON.stringify({compact, names, model: opts.model, messages: opts.messages}) + '\\n')
      const retry = opts.model.startsWith('retry-') &&
        !(opts.model.startsWith('retry-recover') && names.length===4 && names.includes('relink_files') && names.includes('relink_resources') && names.includes('relink_choices') && names.includes('relink_call_capability'))
      if (retry && (names.length || opts.model==='retry-fail')) {
        if (opts.model==='retry-generic') yield {type:'usage',usage:{inputTokens:0,outputTokens:0,totalTokens:0}}
        yield {type:'finish',reason:{kind:'error',failure:{
          code:'BAD_REQUEST',status:400,message:opts.model==='retry-explicit' ? 'Tool calling is not supported' :
            opts.model==='retry-schema' ? 'Invalid schema for tools[0]' : 'Bad request',
        }}}
        return
      }
      if (retry && ('tools' in opts || 'toolHistory' in opts)) throw Error('Retry still has tool parameters')
      if (opts.model === 'recover' && submitted && rejected++ < 2) {
        yield { type: 'finish', reason: { kind: 'error', failure: {
          code: 'BAD_REQUEST', status: 400, message: 'Tool calling is not supported'
        } } }
        return
      }
      const card = !compact && JSON.stringify(opts.messages.at(-1)).includes('测试助手送红包')
      const last = opts.messages.findLast(message=>message.source?.kind!=='skill-catalog')
      const task = !compact && JSON.stringify(last ?? {}).match(/验证创造工具-([a-z]+)/)?.[1]
      const call = task && JSON.parse(await readFile(${JSON.stringify(creatorCalls)}, 'utf8'))[task]
      const marker = JSON.stringify(opts.messages.at(-1)).match(/【富消息:[A-Za-z0-9_-]{12}】/)?.[0]
      const block = call ? {
        type: 'tool-call', name: call[0], id: 'test-' + task, arguments: JSON.stringify(call[1]),
      } : card ? {
        type:'tool-call', name:'relink_rich_card', id:'packet',
        arguments:JSON.stringify({templateId:'redpacket', title:'测试礼物',amount:'6.66'})
      } : submitted ? {
        type: 'tool-call', name: 'submit_compaction', id: 'result-' + (++batches),
        arguments: JSON.stringify({
          summary: opts.model === 'short' ? '短对话'.repeat(1500) : '上一段' + batches,
          about_me: '', about_you: batches === 1 ? '喜欢草莓' : '',
          moments: (opts.tools[0].parameters.properties.moments.items.properties.day.enum ?? []).map(day => ({
            day, title: '散步' + batches, text: '我们一起走了一段路。'
          })),
        }),
      } : { type: 'text', text: compact ? '默认交接' : marker ?? '一起聊聊' }
      if (opts.model === 'slow') {
        await new Promise(resolve => {
          if (opts.signal.aborted) resolve()
          else opts.signal.addEventListener('abort', resolve, { once: true })
        })
        opts.signal.throwIfAborted()
      }
      yield { type: 'block-start', index: 0, blockType: block.type }
      yield { type: 'block-end', index: 0, block }
      if (!compact && opts.model==='meter') yield {type:'usage', usage:{
        inputTokens:177,cacheReadTokens:15744,cacheWriteTokens:0,outputTokens:189,totalTokens:16110,
      }}
      yield { type: 'finish', reason: { kind: submitted || card || call ? 'tool-calls' : 'stop' } }
    }
  }
  ctx.llm.registerAdapter(['fixture'], new Fixture())
}
`)
await writeFile(join(profile, 'cordis.patch.yml'), '- insert:\n    - id: memory-fixture\n      name: "' + pathToFileURL(fixture).href + '"\n')
let log = ''
function boot() {
const host = spawn(process.execPath, [fileURLToPath(new URL('local-host.mjs', import.meta.url))], {
  cwd: home, env: { ...process.env, DSH_HOME: home, CODEX_HOME:home, CLAUDE_CONFIG_DIR:home, HOME:home, USERPROFILE:home,
    DSH_WEB_SEARCH_PROVIDER: 'fixture' }, windowsHide: true,
})
host.stderr.on('data', chunk => { log = (log + chunk).slice(-4000) })
const exit = new Promise(resolve => host.once('exit', resolve))
const lines = createInterface({ input: host.stdout })
const invite = new Promise((resolve, reject) => {
  lines.on('line', line => {
    if (line.startsWith('RELINK_DSH_INVITE ')) resolve(new URL(line.slice(18)))
    else log = (log + line + '\n').slice(-4000)
  })
  lines.on('close', () => reject(new Error('Host stopped')))
})
host.stdin.write('invite\n')
return {invite,async stop(){
  host.stdin.end()
  await Promise.race([exit, wait(4000, null, { ref: false })])
  if (host.exitCode === null) host.kill()
  await exit
}}
}
let instance=boot()
const timeout = ms => wait(ms, null, { ref: false }).then(() => { throw new Error('Host timeout') })
async function connect({invite}) {
  const url = await Promise.race([invite, timeout(30000)])
  const response = await fetch(url, { redirect: 'manual' })
  const cookie = response.headers.getSetCookie().map(s => s.split(';')[0]).join('; ')
  let sequence = 0
  async function rpc(method, args) {
    const r = await fetch(new URL('/api/' + method, url), {
      method: 'POST', headers: { cookie, 'content-type': 'application/json' },
      body: JSON.stringify({ type: 'client-request', method, rpcId: String(++sequence), payload: { args } }),
      signal: AbortSignal.timeout(10000),
    })
    assert.equal(r.status, 200, method)
    const { result } = await r.json()
    assert.ok(result.ok, JSON.stringify(result.error))
    return result.value
  }
  rpc.downloadLog = sessionId => {
    const route = new URL(SESSION_LOG_EXPORT_PATH, url)
    route.search = new URLSearchParams({sessionId, includeDescendants:'true'})
    return fetch(route, {headers:{cookie}, redirect:'manual', signal:AbortSignal.timeout(10000)})
  }
  return rpc
}
try {
  let rpc = await connect(instance)
  const builtins = async () => new Map((await rpc('settings/describe',{})).namespaces.map(n=>[n.ns,n]))
  const updateBuiltin = async (ns,fields) => {
    const doc = (await builtins()).get(ns)
    const saved = await rpc('settings/mutate',{ns,expectedRevision:doc.revision,
      ops:Object.entries(fields).map(([key,value])=>value==null?{op:'unset',path:[key]}:{op:'set',path:[key],value})})
    for(const [key,value] of Object.entries(fields)) assert.deepEqual(saved.value[key],value??undefined)
  }
  const web = await rpc('web/listProviders',{})
  assert.ok(web.search.some(p=>p.id==='deepseek-official') && web.search.some(p=>p.id==='deepseek-search-api'))
  assert.ok(web.fetch.some(p=>p.id==='http') && web.fetch.some(p=>p.id==='deepseek-fetch-api'))
  await updateBuiltin('web',{searchProvider:'deepseek-search-api',fetchProvider:'deepseek-fetch-api'})
  await updateBuiltin('web',{searchProvider:null,fetchProvider:'http'})
  await updateBuiltin('subagent',{maxDepth:2,maxActiveSubagents:6})
  await updateBuiltin('agent-loop',{maxParallelToolCalls:7})
  await updateBuiltin(process.platform==='win32'?'pwsh-sandbox':'bash-sandbox',{timeoutMs:45000,maxOutputBytes:32768})
  const childRoute = {provider:'fixture',model:'talk'}
  await updateBuiltin('subagent-model-selection-settings',{defaultModel:childRoute,enabled:true,allowedModels:[childRoute]})
  assert.equal((await builtins()).get('relink-session-title').value.enabled,false)
  const defaults = await rpc('relinkTools/settings', {roleId:'shared'})
  assert.deepEqual(Object.keys(defaults).filter(k => defaults[k]).sort(), ['forms', 'memory', 'memoryAvailable', 'memoryEnabled', 'stickersEnabled', 'web'])
  assert.equal((await rpc('relinkTools/settings', { roleId:'shared', work: true })).coding, true)
  await rpc('relinkMemory/configure', { roleId:'shared', model: { provider: 'fixture', model: 'organize' } })
  const role = {id:'shared',name:'测试',description:'简短回复'}
  const {directory:cwd} = await rpc('relinkMemory/workspace', {roleId:role.id})
  const { sessionId } = await rpc('session/create', { request: {cwd, agentPreset:'relink-chat'} })
  const readCalls = async () => (await readFile(calls, 'utf8').catch(() => '')).trim().split('\n').filter(Boolean).map(JSON.parse)
  const personal = { userName: '小蓝', userGender: '女', userPersona: '我是调音师。\n喜欢{{小雨}}。' }
  const toolsState = await rpc('relinkTools/settings', {roleId:'shared'})
  assert.equal(toolsState.coding, false)
  assert.equal(toolsState.memory, true)
  for (let i = 0; i < 3; i++) {
    if (i) await Promise.all(['memory', 'coding', 'agents', 'space', 'image', 'video', 'planning', 'speech', 'mcp:notes','portrait',
      'plugins','connector','creator','skills','forms','inspect'].map(
      key => rpc('relinkTools/configure', { roleId:role.id, key, enabled: i === 1 })))
    const text = '聊天记录'.repeat(500) + i
    await rpc('relinkChat/send', {
      role: i === 1 ? { ...role, ...personal, emotions: '害羞' } : role, sessionId, text, requestId: 'memory-' + i,
      companion: { messages: [text], stickers: true },
      modelSelection: { provider: 'fixture', model: 'talk' },
      modelParameters: { '["fixture","talk"]': { compactAt: 10 } },
    })
    for (let attempt = 0; attempt < 100; attempt++) {
      await wait(50)
      if ((await readCalls()).filter(r => !r.compact).length >= i + 1) break
    }
  }
  const exported = await rpc.downloadLog(sessionId)
  assert.equal(exported.status,200)
  assert.equal(exported.headers.get('content-type'),'application/zip')
  const { unzipSync } = createRequire(import.meta.resolve('@deepseek-ai/dsh-session-log-export'))('fflate')
  const logEntries = unzipSync(new Uint8Array(await exported.arrayBuffer()))
  const sessionText = Buffer.from(logEntries[SESSION_LOG_FILENAME]).toString()
  assert(sessionText.includes('memory-2') && sessionText.includes('聊天记录'))
  assert.equal((await rpc.downloadLog('nonexistent-session')).status,404)
  console.log('Session ZIP: live log exported and unzipped, missing session rejected')
  const records = await readCalls()
  const summaries = records.filter(r => r.compact)
  const replies = records.filter(r => !r.compact)
  assert.equal(summaries.length, 2)
  assert.equal(replies.length, 3)
  const promptText = call => JSON.stringify(call.messages)
  assert.ok(replies.every(call => promptText(call).includes('【表情包:1】') && promptText(call).includes('开心')))
  assert.deepEqual(await rpc('relinkStickers/resolve', { sessionId, requestId: 'memory-2', number: 1 }), { id: 'ab'.repeat(16) })
  assert.deepEqual(replies.map(r => promptText(r).split('调音师').length - 1), [0, 1, 0])
  assert.match(promptText(replies[1]), /小蓝.*性别.*女.*调音师.*\{\{小雨\}\}/)
  assert.ok(summaries.every(r => !promptText(r).includes('调音师')))
  assert.deepEqual(replies.map(r => JSON.stringify(r.messages).includes('[[情绪:名称]]')), [false, true, false])
  assert.match(JSON.stringify(replies[1].messages), /名称仅限害羞/)
  assert.ok(replies.every(r => JSON.stringify(r.messages).includes('[[反应:单个Emoji]]')))
  assert.match(promptText(replies[0]), /普通表情包可直接发/)
  assert.match(promptText(replies[0]), /已关闭：[^。]*搜索表情包/)
  assert.doesNotMatch(promptText(replies[0]), /已关闭：[^。]*[：、]表情包[、。]/)
  assert.match(promptText(replies[0]), /给上条消息贴表情：回复开头写/)
  const hidden = ['skill','cordis_inspect','plugin_manager','plugin_market','relink_list_toolsets',
    'relink_describe_toolset','relink_open_connector','relink_portrait','mcp__notes__read', 'wait_agent', 'subagent', 'todo_write',
    'relink_publish_space']
  for (const name of hidden) {
    assert.ok(!replies[0].names.includes(name), name)
    assert.ok(replies[1].names.includes(name), name)
    assert.ok(!replies[2].names.includes(name), name)
  }
  assert.deepEqual([...replies[0].names].sort(), [
    'memory_read','memory_write','relink_call_capability','relink_choices','relink_files','relink_resources','web_fetch','web_search',
  ])
  assert.match(promptText(replies[0]), /已关闭：[^。]*编程工具/)
  for (const name of ['read','grep','write','edit']) assert.deepEqual(replies.map(r=>r.names.includes(name)),[false,true,false])
  assert.deepEqual(replies.map(r=>r.names.includes('web_search')), [true,true,true])
  assert.deepEqual([...replies[2].names].sort(), ['web_fetch', 'web_search'])
  for (const name of ['memory_read','memory_write','relink_choices','relink_call_capability','relink_resources']) assert.deepEqual(replies.map(r=>r.names.includes(name)),[true,true,false])
  assert.deepEqual(replies.map(r => r.messages.some(m=>m.source?.kind==='skill-catalog')), [false,true,false])
  console.log('Model tool counts:', replies.map(r => r.names.length), replies[0].names)
  assert.ok(summaries.every(r => r.model === 'organize' && r.names.length === 1 && r.names[0] === 'submit_compaction'))
  assert.ok(replies.every(r => !r.names.includes('submit_compaction')))
  assert.match(JSON.stringify(replies[2].messages), /上一段2/)
  assert.doesNotMatch(JSON.stringify(replies[2].messages), /上一段1/)
  assert.equal(JSON.stringify(replies[2].messages).split('喜欢草莓').length, 2)
  assert.equal((await rpc('relinkMemory/core', {roleId:'shared'})).entries.length, 1)
  assert.deepEqual(await rpc('relinkMemory/summary', { sessionId }), { text: '上一段2' })
  await rpc('relinkMemory/configure', { roleId:'shared', enabled: false })
  const result = await rpc('relinkMemory/compact', {roleId:'shared', sessionId, requestId: 'once', latestInput: 'memory-2' })
  assert.equal((await rpc('relinkMemory/settings', {roleId:'shared'})).enabled, false)
  await rpc('relinkMemory/configure', { roleId:'shared', enabled: true })
  assert.equal(result.organized, true)
  assert.equal(result.moments, 1)
  assert.equal(result.changes, 0)
  const archive = path => rpc('relinkMemory/archive', {roleId:'shared', path})
  const [year] = (await archive('')).names
  const [month] = (await archive(year)).names
  const [day] = (await archive(year + '/' + month)).names
  const file = [year, month, day].join('/')
  assert.equal(result.day, file)
  const saved = await archive(file)
  assert.match(saved.text, /## 散步3/)
  await assert.rejects(archive('../core.json'), /路径无效/)
  assert.deepEqual((await rpc('relinkMemory/archive', {roleId:'unrelated',path:''})).names, [])
  assert.deepEqual(await rpc('relinkMemory/summary', { sessionId }), { text: '上一段3' })
  const compactions = async () => {
    const { snapshot } = await rpc('relinkChat/read', { sessionId, waitForChange: false })
    return snapshot.nodes.filter(row => row.node.kind === 'compaction')
  }
  assert.deepEqual((await compactions()).map(row => row.memory), ['memory', 'memory', 'memory'])
  const after = await readCalls()
  assert.equal(after.length, records.length + 1)
  assert.equal(after.at(-1).model, 'organize')
  await assert.rejects(rpc('relinkMemory/compact', {roleId:'shared', sessionId, requestId:'unchanged'}), /还没有足够/)
  assert.equal((await readCalls()).length, after.length)
  await rpc('relinkChat/send', {
    role, sessionId, requestId:'before-cancel', text:'继续聊聊'.repeat(500),
    modelSelection:{provider:'fixture',model:'talk'},
  })
  for (let i = 0; i < 100; i++) {
    const {snapshot} = await rpc('relinkChat/read', {sessionId,waitForChange:false})
    if (snapshot.nodes.filter(row => row.node.kind === 'turn-tail').length === 4) break
    assert.ok(i < 99, 'new input before cancellation did not settle')
    await wait(30)
  }
  await rpc('relinkMemory/configure', { roleId:'shared', model: { provider: 'fixture', model: 'slow' } })
  const pending = assert.rejects(rpc('relinkMemory/compact', {roleId:'shared', sessionId, requestId: 'cancel-me' }), /已取消整理/)
  for (let i = 0; i < 100 && (await readCalls()).at(-1).model !== 'slow'; i++) await wait(25)
  const running = (await compactions()).at(-1)
  assert.equal(running.node.data.status, 'running')
  await rpc('relinkMemory/cancel', { sessionId, requestId: 'cancel-me' })
  await pending
  assert.deepEqual(await archive(file),saved)
  const cancelled = (await compactions()).at(-1)
  assert.equal(cancelled.node.key, running.node.key)
  assert.equal(cancelled.node.data.status, 'ended')
  assert.equal(cancelled.memory, undefined)
  assert.equal((await rpc('relinkMemory/core', {roleId:'shared'})).revision, 3)
  assert.deepEqual(await rpc('relinkMemory/summary', {sessionId}), { text: '上一段3' })
  assert.equal((await rpc('relinkStickers/catalog', { roleId: role.id })).smart, false)
  await rpc('relinkRich/setEnabled', {enabled:true})
  await rpc('relinkRich/addTemplate', {id:'redpacket'})
  await rpc('relinkMemory/configure', { roleId:'shared', model: { provider: 'fixture', model: 'organize' } })
  const switchRole = (key, enabled) => rpc('relinkTools/configure', { roleId:role.id, key, enabled })
  await Promise.all(['cards','stickers','memory'].map(key => switchRole(key, true)))
  assert.equal((await rpc('relinkStickers/catalog', { roleId: role.id })).smart, true)
  const other = await rpc('relinkTools/settings', {roleId:'second'})
  assert.equal(other.cards || other.stickers, false)
  assert.equal(other.memory, true)
  assert.ok(other.cardsEnabled && other.stickersEnabled)
  await rpc('relinkRich/setEnabled', {enabled:false})
  const paused = await rpc('relinkTools/settings', {roleId:role.id})
  assert.ok(paused.cards && !paused.cardsEnabled)
  await rpc('relinkRich/setEnabled', {enabled:true})
  const beforeAssistant = (await readCalls()).length
  await rpc('relinkChat/send', {
    role: { ...role, ...personal, emotions: '开心,害羞' }, sessionId, requestId: 'assistant', text: '助手记录'.repeat(500),
    modelSelection: { provider: 'fixture', model: 'talk' },
    modelParameters: { '["fixture","talk"]': { compactAt: 10 } },
  })
  for (let i = 0; i < 100; i++) {
    await wait(50)
    if ((await readCalls()).length >= beforeAssistant + 2) break
  }
  const assistant = (await readCalls()).slice(beforeAssistant)
  assert.deepEqual(assistant.map(r => r.compact), [true, false])
  assert.equal(promptText(assistant[1]).split('调音师').length, 2)
  assert.doesNotMatch(promptText(assistant[1]), /【表情包:1】/)
  assert.deepEqual(assistant[0].names, ['submit_compaction'])
  assert.ok(['memory_read', 'memory_write', 'relink_rich_card', 'relink_sticker_search'].every(name => assistant[1].names.includes(name)))
  assert.match(JSON.stringify(assistant[1].messages), /名称仅限开心,害羞/)
  assert.ok(JSON.stringify(assistant[1].messages).includes('[[反应:单个Emoji]]'))
  assert.match(JSON.stringify(assistant[1].messages),/relink_rich_card/)
  assert.match(JSON.stringify(assistant[1].messages), /喜欢草莓/)
  assert.doesNotMatch(JSON.stringify(assistant[1].messages), /relink_publish_space/)
  await rpc('relinkChat/send', {
    role, sessionId, requestId: 'assistant-2', text: '助手记录第二条'.repeat(500),
    modelSelection: { provider: 'fixture', model: 'talk' },
    modelParameters: { '["fixture","talk"]': { compactAt: 10 } },
  })
  for (let i = 0; i < 100; i++) {
    await wait(50)
    if ((await readCalls()).length >= beforeAssistant + 4) break
  }
  assert.equal((await rpc('relinkMemory/core', {roleId:'shared'})).revision, 5)
  await assert.rejects(rpc('relinkMemory/compact', {roleId:'shared', sessionId,requestId:'stale',latestInput:'memory-2'}),/对话已变化/)
  await rpc('relinkMemory/configure', { roleId:'shared', enabled: false })
  assert.ok((await rpc('relinkMemory/compact', {roleId:'shared', sessionId,requestId:'assistant-manual',latestInput:'assistant-2'})).organized)
  assert.equal((await readCalls()).length, beforeAssistant + 5)
  assert.equal((await rpc('relinkMemory/core', {roleId:'shared'})).revision, 6)
  await rpc('relinkMemory/configure', { roleId:'shared', enabled: true })
  {
    const room = (await rpc('session/create',{request:{cwd,agentPreset:'relink-chat'}})).sessionId
    const read = cursor => rpc('relinkChat/read',{sessionId:room,waitForChange:false,cursor})
    const initial = await read()
    await rpc('relinkChat/send',{role,sessionId:room,requestId:'meter',text:'用量',modelSelection:{provider:'fixture',model:'meter'}})
    let result
    for(let i=0;i<100;i++){
      await wait(40)
      result=(await read()).snapshot
      if(result.latestTurn?.status==='closed') break
    }
    const tail=result.nodes.find(r=>r.node.kind==='turn-tail')
    const usage=tail?.node.data.tokenUsage
    console.log('Meter',result.contextMeter,usage)
    assert.equal(usage?.totalTokens,16110)
    assert.equal(usage.uncachedInputTokens,177)
    assert.equal(usage.cacheReadTokens,15744)
    assert.equal(usage.routes[0].model,'meter')
    assert.equal(result.contextMeter?.capacity,200000)
    assert.ok(result.contextMeter.used>=15921 && result.contextMeter.messages>0 && result.contextMeter.tools>0)
    const delta=await read(initial.cursor)
    assert.deepEqual(delta.changes.findLast(p=>p.contextMeter)?.contextMeter,result.contextMeter)
  }
  const otherDirectory = join(home, 'other-role', 'workspace')
  await mkdir(otherDirectory, { recursive: true })
  const workAlias = join(home, 'work-alias')
  await symlink(cwd, workAlias, process.platform === 'win32' ? 'junction' : 'dir')
  const task = (await rpc('session/create',{request:{cwd:workAlias,agentPreset:'relink-create'}})).sessionId
  const beforeTask = (await readCalls()).length
  const workRole = {...role, workId:'task-folder', workName:'刚刚', workRoot:workAlias}
  await assert.rejects(rpc('relinkChat/send', {
    role:{...workRole,workRoot:otherDirectory}, work:true, sessionId:task,
    requestId:'wrong-folder', text:'检查目录', modelSelection:{provider:'fixture', model:'talk'},
  }), /工作目录与会话不匹配/)
  await rpc('relinkChat/send', {
    role: {...workRole, ...personal, workDirectories: JSON.stringify(['/extra-dir'])}, work:true, sessionId:task,
    requestId:'task', text:'检查工作目录', modelSelection:{provider:'fixture',model:'talk'},
  })
  for (let i=0; i<100 && (await readCalls()).length===beforeTask; i++) await wait(50)
  const work = (await readCalls())[beforeTask]
  const toolboxScope = {roleId:role.id, sessionId:task, work:true, includeTools:true}
  const toolbox = await rpc('relinkTools/settings', toolboxScope)
  const listRegisteredTools = async scope => (await rpc('relinkTools/catalog', scope)).tools
  const registered = await listRegisteredTools(toolboxScope)
  assert.deepEqual(registered.filter(t=>t.enabled).map(t=>t.id).sort(), [...work.names].sort())
  const chatControls = await rpc('relinkTools/settings',{roleId:role.id,sessionId,includeTools:true})
  assert.deepEqual(chatControls.toolGroups,toolbox.toolGroups)
  assert.equal(toolbox.memory,false)
  for (const enabled of [true,false]) {
    await rpc('relinkTools/configure',{...toolboxScope,key:'memory',enabled})
    const entries = await listRegisteredTools(toolboxScope)
    for (const id of ['memory_read','memory_write']) assert.equal(entries.find(t=>t.id===id)?.enabled,enabled)
  }
  assert.equal(toolbox.toolGroups.stickers,'搜索表情包')
  for (const entry of registered) {
    if (entry.key && !entry.key.startsWith('mcp:'))
      assert.ok(toolbox.toolGroups[entry.key], entry.id)
  }
  await rpc('fixture/probe',{install:true})
  const probeKey='tool:relink_new_probe'
  const probeSettings=await rpc('relinkTools/settings',toolboxScope)
  assert.equal(probeSettings.toolGroups[probeKey],'relink_new_probe')
  assert.equal(probeSettings[probeKey],true)
  const probeEntry=async scope=>(await listRegisteredTools(scope)).find(t=>t.id==='relink_new_probe')
  assert.equal((await probeEntry(toolboxScope)).state,'可用')
  await rpc('relinkTools/configure',{...toolboxScope,key:probeKey,enabled:false})
  assert.equal((await probeEntry(toolboxScope)).state,'已关闭')
  assert.equal((await probeEntry({roleId:role.id,sessionId})).state,'可用')
  await rpc('fixture/probe',{install:false})
  assert.equal(await probeEntry(toolboxScope),undefined)
  const managed = ['portrait','plugins','connector','creator','skills','forms','inspect']
  for(const enabled of [false,true]){
    for(const key of managed) await rpc('relinkTools/configure',{...toolboxScope,key,enabled})
    const next=await listRegisteredTools(toolboxScope)
    for (const id of ['relink_choices','relink_portrait','plugin_manager','plugin_market','relink_open_connector','relink_call_capability','skill','cordis_inspect']) {
      assert.equal(next.find(t=>t.id===id)?.state,enabled?'可用':'已关闭',id)
    }
    const chat=await listRegisteredTools({roleId:role.id,sessionId})
    assert.equal(chat.find(t=>t.id==='relink_portrait').state,'已关闭')
    assert.equal(chat.find(t=>t.id==='plugin_manager').state,'已关闭')
  }
  assert.match(promptText(work), /小蓝.*性别.*女.*调音师/)
  for (const name of ['skill', 'plugin_manager', 'plugin_market', 'cordis_inspect',
    'relink_list_toolsets','relink_describe_toolset','relink_call_capability','relink_open_connector']) {
    assert.ok(work.names.includes(name), name + ' missing from ' + work.names)
    assert.ok(replies[1].names.includes(name), name)
  }
  assert.match(JSON.stringify(work.messages), /dsh-doc/)
  const guide = (await readFile(new URL('skills/relink-development/SKILL.md', import.meta.url), 'utf8')).replaceAll('\r', '')
  const description = guide.match(/^description: (.+)$/m)[1]
  const guideBody = guide.split('\n---\n')[1].trim()
  assert.ok(promptText(work).includes(description))
  assert.ok(!promptText(work).includes(guideBody.split('\n')[0]))
  assert.deepEqual(replies.map(r=>promptText(r).includes(description)),[false,true,false])
  assert.ok(['web_search','web_fetch','write'].every(name => work.names.includes(name)))
  assert.ok(work.names.includes('read') && work.names.includes('relink_publish_space'))
  assert.ok(!work.names.includes('memory_read') && !work.names.includes('memory_write'))
  assert.ok(work.names.includes('relink_choices'))
  assert.match(promptText(work), /model-key/)
  assert.ok(!work.names.some(name => /^relink_(setup_|quick_reply|prompt_form)/.test(name)))
  assert.match(JSON.stringify(work.messages), /你能做一个空间吗/)
  assert.match(JSON.stringify(work.messages), /relink_publish_space/)
  for (const api of ['canOpenSidebar', 'space.openSidebar()', 'space.back()', 'space.setNavigation(']) {
    assert.ok(JSON.stringify(work.messages).includes(api), api)
  }
  assert.match(JSON.stringify(work.messages), /extra-dir/)
  assert.ok(!JSON.stringify(work.messages).includes('[[反应:'))
  assert.match(JSON.stringify(work.messages), /刚刚/)
  assert.ok(JSON.stringify(work.messages).includes(JSON.stringify(JSON.stringify(cwd)).slice(1,-1)))
  assert.doesNotMatch(JSON.stringify(work.messages), /work-alias|other-role/)
  await assert.rejects(rpc('relinkChat/send', {
    role:{...workRole,workRoot:cwd,workId:'different-workspace'}, work:true, sessionId:task,
    requestId:'wrong-id', text:'检查绑定', modelSelection:{provider:'fixture', model:'talk'},
  }), /会话与工作区不匹配/)
  assert.doesNotMatch(JSON.stringify(work.messages), /喜欢草莓/)
  await assert.rejects(rpc('relinkMemory/compact',{roleId:'shared',sessionId:task,requestId:'task-compact'}), /创造记录/)
  await assert.rejects(rpc('relinkChat/send', {
    role, sessionId:task, text:'不允许把创造当普通聊天', requestId:'wrong-mode',
    modelSelection:{provider:'fixture',model:'talk'},
  }), /预设与模式不匹配/)
  const flutterPage = process.argv.includes('--flutter-model-page')
  async function runCreatorTool(tool, approve, target = task) {
    const index = (await readCalls()).length
    await rpc('relinkChat/send', {
      role: target === task ? workRole : role, work:target === task, sessionId:target, requestId:'tool-' + index,
      text:'验证创造工具-' + tool, modelSelection:{provider:'fixture',model:'talk'},
    })
    const read = () => rpc('relinkChat/read', {sessionId:target, waitForChange:false})
    if (approve !== undefined) {
      let pending
      for (let i=0;i<100 && !pending;i++) {
        await wait(40)
        pending = (await read()).review
      }
      assert.equal(pending?.tool, approve?.tool ?? 'plugin_manager', tool)
      assert.deepEqual((await read()).review, pending)
      const decision = { id:pending.id, sessionId:target, allow:approve }
      await assert.rejects(rpc('relinkChat/review', {...decision,sessionId}), /操作已结束/)
      if (pending.kind === 'creator') {
        const base = {sessionId:target,id:pending.id}
        await assert.rejects(rpc('relinkChat/review',{...base,allow:true}),/操作已结束/)
        if (approve.reject) await rpc('relinkChat/review',{...base,allow:false})
        else {
          if (!pending.read) {
            const {token} = await rpc('relinkChat/review',{...base,claim:true})
            await assert.rejects(rpc('relinkChat/review',{...base,claim:true}),/操作已结束/)
            base.token = token
          }
          await rpc('relinkChat/review',{...base,result:await approve.result(pending)})
        }
      } else if (flutterPage && tool==='install') {
        process.stdout.write('MODEL_PAGE ' + JSON.stringify({url:(await instance.invite).href,session:target}) + '\n')
        for (let i=0;i<400 && (await read()).review;i++) await wait(50)
        assert.equal((await read()).review,null)
      } else await rpc('relinkChat/review', decision)
      await assert.rejects(rpc('relinkChat/review', decision), /操作已结束/)
      assert.equal((await read()).review, null)
    }
    for (let i=0;i<300 && (await readCalls()).length<index+2;i++) await wait(50)
    const response = (await readCalls())[index+1]
    if (!response) {
      const {snapshot,review} = await read()
      console.error('no tool response',tool,index,(await readCalls()).length,review?.tool,
        JSON.stringify(snapshot?.facts)?.slice(-400),JSON.stringify(snapshot?.nodes?.slice(-2))?.slice(-900))
    }
    assert.ok(response, tool)
    if (['draw','movie','studio','account','delivery'].includes(tool)) {
      let latest
      for (let i=0;i<100;i++) {
        latest = (await read()).snapshot.latestTurn
        if (latest.status==='closed') break
        await wait(30)
      }
      assert.equal(latest.generated?.requestId,'tool-'+index, tool)
      assert.equal(latest.generated.items.length,1)
      const [media] = latest.generated.items
      if (tool === 'delivery') {
        assert.equal(media.type,'file')
        const part = await rpc('relinkFiles/read',{id:media.id,offset:0})
        assert.equal(Buffer.from(part.data,'base64').toString(),'来海边散步')
        return media
      }
      assert.equal(media.type,'media')
      assert.equal(media.kind,tool==='movie'?'video':'image')
      assert.ok(JSON.stringify(response.messages.at(-1)).includes(media.options[0]))
    }
    return JSON.stringify(response.messages.at(-1))
  }
  const demo = join(cwd, 'creator-demo')
  const bundleName = '@relink/creator-demo'
  const write = (path, content) => ['write', {file_path: path, content}]
  const plugin = (action, target, enabled) => ['plugin_manager', {action, target, enabled}]
  const files = ['package.json','cordis.patch.yml','index.js']
  const parts = await Promise.all(files.map(file => readFile(new URL('examples/creator-demo/' + file, import.meta.url), 'utf8')))
  parts[2] = parts[2].replace("'relinkCreator'","'relinkCreator','relinkChatPlatforms'").replace('export function apply(ctx) {',`
export function apply(ctx) {
  ctx.effect(()=>ctx.relinkChatPlatforms.register({
    providerId:'story',label:'离线对话',baseURL:'https://studio.invalid/talk',
    models:['story-v1'],
    async *stream({request,model}) {
      const response=await request('reply',{method:'POST',body:JSON.stringify({model})})
      const parts=await response.json()
      yield {type:'block-start',index:0,blockType:'text'}
      for(const text of parts) yield {type:'text-delta',index:0,text}
      yield {type:'block-end',index:0,block:{type:'text',text:parts.join('')}}
      yield {type:'finish',reason:{kind:'stop'}}
    }
  }))
  ctx.effect(()=>ctx.relinkMediaPlatforms.register({
    providerId:'studio',kind:'image',label:'模拟画室',baseURL:'https://studio.invalid/api',model:'brush-2',apiKeyHeader:'x-studio-key',
    async generate({request,input,model}) {
      const response = await request('paint',{method:'POST',body:JSON.stringify({version:model,caption:input})})
      return {bytes:Buffer.from((await response.json()).art,'base64'),ext:'png'}
    }
  }))
  ctx.effect(()=>ctx.relinkMediaPlatforms.register({
    providerId:'movie',kind:'video',label:'测试视频',model:'clip-v1',baseURL:'https://studio.invalid/clip',
    async generate({request,input}) {
      const out=await request('render',{method:'POST',body:input})
      return {bytes:new Uint8Array(await out.arrayBuffer()),ext:'mp4'}
    }
  }))
  ctx.effect(()=>ctx.relinkMediaPlatforms.register({
    providerId:'narrator',kind:'voice',label:'测试配音',model:'speak-v1',baseURL:'https://studio.invalid/audio',
    voices:()=>({voices:[{id:'forest',name:'林间'}]}),
    generate({voice,input,model}) {
      if (voice!=='forest' || input!=='你好' || model!=='speak-v1') throw Error('unexpected input')
      const bytes=Buffer.alloc(2044)
      bytes.write('RIFF');bytes.writeUInt32LE(bytes.length-8,4);bytes.write('WAVEfmt ',8)
      bytes.writeUInt32LE(16,16);bytes.writeUInt16LE(1,20);bytes.writeUInt16LE(1,22)
      bytes.writeUInt32LE(8000,24);bytes.writeUInt32LE(16000,28);bytes.writeUInt16LE(2,32)
      bytes.writeUInt16LE(16,34);bytes.write('data',36);bytes.writeUInt32LE(bytes.length-44,40)
      return {bytes,ext:'wav'}
    }
  }))
`)
  await writeFile(creatorCalls, JSON.stringify({
    accounts:['relink_call_capability',{capability_id:'account.list',arguments:{kind:'voice'}}],
    groups: ['relink_list_toolsets',{}],
    pixels:['relink_call_capability',{capability_id:'plugin:@relink/creator-demo:studio.size'}],
    rolehelp: ['relink_describe_toolset',{toolset_id:'role'}],
    role: ['relink_call_capability',{capability_id:'role.read'}],
    forbidden: ['relink_call_capability',{capability_id:'role.create',arguments:{name:'a',description:'b',allow:true}}],
    newcard: ['relink_call_capability',{capability_id:'card.save',arguments:{name:'邀请',description:'一起赏雨',html:'<html>下雨啦</html>'}}],
    cards: ['relink_call_capability',{capability_id:'card.list'}],
    connector: ['relink_open_connector',{name:'demo',url:'https://example.invalid/mcp'}],
    addserver: ['relink_open_connector',{name:'forecast',command:process.execPath,args:[stdio]}],
    forecast: ['mcp__forecast__weather',{}],
    docs: ['skill', {name: 'dsh-doc'}],
    chatkey: ['relink_choices',{kind:'model-key',title:'离线对话'}],
    keycard: ['relink_choices',{kind:'model-key',title:'模拟画室'}],
    question: ['relink_choices',{kind:'reply',title:'想做什么空间？',options:['做一个待办清单','做一个记账本']}],
    badquestion: ['relink_choices',{kind:'invalid'}],
    delivery:['relink_files',{files:[{name:'周末.txt',content:'来海边散步'}]}],
    portraitform: ['relink_choices',{kind:'form',title:'动态形象',fields:[{label:'用户需求'},{label:'动作类型',initial:'开心'}]}],
    portraitskill: ['skill',{name:'relink-portrait'}],
    home: ['relink_publish_space',{title:'我们的家',icon:'🌙',html:'<html>home</html>'}],
    development: ['skill', {name: 'relink-development'}],
    inspect: ['cordis_inspect', {}],
    market: ['plugin_market', {action: 'list_indexes'}],
    list: plugin('list_bundles'),
    manifest: write(join(demo,files[0]), parts[0]),
    patch: write(join(demo,files[1]), parts[1]),
    script: write(join(demo,files[2]), parts[2]),
    install: plugin('install_bundle',demo),
    disable: plugin('set_bundle',bundleName,false),
    enable: plugin('set_bundle',bundleName,true),
    remove: plugin('remove_bundle',bundleName),
    services: ['list_services', {}],
    draw: ['generate_image', {serviceId:'creator.demo',prompt:'blue',purpose:'final'}],
    newskill: write(join(cwd,'.dsh','skills','local-demo','SKILL.md'),
      '---\nname: local-demo\ndescription: Verify offline creation\n---\nTest-only instruction 6429'),
    local: ['skill', {name:'local-demo'}],
  }))
  const chatId = (await rpc('session/create',{request:{cwd,agentPreset:'relink-chat'}})).sessionId
  const chatTool = (tool, approve) => runCreatorTool(tool,approve,chatId)
  for (const key of managed) await rpc('relinkTools/configure',{roleId:role.id,key,enabled:true})
  assert.match(await chatTool('groups'), /角色资料/)
  assert.match(await chatTool('role',{tool:'role.read',result:pending=>{
    assert.equal(pending.workId,undefined)
    return {status:'applied',data:{roleId:role.id,description:'ordinary-chat'}}
  }}), /ordinary-chat/)
  assert.match(await chatTool('connector',{tool:'mcp.add',reject:true}), /rejected/)
  assert.match(await chatTool('portraitskill'), /relink_choices/)
  assert.match(await chatTool('portraitform'), /【富消息:/)
  assert.match(await chatTool('inspect'), /providers|provider/)
  assert.match(await chatTool('market'), /indexes/)
  assert.match(await chatTool('list',true), /dsh-base/)
  for (const key of managed) await rpc('relinkTools/configure',{roleId:role.id,key,enabled:false})
  console.log('Ordinary chat: settings, role read, MCP review, Skill, form, inspection, market, plugin approval')
  const asking = 'tool-' + (await readCalls()).length
  const question = await runCreatorTool('question')
  const marker = question.match(/【富消息:([\w-]+)】/)
  assert.ok(marker,question)
  const options = await rpc('relinkRich/resolve',{requestId:asking,sessionId:task,id:marker[1]})
  assert.deepEqual(options.message.options,['做一个待办清单','做一个记账本'])
  assert.match(await runCreatorTool('portraitskill'), /relink_choices/)
  const formRequest = 'tool-' + (await readCalls()).length
  const formMarker = (await runCreatorTool('portraitform')).match(/【富消息:([\w-]+)】/)
  const form = await rpc('relinkRich/resolve',{requestId:formRequest,sessionId:task,id:formMarker[1]})
  assert.deepEqual(form.message, { type:'prompt-form',title:'动态形象',fields:[{label:'用户需求'},{label:'动作类型',initial:'开心'}],id:formMarker[1] })
  const publishing = 'tool-' + (await readCalls()).length
  const homeResult = await runCreatorTool('home')
  assert.match(homeResult,/submitted/)
  assert.match(JSON.stringify(work.messages),/原创 SVG 图标/)
  let published
  for (let i=0;i<80 && !published;i++) {
    await wait(30)
    published = (await rpc('relinkChat/read',{sessionId:task,waitForChange:false})).snapshot.latestTurn?.publication
  }
  assert.deepEqual(published, {requestId:publishing, ids:[homeResult.match(/[a-f0-9]{32}/)[0]]})
  assert.match(await runCreatorTool('groups'), /角色资料/)
  assert.match(await runCreatorTool('rolehelp'), /expectedRevision/)
  assert.match(await runCreatorTool('role',{tool:'role.read',result:()=>({status:'applied',data:{roleId:'shared',description:'{{char}}'}})}), /\{\{char\}\}/)
  assert.match(await runCreatorTool('forbidden'), /invalid/)
  assert.match(await runCreatorTool('connector',{tool:'mcp.add',reject:true}), /rejected/)
  assert.match(await runCreatorTool('newcard',{tool:'card.save',result:async ({draft})=>{
    const {template} = await rpc('relinkRich/saveTemplate',draft)
    return {status:'applied',id:template.id}
  }}), /applied/)
  assert.match(await runCreatorTool('cards'), /一起赏雨/)
  assert.match(await runCreatorTool('docs'), /references\/plugin-development/)
  const loadedGuide = JSON.parse(await runCreatorTool('development'))
  assert.ok(loadedGuide.content.some(block => block.text?.replaceAll('\r', '').includes(guideBody)),
    'the skill tool must return the complete bundled guide')
  assert.match(await runCreatorTool('inspect'), /providers|provider/)
  assert.match(await runCreatorTool('market'), /indexes/)
  assert.doesNotMatch(await runCreatorTool('list', false), /dsh-base/)
  assert.match(await runCreatorTool('list', true), /dsh-base/)
  await runCreatorTool('newskill')
  assert.match(await runCreatorTool('local'), /Test-only instruction 6429/)
  await rm(join(cwd,'.dsh','skills','local-demo','SKILL.md'))
  let skillCatalog
  for (let attempt = 0; attempt < 5; attempt++) {
    await wait(400)
    await runCreatorTool('groups')
    const afterRemoval = (await readCalls()).at(-2)
    skillCatalog = JSON.stringify(afterRemoval.messages.findLast(m=>m.source?.kind==='skill-catalog'))
    if (skillCatalog && !skillCatalog.includes('Verify offline creation')) break
  }
  assert.doesNotMatch(skillCatalog, /Verify offline creation/)
  assert.match(skillCatalog, /dsh-doc/)
  for (const [i,tool] of ['manifest','patch','script'].entries()) {
    await runCreatorTool(tool)
    assert.equal(await readFile(join(demo, files[i]),'utf8'), parts[i])
  }
  const services = async () => (await rpc('relinkMedia/catalog',{})).services.filter(s => s.id === 'creator.demo')
  assert.match(await runCreatorTool('install',true), /applied/)
  assert.equal((await services()).length,1)
  assert.match(await runCreatorTool('pixels'),/pixels\\":1/)
  const catalog = () => rpc('relinkMedia/catalog',{})
  const chatRoutes = async () => (await rpc('llm/listConfigurableProviders',{})).filter(row=>row.settingsNs==='relink-chat-platforms')
  const [route] = await chatRoutes()
  assert.equal(route?.displayName,'离线对话')
  const stories = async () => (await rpc('models/catalog',{})).groups.flatMap(g=>g.models).filter(m=>m.id==='story-v1')
  assert.equal((await stories()).length,0)
  const discovered = await rpc('relinkModels/discover',{provider:route.provider,baseURL:route.defaultBaseURL})
  assert.equal(discovered[0].id,'story-v1')
  await assert.rejects(rpc('relinkModels/discover',{provider:route.provider,baseURL:'https://wrong.invalid'}))
  if (flutterPage) {
    const client = createInterface({input:process.stdin})
    try {
      const saved = new Promise(resolve=>{
        client.once('line',resolve)
        client.once('close',()=>resolve('disconnected'))
      })
      process.stdout.write('PLUGIN_INSTALLED\n')
      assert.equal(await Promise.race([saved,timeout(45000)]),'saved')
    } finally { client.close() }
  } else {
    const {namespaces}=await rpc('settings/describe',{})
    const ns=namespaces.find(row=>row.ns===route.settingsNs)
    await rpc('settings/mutate',{ns:ns.ns,expectedRevision:ns.revision,ops:[{op:'set',path:route.settingsPath,value:{baseURL:route.defaultBaseURL}}]})
    await rpc('credentials/set',{ref:route.provider.toUpperCase().replace('-','_')+'_API_KEY',value:'chat-test'})
  }
  assert.equal((await stories()).length,1)
  const story = (await rpc('session/create',{request:{cwd}})).sessionId
  await rpc('relinkChat/send',{sessionId:story,requestId:'custom-test',role,text:'讲个故事',modelSelection:{provider:route.provider,model:'story-v1'}})
  let reply
  for (let i=0;i<100;i++) {
    await wait(40)
    reply=JSON.stringify(await rpc('relinkChat/read',{sessionId:story,waitForChange:false}))
    if(reply.includes('离线回复-4242')) break
  }
  assert.match(reply.slice(-3000),/离线回复-4242/)
  const [studio,movie,narrator,platform] = (await catalog()).platforms
  await switchRole('forms',true)
  for(const target of [chatId,task]) assert.equal((await runCreatorTool('delivery',undefined,target)).name,'周末.txt')
  for(const [sessionId,tool,kind,base] of [[chatId,'keycard','image',studio.baseURL],[task,'keycard','image',studio.baseURL],[task,'chatkey','chat','https://studio.invalid/talk']]){
    const requestId='tool-' + (await readCalls()).length
    const result=await runCreatorTool(tool,undefined,sessionId)
    const id=result.match(/【富消息:([\w-]+)】/)?.[1]
    assert.ok(id,result)
    const {message}=await rpc('relinkRich/resolve',{requestId,sessionId,id})
    assert.equal(message.type,'model-key')
    assert.equal(message.kind,kind)
    assert.equal(message.baseURL,base)
    assert.equal(message.apiKey,undefined)
  }
  await switchRole('forms',false)
  assert.equal((await catalog()).imageProfiles.some(p=>p.provider===studio.provider), false)
  await rpc('relinkMedia/saveVideo',{...movie,apiKey:'clip-secret'})
  const [clip] = (await catalog()).videoProfiles
  assert.equal(clip.provider,movie.provider)
  assert.equal(narrator.kind,'voice')
  const voice = {protocol:narrator.provider,id:'b'.repeat(32),base:narrator.baseURL,model:narrator.model,voice:'forest'}
  const audioRequest = {profile:voice,text:'你好'}
  const page = await rpc('relinkVoice/catalog',{profile:voice,apiKey:'voice-draft'})
  assert.equal(page.voices[0].name,'林间')
  await assert.rejects(rpc('relinkVoice/catalog',{profile:{...voice,base:'https://wrong.invalid'},apiKey:'test'}))
  await rpc('credentials/set',{ref:'RELINK_VOICE_'+voice.id.toUpperCase(),value:'voice-saved'})
  const accounts = await runCreatorTool('accounts',{tool:'account.voices',result:pending=>{
    assert.equal(pending.read,true)
    return {status:'applied',data:{accounts:[{id:voice.id,label:'离线账号',provider:'minimax',
      baseURL:'https://speech.invalid/v1',model:'test'}]}}
  }})
  assert.match(accounts,/离线账号/)
  assert.doesNotMatch(accounts,/voice-saved|RELINK_VOICE_/)
  const speak = async () => Buffer.from((await rpc('relinkVoice/synthesize',audioRequest)).audio,'base64')
  assert.equal((await speak()).toString('ascii',8,12),'WAVE')
  assert.equal(platform?.label, '离线画室')
  const demoAccount = {...platform,apiKey:'test-only'}
  await assert.rejects(rpc('relinkMedia/saveImage',{...demoAccount,baseURL:'https://other.invalid'}))
  await rpc('relinkMedia/saveImage',demoAccount)
  const [account] = (await catalog()).imageProfiles
  await rpc('relinkMedia/saveImage',{...studio,apiKey:'second-secret'})
  const second = (await catalog()).imageProfiles.find(item=>item.provider===studio.provider)
  assert.notEqual(account.id,second.id)
  assert.ok(!JSON.stringify(await catalog()).includes('second-secret'))
  assert.equal(account.provider,platform.provider)
  assert.ok(!JSON.stringify(await catalog()).includes('test-only'))
  const spec = JSON.parse(await readFile(creatorCalls,'utf8'))
  spec.account = ['generate_image',{serviceId:account.id,prompt:'blue',purpose:'final'}]
  spec.studio = ['generate_image',{serviceId:second.id,prompt:'rain',purpose:'final'}]
  spec.movie = ['generate_video',{serviceId:clip.id,prompt:'rain',purpose:'final'}]
  await writeFile(creatorCalls,JSON.stringify(spec))
  assert.match(await runCreatorTool('account'), /image\/png/)
  assert.match(await runCreatorTool('studio'), /image\/png/)
  assert.match(await runCreatorTool('movie'), /video\/mp4/)
  assert.deepEqual(JSON.parse(await readFile(protocolCalls,'utf8')),{valid:true,body:{version:'brush-2',caption:'rain'}})
  assert.equal((await readCalls()).at(-2).names.filter(name=>name==='generate_image').length,1)
  assert.match(await runCreatorTool('services'), /creator.demo/)
  assert.match(await runCreatorTool('draw'), /image\/png/)
  for (const [tool,count] of [['disable',0],['enable',1],['remove',0]]) {
    assert.match(await runCreatorTool(tool,true), /applied/)
    assert.equal((await services()).length,count)
    const active = await catalog()
    assert.equal((await chatRoutes()).length,count)
    assert.equal((await stories()).length,count)
    assert.equal(active.platforms.length,4*count)
    assert.equal(active.services.filter(s=>s.id===clip.id).length,count)
    if(count) assert.equal((await speak()).length,2044)
    else await assert.rejects(speak())
    assert.equal(active.services.filter(s=>s.id === second.id).length,count)
    assert.equal((await runCreatorTool('groups')).includes('plugin:@relink/creator-demo:studio'),count===1)
    assert.equal(active.services.filter(s=>s.id === account.id).length,count)
    await assert.rejects(rpc('relinkMedia/saveImage',demoAccount))
  }
  console.log('Creator: loaded project Skill, installed workspace bundle, generated PNG and verified disable/enable/remove')
  const servers = () => rpc('fixture/servers',{})
  const initial = await servers()
  assert.equal(initial.available,true)
  assert.match(await runCreatorTool('addserver',{tool:'mcp.add',result:async({draft})=>{
    await rpc('connectors/saveServer',{revision:initial.revision,draft:{...draft,transport:'stdio',
      url:'',cwd:'',auth:'none',token:'',headers:[],env:[],clientId:'',scope:''}})
    return {status:'applied',name:draft.name}
  }}),/applied/)
  const added = await servers()
  const serverId = added.servers.find(item=>item.name==='forecast').id
  const probe = await rpc('mcpManager/probe',{name:'forecast'})
  assert.ok(probe.ok && probe.toolNames.some(name=>name.includes('weather')),JSON.stringify(probe))
  await runCreatorTool('groups')
  assert.ok(!(await readCalls()).at(-2).names.includes('mcp__forecast__weather'))
  await rpc('relinkTools/configure',{work:true,roleId:role.id,key:'mcp:forecast',enabled:true})
  assert.match(await runCreatorTool('forecast'),/clear-sky-4242/)
  const forkArgs = {sessionId:task,work:true,role:{...workRole, ...personal, userPersona:'新设定：舞美师'},modelSelection:{provider:'fixture',model:'talk'},
    seq:(await rpc('relinkChat/read',{sessionId:task,waitForChange:false})).snapshot.nodes
      .find(row=>row.node.kind==='user').node.data.seq,replacement:'检查创造分支'}
  const restart = args=>rpc('relinkMessageActions/restart',{...forkArgs,...args})
  const checkScope = async (id, args, create, forecast) => {
    const index=(await readCalls()).length
    const regenerating = !id
    if (id) await rpc('relinkChat/send',{sessionId:id,requestId:'scope-'+index,text:'检查授权',modelSelection:forkArgs.modelSelection,...args})
    else id=(await restart({})).sessionId
    for(let i=0;i<100 && (await readCalls()).length===index;i++) await wait(40)
    const record=(await readCalls())[index]
    if (regenerating) assert.match(promptText(record), /小蓝.*性别.*女.*舞美师/)
    assert.equal(record.names.includes('relink_list_toolsets'),create)
    assert.equal(record.names.includes('mcp__forecast__weather'),forecast)
    if(create) assert.ok(!record.names.includes('memory_write'))
    return id
  }
  const forked = await checkScope(null,null,true,true)
  await assert.rejects(rpc('relinkMemory/compact',{sessionId:forked,roleId:role.id,requestId:'fork-compact'}),/创造记录/)
  await checkScope((await rpc('session/create',{request:{cwd}})).sessionId,{role},false,false)
  await checkScope((await rpc('session/create',{request:{cwd:otherDirectory,agentPreset:'relink-create'}})).sessionId,
    {role:{...workRole,workRoot:otherDirectory,id:'second'},work:true},true,false)
  await rpc('relinkTools/configure',{work:true,roleId:role.id,key:'mcp:forecast',enabled:false})
  await checkScope(task,{role:workRole,work:true},true,false)
  assert.notEqual((await servers()).servers.find(row=>row.id===serverId).state,'off')
  for (const enabled of [false,true]) {
    await rpc('connectors/setServerEnabled',{id:serverId,enabled,revision:(await servers()).revision})
    assert.equal((await servers()).servers.find(item=>item.id===serverId).state==='off',!enabled)
  }
  await rpc('connectors/removeServer',{id:serverId,revision:(await servers()).revision})
  assert.deepEqual((await servers()).servers,initial.servers)
  const imports = await rpc('connectors/scanImports',{})
  const {id:importId,digest} = imports.flatMap(row=>row.servers ?? []).find(row=>row.name==='localimport')
  const picks = [{id:importId,digest}]
  assert.equal((await rpc('connectors/importServers',{picks}))[0].status,'imported')
  assert.equal((await rpc('connectors/importServers',{picks}))[0].status,'skipped')
  const imported = await servers()
  await rpc('connectors/removeServer',{id:imported.servers.find(row=>row.name==='localimport').id,revision:imported.revision})
  assert.deepEqual((await servers()).servers,initial.servers)
  console.log('Official MCP connector: added and imported stdio server, probed, invoked after role grant, disabled, enabled, removed')
  const poll = cursor => rpc('relinkChat/read',{sessionId:task,cursor,waitForChange:false})
  const previous = await poll()
  await rpc('relinkChat/send',{sessionId:task,role:workRole,work:true,requestId:'cancel-review',
    text:'验证创造工具-list',modelSelection:{provider:'fixture',model:'talk'}})
  let pendingReview
  for(let i=0;i<100&&!pendingReview;i++) {
    await wait(40)
    pendingReview = (await poll(previous.cursor)).review
  }
  assert.equal(pendingReview?.tool,'plugin_manager')
  assert.equal((await poll()).review.id,pendingReview.id)
  await rpc('relinkChat/stop',{sessionId:task})
  for(let i=0;i<100 && (await poll()).review;i++) await wait(40)
  assert.equal((await poll(previous.cursor)).review,null)
  await assert.rejects(rpc('relinkChat/review',{sessionId:task,id:pendingReview.id,allow:true}),/操作已结束/)
  await rpc('relinkMemory/configure', { roleId:'shared', enabled: false })
  const scope = {roleId: role.id, sessionId}
  for (const enabled of [false, true, false]) {
    await switchRole('memory', enabled)
    const settings = await rpc('relinkTools/settings', scope)
    assert.equal(settings.memoryAvailable, true)
    assert.equal(settings.memory, enabled)
    assert.deepEqual(await rpc('relinkMemory/settings', {roleId:'shared'}), {
      enabled:false, tools:enabled, model:{provider:'fixture',model:'organize'},
    })
    assert.deepEqual(await rpc('relinkMemory/settings', {roleId:'second'}), {
      enabled:true, tools:true, model:null,
    })
    const entries = await listRegisteredTools(scope)
    for (const id of ['memory_read','memory_write']) assert.equal(entries.find(t=>t.id===id)?.enabled,enabled)
  }
  const room = (await rpc('session/create',{request:{cwd}})).sessionId
  const start = (await readCalls()).length
  await rpc('relinkChat/send', {
    role, sessionId:room, requestId:'gift',text:'测试助手送红包',
    modelSelection: { provider: 'fixture', model: 'talk' },
  })
  for (let i=0; i<100 && (await readCalls()).length<start+2; i++) await wait(50)
  const giftCalls=(await readCalls()).slice(start)
  assert.equal(giftCalls.length,2)
  assert.ok(!giftCalls[0].names.includes('memory_read'))
  const fresh = JSON.stringify(giftCalls[0].messages)
  assert.match(fresh,/喜欢草莓/)
  assert.match(fresh,/简短回复/)
  assert.match(JSON.stringify(replies[0].messages),/简短回复/)
  await assert.rejects(rpc('relinkMemory/compact',{roleId:'unrelated',sessionId:room,requestId:'wrong-role'}),/对话与角色不匹配/)
  assert.doesNotMatch(fresh,/上一段[0-9]|聊天记录聊天记录/)
  await assert.rejects(rpc('relinkChat/send', {
    role:{id:'unrelated'}, sessionId:room, requestId:'wrong-send', text:'不应发送',
    modelSelection:{provider:'fixture',model:'talk'},
  }), /对话与角色不匹配/)
  const id=JSON.stringify(giftCalls[1].messages).match(/【富消息:([A-Za-z0-9_-]{12})】/)?.[1]
  assert.ok(id)
  const gift=await rpc('relinkRich/resolve',{sessionId:room, requestId:'gift', id})
  assert.equal(gift.message.amount,'6.66')
  assert.equal(gift.message.title,'测试礼物')
  assert.deepEqual(await rpc('relinkRich/resolve',{sessionId:room,requestId:'other',id}),{})
  const small = (await rpc('session/create', {request:{}})).sessionId
  await rpc('relinkMemory/configure', { roleId:'small', model:{provider:'fixture',model:'short'} })
  const beforeSmall = (await readCalls()).length
  await rpc('relinkChat/send', {
    role: {id:'small', ...personal}, sessionId:small, text:'一起散步', requestId:'tiny',
    modelSelection:{provider:'fixture',model:'talk'},
  })
  for (let i=0;i<100 && (await readCalls()).length===beforeSmall;i++) await wait(50)
  const compactShort = () => rpc('relinkMemory/compact',{roleId:'small', sessionId:small,requestId:'small',latestInput:'tiny'})
  const shortResult = await compactShort()
  assert.equal(shortResult.compacted,false)
  assert.equal(shortResult.moments,1)
  assert.deepEqual(await rpc('relinkMemory/summary',{sessionId:small}),{text:''})
  const readSmall = path => rpc('relinkMemory/archive', {roleId:'small', path})
  let shortFile = ''
  for (let depth = 0; depth < 3; depth++) {
    const { names } = await readSmall(shortFile)
    shortFile = [shortFile, names[0]].filter(Boolean).join('/')
  }
  assert.match((await readSmall(shortFile)).text,/散步/)
  assert.equal(shortResult.day, shortFile)
  assert.deepEqual((await rpc('relinkMemory/core', {roleId:'small'})).entries, [])
  await assert.rejects(compactShort(),/没有新的聊天内容/)
  assert.equal((await readCalls()).length,beforeSmall+2)
  assert.doesNotMatch(promptText((await readCalls()).at(-1)), /调音师/)
  const profileRoom = (await rpc('session/create', {request:{}})).sessionId
  for (const [index, user] of [personal, { userPersona:'我是花艺师。' }, {}].entries()) {
    const before = (await readCalls()).length
    await rpc('relinkChat/send', {
      sessionId:profileRoom, role:{id:'profile-room', ...user}, text:'下午好', requestId:'profile-' + index,
      modelSelection:{provider:'fixture',model:'talk'},
    })
    for (let i=0;i<100 && (await readCalls()).length===before;i++) await wait(50)
    const [reply] = (await readCalls()).slice(before)
    assert.equal(reply.compact, false)
    const sections = reply.messages.flatMap(message => (message.source?.sections ?? [])
      .filter(section => section.name === 'relink:user-profile')
      .map(section => ({
        text: message.content[section.contentIndex]?.text,
        notice: section.noticeIndex?.map(i => message.content[i].text).join(''),
      })))
    const latest = sections.at(-1)
    if (index === 0) assert.match(latest.text, /调音师/)
    if (index === 1) {
      assert.match(latest.text, /花艺师/)
      assert.doesNotMatch(latest.text, /调音师|小蓝/)
    }
    if (index === 2) assert.equal(latest.text, '')
    if (index) assert.match(latest.notice, /之前的用户资料已失效/)
  }
  console.log('Profile changes and clearing verified in an existing chat')
  for (const roleId of ['manual','auto']) {
    const settings = await rpc('relinkMemory/configure', { roleId, enabled:true, model:{provider:'fixture',model:'recover'} })
    assert.equal('unsupported' in settings, false)
  }
  const beforeRetry = (await readCalls()).length
  async function sendLong(sessionId, requestId) {
    const previous = (await readCalls()).length
    await rpc('relinkChat/send', {
      role: {id:sessionId === manual ? "manual" : "auto"}, sessionId, requestId, text:'傍晚在河边散步'.repeat(500),
      modelSelection:{provider:'fixture',model:'talk'},
      modelParameters:{ '["fixture","talk"]': {compactAt:10} },
    })
    for (let i=0; i<100; i++) {
      await wait(50)
      if ((await readCalls()).slice(previous).some(r => !r.compact)) return
    }
    assert.fail('未收到聊天请求 ' + requestId)
  }
  const manual = (await rpc('session/create',{request:{}})).sessionId
  await sendLong(manual, 'manual-text')
  const onlyText = await rpc('relinkMemory/compact',{roleId:'manual', sessionId:manual,requestId:'retry',latestInput:'manual-text'})
  assert.equal(onlyText.organized, false)
  assert.deepEqual(await rpc('relinkMemory/summary',{sessionId:manual}), {text:'默认交接'})
  assert.equal((await rpc('relinkMemory/core',{roleId:'manual'})).revision, 0)
  const auto = (await rpc('session/create',{request:{}})).sessionId
  await sendLong(auto, 'auto-1')
  await sendLong(auto, 'auto-2')
  assert.deepEqual(await rpc('relinkMemory/archive',{roleId:'auto',path:''}), {names:[]})
  await sendLong(auto, 'auto-3')
  const attempts = (await readCalls()).slice(beforeRetry)
  assert.deepEqual(attempts.map(r => r.compact ? r.names : 'chat'), [
    'chat', ['submit_compaction'], [], 'chat', ['submit_compaction'], [], 'chat', ['submit_compaction'], 'chat',
  ])
  assert.ok(attempts.filter(r => r.compact).every(r => r.model === 'recover'))
  assert.match(JSON.stringify(attempts[6].messages), /默认交接/)
  assert.match(JSON.stringify(attempts[8].messages), /上一段/)
  assert.equal((await rpc('relinkMemory/archive',{roleId:'auto',path:''})).names.length, 1)
  const sharedFile = join(cwd, 'shared.txt')
  await writeFile(sharedFile, '角色文件')
  for (const id of [sessionId, room]) {
    await rpc('relinkConversation/delete', {sessionId:id})
    assert.equal((await rpc('relinkMemory/core',{roleId:role.id})).revision, 6)
    assert.match((await archive(file)).text, /散步3/)
    assert.equal(await readFile(sharedFile, 'utf8'), '角色文件')
  }
  await rpc('relinkMemory/deleteRole',{roleId:role.id})
  await assert.rejects(readFile(sharedFile), {code:'ENOENT'})
  assert.match((await readSmall(shortFile)).text, /散步/)
  const pair = (await rpc('session/create',{request:{cwd}})).sessionId
  const modelSelection = { provider: 'fixture', model: 'talk' }
  const sent = ['第一条问候', '接着说第二条']
  async function settledInput(id, expected = sent) {
    for (let i = 0; i < 100; i++) {
      const {snapshot} = await rpc('relinkChat/read', { sessionId:id, waitForChange:false })
      const rows = snapshot.nodes.map(row => row.node)
      const tail = rows.find(row => row.kind === 'turn-tail')
      if (tail) {
        const users = rows.filter(row => row.kind === 'user')
        assert.equal(users.length, 1)
        const input = users[0].data
        assert.ok(tail.data.seq > input.seq)
        assert.deepEqual(input.content.map(part => part.text), [expected[0], '\n'+expected[1]])
        return input
      }
      await wait(40)
    }
    assert.fail('companion turn did not settle')
  }
  await rpc('relinkChat/send', {role, sessionId:pair, requestId:'two-messages',
    text:sent.join('\n'), companion:{messages:sent}, modelSelection})
  const original = await settledInput(pair)
  const beforeRestart = (await readCalls()).length
  const restarted = await rpc('relinkMessageActions/restart', {
    role, sessionId:pair, seq:original.seq, modelSelection, companion:{stickers:true,richMessages:true},
  })
  const replaced = await settledInput(restarted.sessionId)
  assert.equal(replaced.source.rpcId, restarted.requestId)
  const freshCalls = (await readCalls()).slice(beforeRestart).filter(call => !call.compact)
  assert.equal(freshCalls.length, 1)
  assert.match(JSON.stringify(freshCalls[0].messages), /你正在和对方私聊/)
  await Promise.all(['cards', 'stickers', 'memory', 'web'].map(key => switchRole(key, false)))
  const shared = await rpc('relinkTools/settings', {roleId:role.id})
  assert.ok(shared.cardsEnabled && shared.stickersEnabled && shared.memoryAvailable)
  assert.deepEqual(await rpc('relinkTools/settings', {roleId:'second'}), other)
  const edited = await rpc('relinkMessageActions/restart', {
    role, sessionId:restarted.sessionId, seq:replaced.seq, modelSelection,
    companion:{stickers:true,richMessages:true,replacementPart:1}, replacement:'改过的第二条',
  })
  await settledInput(edited.sessionId, [sent[0], '改过的第二条'])
  assert.equal((await readCalls()).slice(beforeRestart).filter(call => !call.compact).length, 2)
  const isolated = (await readCalls()).at(-1)
  assert.deepEqual(isolated.names, [])
  for (const mode of ['assistant','companion','create']) {
    const work = mode === 'create'
    const roleId = 'disabled-' + mode
    const {sessionId} = await rpc('session/create',{request:{cwd,agentPreset:work?'relink-create':'relink-chat'}})
    const scope = {roleId,sessionId,work,includeTools:true}
    const settings = await rpc('relinkTools/settings',scope)
    assert.equal(settings.toolGroups.forms,'创作辅助')
    assert.equal(settings.forms,true)
    assert.equal(settings.memory,!work)
    assert.equal(settings.coding,work)
    await Promise.all(Object.keys(settings.toolGroups).map(key =>
      rpc('relinkTools/configure',{...scope,key,enabled:false})))
    for (const [index,enabled] of [false,true,false].entries()) {
      if (index) await rpc('relinkTools/configure',{...scope,key:'forms',enabled})
      const from = (await readCalls()).length
      const text = '工具开关检查' + index
      await rpc('relinkChat/send',{sessionId, work, requestId:roleId+'-'+index, text,modelSelection,
        role:{...(work ? workRole : role),id:roleId},
        ...(mode==='companion'?{companion:{messages:[text],stickers:true,richMessages:true}}:{}),
      })
      for(let i=0;i<100;i++) {
        const {snapshot} = await rpc('relinkChat/read',{sessionId,waitForChange:false})
        if (snapshot.latestTurn?.id===index+1 && snapshot.latestTurn.status==='closed') break
        assert.ok(i<99,mode+' toggle did not settle')
        await wait(40)
      }
      const batch = (await readCalls()).slice(from)
      const expected = enabled ? ['relink_call_capability','relink_choices','relink_files','relink_resources'] : []
      assert.deepEqual(batch.map(r=>[...r.names].sort()),[expected],mode)
      assert.deepEqual((await listRegisteredTools(scope)).filter(t=>t.enabled).map(t=>t.id).sort(),expected)
      const guide = promptText(batch[0])
      const latest = guide.slice(guide.lastIndexOf('已关闭：'))
      assert.equal(/已关闭：[^。]*创作辅助/.test(latest), !enabled)
      if (!index) {
        assert.doesNotMatch(guide, /relink_choices|model-key/)
        assert.match(guide, /「＋」→「工具箱」/)
        assert.match(guide, /「更多工具」/)
        assert.match(guide, work ? /首页有联网搜索、编程工具/ : /首页有联网搜索、创作辅助、长期记忆、编程工具/)
        assert.match(guide, /已关闭：[^。]*创作辅助/)
      } else if (enabled) {
        assert.match(guide,/第三方生图 service=image.*account.list.*account.request.*path=models.*别猜或问用户/)
      }
    }
    console.log(mode + ' creation assistant declarations: 0, 4, 0')
  }
  const trialRole = {id:'trial',name:'测试',description:'简短回复'}
  let trialSession = (await rpc('session/create',{request:{cwd,agentPreset:'relink-chat'}})).sessionId
  let creating = false
  let trial = 0
  async function checkRetry(model,counts,marked=false,task) {
    const requestId = 'trial-'+ ++trial
    const from = (await readCalls()).length
    const scope = {roleId:trialRole.id,sessionId:trialSession,work:creating,includeTools:true,modelSelection:{provider:'fixture',model}}
    const role = creating ? {...trialRole,workId:'demo',workRoot:cwd} : trialRole
    const before = await rpc('relinkChat/read',{sessionId:trialSession,waitForChange:false})
    await rpc('relinkChat/send',{...scope,role,requestId,text:task ? '验证创造工具-'+task : '只发一次'+trial})
    for (let i=0;i<100;i++) {
      const {snapshot} = await rpc('relinkChat/read',{sessionId:trialSession,waitForChange:false})
      if(snapshot.latestTurn?.id===trial && snapshot.latestTurn.status==='closed'){
        const batch = (await readCalls()).slice(from)
        assert.deepEqual(batch.map(r=>r.names.length),counts,model+' '+batch.map(r=>r.names.length))
        const patch = await rpc('relinkChat/read',{sessionId:trialSession,cursor:before.cursor,waitForChange:false})
        assert.deepEqual(patch.changes.filter(p=>'retryWithoutTools' in p).map(p=>p.retryWithoutTools),counts[1]===0?[true,false]:[])
        assert.equal(snapshot.nodes.filter(row=>row.node.kind==='user' && row.node.data.source.rpcId===requestId).length,1)
        assert.equal(snapshot.retryWithoutTools,false)
        assert.equal(snapshot.latestTurn.reason.kind,['retry-fail','retry-schema'].includes(model)?'error':'completed',JSON.stringify(snapshot.latestTurn))
        assert.deepEqual(snapshot.latestTurn.disabledTools,marked?{model,requestId}:undefined,JSON.stringify(snapshot.latestTurn))
        const disabled = marked || counts[0]===0
        const values = await rpc('relinkTools/settings',scope)
        assert.equal(values.web,!disabled && batch[0].names.includes('web_search'))
        assert.equal(values.memory,!disabled && batch[0].names.includes('memory_read'))
        assert.equal(values.forms,!disabled)
        if(disabled) assert.ok((await listRegisteredTools(scope)).every(row=>!row.enabled))
        assert.equal((await rpc('relinkTools/settings',{...scope,modelSelection:{provider:'another',model}})).web,true)
        console.log('Model trial',model,counts)
        return
      }
      await wait(40)
    }
    assert.fail('retry did not settle')
  }
  await checkRetry('retry-explicit',[8,0],true)
  await checkRetry('retry-explicit',[0])
  const pick={roleId:trialRole.id,sessionId:trialSession,includeTools:true,modelSelection:{provider:'fixture',model:'retry-explicit'}}
  await rpc('relinkTools/configure',{...pick,key:'web',enabled:true})
  const onlyWeb=await rpc('relinkTools/settings',pick)
  assert.ok(onlyWeb.web && !onlyWeb.memory && !onlyWeb.forms)
  assert.equal((await rpc('relinkTools/settings',{...pick,roleId:'other'})).web,false)
  await checkRetry('retry-explicit',[2,0],true)
  await checkRetry('talk',[8])
  await checkRetry('retry-generic',[8,0],true)
  await checkRetry('retry-fail',[8,0])
  await checkRetry('retry-schema',[8])
  async function checkRecovery(model, initial) {
    const scope = {...pick,sessionId:trialSession,work:creating,modelSelection:{provider:'fixture',model}}
    const other = () => rpc('relinkTools/settings',{...scope,roleId:'other',work:false})
    await checkRetry(model,[initial,0],true)
    await rpc('relinkTools/configure',{...scope,key:'forms',enabled:true})
    await checkRetry(model,[4])
    assert.equal((await other()).web,false)
    await checkRetry(model,[4,4],false,'badquestion')
    assert.equal((await other()).web,false)
    await checkRetry(model,[4,4],false,'question')
    assert.equal((await other()).web,true)
    await checkRetry(model,[4])
    return scope
  }
  const recovered = await checkRecovery('retry-recover',8)
  trialSession = (await rpc('session/create',{request:{cwd,agentPreset:'relink-create'}})).sessionId
  creating = true
  trial = 0
  await checkRetry('retry-explicit',[0])
  const createCount = (await readCalls()).length
  await rpc('relinkChat/send',{sessionId:trialSession,work:true,role:{...trialRole,workId:'demo',workRoot:cwd},
    requestId:'trial-'+ ++trial,text:'测试创造',modelSelection:{provider:'fixture',model:'talk'}})
  for (let i=0;i<100;i++) {
    const {snapshot}=await rpc('relinkChat/read',{sessionId:trialSession,waitForChange:false})
    if (snapshot.latestTurn?.id===trial && snapshot.latestTurn.status==='closed') break
    await wait(40)
  }
  const tools = (await readCalls())[createCount].names
  assert.ok(tools.includes('write') && tools.includes('web_search'))
  await checkRetry('retry-create',[tools.length,0],true)
  await checkRecovery('retry-recover-create',tools.length)
  assert.equal((await rpc('relinkTools/settings',{...pick,modelSelection:{provider:'fixture',model:'retry-create'}})).web,false)
  async function checkPressure(model, early, enabled) {
    const id = (await rpc('session/create',{request:{cwd}})).sessionId
    const roleId = 'pressure-' + id
    const measure = () => rpc('fixture/measurements',{sessionId:id})
    const before = (await readCalls()).length
    await rpc('relinkMemory/configure', {roleId, enabled, model:{provider:'fixture',model:'organize'}})
    const counts = []
    for (let turn=1; turn<=3; turn++) {
      const start = await measure()
      await rpc('relinkChat/send', {
        role:{id:roleId}, sessionId:id, requestId:'pressure-'+turn,
        text:'一起散步'.repeat(turn === 2 && model === 'pressure' ? 8500 : 500),
        modelSelection:{provider:'fixture',model},
        ...(early ? {modelParameters:{'["fixture","talk"]':{compactAt:turn===3 ? 10 : 150000}}} : {}),
      })
      for (let i=0; i<100; i++) {
        const {snapshot} = await rpc('relinkChat/read',{sessionId:id,waitForChange:false})
        if (snapshot.latestTurn?.id === turn && snapshot.latestTurn.status === 'closed') break
        assert.ok(i < 99, 'pressure turn did not settle')
        await wait(40)
      }
      counts.push(await measure() - start)
    }
    const batch = (await readCalls()).slice(before)
    assert.deepEqual(batch.map(r=>r.compact), [false,false,true,false])
    assert.equal(batch[2].names.includes('submit_compaction'), enabled)
    assert.equal(batch[2].model, enabled ? 'organize' : model)
    assert.equal((await rpc('relinkMemory/core',{roleId})).revision, enabled ? 1 : 0)
    assert.equal((await rpc('relinkMemory/archive',{roleId,path:''})).names.length, enabled ? 1 : 0)
    assert.deepEqual(counts, early ? [0,1,3] : [0,1,4])
    console.log('Compression', {model,early,enabled,counts})
    return id
  }
  const compressed = await checkPressure('talk',true,true)
  await checkPressure('pressure',false,true)
  await checkPressure('talk',true,false)
  const prior = await rpc('relinkMemory/summary',{sessionId:compressed})
  assert.match(prior.text,/上一段/)
  await instance.stop()
  const { readLocalHistory } = await import('./local-history.mjs')
  const [cold, retry] = await readLocalHistory(join(home, 'sessions'), [compressed, edited.sessionId])
  assert.equal(cold.snapshot.latestTurn.status, 'closed')
  assert.equal(cold.snapshot.nodes.filter(row => row.node.kind === 'compaction').length, 1)
  assert.deepEqual(retry.snapshot.nodes.find(row => row.node.kind === 'user').node.data.content.map(part => part.text),
    [sent[0], '\n改过的第二条'])
  instance=boot()
  rpc=await connect(instance)
  assert.deepEqual(await rpc('relinkMemory/summary',{sessionId:compressed}),prior)
  assert.equal((await rpc('relinkTools/settings',pick)).web,false)
  const restored = await rpc('relinkTools/settings',recovered)
  assert.ok(restored.forms && !restored.web && !restored.memory)
  assert.equal((await rpc('relinkTools/settings',{...recovered,roleId:'other'})).web,true)
  const pref = (await rpc('settings/describe',{})).namespaces.find(n=>n.ns==='relink-model-preferences')
  await rpc('settings/mutate',{ns:pref.ns,expectedRevision:pref.revision,ops:[{op:'unset',path:['providers','fixture']}]})
  assert.equal((await rpc('relinkTools/settings',pick)).web,true)
  assert.equal((await rpc('relinkTools/settings',recovered)).web,true)
  assert.equal((await rpc('relinkChat/read',{sessionId:forked,waitForChange:false})).review,null)
  await checkScope(forked,{role:workRole,work:true},true,false)
  await assert.rejects(rpc('relinkMemory/compact',{sessionId:forked,roleId:role.id,requestId:'restored-compact'}),/创造记录/)
  const resumeRole = {id:'pressure-' + compressed}
  assert.deepEqual(await rpc('relinkMemory/settings',{roleId:resumeRole.id}), {
    enabled:true, tools:true, model:{provider:'fixture',model:'organize'},
  })
  const resumedAt = (await readCalls()).length
  const resumeInput = '压缩之后再说一句'
  await rpc('relinkChat/send', {sessionId:compressed, role:{...resumeRole, ...personal}, modelSelection,
    requestId:'after-compression', text:resumeInput})
  async function afterCompression(sessionId, requestId) {
    for (let i=0; i<100; i++) {
      const {snapshot} = await rpc('relinkChat/read',{sessionId,waitForChange:false})
      if (snapshot.latestTurn?.id === 4 && snapshot.latestTurn.status === 'closed') {
        const last = snapshot.nodes.findLast(row => row.node.kind === 'user').node.data
        assert.equal(last.source.rpcId, requestId)
        assert.equal(last.content[0].text, resumeInput)
        assert.deepEqual(await rpc('relinkMemory/summary',{sessionId}),prior)
        return last.seq
      }
      await wait(40)
    }
    assert.fail('reopened compressed chat did not settle')
  }
  const seq = await afterCompression(compressed,'after-compression')
  const redo = await rpc('relinkMessageActions/restart',{role:{...resumeRole,userPersona:'我是花艺师。'},sessionId:compressed,seq,modelSelection})
  await afterCompression(redo.sessionId, redo.requestId)
  const resumedCalls = (await readCalls()).slice(resumedAt)
  assert.equal(resumedCalls.length,2)
  assert.deepEqual(resumedCalls.map(r => promptText(r).includes('调音师')), [true, false])
  assert.deepEqual(resumedCalls.map(r => promptText(r).includes('花艺师')), [false, true])
  for (const call of resumedCalls) {
    assert.equal(call.compact,false)
    assert.ok(JSON.stringify(call.messages).includes(prior.text))
    assert.equal(JSON.stringify(call.messages).split(resumeInput).length,2)
  }
  assert.equal((await rpc('relinkMemory/core',{roleId:resumeRole.id})).revision,1)
  console.log('Reopened compressed chat: one send and one regeneration reused the summary without writing memory')
  console.log('Restored creator branch: preset, memory and MCP isolation verified after Host restart')
  const restoredPlugins = await builtins()
  assert.equal(restoredPlugins.get('subagent').value.maxDepth,2)
  assert.equal(restoredPlugins.get('agent-loop').value.maxParallelToolCalls,7)
  assert.deepEqual(restoredPlugins.get('subagent-model-selection-settings').value.defaultModel,childRoute)
  await updateBuiltin('subagent-model-selection-settings',{defaultModel:null,enabled:false})
  const auxiliary = {provider:'fixture',model:'title-global'}
  const automatic = (await rpc('models/catalog',{})).auxiliaryAutomatic
  assert.equal(automatic, 'primary')
  await updateBuiltin('auxiliary-model',{model:auxiliary,reasoningEffort:'low'})
  await updateBuiltin('auxiliary-model',{reasoningEffort:null})
  let translatedSessionId
  for (const title of ['title-global','title-test',null]) {
    const enabled = title !== null
    if (title === 'title-test') {
      await updateBuiltin('auxiliary-model-session-title',{model:{provider:'fixture',model:title}})
    }
    await updateBuiltin('relink-session-title',{enabled})
    const start = (await readCalls()).length
    const {sessionId} = await rpc('session/create',{request:{cwd,agentPreset:'relink-chat'}})
    translatedSessionId=sessionId
    await rpc('relinkChat/send',{sessionId,role:trialRole,modelSelection:childRoute,requestId:'title-'+enabled,text:'帮我起一个标题'})
    for(let i=0;i<100;i++) {
      const {snapshot}=await rpc('relinkChat/read',{sessionId,waitForChange:false})
      if(snapshot.latestTurn?.status==='closed' && (!enabled || (await readCalls()).length>=start+2)) break
      await wait(40)
    }
    assert.deepEqual((await readCalls()).slice(start).map(r=>r.model).sort(),enabled?['talk',title]:['talk'])
  }
  await updateBuiltin('auxiliary-model',{model:'automatic',reasoningEffort:null})
  assert.equal((await builtins()).get('auxiliary-model-session-title').value.model.model,'title-test')
  console.log('Global auxiliary model, task override, automatic fallback and independent main chat OK')
  await updateBuiltin('speech-to-text',{defaultProvider:'deepseek-asr',language:'auto'})
  assert.equal((await rpc('speech/catalog',{})).selection.providerId,'deepseek-asr')
  await updateBuiltin('speech-to-text',{defaultProvider:'sensevoice-local',language:'zh'})
  assert.equal((await rpc('speech/catalog',{})).selection.language,'zh')
  await updateBuiltin('text-to-speech',{voice:'tide'})
  const feature=(key,enabled)=>rpc('relinkFeatures/status',{key,enabled})
  assert.equal((await feature('readAloud')).provider.voice,'tide')
  assert.equal((await feature('readAloud')).enabled,true)
  await assert.rejects(feature('readAloud',false))
  assert.equal((await feature('readAloud')).provider.id,'deepseek-tts')
  const mem=()=>rpc('relinkTools/settings',{roleId:'shared'})
  const before=(await mem()).memory
  await feature('memory',false)
  assert.equal((await mem()).memoryEnabled,false)
  assert.equal((await mem()).memory,before)
  await feature('memory',true)
  assert.equal((await mem()).memoryEnabled,true)
  assert.equal((await mem()).memory,before)
  const translate=()=>rpc('relinkFeatures/translate',{parts:['testing'],sessionId:translatedSessionId,locale:'zh'})
  const beforeTranslation=(await readCalls()).length
  assert.deepEqual(await translate(),{})
  await feature('translation',true)
  assert.deepEqual(await translate(),{translations:['bing-zh-Hans-testing']})
  await updateBuiltin('cot-translation',{provider:'google',targetLanguage:'ja'})
  assert.deepEqual(await translate(),{translations:['google-ja-testing']})
  await updateBuiltin('auxiliary-model-translation',{model:childRoute})
  await updateBuiltin('cot-translation',{provider:'llm',targetLanguage:'auto'})
  assert.deepEqual(await translate(),{translations:['一起聊聊']})
  assert.deepEqual(await translate(),{translations:['一起聊聊']})
  await feature('translation',false)
  assert.deepEqual(await translate(),{})
  assert.deepEqual((await readCalls()).slice(beforeTranslation).map(call=>call.model),['talk'])
  console.log('Built-in settings: provider reset, terminal limits, subagent models, loop and title on/off verified')
  console.log('Isolated Host: companion and assistant share tools, automatic and manual memory. Work sessions use role context.')
} catch (error) {
  console.error(log.replace(/https?:\/\/\S+/g, '[url]'))
  throw error
} finally {
  await instance.stop()
  await rm(home, { recursive: true, force: true, maxRetries: 3 })
}

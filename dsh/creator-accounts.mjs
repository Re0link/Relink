import { randomUUID } from 'node:crypto'
import { credentialRef } from '@deepseek-ai/dsh-credentials'
import { z } from 'zod'
import { readWorkPage } from './resource-library.mjs'
import { videoMimes } from './video-containers.mjs'

const kinds = z.enum(['voice','image','video','chat'])
const plain = z.string().min(1).max(160).regex(/^[^\p{Cc}\p{Cf}]+$/u)
const field = z.string().regex(/^[\w.-]{1,64}$/)
const fields = z.record(field,z.string().max(1024))
const payload = z.record(z.string(),z.json())
const spec = z.strictObject({
  accountId:z.uuid(), purpose:plain, method:z.enum(['GET','POST']),
  path:z.string().max(512).regex(/^[A-Za-z0-9_~.-]+(?:\/[A-Za-z0-9_~.-]+)*:?[\w.-]*$/),
  query:fields.optional(), body:payload.optional(), bodyPath:z.string().min(1).max(512).optional(),
  file:z.strictObject({field,resourceId:plain}).optional(),
})
const invalid = {status:'invalid',executed:false}
const unavailable = {status:'unavailable',executed:false}
const conflict = {status:'conflict',executed:false,message:'账号或授权已变化，请重新查询'}
const maxBody = 32768
const confidential = /^(?:api[-_]?key|x[-_]?api[-_]?key|authorization|proxy-authorization|cookie|password|secret|(?:access|refresh|id)[_-]?token|token|credentials?)$/i

function auth(provider) {
  if (provider === 'elevenlabs') return ['xi-api-key','']
  if (provider === 'google') return ['x-goog-api-key','']
  if (provider === 'azure') return ['api-key','']
  if (provider === 'fal') return ['authorization','Key ']
  if (provider === 'deepgram') return ['authorization','Token ']
  if (provider === 'anthropic') return ['x-api-key','']
  if (['openai-compatible','openai','minimax','fish','xai','mistral','gateway','deepinfra',
    'togetherai','fireworks','replicate','luma','alibaba','bytedance','deepseek'].includes(provider)) {
    return ['authorization','Bearer ']
  }
}

function chatAccounts(ctx, only) {
  const settings = new Map(ctx.get('settings').describe().map(row=>[row.ns,row.value]))
  const rows = []
  for (const entry of ctx.get('llm').listConfigurableProviders()) {
    const {provider,settingsNs,settingsPath} = entry
    if (only && provider !== only) continue
    if (!['llm-pi-ai','llm-deepseek'].includes(settingsNs)) continue
    const cfg = settingsPath.reduce((v,k)=>v?.[k],settings.get(settingsNs))
    if (!cfg || cfg.enabled === false || Object.keys(cfg.headers ?? {}).length) continue
    const dedicated = settingsNs === 'llm-deepseek'
    const expected = dedicated ? 'DEEPSEEK_API_KEY' : provider.toUpperCase().replace(/[^A-Z0-9]+/g,'_')+'_API_KEY'
    if (!/^[A-Z_][A-Z0-9_]*$/.test(expected) || (cfg.apiKeyEnv && cfg.apiKeyEnv !== expected)) continue
    const protocol = dedicated ? 'deepseek' : ({
      'openai-completions':'openai','openai-responses':'openai','anthropic-messages':'anthropic',
      'google-generative-ai':'google','azure-openai-responses':'azure',
    })[cfg.api] ?? provider
    rows.push({id:provider, provider, auth:auth(protocol), label:entry.displayName || provider,
      baseURL:cfg.baseURL || entry.defaultBaseURL, ref:credentialRef(expected)})
  }
  return rows
}

function checkedBase(address) {
  try {
    const base = new URL(address)
    if (base.protocol !== 'https:' || base.username || base.password || base.search || base.hash ||
        /[%\\]/.test(base.pathname)) return
    base.pathname = base.pathname.replace(/\/+$/, '') + '/'
    return base.href
  } catch { return }
}

function scan(value, key, depth=0) {
  if (depth > 32) throw Error('depth')
  if (typeof value === 'string' && key && value.includes(key)) throw Error('credential')
  if (!value || typeof value !== 'object') return
  for (const [name, child] of Object.entries(value)) {
    if (confidential.test(name) || (key && name.includes(key)) || name === '__proto__') throw Error('credential')
    scan(child,key,depth+1)
  }
}

async function responseData(response, key) {
  if (response.status===204 || !response.body) return {}
  const parts = []
  let size = 0
  for await (const chunk of response.body) {
    if ((size+=chunk.length)>512*1024) throw Error('limit')
    parts.push(chunk)
  }
  const raw = Buffer.concat(parts).toString('utf8')
  if (!raw.trim()) return {}
  const value = JSON.parse(raw, (_,v,context) =>
    typeof v==='number' && Number.isInteger(v) && !Number.isSafeInteger(v) ? context?.source ?? null : v)
  scan(value,key)
  return value
}

async function prepare(c,args,base,library) {
  const {method,path,query,file,bodyPath} = args
  if (path.split('/').some(s=>s==='.' || s==='..' ||
        /^(?:admin|auth|oauth|api[_-]?keys?|credentials?|secrets?|tokens?|billing|organization|permissions?|webhooks?)$/i.test(s)) ||
      method==='GET' && (file || bodyPath || args.body) || bodyPath && args.body) throw Error('input')
  const url = new URL('./'+path,base)
  if (!url.href.startsWith(base)) throw Error('scope')
  scan(query)
  if (query) url.search = new URLSearchParams(query).toString()
  if (url.href.length > 2048) throw Error('query')
  let body = args.body
  if (bodyPath) {
    if (!bodyPath.endsWith('.json') || bodyPath.split(/[\\/]/).some(p=>p.startsWith('.') || p==='linked')) throw Error('path')
    const input = await readWorkPage(c.turn,bodyPath,maxBody,c.signal)
    body = payload.parse(JSON.parse(input.html))
  }
  scan(body)
  const json = body && JSON.stringify(body)
  if (json && Buffer.byteLength(json)>maxBody) throw Error('size')
  if (!file) return {url:url.href,body:json}
  const source = library()
  const item = source?.selected(c.turn,file.resourceId)
  if (!item?.info.kind || item.info.size>20*1024*1024 || Object.hasOwn(body??{},file.field) ||
      confidential.test(file.field) || confidential.test(file.resourceId)) throw Error('file')
  const values = fields.parse(body??{})
  const current = () => source === library() && item === source.selected(c.turn,file.resourceId)
  if (!current()) throw Error('changed')
  const fd = await source.current(item)
  try {
    const bytes = await fd.readFile({signal:c.signal})
    if (bytes.length!==item.info.size) throw Error('changed')
    const form = new FormData()
    for (const [k,v] of Object.entries(values)) form.set(k,v)
    const ext = file.resourceId.split('.').at(-1)
    const mime = videoMimes[ext] ?? ({mp3:'audio/mpeg',wav:'audio/wav',jpg:'image/jpeg'})[ext] ?? 'image/'+ext
    form.set(file.field,new Blob([bytes],{type:mime}),'media.'+ext)
    return {url:url.href,body:form,current}
  } finally { await fd.close() }
}

// Account lookup runs only on an explicit list request. Tool discovery, streaming
// and ordinary chat turns do not enumerate profiles or read credentials.
export function installAccountAccess(ctx,group,preferences,library,mediaAccounts) {
  const allowed = (c,kind,args) => {
    const p = preferences.forWork(c.turn.work,c.turn.role.id,c.turn.model)
    if (!c.active() || !p.enabled('forms')) return false
    if (!args || (args.method==='GET' && args.path==='models' && !args.query)) return true
    return p.enabled(kind==='chat' ? 'coding' : kind==='voice' ? 'speech' : kind)
  }
  const accounts = group('account','通过已配置账号调用厂商接口，自动鉴权，不提供密钥',
    turn=>preferences.forWork(turn.work,turn.role.id,turn.model).enabled('forms'))
  async function list(c,{kind}) {
    if (!allowed(c,kind)) return unavailable
    let rows
    if (kind==='voice') {
      const result = await c.ask('account.voices',{},true)
      if (result.status!=='applied') return result
      rows = result.data.accounts.filter(p=>/^[a-f0-9]{32}$/.test(p.id)).map(p=>({
        ...p,ref:credentialRef('RELINK_VOICE_'+p.id.toUpperCase()),before:p,
      }))
    } else if (kind==='chat') rows = chatAccounts(ctx)
    else rows = await mediaAccounts?.(kind) ?? []
    const selected = new Map()
    const found = []
    for (const row of rows) {
      const baseURL = checkedBase(row.baseURL)
      const scheme = kind==='chat' ? row.auth : auth(row.provider)
      if (!baseURL || !scheme || !(await ctx.get('credentials').describe(row.ref))?.configured) continue
      const accountId = randomUUID()
      const info = {accountId,kind,label:row.label,provider:row.provider,model:row.model,baseURL}
      const current = kind==='chat' ? ()=>chatAccounts(ctx,row.id).some(v=>v.id===row.id && checkedBase(v.baseURL)===baseURL &&
        v.ref===row.ref && v.auth?.join()===scheme.join()) : row.current ?? (()=>true)
      selected.set(accountId,{info,scheme,ref:row.ref,current,before:row.before})
      found.push(info)
    }
    if (!allowed(c,kind)) return unavailable
    c.state.accounts ??= new Map()
    c.state.accounts.set(kind,selected)
    return {accounts:found}
  }

  async function send(c,args) {
    const selected = [...c.state.accounts?.values() ?? []].find(m=>m.has(args.accountId))
    if (!selected) return unavailable
    const {info,scheme,ref,current,before} = selected.get(args.accountId)
    // Check the account before resolving a key and again after asynchronous reads.
    // A profile edit must never redirect a request that used the old account ID.
    const valid = ()=>!c.signal.aborted && allowed(c,info.kind,args) && selected===c.state.accounts.get(info.kind)
    if (!valid() || !current()) return conflict
    let plan
    try { plan = await prepare(c,args,info.baseURL,library) }
    catch { return invalid }
    if (!valid()) return conflict
    // Voice profiles live on the phone. Check the binding silently, with no approval UI.
    if (before) {
      const check = await c.ask('account.voiceCurrent',{},true,before,c.signal)
      if (check.status!=='applied' || !valid()) return conflict
    }
    const operationId = randomUUID()
    let sent = false
    try {
      const {url,body} = plan
      const key = (await ctx.get('credentials').resolve(ref))?.value
      if (!key || !valid() || !current() || (plan.current && !plan.current())) return conflict
      const [name,prefix] = scheme
      const headers = {[name]:prefix+key,accept:'application/json'}
      if (typeof body==='string') headers['content-type']='application/json'
      sent = true
      const response = await fetch(url,{method:args.method,headers,body,redirect:'error',
        signal:AbortSignal.any([c.signal,AbortSignal.timeout(90000)])})
      if (!response.ok) {
        await response.body?.cancel()
        return {status:'failed',operationId,httpStatus:response.status}
      }
      const data = await responseData(response,key)
      if (valid()) return {status:'applied',operationId,httpStatus:response.status,data}
    } catch {}
    return {status:sent?'unknown':'failed',operationId,executed:sent}
  }
  accounts('list','按 kind 查询本轮可借用的账号。重新查询同类会替换旧编号。',z.strictObject({kind:kinds}),false,list)
  accounts('request','先 account.list。只传相对路径。POST 可选 body 或工作区 bodyPath，file 限本轮媒体。仅返回 JSON。可能计费，未知结果勿重发。',spec,true,send,'none')
  return (c,input) => {
    const parsed = spec.safeParse(input)
    return parsed.success ? send(c,parsed.data) : invalid
  }
}

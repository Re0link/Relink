import assert from 'node:assert/strict'
import { mkdtemp, open, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { Context } from '@deepseek-ai/cordis'
import { installCreatorTools } from './creator-tools.mjs'

const workRoot = await mkdtemp(join(tmpdir(),'creator-accounts-'))
const turn = {requestId:'one',work:true,role:{workId:'w',id:'r',workRoot}}
const agent = {session:{id:'s'}}
const turns = new WeakMap([[agent,turn]])
const tools = new Map()
const off = new Set()
const prefs = {forWork:()=>({enabled:key=>!off.has(key)})}
const voice = {id:'b'.repeat(32),label:'测试配音',provider:'minimax',baseURL:'https://voice.invalid/v1',model:'demo'}
let reads=0, lookups=0, checks=0, call=0, active=true, mediaCurrent=true
let chatBase='https://chat.invalid/api'
const keys = {['RELINK_VOICE_'+voice.id.toUpperCase()]:'secret-voice',DEMO_API_KEY:'secret-chat',
  image:'secret-image',video:'secret-video'}
const services = {
  agentPresets:{composedPreset:()=> 'relink-create'},
  credentials:{
    async describe(ref){ lookups++; return {configured:!!keys[ref]} },
    async resolve(ref){ reads++; return {value:keys[ref]} },
  },
  settings:{describe:()=>[{ns:'llm-pi-ai',value:{demo:{baseURL:chatBase,api:'openai-completions'}}}]},
  llm:{listConfigurableProviders:()=>[{provider:'demo',settingsNs:'llm-pi-ai',settingsPath:['demo']}]},
}
const ctx = new Context()
for (const [name,service] of Object.entries(services)) ctx.provide(name,service)
ctx.provide('tools',{include(source){
  const [tool] = source.getAll(agent)
  tools.set(tool.name,source)
  return ()=>tools.delete(tool.name)
}})
let pluginReviews=0
const review = async (session,request)=>{
  assert.equal(session,'s')
  if (request.tool==='plugin.run') {
    pluginReviews++
    return {status:'approved'}
  }
  assert.equal(request.read,true,'account use must not show an approval UI')
  checks++
  if (request.tool==='account.voices') return {status:'applied',data:{accounts:[voice,
    {...voice,baseURL:'https://user:pass@example.com/'},{...voice,provider:'plugin:unavailable'}]}}
  assert.equal(request.tool,'account.voiceCurrent')
  assert.deepEqual(request.before,voice)
  return {status:active?'applied':'conflict'}
}
const item = {info:{kind:'speech',size:4}}
const source = {selected:(t,id)=>t===turn && id==='demo.wav'?item:null,current:()=>open(join(workRoot,'sample.wav'))}
let compatible = false
const media = kind=>[{provider:compatible?'openai-compatible':kind==='image'?'google':'fal',label:kind,ref:kind,
  baseURL:compatible?'https://media.invalid/v1':'https://media.invalid',current:()=>mediaCurrent}]
const stop = installCreatorTools(ctx,turns,review,()=>null,prefs,()=>source,()=>null,media)
const invoke = (name,args,callId=String(++call))=>tools.get(name).get(name,agent).execute(args,
  {agent,signal:new AbortController().signal,callId})
const action = (capability_id,args,id)=>invoke('relink_call_capability',{capability_id,arguments:args},id)
const list = async kind=>(await action('account.list',{kind})).accounts
const original = globalThis.fetch
const sent = []
let output = ()=>Response.json({id:1})
globalThis.fetch = async (url,options)=>{ sent.push({url,...options}); return output() }
try {
  for (let i=0;i<50;i++) {
    await invoke('relink_list_toolsets',{})
    const {operations} = await invoke('relink_describe_toolset',{toolset_id:'account'})
    assert.deepEqual(operations.map(v=>v.confirmation),['none','none'])
  }
  assert.deepEqual([lookups,checks,reads,sent.length],[0,0,0,0])
  assert.equal(tools.get('relink_call_capability').get('relink_call_capability',{}),undefined)
  const rows = await list('voice')
  assert.equal(rows.length,1)
  assert.doesNotMatch(JSON.stringify(rows),/secret-|RELINK_VOICE_|bbbbbbbb/)
  const accountId = rows[0].accountId
  const args = {accountId,purpose:'离线验证',method:'POST',path:'jobs'}
  const request = (extra,id)=>action('account.request',{...args,...extra},id)
  for (const bad of [{path:'../outside'},{path:'https://other.invalid'},{path:'//evil.invalid'},
    {path:'a/%2e%2e/b'},{path:'admin/keys'},{query:{api_key:'bad'}},{headers:{}},
    {method:'DELETE'},{body:{nested:{authorization:'no'}}},{bodyPath:'../private.json'},
    {file:{resourceId:'other.wav',field:'file'}}]) assert.equal((await request(bad)).status,'invalid')
  active=false
  assert.equal((await request({})).status,'conflict')
  active=true
  off.add('speech')
  assert.equal((await request({})).status,'conflict')
  off.clear()
  assert.deepEqual([reads,sent.length],[0,0])
  await writeFile(join(workRoot,'payload.json'),'{"text":"你好"}')
  const once = ()=>request({bodyPath:'payload.json',query:{mode:'a&b'}},'same-call')
  const results = await Promise.all([once(),once()])
  assert.deepEqual(results[0],results[1])
  assert.equal(results[0].status,'applied')
  assert.deepEqual([reads,sent.length],[1,1])
  assert.equal(sent[0].url,'https://voice.invalid/v1/jobs?mode=a%26b')
  assert.equal(sent[0].headers.authorization,'Bearer secret-voice')
  assert.equal(sent[0].redirect,'error')
  assert.equal(sent[0].body,'{"text":"你好"}')
  await writeFile(join(workRoot,'sample.wav'),'wave')
  assert.equal((await request({file:{resourceId:'demo.wav',field:'audio'},body:{note:'demo'}})).status,'applied')
  assert.equal(await sent[1].body.get('audio').text(),'wave')
  assert.equal(sent[1].body.get('note'),'demo')
  output=()=>Response.json({nested:['secret-voice']})
  assert.equal((await request({})).status,'unknown')
  output=()=>Response.json({api_key:'another-secret'})
  assert.equal((await request({})).status,'unknown')
  output=()=>new Response('secret-voice',{status:429})
  const failed=await request({})
  assert.equal(failed.httpStatus,429)
  assert.doesNotMatch(JSON.stringify(failed),/secret-/)
  assert.equal(sent.length,5)
  await list('voice')
  assert.equal((await request({})).status,'unavailable')
  output=()=>new Response('{"id":9823748972374987293}')
  for (const kind of ['image','video','chat']) {
    const [row]=await list(kind)
    const send=()=>request({accountId:row.accountId,method:'GET',path:'status'})
    assert.equal((await send()).data.id,'9823748972374987293')
    const headers=sent.at(-1).headers
    assert.equal(headers.authorization ?? headers['x-goog-api-key'],
      {image:'secret-image',video:'Key secret-video',chat:'Bearer secret-chat'}[kind])
    if (kind==='chat') chatBase='https://replaced.invalid'
    else mediaCurrent=false
    assert.equal((await send()).status,'conflict')
    mediaCurrent=true
  }
  off.add('forms')
  assert.equal((await action('account.list',{kind:'voice'})).status,'unavailable')
  off.clear()
  const [row]=await list('voice')
  turns.set(agent,{...turn,requestId:'new'})
  assert.equal((await request({accountId:row.accountId})).status,'unavailable')
  assert.deepEqual([reads,sent.length],[8,8])
  const [pluginAccount]=await list('voice')
  let expired
  const release=ctx.get('relinkCreator').attach('demo',{
    id:'studio',operations:[{
      id:'run',description:'test',write:true,parameters:{type:'object',properties:{}},
      output:{type:'object',properties:{status:{type:'string'}}},
      async execute(_,options){
        expired=()=>options.request({...args,accountId:pluginAccount.accountId})
        return {status:(await expired()).status}
      },
    }],
  })
  const plugin=await action('plugin:demo:studio.run',{})
  assert.equal(plugin.data.status,'applied')
  assert.equal(pluginReviews,1)
  assert.equal((await expired()).status,'conflict')
  release()
  assert.equal((await action('plugin:demo:studio.run',{})).status,'unavailable')
  assert.deepEqual([reads,sent.length],[9,9])
  off.add('creator')
  off.add('coding')
  off.add('image')
  assert.equal((await action('role.read',{})).status,'unavailable')
  assert.equal((await action('settings.read',{})).status,'unavailable')
  compatible = true
  const [only] = await list('image')
  const lookup = {accountId:only.accountId,method:'GET',path:'models',purpose:'查模型'}
  assert.equal((await request({...lookup,method:'POST'})).status,'conflict')
  assert.equal((await request({...lookup,path:'other'})).status,'conflict')
  output=()=>Response.json({data:[{id:'nai-diffusion-4-5-full'}]})
  const query=()=>action('account.request',lookup,'models')
  const found = await Promise.all([query(),query()])
  assert.equal(found[0].data.data[0].id,'nai-diffusion-4-5-full')
  assert.doesNotMatch(JSON.stringify(found),/secret-/)
  assert.equal(sent.at(-1).url,'https://media.invalid/v1/models')
  assert.equal(sent.at(-1).headers.authorization,'Bearer secret-image')
  assert.deepEqual([reads,sent.length],[10,10])
  off.add('forms')
  off.delete('creator')
  assert.equal((await action('account.request',lookup)).status,'unavailable')
  assert.equal((await action('account.list',{kind:'image'})).status,'unavailable')
  assert.deepEqual([reads,sent.length],[10,10])
  console.log('50 discoveries: 0 credential reads. Duplicate call: 1 credential read, 1 mock request. No approval UI.')
} finally {
  globalThis.fetch=original
  await stop()
  await rm(workRoot,{recursive:true,force:true})
}

import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { Context } from '@deepseek-ai/cordis'
import { mkdtemp, mkdir, rm, writeFile, readFile, readdir } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { provideMediaServices } from './index.js'
import { installPortraitTools } from './portrait-tools.mjs'

const requireBase = createRequire(import.meta.resolve('@deepseek-ai/dsh-base'))
const { ToolsService } = requireBase('@deepseek-ai/dsh-tools')
const { NativeToolRegistry, ToolStep } = requireBase('@deepseek-ai/dsh-tools/pipeline')
const ctx = new Context()
ctx.provide('systemPrompt', { tools() {} })
const tools = new ToolsService(ctx)
const detach = tools.setRoot(new NativeToolRegistry())
const routes = new Map()
ctx.provide('connection', { fetch: { register(route) {
  assert(!routes.has(route.path))
  routes.set(route.path, route)
  return () => { routes.delete(route.path) }
} } })
const agent = {session:{id:'room'}}
ctx.provide('agents', {get:()=>agent})
const turns = new WeakMap()
const root = await mkdtemp(join(tmpdir(),'portrait-tools-'))
const dir = join(root,'resources')
const signal = new AbortController().signal
const reviews = []
let library, release
try {
  const host = await ctx.plugin({name:'portrait',inject:['tools','agents','connection'],apply(owner) {
    library = provideMediaServices(owner,turns,{},dir,{forWork:()=>({media:new Set()})})
    release = installPortraitTools(owner,turns,async (session,data,until)=>{
      assert.equal(session,'room')
      assert.equal(data.roleId,'owner')
      reviews.push(data)
      if(data.read) return {status:'applied',data:{name:data.draft.role ?? '当前'}}
      if(data.draft.resourceId) assert.equal((await readFile(join(dir+'-chat',data.draft.resourceId))).length,8)
      if(data.draft.action === 'removeClip') return {status:'rejected'}
      if(data.draft.action === 'crop') return new Promise(resolve=>until.addEventListener('abort',()=>resolve('cancelled')))
      return {status:'applied'}
    },()=>library)
  }})
  await mkdir(join(dir,'upload-a'),{recursive:true})
  const clips = {webm:'1a45dfa300000000',mkv:'1a45dfa300000000',mp4:'0000001866747970',
    mov:'0000000877696465',m4v:'0000001866747970'}
  for (const [ext,header] of Object.entries(clips))
    await writeFile(join(dir,'upload-a','idle.'+ext),Buffer.from(header,'hex'))
  await writeFile(join(dir,'upload-a','invalid.mov'),Buffer.from('notvideo'))
  await writeFile(join(dir,'upload-a','face.png'),Buffer.from('89504e470d0a1a0a','hex'))
  const capture = () => ToolStep.capture(tools,agent).declarations.find(t=>t.name==='relink_portrait')
  assert(!capture())
  const run = (args,callId='one',s=signal) => tools.get('relink_portrait',agent).execute(args,{agent,callId,signal:s})
  for (const work of [false,true]) {
    turns.set(agent,{requestId:String(work),role:{id:'owner',workId:work?'work':undefined},work})
    const first=capture()
    assert(first)
    for(let i=0;i<50;i++) assert.equal(capture(),first)
    assert.equal(reviews.length,0)
    assert(!tools.get('relink_resources',agent))
    const videos=(await run({action:'resources',type:'video'})).items
    const video=videos.find(v=>v.resourceId.endsWith('.webm')).resourceId
    const photo=(await run({action:'resources',type:'image'})).items[0].resourceId
    const clip={action:'setClip',role:'另一个角色',resourceId:video,slot:'idle',startMs:1000,zoom:2}
    assert.equal((await run({...clip,resourceId:'0'.repeat(32)+'.mp4'},'bad')).status,'invalid')
    const pair=await Promise.all([run(clip),run(clip)])
    assert.equal(pair[0].status,'applied')
    assert.deepEqual(pair[0],pair[1])
    assert.deepEqual(reviews.map(x=>x.tool),['portrait.read','portrait.apply'])
    assert.equal(reviews[1].draft.role,clip.role)
    assert.equal(reviews[1].workId,work?'work':undefined)
    assert.equal(videos.length,6)
    for (const {resourceId,name} of videos) {
      const result=await run({...clip,resourceId},resourceId)
      if (name === 'invalid.mov') assert.equal(result.status,'invalid')
      else {
        assert.equal(result.status,'applied',JSON.stringify({result,name}))
        assert(reviews.at(-1).draft.resourceId.endsWith('.'+resourceId.split('.').at(-1)))
      }
    }
    assert.deepEqual(await readdir(dir+'-chat'),[])
    assert.equal((await run({action:'avatar',resourceId:photo},'self')).status,'applied')
    assert.equal(reviews.at(-1).draft.role,'当前')
    assert.equal((await run({action:'removeClip',slot:'idle'},'remove')).status,'rejected')
    const stop = new AbortController()
    const result = run({action:'crop',slot:'idle',zoom:2},'crop',stop.signal)
    await new Promise(resolve=>setImmediate(resolve))
    stop.abort()
    assert.equal((await result).status,'cancelled')
    reviews.length=0
  }
  await release()
  assert(!capture())
  await host.dispose()
  console.log('OK: chat and work, 50 stable captures each, 0 eager reads, 1 write per repeated call, cancel and unload')
} finally {
  detach()
  await rm(root,{recursive:true,force:true,maxRetries:3})
}

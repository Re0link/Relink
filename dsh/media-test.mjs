import { installCreatorChoices } from './creator-choices.mjs'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createRequire } from 'node:module'
import { Context } from '@deepseek-ai/cordis'
import { mkdtemp, mkdir, rm, writeFile, readFile, readdir, lstat } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { voiceProfile, installVoiceOutput } from './voice-output.mjs'
import { provideMediaServices } from './index.js'
import { installRichMessages } from './rich-messages.mjs'
import { installStickers } from './stickers.mjs'
import { installCreatorTools } from './creator-tools.mjs'
import * as offline from './examples/offline-media/index.js'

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
const agent = {}
ctx.provide('agents', { get: id => id === 'room' ? agent : undefined })
const turn = { requestId: 'r1', richMessages: { requestId: 'r1', cards: new Map() } }
const turns = new WeakMap([[agent, turn]])
const dir = await mkdtemp(join(tmpdir(), 'media-service-'))
const root = join(dir, 'resources')
const signal = new AbortController().signal
const invoke = (name, args, callId = name) => tools.get(name, agent).execute(args, { agent, signal, callId })
const read = (id, headers) => routes.get('/api/relinkMedia/resource').fetch(new Request('http://local/?id=' + id, { headers }))
const rpc = async (method, args) => (await (await routes.get('/api/' + method).fetch(new Request('http://local/', {
  method: 'POST', body: JSON.stringify({ type: 'client-request', rpcId: 't', method, payload: { args } }),
}))).json()).result
const network = globalThis.fetch
let requests = 0
globalThis.fetch = () => { requests++; throw new Error('Unexpected network') }
try {
  const preferences = { forWork() { return this }, media: new Set(['image', 'video', 'speech', 'space']), enabled(key) { return this.media.has(key) } }
  let library
  const host = await ctx.plugin({ name: 'media', inject: ['tools', 'agents', 'connection'], apply(owner) {
    library = provideMediaServices(owner, turns, {}, root, preferences)
  } })
  assert(ctx.get('relinkMedia'))
  assert(!tools.get('generate_image', agent))
  assert.equal((await invoke('relink_resources', {})).total, 0)
  const plugin = await ctx.plugin(offline)
  const serviceId = 'demo.offline'
  assert.equal((await invoke('list_services', {})).services[0].id, serviceId)
  assert(!tools.get('generate_image', {}))
  let checks = 0, calls = 0
  const probe = { id: 'probe', label: 'test', capabilities: ['image'],
    available() { checks++; return true },
    generate() { calls++; throw new Error('private details') } }
  const remove = ctx.get('relinkMedia').register(probe)
  assert.throws(() => ctx.get('relinkMedia').register(probe))
  const capture = () => ToolStep.capture(tools, agent).declarations.find(t => t.name === 'generate_image')
  const first = capture()
  for (let i = 0; i < 50; i++) assert.equal(capture(), first)
  assert.equal(checks, 1)
  const previousGenerate = tools.get('generate_image',agent)
  preferences.media = new Set(['video'])
  assert.match((await previousGenerate.execute({serviceId:'probe'}, {agent,signal,callId:'disabled'})).error,/「＋」→「工具箱」→「更多工具」→「图片生成」/)
  for (let i = 0; i < 50; i++) assert.equal(capture(), undefined)
  assert.equal(checks, 2)
  assert.ok(tools.get('generate_video', agent))
  assert.ok(!tools.get('relink_publish_space', agent))
  assert.deepEqual((await invoke('list_services', {})).services.map(s => s.capabilities), [['video']])
  preferences.media = new Set()
  assert.ok(!tools.get('list_services', agent))
  assert.ok(!tools.get('relink_resources', agent))
  preferences.media = new Set(['image', 'video', 'speech', 'space'])
  assert.equal(capture(), first)
  assert.equal(calls, 0)
  const invokeProbe = () => invoke('generate_image', { purpose: 'final', serviceId: 'probe', prompt: 'test' }, 'probe1')
  const errors = await Promise.all([invokeProbe(), invokeProbe()])
  assert.equal(calls, 1)
  assert(!errors[0].ok && !errors[0].error.includes('private'))
  remove()
  assert.equal((await invokeProbe()).ok, false)
  const image = () => invoke('generate_image', { purpose: 'final', serviceId, prompt: '晚霞' })
  const [png, same] = await Promise.all([image(), image()])
  assert(png.ok, JSON.stringify(png))
  assert.deepEqual(png, same)
  const video = await invoke('generate_video', { purpose: 'final', serviceId, prompt: '镜头缓慢推近', referenceId: png.resourceId })
  assert(video.ok, JSON.stringify(video))
  const fragment = await read(video.resourceId, { range: 'bytes=4-7' })
  assert.equal(fragment.status, 206)
  assert.equal(await fragment.text(), 'ftyp')
  assert.equal((await read(video.resourceId, { range: 'bytes=999999999-' })).status, 416)
  const outputs = [png, video]
  if (process.platform === 'win32') outputs.push(await invoke('generate_speech', { purpose: 'final', serviceId, text: '你好，这是一段本地合成的声音。' }))
  assert.equal((await read('../outside')).status, 404)
  for (const result of outputs) {
    assert(result.ok, JSON.stringify(result))
    const response = await read(result.resourceId)
    assert.equal(response.headers.get('content-type'), result.mime)
    const bytes = new Uint8Array(await response.arrayBuffer())
    assert.equal(bytes.length, result.size)
    if (process.env.RELINK_DEMO_OUT) {
      await mkdir(process.env.RELINK_DEMO_OUT, { recursive: true })
      await writeFile(join(process.env.RELINK_DEMO_OUT, 'sample.' + result.resourceId.split('.')[1]), bytes)
    }
  }
  const granted = new Set(['forms','cards'])
  const choicesAccess = {
    forWork: () => ({enabled: key => granted.has(key)}),
    enabledForAgent: (_, key) => granted.has(key),
  }
  const rich = await installRichMessages({ tools, connection: ctx.get('connection'), agents: ctx.get('agents') }, turns, join(dir, 'cards'), choicesAccess)
  const removeChoices = installCreatorChoices({tools}, turns, undefined, choicesAccess)
  assert.equal(turn.generatedMedia.size, outputs.length)
  for (const result of outputs) assert.equal(turn.generatedMedia.get(result.marker.slice(5,-1)).options[0], result.resourceId)
  await rpc('relinkRich/setEnabled', { enabled: true })
  const choiceCapture = () => ToolStep.capture(tools,agent).declarations.find(t=>t.name==='relink_choices')
  const full = choiceCapture()
  assert.ok(full.parameters.properties.kind.enum.includes('image'))
  granted.delete('cards')
  const basic = choiceCapture()
  assert.equal(basic, full)
  assert.deepEqual(basic.parameters.properties.kind.enum,['reply','form','model-key','image','avatar','cover','video','speech','voice'])
  for(let i=0;i<50;i++) assert.equal(choiceCapture(),basic)
  granted.delete('forms')
  for(let i=0;i<50;i++) assert.equal(choiceCapture(),undefined)
  assert.equal(tools.get('relink_choices',agent),undefined)
  await assert.rejects(full.execute({kind:'reply',title:'测试',options:['甲','乙']},{agent,signal,callId:'disabled'}),/开启创作辅助/)
  granted.add('forms')
  granted.add('cards')
  for(let i=0;i<50;i++) assert.equal(choiceCapture(),full)
  const choose = (kind, options, id = kind) => invoke('relink_choices', { kind, title: '选一个', options }, id)
  const resolve = async (marker, requestId = 'r1') => (await rpc('relinkRich/resolve',
    { sessionId: 'room', requestId, id: marker.slice(5, -1) })).value.message
  const replies = ['读一本书', '一起散步']
  const quick = () => invoke('relink_choices', { kind:'reply', title: '想做什么？', options: replies }, 'quick')
  const reply = await quick()
  assert.deepEqual(await quick(), reply)
  assert.deepEqual((await resolve(reply.marker)).options, replies)
  assert.equal(await resolve(reply.marker, 'wrong'), undefined)
  await assert.rejects(choose('reply', ['only one'], 'invalid-reply'))
  await assert.rejects(choose('image', [video.resourceId], 'wrong'))
  await assert.rejects(choose('avatar', ['a'.repeat(32) + '.png'], 'fake'))
  const cards = { avatar: [png.resourceId], image: [png.resourceId], video: [video.resourceId], voice: [] }
  if (outputs.length > 2) cards.speech = [outputs[2].resourceId]
  for (const [kind, ids] of Object.entries(cards)) {
    const { marker } = await choose(kind, ids)
    const card = await resolve(marker)
    assert.equal(card.kind, kind)
    assert.equal(card.type, ['avatar','voice'].includes(kind) ? 'choices' : 'media')
    assert.deepEqual(card.options, ids)
  }
  const previews = []
  for (let i = 0; i < 4; ++i) {
    const preview = await invoke('generate_image', { serviceId, purpose: 'preview', prompt: '头像' + i }, 'avatar' + i)
    assert.equal(preview.inLibrary, false)
    previews.push(preview.resourceId)
  }
  assert.equal((await invoke('relink_resources', { type: 'image', refresh: true })).total, 1)
  const compare = ctx.get('relinkMedia').register({ id: 'preview-ref', label: 'preview', capabilities: ['image'],
    generate({ image }) { return { bytes: image.bytes, ext: 'png' } } })
  const fromPreview = await invoke('generate_image', { serviceId: 'preview-ref', purpose: 'preview',
    prompt: '变体', referenceId: previews[1] }, 'preview-ref')
  assert.equal(fromPreview.inLibrary, false)
  compare()
  const avatarCard = await choose('avatar', previews, 'preview-card')
  assert.deepEqual((await resolve(avatarCard.marker)).options, previews)
  assert.equal((await read(previews[0])).status, 200)
  assert.equal((await invoke('generate_image', { serviceId, prompt: '缺用途' }, 'missing-purpose')).ok, false)
  assert.equal((await invoke('generate_image', { serviceId, purpose: 'final', prompt: '头像0' }, 'avatar0')).ok, false)
  const original = Buffer.from(await (await read(png.resourceId)).arrayBuffer())
  for (const name of ['one', 'two', 'hidden']) {
    await mkdir(join(root, 'upload-' + name))
    await writeFile(join(root, 'upload-' + name, name + '.png'), original)
  }
  const work = join(dir, 'work')
  await mkdir(work)
  await writeFile(join(work, '.secret'), 'private')
  await writeFile(join(work, 'note.txt'), '工作区记录')
  turn.work = true
  turn.role = { workRoot: work, workId: 'demo' }
  const hidden = await lstat(join(root, 'upload-hidden', 'hidden.png'), { bigint: true })
  await writeFile(join(root, 'index.json'), JSON.stringify({
    'upload-one': { name: '春天', pin: true },
    'upload-hidden': { hidden: hidden.mtimeNs / 1000n + ':' + hidden.size },
  }))
  const browse = args => invoke('relink_resources', args)
  const page = await browse({ type: 'image', refresh: true })
  assert.equal(page.total, 3)
  assert.equal(page.items[0].name, '春天')
  assert(!JSON.stringify(page).includes(dir))
  const ids = page.items.filter(i => i.resourceId !== png.resourceId).map(i => i.resourceId)
  assert.equal(ids.length, 2)
  assert.equal((await read(ids[0])).status, 404)
  const { marker } = await choose('image', ids, 'library')
  assert.deepEqual((await resolve(marker)).options, ids)
  for (const id of ids) assert.deepEqual(Buffer.from(await (await read(id)).arrayBuffer()), original)
  assert.deepEqual((await browse({ query: '春天' })).items.map(item => item.resourceId), [ids[0]])
  const gallery = {kind:'image',title:'选哪张？',options:ids,replies:['第一张','第二张']}
  const selected = await invoke('relink_choices',gallery,'gallery')
  assert.deepEqual((await resolve(selected.marker)).replies,gallery.replies)
  await assert.rejects(invoke('relink_choices',{...gallery,replies:['第一张']},'mismatch'),/回复/)
  assert.equal((await browse({type:'file'})).total, 0)
  turns.set(agent,{requestId:'chat-files',work:false,role:{id:'chat',workRoot:work}})
  const chatNotes = await browse({workspace:true,type:'file'})
  assert.equal(chatNotes.total,1)
  assert.equal((await browse({resourceId:chatNotes.items[0].resourceId})).text,'工作区记录')
  turns.set(agent,turn)
  const notes = await browse({ workspace: true, type: 'file' })
  assert.equal(notes.total, 1)
  assert.equal((await browse({ resourceId: notes.items[0].resourceId })).text, '工作区记录')
  assert((await browse({ resourceId: '../outside' })).error)
  await writeFile(join(work, 'another.txt'), '新增')
  for (let i = 0; i < 50; i++) assert.equal((await browse({ workspace: true, type: 'file' })).total, 1)
  assert.equal((await browse({ workspace: true, type: 'file', refresh: true })).total, 2)
  const extra = join(dir, 'extra')
  await mkdir(extra)
  turn.role.workDirectories = JSON.stringify([extra])
  for (let i = 0; i < 21; i++) await writeFile(join(extra, 'part-' + i + '.txt'), String(i))
  const firstPage = await browse({ workspace: true, type: 'file', query: 'part-', refresh: true })
  assert.equal(firstPage.total, 21)
  assert.equal(firstPage.nextOffset, 20)
  const lastPage = await browse({ workspace: true, type: 'file', query: 'part-', offset: firstPage.nextOffset })
  assert.equal(lastPage.items.length, 1)
  assert.equal(new Set([...firstPage.items, ...lastPage.items].map(item => item.resourceId)).size, 21)
  const other = {}
  turns.set(other, { requestId: 'other', richMessages: { requestId: 'other', cards: new Map() } })
  assert.equal((await tools.get('relink_resources', other).execute({ type: 'file' }, { agent: other, signal })).total, 0)
  await assert.rejects(tools.get('relink_choices', other).execute({ kind: 'image', title: '旧图', options: ids },
    { agent: other, signal, callId: 'old' }))
  await writeFile(join(work, 'space.html'), '<html>unpublished</html>')
  assert.equal((await browse({ type: 'space', refresh: true })).total, 0)
  await mkdir(join(work, '作品'))
  const web = join(work, '作品', '我的小屋.htm')
  await writeFile(web, '<html>first</html>')
  const icon = '<svg viewBox="0 0 64 64"><circle cx="32" cy="32" r="28" fill="#673AB7"/></svg>'
  const publish = path => invoke('relink_publish_space', { title: '小屋', path, icon })
  assert((await publish('../secret')).error)
  const created = await publish('作品/我的小屋.htm')
  assert(created.ok, JSON.stringify(created))
  const inbox = join(dir, 'spaces', 'incoming')
  const spaceRevision = (await readdir(inbox)).find(file => file.endsWith('.html')).split('.')[1]
  assert.equal(await readFile(join(inbox,spaceRevision + '.icon'),'utf8'),icon)
  const spaces = await browse({ type: 'space' })
  assert.equal(spaces.total, 1)
  assert.equal(spaces.items[0].name, '小屋')
  await writeFile(web, '<html>second</html>')
  assert.equal((await browse({ resourceId: spaces.items[0].resourceId })).text, '<html>first</html>')
  assert.equal((await publish('作品/我的小屋.htm')).spaceId, created.spaceId)
  const updated = await browse({ type: 'space' })
  assert.equal(updated.total, 1)
  assert.equal((await browse({resourceId: updated.items[0].resourceId})).text, '<html>second</html>')
  assert.equal((await read(previews[3])).status, 200)
  const shared = await tools.get('relink_resources', other).execute({ type: 'space', refresh: true }, { agent: other, signal })
  assert.equal(shared.total, 1)
  const inline = await tools.get('relink_publish_space', other).execute({ title: '待办', html: '<html>plan</html>' },
    { agent: other, signal, callId: 'publish' })
  assert(inline.ok)
  assert.equal(inline.status,'submitted')
  assert.equal(inline.inLibrary,undefined)
  assert.equal((await browse({ type: 'space', refresh: true })).total, 2)
  turn.role.id = 'current'
  turns.set(agent, { requestId:'r1', work:turn.work, role:turn.role, richMessages:{requestId:'r1',cards:new Map()}})
  agent.session = {id:'room'}
  const owner = {tools,connection:ctx.get('connection'),agents:ctx.get('agents'),
    get:()=>({composedPreset:()=> 'relink-create'})}
  const stickers = await installStickers(owner,turns,join(dir,'stickers'))
  let reviews = 0, writes = 0
  preferences.media.add('creator')
  const releaseCreator = installCreatorTools(owner,turns,async (session,request)=>{
    assert.equal(session,'room')
    assert.equal(request.roleId,'current')
    reviews++
    if (request.tool === 'font.list') return {status:'applied',data:{version:1,installed:{happy:'站酷快乐体'},downloads:{wenkai:{}}}}
    if (request.tool.startsWith('font.')) {
      assert.equal(request.before.version,1)
      if (request.tool==='font.import') assert.match(request.draft.hash,/^[a-f0-9]{64}$/)
      return {status:'applied'}
    }
    if (request.tool === 'role.read') return {status:'applied',data:{roleId:'current',description:'{{char}}'}}
    if (request.tool === 'role.patch') {
      writes++
      assert.equal(request.before.description,'{{char}}')
      return {status:'applied'}
    }
    if (request.tool==='card.save') {
      const result = await rpc('relinkRich/saveTemplate',request.draft)
      return {status:'applied',id:result.value.template.id}
    }
    if (request.tool==='card.setEnabled') {
      assert.equal((await rpc('relinkRich/setTemplateActive',request.draft)).ok,true)
      return {status:'applied'}
    }
    return {status:'approved'}
  },()=>rich,preferences,()=>library,()=>stickers)
  const action = (capability_id, args, key=capability_id) => invoke('relink_call_capability',{capability_id,arguments:args},key)
  const declaration = tools.get('relink_call_capability',agent)
  for (let i=0;i<50;i++) assert.equal(tools.get('relink_call_capability',agent),declaration)
  assert.equal(reviews,0)
  assert(!tools.get('relink_call_capability',other))
  const edit = {roleId:'current',expectedRevision:(await action('role.read')).revision,changes:{opening:'问好'}}
  assert.equal((await action('role.patch',{...edit,roleId:'other'},'wrong')).status,'conflict')
  const pair = await Promise.all([action('role.patch',edit),action('role.patch',edit)])
  assert.deepEqual(pair,[{status:'applied'},{status:'applied'}])
  assert.equal(writes,1)
  assert.equal((await action('role.patch',edit,'old')).status,'conflict')
  const fontRevision = async()=> (await action('font.list')).revision
  const selectFont={expectedRevision:await fontRevision(),changes:{ui:'happy',chat:'inherit'}}
  assert.equal((await action('font.apply',selectFont)).status,'applied')
  assert.equal((await action('font.apply',selectFont,'stale-font')).status,'conflict')
  const getFont={expectedRevision:await fontRevision(),target:'both',id:'wenkai'}
  assert.equal((await action('font.download',{...getFont,url:'http://example.com'},'bad-url')).status,'invalid')
  assert.equal((await action('font.download',getFont)).status,'applied')
  await writeFile(join(work,'hand.ttf'),Buffer.alloc(20))
  const importFont={expectedRevision:await fontRevision(),target:'reply',path:'hand.ttf'}
  assert.equal((await action('font.import',{...importFont,path:'../hand.ttf'},'outside-font')).status,'unavailable')
  assert.equal((await action('font.import',importFont)).status,'applied')
  const templateDraft={name:'创作',description:'测试',html:'<html>初稿</html>'}
  const createdCard = await action('card.save',templateDraft)
  const savedCard = await action('card.read',{id:createdCard.id})
  assert.equal(savedCard.html,templateDraft.html)
  const updateCard = {...templateDraft,id:createdCard.id,expectedRevision:savedCard.revision,html:'<html>新稿</html>'}
  assert.equal((await action('card.save',updateCard,'second')).status,'applied')
  assert.equal((await action('card.save',updateCard,'stale')).status,'conflict')
  assert.equal((await rpc('relinkRich/saveTemplate',updateCard)).ok,false)
  assert.equal((await rpc('relinkRich/setTemplateActive',{id:createdCard.id,active:false,expectedRevision:savedCard.revision})).ok,false)
  assert.match((await invoke('relink_rich_card',{templateId:createdCard.id,title:'来看看'})).marker,/富消息/)
  {
  const templateId=createdCard.id
  for (const active of [false,true]) {
    const current = await action('card.read',{id:templateId})
    const change = {id:templateId,active,expectedRevision:current.revision}
    assert.equal((await action('card.setEnabled',change,'toggle-'+active)).status,'applied')
    assert.equal((await action('card.read',{id:templateId})).active,active)
  }
  const long = {...updateCard,expectedRevision:(await action('card.read',{id:templateId})).revision,
    html:'<html>'+'雨🌧'.repeat(9000)+'</html>'}
  assert.equal((await action('card.save',long,'long')).status,'applied')
  const readPage = result => invoke('relink_call_capability',{result})
  const firstPage = await action('card.read',{id:templateId})
  const beforePages = reviews
  assert.ok(firstPage.result)
  const sourceTurn=turns.get(agent)
  turns.set(agent,{...sourceTurn,requestId:'isolated'})
  assert.equal((await readPage(firstPage.result)).status,'unavailable')
  turns.set(agent,sourceTurn)
  const middle = await readPage(firstPage.result)
  assert.equal((await readPage(firstPage.result)).status,'unavailable')
  const last = await readPage(middle.result)
  assert.equal(JSON.parse(firstPage.content+middle.content+last.content).html,long.html)
  assert.equal(reviews,beforePages)
  }
  await writeFile(join(work,'happy.png'),original)
  const [picked] = (await browse({workspacePath:'happy.png'})).items
  assert.equal((await resolve((await choose('cover',[picked.resourceId])).marker)).kind,'cover')
  const savedFile = await action('resource.import',{resourceId:picked.resourceId})
  assert.equal(savedFile.status,'applied')
  assert.equal((await browse({query:'happy.png'})).items[0].resourceId,savedFile.data.resourceId)
  const stickerFolder = (await action('sticker.createFolder',{name:'表情'})).data
  const savedSticker = (await action('sticker.import',{resourceId:savedFile.data.resourceId,folderId:stickerFolder.id})).data
  assert.equal(savedSticker.folderId,stickerFolder.id)
  assert.equal((await action('sticker.rename',{id:savedSticker.id,name:'开心'})).data.name,'开心')
  assert.equal((await action('sticker.move',{id:savedSticker.id,folderId:null})).data.folderId,undefined)
  assert.equal((await action('sticker.list')).items[0].name,'开心')
  assert.equal(stickers.forCreator('other').handlers.catalog().value.items.length,0)
  await rm(library.selected(turns.get(agent),savedFile.data.resourceId).path)
  await releaseCreator()
  await stickers.dispose()
  assert(!tools.get('relink_call_capability',agent))
  console.log('Creator: 51 lookups, no reviews until called, 1 write for 2 calls. Card conflict, files, sticker isolation passed.')
  turns.set(agent, { requestId:'r1', work:turn.work, role:turn.role })
  const jpeg = execFileSync(process.env.RELINK_FFMPEG || 'ffmpeg', [
    '-v', 'error', '-i', 'pipe:0', '-frames:v', '1', '-c:v', 'mjpeg', '-f', 'image2pipe', 'pipe:1',
  ], { input: original, windowsHide: true })
  for (const name of ['first', 'second', 'broken']) {
    await mkdir(join(root, 'upload-' + name))
    await writeFile(join(root, 'upload-' + name, 'phone-' + name + '.png'), name === 'broken' ? 'invalid' : jpeg)
  }
  const photos = await browse({ query: 'phone-', refresh: true })
  const photoIds = photos.items.filter(i => !i.name.includes('broken')).map(i => i.resourceId)
  const broken = photos.items.find(i => i.name.includes('broken')).resourceId
  assert.equal(photoIds.length, 2)
  const chat = turns.get(agent)
  const pin = chat.pinResource
  let pins = 0
  chat.pinResource = (...args) => { pins++; return pin(...args) }
  const photoCard = await choose('image', photoIds, 'photos')
  for (let i = 0; i < 50; i++) assert.deepEqual(await choose('image', photoIds, 'photos'), photoCard)
  assert.equal(pins, 2)
  const shown = (await resolve(photoCard.marker)).options
  assert.deepEqual(shown, photoIds.map(id => id.replace('.png', '.jpg')))
  for (const id of shown) {
    const response = await read(id)
    assert.equal(response.headers.get('content-type'), 'image/jpeg')
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), jpeg)
  }
  const partial = await choose('image', [broken, photoIds[1]], 'partial')
  assert.deepEqual((await resolve(partial.marker)).options, [shown[1]])
  assert.equal(partial.skipped.length, 1)
  await assert.rejects(choose('image', [broken], 'invalid'), /无法识别/)
  let referenceCalls = 0
  const unregister = ctx.get('relinkMedia').register({ id: 'ref', label: 'test', capabilities: ['image'],
    generate({ image }) {
      assert.equal(image.mime, 'image/jpeg')
      assert.deepEqual(image.bytes, jpeg)
      referenceCalls++
      return { ext: 'png', bytes: original }
    } })
  const ref = await invoke('generate_image', { purpose: 'final', serviceId: 'ref', prompt: 'test', referenceId: photoIds[0] }, 'ref')
  assert(ref.ok)
  assert.equal(referenceCalls, 1)
  unregister()
  await rm(join(root, 'upload-one'), { recursive: true })
  assert.equal((await read(ids[0])).status, 200)
  assert.equal((await browse({ type: 'image' })).total, 6)
  // Only the chosen workspace image survives in chat after the source goes away.
  const folder = join(work, 'outputs')
  await mkdir(folder)
  const sampleVideos = new Map()
  const photoTurn = turns.get(agent)
  turns.set(agent, { requestId:'r1', work:turn.work, role:turn.role })
  // Exercise real containers through the workspace, rich card and download routes.
  for (const [ext, mime] of Object.entries({webm:'video/webm',mkv:'video/x-matroska',
    mov:'video/quicktime',m4v:'video/x-m4v',mp4:'video/mp4'})) {
    const name = 'clip.' + ext
    const path = join(folder, name)
    execFileSync(process.env.RELINK_FFMPEG || 'ffmpeg', [
      '-v','error','-f','lavfi','-i','color=c=blue:s=64x64:r=5','-frames:v','2',
      '-c:v',ext === 'webm' ? 'libvpx' : 'libx264',path,
    ], {windowsHide:true})
    const source = await readFile(path)
    sampleVideos.set(ext, {source, mime})
    const [item] = (await browse({workspacePath:'outputs/'+name})).items
    const card = await choose('video',[item.resourceId],'clip-'+ext)
    const [id] = (await resolve(card.marker)).options
    await rm(path)
    const response = await read(id)
    assert.equal(response.headers.get('content-type'),mime)
    assert.deepEqual(Buffer.from(await response.arrayBuffer()),source)
    const slice = await read(id,{range:'bytes=4-11'})
    assert.equal(slice.status,206)
    assert.deepEqual(Buffer.from(await slice.arrayBuffer()),source.subarray(4,12))
  }
  console.log('OK: WEBM, MKV, MOV, M4V, MP4 card attachments, exact downloads and range reads')
  turns.set(agent, photoTurn)
  const workPhoto = join(folder, '作品.png')
  await writeFile(workPhoto, original)
  const workspacePath = 'outputs/作品.png'
  for (const path of ['../outside.png', workPhoto, 'linked/other/secret.png', '.private.png', 'note.txt']) {
    assert((await browse({ workspacePath: path })).error)
  }
  const workspacePage = await browse({ workspacePath })
  assert.equal(workspacePage.total, 1)
  const workId = workspacePage.items[0].resourceId
  assert.equal(workspacePage.items[0].source, 'workspace')
  assert.equal((await read(workId)).status, 404)
  assert.equal((await browse({ type: 'image', refresh: true })).total, 6)
  const workCard = await choose('image', [workId], 'workspace-image')
  assert.deepEqual((await resolve(workCard.marker)).options, [workId])
  await writeFile(workPhoto, jpeg)
  const nextId = (await browse({ workspacePath })).items[0].resourceId
  assert.notEqual(nextId, workId)
  const nextCard = await choose('image', [nextId], 'workspace-next')
  const [nextPhoto] = (await resolve(nextCard.marker)).options
  await rm(workPhoto)
  // A final shown from a fresh listing must survive removal before the next output.
  const finalId = ref.resourceId
  const finalPath = join(root, 'media-' + finalId.slice(0, 32), finalId)
  const chatPath = join(root + '-chat', finalId)
  assert.ok((await lstat(chatPath)).isFile())
  const pinsBefore = pins
  await choose('image', [finalId], 'from-library')
  const pinnedFile = await lstat(chatPath, { bigint: true })
  assert.equal(pinnedFile.ino, (await lstat(finalPath, { bigint: true })).ino)
  for (let i = 0; i < 50; i++) await choose('image', [finalId], 'from-library')
  assert.equal((await lstat(chatPath, { bigint: true })).ino, pinnedFile.ino)
  assert.equal(pins - pinsBefore, 1)
  await rpc('relinkRich/setEnabled', { enabled: false })
  granted.delete('cards')
  preferences.media = new Set()
  preferences.enabled = key => key === 'forms' || preferences.media.has(key)
  assert.equal(tools.get('relink_rich_card',agent),undefined)
  assert.equal(tools.get('generate_image',agent),undefined)
  assert.equal(tools.get('relink_publish_space',agent),undefined)
  const mediaBrowser = tools.get('relink_resources',agent)
  assert.deepEqual(mediaBrowser.parameters.properties.type.enum,['image','video','audio'])
  assert.ok((await browse({type:'file'})).error)
  assert.ok((await browse({resourceId:'hidden'})).error)
  assert.ok((await browse({})).items.every(item=>['image','video','audio'].includes(item.type)))
  for (const [kind,files] of Object.entries({...cards,cover:[png.resourceId]})) {
    const session = 'only-forms-'+kind
    turns.set(agent,{requestId:session})
    if(files.length) await browse({})
    const choice = await choose(kind,files)
    assert.equal((await resolve(choice.marker,session)).kind,kind)
    assert.equal(await resolve(choice.marker,'wrong'),undefined)
    assert.equal(turns.get(agent).richMessages,undefined)
  }
  preferences.enabled = key => key === 'portrait'
  assert.equal(tools.get('relink_resources',agent),undefined)
  assert.ok((await library.tool.execute({type:'image'},{agent,signal})).total > 0)
  assert.ok((await library.tool.execute({type:'audio'},{agent,signal})).error)
  preferences.enabled = key => preferences.media.has(key)
  preferences.media = new Set(['image', 'video', 'speech', 'space'])
  console.log('Creation assistant alone: native image, video, speech, avatar, cover, voice with both template switches off')
  turns.set(agent, {requestId:'no-cards'})
  const independent = await quick()
  for (let i = 0; i < 50; i++) assert.equal(await quick(), independent)
  assert.deepEqual((await resolve(independent.marker,'no-cards')).options, replies)
  assert.equal(await resolve(reply.marker), undefined)
  assert.equal(turns.get(agent).dialogCards.size, 1)
  const chatForm = tools.get('relink_choices',agent)
  assert.ok(chatForm)
  turns.set(agent, { requestId:'form', work:true, role:{id:'current'} })
  assert.equal(tools.get('relink_choices',agent), chatForm)
  const cardForm = () => invoke('relink_choices',{kind:'form',prompt:true,title:'动态形象',fields:[{label:'用户需求'},{label:'动作类型',initial:'待机'}]},'form')
  const prepared = await cardForm()
  for (let i=0;i<50;i++) assert.equal(await cardForm(),prepared)
  assert.equal(turns.get(agent).dialogCards.size,1)
  assert.equal((await resolve(prepared.marker,'form')).fields[1].initial,'待机')
  assert.equal((await resolve(prepared.marker,'form')).prompt,true)
  const fields = [{label:'主题',hint:'自己填写'},{label:'风格',options:['A','B'],initial:'新风格'}]
  const generic = await invoke('relink_choices',{kind:'form',title:'短片',fields},'generic')
  assert.deepEqual((await resolve(generic.marker,'form')).fields,fields)
  assert.equal((await resolve(generic.marker,'form')).prompt,undefined)
  await assert.rejects(invoke('relink_choices',{kind:'form',title:'服务配置',fields,prompt:'true'},'invalid-purpose'),/prompt/)
  await assert.rejects(invoke('relink_choices',{kind:'form',title:'短片',fields:[fields[0],fields[0]]},'invalid'))
  await assert.rejects(invoke('relink_choices',{kind:'form',title:'登录',fields:[{label:'API 密钥'}]},'unsafe'),/model-key/)
  turns.set(agent,{requestId:'no-cards'})
  await rich.dispose()
  assert.equal(tools.get('relink_choices',agent), chatForm)
  await removeChoices()
  assert.equal(tools.get('relink_choices',agent), undefined)
  const stop = ctx.get('relinkMedia').register({ ...probe, generate: ({ signal }) =>
    new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason), { once: true })) })
  const pending = invoke('generate_image', { purpose: 'final', serviceId: 'probe', prompt: 'test' }, 'pending')
  stop()
  assert.equal((await pending).ok, false)
  assert.equal((await readdir(root)).filter(name => name.startsWith('media-')).length, outputs.length + 1)
  for (const id of [png.resourceId, finalId]) {
    await rm(join(root, 'media-' + id.slice(0, 32)), { recursive: true })
  }
  await plugin.dispose()
  assert(!tools.get('generate_image', agent))
  assert.equal((await (await read(png.resourceId)).arrayBuffer()).byteLength, png.size)
  const again = await ctx.plugin(offline)
  assert.equal((await invoke('list_services', {})).services.length, 1)
  await again.dispose()
  await host.dispose()
  assert.equal(routes.size, 0)
  assert.equal(requests, 0)
  const profile = { id: 'a'.repeat(32), protocol: 'elevenlabs', model: 'eleven_v3', voice: 'test', base: '' }
  const sample = Buffer.from('ID3-test-fixture')
  let mockCalls = 0
  globalThis.fetch = async () => {
    mockCalls++
    return new Response(sample, { headers: { 'content-type': 'audio/mpeg' } })
  }
  const secrets = new Map()
  ctx.provide('credentials', {
    resolve: async ref => ({ value: secrets.get(ref) ?? 'fake' }),
    set: async (ref, value) => secrets.set(ref, value),
    unset: async ref => secrets.delete(ref),
  })
  const accountSources = {}
  const adapter = await ctx.plugin({ name: 'adapter', inject: ['tools', 'agents', 'connection', 'credentials'], apply(owner) {
    provideMediaServices(owner, turns, { mediaVoice: true }, root, undefined, accountSources)
    owner.effect(() => installVoiceOutput(owner))
  } })
  // A generated plugin may ignore the disposer. The owner still has to release
  // its registration on disable/uninstall, even after the catalog was cached.
  const mediaRows = async () => (await rpc('relinkMedia/catalog', {})).value
  const loadStudio = (wrapped = false) => ctx.plugin({ name: 'studio', inject: ['relinkMediaPlatforms'], apply(owner) {
    Object.defineProperty(owner.fiber, 'entry', { value: { options: { name: 'studio' } }, configurable: true })
    const register = () => owner.relinkMediaPlatforms.register({
      providerId:'demo', kind:'image', label:'NovelAI', baseURL:'https://studio.invalid',
      model:'demo', async generate() { throw Error('unexpected request') },
    })
    if (wrapped) owner.effect(register)
    else register()
  } })
  const studio = await loadStudio()
  const previousStudio = (await mediaRows()).platforms[0]
  assert.equal(previousStudio.label, 'NovelAI')
  await studio.dispose()
  assert.deepEqual((await mediaRows()).platforms, [])
  const removeStudio = info => rpc('relinkMedia/removePlatform', info)
  assert((await removeStudio(previousStudio)).ok)
  const restartedStudio = await loadStudio()
  const currentStudio = (await mediaRows()).platforms[0]
  assert(!(await removeStudio(previousStudio)).ok)
  assert((await rpc('relinkMedia/saveImage', {...currentStudio, apiKey:'local-test-only'})).ok)
  assert(!(await removeStudio(currentStudio)).ok)
  const studioProfile = (await mediaRows()).imageProfiles[0]
  assert.equal((await mediaRows()).services.filter(s => s.id === studioProfile.id).length, 1)
  await restartedStudio.dispose()
  const unloaded = await mediaRows()
  assert.deepEqual(unloaded.platforms, [])
  assert.deepEqual(unloaded.imageProfiles, [])
  assert(!unloaded.services.some(s => s.id === studioProfile.id))
  assert.equal(secrets.size, 1)
  const wrappedStudio = await loadStudio(true)
  const restored = await mediaRows()
  assert.equal(restored.imageProfiles[0].id, studioProfile.id)
  assert.equal(restored.services.filter(s => s.id === studioProfile.id).length, 1)
  assert((await rpc('relinkMedia/saveImage', {...restored.imageProfiles[0], remove:true})).ok)
  assert((await removeStudio(restored.platforms[0])).ok)
  assert.deepEqual((await mediaRows()).platforms, [])
  assert.equal(secrets.size, 0)
  await wrappedStudio.dispose()
  assert(!tools.get('generate_speech', agent))
  turns.set(agent, { requestId: 'voice', voice: voiceProfile(profile) })
  // Recreated host, unrelated turn, no retained grants or original workspace file.
  assert.deepEqual(Buffer.from(await (await read(nextPhoto)).arrayBuffer()), jpeg)
  for (const id of [workId, ids[0], png.resourceId, finalId]) {
    assert.deepEqual(Buffer.from(await (await read(id)).arrayBuffer()), original)
  }
  assert.equal((await read(previews[0])).status, 200)
  const audio = await invoke('generate_speech', { purpose: 'final', serviceId: 'relink.role-voice', text: 'demo' })
  assert.equal(audio.mime, 'audio/mpeg')
  const old = await rpc('relinkVoice/synthesize', { profile, text: 'demo' })
  assert.equal(old.value.audio, sample.toString('base64'))
  assert.equal(mockCalls, 2)
  assert(audio.inLibrary)
  const before = await browse({ type: 'audio', refresh: true })
  const sampleVoice = await invoke('generate_speech', { purpose: 'preview', serviceId: 'relink.role-voice', text: '试听' }, 'audition')
  assert.equal(sampleVoice.inLibrary, false)
  assert.equal(mockCalls, 3)
  assert.equal((await browse({ type: 'audio', refresh: true })).total, before.total)
  granted.clear()
  granted.add('forms')
  const keyCards = await installRichMessages({ tools, connection: ctx.get('connection'), agents: ctx.get('agents') }, turns, join(dir, 'cards'),choicesAccess)
  const removeKeyChoices = installCreatorChoices({tools}, turns, accountSources, choicesAccess)
  let cardId = 0
  const prepare = (service,{label:title,...config}) => invoke('relink_choices',{kind:'model-key',title,service,config},'key-'+ ++cardId)
  let lookups=0
  const prepareKey=accountSources.prepareKey
  accountSources.prepareKey=(...args)=>{lookups++;return prepareKey(...args)}
  const keyArgs={kind:'model-key',service:'chat',title:'Example',config:{provider:'openai-completions',baseURL:'https://example.invalid',model:'test'}}
  const repeats=await Promise.all(Array.from({length:51},()=>invoke('relink_choices',keyArgs,'repeat')))
  assert.equal(lookups,1)
  assert.ok(repeats[0].marker && repeats.every(r=>r===repeats[0]))
  accountSources.prepareKey=prepareKey
  for (const [kind,provider] of [['voice','openai'],['chat','openai-completions']]) {
    const args = { label:'Demo', baseURL:'https://example.invalid/v1', model:'demo', provider }
    const setup = params => prepare(kind, params)
    const {marker} = await setup(args)
    assert.equal(await resolve(marker, 'other'), undefined)
    const card = await resolve(marker,'voice')
    assert.equal(card.kind,kind)
    assert.equal(card.model,'demo')
    assert.equal(card.type,'model-key')
    assert.ok((await setup({...args,apiKey:'not-allowed'})).error)
    assert.ok((await setup({...args,baseURL:'https://example.invalid/?key=secret'})).error)
    assert.ok((await setup({...args,provider:'unsupported'})).error)
  }
  turns.set(agent, { requestId:'direct' })
  const direct = {kind:'model-key',title:'第三方生图',service:'image'}
  const getCard = () => invoke('relink_choices',direct,'direct')
  const offers = await Promise.all(Array.from({length:51},getCard))
  assert(offers.every(o=>o===offers[0]))
  const empty = await resolve(offers[0].marker,'direct')
  assert.equal(empty.direct,true)
  assert.equal(empty.model,undefined)
  assert.equal(empty.baseURL,undefined)
  const baseURL='https://example.invalid/v1'
  const partialKey = await prepare('image',{label:'Example',baseURL})
  const draftCard = await resolve(partialKey.marker,'direct')
  assert.equal(draftCard.baseURL,baseURL)
  assert.equal(draftCard.model,undefined)
  assert.equal((await rpc('relinkMedia/catalog',{})).value.imageProfiles.length,0)
  assert.ok((await prepare('video',{label:'Example',baseURL:'https://example.invalid/?key=secret'})).error)
  assert.ok((await prepare('image',{label:'Example',baseURL,apiKey:'secret'})).error)
  assert.match((await invoke('relink_choices',{kind:'model-key',title:'Example'},'no-kind')).error,/service/)
  granted.clear()
  assert.equal(tools.get('relink_choices',agent),undefined)
  granted.add('forms')
  turns.set(agent, { requestId:'image', voice:voiceProfile(profile) })
  const draft = { label: 'test', baseURL: 'https://example.invalid/v1', model: 'offline', size: '832x1216', steps: 28 }
  const offer = await prepare('image', draft)
  const offered = await resolve(offer.marker,'image')
  assert.equal(offered.kind,'image')
  assert.deepEqual(Object.keys(offer),['marker'])
  assert.equal(offered.direct,true)
  for (const field of ['model','size','steps']) assert(!Object.hasOwn(offered,field))
  assert.equal((await rpc('relinkMedia/catalog', {})).value.imageProfiles.length,0)
  const settingsHtml = '<html><form><input name="model"><button>下一步</button></form></html>'
  assert((await prepare('image', { ...draft, settingsHtml: '<html><form><input type="password"></form></html>' })).error)
  draft.settingsHtml = settingsHtml
  const profiles = async () => (await rpc('relinkMedia/catalog', {})).value.imageProfiles
  assert.ok((await prepare('image', draft)).marker)
  await prepare('image', draft)
  assert.equal((await profiles()).length, 1)
  assert(!tools.get('generate_image', agent))
  const [pendingImage] = await profiles()
  assert(pendingImage.hasPage)
  assert.deepEqual(await accountSources.media('image'),[])
  assert.equal(pendingImage.provider, 'openai-compatible')
  const { imageProfiles } = await invoke('list_services', {})
  for (let i = 0; i < 50; i++) assert.equal((await invoke('list_services', {})).imageProfiles, imageProfiles)
  const sdkDraft = { label: 'Art', baseURL: 'https://provider.invalid/v1', model: 'MiniMax-H3-Image', provider: 'minimax' }
  const sdkCard = await resolve((await prepare('image', sdkDraft)).marker,'image')
  assert.equal(sdkCard.provider,'minimax')
  assert.equal(sdkCard.direct,true)
  assert.equal((await invoke('list_services', {})).imageProfiles,imageProfiles)
  assert(!tools.get('generate_image', agent))
  const saveArt = args => rpc('relinkMedia/saveImage', args)
  const sdkImage = { ...sdkDraft, direct:true, apiKey:'test-only' }
  assert(!(await saveArt({ ...sdkImage, options:{ area:'invalid' } })).ok)
  assert(!(await saveArt({ ...sdkImage, options:{ headers:['invalid'] } })).ok)
  const artOptions = { area:'2K', aspectRatio:'9:16' }
  assert((await saveArt({ ...sdkImage, options:artOptions })).ok)
  assert.equal((await saveArt(sdkImage)).error.code,'duplicate-profile')
  const updatedProfiles = (await invoke('list_services', {})).imageProfiles
  assert.notEqual(updatedProfiles, imageProfiles)
  assert.equal(updatedProfiles.length, 2)
  const enabledArt = updatedProfiles.find(p => p.provider === sdkImage.provider)
  assert.equal(enabledArt.pending,false)
  assert(!enabledArt.hasPage)
  assert.deepEqual(enabledArt.options,artOptions)
  assert((await saveArt({ ...enabledArt, remove:true })).ok)
  assert(Number.isSafeInteger(pendingImage.createdAt))
  const videoConfig = {label:'Movie', baseURL:'https://video.invalid/v1/videos',model:'local-model', apiKey:'video-test-key'}
  const saveVideo = args => rpc('relinkMedia/saveVideo',args)
  const videos = async () => (await rpc('relinkMedia/catalog',{})).value.videoProfiles
  assert(!(await saveVideo({...videoConfig,apiKey:''})).ok)
  turns.set(agent, { requestId:'video', voice:voiceProfile(profile) })
  const videoDraft = {label:videoConfig.label,baseURL:videoConfig.baseURL,model:videoConfig.model,settingsHtml}
  assert.ok((await prepare('video', videoDraft)).marker)
  assert.ok((await prepare('video', videoDraft)).marker)
  const [candidate] = await videos()
  assert(candidate.pending && candidate.hasPage)
  assert.equal((await videos()).length,1)
  assert(!tools.get('generate_video',agent))
  assert(!(await saveVideo(candidate)).ok)
  assert((await saveVideo({...candidate,apiKey:videoConfig.apiKey})).ok)
  const [clip] = await videos()
  assert(Number.isSafeInteger(clip.createdAt))
  assert.equal(clip.createdAt,candidate.createdAt)
  assert(!clip.pending)
  assert(!JSON.stringify(clip).includes('video-test-key'))
  assert.equal((await profiles()).length,1)
  assert(!(await rpc('relinkMedia/saveImage',{...clip,remove:true})).ok)
  assert(!(await saveVideo({...clip,baseURL:'https://different.invalid/v1'})).ok)
  assert(!JSON.stringify(pendingImage).includes('<html>'))
  const pageFor = ({id, revision}) => rpc('relinkMedia/imagePage', {id,revision})
  assert.equal((await pageFor(pendingImage)).value.html, settingsHtml)
  assert.equal((await pageFor(clip)).value.html,settingsHtml)
  assert(!(await rpc('relinkMedia/saveImage', pendingImage)).ok)
  assert((await rpc('relinkMedia/saveImage', { ...pendingImage, apiKey: 'local-test-only' })).ok)
  assert(!JSON.stringify(await profiles()).includes('local-test-only'))
  assert.equal(mockCalls, 3)
  const [firstImage] = await accountSources.media('image')
  assert.equal(secrets.get(firstImage.ref),'local-test-only')
  assert(firstImage.current())
  await adapter.dispose()
  assert(!firstImage.current())
  assert.equal(accountSources.media,undefined)
  assert(!tools.get('relink_setup_image', agent))
  assert(!tools.get('relink_setup_video', agent))
  const reloaded = await ctx.plugin({ name: 'image', inject: ['tools','agents','connection','credentials'], apply(owner) {
    provideMediaServices(owner, turns, {}, root, undefined, accountSources)
  } })
  const [originalImage] = await accountSources.media('image')
  const [originalVideo] = await accountSources.media('video')
  const [item] = await profiles()
  assert.equal(item.pending, false)
  assert(!(await rpc('relinkMedia/saveImage', { ...item, provider: 'minimax', steps: undefined })).ok)
  assert(!(await pageFor(pendingImage)).ok)
  assert.equal((await pageFor(item)).value.html, settingsHtml)
  assert(!(await rpc('relinkMedia/saveImage', { ...item, baseURL: 'https://second.invalid' })).ok)
  globalThis.fetch = async (url, init) => {
    assert.equal(url, draft.baseURL + '/images/generations')
    assert.equal(init.headers.authorization, 'Bearer local-test-only')
    assert.equal(JSON.parse(init.body).steps, 28)
    return Response.json({data: [{b64_json:original.toString('base64')}]})
  }
  const generated = await invoke('generate_image', { purpose: 'final',serviceId:item.id, prompt:'local'}, 'profile')
  assert.equal(generated.mime, 'image/png')
  const existing = await prepare('image',{label:item.label,baseURL:item.baseURL,model:'different'})
  assert.equal(existing.serviceId,item.id)
  assert(!existing.marker)
  const byName = await invoke('relink_choices',{kind:'model-key',title:item.label},'known-key')
  assert.equal(byName.serviceId,item.id)
  const switchArgs = { purpose:'preview',serviceId:item.id,prompt:'local',model:'another-image' }
  let overrideCalls = 0
  globalThis.fetch = async (url, init) => {
    overrideCalls++
    assert.equal(url, draft.baseURL + '/images/generations')
    assert.equal(init.headers.authorization,'Bearer local-test-only')
    assert.equal(JSON.parse(init.body).model, switchArgs.model)
    return Response.json({data: [{b64_json:original.toString('base64')}]})
  }
  assert.equal((await invoke('generate_image',switchArgs,'override')).mime,'image/png')
  assert.equal((await invoke('generate_image',switchArgs,'override')).mime,'image/png')
  assert.match((await invoke('generate_image',{...switchArgs,model:'wrong'},'override')).error,/冲突/)
  assert.equal(overrideCalls,1)
  assert.equal((await profiles())[0].model,item.model)
  assert(originalImage.current())
  const revision = settingsHtml.replace('下一步','确认设置')
  assert.equal((await prepare('image', {...draft,settingsHtml:revision})).status,'已生成设置页')
  const [proposed] = await profiles()
  assert(proposed.pendingPage && !proposed.pending)
  assert.equal(proposed.id,item.id)
  assert.equal((await pageFor(proposed)).value.html,revision)
  assert(!(await rpc('relinkMedia/saveImage',item)).ok)
  assert((await rpc('relinkMedia/saveImage',proposed)).ok)
  assert(!originalImage.current())
  assert(originalVideo.current())
  const [saved] = await profiles()
  assert.equal((await pageFor(saved)).value.html,revision)
  assert.equal(saved.createdAt,pendingImage.createdAt)
  assert.equal(secrets.size,2)
  assert.equal((await videos())[0].id,clip.id)
  assert((await saveVideo({...clip,label:'Updated',createdAt:1})).ok)
  assert(!originalVideo.current())
  const [edited] = await videos()
  assert.equal(edited.createdAt,clip.createdAt)
  assert(!(await saveVideo({...clip,remove:true})).ok)
  let submitted = 0, polled = 0
  globalThis.fetch = async (url, init) => {
    assert.equal(init.headers.authorization,'Bearer video-test-key')
    if (init.method === 'POST') {
      submitted++
      assert.equal(url,'https://video.invalid/v1/videos')
      assert.equal(init.body.get('model'),'local-model')
      assert.equal(init.body.get('prompt'),'test')
      return Response.json({id:'job_1',status:'queued'})
    }
    if (url.endsWith('/content')) {
      assert.equal(url,'https://video.invalid/v1/videos/job_1/content')
      return new Response(generatedVideo)
    }
    assert.equal(url,'https://video.invalid/v1/videos/job_1')
    polled++
    return Response.json({id:'job_1',status:'completed'})
  }
  let generatedVideo = Buffer.from('0000ftypisom')
  const generateVideo = (id='video-profile') => invoke('generate_video',{purpose:'preview',serviceId:edited.id,prompt:'test'},id)
  const [movie,reused] = await Promise.all([generateVideo(),generateVideo()])
  assert.equal(movie.mime,'video/mp4')
  assert.deepEqual(movie,reused)
  assert.deepEqual([submitted,polled],[1,1])
  for (const [ext,{source,mime}] of sampleVideos) {
    generatedVideo = source
    const preview = await generateVideo('profile-'+ext)
    assert.equal(preview.mime,mime,JSON.stringify(preview))
    assert(preview.resourceId.endsWith('.'+ext))
  }
  console.log('OK: compatible generation preserves all five video containers')
  assert((await saveVideo({...edited,remove:true})).ok)
  assert.equal((await videos()).length,0)
  assert((await saveVideo(videoConfig)).ok)
  assert((await saveVideo({...(await videos())[0],remove:true})).ok)
  assert(!tools.get('generate_video',agent))
  assert.equal(secrets.size,1)
  assert((await rpc('relinkMedia/saveImage', {...saved, remove: true})).ok)
  assert.equal(secrets.size, 0)
  assert(!tools.get('generate_image', agent))
  assert(!(await pageFor(item)).ok)
  for (const kind of ['image','video']) {
    const write = kind === 'image' ? saveArt : saveVideo
    const list = kind === 'image' ? profiles : videos
    const credential = {label:'Only key',baseURL,provider:'openai-compatible',direct:true,apiKey:'offline'}
    assert((await write(credential)).ok)
    assert.equal((await write(credential)).error.code,'duplicate-profile')
    const [record] = await list()
    assert.equal(record.model,'')
    assert.equal(record.pending,false)
    const args = {purpose:'preview',serviceId:record.id,prompt:'test'}
    const info = (await invoke('list_services',{})).services.find(s=>s.id===record.id)
    assert.equal(info.modelMode,'required')
    assert.match((await invoke('generate_'+kind,args,'missing-'+kind)).error,/本次生成传入 model/)
    let sent = 0
    globalThis.fetch = async (url, init) => {
      assert.equal(init.headers.authorization,'Bearer offline')
      if (kind === 'image') {
        sent++
        assert.equal(JSON.parse(init.body).model,'chosen')
        return Response.json({data:[{b64_json:original.toString('base64')}]})
      }
      if (init.method === 'POST') {
        sent++
        assert.equal(init.body.get('model'),'chosen')
        return Response.json({id:'job_2',status:'queued'})
      }
      return url.endsWith('/content') ? new Response(generatedVideo) : Response.json({id:'job_2',status:'completed'})
    }
    const out = await invoke('generate_'+kind,{...args,model:'chosen'},'chosen-'+kind)
    assert(out.mime?.startsWith(kind+'/'),JSON.stringify(out))
    assert.equal(sent,1)
    assert.equal((await list())[0].model,'')
    assert((await write({...record,apiKey:'rotated'})).ok)
    const [rotated] = await list()
    assert.equal(rotated.model,'')
    assert((await write({...rotated,remove:true})).ok)
    assert.equal(secrets.size,0)
  }
  turns.set(agent, { requestId:'settings',work:true,role:{workId:'demo',workRoot:work} })
  const {settingsHtml: ignored, ...fromWork} = draft
  await writeFile(join(work, 'editor.html'), settingsHtml)
  assert((await prepare('image', {...fromWork,settingsPath:'../editor.html'})).error)
  assert.ok((await prepare('image', {...fromWork,settingsPath:'editor.html'})).marker)
  await rm(join(work, 'editor.html'))
  assert.equal((await pageFor((await profiles())[0])).value.html,settingsHtml)
  await removeKeyChoices()
  await keyCards.dispose()
  await reloaded.dispose()
  assert.equal(routes.size, 0)
  console.log('OK: 51 captures, one capability check, 1 dispatch per call, 0 network;', outputs.map(o => [o.mime, o.size]))
} finally {
  globalThis.fetch = network
  detach()
  await rm(dir, { recursive: true, force: true, maxRetries: 3 })
}

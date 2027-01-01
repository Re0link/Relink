import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

const source = readFileSync(new URL('../assets/spaces/sdk.js', import.meta.url), 'utf8')
const calls = []
const properties = new Map()
const chatPort = { postMessage: data => calls.push(JSON.parse(data)) }
const window = {}
const document = { documentElement: { style: { setProperty: (key, value) => properties.set(key, value) } } }
runInNewContext(source, { window, document, chatPort, Blob, btoa, atob })
const { space } = window
const emit = event => chatPort.onmessage({ data: JSON.stringify(event) })
function answer(method, value, args = {}) {
  const request = calls.shift()
  assert.equal(request.method, method)
  assert.deepEqual(request.args, args)
  emit({ id: request.id, value })
}

const takeover = space.setNavigation('custom')
assert.equal(calls.length, 1)
answer('ready', { canOpenSidebar: true, preview: false })
assert.equal((await space.ready).canOpenSidebar, true)
answer('setNavigation', true, { mode: 'custom' })
assert.equal(await takeover, true)
for (const [invoke, method, args, value] of [
  [space.openSidebar, 'openSidebar', {}, true],
  [() => space.setNavigation('default'), 'setNavigation', { mode: 'default' }, true],
  [() => space.save(17), 'save', { value: 17 }, null],
  [space.load, 'load', {}, 17],
  [space.back, 'exit', {}, true],
  [space.exit, 'exit', {}, true],
]) {
  const response = invoke()
  await Promise.resolve()
  answer(method, value, args)
  assert.equal(await response, value)
}
emit({ safeArea: [32, 0, 18, 0] })
assert.equal(properties.get('--safe-area-inset-top'), '32px')
assert.equal(calls.length, 0)
console.log('Space SDK navigation, saves and insets passed')

const { methods } = await import('../tool/space_api/contract.mjs')
for (const [name,,,,,kind] of methods) {
  const [group, method] = name.split('.')
  if (kind === 'internal') { assert.equal(space[group][method], undefined); continue }
  assert.equal(typeof space[group][method], 'function')
  if (kind) continue
  const result = space[group][method]({test:name})
  await Promise.resolve()
  answer(name, name, {test:name})
  assert.equal(await result, name)
}
const received = []
const subscription = space.chat.watch({chatId:'a'}, event => received.push(event))
await Promise.resolve()
const stream = calls[0].args.stream
answer('chat.watch',true,{chatId:'a',stream})
const cancel = await subscription
const chunk = {stream,value:{kind:'append',text:'好'}}
emit(chunk)
emit({...chunk,stream:stream+1})
const closing = cancel()
await Promise.resolve()
answer('unsubscribe', true, {stream})
await closing
await cancel()
emit(chunk)
assert.equal(received.length,1)
assert.equal(received[0].text,'好')
const denied = space.chat.watch({chatId:'b'}, event=>received.push(event))
await Promise.resolve()
const req = calls.shift()
emit({id:req.id,error:'未授权'})
await assert.rejects(denied,/未授权/)
emit({...chunk,stream:req.args.stream})
assert.equal(received.length,1)
await assert.rejects(space.chat.watch({chatId:'a'}),/回调/)
assert.equal(calls.length,0)
const tick=()=>new Promise(resolve=>setImmediate(resolve))
const bytes=Buffer.alloc(214321, 219)
const file=new Blob([bytes],{type:'video/mp4'})
const upload=space.media.upload({name:'片段.mp4',blob:file})
const parts=[]
for (let i=0;i<3;i++){
  while(!calls.length) await tick()
  const request=calls.shift()
  assert.equal(request.method,'media.upload')
  assert.ok(JSON.stringify(request).length<=262144)
  assert.equal(request.args.last,i===2)
  assert.equal(request.args.handle,i===0?undefined:'part')
  parts.push(Buffer.from(request.args.data,'base64'))
  emit({id:request.id,value:{handle:i===2?'file':'part'}})
}
assert.equal((await upload).handle,'file')
assert.deepEqual(Buffer.concat(parts),bytes)
for (const [name,args] of [['preview',{handle:'file'}],['read',{chatId:'c',messageId:'m',index:0}]]) {
  const download=space.media[name](args)
  await tick()
  answer('media.'+name,{handle:'reader',mime:'video/mp4'},args)
  for (const part of parts) {
    await tick()
    answer('media.next',{done:false,data:part.toString('base64')},{handle:'reader'})
  }
  await tick()
  answer('media.next',{done:true},{handle:'reader'})
  const result=await download
  assert.equal(result.type,'video/mp4')
  assert.deepEqual(Buffer.from(await result.arrayBuffer()),bytes)
}
assert.equal(calls.length,0)
console.log(methods.filter(m=>m[5]!=='internal').length,'space methods, stream routing, unsubscribe and denial passed')

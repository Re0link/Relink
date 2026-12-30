import assert from 'node:assert/strict'
import { apply } from './features.mjs'
import { installVoiceOutput, synthesizeVoice } from './voice-output.mjs'

const routes = new Map()
const info = { id:'deepseek-tts', maxCharacters:10, audio:{encoding:'pcm-s16le',sampleRate:24000} }
let failure, syntheses = 0, catalogs = 0
const tts = {
  snapshot() { catalogs++; return { providers:[info], selected:info.id } },
  resolve({text}) {
    if (text.length > info.maxCharacters) throw Error('too long')
    return { text, provider:{info}, voice:'test' }
  },
  async *synthesize() {
    syntheses++
    if (failure) throw Object.assign(Error('private details'), {code:failure})
    yield Buffer.alloc(24000)
    yield Buffer.alloc(24000)
  },
}
apply({
  provide() {}, effect:fn => fn(), get:key => key === 'textToSpeech' && tts,
  connection:{fetch:{register:route => routes.set(route.path, route.fetch)}},
}, {readAloud:{get:()=>true}})
async function speak(text='你好', voice='test') {
  const method = 'relinkFeatures/speak'
  const response = await routes.get('/api/'+method)(new Request('http://local/', {
    method:'POST',body:JSON.stringify({type:'client-request',method,rpcId:'1',payload:{args:{text,voice}}}),
  }))
  return (await response.json()).result
}
const wav = Buffer.from((await speak()).value.audio,'base64')
assert.equal(wav.toString('ascii',0,4),'RIFF')
assert.equal(wav.toString('ascii',8,12),'WAVE')
assert.equal(wav.readUInt32LE(24),24000)
assert.equal(wav.readUInt32LE(40),48000)
assert.equal(wav.length,48044)
assert.equal(catalogs,0)
assert.match((await speak('你好','old')).error.message,/音色/)
assert.match((await speak('a'.repeat(11))).error.message,/过长/)
assert.equal(syntheses,1)
for (const [code,expected] of [['timeout',/超时/],['quota-exceeded',/额度/],['sign-in-required',/登录/],['unknown',/合成失败/]]) {
  failure = code
  const {error} = await speak()
  assert.match(error.message,expected)
  assert(!error.message.includes('private'))
}
assert.equal(catalogs,1)
console.log('OK: speech WAV header, length, voice, classified failures and no eager catalog reads')

let reads = 0
const calls = []
const provider = { ...info, id:'deepseek-tts', availability:{phase:'ready'}, voices:['stella','tide'], voice:'stella' }
const speech = {
  snapshot() { reads++; return {selected:provider.id, providers:[provider]} },
  resolve({text,voice}) {
    if (!provider.voices.includes(voice)) throw Error('invalid')
    return {text, voice, provider:{info:provider}}
  },
  async *synthesize(spec) { calls.push(spec.voice); yield Buffer.alloc(12) },
}
const owner = {
  connection:{fetch:{register:route => routes.set(route.path, route.fetch)}},
  get:key=>({textToSpeech:speech})[key],
}
installVoiceOutput(owner)
const profile = {protocol:'deepseek-tts',id:'deepseek-tts',voice:'tide'}
const method = 'relinkVoice/catalog'
const response = await routes.get('/api/'+method)(new Request('http://local/', {
  method:'POST',body:JSON.stringify({type:'client-request',method,rpcId:'2',payload:{args:{profile}}}),
}))
assert.deepEqual((await response.json()).result.value.voices.map(v=>v.id),provider.voices)
for (const readAloud of [true,false]) {
  const result = await synthesizeVoice(owner,{profile,text:'测试',readAloud},new AbortController().signal)
  assert.equal(result.value.toString('ascii',0,4),'RIFF')
}
assert.equal(reads,1)
assert.equal((await synthesizeVoice(owner,{profile:{...profile,voice:''},text:'测试'})).ok,false)
assert.deepEqual(calls,['tide','tide'])
assert.equal(provider.voice,'stella')
console.log('OK: DeepSeek account voices, role override, unselected speech and catalog reuse')

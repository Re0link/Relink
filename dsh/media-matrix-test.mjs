import assert from 'node:assert/strict'
import catalog from './media-catalog.json' with { type: 'json' }
import { text } from 'node:stream/consumers'
import { generateMedia, generateVoice } from './media-sdk.mjs'
import { voiceProviders, imageProviders, videoProviders } from './media-providers.mjs'

const presets = JSON.parse(await text(process.stdin))
const matrix = { voice: voiceProviders, image: imageProviders, video: videoProviders }
const totals = { platforms: new Set(presets.map(p => p.provider)).size }
for (const [kind, providers] of Object.entries(matrix)) {
  const ids = presets.filter(p => p.kind === kind).map(p => p.provider)
  assert.deepEqual(ids.sort(), providers.filter(id => id !== 'openai-compatible').sort())
  totals[kind] = ids.length
}
globalThis.AI_SDK_LOG_WARNINGS = false
const png = Buffer.from('89504e470d0a1a0a', 'hex')
const movie = Buffer.from('0000ftypisom')
const audio = Buffer.from('ID3demo')
const cdn = 'https://cdn.example.org/clip.mp4'
const intercepted = []
globalThis.fetch = async (url, init) => {
  const target = String(url)
  intercepted.push(target)
  if (target === cdn) {
    assert(!new Headers(init.headers).has('authorization'))
    return new Response(movie)
  }
  const { hostname, pathname } = new URL(target)
  if (hostname === 'api.meta.ai') {
    if (pathname.endsWith('/videos')) return Response.json({ id:'clip', status:'queued' })
    if (pathname.endsWith('/videos/clip')) return Response.json({ id:'clip', status:'completed' })
    if (pathname.endsWith('/videos/clip/content')) return new Response(movie)
  }
  if (hostname === 'generativelanguage.googleapis.com' || hostname === 'aiplatform.googleapis.com') {
    if (pathname.endsWith(':predictLongRunning')) return Response.json({ name:'operations/demo' })
    if (pathname.endsWith(':fetchPredictOperation')) return Response.json({ name:'operations/demo', done:true,
      response:{ videos:[{ bytesBase64Encoded:movie.toString('base64'), mimeType:'video/mp4' }] } })
    if (pathname.endsWith('/operations/demo')) return Response.json({ done:true,
      response:{ generateVideoResponse:{ generatedSamples:[{ video:{ uri:cdn } }] } } })
    if (pathname.endsWith(':generateContent')) {
      const inlineData = { mimeType:pathname.includes('tts') ? 'audio/L16;rate=24000' : 'image/png', data:png.toString('base64') }
      return Response.json({ candidates:[{ content:{ parts:[{ inlineData }] } }] })
    }
  }
  if (['api.openai.com', 'api.meta.ai'].includes(hostname) && pathname.endsWith('/images/generations'))
    return Response.json({ created:1, data:[{ b64_json:png.toString('base64') }] })
  if (hostname === 'api.openai.com' && pathname.endsWith('/audio/speech')) return new Response(audio)
  if (hostname === 'api.quiver.ai')
    return Response.json({ id:'1', created:1, data:[{ mime_type:'image/svg+xml',
      svg:'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 10"><rect width="15" height="10" fill="red"/></svg>' }] })
  throw Error('intercepted')
}
for (const { provider, kind, model, baseURL: address, voice } of presets) {
  const baseURL = provider === 'azure' ? 'https://example.openai.azure.com/openai/v1' : address
  const signal = AbortSignal.timeout(20000)
  const video = kind === 'video'
  const section = catalog[kind][provider]
  assert(section, provider+' '+kind)
  if (provider !== 'azure') assert(Object.hasOwn(section.models, model), provider+' '+model)
  const options = kind === 'voice' ? {} : Object.fromEntries(
    Object.entries(section.models[model] ?? {}).map(([field, choices]) => [field, choices[0]]))
  const reference = provider !== 'topaz' ? {} : video ? { videoInput:movie } : { image:{ bytes:png, mime:'image/png' } }
  intercepted.length = 0
  const request = kind === 'voice'
    ? generateVoice({ base:baseURL, voice:voice || 'custom', protocol:provider, model }, 'key', 'hello', null, {}, signal, 2 << 20)
    : generateMedia({ provider, baseURL, model, video, options }, 'key', { signal, input:'hi', ...reference })
  if (['google', 'meta', 'openai', 'quiverai'].includes(provider) || provider === 'vertex') {
    const bytes = await request
    if (kind === 'voice' && provider !== 'openai') assert.equal(bytes.toString('ascii', 0, 4), 'RIFF')
    else if (provider === 'quiverai') assert.deepEqual(bytes.subarray(0, 8), png)
    else assert.deepEqual(bytes, kind === 'voice' ? audio : video ? movie : png)
  } else {
    await assert.rejects(request)
    assert.equal(intercepted.length, 1, provider + ' ' + kind)
  }
  const expected = provider === 'minimax' && video ? 'https://api.minimax.cn/v2/video_generation'
    : provider === 'fal' && video ? 'https://queue.fal.run' : baseURL
  assert(intercepted[0]?.startsWith(expected), provider + ' ' + kind + ' ' + intercepted[0])
}
assert.equal(catalog.voice.elevenlabs.purposes.music_v2,'音乐生成')
assert.equal(catalog.voice.elevenlabs.purposes.eleven_text_to_sound_v2,'音效生成')
assert.equal(catalog.voice.fal.purposes['fal-ai/minimax/voice-clone'],'声音克隆')
assert.equal(catalog.voice.fal.purposes['fal-ai/minimax/voice-design'],'音色设计')
console.log(JSON.stringify(totals))

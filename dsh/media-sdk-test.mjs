import assert from 'node:assert/strict'
import { generateMedia } from './media-sdk.mjs'
import { synthesizeVoice, voiceProfile } from './voice-output.mjs'

const apiKey = 'test-key'
const baseURL = 'https://provider.invalid/v1'
const signal = AbortSignal.timeout(30_000)
const input = '雨落在海面'
const image = { bytes: Buffer.from('89504e470d0a1a0a', 'hex'), mime: 'image/png' }
const movie = Buffer.from('0000ftypisom')
const cdn = 'https://files.example.org/clip.mp4'
const calls = []
const original = globalThis.fetch
try {
  globalThis.fetch = async (url, init) => {
    const target = String(url)
    calls.push(target)
    if (target === cdn) {
      assert(!new Headers(init.headers).has('authorization'))
      return new Response(movie)
    }
    if (target === cdn + '.png') {
      assert(!new Headers(init.headers).has('authorization'))
      return new Response(image.bytes)
    }
    assert.equal(init.headers.authorization, 'Bearer ' + apiKey)
    assert.equal(init.redirect, 'error')
    assert(target.startsWith('https://provider.invalid/'))
    const body = init.body && JSON.parse(init.body)
    switch (target.replace('https://provider.invalid/v1', '').replace('https://provider.invalid', '').replace(/^\/v2\//, '/')) {
      case '/v1/tts':
        assert.equal(init.headers.model, 's2-pro')
        assert.equal(body.reference_id, 'demo')
        assert.equal(body.prosody.speed, 1.2)
        assert.equal(body.text, input)
        return new Response('ID3-test', { headers: { 'content-type': 'audio/mpeg' } })
      case '/images/edits':
        assert.equal(body.prompt, input)
        assert.equal(body.response_format, 'url')
        assert.equal(body.area,'2K')
        assert.equal(body.aspect_ratio,'9:16')
        assert.match(body.images[0].image_url, /^data:image\/png;base64,/)
        return Response.json({ data: [{url:cdn+'.png'}] })
      case '/images/generations':
        if (body.model === 'fail') return new Response('fail', { status: 503 })
        assert.equal(body.prompt, input)
        assert.equal(body.response_format, 'b64_json')
        return Response.json({ data: [{ b64_json: image.bytes.toString('base64') }] })
      case '/video_generation':
        assert.equal(body.duration, 8)
        assert.equal(body.resolution, '768P')
        assert.equal(body.content.find(c => c.type === 'text').text, input)
        assert.match(body.content.find(c => c.type === 'image_url').image_url.url, /^data:image\/png;base64,/)
        return Response.json({ task_id: '123' })
      case '/query/video_generation/123':
        return Response.json({ task: { status:'succeeded', content:{ url:cdn } } })
      case '/contents/generations/tasks':
        assert.equal(body.content.find(c => c.type === 'text').text, input)
        assert.match(body.content.find(c => c.type === 'image_url').image_url.url, /^data:image\/png;base64,/)
        return Response.json({ id: 'abc' })
      case '/contents/generations/tasks/abc':
        return Response.json({ status: 'succeeded', content: { video_url: cdn } })
      default: assert.fail(target)
    }
  }
  const profile = { id: 'f'.repeat(32), protocol: 'fish', model: 's2-pro', base: baseURL, voice: 'demo', settings: { speed: 1.2 } }
  const adapter = voiceProfile(profile).adapter
  const catalog = adapter.voices({ items: [{ _id: 'demo', title: '鱼' }], has_more: true })
  assert.equal(catalog.voices[0].name, '鱼')
  assert.equal(catalog.cursor, '2')
  assert(adapter.catalog(voiceProfile(profile), apiKey, catalog.cursor).url.endsWith('page_number=2'))
  const owner = { credentials: { resolve: () => ({ value: apiKey }) } }
  const speech = await synthesizeVoice(owner, { profile, text: input }, signal)
  assert.equal(speech.value?.toString(), 'ID3-test')
  for (const [provider, still, clip] of [
    ['minimax', 'MiniMax-H3-Image', 'MiniMax-H3'],
    ['bytedance', 'doubao-seedream-5-0-lite-260128', 'doubao-seedance-2-0-260128'],
  ]) {
    const generate = (model, video) => generateMedia({ provider, baseURL, model, video,
      options: provider === 'minimax' ? video ? { duration:8, resolution:'768P' } : { area:'2K', aspectRatio:'9:16' } : {},
    }, apiKey, { input, image, signal })
    assert.deepEqual(await generate(still, false), image.bytes)
    assert.deepEqual(await generate(clip, true), movie)
  }
  assert.equal(calls.length, 10)
  await assert.rejects(generateMedia({ provider: 'bytedance', baseURL, model: 'fail' }, apiKey, { input, signal }))
  assert.equal(calls.length, 11)
  console.log('OK: Fish Audio, MiniMax and ByteDance SDK, 3 signed downloads without credentials, 0 retries')
} finally {
  globalThis.fetch = original
}

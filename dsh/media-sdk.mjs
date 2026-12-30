import { videoExtension, videoMimes } from './video-containers.mjs'
import { factories } from './media-providers.mjs'
import { createDownload, generateImage, generateSpeech, experimental_generateVideo as generateVideo } from 'ai'

function transport(baseURL, limit, id) {
  const origin = new URL(baseURL).origin
  return async (url, init) => {
    let target = String(url)
    const prefix = 'https://api.elevenlabs.io/v1/'
    if (id === 'elevenlabs' && target.startsWith(prefix)) target = baseURL + '/' + target.slice(prefix.length)
    const urlInfo = new URL(target)
    const headers = new Headers(init?.headers)
    const falQueue = id === 'fal' && origin === 'https://fal.run' && urlInfo.origin === 'https://queue.fal.run'
    const bflZone = id === 'bfl' && origin === 'https://api.bfl.ai' && /^https:\/\/api\.[a-z0-9-]+\.bfl\.ai$/.test(urlInfo.origin)
    if (urlInfo.origin !== origin && !falQueue && !bflZone) {
      if (urlInfo.protocol !== 'https:' || !['GET','PUT'].includes(init?.method ?? 'GET') ||
          (init?.method === 'PUT' && id !== 'topaz')) throw Error('unexpected provider origin')
      for (const name of [...headers.keys()]) {
        if (!['accept','content-type','content-length','range','user-agent'].includes(name)) throw Error('unexpected download header')
      }
    }
    const response = await fetch(target, { ...init, redirect: 'error', headers: Object.fromEntries(headers) })
    if (!response.body) return response
    let remaining = response.ok ? limit : 65536
    const bounded = response.body.pipeThrough(new TransformStream({
      transform(chunk, controller) {
        remaining -= chunk.byteLength
        if (remaining < 0) throw Error('provider response too large')
        controller.enqueue(chunk)
      },
    }))
    return new Response(bounded, response)
  }
}

let renderer
async function renderVector(bytes) {
  renderer ??= (async () => {
    const { readFile } = await import('node:fs/promises')
    const { Resvg, initWasm } = await import('@resvg/resvg-wasm')
    await initWasm(await readFile(new URL(import.meta.resolve('@resvg/resvg-wasm/index_bg.wasm'))))
    return Resvg
  })()
  const Resvg = await renderer
  if (bytes.length > (4 << 20)) throw Error('SVG too large')
  const svg = new Resvg(bytes, { fitTo: { mode: 'width', value: 1536 } })
  try {
    if (svg.height / svg.width > 4) throw Error('invalid SVG dimensions')
    const image = svg.render()
    try { return Buffer.from(image.asPng()) } finally { image.free() }
  } finally { svg.free() }
}

export async function generateVoice(profile, apiKey, text, emotion, settings, abortSignal, limit) {
  const { protocol, base: baseURL, voice } = profile
  const eleven = protocol === 'elevenlabs'
  const wav = protocol === 'google' || protocol === 'vertex'
  const fetch = transport(baseURL, 2 * limit + 65536, protocol)
  const options = { apiKey, baseURL, fetch }
  const service = protocol === 'minimax'
    ? (await import('@minimax-ai/ai-sdk-provider')).createMinimax(options)
    : await factories[protocol](options)
  const { speed, stability, similarity_boost, style, use_speaker_boost, vol, pitch } = settings
  const providerOptions = eleven ? { elevenlabs: { voiceSettings: {
    stability, similarityBoost: similarity_boost, style, useSpeakerBoost: use_speaker_boost,
  } } } : protocol === 'minimax' ? { minimax: { emotion: emotion ?? undefined, vol, pitch } } : {}
  const { audio } = await generateSpeech({
    model: service.speech(profile.model), voice, text: eleven && emotion ? emotion + ' ' + text : text,
    outputFormat: wav ? 'wav' : protocol === 'fal' ? 'url' : 'mp3', speed, providerOptions, maxRetries: 0, abortSignal,
  })
  const bytes = Buffer.from(audio.uint8Array)
  if (bytes.length > limit) throw Error('audio too large')
  if (bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WAVE') return bytes
  if (bytes.toString('ascii', 0, 3) !== 'ID3' &&
      !(bytes[0] === 0xff && (bytes[1] & 0xe0) === 0xe0)) throw Error('invalid MP3')
  return bytes
}

const maxVideo = 128 << 20
const videoTimeout = 15 * 60_000
const download = createDownload({ maxBytes: maxVideo })

function compatibleVideo({ baseURL, model: modelId }, apiKey) {
  const jobs = transport(baseURL, 65536)
  const content = transport(baseURL, maxVideo)
  const headers = { authorization: 'Bearer ' + apiKey }
  const metadata = () => ({ timestamp: new Date(), modelId })
  async function request(path, signal, body) {
    const response = await (path.endsWith('/content') ? content : jobs)(baseURL + '/videos' + path,
      { method: body ? 'POST' : 'GET', body, headers, signal })
    if (!response.ok) {
      await response.body?.cancel()
      throw Error('video request failed')
    }
    return response
  }
  return {
    specificationVersion: 'v4', provider: 'relink.video', modelId, maxVideosPerCall: 1,
    async doStart({ prompt, image, abortSignal }) {
      const form = new FormData()
      form.set('model', modelId)
      form.set('prompt', prompt)
      if (image) form.set('input_reference', new Blob([image.data], { type: image.mediaType }),
        'reference.' + image.mediaType.split('/')[1])
      const { id } = await (await request('', abortSignal, form)).json()
      if (typeof id !== 'string' || !/^[a-zA-Z0-9_-]{1,180}$/.test(id)) throw Error('invalid video id')
      return { operation: id, warnings: [], response: metadata() }
    },
    async doStatus({ operation, abortSignal }) {
      const path = '/' + operation
      const { status } = await (await request(path, abortSignal)).json()
      if (status === 'queued' || status === 'in_progress') return { status: 'pending', response: metadata() }
      if (status !== 'completed') throw Error('video failed')
      const data = Buffer.from(await (await request(path + '/content', abortSignal)).arrayBuffer())
      const mediaType = videoMimes[videoExtension(data)]
      if (!mediaType) throw Error('invalid video container')
      return { status, videos: [{ type: 'binary', data, mediaType }], warnings: [], response: metadata() }
    },
  }
}

export async function generateMedia(item, apiKey, { input, image, videoInput, signal }) {
  const { baseURL, video, provider: id } = item
  const abortSignal = AbortSignal.any([signal, AbortSignal.timeout(video ? videoTimeout : 180000)])
  const { size, aspectRatio, duration, resolution, imageSize, area, quality, outputFormat, reasoningStrength } = item.options ?? {}
  const options = { maxRetries: 0, abortSignal, aspectRatio }
  const compatible = id === 'openai-compatible'
  const service = video && compatible ? null :
    await factories[id]({ apiKey, baseURL, fetch: transport(baseURL, video ? maxVideo : 46 << 20, id) })
  if (video) {
    const model = compatible ? compatibleVideo(item, apiKey) : service.video(item.model)
    const result = await generateVideo({ ...options, model, download, duration,
      ...(id === 'prodia' && resolution ? { providerOptions: { prodia: { resolution } } } : { resolution }),
      ...(videoInput && { resolution: resolution ?? '1920x1080', inputReferences: [{ type: 'file', mediaType:'video/mp4', data: videoInput }] }),
      ...(model.doStart && { poll: { timeoutMs: videoTimeout } }),
      prompt: image ? { text: input, image: image.bytes } : input })
    const bytes = result.video.uint8Array
    if (bytes.length > maxVideo) throw Error('video too large')
    return Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  }
  const result = await generateImage({ ...options, model: service.imageModel(item.model),
    prompt: image ? { text: input, images: [image.bytes] } : input, size: size ?? (item.size && item.size !== 'auto' ? item.size : undefined),
    providerOptions: compatible ? { relink: { response_format: 'b64_json',
      ...(item.steps && { steps: item.steps }) } } :
      imageSize ? { [id]: { imageConfig: { imageSize } } } :
      area ? { minimax: { area } } :
      quality || outputFormat || reasoningStrength ? { [id]: { quality, outputFormat, reasoningStrength } } : {},
  })
  const bytes = result.image.uint8Array
  if (id === 'quiverai') return renderVector(bytes)
  return Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength)
}

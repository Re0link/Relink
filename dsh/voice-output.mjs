import { synthesizeReader } from './features.mjs'
import { voiceProviders, specialAudioPurpose } from './media-providers.mjs'
import { credentialRef } from '@deepseek-ai/dsh-credentials'
import { registerRelinkRpc } from './host-rpc.mjs'

const maxAudioBytes = 2 * 1024 * 1024
const miniMaxModels = /^speech-(?:2\.[68]|0[12])-(?:hd|turbo)$/
const miniMaxEmotions = ['happy', 'sad', 'angry', 'fearful', 'disgusted', 'surprised', 'calm']
const elevenTags = ['[happy]', '[sad]', '[angry]', '[curious]', '[whispers]', '[laughs]', '[sighs]']
const number = (id, label, min, max, step, initial) => ({ id, label, min, max, step, initial })
const stability = number('stability', '稳定度', 0, 1, 0.05, 0.5)
const v3Stability = { ...stability, choices: ['灵动', '自然', '稳定'] }
const elevenControls = [
  number('speed', '语速', 0.7, 1.2, 0.05, 1), stability,
  number('similarity_boost', '音色相似度', 0, 1, 0.05, 0.75),
  number('style', '风格夸张度', 0, 1, 0.05, 0),
  { id: 'use_speaker_boost', label: '音色增强', initial: true },
]
const miniMaxControls = [
  number('speed', '语速', 0.5, 2, 0.05, 1),
  number('vol', '音量', 0.1, 10, 0.1, 1),
  number('pitch', '音调', -12, 12, 1, 0),
]

function voiceSettings(controls, values) {
  const settings = {}
  for (const control of controls) {
    const value = values?.[control.id]
    if (typeof control.initial === 'boolean' ? typeof value === 'boolean' :
      Number.isFinite(value) && value >= control.min && value <= control.max &&
      (!control.choices || [0, 0.5, 1].includes(value)) &&
      (control.id !== 'pitch' || Number.isInteger(value))) settings[control.id] = value
  }
  return settings
}

function voiceItem(id, name, category, preview, settings, row) {
  if (typeof id !== 'string' || !id.trim() || id.length > 150) return null
  const tags = {}
  for (const [field, value] of Object.entries({
    gender: row.labels?.gender ?? row.gender,
    language: row.labels?.language ?? row.language ?? row.verified_languages?.[0]?.language,
    accent: row.labels?.accent ?? row.accent,
    tone: row.labels?.tone ?? row.labels?.descriptive ?? row.tone,
  })) {
    if (typeof value === 'string' && value.trim() && value.length <= 64) tags[field] = value.trim()
  }
  return { id, ...(Object.keys(tags).length ? { tags } : {}), name: typeof name === 'string' && name.trim() ? name : id, category,
    ...(typeof preview === 'string' && preview.startsWith('https://') ? { preview } : {}),
    ...(settings && Object.keys(settings).length ? { settings } : {}) }
}

const geminiVoices = 'Kore Puck Charon Zephyr Fenrir Leda Orus Aoede Callirrhoe Autonoe Enceladus Iapetus Umbriel Algieba Despina Erinome Algenib Rasalgethi Laomedeia Achernar Alnilam Schedar Gacrux Pulcherrima Achird Zubenelgenubi Vindemiatrix Sadachbia Sadaltager Sulafat'
const openaiVoices = 'alloy ash ballad coral echo fable nova onyx sage shimmer verse marin cedar'
const builtInVoices = {
  openai: openaiVoices, azure: openaiVoices, google: geminiVoices, vertex: geminiVoices,
  xai: 'eve ara rex sal leo', deepgram: 'thalia andromeda apollo arcas asteria athena atlas aurora',
}
const protocols = {
  ...Object.fromEntries(voiceProviders.map(id => [id, {
    controls: () => id === 'openai' || id === 'azure' ? [number('speed', '语速', 0.25, 4, 0.05, 1)] : [],
    emotions: () => [],
    local(profile) {
      const ids = new Set((builtInVoices[id] ?? '').split(' '))
      ids.add(profile.voice)
      return [...ids].filter(Boolean).map(voice => voiceItem(voice, voice, '', null, null, {}))
    },
  }])),
  elevenlabs: {
    base: 'https://api.elevenlabs.io/v1',
    emotions: model => ['eleven_v3', 'eleven_v4'].includes(model) ? elevenTags : [],
    controls: model => model === 'eleven_v3' ? [v3Stability] :
      /^eleven_(?:multilingual_v2|flash_v2(?:_5)?|turbo_v2(?:_5)?)$/.test(model) ? elevenControls : [],
    catalog(profile, key, cursor) {
      const query = new URLSearchParams({ page_size: '50', include_total_count: 'false' })
      if (cursor) query.set('next_page_token', cursor)
      return { url: `${profile.base.replace(/\/v1$/, '')}/v2/voices?${query}`, headers: { 'xi-api-key': key } }
    },
    voices(payload, controls) {
      if (!Array.isArray(payload.voices)) throw new Error('catalog')
      return { voices: payload.voices.filter(Boolean).map(row => voiceItem(row.voice_id, row.name,
        typeof row.category === 'string' ? row.category : '', row.preview_url,
        voiceSettings(controls, row.settings), row)).filter(Boolean),
        cursor: payload.has_more && typeof payload.next_page_token === 'string' ? payload.next_page_token : null }
    },
  },
  minimax: {
    base: 'https://api.minimax.cn/v1',
    controls: model => miniMaxModels.test(model) ? miniMaxControls : [],
    catalog(profile, key) {
      return { url: `${profile.base}/get_voice`, method: 'POST',
        headers: { authorization: `Bearer ${key}`, 'content-type': 'application/json' },
        body: JSON.stringify({ voice_type: 'all' }) }
    },
    voices(payload) {
      if (payload.base_resp?.status_code !== 0) throw new Error('catalog')
      const voices = ['voice_cloning', 'voice_generation', 'system_voice'].flatMap(category =>
        (Array.isArray(payload[category]) ? payload[category] : []).filter(Boolean).map(row =>
          voiceItem(row.voice_id, row.voice_name, category, null, null, row)).filter(Boolean))
      return { voices }
    },
    emotions(model) {
      if (!miniMaxModels.test(model)) return []
      return model.startsWith('speech-2.6-') ? [...miniMaxEmotions, 'fluent', 'whisper'] : miniMaxEmotions
    },
  },
  fish: {
    base: 'https://api.fish.audio',
    controls: () => [number('speed', '语速', 0.5, 2, 0.05, 1)],
    emotions: () => [],
    catalog(profile, key, cursor) {
      if (cursor != null && !/^[1-9][0-9]{0,5}$/.test(cursor)) throw Error('page')
      return { url: profile.base + '/model?page_size=50&page_number=' + (cursor ?? 1),
        headers: { authorization: 'Bearer ' + key } }
    },
    voices(payload, controls, cursor) {
      if (!Array.isArray(payload.items)) throw Error('catalog')
      const page = Number(cursor ?? 1)
      return { voices: payload.items.filter(Boolean).map(row =>
        voiceItem(row._id, row.title, '', row.samples?.[0]?.audio, null,
          { language: row.languages?.[0], gender: row.gender })).filter(Boolean),
        cursor: payload.items.length && payload.has_more ? String(page + 1) : null }
    },
  },
}

const readerAdapter = { emotions: () => [], controls: () => [] }

export function voiceProfile(value, owner) {
  if (value?.protocol === 'deepseek-tts') {
    if (value.id !== 'deepseek-tts' || typeof value.voice !== 'string' || value.voice.length > 150) return null
    return { id: value.id, protocol: value.protocol, voice: value.voice, adapter: readerAdapter }
  }
  const platform = typeof value?.protocol === 'string' && value.protocol.startsWith('plugin:')
    ? owner?.get?.('relinkMediaPlatforms')?.voice(value.protocol,value.base) : undefined
  if (!value || (!platform && !Object.hasOwn(protocols, value.protocol)) ||
      typeof value.id !== 'string' || !/^[a-f\d]{32}$/.test(value.id) ||
      typeof value.voice !== 'string' || value.voice.length > 150 ||
      typeof value.model !== 'string' || !/^[\w./:-]{1,140}$/.test(value.model) || value.model.split("/").some(part => !part || part === "." || part === "..") ||
      typeof value.base !== 'string' || value.base.length > 500) return null
  const protocol = platform ? {platform,emotions:()=>[],controls:()=>[]} : protocols[value.protocol]
  try {
    const base = new URL(value.base || protocol.base)
    if (base.protocol !== 'https:' || base.username || base.password || base.search || base.hash) return null
    return { ...value, base: base.href.replace(/\/+$/, ''), adapter: protocol }
  } catch { return null }
}

export function voiceOutputGuide(profile) {
  if (!profile?.voice.trim() || unsupportedSpeech(profile)) return ''
  const emotions = profile.adapter.emotions(profile.model)
  return [
    '当对方想听你说话，或这句用声音说更自然时，可以发一段短语音。普通文字照常发。',
    '一段语音就是一条消息。另起一段，在开头写【语音】，紧跟要说的台词。同一句话只发一次。',
    '台词最多 300 字，写成可以直接念出来的话。',
    ...(emotions.length ? [
      `当前语音模型可用的原生标签：${emotions.join('、')}。`,
      `需要指定情绪时，用【语音:${emotions[0]}】你终于回来啦！这样的格式。完整照写标签，每条只选一个。`,
    ] : []),
  ].join('\n')
}

async function readBounded(response, limit) {
  const chunks = []
  let size = 0
  for await (const chunk of response.body) {
    size += chunk.byteLength
    if (size > limit) throw new Error('audio limit')
    chunks.push(chunk)
  }
  return Buffer.concat(chunks, size)
}

const keyFor = async (owner, profile) => (await owner.credentials.resolve(credentialRef(`RELINK_VOICE_${profile.id.toUpperCase()}`)))?.value
const signalFor = signal => AbortSignal.any([signal, AbortSignal.timeout(20_000)])
const fail = message => ({ ok: false, error: { code: 'relink/voice-output', message } })

function unsupportedSpeech(profile) {
  return ['fal','elevenlabs'].includes(profile.protocol) && specialAudioPurpose(profile.model)
}

export async function synthesizeVoice(owner, args, signal) {
  const profile = voiceProfile(args?.profile,owner)
  const text = typeof args?.text === 'string' ? args.text.trim() : ''
  const emotion = args?.emotion
  if (profile && unsupportedSpeech(profile)) return fail('这个模型不能直接配音，请更换语音合成模型')
  if (!profile?.voice.trim() || !text || [...text].length > (args.readAloud === true ? 5000 : 300) ||
      (emotion != null && !profile.adapter.emotions(profile.model).includes(emotion))) return fail('语音配置或情绪标签无效')
  try {
    if (profile.adapter === readerAdapter) {
      return synthesizeReader(owner, {text, voice:profile.voice}, signal)
    }
    const key = args.apiKey?.trim() || await keyFor(owner, profile)
    if (!key) return fail('请先填写语音提供商的 API Key')
    if (profile.adapter.platform) {
      const result = await profile.adapter.platform.generate({
        kind:'speech', input:text, voice:profile.voice, signal:signalFor(signal),
      },profile,key)
      const bytes = result?.bytes
      if (!(bytes instanceof Uint8Array) || bytes.byteLength > maxAudioBytes || bytes.byteLength < 12) return fail('音频无效')
      const value = Buffer.from(bytes.buffer,bytes.byteOffset,bytes.byteLength)
      const wave = value.toString('ascii',0,4)==='RIFF' && value.toString('ascii',8,12)==='WAVE'
      const mp3 = value.toString('ascii',0,3)==='ID3' || (value[0]===255 && (value[1]&224)===224)
      if (!(result.ext==='wav' && wave || result.ext==='mp3' && mp3)) return fail('音频格式无效')
      return {ok:true,value}
    }
    const { generateVoice } = await import('./media-sdk.mjs')
    const settings = voiceSettings(profile.adapter.controls(profile.model), profile.settings)
    const value = await generateVoice(profile, key, text, emotion, settings, signalFor(signal), maxAudioBytes)
    return { ok: true, value }
  } catch (error) {
    if (Number.isInteger(error.statusCode)) return fail('语音提供商返回 HTTP ' + error.statusCode)
    return fail('语音合成失败，请检查网络和提供商配置')
  }
}

export function installVoiceOutput(owner) {
  const catalog = registerRelinkRpc(owner.connection, 'relinkVoice/catalog', async (args, signal) => {
    const profile = voiceProfile(args?.profile,owner)
    const cursor = args?.cursor
    if (!profile || (cursor != null && (typeof cursor !== 'string' || cursor.length > 2048))) return fail('语音配置无效')
    try {
      if (profile.adapter === readerAdapter) {
        const catalog = owner.get('textToSpeech')?.snapshot()
        const provider = catalog?.providers.find(p => p.id === profile.id && p.id === catalog.selected)
        if (provider?.availability.phase !== 'ready') return fail('请登录 DeepSeek 或配置 API Key')
        const voices = provider.voices.map(id => voiceItem(id, id, 'system_voice', null, null, {
          gender: id === 'stella' ? 'female' : id === 'tide' ? 'male' : undefined,
        }))
        return {ok:true, value:{voices, controls:[]}}
      }
      if (profile.adapter.local) {
        return { ok: true, value: { voices: profile.adapter.local(profile), controls: profile.adapter.controls(profile.model) } }
      }
      const key = args.apiKey?.trim() || await keyFor(owner, profile)
      if (!key) return fail('请先填写语音提供商的 API Key')
      if (profile.adapter.platform) {
        const page = await profile.adapter.platform.voices({cursor,signal:signalFor(signal)},profile,key)
        const voices = page.voices.map(row => voiceItem(row.id,row.name,'',null,null,row)).filter(Boolean)
        return {ok:true,value:{voices,controls:[],cursor:page.cursor ?? null}}
      }
      const { url, ...request } = profile.adapter.catalog(profile, key, cursor)
      const response = await fetch(url, { ...request, redirect: 'error', signal: signalFor(signal) })
      if (!response.ok) {
        await response.body?.cancel()
        return fail(response.status === 401 || response.status === 403 ? '无法读取音色，请检查 API Key 的音色读取权限' : `音色目录返回 HTTP ${response.status}`)
      }
      const controls = profile.adapter.controls(profile.model)
      const payload = JSON.parse((await readBounded(response, 4 * maxAudioBytes)).toString('utf8'))
      return { ok: true, value: { ...profile.adapter.voices(payload, controls, cursor), controls } }
    } catch {
      return fail('无法读取音色目录，请检查网络和提供商配置')
    }
  })
  const synthesize = registerRelinkRpc(owner.connection, 'relinkVoice/synthesize', async (args, signal) => {
    const result = await synthesizeVoice(owner, args, signal)
    return result.ok ? { ok: true, value: { audio: result.value.toString('base64') } } : result
  })
  return () => Promise.all([catalog(), synthesize()])
}

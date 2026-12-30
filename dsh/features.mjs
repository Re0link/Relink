import z from '@deepseek-ai/schemastery'
import { registerRelinkRpc } from './host-rpc.mjs'

export const name = 'relink-features'
export const inject = ['connection','settings']
export const Config = z.object({
  memory: z.boolean().default(true).volatile(),
  translation: z.boolean().default(false).volatile(),
})

const speechErrors = new Map([
  ['disabled', '朗读已关闭'],
  ['sign-in-required', '朗读授权不可用，请检查 DeepSeek 登录状态'],
  ['api-key-invalid', '朗读服务未接受 API 密钥，请检查密钥'],
  ['quota-exceeded', '朗读服务额度不足'],
  ['rate-limited', '朗读请求过于频繁，请稍后重试'],
  ['timeout', '朗读请求超时，请重试'],
  ['service-unavailable', '暂时无法连接朗读服务，请稍后重试'],
  ['voice', '朗读音色已更改，请重新选择音色'],
  ['text-rejected', '朗读服务未接受这段文字，请换一段试试'],
  ['too-long', '内容过长，请分段朗读'],
  ['audio', '朗读服务未返回可播放的音频'],
])

function speechFailure(reason) {
  return {ok:false,error:{code:'features/speech',message:speechErrors.get(reason) ?? '语音合成失败，请稍后重试'}}
}

export function apply(ctx, config) {
  ctx.provide('relinkFeatures',config)
  ctx.effect(()=>registerRelinkRpc(ctx.connection,'relinkFeatures/status',async ({key,enabled})=>{
    if (key === 'readAloud' && enabled == null) {
      const catalog = ctx.get('textToSpeech')?.snapshot()
      const provider = catalog?.providers.find(p => p.id === 'deepseek-tts' && p.id === catalog.selected)
      return {ok:true,value:{enabled:true,provider}}
    }
    if (!Object.hasOwn(config,key) || (enabled!=null && typeof enabled!=='boolean')) {
      return {ok:false,error:{code:'features/invalid',message:'无效的插件设置'}}
    }
    try {
      if (enabled!=null && config[key].get()!==enabled) {
        await ctx.settings.mutate(name,[{op:'set',path:[key],value:enabled}])
      }
      return {ok:true,value:{enabled:config[key].get()}}
    } catch {
      return {ok:false,error:{code:'features/save',message:'无法保存插件设置'}}
    }
  }))

  ctx.effect(() => registerRelinkRpc(ctx.connection, 'relinkFeatures/translate', async ({parts, sessionId, locale}, signal) => {
    if (!config.translation.get()) return {ok:true, value:{}}
    try {
      const service = ctx.get('cotTranslation')
      const {preferences, maxTextChars} = await service.limits(signal)
      const {provider, targetLanguage} = preferences
      const translations = []
      for (const text of parts) {
        let translated = ''
        for (let i = 0; i < text.length;) {
          if (!config.translation.get()) return {ok:true, value:{}}
          let end = Math.min(text.length, i + maxTextChars)
          if (end < text.length && /[\uD800-\uDBFF]/.test(text[end-1])) end--
          translated += await service.translate({
            sessionId, provider, text:text.slice(i, end),
            targetLanguage:targetLanguage === 'auto' ? locale : targetLanguage,
          }, signal)
          i = end
        }
        translations.push(translated)
      }
      return {ok:true,value:{translations}}
    } catch {
      return {ok:false,error:{code:'features/translation',message:'翻译失败，请检查翻译服务和模型设置'}}
    }
  }))
  ctx.effect(() => registerRelinkRpc(ctx.connection, 'relinkFeatures/speak', async (args, signal) => {
    const result = await synthesizeReader(ctx, args, signal)
    return result.ok ? {ok:true,value:{audio:result.value.toString('base64')}} : result
  }))
}

export async function synthesizeReader(ctx, {text, voice}, signal) {
  try {
    const service = ctx.get('textToSpeech')
    if (!service) return speechFailure('service-unavailable')
    if (typeof text !== 'string' || !text.trim()) return speechFailure('text-rejected')
    let spec
    try {
      spec = service.resolve({text, voice})
    } catch (error) {
      // DSH throws an unclassified length error. Only inspect the catalog on failure.
      if (!error?.code) {
        const {providers, selected} = service.snapshot()
        const provider = providers.find(p => p.id === selected)
        if (text.length > provider?.maxCharacters) return speechFailure('too-long')
        if (provider?.voices && !provider.voices.includes(voice)) return speechFailure('voice')
      }
      throw error
    }
    const {audio} = spec.provider.info
    if (spec.provider.info.id !== 'deepseek-tts' || spec.voice !== voice) return speechFailure('voice')
    if (audio.encoding !== 'pcm-s16le') return speechFailure('audio')
    const chunks = []
    let bytes = 0
    for await (const chunk of service.synthesize(spec,signal)) {
      bytes += chunk.byteLength
      if (bytes > 32 * 1024 * 1024) return speechFailure('too-long')
      chunks.push(chunk)
    }
    if (!bytes || bytes % 2) return speechFailure('audio')
    const header = Buffer.alloc(44)
    header.write('RIFF')
    header.writeUInt32LE(36+bytes,4)
    header.write('WAVEfmt ',8)
    header.writeUInt32LE(16,16)
    header.writeUInt16LE(1,20)
    header.writeUInt16LE(1,22)
    header.writeUInt32LE(audio.sampleRate,24)
    header.writeUInt32LE(audio.sampleRate*2,28)
    header.writeUInt16LE(2,32)
    header.writeUInt16LE(16,34)
    header.write('data',36)
    header.writeUInt32LE(bytes,40)
    return {ok:true,value:Buffer.concat([header,...chunks])}
  } catch (error) {
    return speechFailure(error?.code)
  }
}

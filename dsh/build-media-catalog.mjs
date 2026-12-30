import { readFileSync, writeFileSync } from 'node:fs'
import { imageProviders, videoProviders, voiceProviders, specialAudioPurpose } from './media-providers.mjs'
import { voiceProfile } from './voice-output.mjs'

const packages = {
  fish:'fish-audio', vertex:'google-vertex', bedrock:'amazon-bedrock', bfl:'black-forest-labs',
}
const catalog = { voice:{}, image:{}, video:{} }
const directory = new URL('./media-catalog.json', import.meta.url)

function modelIds(source, kind) {
  const models = new Set()
  for (const entry of source.matchAll(/declare const (\w*?)(image|speech|video)Model(Definitions|Entries|Catalog|Ids): (?:\{\n([\s\S]*?)\n\};|readonly \[([^\n]+)\])/gi)) {
    if (entry[2].toLowerCase() !== kind) continue
    const keys = entry[4] ? entry[4].matchAll(/^  (?:readonly )?'?([^':\s]+(?::\d+)?)'?:/gm) : entry[5].matchAll(/'([^']+)'/g)
    for (const [, id] of keys) models.add(id)
  }
  for (const [, id, types] of source.matchAll(/readonly '([^']+)': \{\n    readonly types: readonly \[([^\]]+)\]/g))
    if (types.includes('"' + kind + '"')) models.add(id)
  return [...models].filter(id => /^[\w./:-]{1,140}$/.test(id))
}

const ratio = ['1:1','4:3','3:4','16:9','9:16']
const wide = ['16:9','9:16']
const sizes = ['1024x1024','768x1024','1024x768']
const hd = ['1280x720','720x1280','1920x1080','1080x1920']
const formats = ['png','jpeg','webp']
function imageOptions(provider, id, caps) {
  const size = Array.isArray(caps?.sizes) ? caps.sizes.filter(x => /^\d+x\d+$/.test(x)) : []
  if (provider === 'openai') return {
    ...(size.length && { size }),
    ...(id.startsWith('gpt-image-1') && { quality:['low','medium','high'], outputFormat:formats }),
  }
  if (provider === 'meta') return { size:['1024x1024','1536x1024','1024x1536'], outputFormat:formats, reasoningStrength:['low','high'] }
  if (provider === 'minimax') return { aspectRatio:ratio, area:['1K','2K','4K'] }
  if (provider === 'bytedance') return { size:['2048x2048','2304x1728','1728x2304','2560x1440','1440x2560'] }
  if (['google','vertex'].includes(provider)) return { aspectRatio:ratio, ...(/gemini-3/.test(id) && { imageSize:['1K','2K','4K'] }) }
  if (['xai','klingai','luma'].includes(provider) || provider === 'replicate' && id.includes('flux')) return { aspectRatio:ratio }
  if (provider === 'fal' && /flux/.test(id)) return { aspectRatio:ratio }
  if (provider === 'topaz') return { size:hd }
  if (size.length) return { size }
  if (['prodia','deepinfra','bedrock','togetherai','fireworks','bfl'].includes(provider) && /flux|nova-canvas|schnell/i.test(id)) return { size:sizes }
  return {}
}
function videoOptions(provider, id) {
  if (provider === 'minimax') return { aspectRatio:ratio, duration:[5,8,10,15], resolution:id.endsWith('Max') ? ['480P','768P'] : ['768P','2K'] }
  if (provider === 'meta') return { aspectRatio:ratio, duration:[5,10] }
  if (provider === 'google' || provider === 'vertex') return { aspectRatio:wide, duration:id.startsWith('veo-2') ? [5,6,8] : [4,6,8] }
  if (provider === 'bytedance') return { aspectRatio:ratio, duration:[5,10], resolution:['480p','720p'] }
  if (provider === 'alibaba') return { resolution:hd, duration:[5,10] }
  if (provider === 'klingai' && id.endsWith('i2v')) return { duration:[5,10] }
  if (provider === 'klingai' || provider === 'tencent' && id.startsWith('kling')) return { aspectRatio:[...wide,'1:1'], duration:[5,10] }
  if (provider === 'xai' || provider === 'bfl') return { aspectRatio:ratio, duration:[5,10] }
  if (provider === 'heygen' || provider === 'fal' && id.startsWith('luma')) return { aspectRatio:wide }
  if (provider === 'prodia') return { resolution:['480p','720p'] }
  if (provider === 'topaz') return { resolution:hd }
  return {}
}

for (const [kind, providers] of Object.entries({voice:voiceProviders, image:imageProviders, video:videoProviders})) {
  for (const provider of providers) {
    if (provider === 'openai-compatible') continue
    const entry = catalog[kind][provider] = { models:{} }
    let ids = [], capabilities
    if (provider !== 'gateway' && provider !== 'azure') {
      const pkg = '@ai-sdk/' + (packages[provider] ?? provider)
      const source = readFileSync(new URL(import.meta.resolve(pkg).replace(/index.js$/, 'index.d.ts')), 'utf8').replaceAll('\r','')
      ids = modelIds(source, kind === 'voice' ? 'speech' : kind)
      const sdk = await import(pkg)
      capabilities = Object.entries(sdk).find(([key]) => key.endsWith('ModelCapabilities'))?.[1]
    }
    if (provider === 'bfl' && kind === 'image' && !ids.includes('flux-2-pro')) ids.push('flux-2-pro')
    if (provider === 'gateway') ids = kind === 'voice' ? ['openai/gpt-4o-mini-tts'] : kind === 'image' ? ['openai/gpt-image-1.5'] : ['xai/grok-imagine-video']
    if (provider === 'bytedance') ids = [...new Set([...ids,...(kind === 'image'
      ? ['doubao-seedream-5-0-lite-260128','doubao-seedream-4-5-251128','doubao-seedream-4-0-250828']
      : ['doubao-seedance-2-0-260128','doubao-seedance-2-0-fast-260128','doubao-seedance-1-5-pro-251215'])])]
    if (kind === 'voice' && provider === 'minimax') {
      const source = readFileSync(new URL('./node_modules/@minimax-ai/ai-sdk-provider/dist/index.d.ts', import.meta.url),'utf8')
      ids = [...source.match(/type MinimaxSpeechModelId = (.+)/)[1].matchAll(/'([^']+)'/g)].map(m => m[1])
    }
    if (kind === 'voice' && ['hume','xai'].includes(provider)) ids = ['default']
    if (kind === 'voice') {
      entry.purposes = {}
      for (const id of ids) {
        const purpose = specialAudioPurpose(id)
        if (purpose) entry.purposes[id] = purpose
      }
      const profile = voiceProfile({protocol:provider, id:'0'.repeat(32), voice:'', model:'test',base:'https://localhost'})
      if (profile.adapter.local) entry.voices = profile.adapter.local(profile).map(v => v.id)
      else entry.remote = true
      entry.controls = {}
      for (const model of ids) {
        const controls = profile.adapter.controls(model)
        entry.models[model] = controls.map(control => {
          const key = control.choices ? control.id + 'Choices' : control.id
          entry.controls[key] = control
          return key
        })
      }
    } else {
      for (const id of ids) {
        const caps = capabilities?.(id)?.endpoints?.[kind]?.capabilities
        entry.models[id] = kind === 'video' ? videoOptions(provider, id) : imageOptions(provider, id, caps)
      }
    }
  }
}
const serialized = JSON.stringify(catalog) + '\n'
if (process.argv.includes('--check')) {
  if (readFileSync(directory,'utf8').replaceAll('\r','') !== serialized) throw Error('Refresh the SDK catalog with pnpm --dir dsh media:catalog')
} else writeFileSync(directory, serialized)

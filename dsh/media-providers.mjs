export const factories = {
  openai: async options => (await import('@ai-sdk/openai')).createOpenAI(options),
  google: async options => (await import('@ai-sdk/google')).createGoogle(options),
  meta: async options => (await import('@ai-sdk/meta')).createMeta(options),
  bytedance: async options => (await import('@ai-sdk/bytedance')).createByteDance(options),
  minimax: async options => (await import('@ai-sdk/minimax')).createMiniMax({ ...options, imageBaseURL: options.baseURL, videoBaseURL: options.baseURL.replace(/\/v1$/, '') }),
  klingai: async options => (await import('@ai-sdk/klingai')).createKlingAI(options),
  xai: async options => (await import('@ai-sdk/xai')).createXai(options),
  alibaba: async options => (await import('@ai-sdk/alibaba')).createAlibaba({ ...options, videoBaseURL: options.baseURL }),
  fal: async options => (await import('@ai-sdk/fal')).createFal(options),
  replicate: async options => (await import('@ai-sdk/replicate')).createReplicate({ ...options, apiToken: options.apiKey }),
  bfl: async options => (await import('@ai-sdk/black-forest-labs')).createBlackForestLabs(options),
  vertex: async options => (await import('@ai-sdk/google-vertex')).createGoogleVertex(options),
  azure: async options => (await import('@ai-sdk/azure')).createAzure(options),
  bedrock: async options => (await import('@ai-sdk/amazon-bedrock')).createAmazonBedrock({ ...options, region: 'us-east-1' }),
  deepinfra: async options => (await import('@ai-sdk/deepinfra')).createDeepInfra(options),
  fireworks: async options => (await import('@ai-sdk/fireworks')).createFireworks(options),
  togetherai: async options => (await import('@ai-sdk/togetherai')).createTogetherAI(options),
  luma: async options => (await import('@ai-sdk/luma')).createLuma(options),
  heygen: async options => (await import('@ai-sdk/heygen')).createHeyGen(options),
  prodia: async options => (await import('@ai-sdk/prodia')).createProdia(options),
  quiverai: async options => (await import('@ai-sdk/quiverai')).createQuiverAI(options),
  tencent: async options => (await import('@ai-sdk/tencent')).createTencent(options),
  topaz: async options => (await import('@ai-sdk/topaz')).createTopaz(options),
  gateway: async options => (await import('ai')).createGateway(options),
  elevenlabs: async options => (await import('@ai-sdk/elevenlabs')).createElevenLabs(options),
  fish: async options => (await import('@ai-sdk/fish-audio')).createFishAudio(options),
  deepgram: async options => (await import('@ai-sdk/deepgram')).createDeepgram(options),
  cartesia: async options => (await import('@ai-sdk/cartesia')).createCartesia(options),
  assemblyai: async options => (await import('@ai-sdk/assemblyai')).createAssemblyAI(options),
  hume: async options => (await import('@ai-sdk/hume')).createHume(options),
  inworld: async options => (await import('@ai-sdk/inworld')).createInworld(options),
  mistral: async options => (await import('@ai-sdk/mistral')).createMistral(options),
  'openai-compatible': async options => (await import('@ai-sdk/openai-compatible')).createOpenAICompatible({ ...options, name: 'relink' }),
}
export const imageProviders = ['openai', 'google', 'meta', 'bytedance', 'minimax', 'klingai', 'xai', 'fal', 'replicate', 'bfl', 'vertex', 'azure', 'bedrock', 'deepinfra', 'fireworks', 'togetherai', 'luma', 'prodia', 'quiverai', 'topaz', 'gateway', 'openai-compatible']
export const videoProviders = ['google', 'meta', 'bytedance', 'minimax', 'klingai', 'xai', 'alibaba', 'fal', 'replicate', 'bfl', 'vertex', 'heygen', 'prodia', 'tencent', 'topaz', 'gateway', 'openai-compatible']
export const voiceProviders = ['openai', 'google', 'minimax', 'xai', 'fal', 'vertex', 'azure', 'gateway', 'elevenlabs', 'fish', 'deepgram', 'cartesia', 'assemblyai', 'hume', 'inworld', 'mistral']

export function specialAudioPurpose(id) {
  if (id.startsWith('music_')) return '音乐生成'
  if (id.includes('text_to_sound')) return '音效生成'
  if (id.includes('voice-clone')) return '声音克隆'
  if (id.includes('voice-design')) return '音色设计'
}

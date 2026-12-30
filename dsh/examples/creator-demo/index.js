export const name = 'relink-creator-demo'
export const inject = ['relinkMedia', 'relinkMediaPlatforms','relinkCreator']

async function pixel({ signal }) {
  signal.throwIfAborted()
  const bytes = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64')
  return { bytes, ext: 'png' }
}

export function apply(ctx) {
  ctx.effect(()=>ctx.relinkCreator.register({
    id:'studio',name:'画室信息',operations:[{
      id:'size',description:'查询离线画室的图片边长',write:false,
      parameters:{type:'object',properties:{}},
      output:{type:'object',properties:{pixels:{type:'integer'}},required:['pixels']},
      execute:()=>({pixels:1}),
    }],
  }))
  ctx.effect(() => ctx.relinkMedia.register({
    id: 'creator.demo', label: '离线像素', capabilities: ['image'],
    generate: pixel,
  }))
  ctx.effect(() => ctx.relinkMediaPlatforms.register({
    providerId: 'demo', kind: 'image', label: '离线画室',
    model: 'demo-v1', baseURL: 'https://example.invalid/test/',
    async generate(input) {
      if (input.model !== 'demo-v1') throw Error('Unknown test model')
      return pixel(input)
    },
  }))
}

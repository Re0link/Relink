import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

export const name = 'relink-offline-media'
export const inject = ['relinkMedia']

function run(file, args, signal, stdin = '') {
  return new Promise((resolve, reject) => {
    const child = execFile(file, args, { windowsHide: true, signal, timeout: 30000 },
      error => error ? reject(error) : resolve())
    child.stdin.on('error', () => {})
    child.stdin.end(stdin)
  })
}

const tts = `
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Speech
$data = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::In.ReadToEnd())) | ConvertFrom-Json
$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
try {
  $voice = $synth.GetInstalledVoices().VoiceInfo | Where-Object { $_.Culture.Name -like 'zh-*' } | Select-Object -First 1
  if ($voice) { $synth.SelectVoice($voice.Name) }
  $synth.SetOutputToWaveFile($data.file)
  $synth.Speak($data.text)
} finally { $synth.Dispose() }`

async function generate({ kind, input, signal, image }) {
  const dir = await mkdtemp(join(tmpdir(), 'relink-demo-'))
  const ext = { speech: 'wav', video: 'mp4', image: 'png' }[kind]
  const file = join(dir, 'sample.' + ext)
  try {
    if (kind === 'speech') {
      await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', tts],
        signal, Buffer.from(JSON.stringify({ text: input, file })).toString('base64'))
    } else {
      const hash = createHash('sha256').update(input).digest('hex')
      const source = image ? ['-protocol_whitelist', 'file', '-f', 'image2', '-pattern_type', 'none', '-i', join(dir, 'frame.' + (image.mime === 'image/png' ? 'png' : 'jpg'))]
        : ['-f', 'lavfi', '-i', 'gradients=s=720x720:c0=0x' + hash.slice(0, 6) + ':c1=0x' +
          hash.slice(6, 12) + ':c2=0xffdfbc:n=3:x0=0:y0=0:x1=720:y1=720:seed=12']
      if (image) await writeFile(source.at(-1), image.bytes)
      const options = kind === 'image' ? ['-frames:v', '1'] : [
        '-vf', 'scale=1080:1080:force_original_aspect_ratio=increase,crop=1080:1080,zoompan=z=1+on*0.004:x=iw/2-iw/zoom/2:y=ih/2-ih/zoom/2:d=48:s=720x720:fps=24',
        '-frames:v', '48', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-movflags', '+faststart',
      ]
      await run(process.env.RELINK_FFMPEG || 'ffmpeg', ['-v', 'error', '-nostdin', ...source, ...options, file], signal)
    }
    return { ext, bytes: await readFile(file, { signal }) }
  } finally {
    await rm(dir, { recursive: true, force: true, maxRetries: 3 })
  }
}

export function apply(ctx) {
  if (ctx.relinkMedia.version !== 1) throw new Error('需要媒体服务接口 v1')
  ctx.effect(() => ctx.relinkMedia.register({
    id: 'demo.offline',
    label: '本地样例 · 渐变图、推镜视频、系统朗读',
    capabilities: process.platform === 'win32' ? ['image', 'video', 'speech'] : ['image', 'video'],
    generate,
  }))
}

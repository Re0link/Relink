import { unlockCredentials } from './android-credentials.mjs'
import { createInterface } from 'node:readline'
import { credentialRef } from '@deepseek-ai/dsh-credentials'

unlockCredentials()
export const { ctx, shutdown } = await import('./local-host.mjs')

// Keep the credential transfer on the parent's private pipe, outside tool RPCs.
createInterface({input:process.stdin}).on('line', async line => {
  if (!line.startsWith('cloud-media ')) return
  const [, nonce, ...refs] = line.split(' ')
  if (!/^[a-f0-9-]{36}$/.test(nonce)) return
  const result = {}
  try {
    for (const ref of refs) {
      if (!/^RELINK_(IMAGE|VIDEO|VOICE)_[A-F0-9]{32}$/.test(ref)) throw Error()
      const key = await ctx.get('credentials').resolve(credentialRef(ref))
      if (key?.value) result[ref] = key.value
    }
    process.stdout.write('RELINK_CLOUD_MEDIA ' + nonce + ' ' + JSON.stringify(result) + '\n')
  } catch {
    process.stdout.write('RELINK_CLOUD_MEDIA ' + nonce + ' null\n')
  }
})

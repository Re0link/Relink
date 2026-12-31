import { existsSync } from 'node:fs'
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { createRequire } from 'node:module'
import { createInterface } from 'node:readline'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { loadLayeredEnv, loadProfile } from '@deepseek-ai/dsh-app-boot'
import { runProfile } from '@deepseek-ai/dsh/profile-boot'
import { initializeLocalProfile, updateProfilePatch } from './profile-patch.mjs'
import { trackAndroidWork } from './android-work.mjs'

process.stdout.write('RELINK_DSH_STAGE profile\n')
const home = process.env.DSH_HOME
if (!home) throw new Error('DSH_HOME is required')
const profile = join(home, 'profiles', 'relink')
await mkdir(profile, { recursive: true })
const manifestPath = join(profile, 'package.json')
const manifest = await readFile(manifestPath, 'utf8').then(JSON.parse, (error) => {
  if (error.code !== 'ENOENT') throw error
  return { name: '@relink/local-host', private: true }
})
const initialized = initializeLocalProfile(manifest)
if (initialized !== manifest) {
  await writeFile(`${manifestPath}.relink.tmp`, JSON.stringify(initialized, null, 2) + '\n', { mode: 0o600 })
  await rename(`${manifestPath}.relink.tmp`, manifestPath)
}
// The packaged patch is managed by RP. User plugins and settings live in DSH's own files.
// DSH normalizes file names to URLs before mounting them. Store the same
// spelling in YAML so its settings editor matches the exact plugin on write.
const bridge = new URL('./index.js', import.meta.url).href
const preferences = new URL('./model-preferences.mjs', import.meta.url).href
const base = createRequire(import.meta.resolve('@deepseek-ai/dsh-base/package.json'))
const builtInPatch = `- insert:
    - id: webserver
      name: '@deepseek-ai/dsh-host-webserver'
      config: { host: '127.0.0.1', port: 0 }
    - id: connection
      name: '@deepseek-ai/dsh-client-connection'
    - id: file-upload
      name: '@deepseek-ai/dsh-client-file-upload'
    - id: session-controller
      name: '@deepseek-ai/dsh-api-session-controller'
    - id: settings-controller
      name: '@deepseek-ai/dsh-api-settings-controller'
    - id: workspace
      name: '@deepseek-ai/dsh-workspace'
    - id: relink-ui
      name: ${JSON.stringify(bridge)}
      config: { modelEditor: true, plainChat: true }
- id: agent-instructions
  disabled: true
- id: tool-skill
  disabled: true
- id: session-title-llm
  disabled: true
`
const userPatch = join(profile, 'cordis.patch.yml')
const previous = await readFile(userPatch, 'utf8').catch((error) => {
  if (error.code !== 'ENOENT') throw error
})
const removed = new Set()
const profilePatch = updateProfilePatch(previous, builtInPatch, {
  'relink-ui': bridge, 'relink-model-preferences': preferences,
  'relink-chat-platforms':new URL('./chat-platforms.mjs',import.meta.url).href,
  'subagent-model-selection-settings': pathToFileURL(base.resolve('@deepseek-ai/dsh-tool-subagent/model-selection-settings')).href,
  'relink-session-title': new URL('./session-title.mjs', import.meta.url).href,
  'relink-features':new URL('./features.mjs',import.meta.url).href,
}, removed, join(home, 'speech-to-text', 'sensevoice'))
for (const id of removed) {
  await rm(join(home, id), { recursive: true, force: true }).catch(error => console.warn('Plugin cache cleanup failed', error.code))
}
if (previous !== profilePatch) {
  await writeFile(`${userPatch}.relink.tmp`, profilePatch, { mode: 0o600 })
  await rename(`${userPatch}.relink.tmp`, userPatch)
}

const pnpm = fileURLToPath(new URL('./node_modules/pnpm/bin/pnpm.mjs', import.meta.url))
process.stdout.write('RELINK_DSH_STAGE plugins\n')
export const { ctx, shutdown } = await runProfile({
  environment: loadLayeredEnv('dsh'), profile: 'relink',
  patchFiles: [fileURLToPath(new URL('./local-host-auth.patch.yml', import.meta.url))], args: [],
  ...(existsSync(pnpm) ? { packageManager: {
    command: process.execPath,
    args: ['--expose-internals', pnpm],
    env: { DSH_DESKTOP_NODE_EXECUTABLE: process.execPath },
  } } : {}),
  resolvedProfile: {
    // Cordis resolves profile plugins through the owning app's dependencies.
    // Declare the native-client services here instead of pulling in Web bundles.
    installAnchor: fileURLToPath(new URL('./package.json', import.meta.url)),
    get profile() {
      return loadProfile('dsh', 'relink', this.installAnchor, home)
    },
  },
})
ctx.effect(() => trackAndroidWork(ctx, (busy, role) => {
  process.stdout.write('RELINK_DSH_WORK ' + (busy ? JSON.stringify(role ?? {}) : '0') + '\n')
}, reply => process.stdout.write('RELINK_DSH_REPLY ' + JSON.stringify(reply) + '\n')), 'Android foreground work')
ctx.on('relink/approval-alerts', state => {
  process.stdout.write('RELINK_DSH_APPROVALS ' + JSON.stringify(state.items) + '\n')
})
process.stdout.write('RELINK_DSH_STAGE webserver\n')
const invitations = []
ctx.emit('webserver/entry-url', new URL('/connect', ctx.webServer.getOrigin()).href, invitations)
const invitation = invitations[0]?.url
if (!invitation) throw new Error('DSH token authentication did not start')
// The Android parent closes the pipe on process exit. This also covers activity/process kills.
const transport = createInterface({ input: process.stdin })
transport.on('line', (command) => {
  if (command.startsWith('phone ')) {
    const split = command.indexOf(' ', 6)
    if (split >= 0) process.emit('relink-phone', command.slice(6, split), command.slice(split + 1))
    return
  }
  if (command !== 'invite') return
  // Only the parent reads the pipe. The Android bridge never logs this line.
  process.stdout.write(`RELINK_DSH_INVITE ${invitation}\n`)
})
transport.on('close', () => { void shutdown.shutdown(0) })

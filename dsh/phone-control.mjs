import { join } from 'node:path'
import { createHash } from 'node:crypto'
import { readFile, rename, writeFile } from 'node:fs/promises'
import { registerRelinkRpc } from './host-rpc.mjs'

export async function installPhoneControl(ctx, { home, socket, catalog, roleOf, askChoice }) {
  const file = join(home, 'relink-phone.json')
  const stored = await readFile(file, 'utf8').then(JSON.parse, e => {
    if (e.code === 'ENOENT') return {}
    throw e
  })
  let enabled = stored.enabled === true
  let roles = new Set(stored.roles)
  // Each tool lookup and operation checks the live grant, including programs
  // already running when a role is switched off. Never rebuild the registry per turn.
  function available(agent) {
    if (closed || !enabled || !active || !agent) return false
    const id = roleOf(agent)
    return typeof id === 'string' && roles.has(id)
  }
  let active
  let closed = false
  let queue = Promise.resolve()
  function publishPreference() {
    if (process.env.RELINK_NATIVE_RG) process.stdout.write('RELINK_CUA_ENABLED ' + (enabled ? '1' : '0') + '\n')
  }
  function publishAccess(open) {
    if (socket?.startsWith('\0')) process.stdout.write('RELINK_CUA_HOST ' + (open ? process.pid : 0) + '\n')
  }
  function status(roleId) {
    if (roleId !== undefined && (typeof roleId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(roleId))) {
      throw new Error('Invalid phone role')
    }
    return { enabled, connected: !!active, ...(roleId === undefined ? {} : { allowed: roles.has(roleId) }) }
  }
  async function stop() {
    const current = active
    active = undefined
    publishAccess(false)
    await current?.dispose()
  }
  async function start() {
    if (active || !socket || !catalog || closed) return
    const { androidProvider } = await import('./android-cua.mjs')
    if (closed) return
    const allowedApps = Object.entries(JSON.parse(catalog)).map(([pkg, name]) =>
      ({ id: createHash('sha256').update(pkg).digest('hex'), name }))
    const plugin = ctx.plugin(androidProvider(socket, { allowedApps }, available, askChoice))
    try {
      await plugin.await()
      if (closed) await plugin.dispose()
      else {
        active = plugin
        publishAccess(true)
      }
    } catch (error) {
      await plugin.dispose()
      throw error
    }
  }
  async function configure(value, roleId) {
    if (closed || typeof value !== 'boolean') throw new Error('Invalid phone control request')
    const current = status(roleId)
    const master = roleId === undefined
    if (value === (master ? enabled : current.allowed)) return current
    const next = new Set(roles)
    if (!master) {
      if (value) next.add(roleId)
      else next.delete(roleId)
    }
    const nextEnabled = master ? value : enabled
    if (master && value) await start()
    try {
      await writeFile(file + '.tmp', JSON.stringify({ enabled: nextEnabled, roles: [...next] }), { mode: 0o600 })
      await rename(file + '.tmp', file)
    } catch (error) {
      if (master && value) await stop()
      throw error
    }
    roles = next
    enabled = nextEnabled
    if (master) {
      if (!value) await stop()
      publishPreference()
    }
    return status(roleId)
  }
  if (enabled) await start()
  function reconnect(address, apps) {
    const next = address?.startsWith('relink-') ? '\0' + address : address
    queue = queue.then(async () => {
      if (closed || (socket === next && catalog === apps && (!enabled || active))) return
      if (active) await stop()
      socket = next
      catalog = apps
      if (enabled) await start()
    }).catch(() => publishAccess(false))
  }
  process.on('relink-phone', reconnect)
  publishPreference()
  const rpc = (name, fn) => registerRelinkRpc(ctx.connection, 'relinkCua/' + name, async args => {
    const result = queue.then(() => fn(args))
    queue = result.catch(() => {})
    try { return { ok: true, value: await result } }
    catch { return { ok: false, error: { code: 'phone/control', message: '无法更新手机操控状态' } } }
  })
  const read = rpc('settings', args => status(args?.roleId))
  const write = rpc('configure', args => configure(args?.enabled, args?.roleId))
  return {
    available,
    get connected() { return !!active },
    async dispose() {
      closed = true
      process.off('relink-phone', reconnect)
      read()
      write()
      await queue
      await stop()
    },
  }
}

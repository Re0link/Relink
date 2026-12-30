import { AsyncLocalStorage } from 'node:async_hooks'
import { lstat, readdir, realpath, rm } from 'node:fs/promises'
import { basename, dirname, join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { dshHomePath } from '@deepseek-ai/dsh-home-paths'
import { SessionWriteLease } from '@deepseek-ai/dsh-session-persistence-jsonl'
import { projectionCacheDomainSpec } from '@deepseek-ai/dsh-session-projection-cache'
import { discoverDefaultRoots, sessionDir as spillSessionDir } from '@deepseek-ai/dsh-spill-local'
import { defineDomain, domainTable } from '@deepseek-ai/dsh-storage-domain'
import { z } from 'zod'
import { registerRelinkRpc } from './host-rpc.mjs'

const branchDomain = defineDomain({
  name: 'relink_conversation_branches',
  version: 1,
  layout: 'per-record',
  tables: { branches: domainTable(z.object({ root: z.string().min(1) })) },
})

function operationError(code, message) {
  return Object.assign(new Error(message), { code })
}

async function ifPresent(operation) {
  try {
    return await operation()
  } catch (error) {
    if (error.code !== 'ENOENT') throw error
  }
}

async function removeSessionDirectory(directory, id) {
  const info = await ifPresent(() => lstat(directory))
  if (!info) return
  if (!info.isDirectory() || info.isSymbolicLink()) {
    throw new Error('Invalid DSH session directory')
  }
  let lease
  for (let retry = 0; ; retry++) {
    try {
      lease = await SessionWriteLease.acquire(directory, id)
      break
    } catch (error) {
      if (error.name !== 'SessionAlreadyOwnedError' || retry === 20) throw error
      await delay(25)
    }
  }
  await lease.release()
  await rm(directory, { recursive: true, force: true })
}

async function storedDirectories(wanted) {
  const root = await ifPresent(() => realpath(dshHomePath('sessions')))
  const byId = new Map()
  if (!root) return byId
  for (const project of await readdir(root, { withFileTypes: true })) {
    if (!project.isDirectory() || project.isSymbolicLink()) continue
    const projectPath = join(root, project.name)
    for (const entry of await readdir(projectPath, { withFileTypes: true })) {
      if (!wanted.has(entry.name) || !entry.isDirectory() || entry.isSymbolicLink()) continue
      const matches = byId.get(entry.name) ?? []
      matches.push(join(projectPath, entry.name))
      byId.set(entry.name, matches)
    }
  }
  return byId
}

async function deleteProjectionBackups(ids) {
  const cache = dshHomePath('storages', projectionCacheDomainSpec.name, 'sessions')
  const entries = await ifPresent(() => readdir(cache, { withFileTypes: true })) ?? []
  for (const entry of entries) {
    const suffix = entry.name.indexOf('.json.bak.')
    if (suffix !== -1 && ids.has(entry.name.slice(0, suffix)) && entry.isFile()) {
      await rm(join(cache, entry.name), { force: true })
    }
  }
}

export async function installConversationLifecycle(ctx, closeMirror, clearSessionProgress) {
  const domain = await ctx.storageDomain.open(branchDomain)
  const branches = domain.table('branches')
  const projections = ctx.storageDomain.get(projectionCacheDomainSpec.name).table('sessions')
  const forkContext = new AsyncLocalStorage()
  const handles = new Map()
  const activating = new Map()
  const busy = new Set()
  const deleting = new Set()
  const rootFor = id => branches.get(id)?.root ?? id
  const unavailable = () => operationError('relink/deleting', '这段对话正在删除')

  const releaseAdmission = ctx.agents.admitActivation((id, proceed) => {
    if (deleting.has(id)) throw unavailable()
    const fork = forkContext.getStore()
    const record = fork && !fork.recorded
    if (record) fork.recorded = true
    const activation = Promise.resolve().then(async () => {
      if (record) await branches.put(id, { root: fork.root })
      const handle = await proceed()
      handles.set(id, handle)
      return handle
    })
    const entries = activating.get(id) ?? new Set()
    entries.add(activation)
    activating.set(id, entries)
    return activation.finally(() => {
      entries.delete(activation)
      if (!entries.size) activating.delete(id)
    })
  })
  const stopTracking = ctx.on('agent/disposed', ({ agent }) => {
    if (handles.get(agent.id)?.agent === agent) handles.delete(agent.id)
  })

  async function exclusive(id, operation) {
    const root = rootFor(id)
    if (busy.has(root)) throw operationError('relink/busy', '这段对话正在处理另一项操作')
    busy.add(root)
    try {
      return await operation(root)
    } finally {
      busy.delete(root)
    }
  }

  async function closeSession(id) {
    await closeMirror(id)
    await Promise.allSettled(activating.get(id) ?? [])
    const handle = handles.get(id)
    if (handle) {
      await ctx.get('subagents')?.drainDescendants([handle.agent])
      await handle.dispose()
    }
    if (ctx.agents.get(id) || ctx.sessions.get(id)) {
      throw operationError('relink/session-busy', '未能关闭对话，请重试删除')
    }
  }

  async function closeTree(ids) {
    const closed = new Set()
    let stored
    for (;;) {
      stored = await ctx.sessionPersistence.list()
      const children = new Map()
      const headers = [...stored.map(item => item.header), ...ctx.sessions.list().map(item => item.header)]
      for (const header of headers) {
        if (header.origin !== 'subagent' || !header.parentSession) continue
        const siblings = children.get(header.parentSession) ?? []
        siblings.push(header.id)
        children.set(header.parentSession, siblings)
      }
      for (const id of ids) {
        for (const child of children.get(id) ?? []) ids.add(child)
      }
      const pending = [...ids].filter(id => !closed.has(id))
      if (!pending.length) return stored
      for (const id of pending) deleting.add(id)
      for (const id of pending) {
        await closeSession(id)
        closed.add(id)
      }
    }
  }

  async function purge(root) {
    const branchIds = [...branches.entries()].filter(([, record]) => record.root === root).map(([id]) => id)
    const ids = new Set([root, ...branchIds])
    for (const id of ids) deleting.add(id)
    try {
      const stored = await closeTree(ids)
      for (const id of ids) {
        if (id !== root && !branches.get(id)) await branches.put(id, { root })
      }
      const locations = new Map(stored.map(item => [item.header.id, item.location]))
      const missingLocations = new Set([...ids].filter(id => !locations.get(id)))
      const directories = missingLocations.size ? await storedDirectories(missingLocations) : new Map()
      const spill = ctx.get('spillStore')
      const spillRoots = new Set(await discoverDefaultRoots(message => ctx.logger.warn(message)))
      if (spill?.root) spillRoots.add(spill.root)
      const workspaces = ctx.workspaceRegistry.list()
      if (spill?.removeSessionResults) await spill.removeSessionResults([...ids])
      for (const id of ids) {
        for (const workspace of workspaces) await workspace.detachSession(id)
        await ctx.workspaceRegistry.unpinSession(id)
        await ctx.workspaceRegistry.unarchiveSession(id)
        if (!spill?.removeSessionResults) {
          for (const path of spillRoots) {
            const canonical = await ifPresent(() => realpath(path))
            if (!canonical) continue
            const directory = spillSessionDir(canonical, id)
            const info = await ifPresent(() => lstat(directory))
            if (!info) continue
            if (!info.isDirectory() || info.isSymbolicLink()) {
              throw new Error('Invalid DSH tool result directory')
            }
            await rm(directory, { recursive: true, force: true })
          }
        }
      }
      await projections.deleteMany([...ids])
      await deleteProjectionBackups(ids)
      await clearSessionProgress?.(ids)
      for (const id of [...ids].reverse()) {
        const location = locations.get(id)
        const paths = new Set(directories.get(id) ?? [])
        if (location) {
          if (location.kind !== 'jsonl') throw new Error('Unsupported DSH session persistence')
          const directory = dirname(location.path)
          if (basename(directory) !== id) {
            throw new Error('Unexpected DSH session artifact location')
          }
          paths.add(await realpath(directory))
        }
        for (const path of paths) await removeSessionDirectory(path, id)
      }
      await branches.deleteMany([...ids].filter(id => id !== root))
      return { removed: [...ids] }
    } finally {
      for (const id of ids) deleting.delete(id)
    }
  }

  const removeDelete = registerRelinkRpc(ctx.connection, 'relinkConversation/delete', async args => {
    try {
      const { sessionId } = args ?? {}
      if (typeof sessionId !== 'string' || !/^[\w-][\w.-]{0,199}$/.test(sessionId)) {
        throw operationError('relink/invalid-session', '无效的会话编号')
      }
      return { ok: true, value: await exclusive(sessionId, purge) }
    } catch (error) {
      ctx.logger.warn('Conversation deletion failed: %s', String(error))
      return { ok: false, error: { code: error.code ?? 'relink/delete', message: '未能完成对话删除，请重试', details: {} } }
    }
  })

  return {
    exclusive,
    isDeleting: id => deleting.has(id),
    trackRevision: (id, root) => branches.put(id, { root }),
    fork: (root, create) => forkContext.run({ root, recorded: false }, create),
    async dispose() {
      await removeDelete()
      releaseAdmission()
      stopTracking()
      await domain.close()
    },
  }
}

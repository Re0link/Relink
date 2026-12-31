import { randomUUID } from 'node:crypto'

export function approvalAlerts(publish) {
  const heads = new Map()
  const readers = new Set()
  let version = randomUUID()
  function snapshot(owner) {
    const items = []
    for (const entry of heads.values()) {
      if (!owner || owner === entry.owner) {
        const { expires, ...fields } = entry
        items.push({ ...fields, remainingMs: Math.max(0, expires - Date.now()) })
      }
    }
    return { version, items }
  }
  function changed() {
    version = randomUUID()
    publish(snapshot())
    for (const wake of readers) wake()
  }
  return {
    update(sessionId, request, role) {
      if (request?.kind !== 'approval' || !role?.id) {
        if (heads.delete(sessionId)) changed()
        return
      }
      if (heads.get(sessionId)?.id === request.id) return
      heads.set(sessionId, {
        id: request.id, sessionId, owner: role.id, name: role.name,
        terminal: request.tool === 'bash' || request.tool === 'pwsh',
        expires: request.expires,
      })
      changed()
    },
    async read(owner, cursor, signal) {
      if (cursor === version && !signal.aborted) {
        await new Promise(resolve => {
          const wake = () => {
            clearTimeout(timer)
            readers.delete(wake)
            signal.removeEventListener('abort', wake)
            resolve()
          }
          const timer = setTimeout(wake, 25000)
          readers.add(wake)
          signal.addEventListener('abort', wake, { once: true })
        })
      }
      return snapshot(owner)
    },
    close() {
      heads.clear()
      changed()
    },
  }
}

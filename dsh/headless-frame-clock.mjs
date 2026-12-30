let callbacks = new Map()
let dispatching
let nextHandle = 0
let frame = 0
const waiters = new Set()

export function requestAnimationFrame(callback) {
  const idle = callbacks.size === 0
  const handle = ++nextHandle
  callbacks.set(handle, callback)
  if (idle) {
    frame++
    for (const wake of waiters) wake()
  }
  return handle
}

export function cancelAnimationFrame(handle) {
  callbacks.delete(handle)
  dispatching?.delete(handle)
}

// A Flutter frame can satisfy only the batch that requested it. Work queued
// inside a callback belongs to the next Flutter frame, including DSH's three
// successive frame requests before it publishes assistant chunks.
export function deliverFlutterFrame(ticket, timeMicros) {
  if (ticket !== frame || callbacks.size === 0) return false
  dispatching = callbacks
  callbacks = new Map()
  try {
    for (const [handle, callback] of dispatching) {
      dispatching.delete(handle)
      callback(timeMicros / 1000)
    }
  } finally {
    dispatching = undefined
  }
  return true
}

export async function waitForFlutterFrame(signal) {
  if (!callbacks.size && !signal?.aborted) {
    await new Promise(resolve => {
      const finish = () => {
        clearTimeout(expiry)
        waiters.delete(finish)
        signal?.removeEventListener('abort', finish)
        resolve()
      }
      // End an idle HTTP poll before the client's transport timeout. This
      // timer neither requests a Flutter frame nor runs any frame callback.
      const expiry = setTimeout(finish, 18_000)
      waiters.add(finish)
      signal?.addEventListener('abort', finish, { once: true })
    })
  }
  return !signal?.aborted && callbacks.size ? frame : null
}

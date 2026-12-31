import { createCipheriv, createDecipheriv, createSecretKey, randomBytes } from 'node:crypto'
import { readSync } from 'node:fs'
import { readFile } from 'node:fs/promises'

const header = 'RELINK-DSH-GCM-1.'
const aad = Buffer.from(header)
let key
let sessionOnly = false

export function unlockCredentials() {
  if (key || sessionOnly) throw Error('Credentials already unlocked')
  if (process.env.RELINK_SESSION_CREDENTIALS === '1') {
    delete process.env.RELINK_SESSION_CREDENTIALS
    sessionOnly = true
    return
  }
  const bytes = Buffer.alloc(32)
  try {
    for (let offset = 0; offset < bytes.length;) {
      const n = readSync(0, bytes, offset, bytes.length - offset, null)
      if (!n) throw Error('Missing Android credential key')
      offset += n
    }
    key = createSecretKey(bytes)
  } finally {
    bytes.fill(0)
  }
}

function seal(text) {
  const iv = randomBytes(12)
  const cipher = createCipheriv('aes-256-gcm', key, iv)
  cipher.setAAD(aad)
  const body = Buffer.concat([iv, cipher.update(text, 'utf8'), cipher.final(), cipher.getAuthTag()])
  return header + body.toString('base64url')
}

function open(raw) {
  try {
    const encoded = raw.slice(header.length)
    const body = Buffer.from(encoded, 'base64url')
    if (!raw.startsWith(header) || body.length < 28 || body.toString('base64url') !== encoded) throw Error()
    const cipher = createDecipheriv('aes-256-gcm', key, body.subarray(0, 12))
    cipher.setAAD(aad)
    cipher.setAuthTag(body.subarray(-16))
    return Buffer.concat([cipher.update(body.subarray(12, -16)), cipher.final()]).toString('utf8')
  } catch {
    throw Error('Cannot authenticate Android credentials')
  }
}

export class AndroidCredentialFile {
  #raw
  #text
  #writeAtomic

  constructor(writeAtomic) {
    if (!key && !sessionOnly) throw Error('Missing Android credential key')
    this.#writeAtomic = writeAtomic
  }

  get sessionOnly() {
    return sessionOnly
  }

  lock(withFileLock, filename, task, options) {
    return sessionOnly ? task() : withFileLock(filename, task, options)
  }

  #decode(raw) {
    // A watcher echo or a pre-write check can see our own commit. Only changed bytes need authentication again.
    if (raw !== this.#raw) {
      this.#text = open(raw)
      this.#raw = raw
    }
    return this.#text
  }

  async read(filename) {
    return this.#decode(await readFile(filename, 'utf8'))
  }

  async write(filename, text, options) {
    if (sessionOnly) return
    const raw = seal(text)
    await this.#writeAtomic(filename, raw, options)
    this.#raw = raw
    this.#text = text
  }

  async initial(filename, locked, validate) {
    const raw = await readFile(filename, 'utf8')
    if (raw.startsWith(header)) return this.#decode(raw)
    return locked(async () => {
      const current = await readFile(filename, 'utf8')
      if (current.startsWith(header)) return this.#decode(current)
      if (!current.trim() || current.startsWith('RELINK-DSH-')) throw Error('Invalid Android credentials')
      try {
        validate(current)
      } catch {
        throw Error('Invalid Android credentials')
      }
      await this.write(filename, current, { mode: 0o600, dirMode: 0o700 })
      return current
    })
  }
}

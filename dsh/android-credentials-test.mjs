import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import crypto from 'node:crypto'
import { readSync } from 'node:fs'
import fs from 'node:fs/promises'
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises'
import { createRequire, registerHooks, syncBuiltinESMExports } from 'node:module'
import { tmpdir } from 'node:os'
import { dirname, join, relative, sep } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { Context } from '@deepseek-ai/cordis'
import { unlockCredentials } from './android-credentials.mjs'

const filename = '.relink-credentials'
const old = 'fake-existing-chat-value'
const next = 'fake-voice-value-测试'
const mode = process.argv[2]
if (!mode) {
  const root = await mkdtemp(join(tmpdir(), 'relink-credential-test-'))
  const key = crypto.randomBytes(32)
  const run = (step, bytes = key) => execFileSync(process.execPath, [fileURLToPath(import.meta.url), step, root], {
    input: Buffer.concat([bytes, Buffer.from('invite\n')]), stdio: ['pipe', 'inherit', 'inherit'],
    env: {...process.env, RELINK_SESSION_CREDENTIALS: step === 'session' ? '1' : ''},
  })
  try {
    function boot(session) {
      const host = execFileSync(process.execPath, [fileURLToPath(import.meta.url), 'host', root], {
        cwd: root, timeout: 30000, input: session ? 'invite\n' : Buffer.concat([key, Buffer.from('invite\n')]),
        env: {...process.env, DSH_HOME: root, HOME: root, USERPROFILE: root, CODEX_HOME: root,
          RELINK_SESSION_CREDENTIALS: session ? '1' : '', CLAUDE_CONFIG_DIR: root, DSH_TELEMETRY_DISABLED: '1'},
      })
      assert.ok(host.includes('RELINK_DSH_INVITE ') && host.includes('CREDENTIAL_CHECK_OK'))
    }
    run('short', Buffer.alloc(0))
    run('session', Buffer.alloc(0))
    assert.deepEqual(await readdir(root), [])
    await writeFile(join(root, '.credentials.yaml'), 'unreadable fixture')
    boot(true)
    assert.ok(!(await readdir(root)).includes(filename))
    run('new')
    run('reload')
    const sealed = await readFile(join(root, filename), 'utf8')
    boot(true)
    assert.ok(await readFile(join(root, filename), 'utf8') === sealed, 'session changed sealed credentials')
    boot(false)
    const saved = await readFile(join(root, filename), 'utf8')
    run('reject', crypto.randomBytes(32))
    assert.equal(await readFile(join(root, filename), 'utf8'), saved)
    run('restart')
    run('removed')
    for (const broken of ['RELINK-DSH-GCM-2.unknown', '', 'version: 1\nrefs: [invalid']) {
      await writeFile(join(root, filename), broken)
      run('invalid')
      assert.equal(await readFile(join(root, filename), 'utf8'), broken)
    }
    assert.equal(await readFile(join(root, '.credentials.yaml'), 'utf8'), 'unreadable fixture')
    console.log('Android credentials OK')
  } finally {
    await rm(root, {recursive: true, force: true})
  }
} else if (mode === 'short') {
  assert.throws(unlockCredentials, /Missing Android credential key/)
} else {
  const req = createRequire(import.meta.resolve('@deepseek-ai/dsh-base/package.json'))
  const entry = req.resolve('@deepseek-ai/dsh-credentials-local')
  const path = relative(import.meta.dirname, dirname(dirname(entry))).split(sep).join('/')
  const source = execFileSync('python', ['-B', '-c', `
from pack_android_dsh import patch_android_package
from pathlib import Path
import sys
data, _ = patch_android_package('@deepseek-ai/dsh-credentials-local', Path(sys.argv[1]).read_bytes(), None, sys.argv[2])
sys.stdout.buffer.write(data)
`, entry, path], {cwd: join(import.meta.dirname, '../tool')})
  const url = pathToFileURL(entry).href
  const hooks = registerHooks({
    load(id, context, load) {
      return id === url ? {shortCircuit: true, format: 'module', source} : load(id, context)
    },
  })
  if (mode === 'host') {
    const session = process.env.RELINK_SESSION_CREDENTIALS === '1'
    const { ctx } = await import('./android-local-host.mjs')
    const provider = ctx.get('credentials')
    if (session) {
      assert.equal(await provider.resolve('CHAT_API_KEY'), undefined)
      await provider.set('CHAT_API_KEY', next)
      assert.equal((await provider.resolve('CHAT_API_KEY')).value, next)
    } else assert.equal((await provider.resolve('CHAT_API_KEY')).value, old)
    console.log('CREDENTIAL_CHECK_OK')
  } else {
    await checkProvider(url, hooks)
  }
}

async function checkProvider(url, hooks) {
  unlockCredentials()
  const invite = Buffer.alloc(7)
  assert.equal(readSync(0, invite), 7)
  assert.equal(invite.toString(), 'invite\n')
  const { LocalCredentialProvider } = await import(url)
  hooks.deregister()
  let seals = 0, opens = 0, reads = 0
  const originalRead = fs.readFile
  fs.readFile = (...args) => {
    if (String(args[0]).endsWith(filename)) reads++
    return originalRead(...args)
  }
  const { createCipheriv, createDecipheriv } = crypto
  crypto.createCipheriv = (...args) => { seals++; return createCipheriv(...args) }
  crypto.createDecipheriv = (...args) => { opens++; return createDecipheriv(...args) }
  syncBuiltinESMExports()
  const root = process.argv[3]
  const file = join(root, filename)
  const ctx = new Context()
  const config = {path: file, watch: false}
  const disk = async () => {
    const raw = await readFile(file, 'utf8')
    assert.match(raw, /^RELINK-DSH-GCM-1\.[\w-]+$/)
    for (const value of [old, next, 'CHAT_API_KEY', 'fake-grant']) assert.ok(!raw.includes(value))
    assert.deepEqual((await readdir(root)).filter(name => name.startsWith(filename)), [filename])
    return raw
  }
  if (mode === 'invalid') {
    const provider = new LocalCredentialProvider(ctx, config)
    await assert.rejects(provider.loadInitial(), /Cannot authenticate/)
    assert.equal(seals, 0)
  } else if (mode === 'reject') {
    const provider = new LocalCredentialProvider(ctx, config)
    await assert.rejects(provider.loadInitial(), /Cannot authenticate/)
    await assert.rejects(provider.set('CHAT_API_KEY', next), /Cannot authenticate/)
    assert.equal(seals, 0)
  } else {
    const mounted = ctx.plugin(LocalCredentialProvider, config)
    await mounted
    const provider = ctx.get('credentials')
    if (mode === 'session') {
      assert.equal(process.env.RELINK_SESSION_CREDENTIALS, undefined)
      await provider.set('CHAT_API_KEY', next)
      await provider.modifyRecord('demo/account', () => ({kind:'grant', payload:{token:'fake-grant'}}))
      for (let i=0;i<100;i++) {
        await provider.reconcileFromDisk()
        assert.equal((await provider.resolve('CHAT_API_KEY')).value, next)
        assert.equal((await provider.readRecord('demo/account')).payload.token,'fake-grant')
      }
      await provider.unset('CHAT_API_KEY')
      await provider.deleteRecord('demo/account')
      assert.equal(await provider.resolve('CHAT_API_KEY'), undefined)
      assert.equal(await provider.readRecord('demo/account'), undefined)
      assert.deepEqual([reads, seals, opens], [0, 0, 0])
      console.log('Session: 100 refreshes, 0 file reads, 0 encryptions and 0 decryptions')
    } else if (mode === 'new') {
      await provider.set('CHAT_API_KEY', old)
      await disk()
      assert.deepEqual([seals, opens], [1, 0])
    } else if (mode === 'reload') {
      await disk()
      const initial = [seals, opens]
      for (let i = 0; i < 100; i++) {
        assert.equal((await provider.resolve('CHAT_API_KEY')).value, old)
        await provider.describe('CHAT_API_KEY')
        await provider.reconcileFromDisk()
      }
      assert.deepEqual(initial, [0, 1])
      assert.deepEqual([seals, opens], initial)
      await Promise.all([
        provider.set('RELINK_VOICE_DEMO', next),
        provider.modifyRecord('demo/account', () => ({kind: 'grant', payload: {token: 'fake-grant'}})),
      ])
      await disk()
      assert.deepEqual([seals, opens], [2, 1])
    } else if (mode === 'restart') {
      assert.equal((await provider.resolve('CHAT_API_KEY')).value, old)
      assert.equal((await provider.resolve('RELINK_VOICE_DEMO')).value, next)
      assert.equal((await provider.readRecord('demo/account')).payload.token, 'fake-grant')
      assert.deepEqual([seals, opens], [0, 1])
      await provider.set('CHAT_API_KEY', next)
      await provider.unset('RELINK_VOICE_DEMO')
      await provider.deleteRecord('demo/account')
      await disk()
      assert.deepEqual([seals, opens], [3, 1])
    } else {
      assert.equal((await provider.resolve('CHAT_API_KEY')).value, next)
      assert.equal(await provider.readRecord('demo/account'), undefined)
      assert.equal(provider.values.has('RELINK_VOICE_DEMO'), false)
      const raw = await disk()
      const damaged = raw.slice(0, -3) + (raw.at(-3) === 'a' ? 'b' : 'a') + raw.slice(-2)
      await writeFile(file, damaged)
      await assert.rejects(provider.set('CHAT_API_KEY', old), /Cannot authenticate/)
      assert.equal((await provider.resolve('CHAT_API_KEY')).value, next)
      assert.equal(await disk(), damaged)
    }
    await mounted.dispose()
  }
}

import { createServer } from 'node:net'
import { createInterface } from 'node:readline'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtemp, readdir, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID, createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'

const home = await mkdtemp(join(tmpdir(), 'relink-cua-'))
const endpoint = process.platform === 'win32' ? '\\\\.\\pipe\\' + randomUUID() : join(home, 'cua.sock')
const name = 'app.rp.preview.flutterdev'
const calls = []
const manualChoice = process.env.RELINK_TEST_MANUAL_CHOICE === '1'
let value = 0
let input = ''
let focused = false
let atPressed = false
let emptyTree = true
let pageOffset = 0
const bounds = { x: 0, y: 0, width: 720, height: 1280 }
const server = createServer(socket => {
  createInterface({ input: socket }).on('line', line => {
    const { id, method, params } = JSON.parse(line)
    calls.push(method)
    const windowId = 'display-5'
    if (params.windowId) assert.equal(params.windowId, windowId)
    const result = {
      getCapabilities: () => ({ permissions: { accessibility: true, screenRecording: true }, sessionLocked: null }),
      findApps: () => [{ id: name, displayName: name, identity: name, isRunning: false }],
      launchApp: () => ({ appHandle: name, name, running: false, dispatched: true, choice: { id: 'picker42' } }),
      resolveAppChoice: () => {
        if (manualChoice && params.choiceId === 'picker43') {
          assert.deepEqual(params, { appHandle: name, choiceId: 'picker43', choice: 'confirm' })
        } else {
          assert.deepEqual(params, { appHandle: name, choiceId: 'picker42', choice: 'clone' })
          if (manualChoice) return { manual: true, choiceId: 'picker43' }
        }
        return { appHandle: name, name, running: true, dispatched: true }
      },
      listWindows: () => [{ windowId, appName: name, title: name, bounds: focused ? bounds : { ...bounds, width: 1, height: 1 }, isOnScreen: true, onCurrentSpace: true }],
      screenshot: () => {
        assert.equal(emptyTree, false)
        return { windowId, bounds: { ...bounds, width: 1, height: 1 }, pixelWidth: 1, pixelHeight: 1, mimeType: 'image/png',
          coordinateSpace: 'window-pixels', data: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=' }
      },
      getApp: () => ({ appHandle: name, name, running: false, authorization: {
        name, id: createHash('sha256').update(name).digest('hex'),
      } }),
      getState: () => ({ appHandle: name, windowId: params.windowId ?? null, snapshotId: 'page-' + value, windows: [{ windowId, appName: name, title: name, bounds, isOnScreen: true, onCurrentSpace: true }],
        truncated: false, tree: emptyTree ? (emptyTree = false, '当前没有可读控件，可用 getScreenshot() 查看虚拟屏。') : 'offset=' + pageOffset + '\n[target] [long] TestMember\n[e37] [click] Button Advance\n[c] [click] [edit] ' + (focused ? '[focused] ' : '') +
          'EditText ' + input + '\n[b] ' + (value ? 'REACHED_ONE' : atPressed ? 'MOCK_PICKER AT_KEY_PAIR' : 'READY_ZERO') }),
      drag: () => {
        assert.deepEqual([params.fromX, params.fromY, params.toX, params.toY], [360, 384, 360, 1024])
        assert.ok(params.snapshotId)
        pageOffset++
        return { dispatched: true }
      },
      scroll: () => {
        assert.equal(params.deltaLinesY, 6)
        pageOffset++
        assert.equal(params.y, 640)
        return { dispatched: true }
      },
      click: () => {
        if (params.holdMs) {
          assert.equal(params.holdMs, 800)
          assert.equal(params.elementId, 'target')
          pageOffset++
        } else if (params.elementId) {
          assert.equal(params.elementId, 'e37')
          assert.equal(params.snapshotId, 'page-0')
          assert.equal(params.x, undefined)
          assert.equal(params.y, undefined)
          assert.equal(input, '鲸鱼42')
          value++
        } else assert.equal(params.x, 360)
        return { dispatched: true }
      },
      pressKey: () => {
        if (params.key === 'Back') {
          assert.equal(params.windowId, windowId)
          return { dispatched: true }
        }
        assert.ok(focused)
        assert.equal(params.key, '@')
        assert.equal(params.windowId, windowId)
        assert.equal(atPressed, false)
        assert.equal(params.useSystemInput, undefined)
        assert.deepEqual(params.modifiers, [])
        atPressed = true
        input += params.key
        return { dispatched: true }
      },
      typeText: () => {
        assert.equal(params.windowId, windowId)
        assert.equal(params.text, ' 中文 原文和空格 aB2 someone@example.org 🌊 123456')
        input += params.text
        return { dispatched: true }
      },
      setValue: () => {
        assert.equal(params.elementId, 'c')
        input = params.value
        return { dispatched: true }
      },
      invoke: () => {
        assert.equal(params.snapshotId, 'page-0')
        assert.equal(params.elementId, 'c')
        focused = true
        return { dispatched: true }
      },
    }[method]()
    socket.write(JSON.stringify({ id, result }) + '\n')
  })
})
server.listen(endpoint)
await once(server, 'listening')
try {
  const local = path => fileURLToPath(new URL(path, import.meta.url))
  const child = spawn(process.execPath, [local('../android/app/src/cua/assets/cua-probe.mjs'),
    local('./local-host.mjs'), endpoint], {
    cwd: home, env: { ...process.env, HOME: home, DSH_HOME: home, DSH_TELEMETRY_DISABLED: '1', RELINK_TEST_CHOOSER: '1' },
    timeout: 40000, windowsHide: true,
  })
  let log = ''
  for (const stream of [child.stderr, child.stdout]) stream.on('data', chunk => { log = (log + chunk).slice(-4000) })
  const [status] = await once(child, 'close')
  assert.equal(status, 0, log)
  assert.match(log, /RELINK_CUA_OK/)
  assert.equal(value, 1)
  const objects = await readdir(join(home, 'attachments', 'v1', 'objects'), { recursive: true })
  console.log('Screenshot objects after host exit:', objects.filter(file => /[a-f0-9]{64}$/.test(file)).length)
  assert.deepEqual(calls, ['findApps', 'getCapabilities', 'getApp', 'launchApp', 'resolveAppChoice',
    ...(manualChoice ? ['resolveAppChoice'] : []), 'listWindows', 'getState', 'screenshot',
    'getState', 'invoke', 'getState', 'pressKey', 'getState', 'typeText',
    'getState', 'setValue', 'getState', 'click', 'getState',
    'drag', 'scroll', 'click', 'getState', 'click', 'pressKey', ...Array(100).fill('getState')])
  console.log('Android CUA host passed:', calls.slice(0, -100).join(', '), '+ 100 reads on same window')
} finally {
  server.close()
  await rm(home, { recursive: true, force: true })
}

import assert from 'node:assert/strict'
import { connectCua } from '@deepseek-ai/dsh-cua/bridge'

const methods = { cua: ['getApp'], app: ['getWindow'], window: ['windowId', 'getScreenshot', 'pressKey'] }
const calls = []
let title = 'fixture'
let failure = 'WINDOW_CHANGED'
const cua = connectCua(() => async ({ method, params }) => {
  calls.push([method, params.windowId])
  switch (method) {
    case 'getCapabilities': return {
      platform: 'android', permissions: { accessibility: true, screenRecording: true }, appLevelAccessibility: true,
      keyboard: ['window'], sessionLocked: null, methods: [], coordinateSpace: 'screenshot-pixels', browser: false,
    }
    case 'getApp': return { appHandle: 'fixture', name: 'fixture', running: true }
    case 'listWindows': return [{ windowId: 'new', title, appName: 'fixture', onCurrentSpace: true, isOnScreen: true,
      bounds: { x: 0, y: 0, width: 100, height: 100 } }]
    case 'screenshot':
      if (params.windowId === 'old') throw Error(failure)
      return { attachmentId: 'frame', width: 100, height: 100, path: 'test.png' }
    case 'pressKey': throw Error('WINDOW_CHANGED')
    default: throw Error('Unexpected ' + method)
  }
}, methods)
const app = await cua.getApp('fixture')
const win = await app.getWindow('old')
calls.length = 0
await assert.rejects(win.pressKey('@'), /WINDOW_CHANGED/)
assert.deepEqual(calls.splice(0), [['pressKey', 'old']])
failure = 'DISPLAY_EXIT'
await assert.rejects(win.getScreenshot(), /DISPLAY_EXIT/)
assert.deepEqual(calls.splice(0), [['screenshot', 'old']])
title = 'APP_CHOICE_REQUIRED'
failure = 'WINDOW_CHANGED'
await assert.rejects(win.getScreenshot(), /WINDOW_CHANGED/)
assert.equal(win.windowId, 'old')
assert.deepEqual(calls.splice(0), [['screenshot', 'old'], ['listWindows', undefined]])
title = 'fixture'
assert.equal((await win.getScreenshot()).attachmentId, 'frame')
assert.equal(win.windowId, 'new')
await win.getScreenshot()
assert.deepEqual(calls, [['screenshot', 'old'], ['listWindows', undefined], ['screenshot', 'new'], ['screenshot', 'new']])
console.log('PASS: follow replacement for reads only, no key replay, no chooser or display escape')

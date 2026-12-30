import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

const source = readFileSync(new URL('../assets/spaces/sdk.js', import.meta.url), 'utf8')
const calls = []
const properties = new Map()
const chatPort = { postMessage: data => calls.push(JSON.parse(data)) }
const window = {}
const document = { documentElement: { style: { setProperty: (key, value) => properties.set(key, value) } } }
runInNewContext(source, { window, document, chatPort })
const { space } = window
const emit = event => chatPort.onmessage({ data: JSON.stringify(event) })
function answer(method, value, args = {}) {
  const request = calls.shift()
  assert.equal(request.method, method)
  assert.deepEqual(request.args, args)
  emit({ id: request.id, value })
}

const takeover = space.setNavigation('custom')
assert.equal(calls.length, 1)
answer('ready', { canOpenSidebar: true, preview: false })
assert.equal((await space.ready).canOpenSidebar, true)
answer('setNavigation', true, { mode: 'custom' })
assert.equal(await takeover, true)
for (const [invoke, method, args, value] of [
  [space.openSidebar, 'openSidebar', {}, true],
  [() => space.setNavigation('default'), 'setNavigation', { mode: 'default' }, true],
  [() => space.save(17), 'save', { value: 17 }, null],
  [space.load, 'load', {}, 17],
  [space.back, 'exit', {}, true],
  [space.exit, 'exit', {}, true],
]) {
  const response = invoke()
  await Promise.resolve()
  answer(method, value, args)
  assert.equal(await response, value)
}
emit({ safeArea: [32, 0, 18, 0] })
assert.equal(properties.get('--safe-area-inset-top'), '32px')
assert.equal(calls.length, 0)
console.log('Space SDK navigation, saves and insets passed')

import assert from 'node:assert/strict'
import { installChatMirrors } from './chat-host.mjs'

const routes = new Map(), handlers = new Map(), alerts = []
const ctx = {
  sessionProjections: { onChanged: () => () => {} },
  connection: { fetch: { register(route) {
    routes.set(route.path, route.fetch)
    return () => routes.delete(route.path)
  } } },
  on(name, handler) {
    handlers.set(name, handler)
    return () => handlers.delete(name)
  },
  emit(name, state) {
    assert.equal(name, 'relink/approval-alerts')
    alerts.push(state)
  },
  get: name => name === 'agentPresets' ? { composedPreset: () => 'relink-chat' } : undefined,
}
const host = installChatMirrors(ctx, () => false, null, null,
  () => ({ role: { id: 'owner', name: 'mi' } }))
async function rpc(action, args) {
  const method = 'relinkChat/' + action
  const request = new Request('http://localhost/api/' + method, {
    method: 'POST',
    body: JSON.stringify({ type: 'client-request', method, rpcId: 'check', payload: { args } }),
  })
  return (await (await routes.get('/api/' + method)(request)).json()).result
}
const sessionId = 'chat'
function ask(toolName, signal) {
  return handlers.get('approval/request')({
    agent: { session: { id: sessionId } }, toolName, signal, reason: 'private command',
  })
}
const first = ask('bash')
const cancel = new AbortController()
const second = ask('edit', cancel.signal)
for (let i = 0; i < 10000; i++) handlers.get('goal/activation-changed')({ sessionId })
assert.equal(alerts.length, 1)
assert.equal(JSON.stringify(alerts).includes('private command'), false)
const owner = 'owner'
const { items: [item], version } = (await rpc('approvals', { owner })).value
assert.equal(item.terminal, true)
assert.ok(item.remainingMs > 0 && item.remainingMs <= 300000)
assert.equal(item.id, alerts[0].items[0].id)
assert.deepEqual((await rpc('approvals', { owner: 'other' })).value.items, [])
const next = rpc('approvals', { owner, version })
const deny = () => rpc('review', { sessionId, id: item.id, allow: false })
assert.equal((await deny()).ok, true)
assert.equal(await first, 'rejected')
assert.equal((await next).value.items[0].terminal, false)
assert.equal((await deny()).error.code, 'relink/stale-review')
assert.equal(alerts.length, 2)
cancel.abort()
assert.equal(await second, 'cancelled')
assert.deepEqual(alerts[2].items, [])
const choice = host.askPhoneChoice(sessionId, 'Demo', true)
assert.equal(alerts.length, 3)
host.close(sessionId)
assert.equal(await choice, null)
await host.dispose()
console.log('Approval alerts OK')

import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { trackAndroidWork } from './android-work.mjs'

const events = new EventEmitter()
const edges = []
const notifications = []
const dispose = trackAndroidWork({
  on(name, callback) {
    events.on(name, callback)
    return () => events.off(name, callback)
  },
}, value => edges.push(value), value => notifications.push(value))
const first = { id: 'same' }
const replacement = { id: 'same' }
const other = { id: 'other' }
const status = (agent, status) => events.emit('agent/status', { agent, status })
status(first, 'idle')
status(first, 'running')
const event = (session, type, data) => events.emit('session/event', session, { type, data })
const begin = session => {
  event(session, 'turn/start', { turn: 1 })
  event(session, 'user/message', { source: { kind: 'user', rpcId: 'r1' } })
}
const answer = session => event(session, 'assistant/message', {
  turn: 1, message: { content: [{ type: 'text', text: 'OK' }] },
})
const end = (session, kind) => event(session, 'turn/end', { turn: 1, reason: { kind } })
events.emit('relink/reply-owner', first, { id: 'a', name: '角色甲' })
events.emit('relink/reply-owner', other, { id: 'b', name: '角色乙' })
begin(first)
for (let i = 0; i < 10000; i++) {
  events.emit('session/event', first, { type: 'text-delta' })
  status(first, 'running')
}
begin(other)
answer(other)
end(other, 'aborted')
begin(other)
end(other, 'completed')
begin(other)
answer(other)
end(other, 'failed')
event(other, 'turn/start', { turn: 1 })
answer(other)
end(other, 'completed')
assert.equal(notifications.length, 0)
begin(other)
event(first, 'assistant/message', { turn: 1, message: { content: [
  { type: 'reasoning', text: '不展示' }, { type: 'text', text: '[[反应:🎄]]\n**你好**' },
  { type: 'text', text: '[[情绪:开心]]\n\n明天见😊' },
] } })
event(other, 'assistant/message', { turn: 1, message: { content: [
  { type: 'text', text: '👩‍💻'.repeat(1000) },
] } })
end(other, 'completed')
end(first, 'completed')
end(first, 'completed')
assert.deepEqual(notifications, [
  { id: 'b', name: '角色乙', text: '👩‍💻'.repeat(48) + '…' },
  { id: 'a', name: '角色甲', text: '你好 明天见😊' },
])
status(other, 'running')
status(first, 'idle')
status(replacement, 'running')
events.emit('agent/disposed', { agent: first })
events.emit('agent/disposed', { agent: other })
assert.deepEqual(edges, [true])
status(replacement, 'idle')
assert.deepEqual(edges, [true, false])
status(first, 'running')
dispose()
assert.deepEqual(edges, [true, false, true, false])
assert.equal(events.eventNames().length, 0)
const changes = []
const stop = trackAndroidWork({
  on(name, callback) {
    events.on(name, callback)
    return () => events.off(name, callback)
  },
}, (busy, role) => changes.push(busy ? role?.name : 'idle'), assert.fail)
const left = { session: {} }
const right = { session: {} }
events.emit('relink/reply-owner', left.session, { id: 'a', name: '角色甲' })
events.emit('relink/reply-owner', right.session, { id: 'b', name: '角色乙' })
status(left, 'running')
status(right, 'running')
for (let i = 0; i < 10000; i++) {
  status(left, 'running')
  event(left.session, 'text-delta', {})
}
assert.deepEqual(changes, ['角色甲'])
status(left, 'idle')
events.emit('agent/disposed', { agent: left })
status(right, 'idle')
assert.deepEqual(changes, ['角色甲', '角色乙', 'idle'])
stop()
console.log('Android work: 10000 deltas, 3 overlapping agents, 2 lifecycle edges; teardown OK')

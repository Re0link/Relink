import { scanPortraitText } from './portrait-reactions.mjs'

const characters = globalThis.Intl?.Segmenter && new Intl.Segmenter('zh', { granularity: 'grapheme' })

function preview(blocks) {
  let raw = ''
  for (const block of blocks) {
    if (block.type !== 'text') continue
    raw += block.text.slice(0, 1024 - raw.length)
    if (raw.length >= 1024) break
  }
  const text = scanPortraitText(raw, false).text
    .replace(/【表情包[:：][^】]*(?:】|$)/gu, '[表情包]')
    .replace(/【富消息:[^】]*(?:】|$)/gu, '[卡片]')
    .replace(/【语音(?::[^】]*)?】/gu, '[语音] ')
    .replace(/!?\[([^\]]*)\]\([^)]*\)/gu, '$1')
    .replace(/\*\*|~~|`{1,3}|^#{1,6}\s+/gmu, '')
    .replace(/\s+/gu, ' ').trim()
  if (!characters) {
    const points = Array.from(text)
    return points.length > 48 ? points.slice(0, 48).join('') + '…' : text
  }
  let length = 0
  for (const { index } of characters.segment(text)) {
    if (length++ === 48) return text.slice(0, index).trimEnd() + '…'
  }
  return text
}

export function trackAndroidWork(ctx, publish, reply) {
  const running = new Set()
  const owners = new WeakMap()
  let selected
  function select(agent) {
    const previous = owners.get(selected?.session)
    selected = agent
    const role = owners.get(agent?.session)
    if (previous?.id !== role?.id || previous?.name !== role?.name) publish(true, role)
  }
  // Only lifecycle edges cross the pipe. Output deltas and mirror reads never
  // enumerate agents or refresh Android notifications. See android-work-test.
  function update(agent, active) {
    if (active) {
      if (running.has(agent)) return
      running.add(agent)
      if (running.size === 1) {
        selected = agent
        publish(true, owners.get(agent.session))
      } else if (!owners.has(selected.session) && owners.has(agent.session)) select(agent)
    } else if (running.delete(agent) && agent === selected) {
      if (running.size) {
        select([...running].find(a => owners.has(a.session)) ?? running.values().next().value)
      } else {
        selected = undefined
        publish(false)
      }
    }
  }
  const status = ctx.on('agent/status', ({ agent, status }) => update(agent, status === 'running'))
  const disposed = ctx.on('agent/disposed', ({ agent }) => update(agent, false))
  const turns = new WeakMap()
  const owner = ctx.on('relink/reply-owner', (session, role) => {
    const previous = owners.get(session)
    owners.set(session, role)
    if (selected?.session === session && (role.id !== previous?.id || role.name !== previous?.name)) {
      publish(true, role)
    }
  })
  // Only committed events count. Never read the transcript or notify on streaming deltas.
  const messages = ctx.on('session/event', (session, { type, data }) => {
    if (type === 'turn/start') {
      turns.set(session, { turn: data.turn, requested: false, role: owners.get(session) })
    } else if (type === 'user/message') {
      const current = turns.get(session)
      if (current && data.source.kind === 'user' && data.source.rpcId) current.requested = true
    } else if (type === 'assistant/message') {
      const current = turns.get(session)
      if (current?.requested && current.turn === data.turn) {
        current.blocks = data.message.content
      }
    } else if (type === 'turn/end') {
      const current = turns.get(session)
      if (current?.turn !== data.turn) return
      turns.delete(session)
      if (current.blocks && data.reason.kind === 'completed') {
        const text = preview(current.blocks)
        if (text) reply({ ...current.role, text })
      }
    }
  })
  return () => {
    owner()
    messages()
    status()
    disposed()
    if (running.size) {
      running.clear()
      publish(false)
    }
  }
}

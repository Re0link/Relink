// A reaction is an optional inline cue, never part of the displayed utterance.
export function portraitGuide(names) {
  if (typeof names !== 'string' || !/^[\u4e00-\u9fff]{1,8}(,[\u4e00-\u9fff]{1,8}){0,7}$/u.test(names)) return
  return '偶尔可在正文想做表情的位置插入一次[[情绪:名称]]，名称仅限' + names + '。平时省略。'
}

const prefix = '[[情绪:'
const replyPrefix = '[[反应:'
const replyTag = /^\[\[反应:([^\[\]\r\n]{0,32})\]\]/u
const partialReply = /^\[\[反应:[^\[\]\r\n]{0,32}\]?$/u
const emoji = /^\p{RGI_Emoji}$/v
const tag = /^\[\[情绪:([\u4e00-\u9fff]{1,8})\]\]/u
const pending = /^\[\[情绪:[\u4e00-\u9fff]{0,8}\]?$/u

// Scan only newly appended text plus a bounded incomplete marker. Unfinished
// prefixes stay off screen until we can distinguish them from ordinary text.
export function scanPortraitText(chunk, streaming, cues) {
  let text = '', rest = '', emotion, badge, start = 0
  for (let i = chunk.indexOf('['); i >= 0; i = chunk.indexOf('[', i + 1)) {
    const part = chunk.slice(i, i + 72)
    const reply = replyTag.exec(part)
    if (reply) {
      cues?.push(reply[0])
      const value = reply[1].trim()
      if (!badge && (emoji.test(value) || emoji.test(value + '\ufe0f'))) badge = value
      text += chunk.slice(start, i)
      start = i + reply[0].length
      i = start - 1
      continue
    }
    const found = tag.exec(part)
    if (found) {
      cues?.push(found[0])
      text += chunk.slice(start, i)
      emotion = found[1]
      start = i + found[0].length
      i = start - 1
    } else if ((streaming && (prefix.startsWith(part) || replyPrefix.startsWith(part))) ||
      pending.test(part) || partialReply.test(part)) {
      rest = part
      break
    }
  }
  return { text: text + chunk.slice(start, chunk.length - rest.length), rest, emotion, badge }
}

// The mirror and Markdown parser share one cleaned projection. Track raw
// prefixes only when text differs, and never attach cues to history snapshots.
export class PortraitReactions {
  #sources = new WeakMap()

  project(node, previous) {
    if (node.kind !== 'assistant-step') return { node }
    const data = node.data
    const streaming = data.status === 'running'
    let blocks, emotion, appends, badge
    for (const [i, block] of data.blocks.entries()) {
      if (block.kind !== 'text' || typeof block.text !== 'string') continue
      const old = previous?.data.blocks?.[i]
      const prior = old && this.#sources.get(old)
      const raw = prior?.raw ?? old?.text
      const append = old?.kind === 'text' && block.text.startsWith(raw)
      // Reuse this prefix check in deltaRow instead of comparing the entire
      // growing assistant paragraph again for the transport.
      if (append && old.text.length) (appends ??= new Set()).add(i)
      const input = append ? (prior?.rest ?? '') + block.text.slice(raw.length) : block.text
      if (!prior && !input.includes('[')) continue
      const scan = scanPortraitText(input, streaming)
      const text = append ? old.text + scan.text : scan.text
      if (scan.emotion && (!prior || append || !prior.raw.includes(prefix + scan.emotion + ']]'))) {
        emotion = scan.emotion
      }
      const blockBadge = (append && prior?.badge) || scan.badge
      badge ??= blockBadge
      if (text === block.text) continue
      const clean = { ...block, text }
      this.#sources.set(clean, { raw: block.text, rest: scan.rest, badge: blockBadge })
      ;(blocks ??= [...data.blocks])[i] = clean
    }
    return { node: blocks ? { ...node, data: { ...data, blocks } } : node, emotion, appends, badge }
  }
}

// Reuse the unchanged prefix on every stream update. Only the first marker
// in a turn can land, and the next two turns stay quiet, including on replay.
export class MessageReactions {
  #prefix = []
  #badges = new Map()

  snapshot() { return Object.fromEntries(this.#badges) }

  update(order, nodes, from) {
    if (from === order.length && from === this.#prefix.length) return
    const before = new Map()
    for (let i = from; i < this.#prefix.length; i++) {
      const { landed } = this.#prefix[i]
      if (landed != null) {
        before.set(landed, this.#badges.get(landed))
        this.#badges.delete(landed)
      }
    }
    this.#prefix.length = from
    let { input, last = -Infinity } = this.#prefix.at(-1) ?? {}
    for (let i = from; i < order.length; i++) {
      const row = nodes.get(order[i])
      const node = row?.node
      let landed
      if (node?.visibility === 'visible') {
        if (node.kind === 'user' || node.kind === 'steering') {
          input = node.data.source?.rpcId ?? node.key
        } else if (row.badge && input != null && node.data.turn >= last + 3 && !this.#badges.has(input)) {
          if (!before.has(input)) before.set(input, undefined)
          this.#badges.set(input, row.badge)
          landed = input
          last = node.data.turn
        }
      }
      this.#prefix.push({ input, last, landed })
    }
    let patch
    for (const [id, value] of before) {
      const next = this.#badges.get(id)
      if (next !== value) (patch ??= Object.create(null))[id] = next ?? null
    }
    return patch
  }
}

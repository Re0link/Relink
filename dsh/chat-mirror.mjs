import { isDeepStrictEqual } from 'node:util'
import {
  Context, RemoteStream, Session, UiConversation, registerConversationNodes,
  turnProcessAlwaysOpen, processTitle, chatChinese, turnTriggerDetails,
} from './lib/dsh-headless.mjs'
import { randomUUID } from 'node:crypto'
import { MessageReactions, PortraitReactions } from './portrait-reactions.mjs'
import { ChatMarkdown } from './chat-markdown.mjs'
import { appendTextField } from './text-delta.mjs'

export { RemoteStreamCarrierError } from './lib/dsh-headless.mjs'

const connection = { generation: { getSnapshot: () => ({ id: 1 }), subscribe: () => () => {} } }
const journalLimit = 256
const translateChat = (key, params = {}) =>
  chatChinese[key]?.replace(/\{(\w+)\}/g, (_, field) => params[field] ?? '') ?? ''

function projectGroup(group) {
  const { closed, summary } = group.data
  const activity = closed ? summary.counts[0]?.kind ?? 'thinking' : summary.running ?? 'thinking'
  const stage = summary.preparing ? `prepare.${activity === 'thinking' ? 'tools' : activity}` : activity
  return {
    ...group,
    label: closed ? processTitle(summary, translateChat) : translateChat(`message.stepProcess.${stage}`),
    activity,
  }
}

function projectTrigger(node) {
  const details = turnTriggerDetails(node.data)
  return { ...details, label: translateChat(details.title), explanation: translateChat('message.trigger.explanation') }
}

function deltaRow(row, previous, appends) {
  if (row.node.kind !== 'assistant-step' || previous?.node.kind !== 'assistant-step') return row
  const data = row.node.data
  // Official nodes carry cumulative content. Keep the full node in the
  // snapshot cache and send only the appended text of a matching live block.
  const blocks = data.blocks.map((block, index) => {
    const before = previous.node.data.blocks[index]
    if (before?.kind !== block.kind) return block
    if (appends?.has(index)) {
      const retain = before.text.length
      return { ...block, text: { retain, append: block.text.slice(retain) } }
    }
    return appendTextField(block, before, 'text')
  })
  return { ...row, node: { ...row.node, data: { ...data, blocks } } }
}

export async function openChatMirror(sessionId, remote, memoryCompletion, turnFor, liveGoal) {
  const session = new Session(sessionId, {
    ...remote,
    $stream: options => new RemoteStream(connection, options),
  })
  const root = new Context()
  const epoch = randomUUID()
  const waiters = new Set()
  const journal = []
  const nodes = new Map()
  const subscriptions = new Map()
  const dirty = new Set()
  const groups = new Map()
  const sentGroups = new Map()
  const groupSubscriptions = new Map()
  const dirtyGroups = new Set()
  const markdown = new ChatMarkdown()
  const portraits = new PortraitReactions()
  const badges = new MessageReactions()
  const originals = new WeakMap()
  let version = 0, reviewVersion = 0, delegationVersion = 0, order = [], source, view, opened, failure, pending = false, closed = false
  let flow, retryWithoutTools = false
  let goal = null, todos = [], goalDirty = true, todosDirty = true
  function goalChanged() {
    goalDirty = true
    stage()
  }
  function todosChanged() {
    todosDirty = true
    stage()
  }
  let meter, meterDirty = true
  function measurementChanged() {
    meterDirty = true
    stage()
  }

  function notify() {
    for (const resolve of waiters) resolve()
  }

  function stage(key) {
    if (key !== undefined) dirty.add(key)
    if (pending) return
    pending = true
    queueMicrotask(publish)
  }

  function publish() {
    pending = false
    if (closed) return
    const snapshot = source.getSnapshot()
    if (!snapshot) return
    const changedOrder = order !== snapshot.order
    const grouped = view.snapshot.getSnapshot().views.grouped('chat')
    const changedFlow = flow !== grouped?.entries
    const groupsRemoved = []
    if (changedFlow) {
      flow = grouped?.entries
      const keep = new Set(flow?.filter(entry => entry.kind === 'group').map(entry => entry.key))
      for (const [key, stop] of groupSubscriptions) {
        if (keep.has(key)) continue
        stop()
        groupSubscriptions.delete(key)
        dirtyGroups.delete(key)
        groups.delete(key)
        sentGroups.delete(key)
        groupsRemoved.push(key)
      }
      for (const key of keep) {
        if (groupSubscriptions.has(key)) continue
        const observable = grouped.groupSource(key)
        groupSubscriptions.set(key, observable.subscribe(() => {
          dirtyGroups.add(key)
          stage()
        }))
        dirtyGroups.add(key)
      }
    }
    const groupsUpserted = []
    for (const key of dirtyGroups) {
      const group = grouped?.groupSource(key).getSnapshot()
      if (group === undefined || groups.get(key) === group) continue
      groups.set(key, group)
      const projected = projectGroup(group)
      sentGroups.set(key, projected)
      groupsUpserted.push(projected)
    }
    dirtyGroups.clear()
    const removed = []
    let badgeFrom = order.length
    // Stream updates touch the dirty nodes below. Only changes to the order
    // justify revisiting the full subscription list.
    if (changedOrder) {
      const keep = new Set(snapshot.order)
      for (const [key, stop] of subscriptions) {
        if (keep.has(key)) continue
        stop()
        subscriptions.delete(key)
        nodes.delete(key)
        markdown.remove(key)
        dirty.delete(key)
        removed.push(key)
      }
      let index = 0
      for (const key of snapshot.order) {
        if (order[index] !== key && index < badgeFrom) badgeFrom = index
        index++
        if (subscriptions.has(key)) continue
        const stops = [snapshot.nodes.source(key), snapshot.nodes.processSource(key), snapshot.nodes.bottomSource(key)]
          .map(observable => observable.subscribe(() => stage(key)))
        subscriptions.set(key, () => { for (const stop of stops) stop() })
        dirty.add(key)
      }
      order = snapshot.order
      badgeFrom = Math.min(badgeFrom, order.length)
    }
    const upserts = []
    const markdownChanges = Object.create(null)
    let reaction
    for (const key of dirty) {
      const original = snapshot.nodes.get(key)
      if (original === undefined) continue
      const process = snapshot.nodes.processSource(key).getSnapshot()
      const bottom = snapshot.nodes.bottomSource(key).getSnapshot()
      const old = nodes.get(key)
      const same = old && originals.get(old) === original
      if (same && old.process === process && old.bottom === bottom) continue
      const { node, emotion, appends, badge } = same ? old : portraits.project(original, old?.node)
      if (emotion && version && node.visibility === 'visible') reaction = { turn: node.data.turn, emotion }
      if (!same) {
        const change = markdown.update(node)
        if (change !== undefined) markdownChanges[key] = change
      }
      if (old && (badge !== old.badge || (old.node.visibility !== node.visibility &&
        (badge || node.kind === 'user' || node.kind === 'steering')))) {
        const index = order.lastIndexOf(key)
        if (index >= 0) badgeFrom = Math.min(badgeFrom, index)
      }
      const row = { node, process: process ?? null, bottom,
        ...(node.kind === 'compaction' && node.data.kind === 'compaction'
          ? { memory: old?.node === node ? old.memory : memoryCompletion?.(sessionId, node.data.summaryEventSeq) } : {}),
        ...(node.kind === 'turn-process' ? { processAlwaysOpen: turnProcessAlwaysOpen(node) } : {}),
        ...(node.kind === 'turn-trigger' ? { trigger: projectTrigger(node) } : {}) }
      if (badge) Object.defineProperty(row, 'badge', { value: badge })
      originals.set(row, original)
      nodes.set(key, row)
      upserts.push(deltaRow(row, old, appends))
    }
    dirty.clear()
    const messageReactions = badges.update(order, nodes, badgeFrom)
    const facts = session.getSnapshot()
    const openTurn = view.openTurn.getSnapshot() ?? null
    const tail = snapshot.timeline.turns.get(snapshot.timeline.turnOrder.at(-1))
    // Capture successful publications once at close, never on text deltas.
    const latestTurn = lastTurn === tail && version !== 0 ? publishedLatest :
      tail ? { id: tail.turn, status: tail.status, reason: tail.end?.data.reason ?? null } : null
    if (latestTurn !== publishedLatest && tail?.status === 'closed') {
      const turn = turnFor?.(sessionId)
      if (turn?.disabledTools && latestTurn.reason?.kind === 'completed') {
        latestTurn.disabledTools = turn.disabledTools
      }
      if ((turn?.generatedMedia?.size || turn?.deliveries?.size) && latestTurn.reason?.kind === 'completed') {
        latestTurn.generated = { requestId: turn.requestId, items: [
          ...turn.generatedMedia?.values() ?? [], ...turn.deliveries?.values() ?? [],
        ] }
      }
      if (turn?.publishedSpaces?.size) {
        latestTurn.publication = { requestId: turn.requestId, ids: [...turn.publishedSpaces] }
      }
    }
    // Streaming deltas do not change the meter. Read only the two official
    // projections when notified, never estimate tokens from transcript text.
    const previousMeter = meter
    if (meterDirty) {
      meterDirty = false
      const pressure = session.projections.get('contextPressure')
      const breakdown = session.projections.get('contextBreakdown')
      const used = pressure?.projectedTokens ?? pressure?.pressureTokens
      meter = used == null || !(pressure?.contextWindow > 0) ? null : {
        used, capacity: pressure.contextWindow,
        system: breakdown?.systemTokens, tools: breakdown?.toolsTokens, messages: breakdown?.messageTokens,
      }
    }
    // Only the two projections and activation events invalidate the dock.
    // Ordinary stream patches must not walk or serialize the task list.
    const oldGoal = goal, oldTodos = todos
    if (goalDirty) {
      goalDirty = false
      const snapshot = session.projections.get('goal')?.goal
      goal = null
      if (snapshot && snapshot.phase !== 'complete') {
        const { id, revision, phase, objective, blockedReason } = snapshot
        const current = phase === 'active' ? liveGoal?.(sessionId) : undefined
        goal = { id, revision, phase, objective, reason: blockedReason?.message,
          armed: current?.id === id && current.revision === revision && current.activation === 'armed' }
      }
      if (isDeepStrictEqual(goal, oldGoal)) goal = oldGoal
    }
    if (todosDirty) {
      todosDirty = false
      const next = session.projections.get('todos') ?? []
      if (!isDeepStrictEqual(next, todos)) todos = next
    }
    const state = {
      ...(oldGoal !== goal ? { goal } : {}),
      ...(oldTodos !== todos ? { todos } : {}),
      ...(meter !== previousMeter ? { contextMeter: meter } : {}),
      ...(publishedFacts !== facts ? { facts } : {}),
      ...(publishedTurn !== openTurn ? { openTurn } : {}),
      ...(lastTurn !== tail || version === 0 ? { latestTurn } : {}),
    }
    if (!changedOrder && !changedFlow && !groupsUpserted.length && !groupsRemoved.length &&
      !upserts.length && !removed.length && Object.keys(state).length === 0) return
    publishedFacts = facts
    publishedTurn = openTurn
    publishedLatest = latestTurn
    lastTurn = tail
    journal.push({ version: ++version,
      ...(messageReactions ? { messageReactions } : {}),
      ...(reaction && reaction.turn === tail?.turn ? { reaction } : {}), ...(changedOrder ? { order } : {}),
      ...(changedFlow ? { flow: flow ?? null } : {}),
      ...(groupsUpserted.length ? { groups: groupsUpserted } : {}),
      ...(groupsRemoved.length ? { groupsRemoved } : {}),
      upserts, removed, markdown: markdownChanges, ...state })
    if (journal.length > journalLimit) journal.shift()
    notify()
  }

  let publishedFacts, publishedTurn, publishedLatest, lastTurn
  const fiber = root.plugin((ctx) => {
    const owner = { ctx, sessionId, eventSource: session.eventSource }
    const retainInfo = { referenceCount: 1, retainedBy: {}, retainedFacets: { conversation: 1 } }
    const retained = { getSnapshot: () => retainInfo, subscribe: () => () => {} }
    const assembly = new UiConversation(ctx, {
      binding: id => id === sessionId ? owner : undefined,
      retainInfo: () => retained,
    })
    registerConversationNodes(ctx)
    view = assembly.binding(owner)
    source = view.target('chat')
    ctx.effect(() => source.subscribe(() => stage()))
    ctx.effect(() => view.snapshot.subscribe(() => stage()))
    ctx.effect(() => session.subscribe(() => stage()))
    ctx.effect(() => session.projections.faceOf('goal').subscribe(goalChanged))
    ctx.effect(() => session.projections.faceOf('todos').subscribe(todosChanged))
    for (const key of ['contextPressure', 'contextBreakdown']) {
      ctx.effect(() => session.projections.faceOf(key).subscribe(measurementChanged))
    }
  })
  await fiber
  stage()
  opened = session.open().catch(error => {
    failure = error
    notify()
    throw error
  })
  // Callers waiting for the first opening observe the same error.
  void opened.catch(() => {})

  return {
    session,
    opened,
    goalChanged,
    get window() { return session.eventSource.getSnapshot() },
    get official() { return source.getSnapshot() },
    toolRetry(active) {
      if (closed || retryWithoutTools === active) return
      retryWithoutTools = active
      journal.push({version: ++version, upserts: [], removed: [], retryWithoutTools})
      if (journal.length > journalLimit) journal.shift()
      notify()
    },
    controlChanged(kind) {
      if (closed) return
      if (kind === 'review') reviewVersion = ++version
      else delegationVersion = ++version
      journal.push({ version, upserts: [], removed: [] })
      if (journal.length > journalLimit) journal.shift()
      notify()
    },
    async read(cursor, signal, waitForChange = true) {
      await opened
      await Promise.resolve()
      if (waitForChange && cursor?.epoch === epoch && cursor.version === version && !closed) {
        await new Promise(resolve => {
          const finish = () => {
            clearTimeout(timeout)
            waiters.delete(finish)
            signal?.removeEventListener('abort', finish)
            resolve()
          }
          const timeout = setTimeout(finish, 18_000)
          waiters.add(finish)
          if (signal?.aborted) finish()
          else signal?.addEventListener('abort', finish, { once: true })
        })
      }
      if (failure) throw failure
      if (closed) throw new Error('DSH chat mirror closed')
      const current = { epoch, version }
      if (cursor?.epoch === epoch && Number.isSafeInteger(cursor.version)
        && cursor.version <= version && cursor.version >= (journal[0]?.version ?? version + 1) - 1) {
        // Streaming text never scans the journal for user decisions.
        return { cursor: current, ...(cursor.version < reviewVersion ? { reviewChanged: true } : {}),
          ...(cursor.version < delegationVersion ? { delegationChanged: true } : {}),
          changes: journal.slice(cursor.version - (journal[0]?.version ?? version + 1) + 1) }
      }
      return { cursor: current, snapshot: { order, retryWithoutTools, goal, todos, contextMeter: meter, messageReactions: badges.snapshot(), flow: flow ?? null, groups: [...sentGroups.values()],
        nodes: [...nodes.values()], markdown: markdown.snapshot(), facts: publishedFacts, openTurn: publishedTurn, latestTurn: publishedLatest } }
    },
    async close() {
      closed = true
      notify()
      for (const stop of subscriptions.values()) stop()
      subscriptions.clear()
      for (const stop of groupSubscriptions.values()) stop()
      groupSubscriptions.clear()
      await session.dispose()
      await fiber.dispose()
    },
  }
}

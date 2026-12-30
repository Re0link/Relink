import { openChatMirror } from './chat-mirror.mjs'
import { randomUUID } from 'node:crypto'
import { registerRelinkRpc } from './host-rpc.mjs'
import { deliverFlutterFrame, waitForFlutterFrame } from './lib/dsh-headless.mjs'
import { prepareChatModel } from './model-preferences.mjs'

const idleMs = 120_000
const endpoints = ['relinkChat/read', 'relinkChat/older', 'relinkChat/send', 'relinkChat/confirmInput', 'relinkChat/stop']
const fail = (code, message) => ({ ok: false, error: { code, message, details: {} } })
const piProtocols = new Set(['openai-completions', 'openai-responses', 'anthropic-messages', 'google-generative-ai'])

export function installChatMirrors(ctx, isDeleting, beginTurn, memoryCompletion, turnFor) {
  const mirrors = new Map()
  // follow() seeds the projection store on open. Later measurements arrive on
  // DSH's control feed, independently of streamed text. One host listener,
  // routed by session id, even with many retained conversations.
  const stopProjections = ctx.sessionProjections.onChanged((session, key, value, seq) => {
    if (key !== 'contextPressure' && key !== 'contextBreakdown' && key !== 'goal' && key !== 'todos') return
    mirrors.get(session.id)?.mirror.then(mirror => {
      mirror.session.projections.apply(key, value, seq)
    }, () => {})
  })
  const stopActivation = ctx.on('goal/activation-changed', ({ sessionId }) => {
    mirrors.get(sessionId)?.mirror.then(mirror => mirror.goalChanged(), () => {})
  })
  function liveGoal(sessionId) {
    const agent = ctx.agents.get(sessionId)
    return agent && ctx.get('goals')?.get(agent)
  }
  const reviews = new Map()
  const warmedProtocols = new Set()
  const frameStop = new AbortController()
  let disposed = false

  function review(sessionId, data, signal) {
    if (disposed || signal?.aborted || isDeleting(sessionId)) return Promise.resolve('cancelled')
    const id = randomUUID()
    const queue = reviews.get(sessionId) ?? new Map()
    reviews.set(sessionId, queue)
    const notify = () => mirrors.get(sessionId)?.mirror.then(mirror => mirror.reviewChanged(), () => {})
    return new Promise(resolve => {
      const cancel = () => finish('cancelled')
      const finish = outcome => {
        const item = queue.get(id)
        if (!queue.delete(id)) return
        if (item.token && typeof outcome === 'string') outcome = 'unknown'
        signal?.removeEventListener('abort', cancel)
        clearTimeout(timeout)
        if (!queue.size) reviews.delete(sessionId)
        notify()
        resolve(data.kind === 'creator' ? { operationId:id,
          ...(typeof outcome === 'string' ? { status:outcome } : outcome) } : outcome)
      }
      const timeout = setTimeout(() => finish('unavailable'), 300_000)
      timeout.unref()
      signal?.addEventListener('abort', cancel, { once: true })
      queue.set(id, { data: { ...data, id }, finish })
      if (queue.size === 1) notify()
    })
  }

  function cancelReviews(id) {
    for (const item of reviews.get(id)?.values() ?? []) item.finish('cancelled')
  }

  function warmProvider(sessionId) {
    const provider = ctx.get('agents')?.get(sessionId)?.model.current()?.provider
    if (!provider) return
    const row = ctx.get('llm')?.listConfigurableProviders().find(route => route.provider === provider)
    if (row?.settingsNs !== 'llm-pi-ai') return
    const entry = ctx.get('configEditor')?.entries().find(entry => entry.options.id === row.settingsNs)
    const read = value => typeof value?.get === 'function' ? value.get() : value
    const config = row.settingsPath.reduce((value, segment) => read(value)?.[segment], entry?.fiber?.effectiveConfig)
    const api = read(read(config)?.api)
    if (!piProtocols.has(api) || warmedProtocols.has(api)) return
    warmedProtocols.add(api)
    // pi-ai resolves this same module on its first model request. Load it
    // while the draft is idle, with no credentials, extra call or prompt work.
    void import(`@earendil-works/pi-ai/api/${api}`).catch(() => warmedProtocols.delete(api))
  }

  function remotes() {
    const peer = ctx.connection.browserPeer
    const args = request => ({ request })
    const unary = async (method, request, signal) => {
      try {
        return { ok: true, value: await ctx.typertGateway.invoke({ namespace: 'session', method, args: args(request), peer, signal }) }
      } catch (error) {
        return fail(error.code ?? 'relink/host-call', error.message)
      }
    }
    return { session: {
      follow: async function* (request, signal) {
        yield* await ctx.typertGateway.stream({ namespace: 'session', method: 'follow', args: args(request), peer, signal })
      },
      page: (request, signal) => unary('page', request, signal),
      prompt: (request, signal) => unary('prompt', request, signal),
      cancel: (request, signal) => unary('cancel', request, signal),
    } }
  }

  function evict(id, entry) {
    if (mirrors.get(id) !== entry) return
    mirrors.delete(id)
    clearTimeout(entry.timer)
    return entry.mirror.then(mirror => mirror.close(), () => {})
  }

  async function dispatch(endpoint, args, signal) {
    if (disposed) return fail('relink/closed', 'Relink Chat service closed')
    const { sessionId, cursor, text, receipts = [], requestId: submissionId, prepareDraft, waitForChange, modelSelection, modelParameters, companion } = args ?? {}
    if (typeof sessionId !== 'string' || !/^[\w.:-]{1,200}$/.test(sessionId)) return fail('relink/invalid', 'Invalid DSH Session id')
    if (isDeleting(sessionId)) return fail('relink/deleting', '这段对话正在删除')
    if (endpoint === 'relinkChat/send' && (typeof text !== 'string' || !Array.isArray(receipts) ||
        receipts.some(id => typeof id !== 'string') || (!text.trim() && !receipts.length))) {
      return fail('relink/invalid', '无效的消息或附件')
    }
    let entry = mirrors.get(sessionId)
    if (!entry) {
      entry = { mirror: openChatMirror(sessionId, remotes(), memoryCompletion, turnFor, liveGoal), timer: undefined, readers: 0 }
      mirrors.set(sessionId, entry)
    }
    entry.readers++
    clearTimeout(entry.timer)
    try {
      if (endpoint === 'relinkChat/read' && cursor == null && prepareDraft === true) {
        // An optional SDK import must never fail the official session read.
        void Promise.resolve().then(() => warmProvider(sessionId)).catch(() => {})
      }
      const mirror = await entry.mirror
      await mirror.opened
      if (isDeleting(sessionId)) return fail('relink/deleting', '这段对话正在删除')
      const facts = mirror.session.getSnapshot()
      if (facts.openError) return { ok: false, error: facts.openError }
      switch (endpoint) {
        case 'relinkChat/read': {
          const packet = await mirror.read(cursor, signal, waitForChange !== false)
          // Carry only the currently actionable request, never replay past approvals from the journal.
          if (packet.snapshot || packet.reviewChanged) {
            packet.review = reviews.get(sessionId)?.values().next().value?.data ?? null
          }
          return { ok: true, value: { ...packet, flutterFrames: true, messageActions: ctx.get('sessionQuery') != null } }
        }
        case 'relinkChat/older': {
          await mirror.session.loadOlder()
          mirror.session.consumeOlder()
          return { ok: true, value: {} }
        }
        case 'relinkChat/send': {
          const steering = args.steer === true
          if (steering) {
            if (!submissionId || companion !== undefined) return fail('relink/invalid', '无效的插话请求')
          } else {
            // Reading history stays cold. On the first send after restart let
            // DSH resume its saved preset before selecting the model and tools.
            const agent = ctx.agents.get(sessionId) ?? await ctx.typert.lookups.get('agent').resolve(sessionId)
            await prepareChatModel(ctx, sessionId, modelSelection, modelParameters)
            if (companion !== undefined) {
              if (!agent || typeof args.role?.id !== 'string' || typeof args.role.name !== 'string' ||
                  typeof args.role.description !== 'string' || !companion ||
                  !Array.isArray(companion.messages) || (!companion.messages.length && !receipts.length) ||
                  companion.messages.some(message => typeof message !== 'string' || !message.trim())) {
                return fail('relink/invalid', '无效的拟人回复请求')
              }
            }
            await beginTurn?.(agent, args.work, sessionId, submissionId, companion, args.role)
          }
          const content = [
            ...receipts.map(receiptId => ({ type: 'file', receiptId })),
            ...(companion ? companion.messages.map((message, index) => ({
              type: 'text', text: index === 0 ? message : '\n' + message,
            })) : text.trim() ? [{ type: 'text', text }] : []),
          ]
          if (submissionId !== undefined) {
            return await remotes().session.prompt({ sessionId, requestId: submissionId, mode: steering ? 'steer' : 'queue', content }, signal)
          }
          const { requestId } = mirror.session.beginSubmission({ text, mode: 'queue', attachments: [] })
          return await mirror.session.prompt(content, 'queue', signal, requestId)
        }
        case 'relinkChat/confirmInput': {
          const session = ctx.sessions.get(sessionId)
          return { ok: true, value: { saved: session != null && await ctx.sessions.flush(session) } }
        }
        case 'relinkChat/stop': return await mirror.session.cancel()
      }
    } catch (error) {
      return fail(error.code ?? 'relink/chat', error.message)
    } finally {
      entry.readers--
      if (!entry.readers && !disposed && mirrors.get(sessionId) === entry) {
        entry.timer = setTimeout(() => { void evict(sessionId, entry) }, idleMs)
        entry.timer.unref()
      }
    }
  }
  const remove = [...endpoints].map(endpoint => registerRelinkRpc(ctx.connection, endpoint, (args, signal) => dispatch(endpoint, args, signal)))
  remove.push(ctx.on('approval/request', (req, next) => {
    const preset = ctx.get('agentPresets')?.composedPreset(req.agent.ctx)
    if (preset !== 'relink-chat' && preset !== 'relink-create') return next()
    return review(req.agent.session.id, {
      kind: 'approval', tool: req.toolName, reason: req.reason ?? req.displayReason?.zh ?? req.displayReason?.en ?? '',
    }, req.signal)
  }))
  remove.push(registerRelinkRpc(ctx.connection, 'relinkChat/review', args => {
    const first = reviews.get(args?.sessionId)?.values().next().value
    if (first?.data.kind === 'creator' && first.data.id === args.id) {
      const stale = () => fail('relink/stale-review', '操作已结束或请求已变更')
      if (args.claim === true && !first.token && !first.data.read) {
        first.token = randomUUID()
        return { ok:true, value:{token:first.token} }
      }
      if (args.allow === false && !first.token) first.finish('rejected')
      else if ((first.data.read || first.token && first.token === args.token) &&
        ['approved','applied','conflict','cancelled','failed','unknown','unavailable','previewed'].includes(args.result?.status)) {
        first.finish(args.result)
      } else return stale()
      return { ok:true, value:{} }
    }
    const choosing = first?.data.kind === 'phoneChoice'
    if (!first || first.data.id !== args.id || (choosing
      ? !first.data.options.includes(args.choice) : typeof args.allow !== 'boolean')) {
      return fail('relink/stale-review', '操作已结束或请求已变更')
    }
    first.finish(choosing ? { choice: args.choice } : args.allow ? 'allowed-once' : 'rejected')
    return { ok: true, value: {} }
  }))
  remove.push(registerRelinkRpc(ctx.connection, 'relinkChat/frame', async (args, signal) => {
    const { ticket, timeMicros } = args ?? {}
    if (ticket !== undefined || timeMicros !== undefined) {
      if (!Number.isSafeInteger(ticket) || ticket < 1 || !Number.isSafeInteger(timeMicros) || timeMicros < 0) {
        return fail('relink/invalid-frame', 'Expected a Flutter frame ticket and timestamp')
      }
      if (!disposed && !signal.aborted) deliverFlutterFrame(ticket, timeMicros)
    }
    const next = await waitForFlutterFrame(AbortSignal.any([signal, frameStop.signal]))
    return { ok: true, value: { ticket: next } }
  }))
  return {
    review,
    async toolRetry(sessionId, active) {
      const mirror = await mirrors.get(sessionId)?.mirror
      mirror?.toolRetry(active)
    },
    askPhoneChoice(sessionId, name, manual, signal) {
      const options = manual ? ['已选好，继续'] : [name, name + ' 分身']
      const title = manual ? '请在虚拟屏中选择要打开的应用' : '打开哪个应用？'
      return review(sessionId, { kind: 'phoneChoice', title, options }, signal)
        .then(answer => {
          if (!answer?.choice) return null
          if (manual) return 'confirm'
          return answer.choice === name ? 'original' : 'clone'
        })
    },
    close(id) {
      cancelReviews(id)
      const entry = mirrors.get(id)
      if (entry) return evict(id, entry)
    },
    async dispose() {
      disposed = true
      stopProjections()
      stopActivation()
      for (const id of reviews.keys()) cancelReviews(id)
      frameStop.abort()
      await Promise.all([...remove.map(stop => stop()), ...[...mirrors].map(([id, entry]) => evict(id, entry))])
    },
  }
}

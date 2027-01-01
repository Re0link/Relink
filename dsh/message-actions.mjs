import { scanPortraitText } from './portrait-reactions.mjs'
import { Readable } from 'node:stream'
import { randomUUID } from 'node:crypto'
import { registerRelinkRpc } from './host-rpc.mjs'
import { prepareChatModel } from './model-preferences.mjs'

function fail(code, message) {
  return { ok: false, error: { code, message, details: {} } }
}

export function findMessageRestart(events, seq, replacement, replacementPart) {
  const target = events[seq]
  if (target?.type !== 'user/message' || target.data.source.kind !== 'user') {
    return null
  }
  const content = target.data.content
  if (!content?.length || content.some(part => !['text', 'image', 'file'].includes(part.type))) return null

  let turnStart = seq
  while (turnStart > 0 && events[turnStart].type !== 'turn/start' &&
      events[turnStart].type !== 'turn/end') turnStart--
  if (events[turnStart]?.type !== 'turn/start') return null

  let earlierEnd = turnStart - 1
  while (earlierEnd >= 0 && events[earlierEnd].type !== 'turn/end') earlierEnd--
  let cut = turnStart - 1
  for (let pos = earlierEnd + 1; pos < turnStart; pos++) {
    const event = events[pos]
    if (event.type === 'agent/inbox/spliced' && event.data.inserted.some(input => input.id === target.data.id)) {
      cut = pos - 1
      break
    }
  }
  if (cut < 0 || !events.slice(seq + 1).some(event => event.type === 'turn/end')) return null
  const texts = content.filter(part => part.type === 'text').map(part => part.text)
  if (replacementPart !== undefined) {
    if (!Number.isSafeInteger(replacementPart) || replacementPart < 0 ||
        replacementPart >= texts.length || !replacement?.trim()) return null
    texts[replacementPart] = replacementPart === 0 ? replacement : '\n' + replacement
  } else if (replacement !== undefined) {
    texts.splice(0, texts.length, replacement)
  }
  return {
    atSeq: cut,
    previousTurn: earlierEnd >= 0 ? events[earlierEnd].data.turn : 0,
    previousInputs: events.slice(0, cut + 1).filter(event => event.type === 'user/message' && event.data.source.kind === 'user').length,
    attachments: content.filter(part => part.type === 'image' || part.type === 'file'),
    texts,
  }
}

async function restageAttachment(ctx, sessionId, part, signal) {
  const { attachment } = part
  const request = { sessionId, name: attachment.name, signal }
  if (part.type === 'file') {
    return (await ctx.fileUploads.uploadStream({
      ...request, data: ctx.attachments.readFileStream(attachment, signal),
    })).receiptId
  }
  const image = await ctx.attachments.readImage(attachment, signal)
  const data = (async function* () { yield image.data })()
  return (await ctx.fileUploads.uploadImageStream({ ...request, data, mediaType: attachment.mediaType })).receiptId
}

export function installMessageActions(ctx, lifecycle, beginTurn) {
  // Resolve the original from a user message, never a path or a client-supplied file reference.
  const removeAttachment = ctx.connection.fetch.register({
    path: '/api/relinkMessageActions/attachment', methods: ['GET'], requestBody: 'buffered',
    async fetch(request) {
      const q = new URL(request.url).searchParams
      const session = q.get('sessionId'), id = q.get('requestId')
      const seq = Number(q.get('seq')), index = Number(q.get('index'))
      const missing = () => new Response(null, {status:404})
      if (!session || !/^[\w.:-]{1,200}$/.test(session) || !id ||
          !Number.isSafeInteger(seq) || seq<0 || !Number.isSafeInteger(index) || index<0) return missing()
      try {
        const view = await ctx.sessionQuery.observeSession(session)
        let part
        try {
          const event = view.events[seq]
          if (event?.type !== 'user/message' || event.data.source.kind !== 'user' ||
              event.data.source.rpcId !== id) return missing()
          part = event.data.content.filter(p => p.type==='image' || p.type==='file')[index]
        } finally { view[Symbol.dispose]() }
        if (!part?.attachment) return missing()
        const body = part.type === 'file'
          ? Readable.toWeb(Readable.from(ctx.attachments.readFileStream(part.attachment,request.signal), {objectMode:false}))
          : (await ctx.attachments.readImage(part.attachment,request.signal)).data
        return new Response(body,{headers:{'content-type':'application/octet-stream',
          'cache-control':'private, no-store','x-content-type-options':'nosniff'}})
      } catch { return missing() }
    },
  })
  const endpoint = 'relinkMessageActions/restart'
  const removeRestart = registerRelinkRpc(ctx.connection, endpoint, async (args, signal) => {
    const { sessionId, seq, replacement, attachments, modelSelection, modelParameters } = args ?? {}
    if (typeof sessionId !== 'string' || !/^[\w.:-]{1,200}$/.test(sessionId) ||
        !Number.isSafeInteger(seq) || seq < 0 ||
        (replacement !== undefined && typeof replacement !== 'string') ||
        (attachments !== undefined && (!Array.isArray(attachments) || replacement === undefined))) {
      return fail('relink/invalid-message', '无效的消息操作')
    }
    try {
      return await lifecycle.exclusive(sessionId, async root => {
        const agent = ctx.agents.get(sessionId)
        if (agent?.status === 'running' || agent?.inbox.nextTurn.length || agent?.inbox.nextStep.length) {
          return fail('relink/busy', '请等当前回复结束')
        }
        const observation = await ctx.sessionQuery.observeSession(sessionId)
        let restart
        try {
          restart = findMessageRestart(observation.events, seq, replacement, args.companion?.replacementPart)
        } finally {
          observation[Symbol.dispose]()
        }
        if (!restart) return fail('relink/message-unavailable', '无法从这条消息重新发送')
        const selected = attachments === undefined ? restart.attachments : attachments.map(part =>
          Number.isSafeInteger(part?.keep) ? restart.attachments[part.keep] :
            typeof part?.receiptId === 'string' && agent ? ctx.fileUploads.resolve(agent, part.receiptId) : undefined)
        if (selected.some(part => part == null) || (!restart.texts.some(text => text.trim()) && selected.length === 0)) {
          return fail('relink/invalid-attachment', '原附件或新附件已失效，请重新选择')
        }

        const invoke = (method, request) => ctx.typertGateway.invoke({
          namespace: 'session', method, args: { request }, peer: ctx.connection.browserPeer, signal,
        })
        const fork = await lifecycle.fork(root, () =>
          invoke('fork', { sessionId, atSeq: restart.atSeq, allowMigration: false }))
        await prepareChatModel(ctx, fork.sessionId, modelSelection, modelParameters)
        const forkAgent = ctx.agents.get(fork.sessionId)
        const content = []
        for (const part of selected) {
          content.push({ type: 'file', receiptId: await restageAttachment(ctx, fork.sessionId, part, signal) })
        }
        for (const text of restart.texts) {
          if (text.trim()) content.push({ type: 'text', text })
        }
        const requestId = randomUUID()
        await beginTurn?.(forkAgent, args.work, fork.sessionId, requestId, args.companion, args.role)
        await invoke('prompt', {
          sessionId: fork.sessionId, requestId, mode: 'queue', content,
        })
        return { ok: true, value: { sessionId: fork.sessionId, previousTurn: restart.previousTurn, previousInputs: restart.previousInputs, requestId } }
      })
    } catch (error) {
      return fail(error.code ?? 'relink/message-action', error.message)
    }
  })

  const removeReply = registerRelinkRpc(ctx.connection, 'relinkMessageActions/reply', async (args, signal) => {
    const {sessionId, seq, action, step, expected, text, earlier = []} = args ?? {}
    if (typeof sessionId !== 'string' || !/^[\w-][\w.-]{0,199}$/.test(sessionId) ||
        !Number.isSafeInteger(seq) || seq < 0 || !['branch','branchTurn','edit','delete'].includes(action) ||
        (action === 'branchTurn' && (text != null || step != null || earlier?.length !== 0)) ||
        !Array.isArray(earlier) || earlier.some(item => !Number.isSafeInteger(item?.step) ||
          item.step === step || typeof item.expected !== 'string') ||
        (step != null && !Number.isSafeInteger(step)) || typeof expected !== 'string' || !expected.trim() ||
        (action === 'edit' && (typeof text !== 'string' || !text.trim())) ||
        (text != null && (typeof text !== 'string' || text.length > 1000000))) {
      return fail('relink/invalid-message','消息操作无效')
    }
    try {
      return await lifecycle.exclusive(sessionId, async root => {
        const agent = ctx.agents.get(sessionId)
        if (agent?.status === 'running' || agent?.inbox.nextTurn.length || agent?.inbox.nextStep.length)
          return fail('relink/busy','请等当前回复结束')
        if (agent && !await ctx.sessions.flush(agent.session)) return fail('relink/save','请等消息保存后重试')
        const view = await ctx.sessionQuery.observeSession(sessionId)
        try {
          const events = view.events
          const input = events[seq]
          const stale = () => fail('relink/message-unavailable','消息已变化，请重新选择')
          if (input?.type !== 'user/message' || input.data.source.kind !== 'user' ||
              input.data.source.rpcId !== args.requestId) return stale()
          const previous = new Map(earlier.map(item => [item.step, item.expected]))
          const matched = []
          let end = seq+1, answer
          while (end < events.length && events[end].type !== 'turn/end') {
            const event = events[end++]
            if (event.type === 'assistant/message' && previous.has(event.data.step)) {
              const visible = event.data.message.content.filter(p => p.type === 'text')
                .map(p => scanPortraitText(p.text, false, []).text).join('')
              if (visible !== previous.get(event.data.step)) return stale()
              matched.push(event)
              previous.delete(event.data.step)
            }
            if (event.type === 'assistant/message' && (step == null || event.data.step === step) &&
                event.data.message.content.some(part=>part.type === 'text' && part.text.trim())) answer = event
          }
          if (end >= events.length || end >= (view.persistedEventCount ?? events.length)) return stale()
          const forkTurn = async () => {
            const fork = await ctx.typertGateway.invoke({
              namespace:'session',method:'fork',args:{request:{sessionId,atSeq:end,allowMigration:false}},
              peer:ctx.connection.browserPeer,signal,
            })
            return {ok:true,value:{sessionId:fork.sessionId}}
          }
          if (action === 'branchTurn') return await forkTurn()
          if (matched.length !== earlier.length || !answer ||
              matched.some(event => event.seq >= answer.seq)) return stale()
          const {message} = answer.data
          // Flutter edits the same visible projection as the timeline. Retain
          // private cues on a rewrite without exposing them in the editor.
          const cues = []
          const original = message.content.filter(p => p.type === 'text')
            .map(p => scanPortraitText(p.text, false, cues).text).join('')
          if (original !== expected) return stale()
          if (action === 'branch' && (text == null || text === original)) return await forkTurn()
          // A revision keeps event positions stable for attachments, tools and bubble references.
          // Publish a separate durable log only after the source has closed its turn.
          const id = 'session-'+randomUUID()
          const content = []
          let inserted = false
          for (const part of message.content) {
            if (part.type !== 'text') content.push(part)
            else if (!inserted && text) {
              content.push({ type: 'text', text: cues.join('') + text })
              inserted = true
            }
          }
          const log = events.slice(0,action === 'branch' ? end+1 : view.persistedEventCount ?? events.length)
          for (const event of matched) {
            const data = event.data
            const content = data.message.content.filter(part => part.type !== 'text')
            log[event.seq] = {...event, data: {...data, stream: [], message: {...data.message, content}}}
          }
          log[answer.seq] = {...answer,data:{...answer.data,stream:[],message:{...message,content}}}
          if (action !== 'branch') await lifecycle.trackRevision(id, root)
          const handle = await ctx.sessionPersistence.create({...view.header,id,createdAt:Date.now()}, {
            signal, inheritedEventCount: view.inheritedEventCount,
          })
          try { await handle.append(log,{signal}) } finally { await handle.close() }
          return {ok:true,value:{sessionId:id}}
        } finally { view[Symbol.dispose]() }
      })
    } catch (error) {
      return fail(error.code ?? 'relink/message-action',error.message)
    }
  })
  return async () => { await removeAttachment(); await removeReply(); await removeRestart() }
}

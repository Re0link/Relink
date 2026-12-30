export function canRetryWithoutTools(failure) {
  if (!failure) return false
  const {status, code, message = ''} = failure
  if (status != null && ![400,422,501].includes(status)) return false
  const text = String(message).trim().toLowerCase()
  if (/^(?:auth|aborted|timeout|rate_limit|context_length_exceeded)$/i.test(code)) return false
  if (/^(?:unsupported_tools|tools_not_supported|unsupported_tool_calling|function_calling_not_supported)$/i.test(code)) return true
  const generic = text.replace(/^(?:http\s*)?400\b[\s:-]*|^.*?api error \(400\):\s*/, '')
  if (/^(?:bad request|invalid request(?: error)?|status code \(no body\)|请求错误|错误请求|请求无效)?[.!。]?$/.test(generic)) {
    return status === 400 || code === 'BAD_REQUEST' || generic !== text
  }
  if (/\b(?:schema|tool_choice|parallel_tool_calls|tool_calls\[|tools\[)|参数格式|工具定义/.test(text)) return false
  return /(?:does not support|doesn't support|unsupported(?: parameter| field)?|unknown parameter|unrecognized (?:field|parameter))[:\s'"`]+(?:tools|tool calling|function calling)\b/.test(text) ||
    /\b(?:tools|tool calling|function calling)['"`]? (?:is |are )?(?:not supported|unsupported)\b/.test(text) ||
    /不支持(?:使用)?(?:工具调用|函数调用|工具参数|工具|tools\b)|(?:工具调用|函数调用|工具参数)(?:暂时|暂)?不支持/.test(text)
}

function plainRequest({tools, toolHistory, toolChoice, ...request}) {
  return request
}

export function installToolRetry(ctx, turns, mirrors) {
  const removeResult = ctx.on('tools/result', (exec, result) => {
    if (result.isError || exec.parent || !exec.toolStep || exec.signal.aborted) return
    const turn = turns.get(exec.agent)
    if (!turn?.requestId || !turn.model || turn.triedPlain || turn.recoveringTools) return
    const prefs = ctx.get('relinkModelPreferences')
    if (!prefs?.toolSettings(turn.model)?.disabled) return
    turn.recoveringTools = true
    prefs.recoverTools(turn.model).catch(error => {
      ctx.logger.warn('Failed to clear model tool restriction: %s', error.name)
    })
  })
  const removeStream = ctx.on('llm/stream', (request, next) => {
    if (request.purpose || !request.sessionId) return next()
    const agent = ctx.agents.get(request.sessionId)
    const turn = turns.get(agent)
    const prefs = ctx.get('relinkModelPreferences')
    if (!turn?.requestId || !prefs) return next()
    if (!request.tools?.length) {
      if ('tools' in request || 'toolHistory' in request || 'toolChoice' in request) {
        return ctx.llm.stream(plainRequest(request))
      }
      return next()
    }
    if (turn.triedPlain) return next()
    return attempt(next(), request, turn, agent, prefs)
  })
  return () => {
    removeResult()
    removeStream()
  }

  async function* attempt(source, request, turn, agent, prefs) {
    // Only inspect the start of a response. Once output begins, pass through
    // all remaining deltas and never replay text or a tool invocation.
    const iterator = source[Symbol.asyncIterator]()
    // pi-ai emits usage immediately before an HTTP error, even for an
    // empty response. A usage record is not a partial assistant message.
    let first = await iterator.next()
    while (!first.done && first.value.type === 'usage') {
      let resumed = false
      try {
        yield first.value
        resumed = true
      } finally {
        if (!resumed) await iterator.return?.()
      }
      first = await iterator.next()
    }
    if (first.done) return
    const chunk = first.value
    if (chunk.type !== 'finish' || chunk.reason.kind !== 'error' ||
        request.signal?.aborted || turns.get(agent) !== turn || !canRetryWithoutTools(chunk.reason.failure)) {
      let delegated = false
      try {
        yield chunk
        delegated = true
        yield* { [Symbol.asyncIterator]: () => iterator }
      } finally {
        if (!delegated) await iterator.return?.()
      }
      return
    }
    await iterator.return?.()
    turn.triedPlain = true
    const notify = active => mirrors.toolRetry(request.sessionId, active)
    await notify(true)
    let waiting = true, text = false, action = false
    try {
      for await (const part of ctx.llm.stream(plainRequest(request))) {
        if (waiting && part.type !== 'usage') {
          waiting = false
          await notify(false)
        }
        if (part.type === 'text-delta' && !text) text = !!part.text.trim()
        if (part.type === 'block-end' && part.block.type === 'text') text ||= !!part.block.text.trim()
        if (part.type === 'tool-call-delta' || part.blockType === 'tool-call' || part.block?.type === 'tool-call') action = true
        if (part.type === 'finish' && part.reason.kind === 'stop' && text && !action &&
            !request.signal?.aborted && turns.get(agent) === turn) {
          try {
            if (await prefs.disableTools(request, turn.toolScope)) {
              turn.disabledTools = {requestId:turn.requestId, model:request.model}
            }
          } catch (error) {
            ctx.logger.warn('Failed to save model tool preference: %s', error.name)
          }
        }
        yield part
      }
    } finally {
      if (waiting) await notify(false)
    }
  }
}

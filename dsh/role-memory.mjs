import { join } from 'node:path'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { registerRelinkRpc } from './host-rpc.mjs'
import { includeScopedTool } from './scoped-tool.mjs'
import { summarizeMemory } from './memory-compaction.mjs'
import { expandMemory, MemoryError, openMemory, profile, readPortrait, requireValue, sections } from './memory-store.mjs'

export const memoryRead = 'memory_read'
export const memoryWrite = 'memory_write'
const output = {
  schema: { type: 'object', properties: { result: { type: 'string' } }, required: ['result'] },
  render: (_, value) => [{ type: 'text', text: value.result }],
}

export async function installRoleMemory(ctx, chats, preferences, root = join(resolveDshHome(), 'relink-memory')) {
  const store = await openMemory(root)
  const stopped = new AbortController()
  const manual = new WeakMap()
  const removing = new Set()
  const disposers = []
  const retired = new Set()
  const roleOf = agent => chats.get(agent)?.role?.id
  const enabled = () => ctx.get?.('relinkFeatures')?.memory?.get() !== false
  const activeRole = roleId => !stopped.signal.aborted && !!roleId && !retired.has(roleId)
  // ToolStep checks the same definitions on every model step, including tool continuations.
  // Keep availability independent of the number of memories (memory-test.mjs).
  const available = agent => enabled() && activeRole(roleOf(agent)) && !removing.has(agent.session.id) &&
    preferences.enabledForAgent(agent, 'memory')
  function ensureLive(id, signal) {
    signal?.throwIfAborted()
    stopped.signal.throwIfAborted()
    requireValue(!removing.has(id), '对话正在删除')
  }
  const rpc = (name, fn) => disposers.push(registerRelinkRpc(ctx.connection, 'relinkMemory/' + name, async (args, signal) => {
    try {
      ensureLive(args?.sessionId, signal)
      requireValue(name === 'deleteRole' || !retired.has(args?.roleId), '角色已删除')
      return { ok: true, value: await fn(args ?? {}, signal) }
    } catch (e) {
      if (signal.aborted) throw e
      return { ok: false, error: { code: 'memory/error', message: e instanceof MemoryError ? e.message : '记忆暂时无法读写' } }
    }
  }))
  const settingsView = (roleId, settings, modelSelection) => ({
    ...settings, tools: preferences.forWork(false, roleId, modelSelection ?? ctx.get?.('agentDefaultModel')?.currentSelection()).enabled('memory'),
  })
  rpc('settings', async ({ roleId, modelSelection }) => settingsView(roleId, await store.settings(roleId), modelSelection))
  rpc('configure', async ({ roleId, modelSelection, ...patch }) => settingsView(roleId, await store.configure(roleId, patch), modelSelection))
  rpc('workspace', ({ roleId }) => store.workspace(roleId))
  rpc('archive', ({ roleId, path }) => store.archive(roleId, path))
  rpc('core', async ({ roleId }) => profile(await store.load(roleId)))
  rpc('deleteRole', async ({ roleId }) => {
    requireValue(typeof roleId === 'string')
    retired.add(roleId)
    try { await store.purgeRole(roleId) }
    catch (error) { retired.delete(roleId); throw error }
    return {}
  })
  // Only open the log on an explicit read. Nothing here subscribes to streaming updates.
  async function inspect(id, read) {
    requireValue(typeof id === 'string' && /^[\w.:-]{1,200}$/.test(id) && id !== '.' && id !== '..')
    const observation = await ctx.sessionQuery.observeSession(id)
    try { return read(observation.events) } finally { observation[Symbol.dispose]() }
  }
  const textOf = blocks => blocks.filter(b => b.type === 'text').map(b => b.text).join('').trim()
  const checkpoint = event => event?.type === 'user/message' && event.data.source?.kind === 'compact-checkpoint'
  rpc('summary', async ({ sessionId }) => {
    const session = ctx.sessions.get(sessionId)
    const latest = session
      ? session.surface.nodes.findLast(seq => checkpoint(session.eventAt(seq)))
      : undefined
    const event = session
      ? latest == null ? null : session.eventAt(latest)
      : await inspect(sessionId, events => events.findLast(checkpoint))
    return { text: event ? textOf(event.data.content.slice(1, -1)) : '' }
  })
  rpc('cancel', ({ sessionId, requestId }) => {
    const job = manual.get(ctx.agents.get(sessionId))
    if (job && job.requestId === requestId) job.stop.abort()
    return {}
  })
  rpc('compact', async ({ sessionId, roleId, requestId, latestInput, roleName, userName }, signal) => {
    requireValue(enabled(), '请先在插件中开启角色记忆')
    requireValue(typeof requestId === 'string' && requestId.length > 0)
    const agent = ctx.agents.get(sessionId)
    requireValue(agent, '请先打开对话并聊几句')
    requireValue(!chats.get(agent)?.work, '创造记录不参与聊天记忆整理')
    requireValue(roleId && (!roleOf(agent) || roleOf(agent) === roleId), '对话与角色不匹配')
    if (!chats.has(agent) || latestInput) {
      const session = agent.session
      let last
      for (let seq = session.seq - 1; seq >= 0; seq--) {
        const event = session.eventAt(seq)
        if (event.type === 'user/message' && event.data.source?.kind === 'user') {
          last = event.data.source.rpcId
          break
        }
      }
      requireValue(last && last === latestInput, '对话已变化，请重新打开对话再试')
    }
    const engine = ctx.get('compaction')
    requireValue(engine, '当前服务不支持整理记忆')
    ensureLive(sessionId, signal)
    requireValue(!manual.has(agent) && agent.status !== 'running', '请等当前回复或整理结束')
    const role = typeof roleName === 'string' && typeof userName === 'string' ? { name: roleName, userName } : chats.get(agent)?.role
    const job = { requestId, roleId, role, stop: new AbortController(), organized: false }
    const start = agent.session.seq
    manual.set(agent, job)
    let result
    try {
      result = await engine.compactNow(agent, AbortSignal.any([signal, job.stop.signal, stopped.signal]))
    } catch (error) {
      if (job.stop.signal.aborted) throw new MemoryError('已取消整理')
      if (error.cause instanceof MemoryError) throw error.cause
      if (error instanceof MemoryError) throw error
      // A short chat can contain real memories even when a checkpoint would be longer.
      // Only reuse this request's validated output if the session still has just start/end.
      if (error.code === 'summary' && error.cause?.message?.startsWith('summary is not smaller')) {
        if (!job.saveShort) throw new MemoryError('模型没有提交记忆，请检查整理模型')
        await job.saveShort(() => {
          ensureLive(sessionId, signal)
          job.stop.signal.throwIfAborted()
          requireValue(ctx.agents.get(sessionId) === agent && agent.session.seq === start + 2 &&
            agent.session.eventAt(start)?.type === 'compaction/start' &&
            agent.session.eventAt(start + 1)?.type === 'compaction/end', '对话已变化，请重试')
        })
        return { organized: true, compacted: false, ...job.counts }
      }
      const errors = {
        busy: '请等当前回复或整理结束', changed: '对话已变化，请重试', cancelled: '已取消整理',
        persistence: '整理完成，但未能保存对话', commit: '保存未完成，请刷新后检查记忆',
        summary: '未生成可用的摘要，请多聊几句或检查整理模型',
      }
      throw new MemoryError(errors[error.code] ?? '整理失败，请检查整理模型')
    } finally {
      manual.delete(agent)
    }
    requireValue(result, '还没有足够的聊天记录可以整理')
    return { organized: job.organized, ...job.counts }
  })
  rpc('document', ({ roleId, revision, pages }, signal) =>
    store.document(roleId, revision, pages, () => { signal.throwIfAborted(); requireValue(!retired.has(roleId)) }))
  rpc('section', ({ roleId, revision, section, text, locked, page }, signal) =>
    store.section(roleId, revision, section, text, locked, () => { signal.throwIfAborted(); requireValue(!retired.has(roleId)) }, page))
  rpc('edit', ({ roleId, revision, change }, signal) =>
    store.change(roleId, revision, [change], true, () => { signal.throwIfAborted(); requireValue(!retired.has(roleId)) }))

  function tool(name, description, properties, required, run) {
    disposers.push(includeScopedTool(ctx.tools, {
      name, description, parameters: { type: 'object', properties, required, additionalProperties: false },
      output,
      async execute(args, { agent, signal }) {
        const check = () => {
          requireValue(available(agent), '记忆工具未开启')
          ensureLive(agent.session.id, signal)
        }
        check()
        const result = await run(chats.get(agent).role, args, check)
        check()
        return { result: JSON.stringify(result) }
      },
    }, available))
  }
  tool(memoryRead, '不传参数读取当前角色跨对话共享的长期认知和版本号。回忆过去的日常点滴时按需传 archive，空字符串列年份，YYYY 列月份，YYYY/MM 列日期，YYYY/MM/DD.md 读当天。', {
    archive: { type: 'string', maxLength: 13 },
  }, [], async (role, args) => {
    if ('archive' in args) {
      const page = await store.archive(role.id, args.archive)
      return 'text' in page ? { text: expandMemory(page.text, role) } : page
    }
    const core = await store.load(role.id)
    return { revision: core.revision, ...readPortrait(core, role) }
  })
  tool(memoryWrite, '仅当对方明确要求记住、更正或忘记长期信息时使用。先用 memory_read 阅读原文。关于我写角色的自我认识，关于你写对对方的了解。只修订变化的一段，保留仍成立的内容。不要追加事件、概括动作或推测动机。', {
    revision: { type: 'integer', minimum: 0 },
    section: { type: 'string', enum: sections },
    text: { type: 'string', description: '精简修订后的完整一段，不列条目。' },
    clear: { type: 'boolean', description: '仅明确要求忘记且整段都已失效时传 true，此时 text 传空字符串。' },
  }, ['revision', 'section', 'text'], (role, change, check) => store.revise(role.id, change, check, role))
  disposers.push(ctx.on('compaction/summarize', async (request, next) => {
    if (!enabled()) return next()
    const { agent } = request
    const job = manual.get(agent)
    const chat = chats.get(agent)
    const roleId = job?.roleId ?? roleOf(agent)
    if (!job && (chat?.work || !activeRole(roleId))) return next()
    const settings = store.settings(roleId)
    const state = await settings
    if (!job && !state.enabled) return next()
    const route = state.model ?? agent.model.current() ?? agent.session.requestHeader()?.config
    if (job) requireValue(route, '请先选择整理模型')
    if (!route) return next()
    const target = { provider: route.provider, model: route.model }
    const signal = request.signal ? AbortSignal.any([stopped.signal, request.signal]) : stopped.signal
    const check = () => {
      ensureLive(agent.session.id, signal)
      requireValue(enabled(), '角色记忆已关闭')
      requireValue(!retired.has(roleId) && chats.get(agent) === chat && (!job || manual.get(agent) === job), '对话状态已变化')
      requireValue(settings === store.settings(roleId), '整理设置已变化')
    }
    check()
    const result = await summarizeMemory(ctx, store, { ...request, roleId, role: job?.role ?? chat?.role, signal, manual: !!job }, target, check)
    if (job) {
      job.organized = !!result.withCommit
      job.counts = result.counts
      job.saveShort = result.saveShort
    }
    const { counts, saveShort, ...output } = result
    return output
  }))
  return {
    enabled,
    async prompt(agent) {
      const chat = chats.get(agent)
      const role = chat?.role
      if (!enabled() || chat?.work || !role?.id || retired.has(role.id)) return ''
      const prompt = await store.prompt(role.id, role)
      return enabled() ? prompt : ''
    },
    completion(sessionId, seq) {
      if (!Number.isSafeInteger(seq)) return
      const event = ctx.sessions.get(sessionId)?.eventAt(seq)
      if (event?.type !== 'compaction/summary') return
      const call = event.data.rawOutput?.find(b => b.type === 'tool-call' && b.name === 'submit_compaction')
      if (call) return 'memory'
    },
    async clearSessions(ids) {
      for (const id of ids) removing.add(id)
      try {
        for (const id of ids) await store.clearProgress(id)
      } finally {
        for (const id of ids) removing.delete(id)
      }
    },
    dispose() {
      stopped.abort()
      for (const remove of disposers.reverse()) remove()
    },
  }
}

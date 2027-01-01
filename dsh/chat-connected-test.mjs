import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdir, mkdtemp, rm, writeFile, copyFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { setTimeout as wait } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'
import { LlmAdapter } from '@deepseek-ai/dsh-llm'

export const name = 'relink-chat-fixture'
export const inject = ['llm', 'credentials']

export async function apply(ctx) {
  await ctx.credentials.set('RELINK_PROBE_PRIMARY', 'local-fixture-primary')
  let release
  const finish = createServer((_req, res) => {
    release?.()
    res.writeHead(204).end()
  })
  ctx.effect(async () => {
    finish.listen(0, '127.0.0.1')
    await once(finish, 'listening')
    console.log('FIXTURE_PORT ' + finish.address().port)
    return () => finish.close()
  })
  let calls = 0, attempts = 0
  class Fixture extends LlmAdapter {
    async resolveModel(provider, id) {
      return { provider, id, name: id, context: { contextWindow: 200000 }, defaultMaxTokens: 4096,
        inputModalities: ['text', 'image'], reasoning: { efforts: [{ id: 'high', name: 'High' }] } }
    }
    async listModels(provider) {
      if (provider === 'relink-primary' && !(await ctx.credentials.describe('RELINK_PROBE_PRIMARY')).configured) return []
      return [await this.resolveModel(provider, provider === 'relink-test' ? 'second' : provider.replace('relink-', 'fixture-'))]
    }
    async *stream({ messages, signal, tools }) {
      const input = JSON.stringify(messages.findLast(message => message.source?.kind === 'user'))
      if (input.includes('PLAN_DOCK') && messages.at(-1).role !== 'tool') {
        const calls = [
          ['todo_write', { todos: [{content:'已验证',status:'completed'}, {content:'绘制界面',status:'in_progress'}] }],
          ['create_goal', { objective:'完成预览', max_goal_rounds: 2 }],
        ]
        for (const [index, [name, args]] of calls.entries()) {
          yield { type: 'block-start', index, blockType: 'tool-call' }
          yield { type: 'block-end', index, block: {type:'tool-call', id:'plan-' + index, name, arguments: JSON.stringify(args)} }
        }
        yield { type: 'finish', reason: {kind:'tool-calls'} }
        return
      }
      if (input.includes('PLAN_DOCK')) await wait(1500, null, {signal})
      if (input.includes('TOOL_RETRY')) {
        if (tools?.length) {
          yield {type:'finish',reason:{kind:'error',failure:{code:'BAD_REQUEST',status:400,message:'Bad request'}}}
          return
        }
        await wait(450,null,{signal})
      }
      if (input.includes('FILE_CARD_ACTIONS')) {
        if (messages.at(-1).role !== 'tool') {
          yield {type:'block-start',index:0,blockType:'tool-call'}
          yield {type:'block-end',index:0,block:{type:'tool-call',id:'file-actions',name:'relink_files',
            arguments:JSON.stringify({files:[{name:'笔记.md',content:'# 行程\n\n- 港口'}]})}}
          yield {type:'finish',reason:{kind:'tool-calls'}}
          return
        }
        const text = '保留前文'
        yield {type:'block-start',index:0,blockType:'text'}
        yield {type:'text-delta',index:0,text}
        yield {type:'block-end',index:0,block:{type:'text',text}}
        yield {type:'finish',reason:{kind:'stop'}}
        return
      }
      if (input.includes('QUICK_CARD_ACTIONS')) {
        if (messages.at(-1).role !== 'tool') {
          yield { type: 'block-start', index: 0, blockType: 'tool-call' }
          yield { type: 'block-end', index: 0, block: { type: 'tool-call', id:'quick-actions', name:'relink_choices',
            arguments:JSON.stringify({kind:'reply',title:'去哪里？',options:['海边','公园']}) } }
          yield { type: 'finish', reason: { kind:'tool-calls' } }
          return
        }
        const marker = JSON.stringify(messages.at(-1)).match(/【富消息:[\w-]{12}】/u)?.[0]
        if (!marker) throw Error('Missing quick reply marker')
        const text = '保留前文\n\n' + marker
        yield { type:'block-start', index:0, blockType:'text' }
        yield { type:'text-delta', index:0, text }
        yield { type:'block-end', index:0, block:{type:'text',text} }
        yield { type:'finish', reason:{kind:'stop'} }
        return
      }
      if (input.includes('STOP_BEFORE_TEXT')) {
        yield { type: 'block-start', index: 0, blockType: 'reasoning' }
        yield { type: 'reasoning-delta', index: 0, text: '还在思考' }
        await wait(15000, null, { signal })
        return
      }
      const instant = input.includes('STREAM_INSTANT')
      const hold = input.includes('START_REPLY') || input.includes('第二句')
      const first = input.includes('FIRST')
      const step = first && messages.at(-1).role !== 'tool'
      if (first && !step) await wait(1500, null, { signal })
      const parts = input.includes('补充丙') && /补充甲.*补充乙.*补充丙/.test(JSON.stringify(messages))
        ? ['插话已收到'] : step ? (hold ? ['阶段', '回复'] : ['阶段回复']) : first ? ['第一条\n\n嗯\n\n第二条稍微长一点']
        : input.includes('STICKER_ONLY') ? ['【表情包:1】']
        : input.includes('reply alpha') ? ['[[反应:😺]] 原来的回复']
        : input.includes('CHECK_EDIT') ? [JSON.stringify(messages).includes('[[反应:😺]]新版内容') ? 'EDIT_VISIBLE' : 'EDIT_MISSING']
        : input.includes('CHECK_DELETE') ? [JSON.stringify(messages).includes('新版内容') ? 'DELETE_MISSING' : 'DELETE_VISIBLE']
        : input.includes('原始输入') ? [++attempts === 1 ? '通知回归：第一条较长的原始回复' : '通知回归：重试']
        : input.includes('编辑后的输入') ? ['通知回归：编辑']
        : input.includes('THIRD') ? ['收到']
        : input.includes('TOOL_RETRY') ? ['重试成功']
        : input.includes('NO_TOOLS') ? ['收到\n待会儿见']
        : input.includes('EMPTY_REPLY') ? []
        : instant || input.includes('START_REPLY') ? ['先发\n\n还在写', '\n普通换行']
        : /第一句|第二句/.test(input) ? ['Relink synthetic', ' streaming', ' reply.']
        : ['isolated reply ' + (++calls)]
      if (!parts.length) {
        yield { type: 'finish', reason: { kind: 'stop' } }
        return
      }
      if (step) {
        yield { type:'block-start', index:0, blockType:'reasoning' }
        yield { type:'reasoning-delta', index:0, text:'思考中' }
        yield { type:'block-end', index:0, block:{type:'reasoning',text:'思考中'} }
      }
      const blockIndex = step ? 1 : 0
      yield { type: 'block-start', index: blockIndex, blockType: 'text' }
      for (const [index, text] of parts.entries()) {
        if (index === 1 && (instant || hold)) {
          const gate = new Promise(resolve => { release = resolve })
          const timeout = AbortSignal.any([signal, AbortSignal.timeout(20000)])
          try { await Promise.race([gate, once(timeout, 'abort')]) }
          finally { release = undefined }
          timeout.throwIfAborted()
        } else if (index > 0) await wait(350, null, { signal })
        yield { type: 'text-delta', index: blockIndex, text }
      }
      yield { type: 'block-end', index: blockIndex, block: { type: 'text', text: parts.join('') } }
      if (step) {
        yield { type: 'block-start', index: 2, blockType: 'tool-call' }
        yield { type: 'block-end', index: 2, block: { type: 'tool-call', id:'read-profile', name:'memory_read', arguments:'{}' } }
      }
      yield { type: 'finish', reason: { kind: step ? 'tool-calls' : 'stop' } }
    }
  }
  ctx.llm.registerAdapter(['relink-primary', 'relink-backup', 'relink-test'], new Fixture())
}

if (import.meta.main) {
  const home = await mkdtemp(join(tmpdir(), 'relink-flutter-chat-'))
  const root = join(home,'relink-media-chat')
  await mkdir(root,{recursive:true})
  const media = ext => join(root,'a'.repeat(32)+'.'+ext)
  for (const ext of ['wav','mp4']) {
    await copyFile(new URL('../test/fixtures/space/sample.'+ext,import.meta.url),media(ext))
  }
  await writeFile(media('png'), Buffer.from('iVBORw0KGgoAAAANSUhEUgAAABgAAAAUCAIAAAAY12rUAAAAKElEQVR4nGNUXfuSgRqAiSqmMIwaRAwYDWzCYDSMCIPRMCIMBl8YAQBSnAHjZZ476wAAAABJRU5ErkJggg==','base64'))
  const profile = join(home, 'profiles', 'relink')
  await mkdir(profile, { recursive: true })
  await writeFile(join(profile, 'cordis.patch.yml'), [
    '- id: agent-default-model',
    '  config: { provider: relink-primary, model: fixture-primary }',
    '- insert:',
    '    - id: chat-fixture',
    '      name: ' + JSON.stringify(import.meta.url), '',
  ].join('\n'))
  const host = spawn(process.execPath, [fileURLToPath(new URL('./local-host.mjs', import.meta.url))], {
    cwd: home, windowsHide: true, stdio: ['pipe', 'pipe', 'inherit'],
    env: { ...process.env, DSH_HOME: home, RELINK_MEDIA_ROOT:join(home,'relink-media'), HOME: home, USERPROFILE: home, CLAUDE_CONFIG_DIR: home, CODEX_HOME: home },
  })
  const closed = once(host, 'close')
  try {
    const lines = createInterface({ input: host.stdout })
    const work = []
    const responders = []
    const replies = []
    lines.on('line', line => {
      if (line.startsWith('RELINK_DSH_REPLY ')) replies.push(JSON.parse(line.slice('RELINK_DSH_REPLY '.length)))
      if (line.startsWith('RELINK_DSH_WORK ')) {
        const role = JSON.parse(line.slice('RELINK_DSH_WORK '.length))
        if (role?.id && role.name) responders.push(role.id)
        if (work.at(-1) !== Boolean(role)) work.push(Boolean(role))
      }
    })
    const ready = new Promise((resolve, reject) => {
      let url, port
      lines.on('line', line => {
        if (line.startsWith('FIXTURE_PORT ')) port = Number(line.slice(13))
        if (line.startsWith('RELINK_DSH_INVITE ')) url = line.slice(18)
        if (url && port) resolve({ url, port })
      })
      lines.once('close', () => reject(Error('Host stopped')))
    })
    host.stdin.write('invite\n')
    const { url, port } = await Promise.race([ready, wait(30000, null, { ref: false }).then(() => { throw Error('Host timeout') })])
    const args = ['test', '--no-pub', '--reporter', 'expanded', 'test/dsh_connected_test.dart']
    const win = process.platform === 'win32'
    const test = spawn(win ? 'cmd.exe' : 'flutter', win ? ['/d', '/c', 'flutter', ...args] : args, {
      cwd: new URL('../', import.meta.url), windowsHide: true, stdio: 'inherit',
      env: { ...process.env, RELINK_TEST_DSH_LINK: url, RELINK_TEST_DSH_ACTIONS_LINK: url,
        RELINK_TEST_DSH_MODEL_SWITCH_LINK: url, RELINK_TEST_DSH_COMPANION_LINK: url,
        RELINK_TEST_DSH_FIXTURE: 'connected', RELINK_TEST_COMPANION_RECOVERY: '1',
        RELINK_TEST_DSH_MODEL_LINK: url, RELINK_TEST_DSH_INSTANT_LINK: url,
        RELINK_TEST_DSH_INSTANT_FINISH: 'http://127.0.0.1:' + port },
    })
    process.exitCode = (await once(test, 'close'))[0] ?? 1
    if (!process.exitCode) {
      if (!replies.some(r => r.id && r.name === '测试角色' && r.text)) throw Error('Missing Android reply identity')
      if (replies.some(r => /阶段回复|思考中|[\r\n]/.test(r.text))) throw Error('Unexpected Android reply preview')
      const retries = replies.filter(r => r.text.startsWith('通知回归：'))
      if (retries.map(r => r.text).join('|') !== '通知回归：第一条较长的原始回复|通知回归：重试|通知回归：重试|通知回归：编辑' ||
          !retries[0].id || retries.some(r => r.id !== retries[0].id)) {
        throw Error('Missing or duplicated Android retry notification: ' + JSON.stringify(retries))
      }
      console.log('Android reply completions:', replies.length, 'with role:', replies.filter(r => r.id && r.name).length)
      if (replies.some(r => !responders.includes(r.id))) throw Error('Missing Android responder')
      console.log('Android named responders:', responders.length)
      if (!work.length || work.length % 2 || work.some((busy, i) => busy !== (i % 2 === 0))) {
        throw Error('Unbalanced Android work events: ' + work.join(','))
      }
      console.log('Android work: ' + work.length / 2 + ' balanced foreground intervals')
    }
  } finally {
    host.stdin.end()
    await closed
    await rm(home, { recursive: true, force: true, maxRetries: 3 })
  }
}

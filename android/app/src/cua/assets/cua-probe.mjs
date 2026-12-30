import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { setTimeout as wait } from 'node:timers/promises'

const host = pathToFileURL(process.argv[2])
const launchOnly = process.argv[4]
const name = launchOnly || 'app.rp.preview.flutterdev'
process.env.RELINK_CUA_SOCKET = process.argv[3]
const catalog = JSON.stringify({ [name]: name })
process.env.RELINK_CUA_CATALOG = catalog
const { ctx, shutdown } = await import(host)
try {
  const invitations = []
  ctx.emit('webserver/entry-url', new URL('/connect', ctx.webServer.getOrigin()).href, invitations)
  const url = invitations[0].url
  const auth = await fetch(url, { redirect: 'manual' })
  const cookie = auth.headers.getSetCookie().map(s => s.split(';')[0]).join('; ')
  async function rpc(method, args) {
    const response = await fetch(new URL('/api/' + method, url), {
      method: 'POST', headers: { cookie, 'content-type': 'application/json' },
      body: JSON.stringify({ type: 'client-request', method, rpcId: randomUUID(), payload: { args } }),
      signal: AbortSignal.timeout(8000),
    })
    const { result } = await response.json()
    assert.ok(result.ok, result.error?.message)
    return result.value
  }
  const toggle = (enabled, roleId) => rpc(enabled === undefined ? 'relinkCua/settings' : 'relinkCua/configure', { enabled, roleId })
  await toggle(false)
  async function openRole(id) {
    const { sessionId } = await rpc('session/create', { request: { cwd: process.cwd() } })
    const role = { id, name: id, description: '' }
    await rpc('relinkChat/send', { sessionId, role, text: 'test', requestId: randomUUID() })
    const agent = ctx.agents.get(sessionId)
    assert.ok(agent)
    return agent
  }
  const agent = await openRole('probe')
  const other = await openRole('other')
  const count = () => ctx.tools.getAll(agent).filter(t => t.name === 'cua_run_code').length
  assert.equal(count(), 0)
  process.emit('relink-phone', '', '')
  assert.equal((await toggle(true)).connected, false)
  process.emit('relink-phone', process.argv[3], catalog)
  assert.equal((await toggle(true)).connected, true)
  assert.equal(count(), 0)
  assert.equal((await toggle(true, 'other')).allowed, true)
  assert.equal(count(), 0)
  assert.equal((await toggle(true, 'probe')).allowed, true)
  for (let i = 0; !count() && i < 100; i++) await wait(40)
  assert.equal(count(), 1, 'official CUA program registration')
  const tool = () => ctx.tools.getAll(agent).find(t => t.name === 'cua_run_code')
  const first = tool()
  assert.match(first.description, /Android/)
  assert.match(first.description, /优先按控件编号点击.*缺少控件时直接看图/)
  assert.doesNotMatch(first.description, /desktop/i)
  for (let i = 0; i < 3; i++) {
    process.emit('relink-phone', process.argv[3], catalog)
    assert.equal((await toggle(true)).enabled, true)
    assert.equal(tool(), first)
  }
  const guidance = async () => (await ctx.systemPrompt.assemble({ agent, scope: agent, session: agent.session }))
    .sections.filter(s => s.name === 'computer-use:dsh-cua')
  assert.equal((await toggle(false, 'probe')).allowed, false)
  assert.equal(count(), 0)
  assert.equal((await guidance()).length, 0)
  assert.equal((await toggle(undefined, 'other')).allowed, true)
  assert.equal(ctx.tools.get('cua_run_code', agent), undefined)
  assert.ok(ctx.tools.get('cua_run_code', other))
  await toggle(true, 'probe')
  assert.equal(tool(), first)
  for (let i = 0; i < 100; i++) assert.equal(ctx.tools.get('cua_run_code', agent), first)
  const sections = await guidance()
  assert.equal(sections.length, 1, 'CUA instructions in ordinary chat')
  const { companionSections } = await import(new URL('./index.js', host))
  const companion = inputs => companionSections([{ name: 'unrelated' }, ...inputs],
    { name: 'test', description: '', voiceGuide: 'voice' }, 'stickers', 'cards')
  const assembled = companion(sections)
  assert.deepEqual(assembled.map(s => s.name), ['relink:companion-role', 'relink:companion-reply',
    'relink:voice-output', 'relink:stickers', 'relink:rich-messages', 'computer-use:dsh-cua'])
  assert.equal(assembled.at(-1), sections[0])
  assert.match(JSON.stringify(assembled), /无需遍历/)
  assert.match(JSON.stringify(assembled), /单按触发键/)
  assert.match(JSON.stringify(assembled), /不等于已选中/)
  assert.match(JSON.stringify(assembled), /getAccessibilityTree/)
  assert.match(JSON.stringify(assembled), /优先用控件.*getAccessibilityTree.*须带引号/)
  assert.match(JSON.stringify(sections), /空树.*getScreenshot.*点目标中心/)
  assert.match(JSON.stringify(sections), /勿在附近反复试点.*不确定时勿重发/)
  assert.match(JSON.stringify(sections), /分身由客户端处理，等待 getApp 返回，不重复启动/)
  assert.match(JSON.stringify(sections), /只要求打开应用.*isOnScreen 后直接结束/)
  assert.match(JSON.stringify(sections), /DISPLAY_EXIT.*cua.getApp.*自动恢复虚拟屏/)
  assert.match(JSON.stringify(sections), /相同失败再次出现.*停止并说明情况/)
  assert.match(JSON.stringify(sections), /getScreenshot/)
  assert.match(JSON.stringify(sections), /输入文字无需读控件树/)
  assert.match(JSON.stringify(sections), /pressKey/)
  assert.match(JSON.stringify(sections), /typeText/)
  assert.doesNotMatch(JSON.stringify(sections), /listActions|performAction|mouseMove|desktop/i)
  if (process.env.RELINK_TEST_ROLES_ONLY === '1') {
    await toggle(false)
    assert.equal(count(), 0)
    assert.equal(ctx.tools.get('cua_run_code', other), undefined)
    console.log('RELINK_CUA_ROLES_OK')
  } else await checkDriver()
  async function checkDriver() {
    async function run(code, expected) {
      const reply = await ctx.tools.execute({
        agent, signal: AbortSignal.timeout(16000),
        calls: [{ type: 'tool-call', id: randomUUID(), name: 'cua_run_code',
          arguments: JSON.stringify({ description: '验证独立虚拟屏', code }) }],
      })
      const output = JSON.stringify(reply.results)
      if (reply.results[0]?.result?.isError || !output.includes(expected)) throw new Error('Expected ' + expected + ': ' + output.slice(0, 1500))
    }
    if (launchOnly) {
      await run(`
        const apps = await cua.findApps(${JSON.stringify(name)})
        if (apps.length !== 1) throw Error('unexpected target')
        const target = await cua.getApp(apps[0].id)
        if (!(await target.getWindows()).some(w => w.appName === apps[0].displayName && w.isOnScreen)) throw Error('missing window')
        inspect('LAUNCHED')
      `, 'LAUNCHED')
      await wait(3500)
      await run("if (!(await target.getWindows()).length) throw Error('window gone'); inspect('STILL_OPEN')", 'STILL_OPEN')
    } else {
      await checkFixture()
    }
    async function checkFixture() {
      const simulatedChooser = process.env.RELINK_TEST_CHOOSER === '1'
      const opening = run(`
        const apps = await cua.findApps(${JSON.stringify(name)})
        if (apps.length !== 1 || apps[0].id !== '${name}') throw Error('unexpected target')
        const page = await cua.getApp(apps[0].id)
        if (Object.keys(page).includes('launch') || page.performAction || page.listActions || page.paste) throw Error('unavailable app methods')
        inspect('SELECTED')
      `, 'SELECTED')
      if (simulatedChooser) {
        const sessionId = agent.session.id
        const read = () => rpc('relinkChat/read', { sessionId, waitForChange: false })
        async function nextChoice() {
          for (let i = 0; i < 80; i++) {
            await wait(60)
            const choice = (await read()).review
            if (choice) return choice
          }
          assert.fail('missing app choice')
        }
        const choice = await nextChoice()
        assert.equal(choice?.kind, 'phoneChoice')
        assert.deepEqual(choice.options, [name, name + ' 分身'])
        const answer = { sessionId, id: choice.id, choice: choice.options[1] }
        await assert.rejects(rpc('relinkChat/review', { sessionId, id: choice.id, allow: true }))
        await rpc('relinkChat/review', answer)
        await assert.rejects(rpc('relinkChat/review', answer))
        if (process.env.RELINK_TEST_MANUAL_CHOICE === '1') {
          const manual = await nextChoice()
          assert.notEqual(manual.id, choice.id)
          assert.deepEqual(manual.options, ['已选好，继续'])
          await assert.rejects(rpc('relinkChat/review', answer))
          await rpc('relinkChat/review', { sessionId, id: manual.id, choice: manual.options[0] })
        }
        assert.equal((await read()).review, null)
      }
      await opening
      if (simulatedChooser || process.env.RELINK_TEST_SCREENSHOT === '1') {
        Object.defineProperties(agent.options, {
          provider: { value: 'offline', configurable: true },
          model: { value: 'test', configurable: true },
        })
        const llm = ctx.get('llm')
        llm.resolveModelInfo = async () => ({ inputModalities: ['text'] })
        await run(`
          const windows = await page.getWindows()
          const selectedWindow = await page.getWindow(windows[0].windowId)
          if (Object.getPrototypeOf(selectedWindow) !== null || selectedWindow.mouseMove || selectedWindow.toggleMouse ||
              selectedWindow.getActionSchema || selectedWindow.show || !Object.isFrozen(selectedWindow) ||
              !selectedWindow.drag || !selectedWindow.scroll || !selectedWindow.click) throw Error('unexpected window methods')
          inspect(windows[0].title)
        `, name)
        await assert.rejects(run('inspect(await selectedWindow.getScreenshot())', 'image'), /MODEL_DOES_NOT_SUPPORT_IMAGES/)
        llm.resolveModelInfo = async () => ({ inputModalities: ['text', 'image'] })
        if (simulatedChooser) await run(`
          const unavailable = await selectedWindow.getAccessibilityTree()
          if (!unavailable.includes('getScreenshot')) throw Error('expected unavailable controls')
          inspect('TREE_EMPTY')
        `, 'TREE_EMPTY')
        llm.imageRequestTarget = (_provider, _model, { width, height }) =>
          ({ width, height, maxImageBytes: 4000000, imageTargetBytes: 4000000 })
        await run(`
          const frame = await selectedWindow.getScreenshot()
          if (!frame.attachmentId || frame.width !== windows[0].bounds.width || frame.height !== windows[0].bounds.height) throw Error('missing image')
          inspect(frame)
          inspect("IMAGE_OK")
        `, 'IMAGE_OK')
      }
      await run(`
        const tree = await page.getAccessibilityTree()
        inspect(tree)
      `, 'READY_ZERO')
      await run(`
        const element = (text, hint) => text.split('\\n').find(line => line.includes(hint)).match(/\\[([^\\]]+)\\]/)[1]
        const field = element(tree, '[edit]')
        if (!(await page.invoke(field)).dispatched) throw Error('focus failed')
        inspect('CLICK_OK')
      `, 'CLICK_OK')
      await wait(180)
      await run(`
        const ready = await page.getAccessibilityTree()
        if (!ready.includes('[edit] [focused]')) throw Error('editor did not get focus')
        if (!(await selectedWindow.pressKey('@')).dispatched) throw Error('key failed')
        inspect('KEY_OK')
      `, 'KEY_OK')
      await wait(180)
      await run(`
        const keysWindow = selectedWindow
        const afterAt = await keysWindow.getAccessibilityTree()
        if (!afterAt.includes('AT_KEY_PAIR') || !afterAt.includes('EditText @')) throw Error('missing @ key or text')
        if (afterAt.includes('MOCK_PICKER') && keysWindow.windowId !== windows[0].windowId) throw Error('display changed')
        if (!(await keysWindow.typeText(' 中文 原文和空格 aB2 someone@example.org 🌊 123456')).dispatched) throw Error('typing failed')
        inspect('TYPED_OK')
      `, 'TYPED_OK')
      await wait(180)
      await run(`
        const typed = await page.getAccessibilityTree()
        if (!typed.includes('EditText @ 中文 原文和空格 aB2 someone@example.org 🌊 123456')) throw Error('missing inserted text')
        if (!(await page.setValue(element(typed, '[edit]'), '鲸鱼42')).dispatched) throw Error('edit failed')
        inspect("EDIT_OK")
      `, 'EDIT_OK')
      await wait(180)
      await run(`
        const filled = await selectedWindow.getAccessibilityTree()
        if (!filled.includes('鲸鱼42')) throw Error('missing text')
        const ref = element(filled, '[click] Button Advance')
        if (!(await selectedWindow.click(ref)).dispatched) throw Error('button click failed')
        inspect("SENT_OK")
      `, 'SENT_OK')
      await wait(280)
      await run('inspect(await page.getAccessibilityTree())', 'REACHED_ONE')
      if (simulatedChooser) {
        await run(`
          await keysWindow.drag([500,300],[500,800],{normalized:true})
          await keysWindow.scroll({x:500,y:500,deltaLinesX:0,deltaLinesY:6,normalized:true})
          await keysWindow.click([500,500],{normalized:true})
          const memberTree = await keysWindow.getAccessibilityTree()
          const avatar = element(memberTree,'TestMember')
          await keysWindow.click(avatar,{holdMs:800})
          await keysWindow.pressKey('Back')
          inspect('TOUCH_OK')
        `, 'TOUCH_OK')
        await run("try { await keysWindow.listActions('e1') } catch {} inspect('FIRST_PROBE')", 'FIRST_PROBE')
        await run("try { await keysWindow.performAction('e1','longClick') } catch {} inspect('SECOND_PROBE')", 'SECOND_PROBE')
        await run(`
          for (let i = 0; i < 100; i++) await keysWindow.getAccessibilityTree()
          inspect('STILL_AVAILABLE')
        `, 'STILL_AVAILABLE')
        assert.equal(count(), 1)
      }
    }
    assert.equal((await toggle(false)).connected, false)
    assert.equal(count(), 0)
    const disabled = await guidance()
    assert.equal(disabled.length, 0)
    assert.equal(companion(disabled).length, 5)
    assert.equal((await toggle()).enabled, false)
    await assert.rejects(run('inspect(await page.getAccessibilityTree())', 'REACHED_ONE'), /UNKNOWN_TOOL|Unknown tool|not available|not found/i)
    assert.equal((await toggle(true)).connected, true)
    for (let i = 0; !count() && i < 100; i++) await wait(40)
    assert.equal(count(), 1)
    assert.notEqual(tool(), first)
    await run('inspect(typeof page === "undefined" ? "RESET_OK" : "LEAK")', 'RESET_OK')
    process.emit('relink-phone', '', '')
    assert.equal((await toggle()).connected, false)
    assert.equal(count(), 0)
    await toggle(false)
    assert.equal(count(), 0)
    console.log('RELINK_CUA_OK')
  }
} catch (error) {
  console.error('RELINK_CUA_FAILED', error)
  process.exitCode = 1
} finally {
  await shutdown.shutdown(process.exitCode || 0)
  process.stdin.destroy()
}

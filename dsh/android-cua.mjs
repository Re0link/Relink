import { createConnection } from 'node:net'
import { CuaConfig, installCua } from '@deepseek-ai/dsh-cua'
import ComputerUseRegistry from '@deepseek-ai/dsh-computer-use'

const surface = ['getAccessibilityTree', 'invoke', 'setValue', 'pressKey', 'typeText']
const programMethods = {
  cua: ['getCapabilities', 'listApps', 'findApps', 'getState', 'getApp'],
  app: ['getWindows', 'getWindow', ...surface],
  window: ['windowId', 'getScreenshot', ...surface, 'click', 'drag', 'scroll'],
}
const methods = ['getCapabilities', 'listApps', 'findApps', 'getApp', 'listWindows', 'getState', 'screenshot',
  'invoke', 'setValue', 'pressKey', 'typeText', 'click', 'drag', 'scroll']
const allowed = new Set(methods)
const guidance = [
  '仅操作 Android 虚拟屏。使用 cua_run_code、顶层 await 和 inspect()，可跨调用保留对象。禁止使用主屏、系统输入或 shell。只用下列方法，不枚举对象、不读源码、不试探接口。',
  'const app = await cua.getApp("应用名")，必要时先用 cua.findApps(query) 查名称。cua.getCapabilities() 查看能力，cua.listApps() 和 cua.getState() 只列当前可见应用。',
  'const windows = await app.getWindows()，核对目标后 const win = await app.getWindow(windows[0].windowId)。如果只要求打开应用，确认该应用窗口 isOnScreen 后直接结束，无需读控件或截图。分身由客户端处理，等待 getApp 返回，不重复启动。',
  '点明确的按钮优先用控件。复用当前控件树，需要时用 inspect(await win.getAccessibilityTree())。例如当前唯一匹配项为 [e12] [click] Button 发送，用 await win.click("e12")，编号取自当前页面，须带引号，操作后失效。invoke(id) 也可点击。只输出必要信息。',
  '空树、读取失败或找不到目标时，直接用 inspect(await win.getScreenshot())，按截图像素 win.click([x,y]) 点目标中心。点击坐标、滑动、滚动、按键和输入文字无需读控件树。点击无变化先核对结果，检查可用控件或重新定位，勿在附近反复试点或改用长按、回车碰运气。',
  '确认输入框和光标后 typeText(text) 一次输入原文，支持中文、英文和表情。setValue(id,text) 替换整框。输入后可用一次新树核对内容并定位按钮，已知无控件就直接看图。发送前核对对象和内容，发送后核对结果，不确定时勿重发。pressKey(key) 支持单个可打印 ASCII 键、Space、Backspace、ArrowLeft、ArrowRight。win.pressKey("Back") 返回上一页。',
  '仅 win 支持触摸。需要长按时优先用 [long] 控件 win.click(id,{holdMs:800})，随后等界面变化并读树确认。加 normalized:true 使用窗口千分比，免截图。win.drag([500,300],[500,800],{normalized:true}) 向下划查看更早消息。win.scroll({x:500,y:500,deltaLinesX:0,deltaLinesY:6,normalized:true}) 正数查看上方或左侧，范围 ±10。',
  '按用户目标决定何时结束浏览。让你任选或按偏好挑选时，从看过的内容中选出合适项就地操作，无需遍历或追求全局最佳。查找指定项时，每次翻页后检查新内容，看到目标就定位它，避免连续盲翻。页面不变或回到看过的位置时先检查方向和区域。',
  '要触发候选菜单，单按触发键如 win.pressKey("@") 或 win.pressKey("/")，再读新树或截图。菜单出现后选对应项并核实，未出现先检查焦点和界面，写出同名文字不等于已选中。typeText 单个 ASCII 标点也按一次键，整段正文按原文插入。TEXT_UNCONFIRMED 时先读当前值，不重复输入。',
  '切页后沿用 win。STALE_SNAPSHOT 时重新观察，不重放动作。读取控件失败可看一次截图。遇到 DISPLAY_EXIT 或 DISPLAY_CLOSED 时，用 cua.getApp 重新打开目标一次并查看新画面，系统自动恢复虚拟屏，无需用户重启。不得重放之前的点击、输入或发送。相同失败再次出现或投递不确定时停止并说明情况。',
].join('\n')

function connect(path) {
  const socket = createConnection({ path })
  const done = new Promise(resolve => socket.once('close', resolve))
  return {
    stdin: socket, stdout: socket, done,
    close: () => socket.destroy(), waitForClose: () => done,
  }
}

export function androidProvider(path, config, available, askChoice) {
  if (!path) throw new Error('Android CUA requires a live display channel')
  const options = CuaConfig({ ...config, blockSystemInput: true, maxClickHoldMs: 1500, maxElements: 256, maxDepth: 24 })
  return {
    name: 'relink-android-cua',
    apply(ctx) {
      ctx.plugin(ComputerUseRegistry)
      ctx.inject(['computerUse', 'tools', 'agents', 'systemPrompt', 'workingDirectory'], host => {
        // This virtual display's app catalog never changes the desktop permission store.
        installCua(host.isolate('profileContext'), options, {
          programMethods,
          available,
          async resolveChoice(agent, result, signal, resolve) {
            // Wait outside the native request. The same getApp resumes with its original handle.
            let choiceId = result.choice.id
            while (true) {
              signal.throwIfAborted()
              if (!available(agent)) throw Error('当前角色未获准操控手机')
              const choice = await askChoice(agent.session.id, result.name, choiceId !== result.choice.id, signal)
              signal.throwIfAborted()
              if (!choice || !available(agent)) throw Error('应用选择已取消')
              const reply = await resolve(choiceId, choice)
              if (!reply.manual) return reply
              choiceId = reply.choiceId
            }
          },
          async runOperation(agent, request, run) {
            if (!available(agent)) throw Error('当前角色未获准操控手机')
            if (!allowed.has(request.method)) throw Error('此操作在 Android 上不可用，请使用已列出的方法。')
            return run()
          },
          programDescription: '仅在 Android 虚拟屏使用 TypeScript、cua 和 inspect()。按钮优先按控件编号点击，缺少控件时直接看图点中心。遵守手机操作说明。',
          helperPath: path,
          createChannel: () => connect(path),
          capabilities: {
            platform: 'android', appLevelAccessibility: true, systemInput: false,
            methods, keyboard: ['app', 'window'], browser: false, coordinateSpace: 'screenshot-pixels',
          },
          getGuidance: () => guidance,
          permissionParameters() { throw new Error('Android display access is granted by the native host') },
        })
      })
    },
  }
}

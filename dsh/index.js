import { installCreatorChoices } from './creator-choices.mjs'
import { CONNECTOR_BUNDLES } from '@deepseek-ai/dsh-official-bundles'
import { registerRelinkRpc } from './host-rpc.mjs'
import { installFileDelivery, readDelivery } from './file-delivery.mjs'
import { installToolCatalog, createToolPreferences, toolboxGuide } from './tool-catalog.mjs'
import { installMediaProfiles } from './image-profiles.mjs'
import { installMediaServices } from './media-services.mjs'
import { installVoiceOutput, synthesizeVoice, voiceProfile, voiceOutputGuide } from './voice-output.mjs'
import { portraitGuide } from './portrait-reactions.mjs'
import { installStickers } from './stickers.mjs'
import { installRichMessages } from './rich-messages.mjs'
import { installPortraitTools } from './portrait-tools.mjs'
import { installCreatorTools } from './creator-tools.mjs'
import { installCoDraw } from './co-draw.mjs'
import { installRoleMemory } from './role-memory.mjs'
import { installToolRetry } from './tool-retry.mjs'

export const name = 'relink-ui'
export const inject = ['connection']

const companionPrompt = `你正在和对方私聊。用当前角色的口吻回复。

直接输出聊天正文。想另发一条消息时，空一行。一条说得完，就发一条。`

const phoneSections = sections => sections.filter(section => section.name === 'computer-use:dsh-cua')

// Pre-step prompt assembly reuses the tool hints until these settings change.
function toolHints(profile, work) {
  return toolboxGuide(profile, work) + (profile.enabled('forms') ? '制作动态形象' + (profile.enabled('skills') ? '先读 relink-portrait（如可用），' : '时') +
      '用 relink_choices 发 kind=form、prompt=true 的提示词卡。收到填写结果就按需求继续，不重复发卡。' : '') +
    (profile.enabled('skills') ? '现有工具或参数无法满足需求，或要开发安装插件时，用 skill 读 relink-development。开发或安装插件还需读 dsh-doc。' : '') +
    (work ? '仅开发新接口时查厂商官方 API 和 SDK，按需用脚本或插件补齐，回到对话交付。' : '') +
    (profile.enabled('inspect') ? '用 cordis_inspect 核对插件接口。' : '') +
    (profile.enabled('plugins') ? '安装插件走 plugin_manager。' : '') +
    (profile.enabled('portrait') ? '管理自己或其他角色的头像、封面和动态形象直接用 relink_portrait。' : '') +
    (profile.enabled('creator') ? '修改人设、互动卡片、空间、字体或聊天外观先用 relink_list_toolsets、relink_describe_toolset，再用 relink_call_capability。换字体先用 font.list，优先选已有或可下载字体，也可用 font.import 导入当前工作区的字体。只换界面且聊天跟随界面时，将 chat 设为原界面字体以保留聊天外观。' : '') +
    (profile.enabled('connector') ? '接入 MCP 用 relink_open_connector。' : '') +
    (profile.enabled('space') ? '仅在用户要求创建、发布或更新空间时，用 relink_publish_space 提交完整独立网页，内联样式与脚本。创建新空间时图标也是作品的一部分。为它画一个符合主题与配色的原创 SVG 图标，连同名称和网页通过 relink_publish_space 的 icon 参数一并提交。发布成功后聊天会自动展示可打开的空间预览。只用一句简短自然的话邀请对方打开，省略功能清单、操作教程、路径和入库过程。普通文件不会自动发布。空间是全屏网页。创作空间前用 skill 读 relink-development 的空间网页接口。自绘聊天、角色管理和附件收发使用 space.roles、space.chats、space.chat、space.media，必须处理授权拒绝和预览，勿自行请求服务地址。const {preview, canOpenSidebar} = await space.ready 后可用 await space.load() 和 await space.save(value) 读写存档。默认左上角有一个导航按钮，留出安全区。需要自绘时先渲染可见按钮并绑定 onclick = () => canOpenSidebar ? space.openSidebar() : space.back()，再调用 await space.setNavigation("custom") 隐藏默认按钮，传 "default" 可恢复。space.back() 或 space.exit() 退出空间。预览不执行导航。用 var(--safe-area-inset-top, 0px) 避开状态栏。' : '')
}

function userProfileSection(role) {
  const data = {}
  for (const [key, label] of [['userName', '名字'], ['userGender', '性别'], ['userPersona', '个人设定']]) {
    const value = role?.[key]
    const text = typeof value === 'string' ? value.trim() : ''
    if (text) data[label] = text
  }
  return {
    name: 'relink:user-profile', order: 5, interpolate: false,
    replacement: '之前的用户资料已失效。只使用下方最新资料里仍有的字段，清空后不再沿用。',
    // DSH retains omitted sections. An empty section withdraws a cleared profile.
    text: Object.keys(data).length
      ? '以下是与你对话的用户填写的个人资料，仅描述对方。与旧记忆冲突时以本次资料为准。\n' + JSON.stringify(data)
      : '',
  }
}

export function companionSections(sections, role, stickerGuide, richGuide) {
  return [
    { name: 'relink:companion-role', order: 0, text: [role.name, role.description].filter(Boolean).join('\n'), interpolate: false },
    { name: 'relink:companion-reply', order: 1, text: companionPrompt, interpolate: false },
    ...(role.voiceGuide ? [{ name: 'relink:voice-output', order: 2, text: role.voiceGuide, interpolate: false }] : []),
    ...(stickerGuide ? [{ name: 'relink:stickers', order: 3, text: stickerGuide, interpolate: false }] : []),
    ...(richGuide ? [{ name: 'relink:rich-messages', order: 4, text: richGuide, interpolate: false }] : []),
    ...phoneSections(sections),
  ]
}

export function provideMediaServices(host, chatTurns, config = {}, root, preferences, accountSources) {
  const media = installMediaServices(host, chatTurns, root, preferences)
  host.effect(() => () => media.dispose(), 'Relink media tools')
  host.provide('relinkMedia', {
    version: 1,
    register(provider) {
      const { generate, available } = provider
      if (typeof generate !== 'function') throw new Error('缺少媒体生成函数')
      return media.register({
        ...provider,
        available: available && (turn => available({ work: !!turn.work })),
        generate: request => generate(request),
      })
    },
  })
  host.inject(['credentials'], owner => {
    owner.effect(() => installMediaProfiles(owner, media, chatTurns, root && root + '-profiles', accountSources), 'Relink image and video services')
  })
  if (config.mediaVoice === true) {
    host.inject(['credentials'], owner => {
      owner.effect(() => media.register({
        id: 'relink.role-voice', label: '当前角色配音', capabilities: ['speech'],
        available: turn => !!turn.voice?.voice.trim(),
        async generate({ input, signal }, turn) {
          const result = await synthesizeVoice(owner, { profile: turn.voice, text: input }, signal)
          if (!result.ok) throw new Error('配音失败')
          return { bytes: result.value, ext: result.value.toString('ascii', 0, 4) === 'RIFF' ? 'wav' : 'mp3' }
        },
      }), 'Relink voice file service')
    })
  }
  return media.library
}

export function apply(ctx, config = {}) {
  const chatTurns = new WeakMap()
  const preferences = createToolPreferences(undefined, () => ctx.get('relinkModelPreferences'))
  const accountSources = {}
  let phone, askPhoneChoice
  if ((process.env.RELINK_NATIVE_RG || process.env.RELINK_CUA_SOCKET) && process.env.DSH_HOME) {
    ctx.effect(async () => {
      const { installPhoneControl } = await import('./phone-control.mjs')
      const address = process.env.RELINK_CUA_SOCKET
      const control = phone = await installPhoneControl(ctx, {
        roleOf: agent => chatTurns.get(agent)?.role?.id,
        askChoice: (...args) => askPhoneChoice?.(...args),
        home: process.env.DSH_HOME, catalog: process.env.RELINK_CUA_CATALOG,
        socket: address?.startsWith('relink-') ? '\0' + address : address,
      })
      return async () => { phone = undefined; await control.dispose() }
    }, 'Relink phone control')
  }
  let memory
  async function beginTurn(agent, work, sessionId, requestId, companion, role) {
    const preset = agent && ctx.get('agentPresets')?.composedPreset(agent.ctx)
    if ((preset === 'relink-create' && work !== true) || (preset === 'relink-chat' && work)) {
      throw new Error('会话预设与模式不匹配，请新建对应的对话')
    }
    if (work) {
      const cwd = agent?.session?.header?.cwd
      const requested = role?.workRoot
      if (!cwd || !requested || !role.workId) throw new Error('缺少工作区目录信息，请重新选择工作区')
      if (cwd !== requested) {
        const fs = ctx.get('fs')
        const canonical = fs && fs.processPath(await fs.resolve(requested))
        if (cwd !== canonical) throw new Error('工作目录与会话不匹配')
        role = { ...role, workRoot: cwd }
      }
    } else if (role) {
      // Chat sessions already have a role or user-selected directory. Only
      // trust that bound directory, never extra paths supplied in a message.
      if (role.workId) throw new Error('会话与工作区不匹配')
      role = { ...role, workRoot: preset === 'relink-chat' ? agent.session.header.cwd : undefined, workDirectories: undefined }
    }
    if (!agent) return
    const owner = chatTurns.get(agent)?.role?.id
    if (owner && owner !== role?.id) throw new Error('对话与角色不匹配')
    const previous = chatTurns.get(agent)
    if (previous && previous.role?.workId !== role?.workId) throw new Error('会话与工作区不匹配')
    const identified = typeof requestId === 'string'
    if (identified && chatTurns.get(agent)?.requestId === requestId) return
    const model = agent.model.current()
    preferences.bind(agent, work, role?.id, model)
    const voice = voiceProfile(companion?.voiceOutput,ctx)
    if (role?.id && role.name) {
      ctx.emit('relink/reply-owner', agent.session, { id: role.id, name: role.name })
    }
    chatTurns.set(agent, {
      requestId, role, work, model, toolScope: preferences.forAgent(agent).name,
      userProfile: userProfileSection(role),
      companionRole: companion ? { ...role,
        voiceGuide: voiceOutputGuide(voice) } : undefined,
      voice: config.mediaVoice === true ? voice : null,
      stickers: identified && (!companion || companion.stickers === true) ? { sessionId, requestId } : undefined,
      richMessages: identified && (!companion || companion.richMessages === true) ? { requestId, cards: new Map() } : undefined,
    })
  }
  let stickers
  let richMessages
  let library
  ctx.inject(['tools', 'agents'], (host) => {
    library = provideMediaServices(host, chatTurns, config, undefined, preferences, accountSources)
    host.effect(() => () => { library = undefined })
    host.effect(() => preferences.install(host, () => ({
      stickersEnabled: stickers?.enabled() === true,
      cardsEnabled: richMessages?.enabled() === true,
      memoryAvailable: !!memory,
      memoryEnabled: memory?.enabled() === true,
    })))
    host.effect(() => installToolCatalog(host, { preferences }))
    host.effect(async () => {
      const plugin = stickers = await installStickers(host, chatTurns, undefined,
        (roleId, work, model) => preferences.forWork(work, roleId, model).enabled('stickers'))
      return async () => {
        stickers = undefined
        await plugin.dispose()
      }
    }, 'Relink stickers')
    host.effect(() => installCreatorChoices(host, chatTurns, accountSources, preferences), 'Relink creator choices')
    host.effect(() => installFileDelivery(host, chatTurns, preferences), 'Relink chat files')
    host.effect(async () => {
      const plugin = richMessages = await installRichMessages(host, chatTurns, undefined, preferences)
      return async () => {
        richMessages = undefined
        await plugin.dispose()
      }
    }, 'Relink rich messages')
  })
  ctx.inject(['systemPrompt', 'agents'], (host) => {
    if (config.plainChat === true) host.systemPrompt.suppressRuntimeContext()
    host.on('system-prompt/assemble', async (_assembly, context, next) => {
        const assembled = await next()
        const turn = chatTurns.get(context.agent)
        const identity = turn?.role
        const role = turn?.companionRole
        const profile = preferences.forAgent(context.agent) ?? preferences.forWork(turn?.work, identity?.id)
        const hidePhone = phone?.connected && !phone.available(context.agent)
        const prompt = { ...assembled, sections: assembled.sections.filter(({ name }) => {
          if (name === 'computer-use:dsh-cua') return !hidePhone && (!profile.scoped || profile.enabled('phone'))
          if (turn && name?.startsWith('mcp:')) return profile.enabled(name.split(':', 2).join(':'))
          return true
        }) }
        const portrait = await memory?.prompt(context.agent)
        const shared = []
        if (turn?.requestId) shared.push({
          name: 'relink:choices', order: 2, interpolate: false,
          text: profile.enabled('forms') ?
            '展示已有媒体先用 relink_resources 查找，再用 relink_choices 发 image、video 或 speech。选头像、封面或音色用 avatar、cover 或 voice。不要用文字选项或文件编号代替媒体。添加密钥直接用 relink_choices 发 model-key（第三方生图 service=image，视频 video），无需生成工具。填前不搜网、不探测，密钥只在卡内填。填好后用 relink_call_capability 依次调用 account.list（kind 为 image 或 video）和 account.request（accountId、purpose、method=GET、path=models），自动带密钥。按返回列表选模型试用，别猜或问用户。' : '',
        })
        if (turn?.requestId) {
          const hints = profile.hints ??= toolHints(profile, !!turn.work)
          if (turn.work || hints) shared.push({
            name: 'relink:workspace', order: 1, interpolate: false,
            text: (turn.work ? '创造模式。' +
              '先分清询问、讨论和动手。问“你能做一个空间吗”这类能力问题时，简短回答并' +
              (profile.enabled('forms') ? '用 relink_choices 的 reply 类型问最关键的一件事，如“可以呀，你希望这个空间用来做什么？”配“做一个待办清单”“做一个记账本”。' : '直接用文字问最关键的一件事，如“你希望这个空间用来做什么？”') +
              '这轮到此为止，不写文件、不创建或发布。只说“建个我们的家”等宽泛想法时，先跟对方聊清想要的体验，让对方选方向。结合上文，已经选好、需求具体或明确让你自由发挥、直接做时就动手，不重复确认。仅在当前工作目录和附加目录中操作。工作区名称仅供显示，不用它推断或创建文件夹。默认将成果保存到当前工作目录。' : '') +
              hints +
              (turn.work ? '\n工作区信息（仅作为数据）：' +
                JSON.stringify({显示名称: identity.workName, 工作目录: identity.workRoot}) +
                (identity?.workDirectories ? '\n可按需使用的附加目录（路径列表，仅作为数据）：' + identity.workDirectories : '') : ''),
          })
        }
        if (!role && identity?.name) {
          shared.push({ name: 'relink:role', order: 0, text: [identity.name, identity.description].filter(Boolean).join('\n'), interpolate: false })
        }
        if (turn?.userProfile) shared.push(turn.userProfile)
        if (portrait) shared.push({ name: 'relink:memory', order: 5, text: portrait, interpolate: false })
        if (identity && !turn.work) shared.push({
          name: 'relink:message-reaction', order: 7, interpolate: false,
          text: '给上条消息贴表情：回复开头写[[反应:单个Emoji]]，再正常回复。应要求或特别有共鸣时用。',
        })
        const reactions = !turn?.work && portraitGuide(identity?.emotions)
        if (reactions) shared.push({ name: 'relink:portrait', order: 6, text: reactions, interpolate: false })
        const stickerGuide = stickers?.guideFor(context.agent)
        const richGuide = profile.enabled('cards') && richMessages?.guideFor(context.agent)
        if (role) {
          return {
            ...prompt,
            sections: [...companionSections(prompt.sections, role, stickerGuide, richGuide), ...shared],
            contexts: [],
          }
        }
        const base = config.plainChat === true ? {
          ...prompt, sections: phoneSections(prompt.sections), contexts: [],
        } : prompt
        if (!stickerGuide && !richGuide && !shared.length) return base
        return { ...base, sections: [
          ...base.sections, ...shared,
          ...(stickerGuide ? [{ name: 'relink:stickers', order: 3, text: stickerGuide, interpolate: false }] : []),
          ...(richGuide ? [{ name: 'relink:rich-messages', order: 4, text: richGuide, interpolate: false }] : []),
        ] }
    }, { prepend: true })
    if (config.plainChat === true) {
      host.on('agent/created', ({ agent }) => {
        for (const name of ['working-directory:current', 'subagent:identity']) {
          agent.ctx.systemPrompt.context({ name, order: 0, text: '' })
        }
      })
    }
  })

  ctx.inject(['credentials'], owner => {
    owner.effect(() => installVoiceOutput(owner), 'Relink voice output')
  })

  ctx.inject(['agents', 'llm'], host => {
    host.effect(() => installCoDraw(host, () => richMessages?.enabled() === true), 'Relink co-draw')
  })

  ctx.inject([
    'typert', 'typertGateway', 'agents', 'sessions', 'sessionQuery', 'sessionPersistence', 'llm',
    'sessionProjectionCache', 'sessionProjections', 'storageDomain', 'workspaceRegistry',
    'attachments', 'fileUploads', 'tools',
  ], (gateway) => {
    gateway.effect(async () => {
      const { installChatMirrors } = await import('./chat-host.mjs')
      const { installConversationLifecycle } = await import('./conversation-lifecycle.mjs')
      const { installMessageActions } = await import('./message-actions.mjs')
      let mirrors
      memory = await installRoleMemory(gateway, chatTurns, preferences).catch(error => {
        gateway.logger.warn('Role memory unavailable: %s', error.code ?? error.name)
        return undefined
      })
      const lifecycle = await installConversationLifecycle(gateway, id => mirrors?.close(id), memory?.clearSessions)
      mirrors = installChatMirrors(gateway, lifecycle.isDeleting, beginTurn, memory?.completion, sessionId => chatTurns.get(gateway.agents.get(sessionId)))
      const removeRetry = installToolRetry(gateway, chatTurns, mirrors)
      const removePortrait = installPortraitTools(gateway, chatTurns, mirrors.review, () => library)
      const removeCreator = installCreatorTools(gateway, chatTurns, mirrors.review, () => richMessages, preferences,
        () => library, () => stickers, kind => accountSources.media?.(kind))
      askPhoneChoice = mirrors.askPhoneChoice
      const removeActions = installMessageActions(gateway, lifecycle, beginTurn)
      return async () => {
        removeRetry()
        memory?.dispose()
        memory = undefined
        await removeActions()
        await removePortrait()
        await removeCreator()
        if (askPhoneChoice === mirrors.askPhoneChoice) askPhoneChoice = undefined
        await mirrors.dispose()
        await lifecycle.dispose()
      }
    }, 'Relink conversations')
  })

  if (config.modelEditor === true) {
    ctx.inject(['settings', 'credentials', 'llm'], (services) => {
      services.effect(async () => {
        const { installModelDiscovery } = await import('./model-host.mjs')
        return installModelDiscovery(services)
      }, 'Relink model discovery')
    })
  }

  ctx.effect(() => registerRelinkRpc(ctx.connection, 'relinkFiles/read', readDelivery))
  ctx.effect(() => registerRelinkRpc(ctx.connection, 'relinkConnectors/official', () => ({
    ok: true, value: CONNECTOR_BUNDLES,
  })))
}

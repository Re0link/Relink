import { readFileSync } from 'node:fs'
import { readFile, rename, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { createRequire } from 'node:module'
import { parse } from 'yaml'
import { registerRelinkRpc } from './host-rpc.mjs'
import { stickerTool } from './stickers.mjs'
import { richCardTool } from './rich-messages.mjs'

const require = createRequire(import.meta.url)
let bundledModules

function builtInModules() {
  return bundledModules ??= readFile(require.resolve('@deepseek-ai/dsh-base/cordis.patch.yml'), 'utf8')
    .then(source => new Set(parse(source, {
      customTags: [{ tag: 'tag:yaml.org,2002:js', resolve: value => value }],
    }).flatMap(row => row.insert ?? []).map(row => row.name)))
}

function registrationSource(tools, name, agent, builtin, bundlesByEntry) {
  const owner = tools.registrant?.(name, agent)
  let entrySource
  let bundled = false
  for (let fiber = owner?.fiber; fiber && fiber.parent?.fiber !== fiber; fiber = fiber.parent?.fiber) {
    const entry = fiber.entry
    if (!entry) continue
    const id = entry.loader.locate(fiber) ?? entry.id
    const bundle = bundlesByEntry.get(id)
    if (bundle && bundle.name !== '@deepseek-ai/dsh-base') {
      const title = bundle.meta?.title
      return { id: `bundle:${bundle.name}`, label: typeof title === 'string' ? title : title?.zh ?? title?.en ?? bundle.name }
    }
    bundled ||= builtin.has(entry.options.name)
    entrySource ??= { id: `entry:${entry.id}`, label: fiber.name === 'root' ? entry.id : fiber.name }
  }
  return bundled ? null : entrySource ?? {
    id: owner ? `tool-owner:${owner.fiber.uid}` : 'other-tools',
    label: owner?.fiber.name ?? '其他工具',
  }
}

export function installToolCatalog(ctx, { preferences }) {
  return registerRelinkRpc(ctx.connection, 'relinkTools/catalog', async (args, signal) => {
    const tools = ctx.tools
    const {agent, entries} = await preferences.catalog(ctx, args)
    const builtin = await builtInModules()
    let bundles = []
    try { bundles = await ctx.get('pluginManager')?.listBundles() ?? [] } catch {}
    signal.throwIfAborted()
    const index = new Map(bundles.flatMap(bundle => bundle.rows.map(row => [row.entryId, bundle])))
    return { ok:true, value:{ tools:entries.map(entry => ({
      ...entry,
      plugin: registrationSource(tools, entry.id, entry.enabled ? agent : undefined, builtin, index),
    })) } }
  })
}

const groups = {
  memory: ['memory_read', 'memory_write'],
  stickers: [stickerTool],
  cards: [richCardTool],
  web: ['web_search', 'web_fetch'],
  coding: ['read', 'write', 'apply_patch', 'edit', 'read_image', 'glob', 'grep',
    'bash', 'pwsh', 'job_output', 'job_list', 'job_kill'],
  planning: ['todo_write', 'get_goal', 'create_goal', 'update_goal', 'exit_plan_mode'],
  agents: ['subagent', 'subagent_fork', 'list_subagent_models', 'list_agents', 'wait_agent',
    'send_message', 'interrupt_agent', 'team_task_create', 'team_task_get', 'team_task_list',
    'team_task_update', 'workflow'],
  image: ['generate_image'],
  video: ['generate_video'],
  speech: ['generate_speech'],
  space: ['relink_publish_space'],
  portrait: ['relink_portrait'],
  plugins: ['plugin_manager','plugin_market'],
  connector: ['relink_open_connector'],
  creator: ['relink_list_toolsets','relink_describe_toolset'],
  skills: ['skill'],
  inspect: ['cordis_inspect'],
  forms: ['relink_choices'],
}

const labels = {
  web:'联网搜索', memory:'长期记忆', coding:'编程工具', planning:'任务规划', agents:'多代理协作',
  image:'图片生成', video:'视频生成', speech:'语音生成', stickers:'搜索表情包', cards:'互动卡片',
  space:'空间创作', portrait:'角色形象', plugins:'插件管理', connector:'添加 MCP',
  creator:'应用设置', skills:'技能', inspect:'插件接口', forms:'创作辅助',
}
const chatDefaults = ['web','forms','memory']
const chatQuickTools = [...chatDefaults, 'coding']
export function toolboxGuide(profile, work) {
  const quick = work ? ['web','coding'] : chatQuickTools
  const disabled = Object.keys(labels).filter(key => !profile.enabled(key)).map(key => labels[key])
  return '工具已关闭：' + (disabled.join('、') || '无') +
    '。仅当所需工具关闭时引导：输入框旁「＋」→「工具箱」（首页有' +
    quick.map(key => labels[key]).join('、') + '，其余在「更多工具」）→工具名。'
}
const capability = 'relink_call_capability'
const presetGroups = ['plugins','skills','inspect']
const ownerKey = new Map(Object.entries(groups).flatMap(([key,ids])=>ids.map(id=>[id,key])))
const shared = new Map([
  ['relink_files','制作与交付文件'],
  [capability,'创作辅助'],['relink_resources','资源库'],['list_services','媒体服务'],
  ['cua','手机操控'],['cua_run_code','手机操控'],['run_code','工具调用'],
])
const individual = key => key.startsWith('tool:') && key.length > 5 && key.length <= 261 &&
  !key.startsWith('tool:mcp__') && !ownerKey.has(key.slice(5)) && !shared.has(key.slice(5))


export function createToolPreferences(home = resolveDshHome(), modelPreferences = () => undefined) {
  const path = join(home, 'relink-tools.json')
  let saved = {}
  try {
    saved = JSON.parse(readFileSync(path, 'utf8'))
  } catch (error) {
    if (error.code !== 'ENOENT') throw error
  }
  const mediaKeys = ['image', 'speech', 'video', 'space']
  const isServer = key => /^mcp:[A-Za-z0-9_-]{1,32}$/.test(key)
  const validRole = id => typeof id === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(id)
  const profiles = new Map()
  const agents = new Map()
  const scopedTools = new WeakMap()
  let writes = Promise.resolve()
  let servers = new Map()
  const overridesByScope = new WeakMap()
  function profile(name, work, overrides = {}, scoped = false) {
    const flags = Object.fromEntries(Object.keys(groups).map(key =>
      [key, overrides[key] ?? (!scoped && (work ? !['memory', 'stickers', 'cards'].includes(key) : chatDefaults.includes(key)))]))
    for (const key of Object.keys(overrides)) if (isServer(key) || individual(key) || key === 'phone') flags[key] = overrides[key]
    const enabled = key => flags[key] === true || (!scoped && individual(key) && !Object.hasOwn(flags,key))
    const deny = Object.keys(groups).filter(key => !enabled(key)).flatMap(key => groups[key])
    if (!enabled('creator') && !enabled('forms')) deny.push(capability)
    if (!enabled('forms') && !enabled('coding')) deny.push('relink_files')
    for (const key of Object.keys(flags)) if (individual(key) && !enabled(key)) deny.push(key.slice(5))
    return { name, flags, enabled, media: new Set(mediaKeys.filter(enabled)), deny, scoped }
  }
  // Model steps only read a cached profile. No disk IO or catalog scan per step.
  function forWork(work, roleId, model) {
    const name = (work === true ? 'work:' : 'chat:') + (roleId ?? '')
    const overrides = model && modelPreferences()?.toolSettings(model)
    if (overrides?.disabled || overrides?.[name]) {
      const source = overrides[name] ?? overrides
      let cache = overridesByScope.get(source)
      if (!cache) overridesByScope.set(source, cache = new Map())
      if (!cache.has(name)) {
        const keys = overrides[name] ?? []
        cache.set(name, profile(name, work, Object.fromEntries(keys.map(key => [key,true])), true))
      }
      return cache.get(name)
    }
    let current = profiles.get(name)
    if (!current) {
      current = profile(name, work === true, saved[name])
      profiles.set(name, current)
    }
    return current
  }
  function bind(agent, work, roleId, model) {
    const current = forWork(work, roleId, model)
    const previous = agents.get(agent)
    if (previous?.profile === current && previous.servers === servers) {
      previous.model = model
      return
    }
    const deny = [...current.deny]
    for (const [tool, key] of servers) if (!current.enabled(key)) deny.push(tool)
    if (previous && !previous.profile.scoped && !current.scoped && previous.deny.length === deny.length && previous.deny.every((v,i) => v === deny[i])) {
      previous.model = model
      previous.profile = current
      previous.servers = servers
      return
    }
    let allow
    if (current.scoped) {
      allow = Object.keys(current.flags).filter(current.enabled).flatMap(key =>
        groups[key] ?? (individual(key) ? [key.slice(5)] : []))
      for (const [tool,key] of servers) if (current.enabled(key)) allow.push(tool)
      if (current.enabled('forms') || current.enabled('creator')) allow.push(capability)
      if (current.enabled('forms') || current.enabled('coding')) allow.push('relink_files')
      if (current.enabled('forms') || current.media.size) allow.push('relink_resources')
      if (current.media.size) allow.push('list_services')
      if (current.enabled('phone')) allow.push('cua','cua_run_code')
    }
    const release = allow ? agent.ctx.tools.restrict({allow}) : deny.length ? agent.ctx.tools.restrict({ deny }) : null
    agents.set(agent, { profile: current, servers, work, roleId, deny, release, model })
    previous?.release?.()
  }
  // Inventory is requested only by the sheet, never by model-step lookups.
  function routeFor(ctx, {modelSelection,sessionId}) {
    return modelSelection ?? ctx.get('agentDefaultModel')?.currentSelection() ??
      (sessionId && ctx.agents.get(sessionId)?.model.current())
  }
  function inventory(ctx, args) {
    const {roleId,work=false,sessionId} = args
    const profile = forWork(work, roleId, routeFor(ctx,args))
    const candidate = sessionId && ctx.agents.get(sessionId)
    const agent = candidate && agents.get(candidate)?.profile === profile ? candidate : undefined
    const global = ctx.tools.getAll()
    const local = agent ? ctx.tools.getAll(agent) : []
    const visible = new Set(local.map(t => t.name))
    if (agent && process.env.RELINK_NATIVE_RG) {
      const sandbox = ctx.get('sandboxPolicy')
      if ((sandbox?.overrideOf(agent.session) ?? sandbox?.defaultMode) !== 'danger-full-access') visible.delete('bash')
    }
    const known = new Set(global.map(t=>t.name))
    const scoped = new Set()
    if (agent) {
      for (const id of visible) if (!known.has(id)) scoped.add(id)
      for (const id of scopedTools.get(agent) ?? []) {
        if (!profile.enabled('tool:'+id) && individual('tool:'+id)) scoped.add(id)
      }
      scopedTools.set(agent,scoped)
      for (const id of scoped) known.add(id)
    }
    // Preset tools disappear from the scoped registry when denied. Keep their
    // IDs discoverable in both modes without enabling them.
    for (const key of presetGroups) for (const id of groups[key]) known.add(id)
    const entries = []
    for (const id of known) {
      const key = id === capability ? (profile.enabled('forms') ? 'forms' : 'creator') : ownerKey.get(id) ?? servers.get(id) ??
        (id.startsWith('mcp__') ? 'mcp:'+id.split('__')[1] : shared.has(id) ? null : 'tool:'+id)
      const label = labels[key] ?? shared.get(id) ?? (key.startsWith('mcp:') ? key.slice(4) : id)
      const enabled = visible.has(id)
      const state = enabled ? '可用'
        : key && !profile.enabled(key) ? '已关闭'
        : !agent ? '待会话确认' : '当前不可用'
      entries.push({id,key,label,enabled,state})
    }
    return {agent,entries}
  }
  function install(ctx, plugins) {
    const disposed = ctx.on('agent/disposed', ({ agent }) => { agents.delete(agent) })
    // MCP can register tools after a session starts. Restriction updates themselves
    // emit tools/change, so coalesce them and only rebind for a changed namespace.
    let pending = false, closed = false
    function refreshServers() {
      pending = false
      if (closed) return
      const next = new Map()
      for (const { name } of ctx.tools.getAll()) {
        if (!name.startsWith('mcp__')) continue
        const owner = ctx.tools.registrant(name)
        const server = owner?.fiber?.config?.serverName ?? owner?.fiber?.entry?.options?.config?.serverName ?? name.split('__')[1]
        next.set(name, 'mcp:' + server)
      }
      if (next.size === servers.size && [...next].every(([name, key]) => servers.get(name) === key)) return
      servers = next
      for (const [agent, state] of agents) {
        bind(agent, state.work, state.roleId, state.model)
      }
    }
    const changed = ctx.on('tools/change', () => {
      if (!pending) {
        pending = true
        queueMicrotask(refreshServers)
      }
    })
    refreshServers()
    const invalid = { ok: false, error: { code: 'tools/invalid', message: '无效的角色或工具开关' } }
    const settings = registerRelinkRpc(ctx.connection, 'relinkTools/settings', args => {
      if (!validRole(args?.roleId)) return invalid
      const profile = forWork(args.work,args.roleId,routeFor(ctx,args))
      const value = { ...profile.flags, ...plugins() }
      if (args.includeTools) {
        const controls = Object.fromEntries([...new Set([...Object.keys(labels),...Object.keys(groups)])]
          .map(key=>[key,labels[key] ?? key]))
        for (const {key,label} of inventory(ctx,args).entries) {
          if (!key || !individual(key)) continue
          controls[key] = label
          value[key] = profile.enabled(key)
        }
        value.toolGroups = controls
        if (profile.scoped) value.toolOverride = true
      }
      return {ok:true,value}
    })
    const configure = registerRelinkRpc(ctx.connection, 'relinkTools/configure', async (args, signal) => {
      const { key, enabled: value, roleId, work } = args ?? {}
      if (!validRole(roleId) || typeof key !== 'string' || !(Object.hasOwn(groups, key) || isServer(key) || individual(key) || key === 'phone') || typeof value !== 'boolean') return invalid
      const save = writes.then(async () => {
        signal.throwIfAborted()
        const model = routeFor(ctx,args)
        const current = forWork(work, roleId, model)
        if (value === current.enabled(key)) return
        const { name } = current
        if (current.scoped) {
          const flags = {...current.flags, [key]:value}
          const keys = Object.keys(flags).filter(k => flags[k])
          if (!await modelPreferences().saveTools(model,name,keys)) throw Error('Provider removed')
          for (const [agent,state] of agents) {
            if (state.profile === current) bind(agent,work,roleId,model)
          }
          return
        }
        const next = { ...saved, [name]: { ...saved[name], [key]: value } }
        await writeFile(path + '.tmp', JSON.stringify(next), { mode: 0o600 })
        // Windows readers may briefly lock the previous version during rapid
        // toggles. Keep the write queue serialized and the replacement atomic.
        for (let i = 0; ; i++) {
          try {
            await rename(path + '.tmp', path)
            break
          } catch (error) {
            if (process.platform !== 'win32' || error.code !== 'EPERM' || i >= 4) throw error
            await delay(15 * (2 ** i), undefined, { signal })
          }
        }
        saved = next
        const updated = profile(name, work === true, next[name])
        profiles.set(name, updated)
        if (!mediaKeys.includes(key)) updated.media = current.media
        for (const [agent, state] of agents) {
          if (state.profile === current) bind(agent, work, roleId, state.model)
        }
      })
      writes = save.catch(() => {})
      return save.then(() => ({ ok: true, value: { enabled: value } }), error => {
        ctx.logger?.warn('Tool settings save failed: %s %s',error.syscall ?? '',error.code ?? error.name)
        return {ok: false, error: { code: 'tools/save', message: '工具设置保存失败' }}
      })
    })
    return async () => {
      closed = true
      changed()
      disposed()
      for (const { release } of agents.values()) release?.()
      agents.clear()
      await Promise.all([settings(), configure(), writes])
    }
  }
  async function catalog(ctx,args) {
    await writes
    return inventory(ctx,args)
  }
  const enabledForAgent = (agent, key) => agents.get(agent)?.profile.enabled(key) === true
  return { install, bind, forWork, forAgent: agent => agents.get(agent)?.profile, catalog, enabledForAgent }
}

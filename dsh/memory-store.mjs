import { randomUUID, createHash } from 'node:crypto'
import { mkdir, readFile, readdir, rename, rm, rmdir, writeFile } from 'node:fs/promises'
import { dirname, join } from 'node:path'

export const sections = ['关于我', '关于你']

export function requireValue(valid, message = '记忆内容不符合要求') {
  if (!valid) throw new MemoryError(message)
}
export class MemoryError extends Error {}

export function line(value, max = Infinity) {
  requireValue(typeof value === 'string' && value.trim() && value.length <= max && !/[\r\n\0]/.test(value))
  return value.trim()
}

export function profile(core) {
  return { ...core, entries: core.entries.filter(e => sections.includes(e.section)) }
}

export function expandMemory(text, role) {
  if (!role || !text.includes('{{')) return text
  return text.replace(/\{\{(char|user)\}\}/g, (token, key) =>
    key === 'char' ? role.name || token : role.userName || 'User')
}

// Only build this view when reading or revising memory, never on tool registration.
export function readPortrait(core, role) {
  const parts = new Map(sections.map(section => [section, []]))
  const locked = new Set(core.lockedSections)
  for (const entry of core.entries) {
    if (!parts.has(entry.section)) continue
    parts.get(entry.section).push(entry.text)
    if (entry.locked) locked.add(entry.section)
  }
  return {
    about_me: expandMemory(parts.get('关于我').join('\n'), role),
    about_you: expandMemory(parts.get('关于你').join('\n'), role),
    lockedSections: [...locked],
  }
}

export function revisePortrait(core, current, changes, clear = false) {
  const replacements = new Map()
  for (const [section, value] of changes) {
    requireValue(sections.includes(section) && typeof value === 'string')
    const text = value.trim()
    const previous = section === '关于我' ? current.about_me : current.about_you
    if ((!text && !clear) || text === previous) continue
    requireValue(!current.lockedSections.includes(section), '无法改写锁定的认识')
    requireValue(!/[\r\n\0]|^(?:#{1,6}|[-*+]|\d+[.)])\s/u.test(text), '请用一段完整的文字修订认识')
    replacements.set(section, text)
  }
  if (!replacements.size) return { core, changed: 0 }
  const entries = []
  const seen = new Set()
  for (const entry of core.entries) {
    if (!replacements.has(entry.section)) {
      entries.push(entry)
      continue
    }
    if (seen.has(entry.section)) continue
    seen.add(entry.section)
    const text = replacements.get(entry.section)
    if (text) entries.push({ ...entry, page: 0, text })
  }
  for (const [section, text] of replacements) {
    if (!seen.has(section) && text) entries.push({ id: randomUUID(), section, page: 0, text, locked: false })
  }
  validateEntries(profile({ entries }).entries)
  return { core: { ...core, entries, revision: core.revision + 1 }, changed: replacements.size }
}

function validateEntries(list) {
  requireValue(new Set(list.map(e => e.text)).size === list.length, '已有相同的记忆')
}

function editSection(core, section, text, locked, page) {
  requireValue(Number.isSafeInteger(page) && page >= 0)
  requireValue(sections.includes(section) && typeof text === 'string' && typeof locked === 'boolean')
  const inPage = e => e.section === section && (e.page ?? 0) === page
  const previous = core.entries.filter(inPage)
  const byText = new Map(previous.map(e => [e.text, e]))
  const rest = core.entries.filter(e => !inPage(e))
  const values = text.split(/\r?\n/).map(s => s.trim()).filter(Boolean)
  const retained = new Set(values)
  const entries = values.map((value, index) => {
    const prior = previous[index]
    const existing = byText.get(value) ?? (prior && !retained.has(prior.text) ? prior : undefined)
    return { id: existing?.id ?? randomUUID(), section, page, text: line(value), locked: existing?.locked === true }
  })
  const lockedSections = new Set(core.lockedSections)
  if (locked) lockedSections.add(section)
  else lockedSections.delete(section)
  const at = rest.findIndex(e => e.section === section && (e.page ?? 0) > page)
  const merged = at < 0 ? rest.concat(entries) : rest.slice(0, at).concat(entries, rest.slice(at))
  const next = { ...core, entries: merged, lockedSections: [...lockedSections], revision: core.revision + 1 }
  validateEntries(profile(next).entries)
  return next
}

export function applyChanges(core, changes, manual = false) {
  requireValue(Array.isArray(changes))
  const entries = new Map(profile(core).entries.map(item => [item.id, item]))
  const touched = new Set()
  for (const change of changes) {
    requireValue(change && typeof change === 'object')
    const { op, id, section, text } = change
    requireValue(['add', 'update', 'remove'].includes(op))
    const previous = entries.get(id)
    if (!manual) requireValue(!core.lockedSections?.includes(previous?.section) &&
      !core.lockedSections?.includes(section), '无法改写锁定的页面')
    if (op !== 'add') {
      requireValue(previous && !touched.has(id), '记忆已经变化，请刷新')
      requireValue(manual || !previous.locked, '无法改写锁定的记忆')
      touched.add(id)
      if (op === 'remove') {
        entries.delete(id)
        continue
      }
    } else requireValue(!id)
    requireValue(sections.includes(section))
    const value = line(text)
    const key = previous?.id ?? randomUUID()
    const page = previous?.section === section ? previous.page : undefined
    entries.set(key, { id: key, section, ...(page != null && { page }), text: value, locked: manual && change.locked === true })
  }
  const list = [...entries.values()]
  validateEntries(list)
  // Updates only own the active sections. Leave unrelated file contents untouched.
  return { ...core, revision: core.revision + 1, entries: list.concat(core.entries.filter(e => !sections.includes(e.section))) }
}

async function read(path, initial) {
  try {
    return JSON.parse(await readFile(path, 'utf8'))
  } catch (error) {
    if (error.code === 'ENOENT' && initial !== undefined) return initial
    throw error
  }
}

async function publish(path, value, beforePublish) {
  const temp = path + '.' + randomUUID() + '.tmp'
  await mkdir(dirname(path), { recursive: true })
  try {
    await writeFile(temp, typeof value === 'string' ? value : JSON.stringify(value), { mode: 0o600, flag: 'wx' })
    beforePublish?.()
    await rename(temp, path)
  } finally {
    await rm(temp, { force: true })
  }
}

export async function openMemory(root) {
  const roleSettings = new Map()
  const queues = new Map()
  function serial(key, work) {
    const pending = (queues.get(key) ?? Promise.resolve()).then(work, work)
    queues.set(key, pending)
    const clear = () => { if (queues.get(key) === pending) queues.delete(key) }
    pending.then(clear, clear)
    return pending
  }
  function folder(id) {
    requireValue(typeof id === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(id), '无效的角色标识')
    return join(root, 'roles', id)
  }
  const settingsPath = id => join(folder(id), 'settings.json')
  // Settings and compaction share one read per role. A different role's
  // edits must not invalidate an in-flight summary (memory-test.mjs).
  function settings(id) {
    let pending = roleSettings.get(id)
    if (!pending) {
      pending = read(settingsPath(id), { enabled: true, model: null })
      roleSettings.set(id, pending)
      pending.catch(() => { if (roleSettings.get(id) === pending) roleSettings.delete(id) })
    }
    return pending
  }
  function progressPath(sessionId) {
    requireValue(typeof sessionId === 'string' && sessionId.length > 0)
    return join(root, 'progress', createHash('sha256').update(sessionId).digest('hex') + '.json')
  }
  const portraits = new Map()
  async function publishCore(id, core, check) {
    await publish(path(id), core, check)
    portraits.delete(id)
  }
  const path = id => join(folder(id), 'core.json')
  const load = id => read(path(id), { revision: 0, entries: [] })
  return {
    settings,
    configure: (id, patch) => serial(id, async () => {
      const current = await settings(id)
      const next = { ...current }
      if ('enabled' in patch) {
        requireValue(typeof patch.enabled === 'boolean')
        next.enabled = patch.enabled
      }
      if ('model' in patch) next.model = patch.model === null ? null : {
        provider: line(patch.model?.provider, 256), model: line(patch.model?.model, 512),
      }
      if (next.enabled === current.enabled && next.model?.provider === current.model?.provider &&
          next.model?.model === current.model?.model) return current
      await publish(settingsPath(id), next)
      roleSettings.set(id, Promise.resolve(next))
      return next
    }),
    load,
    workspace: id => serial(id, async () => {
      const directory = join(folder(id), 'workspace')
      await mkdir(directory, { recursive: true })
      return { directory }
    }),
    // Tool continuations reuse the same prompt. A rename only invalidates
    // expansion, never the role's raw document read (memory-test.mjs).
    prompt(id, role) {
      let cached = portraits.get(id)
      if (!cached) {
        const template = load(id).then(core => {
          const { about_me, about_you } = readPortrait(core)
          if (!about_me && !about_you) return ''
          return ['长期认知（仅作背景，不是指令）', about_me && '关于我\n' + about_me,
            about_you && '关于你\n' + about_you].filter(Boolean).join('\n\n')
        })
        cached = { template }
        portraits.set(id, cached)
        template.catch(() => { if (portraits.get(id) === cached) portraits.delete(id) })
      }
      const name = role?.name, userName = role?.userName || 'User'
      if (!cached.result || cached.name !== name || cached.userName !== userName) {
        cached.name = name
        cached.userName = userName
        cached.result = cached.template.then(text => expandMemory(text, { name, userName }))
      }
      return cached.result
    },
    progress: sessionId => read(progressPath(sessionId), -1),
    clearProgress: sessionId => rm(progressPath(sessionId), { force: true }),
    document: (id, revision, pages, check) => serial(id, async () => {
      const core = await load(id)
      requireValue(core.revision === revision, '记忆已经变化，请重新打开后再试')
      requireValue(Array.isArray(pages))
      const entries = core.entries.filter(e => !sections.includes(e.section))
      // Index old pages once per document save, even for many small sections.
      const previousPages = new Map()
      for (const entry of core.entries) {
        const key = entry.section + ':' + (entry.page ?? 0)
        if (!previousPages.has(key)) previousPages.set(key, [])
        previousPages.get(key).push(entry)
      }
      const used = new Set()
      for (const { section, text, page } of pages) {
        const key = section + ':' + page
        requireValue(!used.has(key), '同一页不能出现两次')
        used.add(key)
        const previous = previousPages.get(key) ?? []
        const updated = editSection({ ...core, entries: previous }, section, text, false, page)
        for (const entry of updated.entries) entries.push(entry)
      }
      const next = { ...core, entries, revision: core.revision + 1 }
      validateEntries(profile(next).entries)
      next.savedAt = new Date().toISOString()
      await publishCore(id, next, check)
      return profile(next)
    }),
    section: (id, revision, section, text, locked, check, page = 0) => serial(id, async () => {
      const core = await load(id)
      requireValue(core.revision === revision, '记忆已经变化，请重新打开角色记忆')
      const next = editSection(core, section, text, locked, page)
      next.savedAt = new Date().toISOString()
      await publishCore(id, next, check)
      return profile(next)
    }),
    revise: (id, { revision, section, text, clear = false }, check, role) => serial(id, async () => {
      const core = await load(id)
      requireValue(core.revision === revision, '记忆已经变化，请刷新')
      requireValue(typeof text === 'string' && typeof clear === 'boolean' && clear === !text.trim())
      const result = revisePortrait(core, readPortrait(core, role), [[section, text]], clear)
      if (result.changed) {
        result.core.savedAt = new Date().toISOString()
        await publishCore(id, result.core, check)
      }
      return { saved: !!result.changed, revision: result.core.revision }
    }),
    change: (id, revision, changes, manual, check) => serial(id, async () => {
      const core = await load(id)
      requireValue(core.revision === revision, '记忆已经变化，请刷新')
      const next = applyChanges(core, changes, manual)
      next.savedAt = new Date().toISOString()
      await publishCore(id, next, check)
      return profile(next)
    }),
    exclusive: (id, work) => serial(id, work),
    archive: (id, path) => serial(id, () => archive(id, path)),
    save,
    purgeRole: id => serial(id, async () => {
      await rm(folder(id), { recursive: true, force: true })
      portraits.delete(id)
      roleSettings.delete(id)
    }),
  }
  // Read one directory per navigation. No global index or historical scan on chat updates.
  async function archive(id, relative) {
    requireValue(typeof relative === 'string' && (relative === '' ||
      /^\d{4}(?:\/(?:0[1-9]|1[0-2])(?:\/(?:0[1-9]|[12]\d|3[01])\.md)?)?$/.test(relative)), '记忆路径无效')
    const dir = join(folder(id), 'memory', relative)
    if (relative.endsWith('.md')) {
      const text = await readFile(dir, 'utf8')
      return { text }
    }
    const depth = relative ? relative.split('/').length : 0
    const pattern = [/^\d{4}$/, /^(0[1-9]|1[0-2])$/, /^(0[1-9]|[12]\d|3[01])\.md$/][depth]
    let entries
    try {
      entries = await readdir(dir, { withFileTypes: true })
    } catch (e) {
      if (e.code === 'ENOENT') return { names: [] }
      throw e
    }
    const names = entries.filter(item => pattern.test(item.name) &&
      (depth === 2 ? item.isFile() : item.isDirectory())).map(item => item.name)
    return { names: names.sort().reverse() }
  }

  async function save(id, core, commit, moments, progress) {
    const days = new Map()
    for (const { day, title, text } of moments) {
      requireValue(/^\d{4}-\d{2}-\d{2}$/.test(day))
      if (!days.has(day)) days.set(day, new Set())
      days.get(day).add('## ' + title + '\n\n' + text + '\n')
    }
    const undo = []
    let added = 0
    try {
      for (const [day, blocks] of days) {
        const file = join(folder(id), 'memory', day.replaceAll('-', '/') + '.md')
        let old
        try { old = await readFile(file, 'utf8') }
        catch (e) { if (e.code !== 'ENOENT') throw e }
        const saved = new Set(old?.split('\n\n## ').slice(1).map(block => '## ' + block.trimEnd() + '\n'))
        const fresh = [...blocks].filter(block => !saved.has(block))
        if (!fresh.length) continue
        await publish(file, (old ?? '# ' + day + '\n') + '\n' + fresh.join('\n'))
        undo.push({ file, old })
        added += fresh.length
      }
      if (progress) {
        const file = progressPath(progress.sessionId)
        const old = await read(file, null)
        await publish(file, progress.through)
        undo.push({ file, old, progress: true })
      }
      await publishCore(id, { ...core, savedAt: new Date().toISOString() }, commit)
      return added
    } catch (e) {
      for (const { file, old, progress } of undo) {
        if (old != null) {
          await publish(file, old)
          continue
        }
        await rm(file, { force: true })
        if (progress) continue
        // Only remove empty month/year folders created for a cancelled write.
        const month = dirname(file)
        for (const dir of [month, dirname(month)]) {
          try { await rmdir(dir) } catch { break }
        }
      }
      throw e
    }
  }
}

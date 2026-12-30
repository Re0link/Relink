import { isMap, isSeq, parseDocument } from 'yaml'

export function initializeLocalProfile(manifest) {
  const profile = manifest.dsh?.profile ?? {}
  const bundles = profile.bundles ?? ['@deepseek-ai/dsh-base']
  const connector = '@deepseek-ai/dsh-client-ui-connectors'
  if (bundles.includes(connector)) return manifest
  return {
    ...manifest,
    dsh: { ...manifest.dsh, profile: { ...profile, bundles: [...bundles, connector] } },
  }
}

export function updateProfilePatch(previous, builtInPatch, paths, removed = new Set(), speechRoot) {
  // Older RP builds replaced the first line of a wrapped managed URL. Only
  // remove the orphaned continuation of those exact Android module paths.
  const recovered = previous?.replace(
    /(^[ \t]*- id: (?:relink-ui|relink-model-preferences)\r?\n[ \t]*name: "file:\/\/\/[^\r\n"]+\/runtime\/[a-f0-9]{20}\/app\/(?:index\.js|model-preferences\.mjs)"\r?\n)[ \t]+[a-f0-9]{1,20}\/app\/(?:index\.js|model-preferences\.mjs)"\r?\n/gm,
    '$1',
  )
  const options = { customTags: [{ tag: 'tag:yaml.org,2002:js', resolve: value => value }] }
  const document = parseDocument(recovered ?? '[]\n', options)
  if (document.errors[0]) throw document.errors[0]
  if (!isSeq(document.contents)) throw new Error('DSH profile patch must be a YAML sequence')
  const managed = new Set()
  let changed = recovered !== previous
  function updateRows(rows) {
    for (let i = rows.items.length - 1; i >= 0; i--) {
      const row = rows.items[i]
      if (!isMap(row)) continue
      const nested = row.get('insert', true)
      if (isSeq(nested)) {
        const count = nested.items.length
        updateRows(nested)
        if (count && !nested.items.length && row.items.length === 1) rows.items.splice(i, 1)
      }
      // RETIRE WHEN: no supported preview still has this bundled plugin in its profile.
      if (row.get('id') === 'relink-spatial-wallpaper' &&
          /^file:\/\/\/.+\/runtime\/[a-f0-9]{20}\/app\/spatial-wallpaper\/index\.mjs$/.test(row.get('name'))) {
        rows.items.splice(i, 1)
        removed.add('relink-spatial-wallpaper')
        changed = true
        continue
      }
      const id = row.get('id')
      const current = row.get('name')
      // RETIRE WHEN: supported Relink profiles no longer contain the generated nativeOpen flag.
      if (id === 'session-controller' && current === '@deepseek-ai/dsh-api-session-controller' &&
          row.getIn(['config', 'nativeOpen']) === false) {
        row.deleteIn(['config', 'nativeOpen'])
        changed = true
      }
      if (typeof current === 'string') managed.add(id)
      if (!Object.hasOwn(paths, id)) continue
      if (typeof current === 'string' && current !== paths[id]) {
        row.set('name', paths[id])
        changed = true
      }
    }
  }
  updateRows(document.contents)
  const builtIn = parseDocument(builtInPatch, options)
  if (!managed.has('relink-ui')) {
    document.contents.items.unshift(builtIn.contents.items[0])
    changed = true
  }
  for (const defaults of builtIn.contents.items.slice(1)) {
    const id = defaults.get('id')
    const rows = document.contents.items.filter(row => isMap(row) && row.get('id') === id)
    if (rows.length === 0) {
      document.contents.items.push(defaults)
      changed = true
    }
    for (const row of rows) {
      if (row.get('disabled') === true) continue
      row.set('disabled', true)
      changed = true
    }
  }
  // Older generated profiles carried the UI plugin before this flag existed.
  const uiInsert = document.contents.items.flatMap(row => isMap(row) && isSeq(row.get('insert', true)) ? row.get('insert', true).items : [])
    .find(row => isMap(row) && row.get('id') === 'relink-ui')
  if (uiInsert?.getIn(['config', 'modelEditor']) !== true) {
    uiInsert?.setIn(['config', 'modelEditor'], true)
    changed = true
  }
  if (uiInsert && uiInsert.getIn(['config', 'plainChat']) !== true) {
    uiInsert.setIn(['config', 'plainChat'], true)
    changed = true
  }
  if (paths['subagent-model-selection-settings'] &&
      !document.contents.items.some(row => isMap(row) && row.get('id') === 'tool-subagent')) {
    document.add({id:'tool-subagent', config:{provider:'spawn',toolName:'subagent',modelSelection:true,modelDiscovery:true}})
    changed = true
  }
  for (const id of ['relink-model-preferences','relink-chat-platforms','subagent-model-selection-settings','relink-session-title','relink-features']) {
    if (!paths[id] || managed.has(id)) continue
    document.add({ insert: [{ id, name: paths[id] }] })
    changed = true
  }
  if (speechRoot) {
    const missing = [
      { id: 'speech-to-text', name: '@deepseek-ai/dsh-experimental-speech-to-text',
        config: { defaultProvider: 'sensevoice-local' } },
      { id: 'speech-to-text-sensevoice', name: '@deepseek-ai/dsh-experimental-speech-to-text-sensevoice',
        config: { dataRoot: speechRoot } },
      { id: 'api-speech-to-text', name: '@deepseek-ai/dsh-experimental-api-speech-to-text' },
      { id:'speech-to-text-deepseek', name:'@deepseek-ai/dsh-speech-to-text-deepseek' },
      { id:'translator', name:'@deepseek-ai/dsh-experimental-translator' },
      { id:'cot-translation', name:'@deepseek-ai/dsh-experimental-client-ui-cot-translation' },
      { id:'text-to-speech', name:'@deepseek-ai/dsh-text-to-speech',config:{defaultProvider:'deepseek-tts'} },
      { id:'text-to-speech-deepseek', name:'@deepseek-ai/dsh-text-to-speech-deepseek' },
      { id:'read-aloud', name:'@deepseek-ai/dsh-read-aloud' },
    ].filter(row => !managed.has(row.id))
    if (missing.length) {
      document.add({ insert: missing })
      changed = true
    }
  }
  if (!changed) return previous
  document.contents.flow = false
  return document.toString({ lineWidth: 0 })
}

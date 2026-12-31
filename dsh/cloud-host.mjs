import { spawn, spawnSync } from 'node:child_process'
import { createServer, connect } from 'node:net'
import { createInterface } from 'node:readline'
import { mkdirSync, chmodSync, existsSync, lstatSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync, openSync, closeSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { setTimeout as delay } from 'node:timers/promises'

process.umask(0o077)
const base = join(process.env.HOME, '.relink', 'cloud')
const socket = join(base, 'host.sock')
const root = fileURLToPath(new URL('.', import.meta.url))
const revision = process.argv[3]
const home = join(base, 'data')
const versions = join(base, 'versions')
const current = join(base, 'current')
const valid = id => typeof id === 'string' && /^[0-9a-f]{64}$/.test(id)
if (!valid(revision)) throw Error('Invalid revision')

if (process.argv[2] === 'serve') {
  mkdirSync(home, {recursive:true})
  const child = spawn(process.execPath, [join(root,'local-host.mjs')], {
    cwd: join(base,'workspaces'), env: {...process.env, DSH_HOME:home, PATH:join(base,'runtime/bin')+':'+process.env.PATH},
    stdio:['pipe','pipe','inherit']
  })
  let invite, busy = false
  const server = createServer(client => {
    client.on('error',()=>{})
    client.setTimeout(3000,()=>client.destroy())
    client.once('data', data=>{
      if (data.toString()==='upgrade' && invite && !busy) {
        client.end('{"stopping":true}')
        stop()
        return
      }
      client.end(JSON.stringify({revision, invite, busy, workspace:join(base,'workspaces')}))
    })
  })
  server.listen(socket, () => chmodSync(socket,0o600))
  const stop = () => { child.stdin.end() }
  process.once('SIGTERM',stop)
  process.once('SIGINT',stop)
  child.once('exit',code=>{server.close(); process.exitCode = code ?? 1})
  const lines = createInterface({input:child.stdout})
  lines.on('line',line=>{
    if (line.startsWith('RELINK_DSH_WORK ')) busy = line !== 'RELINK_DSH_WORK 0'
    if (line === 'RELINK_DSH_STAGE webserver') child.stdin.write('invite\n')
    if (line.startsWith('RELINK_DSH_INVITE ')) invite = line.slice(18)
  })
} else {
  const query = (command='status') => new Promise((resolve,reject)=>{
    let data=''
    const s=connect(socket)
    s.on('connect',()=>s.write(command))
    s.on('error',reject).setTimeout(3000,()=>s.destroy(Error('timeout')))
    s.on('data',b=>{data+=b})
    s.on('end',()=>{try{resolve(JSON.parse(data))}catch(e){reject(e)}})
  })
  const status = () => query().catch(error => {
    if (['ENOENT','ECONNREFUSED'].includes(error.code)) return null
    throw error
  })
  const ready = id => valid(id) && existsSync(join(versions,id,'.ready'))
  const recorded = existsSync(current) ? readFileSync(current,'utf8').trim() : null
  const running = await status()
  const previous = running?.revision ?? recorded

  function prepare() {
    if (ready(revision)) return
    const modules = join(root,'node_modules')
    let reused = false
    if (ready(previous) && previous !== revision && !existsSync(modules)) {
      const old = join(versions,previous)
      const files = ['package.json','pnpm-lock.yaml','pnpm-workspace.yaml','.pnpmfile.cjs']
      const same = files.every(file => existsSync(join(old,file)) &&
        readFileSync(join(old,file)).equals(readFileSync(join(root,file))))
      if (same && spawnSync('diff',['-qr',join(old,'patches'),join(root,'patches')]).status === 0 &&
          lstatSync(join(old,'node_modules'),{throwIfNoEntry:false})?.isDirectory()) {
        reused = spawnSync('cp',['-al',join(old,'node_modules'),modules]).status === 0
        if (!reused) rmSync(modules,{recursive:true,force:true})
      }
    }
    if (!reused) {
      console.log('dependencies')
      const log = openSync(join(base,'install.log'),'w')
      try {
        const install = spawnSync(process.execPath,[join(base,'pnpm/bin/pnpm.cjs'),'install',
          '--frozen-lockfile','--prod','--ignore-scripts','--store-dir',join(base,'store'),
          '--registry','https://registry.npmjs.org','--reporter=append-only'],
          {cwd:root,env:{...process.env,CI:'true'},stdio:['ignore',log,log]})
        if (install.status !== 0) throw Error('Dependency installation failed')
      } finally { closeSync(log) }
    }
    writeFileSync(join(root,'.ready'),'')
  }

  async function launch(id) {
    console.log('start')
    mkdirSync(join(base,'workspaces'),{recursive:true})
    const daemon = spawn(process.execPath,[join(versions,id,'cloud-host.mjs'),'serve',id],
      {detached:true,stdio:'ignore',cwd:base})
    daemon.unref()
    let failed = false
    daemon.once('error',()=>{ failed = true })
    for (let n=0;n<150;n++) {
      await delay(400)
      if (failed || daemon.exitCode !== null || daemon.signalCode !== null) break
      const state = await status()
      if (state?.revision === id && state.invite) return state
    }
    if (daemon.exitCode === null && daemon.signalCode === null && !failed) {
      daemon.kill('SIGTERM')
      for (let n=0;n<30 && daemon.exitCode === null && daemon.signalCode === null;n++) await delay(400)
    }
    throw Error('Host startup failed')
  }

  async function switchHost() {
    if (running?.revision === revision && running.invite) return running
    if (running && (!running.invite || running.busy)) {
      if (previous !== revision && !ready(revision)) retire(revision)
      process.exit(22)
    }
    prepare()
    if (running) {
      if (!(await query('upgrade')).stopping) {
        if (previous !== revision && revision !== recorded) retire(revision)
        process.exit(22)
      }
      for (let n=0;n<30;n++) {
        await delay(400)
        if (!await status()) return launch(revision)
      }
      throw Error('Previous host is still stopping')
    }
    return launch(revision)
  }

  function retire(id) {
    if (!valid(id)) return
    const dir = join(versions,id)
    if (!lstatSync(dir,{throwIfNoEntry:false})?.isDirectory()) return
    if (!existsSync(join(dir,'cloud-install.sh')) || !existsSync(join(dir,'cloud-host.mjs'))) return
    try {
      if (JSON.parse(readFileSync(join(dir,'package.json'),'utf8')).name !== '@relink/dsh-ui') return
      rmSync(dir,{recursive:true,force:true})
    } catch { console.error('Could not retire previous cloud build') }
  }

  function activate() {
    if (recorded === revision) return
    const tmp = current + '.' + process.pid
    writeFileSync(tmp,revision,{flag:'wx'})
    renameSync(tmp,current)
    // Only a successful switch scans managed builds. Reconnects never traverse node_modules.
    for (const id of readdirSync(versions)) if (id !== revision) retire(id)
  }

  let state
  try {
    state = await switchHost()
  } catch (error) {
    const active = await status()
    if (previous === revision || !ready(previous) || (active && active.revision !== previous)) throw error
    state = active ?? await launch(previous)
    if (!state.invite) throw error
    retire(revision)
    console.log('fallback')
    state.fallback = true
  }
  if (!state.fallback) activate()
  process.stdout.write(JSON.stringify(state)+'\n')
}

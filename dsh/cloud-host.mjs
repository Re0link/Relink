import { spawn } from 'node:child_process'
import { createServer, connect } from 'node:net'
import { createInterface } from 'node:readline'
import { mkdirSync, unlinkSync, chmodSync } from 'node:fs'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { setTimeout as delay } from 'node:timers/promises'

process.umask(0o077)
const base = join(process.env.HOME, '.relink', 'cloud')
const socket = join(base, 'host.sock')
const root = fileURLToPath(new URL('.', import.meta.url))
const revision = process.argv[3]
const home = join(base, 'data')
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
      client.end(JSON.stringify({revision, invite, workspace:join(base,'workspaces')}))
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
  let state
  try {
    state=await query()
    if (state.revision !== revision && (await query('upgrade')).stopping) {
      for(let n=0;n<30;n++){
        await delay(400)
        await query()
      }
    }
  } catch(e) {
    state=undefined
    if(!['ENOENT','ECONNREFUSED'].includes(e.code)) throw e
    if(e.code==='ECONNREFUSED') unlinkSync(socket)
    mkdirSync(join(base,'workspaces'),{recursive:true})
    const daemon=spawn(process.execPath,[process.argv[1],'serve',revision],{
      detached:true,stdio:'ignore',cwd:base
    })
    daemon.unref()
  }
  for(let n=0;n<150 && !state?.invite;n++){
    await delay(400)
    state=await query().catch(()=>null)
  }
  if(!state?.invite) throw Error('Host startup failed')
  process.stdout.write(JSON.stringify(state)+'\n')
}

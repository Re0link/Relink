import assert from 'node:assert/strict'
import { spawn, execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { connect } from 'node:net'
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, readdirSync, symlinkSync, rmSync, existsSync } from 'node:fs'
import { join } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'

if (process.platform !== 'linux') throw Error('Run the cloud installer checks on Linux')
const home = mkdtempSync('/tmp/relink-cloud-')
const base = join(home,'.relink/cloud')
const path = name => join(base,name)
const read = name => readFileSync(path(name),'utf8')
const write = (name,data) => writeFileSync(path(name),data)
const source = name => readFileSync(new URL(name,import.meta.url),'utf8').replaceAll('\r\n','\n')
const shell = source('../lib/cloud_ssh.dart').match(/r'''\n(set -eu\n[\s\S]*?)'''/)[1]
const env = {...process.env,HOME:home,PATH:path('runtime/bin')+':'+process.env.PATH}
const host = `
import { appendFileSync, existsSync } from 'node:fs'
const root = process.env.HOME+'/.relink/cloud/'
appendFileSync(root+'starts','1')
console.log('RELINK_DSH_STAGE webserver')
process.stdin.on('data',()=>console.log('RELINK_DSH_INVITE http://127.0.0.1:1234/connect'))
process.stdin.on('end',()=>process.exit(0))
let busy = false
setInterval(()=>{
  if (busy !== existsSync(root+'busy')) {
    busy = !busy
    console.log('RELINK_DSH_WORK '+(busy?'{}':'0'))
  }
},20)
`
function bundle(version,lock='same',broken=false) {
  write('src/app',version)
  write('src/pnpm-lock.yaml',lock)
  write('src/local-host.mjs',broken?'process.exit(1)':host)
  const data = execFileSync('tar',['-czf','-','-C',path('src'),'.'])
  return {id:createHash('sha256').update(data).digest('hex'),data}
}
function deploy({id,data},expected=0) {
  return new Promise((resolve,reject)=>{
    const child = spawn('sh',['-c','rev='+id+'\n'+shell],{env,timeout:15000})
    let out='',err='',sent=false
    child.stdout.on('data',chunk=>{
      out+=chunk
      if (!sent && /^(ready|upload)\n/.test(out)) {
        sent=true
        child.stdin.end(out.startsWith('upload')?data:undefined)
      }
    })
    child.stderr.on('data',b=>err+=b)
    child.on('close',code=>{
      if (code!==expected) return reject(Error('exit '+code+' '+out+err))
      resolve({out,reply:code===0?JSON.parse(out.trim().split('\n').at(-1)):null})
    })
  })
}
async function stop(){
  const socket=path('host.sock')
  if (!existsSync(socket)) return
  await new Promise(resolve=>{
    const client=connect(socket,()=>client.write('upgrade'))
    client.resume().on('close',resolve).on('error',resolve)
  })
  for(let n=0;n<100 && existsSync(socket);n++)await delay(20)
  assert.ok(!existsSync(socket))
}
try {
  for(const dir of ['runtime/bin','pnpm/bin','src/patches','workspaces','data','versions/keep']) mkdirSync(path(dir),{recursive:true})
  symlinkSync(process.execPath,path('runtime/bin/node'))
  symlinkSync('/bin/false',path('runtime/bin/curl'))
  symlinkSync(path('data'),path('versions/'+'f'.repeat(64)))
  write('data/chat','saved')
  write('workspaces/doc','saved')
  for(const name of ['cloud-host.mjs','cloud-install.sh','package.json','pnpm-workspace.yaml','.pnpmfile.cjs']) write('src/'+name,source(name))
  write('pnpm/bin/pnpm.cjs',`
    const fs=require('node:fs')
    fs.appendFileSync(process.env.HOME+'/.relink/cloud/installs','1')
    if(fs.readFileSync('pnpm-lock.yaml','utf8')==='fail')process.exit(1)
    fs.mkdirSync('node_modules')
    fs.writeFileSync('node_modules/installed','ok')
  `)
  const a=bundle('one')
  const first=await Promise.all([deploy(a),deploy(a)])
  assert.equal(first.filter(r=>r.out.includes('upload')).length,1)
  assert.equal(first.filter(r=>r.out.includes('start')).length,1)
  for(let i=0;i<10;i++)assert.match((await deploy(a)).out,/^ready\n\{/)
  assert.equal(read('installs'),'1')
  assert.equal(read('starts'),'1')
  const b=bundle('two')
  write('busy','1')
  await delay(130)
  await deploy(b,22)
  assert.ok(!existsSync(path('versions/'+b.id)))
  assert.equal(read('current'),a.id)
  assert.equal(read('starts'),'1')
  rmSync(path('busy'))
  await delay(130)
  assert.equal((await deploy(b)).reply.revision,b.id)
  assert.equal(read('installs'),'1')
  assert.equal(read('versions/'+b.id+'/node_modules/installed'),'ok')
  assert.equal(existsSync(path('versions/'+a.id)),false)
  assert.equal(read('starts'),'11')
  for(const bad of [bundle('deps','fail'),bundle('broken','same',true)]) {
    const {reply}=await deploy(bad)
    assert.equal(reply.fallback,true)
    assert.equal(reply.revision,b.id)
    assert.equal(read('current'),b.id)
    assert.ok(!existsSync(path('versions/'+bad.id)))
  }
  assert.equal(read('starts'),'111')
  await stop()
  assert.equal((await deploy(b)).reply.revision,b.id)
  assert.equal(read('installs'),'11')
  const c=bundle('three','different')
  assert.equal((await deploy(c)).reply.revision,c.id)
  assert.equal(read('installs'),'111')
  assert.equal(read('starts'),'11111')
  assert.deepEqual(readdirSync(path('versions')).sort(),[c.id,'keep','f'.repeat(64)].sort())
  assert.equal(read('data/chat'),'saved')
  assert.equal(read('workspaces/doc'),'saved')
  console.log('Cloud OK: 2 concurrent connects, 1 upload/install/start; 10 warm reconnects, 0 repeats; busy, reuse, rollback x2, restart, cleanup and user data OK')
} finally {
  rmSync(path('busy'),{force:true})
  await delay(100)
  await stop()
  rmSync(home,{recursive:true,force:true})
}

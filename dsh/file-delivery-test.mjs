import assert from 'node:assert/strict'
import { mkdtemp, writeFile, rm } from 'node:fs/promises'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { unzipSync, strFromU8 } from 'fflate'
import { installFileDelivery, readDelivery } from './file-delivery.mjs'

const dir = await mkdtemp(join(tmpdir(),'relink-file-'))
process.env.DSH_HOME = dir
try {
  const agent = {}
  const turn = {requestId:'t1',work:false,role:{id:'r',workRoot:dir}}
  const turns = new WeakMap([[agent,turn]])
  const flags = new Set(['forms'])
  let installed
  const dispose = installFileDelivery({tools:{include(def){ installed=def; return ()=>{installed=null} }}},
    turns,{enabledForAgent:(_,key)=>flags.has(key)})
  const get = ()=>installed.get('relink_files',agent)
  const tool=get()
  const signal = new AbortController().signal
  const call = (files,callId)=>tool.execute({files},{agent,callId,signal})
  const read = async id=>{
    const chunks=[]
    for(let offset=0;;){
      const {ok,value}=await readDelivery({id,offset},signal)
      assert.ok(ok)
      const chunk = Buffer.from(value.data,'base64')
      chunks.push(chunk)
      offset+=chunk.length
      if(offset===value.size)return Buffer.concat(chunks)
      assert.ok(chunk.length)
    }
  }
  for(let i=0;i<100;i++)assert.equal(get(),tool)
  assert.equal(installed.get('relink_files',{}),undefined)
  const inputs = [{name:'出行.docx',content:'# 城市\n港口 & <海>'},{name:'提案.pptx',content:'封面\n海风\n---\n行程\n出发'},
    {name:'预算.xlsx',content:'项目\t费用\n车票\t172\n备注\t=1+1'},{name:'记录.txt',content:'一二三'}]
  assert.ok((await call(inputs,'office')).ok)
  assert.ok((await call(inputs,'office')).ok)
  assert.equal(turn.deliveries.size,1)
  const group=Array.from(turn.deliveries.values())[0]
  const zip=unzipSync(await read(group.id))
  for(const item of group.items)assert.deepEqual(Buffer.from(zip[item.name]),await read(item.id))
  assert.match(strFromU8(unzipSync(zip['出行.docx'])['word/document.xml']),/港口 &amp; &lt;海&gt;/)
  assert.match(strFromU8(unzipSync(zip['提案.pptx'])['ppt/slides/slide2.xml']),/行程/)
  const sheet=strFromU8(unzipSync(zip['预算.xlsx'])['xl/worksheets/sheet1.xml'])
  assert.match(sheet,/<v>172<\/v>/)
  assert.doesNotMatch(sheet,/<f>/)
  assert.equal(strFromU8(zip['记录.txt']),'一二三')
  assert.equal(strFromU8(await read(group.items[0].source)),inputs[0].content)
  assert.equal((await readDelivery({id:'../x',offset:0})).ok,false)
  const file={name:'示例.pdf',path:'example.pdf'}
  await writeFile(join(dir,file.path),Buffer.alloc(524288,42))
  assert.ok((await call([file],'path')).error)
  turn.work=true
  assert.ok((await call([file],'path')).error)
  flags.clear()
  assert.equal(get(),undefined)
  flags.add('coding')
  assert.equal(get(),tool)
  assert.ok((await call([{...file,path:'../x'}],'bad')).error)
  assert.ok((await call([{...file,path:'.private'}],'bad2')).error)
  assert.ok((await call([file],'path')).ok)
  await writeFile(join(dir,file.path),'changed')
  const original=await read(Array.from(turn.deliveries.values())[1].id)
  assert.deepEqual(original,Buffer.alloc(524288,42))
  assert.ok((await call([{name:'../file.txt',content:'invalid'}],'x')).error)
  const content = '\uFEFF# 标题\r\n\r\n- **重点**\r\n' + '海风'.repeat(1024)
  await writeFile(join(dir,'readme.md'),content)
  for (const [name,source] of [['笔记.MD',{content}],['说明.markdown',{path:'readme.md'}]]) {
    assert.ok((await call([{name,...source}],name)).ok)
    const card = [...turn.deliveries.values()].at(-1)
    assert.equal(card.preview,'# 标题\n\n- **重点**\n'+'海风'.repeat(120).slice(0,225))
    assert.equal(card.source,undefined)
    assert.equal((await read(card.id)).toString(),content)
  }
  const pending=call(inputs,'abort')
  turns.delete(agent)
  assert.ok((await pending).error)
  assert.equal(turn.deliveries.size,4)
  dispose()
  assert.equal(installed,null)
  console.log('Files: scope, 100 lookups, replay, Office contents, ZIP, chunk reads, immutable snapshot, expired turn OK')
} finally {
  await rm(dir,{recursive:true,force:true})
}

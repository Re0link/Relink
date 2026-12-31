import { randomBytes } from 'node:crypto'
import { constants } from 'node:fs'
import { mkdir, open, rm, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { pipeline } from 'node:stream/promises'
import { resolveDshHome } from '@deepseek-ai/dsh-home-paths'
import { includeScopedTool } from './scoped-tool.mjs'
import { openDeliverySource } from './resource-library.mjs'

const home = () => join(resolveDshHome(), 'relink-deliveries')
const key = () => randomBytes(16).toString('hex')
const limit = 128 * 1024 * 1024
const markdown = new Set(['md','markdown'])
const snippet = text => text.slice(0,1024).replace(/^\uFEFF/,'').replace(/\r\n?/g,'\n').trim().slice(0,240).toWellFormed()
const office = new Set(['docx','pptx','xlsx'])
const validName = name => typeof name === 'string' && name.trim() === name &&
  name.length > 0 && Buffer.byteLength(name) <= 220 && !name.startsWith('.') &&
  !/[<>:"/\\|?*\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/u.test(name)

export async function readDelivery({id,offset} = {}, signal) {
  let fd
  try {
    if (typeof id !== 'string' || !/^[a-f0-9]{32}$/.test(id) || !Number.isSafeInteger(offset) || offset < 0) throw Error()
    signal?.throwIfAborted()
    fd = await open(join(home(),id), constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0))
    const stat = await fd.stat()
    if (!stat.isFile() || offset > stat.size) throw Error()
    const data = Buffer.alloc(Math.min(384 * 1024, stat.size-offset))
    const { bytesRead } = await fd.read(data,0,data.length,offset)
    return {ok:true, value:{data:data.toString('base64',0,bytesRead),size:stat.size}}
  } catch {
    return {ok:false,error:{code:'file-unavailable',message:'文件不可用，请检查原主机连接或重新生成'}}
  } finally { await fd?.close() }
}

async function createFile(turn, item, remaining, root, created, signal) {
  const name = item.name
  const ext = name.split('.').pop().toLowerCase()
  const id = key()
  const dest = join(root,id)
  created.push(dest)
  if (item.path != null) {
    const fd = await openDeliverySource(turn,item.path,remaining)
    try {
      const { size } = await fd.stat()
      if (size > remaining) throw Error()
      const out = await open(dest,'wx',0o600)
      const result = {id,name,size}
      try {
        if (size) await pipeline(fd.createReadStream({end:size-1,autoClose:false}),out.createWriteStream(),{signal})
        if ((await fd.stat()).size !== size) throw Error()
      } finally { await out.close() }
      if (markdown.has(ext) && size) {
        const snapshot = await open(dest,'r')
        try {
          const bytes = Buffer.alloc(Math.min(1024,size))
          const {bytesRead} = await snapshot.read(bytes)
          result.preview = snippet(bytes.toString('utf8',0,bytesRead)) || undefined
        } finally { await snapshot.close() }
      }
      return result
    } finally { await fd.close() }
  }
  const text = item.content
  if (typeof text !== 'string' || Buffer.byteLength(text)>512*1024) throw Error('content')
  const doc = office.has(ext)
  if (!doc && !markdown.has(ext) && !/^(txt|csv|tsv|html?|css|js|mjs|json|xml|svg|py|ts|yaml|yml|sql|log|tex|sh|java|dart|c|cpp|rs|go|kt|ini|toml|srt|ics)$/i.test(ext))
    throw Error('extension')
  const normalized = doc ? text.replace(/\r\n?/g,'\n') : text
  const bytes = doc ? (await import('./office-files.mjs')).officeFile(ext,normalized) : Buffer.from(text)
  if (bytes.length > remaining) throw Error()
  await writeFile(dest,bytes,{mode:0o600,flag:'wx',signal})
  const result = {id,name,size:bytes.length}
  if (markdown.has(ext)) result.preview = snippet(text) || undefined
  if (doc) {
    const source = key()
    created.push(join(root,source))
    await writeFile(join(root,source),normalized,{mode:0o600,flag:'wx',signal})
    result.source = source
    result.preview = normalized.slice(0,240).toWellFormed()
  }
  return result
}

async function bundle(root,items,name,created,signal) {
  const { Zip, ZipPassThrough } = await import('fflate')
  const id = key()
  const dest = join(root,id)
  created.push(dest)
  const out = await open(dest,'wx',0o600)
  try {
    const pending = []
    const zip = new Zip((error,bytes)=>{
      if (error) throw error
      pending.push(bytes)
    })
    const flush = async () => {
      for (const chunk of pending) await out.writeFile(chunk,{signal})
      pending.length = 0
    }
    for (const item of items) {
      const file = new ZipPassThrough(item.name)
      zip.add(file)
      const input = await open(join(root,item.id))
      try {
        for await (const chunk of input.createReadStream({signal,highWaterMark:256*1024})) {
          file.push(chunk,false)
          await flush()
        }
      } finally { await input.close() }
      file.push(new Uint8Array(),true)
      await flush()
    }
    zip.end()
    await flush()
    return {id,name,size:(await out.stat()).size}
  } finally { await out.close() }
}

export function installFileDelivery(ctx,turns,prefs) {
  const allowed = agent => prefs.enabledForAgent(agent,'forms') || prefs.enabledForAgent(agent,'coding')
  const tool = {
    name:'relink_files',
    description:'用户索要文件时直接生成并在聊天交付，勿发地址。每项填文件名 name 和文本 content，或创造工作区相对路径 path（需编程工具）。支持文本、代码、docx（# 标题）、pptx（每页首行标题，单独一行 --- 分页，每页不超过400字10行）、xlsx（制表符分列）。多份自动提供 ZIP，archive 可指定压缩包名。',
    parameters:{type:'object',additionalProperties:false,required:['files'],properties:{
      files:{type:'array',minItems:1,maxItems:12,items:{type:'object',required:['name'],additionalProperties:false,
        properties:{name:{type:'string'},content:{type:'string'},path:{type:'string'}}}},
      archive:{type:'string'},
    }},
    output:{schema:{type:'object'},render:(_,result)=>[{type:'text',text:JSON.stringify(result)}]},
    async execute({files,archive},{agent,callId,signal}) {
      const turn = turns.get(agent)
      if (!callId || !turn?.requestId || !allowed(agent)) throw Error('当前对话未启用文件制作')
      if (!Array.isArray(files) || !files.length || files.length>12 ||
          files.some(f=>!validName(f?.name) || (f.path == null)===(f.content == null)) ||
          new Set(files.map(f=>f.name.toLowerCase())).size!==files.length ||
          (archive!=null && (!validName(archive) || !/\.zip$/i.test(archive))))
        return {error:'请检查文件名、重复文件或来源，最多 12 份'}
      const hasPath = files.some(f=>f.path!=null)
      const active = () => turns.get(agent)===turn && allowed(agent) &&
        (!hasPath || (turn.work && turn.role?.workRoot && prefs.enabledForAgent(agent,'coding')))
      if (!active()) return {error:'仅开启编程工具的创造工作区可交付已有文件'}
      const calls = turn.fileCalls ??= new Map()
      if (calls.has(callId)) return calls.get(callId)
      if (calls.size>=8) return {error:'本轮文件交付已达上限'}
      const task = (async()=>{
        const created = []
        try {
          signal.throwIfAborted()
          const root = home()
          await mkdir(root,{recursive:true,mode:0o700})
          const items = []
          let remaining = limit
          for (const file of files) {
            if (!active()) throw Error()
            const item = await createFile(turn,file,remaining,root,created,signal)
            remaining -= item.size
            items.push(item)
          }
          const zip = items.length>1 || archive ? await bundle(root,items,archive ?? '全部文件.zip',created,signal) : null
          signal.throwIfAborted()
          if (!active()) throw Error()
          const deliveries = turn.deliveries ??= new Map()
          const card = {type:'file',...(zip ?? items[0]),...(zip && {items})}
          deliveries.set(card.id,card)
          return {ok:true,message:'文件卡已提交，聊天自动展示。不要重复输出路径或链接。'}
        } catch (e) {
          await Promise.allSettled(created.map(path=>rm(path,{force:true})))
          signal.throwIfAborted()
          return {error:e.message==='extension'?'此格式请提交已有工作区文件，不能直接改扩展名':
            e.message==='slides'?'请缩短幻灯片标题及每页内容，检查空白页':'制作失败，请检查内容、工作区路径与大小（文本 512 KB，总计 128 MB）'}
        }
      })()
      calls.set(callId,task)
      return task
    }
  }
  return includeScopedTool(ctx.tools,tool,agent=>!!turns.get(agent)?.requestId && allowed(agent))
}

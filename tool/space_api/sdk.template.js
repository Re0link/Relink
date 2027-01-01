(() => {
  const pending = new Map()
  const streams = new Map()
  let serial = 0
  function call(method, args = {}) {
    return new Promise((resolve,reject) => {
      const id = ++serial
      const data = JSON.stringify({id,method,args})
      if (data.length > 262144) return reject(new Error('输入内容过长'))
      pending.set(id,{resolve,reject})
      try { chatPort.postMessage(data) }
      catch (error) { pending.delete(id); reject(error) }
    })
  }
  chatPort.onmessage = ({data}) => {
    const event = JSON.parse(data)
    if (event.safeArea) {
      const root = document.documentElement.style
      const edges = ['top', 'right', 'bottom', 'left']
      edges.forEach((edge, i) => {
        root.setProperty('--safe-area-inset-' + edge, event.safeArea[i] + 'px')
      })
      return
    }
    if (event.stream != null) {
      const receive = streams.get(event.stream)
      if (event.value.kind === 'removed') streams.delete(event.stream)
      if (receive) receive(event.value)
      return
    }
    if (event.id != null) {
      const job = pending.get(event.id)
      if (!job) return
      pending.delete(event.id)
      if (event.error) job.reject(new Error(event.error))
      else job.resolve(event.value)
    }
  }
  const ready = call('ready')
  const command = (name,args) => ready.then(() => call(name,args))

  async function readBlob(method,args) {
    const {handle,mime} = await command(method,args)
    const parts = []
    try {
      for (;;) {
        const chunk = await command('media.next',{handle})
        if (chunk.done) return new Blob(parts,{type:mime})
        const raw = atob(chunk.data)
        const bytes = new Uint8Array(raw.length)
        for(let i=0;i<raw.length;i++) bytes[i]=raw.charCodeAt(i)
        parts.push(bytes)
      }
    } catch(error) {
      await command('media.release',{handle}).catch(()=>{})
      throw error
    }
  }
  async function uploadBlob(method,{name,blob}) {
    if (!(blob instanceof Blob) || !blob.size || blob.size>20*1024*1024) throw new Error('请选择 20 MB 以内的非空附件')
    let handle
    try {
      for (let start=0;start<blob.size;start+=98304) {
        const bytes=new Uint8Array(await blob.slice(start,start+98304).arrayBuffer())
        let raw=''
        for(let i=0;i<bytes.length;i+=8192) raw+=String.fromCharCode(...bytes.subarray(i,i+8192))
        const last=start+bytes.length===blob.size
        const result=await command(method,{...(handle?{handle}:{name,mime:blob.type||'application/octet-stream'}),data:btoa(raw),last})
        if(last) return result
        handle=result.handle
      }
    } catch(error) {
      if(handle) await command('media.release',{handle}).catch(()=>{})
      throw error
    }
  }
  async function watch(method, args, receive) {
    if (typeof receive !== 'function') throw new TypeError('缺少事件回调')
    const stream = ++serial
    streams.set(stream, receive)
    try { await command(method, {...args, stream}) }
    catch (error) { streams.delete(stream); throw error }
    return async () => {
      if (streams.delete(stream)) await command('unsubscribe', {stream})
    }
  }
  window.space = Object.freeze({
    // GENERATED_METHODS
    ready,
    exit: () => command('exit'),
    back: () => command('exit'),
    openSidebar: () => command('openSidebar'),
    setNavigation: mode => command('setNavigation', {mode}),
    load: () => command('load'),
    save: value => command('save',{value}),
  })
})()

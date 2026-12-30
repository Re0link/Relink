(() => {
  const pending = new Map()
  let serial = 0
  function call(method, args = {}) {
    return new Promise((resolve,reject) => {
      const id = ++serial
      const data = JSON.stringify({id,method,args})
      if (data.length > 262144) return reject(new Error('输入内容过长'))
      pending.set(id,{resolve,reject})
      chatPort.postMessage(data)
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

  window.space = Object.freeze({
    ready,
    exit: () => command('exit'),
    back: () => command('exit'),
    openSidebar: () => command('openSidebar'),
    setNavigation: mode => command('setNavigation', {mode}),
    load: () => command('load'),
    save: value => command('save',{value}),
  })
})()

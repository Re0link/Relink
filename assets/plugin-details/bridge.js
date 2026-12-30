(() => {
  const pending = new Map()
  let serial = 0
  function request(method, args = {}) {
    return new Promise((resolve, reject) => {
      const id = ++serial
      const message = JSON.stringify({id, method, args})
      if (message.length > 262144) throw Error('Request too large')
      pending.set(id, {resolve, reject})
      chatPort.postMessage(message)
    })
  }
  chatPort.onmessage = ({data}) => {
    const event = JSON.parse(data)
    if (event.dismissMenu) {
      window.dispatchEvent(new Event('dismissMenu'))
      return
    }
    const {id, value, error} = event
    const reply = pending.get(id)
    if (!reply) return
    pending.delete(id)
    if (error) reply.reject(Error(error))
    else reply.resolve(value)
  }
  const ready = request('ready')
  window.pluginSettings = Object.freeze({
    ready,
    load: () => ready.then(() => request('load')),
    save: value => ready.then(() => request('save', {value})),
  })
  window.detailRequest = request
})()

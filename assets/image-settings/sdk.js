(() => {
  const jobs = new Map()
  let id = 0
  function request(method, args = {}) {
    return new Promise((resolve, reject) => {
      const data = JSON.stringify({id: ++id, method, args})
      if (data.length > 8192) return reject(new Error('配置过长'))
      jobs.set(id, {resolve, reject})
      chatPort.postMessage(data)
    })
  }
  chatPort.onmessage = ({data}) => {
    const event = JSON.parse(data)
    const job = jobs.get(event.id)
    if (!job) return
    jobs.delete(event.id)
    if (event.error) job.reject(new Error(event.error))
    else job.resolve(event.value)
  }
  const fields = ['label', 'baseURL', 'model', 'size', 'steps']
  const ready = Promise.all([
    request('ready'),
    new Promise(done => document.addEventListener('DOMContentLoaded', done, {once:true})),
  ]).then(([state]) => {
    document.documentElement.dataset.theme = state.dark ? 'dark' : 'light'
    for (const form of document.forms) {
      for (const name of fields) {
        const input = form.elements.namedItem(name)
        if (!input) continue
        if (state[name] != null && state[name] !== '') input.value = state[name]
        if (name === 'baseURL' && state.hasKey) input.readOnly = true
      }
    }
    return Object.freeze(state)
  })
  async function review(values) {
    await ready
    const data = {}
    for (const name of fields) if (values[name] != null) data[name] = String(values[name])
    return request('review', data)
  }
  document.addEventListener('submit', event => {
    if (event.defaultPrevented) return
    event.preventDefault()
    const data = Object.fromEntries(new FormData(event.target))
    review(data).catch(() => {})
  })
  window.imageSettings = Object.freeze({ready, review})
})()

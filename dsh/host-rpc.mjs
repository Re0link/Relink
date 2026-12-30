// DSH's shared /api interceptor belongs to Typert. Product extensions register
// exact owner-only Fetch routes alongside it through the official connection.
export function registerRelinkRpc(connection, endpoint, handle) {
  return connection.fetch.register({
    path: `/api/${endpoint}`,
    methods: ['POST'],
    requestBody: 'buffered',
    async fetch(request) {
      let envelope
      try { envelope = await request.json() } catch { return new Response(null, { status: 400 }) }
      if (envelope?.type !== 'client-request' || envelope.method !== endpoint || typeof envelope.rpcId !== 'string') {
        return new Response(null, { status: 400 })
      }
      const result = await handle(envelope.payload?.args, request.signal)
      return Response.json({ type: 'server-response', rpcId: envelope.rpcId, result }, {
        headers: { 'cache-control': 'no-store' },
      })
    },
  })
}

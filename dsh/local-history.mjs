import { Context } from '@deepseek-ai/cordis'
import * as persistence from '@deepseek-ai/dsh-session-persistence-jsonl'
import { readColdSessionLog } from '@deepseek-ai/dsh-session-query'
import { join } from 'node:path'
import { openChatMirror } from './chat-mirror.mjs'
import { paginate, pageRecords } from './lib/dsh-headless.mjs'

export async function readLocalHistory(root, sessionIds) {
  const context = new Context()
  const mounted = context.plugin(persistence, { root, compression: 'zstd' })
  try {
    await mounted
    return await Promise.all(sessionIds.map(async sessionId => {
      if (!/^[\w.:-]{1,200}$/.test(sessionId) || sessionId === '.' || sessionId === '..') return null
      try {
        const { header, events } = await readColdSessionLog(context.sessionPersistence, sessionId)
        if (header.origin === 'subagent') return null
        const cursor = events.length - 1
        const mirror = await openChatMirror(sessionId, {
          session: {
            async *follow({ maxMessages, turnWindow }, signal) {
              const page = paginate(events, undefined, maxMessages, cursor, turnWindow)
              yield {
                type: 'snapshot', header, cursor, records: pageRecords(page.events),
                hasMore: page.hasMore, projections: { asOfSeq: cursor, values: {} },
                assistantStream: { revision: 0 },
              }
              await new Promise(resolve => {
                if (signal.aborted) resolve()
                else signal.addEventListener('abort', resolve, { once: true })
              })
            },
          },
        })
        try {
          return await mirror.read(null, undefined, false)
        } finally {
          await mirror.close()
        }
      } catch (error) {
        console.error('Relink local history:', error.code ?? error.name)
        return null
      }
    }))
  } finally {
    await mounted.dispose()
  }
}

if (process.env.DSH_HOME && process.argv[2] === '--read') {
  const snapshots = await readLocalHistory(join(process.env.DSH_HOME, 'sessions'), process.argv.slice(3))
  console.log('RELINK_DSH_HISTORY ' + JSON.stringify(snapshots))
}

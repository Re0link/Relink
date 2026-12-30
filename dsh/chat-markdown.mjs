import { IncrementalMarkdownParser, parseGfm, parseGfmWithMath } from './lib/dsh-headless.mjs'
import { appendTextField } from './text-delta.mjs'

function renderBlock({ key, node }) {
  function pack({ position, children, ...fields }) {
    return children ? { ...fields, children: children.map(pack) } : fields
  }
  return { key, ...pack(node) }
}

function compactBlock(node, previous) {
  if (node.type !== previous?.type) return node
  const value = appendTextField(node, previous, 'value')
  if (!node.children || !previous.children) return value
  return { ...value, children: node.children.map((child, index) => compactBlock(child, previous.children[index])) }
}

export class ChatMarkdown {
  #documents = new Map()

  remove(key) { this.#documents.delete(key) }

  update(node) {
    if (node.kind !== 'assistant-step' || node.visibility !== 'visible') {
      return this.#documents.delete(node.key) ? [] : undefined
    }
    let documents = this.#documents.get(node.key)
    if (documents === undefined) this.#documents.set(node.key, documents = new Map())
    const streaming = node.data.status === 'running'
    const changes = []
    for (const [index, block] of node.data.blocks.entries()) {
      if (block.kind !== 'text') continue
      const text = block.text
      let doc = documents.get(index)
      if (doc?.text === text && doc.streaming === streaming) continue
      if (!doc) {
        doc = { parser: new IncrementalMarkdownParser(parseGfm), frozen: [], tail: [], generation: -1 }
        documents.set(index, doc)
      }
      // The Markdown tail can itself be one very long paragraph or code fence.
      // Compact its text leaves too, or the AST would still resend the body.
      const before = new Map(doc.tail.map(block => [block.key, block]))
      let retain = 0
      if (streaming) {
        if (doc.text !== undefined && !doc.streaming) doc.parser = new IncrementalMarkdownParser(parseGfm)
        const { frozen, tail, generation } = doc.parser.update(text)
        retain = generation === doc.generation ? doc.frozen.length : 0
        if (!retain) doc.frozen = []
        const next = frozen.slice(retain).map(renderBlock)
        doc.frozen.push(...next)
        doc.tail = tail.map(renderBlock)
        doc.generation = generation
        const blocks = [...next, ...doc.tail].map(block => compactBlock(block, before.get(block.key)))
        changes.push({ index, retain, blocks })
      } else {
        doc.frozen = []
        doc.tail = parseGfmWithMath(text).children.map((node, i) => renderBlock({ node, key: node.position?.start.offset ?? -i - 1 }))
        doc.parser = undefined
        doc.generation = -1
        changes.push({ index, retain, blocks: doc.tail })
      }
      doc.text = text
      doc.streaming = streaming
    }
    for (const index of documents.keys()) {
      if (node.data.blocks[index]?.kind === 'text') continue
      documents.delete(index)
      changes.push({ index, retain: 0, blocks: [] })
    }
    return changes.length ? changes : undefined
  }

  snapshot() {
    return Object.fromEntries([...this.#documents].map(([key, documents]) => [key,
      [...documents].map(([index, doc]) => ({ index, retain: 0, blocks: [...doc.frozen, ...doc.tail] })),
    ]))
  }
}

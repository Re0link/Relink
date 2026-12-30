/** Keep the original string on replacement, and an exact UTF-16 prefix length on append. */
export function appendTextField(next, previous, field) {
  const before = previous?.[field]
  const text = next[field]
  if (typeof before !== 'string' || !before.length || typeof text !== 'string' || !text.startsWith(before)) return next
  return { ...next, [field]: { retain: before.length, append: text.slice(before.length) } }
}

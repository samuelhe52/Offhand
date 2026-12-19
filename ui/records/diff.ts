export function normalize(text: string) {
  return text.replace(/\r\n?/g, '\n').trim()
}

// Latin words stay readable; Chinese edits are shown character by character.
const token = /[\p{Script=Latin}\p{M}\p{N}]+|\s+|./gu

export function changes(raw: string, corrected: string) {
  if (raw === corrected) return {parts: [{same: raw, removed: '', added: ''}], count: 0}
  const before = raw.match(token) ?? []
  const after = corrected.match(token) ?? []
  let start = 0
  let endA = before.length
  let endB = after.length
  while (start < endA && before[start] === after[start]) start++
  while (endA > start && endB > start && before[endA - 1] === after[endB - 1]) { endA--; endB-- }

  const parts: {same: string; removed: string; added: string}[] = []
  let count = 0
  let from = 0
  let i = start
  let j = start
  function edit(toA: number, toB: number) {
    parts.push({same: before.slice(from, i).join(''), removed: before.slice(i, toA).join(''), added: after.slice(j, toB).join('')})
    count++
    from = i = toA
    j = toB
  }

  // Bound the LCS work when a whole long recording is replaced. Its changed
  // middle is then displayed as a single replacement, still with both texts.
  const rows = endA - start + 1
  const stride = endB - start + 1
  if (rows > 1 && stride > 1 && rows * stride <= 250_000) {
    const lengths = new Uint16Array(rows * stride)
    for (let a = endA - 1; a >= start; --a) {
      for (let b = endB - 1; b >= start; --b) {
        const k = (a - start) * stride + b - start
        lengths[k] = before[a] === after[b] ? 1 + lengths[k + stride + 1] : Math.max(lengths[k + stride], lengths[k + 1])
      }
    }
    while (i < endA && j < endB) {
      if (before[i] === after[j]) { i++; j++; continue }
      let a = i
      let b = j
      while (a < endA && b < endB && before[a] !== after[b]) {
        const k = (a - start) * stride + b - start
        if (lengths[k + stride] >= lengths[k + 1]) a++
        else b++
      }
      edit(a, b)
    }
  }
  if (i !== endA || j !== endB) edit(endA, endB)
  if (from < before.length) parts.push({same: before.slice(from).join(''), removed: '', added: ''})
  return {parts, count}
}

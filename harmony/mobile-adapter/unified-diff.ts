type DiffOp = {
  kind: 'equal' | 'delete' | 'insert'
  oldIndex: number
  newIndex: number
  line: string
}

function splitDiffLines(content: string): string[] {
  if (!content) {
    return []
  }
  const normalized = content.replace(/\r\n/g, '\n')
  const lines = normalized.split('\n')
  if (lines.length > 0 && lines.at(-1) === '') {
    lines.pop()
  }
  return lines
}

function computeMyersOps(
  oldLines: readonly string[],
  newLines: readonly string[],
  oldOffset: number,
  newOffset: number
): DiffOp[] {
  const n = oldLines.length
  const m = newLines.length
  const maxD = Math.min(n + m, 1500)
  const vOffset = maxD
  const v = new Int32Array(2 * maxD + 1)
  const trace: Int32Array[] = []

  let foundD = -1
  for (let d = 0; d <= maxD; d++) {
    trace.push(v.slice())
    for (let k = -d; k <= d; k += 2) {
      let x =
        k === -d || (k !== d && v[vOffset + k - 1] < v[vOffset + k + 1])
          ? v[vOffset + k + 1]
          : v[vOffset + k - 1] + 1
      let y = x - k
      while (x < n && y < m && oldLines[x] === newLines[y]) {
        x++
        y++
      }
      v[vOffset + k] = x
      if (x >= n && y >= m) {
        foundD = d
        break
      }
    }
    if (foundD !== -1) {
      break
    }
  }

  if (foundD === -1) {
    const fallback: DiffOp[] = []
    for (let i = 0; i < n; i++) {
      fallback.push({
        kind: 'delete',
        oldIndex: oldOffset + i,
        newIndex: newOffset,
        line: oldLines[i]
      })
    }
    for (let j = 0; j < m; j++) {
      fallback.push({
        kind: 'insert',
        oldIndex: oldOffset + n,
        newIndex: newOffset + j,
        line: newLines[j]
      })
    }
    return fallback
  }

  const reversed: DiffOp[] = []
  let x = n
  let y = m
  for (let d = foundD; d > 0; d--) {
    const prevV = trace[d]
    const k = x - y
    const prevK =
      k === -d || (k !== d && prevV[vOffset + k - 1] < prevV[vOffset + k + 1]) ? k + 1 : k - 1
    const prevX = prevV[vOffset + prevK]
    const prevY = prevX - prevK
    while (x > prevX && y > prevY) {
      x--
      y--
      reversed.push({
        kind: 'equal',
        oldIndex: oldOffset + x,
        newIndex: newOffset + y,
        line: oldLines[x]
      })
    }
    if (x === prevX) {
      y--
      reversed.push({
        kind: 'insert',
        oldIndex: oldOffset + x,
        newIndex: newOffset + y,
        line: newLines[y]
      })
    } else {
      x--
      reversed.push({
        kind: 'delete',
        oldIndex: oldOffset + x,
        newIndex: newOffset + y,
        line: oldLines[x]
      })
    }
  }
  while (x > 0 && y > 0) {
    x--
    y--
    reversed.push({
      kind: 'equal',
      oldIndex: oldOffset + x,
      newIndex: newOffset + y,
      line: oldLines[x]
    })
  }
  reversed.reverse()
  return reversed
}

export function computeUnifiedDiffLines(
  originalContent: string,
  modifiedContent: string,
  contextLines = 3
): string[] {
  if (originalContent === modifiedContent) {
    return []
  }
  const oldLines = splitDiffLines(originalContent)
  const newLines = splitDiffLines(modifiedContent)
  if (oldLines.length === 0 && newLines.length === 0) {
    return []
  }

  let prefix = 0
  while (
    prefix < oldLines.length &&
    prefix < newLines.length &&
    oldLines[prefix] === newLines[prefix]
  ) {
    prefix++
  }

  let suffix = 0
  while (
    suffix < oldLines.length - prefix &&
    suffix < newLines.length - prefix &&
    oldLines[oldLines.length - 1 - suffix] === newLines[newLines.length - 1 - suffix]
  ) {
    suffix++
  }

  const ops: DiffOp[] = []
  for (let i = 0; i < prefix; i++) {
    ops.push({ kind: 'equal', oldIndex: i, newIndex: i, line: oldLines[i] })
  }
  const midOld = oldLines.slice(prefix, oldLines.length - suffix)
  const midNew = newLines.slice(prefix, newLines.length - suffix)
  if (midOld.length > 0 || midNew.length > 0) {
    for (const op of computeMyersOps(midOld, midNew, prefix, prefix)) {
      ops.push(op)
    }
  }
  const oldSuffixStart = oldLines.length - suffix
  const newSuffixStart = newLines.length - suffix
  for (let i = 0; i < suffix; i++) {
    ops.push({
      kind: 'equal',
      oldIndex: oldSuffixStart + i,
      newIndex: newSuffixStart + i,
      line: oldLines[oldSuffixStart + i]
    })
  }

  const ctx = Math.max(0, Math.floor(contextLines))
  const changeIndices: number[] = []
  for (let i = 0; i < ops.length; i++) {
    if (ops[i].kind !== 'equal') {
      changeIndices.push(i)
    }
  }
  if (changeIndices.length === 0) {
    return []
  }

  const hunks: { start: number; end: number }[] = []
  for (const idx of changeIndices) {
    const start = Math.max(0, idx - ctx)
    const end = Math.min(ops.length - 1, idx + ctx)
    const last = hunks.at(-1)
    if (last && start <= last.end + 1) {
      last.end = Math.max(last.end, end)
    } else {
      hunks.push({ start, end })
    }
  }

  const out: string[] = []
  for (const hunk of hunks) {
    const slice = ops.slice(hunk.start, hunk.end + 1)
    let oldCount = 0
    let newCount = 0
    let firstOld = -1
    let firstNew = -1
    for (const op of slice) {
      if (op.kind !== 'insert') {
        if (firstOld === -1) {
          firstOld = op.oldIndex
        }
        oldCount++
      }
      if (op.kind !== 'delete') {
        if (firstNew === -1) {
          firstNew = op.newIndex
        }
        newCount++
      }
    }
    const oldStart = oldCount === 0 ? (slice[0]?.oldIndex ?? 0) : firstOld + 1
    const newStart = newCount === 0 ? (slice[0]?.newIndex ?? 0) : firstNew + 1
    out.push(`@@ -${oldStart},${oldCount} +${newStart},${newCount} @@`)
    for (const op of slice) {
      const prefixChar = op.kind === 'insert' ? '+' : op.kind === 'delete' ? '-' : ' '
      out.push(`${prefixChar}${op.line}`)
    }
  }
  return out
}

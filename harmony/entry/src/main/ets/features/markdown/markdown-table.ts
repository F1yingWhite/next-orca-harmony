import { parseInlineMarkdown } from './markdown-inline'
import type { MdTableAlignment, MdTableData, MdTableMetrics } from './markdown-inline'

export function hasUnescapedPipe(line: string): boolean {
  for (let i = 0; i < line.length; i++) {
    if (line[i] === '\\') {
      i++
      continue
    }
    if (line[i] === '|') {
      return true
    }
  }
  return false
}

function hasUnescapedTrailingPipe(trimmed: string): boolean {
  if (!trimmed.endsWith('|')) {
    return false
  }
  let backslashes = 0
  for (let i = trimmed.length - 2; i >= 0 && trimmed[i] === '\\'; i--) {
    backslashes++
  }
  return backslashes % 2 === 0
}

export function splitTableRow(line: string): string[] {
  const trimmed = line.trim()
  if (!trimmed) {
    return []
  }
  const cells: string[] = []
  let current = ''
  let i = trimmed[0] === '|' ? 1 : 0
  let inCode = false
  let codeTicks = 0

  while (i < trimmed.length) {
    const ch = trimmed[i]
    if (ch === '\\' && i + 1 < trimmed.length && trimmed[i + 1] === '|') {
      current += '|'
      i += 2
      continue
    }
    if (ch === '`') {
      let tickRun = 1
      while (i + tickRun < trimmed.length && trimmed[i + tickRun] === '`') {
        tickRun++
      }
      if (!inCode) {
        const closeNeedle = '`'.repeat(tickRun)
        if (trimmed.includes(closeNeedle, i + tickRun)) {
          inCode = true
          codeTicks = tickRun
        }
      } else if (tickRun === codeTicks) {
        inCode = false
        codeTicks = 0
      }
      current += trimmed.slice(i, i + tickRun)
      i += tickRun
      continue
    }
    if (ch === '|' && !inCode) {
      cells.push(current.trim())
      current = ''
      i++
      continue
    }
    current += ch
    i++
  }

  if (!hasUnescapedTrailingPipe(trimmed) || current.trim().length > 0) {
    cells.push(current.trim())
  }
  return cells
}

export function parseTableSeparatorRow(
  line: string,
  expectedCols: number
): MdTableAlignment[] | null {
  if (!hasUnescapedPipe(line) || expectedCols <= 0) {
    return null
  }
  const cells = splitTableRow(line)
  if (cells.length === 0) {
    return null
  }
  const alignments: MdTableAlignment[] = []
  for (let i = 0; i < cells.length; i++) {
    const cell = cells[i]
    if (!/^:?-+:?$/.test(cell)) {
      return null
    }
    const startsColon = cell.startsWith(':')
    const endsColon = cell.endsWith(':')
    if (startsColon && endsColon) {
      alignments.push('center')
    } else if (endsColon) {
      alignments.push('right')
    } else {
      alignments.push('left')
    }
  }
  while (alignments.length < expectedCols) {
    alignments.push('left')
  }
  return alignments.slice(0, expectedCols)
}

function estimateCharWidthUnits(code: number, isMono: boolean): number {
  if (
    (code >= 0x1100 && code <= 0x115f) ||
    (code >= 0x2e80 && code <= 0xa4cf) ||
    (code >= 0xac00 && code <= 0xd7a3) ||
    (code >= 0xf900 && code <= 0xfaff) ||
    (code >= 0xfe10 && code <= 0xfe6f) ||
    (code >= 0xff00 && code <= 0xff60) ||
    (code >= 0xffe0 && code <= 0xffe6) ||
    code >= 0x1f300
  ) {
    return 1.05
  }
  if (isMono) {
    return 0.64
  }
  if (code === 32) {
    return 0.32
  }
  if (
    code === 105 ||
    code === 108 ||
    code === 73 ||
    code === 46 ||
    code === 44 ||
    code === 58 ||
    code === 59 ||
    code === 33 ||
    code === 124 ||
    code === 39
  ) {
    return 0.36
  }
  if (code >= 65 && code <= 90) {
    return 0.68
  }
  return 0.58
}

function estimateCellMaxLineWidth(raw: string, fontSize: number, isHeader: boolean): number {
  const spans = parseInlineMarkdown(raw)
  let maxLinePx = 0
  let currentLinePx = 0
  for (let s = 0; s < spans.length; s++) {
    const span = spans[s]
    const isMono = span.kind === 'code'
    const isBold = isHeader || span.kind === 'bold' || span.bold === true
    const spanFontSize = isMono ? Math.max(12, fontSize - 1) : fontSize
    const weightFactor = isBold ? 1.06 : 1
    const text = span.text
    for (let i = 0; i < text.length; i++) {
      if (text[i] === '\n') {
        if (currentLinePx > maxLinePx) {
          maxLinePx = currentLinePx
        }
        currentLinePx = 0
        continue
      }
      const code = text.codePointAt(i) ?? text.charCodeAt(i)
      if (code > 0xffff) {
        i++
      }
      currentLinePx += estimateCharWidthUnits(code, isMono) * spanFontSize * weightFactor
    }
  }
  if (currentLinePx > maxLinePx) {
    maxLinePx = currentLinePx
  }
  return maxLinePx
}

export function computeTableColumnWidths(tableData: MdTableData, fontSize: number): number[] {
  const cellFontSize = Math.max(12, fontSize - 1)
  const minColWidth = Math.max(56, Math.round(cellFontSize * 4.5))
  const maxColWidth = Math.max(180, Math.round(cellFontSize * 16.5))
  const horizontalChrome = 30
  const colCount = tableData.headers.length
  const widths: number[] = []
  for (let colIdx = 0; colIdx < colCount; colIdx++) {
    let maxContentPx = estimateCellMaxLineWidth(tableData.headers[colIdx] ?? '', cellFontSize, true)
    for (let rowIdx = 0; rowIdx < tableData.rows.length; rowIdx++) {
      const row = tableData.rows[rowIdx]
      const cellText = colIdx < row.length ? row[colIdx] : ''
      const cellPx = estimateCellMaxLineWidth(cellText, cellFontSize, false)
      if (cellPx > maxContentPx) {
        maxContentPx = cellPx
      }
    }
    const desired = Math.ceil(maxContentPx + horizontalChrome)
    widths.push(Math.max(minColWidth, Math.min(maxColWidth, desired)))
  }
  return widths
}

export function computeTableLayoutMetrics(
  tableData: MdTableData,
  fontSize: number
): MdTableMetrics {
  const colWidths = computeTableColumnWidths(tableData, fontSize)
  let totalWidth = 0
  for (let i = 0; i < colWidths.length; i++) {
    totalWidth += colWidths[i]
  }
  return { colWidths, totalWidth }
}

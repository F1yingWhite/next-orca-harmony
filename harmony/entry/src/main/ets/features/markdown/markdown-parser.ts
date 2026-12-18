import type { MdBlock, MdListItem } from './markdown-inline'
import { hasUnescapedPipe, parseTableSeparatorRow, splitTableRow } from './markdown-table'

export {
  computeListBulletMarkerWidth,
  computeListItemStartPadding,
  computeListOrderedMarkerWidth,
  parseInlineMarkdown
} from './markdown-inline'
export type {
  MdBlock,
  MdInlineSpan,
  MdInlineSpanKind,
  MdListItem,
  MdTableAlignment,
  MdTableData,
  MdTableMetrics
} from './markdown-inline'
export {
  computeTableColumnWidths,
  computeTableLayoutMetrics,
  parseTableSeparatorRow,
  splitTableRow
} from './markdown-table'

function hashSignature(input: string): string {
  let h = 0x811c9dc5
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return `${input.length}:${(h >>> 0).toString(36)}`
}

function leadingIndentColumns(line: string): number {
  let cols = 0
  for (let i = 0; i < line.length; i++) {
    if (line[i] === ' ') {
      cols += 1
    } else if (line[i] === '\t') {
      cols += 2
    } else {
      break
    }
  }
  return cols
}

function parseListLine(line: string): MdListItem | null {
  const unorderedMatch = line.match(/^([ \t]*)[-*+]\s+(.*)$/)
  if (unorderedMatch) {
    const indent = Math.min(3, Math.floor(leadingIndentColumns(unorderedMatch[1]) / 2))
    const body = unorderedMatch[2]
    const taskMatch = body.match(/^\[([ xX])\]\s+(.*)$/)
    if (taskMatch) {
      return {
        text: taskMatch[2],
        indent,
        marker: '',
        ordered: false,
        taskState: taskMatch[1].toLowerCase() === 'x' ? 'done' : 'todo'
      }
    }
    const bullet = indent === 0 ? '•' : indent === 1 ? '◦' : '▪'
    return { text: body, indent, marker: bullet, ordered: false, taskState: '' }
  }
  const orderedMatch = line.match(/^([ \t]*)(\d+)\.\s+(.*)$/)
  if (orderedMatch) {
    const indent = Math.min(3, Math.floor(leadingIndentColumns(orderedMatch[1]) / 2))
    return {
      text: orderedMatch[3],
      indent,
      marker: `${orderedMatch[2]}.`,
      ordered: true,
      taskState: ''
    }
  }
  return null
}

function isHorizontalRuleLine(line: string): boolean {
  return /^\s*(\*{3,}|-{3,}|_{3,})\s*$/.test(line) || /^\s*<hr\s*\/?>\s*$/i.test(line)
}

function isBlockStartLine(lines: string[], idx: number): boolean {
  const line = lines[idx]
  if (
    /^\s*(`{3,})/.test(line) ||
    /^(#{1,6})\s+/.test(line) ||
    /^>\s?/.test(line) ||
    isHorizontalRuleLine(line) ||
    parseListLine(line) !== null
  ) {
    return true
  }
  if (hasUnescapedPipe(line) && idx + 1 < lines.length) {
    const headers = splitTableRow(line)
    if (parseTableSeparatorRow(lines[idx + 1], headers.length) !== null) {
      return true
    }
  }
  return false
}

export function parseMarkdownBlocks(raw: string): MdBlock[] {
  const blocks: MdBlock[] = []
  const lines = raw.replace(/\r\n/g, '\n').split('\n')
  let i = 0
  while (i < lines.length) {
    const line = lines[i]
    if (/^\s*$/.test(line)) {
      i++
      continue
    }

    const fenceMatch = line.match(/^([ \t]*)(`{3,})([A-Za-z0-9_+.-]*).*$/)
    if (fenceMatch) {
      const fenceTicks = fenceMatch[2]
      const lang = fenceMatch[3] ?? ''
      const closeFenceRegex = new RegExp(`^\\s*\`{${fenceTicks.length},}\\s*$`)
      const codeLines: string[] = []
      i++
      while (i < lines.length && !closeFenceRegex.test(lines[i])) {
        codeLines.push(lines[i])
        i++
      }
      if (i < lines.length) {
        i++
      }
      const codeText = codeLines.join('\n')
      blocks.push({
        kind: 'code',
        level: 0,
        text: codeText,
        language: lang,
        ordered: false,
        items: [],
        listItems: [],
        signature: hashSignature(`${lang}\u0000${codeText}`)
      })
      continue
    }

    const headingMatch = line.match(/^(#{1,6})\s+(.+)$/)
    if (headingMatch) {
      const level = headingMatch[1].length
      const headingText = headingMatch[2].trim()
      blocks.push({
        kind: 'heading',
        level,
        text: headingText,
        language: '',
        ordered: false,
        items: [],
        listItems: [],
        signature: hashSignature(`${level}\u0000${headingText}`)
      })
      i++
      continue
    }

    if (isHorizontalRuleLine(line)) {
      blocks.push({
        kind: 'hr',
        level: 0,
        text: '',
        language: '',
        ordered: false,
        items: [],
        listItems: [],
        signature: 'hr'
      })
      i++
      continue
    }

    if (/^>\s?/.test(line)) {
      const qLines: string[] = []
      while (i < lines.length && /^>\s?/.test(lines[i])) {
        qLines.push(lines[i].replace(/^>\s?/, ''))
        i++
      }
      const qText = qLines.join('\n')
      blocks.push({
        kind: 'quote',
        level: 0,
        text: qText,
        language: '',
        ordered: false,
        items: qLines,
        listItems: [],
        signature: hashSignature(qText)
      })
      continue
    }

    if (hasUnescapedPipe(line) && i + 1 < lines.length) {
      const headers = splitTableRow(line)
      const alignments = parseTableSeparatorRow(lines[i + 1], headers.length)
      if (headers.length > 0 && alignments !== null) {
        i += 2
        const rows: string[][] = []
        while (i < lines.length && hasUnescapedPipe(lines[i]) && !/^\s*$/.test(lines[i])) {
          rows.push(splitTableRow(lines[i]))
          i++
        }
        const sigParts: string[] = [headers.join('\u0001'), alignments.join(',')]
        for (let r = 0; r < rows.length; r++) {
          sigParts.push(rows[r].join('\u0001'))
        }
        blocks.push({
          kind: 'table',
          level: 0,
          text: '',
          language: '',
          ordered: false,
          items: [],
          listItems: [],
          table: { headers, alignments, rows },
          signature: hashSignature(sigParts.join('\u0002'))
        })
        continue
      }
    }

    const firstListItem = parseListLine(line)
    if (firstListItem !== null) {
      const listItems: MdListItem[] = [firstListItem]
      const items: string[] = [firstListItem.text]
      i++
      while (i < lines.length) {
        if (/^\s*$/.test(lines[i])) {
          let look = i + 1
          while (look < lines.length && /^\s*$/.test(lines[look])) {
            look++
          }
          if (look < lines.length && parseListLine(lines[look]) !== null) {
            i = look
            continue
          }
          if (
            look < lines.length &&
            /^(?: {2,}|\t)/.test(lines[look]) &&
            !isBlockStartLine(lines, look)
          ) {
            const lastItemIdx = listItems.length - 1
            const prevItem = lastItemIdx >= 0 ? listItems[lastItemIdx] : undefined
            if (prevItem) {
              prevItem.text = `${prevItem.text}\n\n${lines[look].trim()}`
              items[lastItemIdx] = prevItem.text
            }
            i = look + 1
            continue
          }
          break
        }
        const nextItem = parseListLine(lines[i])
        if (nextItem !== null) {
          listItems.push(nextItem)
          items.push(nextItem.text)
          i++
          continue
        }
        if (/^(?: {2,}|\t)/.test(lines[i]) && !isBlockStartLine(lines, i)) {
          const lastItemIdx = listItems.length - 1
          const prevItem = lastItemIdx >= 0 ? listItems[lastItemIdx] : undefined
          if (prevItem) {
            prevItem.text = `${prevItem.text}\n${lines[i].trim()}`
            items[lastItemIdx] = prevItem.text
          }
          i++
          continue
        }
        break
      }
      const sigParts: string[] = []
      for (let li = 0; li < listItems.length; li++) {
        const entry = listItems[li]
        sigParts.push(`${entry.indent}:${entry.marker}:${entry.taskState}:${entry.text}`)
      }
      blocks.push({
        kind: 'list',
        level: 0,
        text: '',
        language: '',
        ordered: firstListItem.ordered,
        items,
        listItems,
        signature: hashSignature(sigParts.join('\u0001'))
      })
      continue
    }

    const pLines: string[] = [line]
    i++
    while (i < lines.length && !/^\s*$/.test(lines[i]) && !isBlockStartLine(lines, i)) {
      pLines.push(lines[i])
      i++
    }
    const pText = pLines.join('\n')
    blocks.push({
      kind: 'paragraph',
      level: 0,
      text: pText,
      language: '',
      ordered: false,
      items: [],
      listItems: [],
      signature: hashSignature(pText)
    })
  }
  return blocks
}

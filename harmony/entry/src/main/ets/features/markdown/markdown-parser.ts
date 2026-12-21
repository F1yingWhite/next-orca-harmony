import { finalizeListItem, parseListLineRaw } from './markdown-inline'
import type { MdBlock, MdListItem } from './markdown-inline'
import { hasUnescapedPipe, parseTableSeparatorRow, splitTableRow } from './markdown-table'
import {
  MARKDOWN_VISUAL_MAX_PER_MESSAGE,
  parseMarkdownVisualDirectiveLine
} from './markdown-visuals'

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
  MdTableMetrics,
  MdVisualData
} from './markdown-inline'
export {
  computeTableColumnWidths,
  computeTableLayoutMetrics,
  parseTableSeparatorRow,
  splitTableRow
} from './markdown-table'
export {
  hasMarkdownVisualDirective,
  MARKDOWN_VISUAL_MAX_PER_MESSAGE,
  parseMarkdownVisualDirectiveLine,
  splitMarkdownVisualSegments
} from './markdown-visuals'
export type { MarkdownVisualSegment } from './markdown-visuals'

function hashSignature(input: string): string {
  let h = 0x811c9dc5
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return `${input.length}:${(h >>> 0).toString(36)}`
}

function makeMdBlock(kind: MdBlock['kind'], signature: string, extra?: Partial<MdBlock>): MdBlock {
  return {
    kind,
    level: extra?.level ?? 0,
    text: extra?.text ?? '',
    language: extra?.language ?? '',
    ordered: extra?.ordered ?? false,
    items: extra?.items ?? [],
    listItems: extra?.listItems ?? [],
    table: extra?.table,
    visual: extra?.visual,
    signature
  }
}

function isHorizontalRuleLine(line: string): boolean {
  return /^\s*(\*{3,}|-{3,}|_{3,})\s*$/.test(line) || /^\s*<hr\s*\/?>\s*$/i.test(line)
}

function isBlockStartLine(
  lines: string[],
  idx: number,
  enableVisuals: boolean,
  visualCount: number
): boolean {
  const line = lines[idx]
  if (
    /^\s*(`{3,}|~{3,})/.test(line) ||
    /^(#{1,6})\s+/.test(line) ||
    /^>\s?/.test(line) ||
    isHorizontalRuleLine(line) ||
    parseListLineRaw(line) !== null
  ) {
    return true
  }
  if (
    enableVisuals &&
    visualCount < MARKDOWN_VISUAL_MAX_PER_MESSAGE &&
    parseMarkdownVisualDirectiveLine(line) !== null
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

export function parseMarkdownBlocks(raw: string, enableVisuals: boolean = false): MdBlock[] {
  const blocks: MdBlock[] = []
  const lines = raw.replace(/\r\n/g, '\n').split('\n')
  let i = 0
  let visualCount = 0
  while (i < lines.length) {
    const line = lines[i]
    if (/^\s*$/.test(line)) {
      i++
      continue
    }

    const fenceMatch = line.match(/^([ \t]*)(`{3,}|~{3,})([A-Za-z0-9_+.-]*).*$/)
    if (fenceMatch) {
      const fenceToken = fenceMatch[2]
      const fenceChar = fenceToken[0]
      const lang = fenceMatch[3] ?? ''
      const closeFenceRegex = new RegExp(`^\\s*\\${fenceChar}{${fenceToken.length},}\\s*$`)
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
      blocks.push(
        makeMdBlock('code', hashSignature(`${lang}\u0000${codeText}`), {
          text: codeText,
          language: lang
        })
      )
      continue
    }

    if (enableVisuals && visualCount < MARKDOWN_VISUAL_MAX_PER_MESSAGE) {
      const visual = parseMarkdownVisualDirectiveLine(line)
      if (visual !== null) {
        visualCount++
        blocks.push(
          makeMdBlock('visual', hashSignature(`visual\u0000${visual.file}\u0000${visual.title}`), {
            visual
          })
        )
        i++
        continue
      }
    }

    const headingMatch = line.match(/^(#{1,6})\s+(.+)$/)
    if (headingMatch) {
      const level = headingMatch[1].length
      const headingText = headingMatch[2].trim()
      blocks.push(
        makeMdBlock('heading', hashSignature(`${level}\u0000${headingText}`), {
          level,
          text: headingText
        })
      )
      i++
      continue
    }

    if (isHorizontalRuleLine(line)) {
      blocks.push(makeMdBlock('hr', 'hr'))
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
      blocks.push(makeMdBlock('quote', hashSignature(qText), { text: qText, items: qLines }))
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
        blocks.push(
          makeMdBlock('table', hashSignature(sigParts.join('\u0002')), {
            table: { headers, alignments, rows }
          })
        )
        continue
      }
    }

    const firstParsed = parseListLineRaw(line)
    if (firstParsed !== null) {
      const indentStack: number[] = [firstParsed.leadingCols]
      const firstListItem = finalizeListItem(firstParsed, indentStack)
      const listItems: MdListItem[] = [firstListItem]
      const items: string[] = [firstListItem.text]
      i++
      while (i < lines.length) {
        if (/^\s*$/.test(lines[i])) {
          let look = i + 1
          while (look < lines.length && /^\s*$/.test(lines[look])) {
            look++
          }
          if (look < lines.length && parseListLineRaw(lines[look]) !== null) {
            i = look
            continue
          }
          if (
            look < lines.length &&
            /^(?: {2,}|\t)/.test(lines[look]) &&
            !isBlockStartLine(lines, look, enableVisuals, visualCount)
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
        const nextParsed = parseListLineRaw(lines[i])
        if (nextParsed !== null) {
          const nextItem = finalizeListItem(nextParsed, indentStack)
          listItems.push(nextItem)
          items.push(nextItem.text)
          i++
          continue
        }
        if (
          /^(?: {2,}|\t)/.test(lines[i]) &&
          !isBlockStartLine(lines, i, enableVisuals, visualCount)
        ) {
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
      blocks.push(
        makeMdBlock('list', hashSignature(sigParts.join('\u0001')), {
          ordered: firstListItem.ordered,
          items,
          listItems
        })
      )
      continue
    }

    const pLines: string[] = [line]
    i++
    while (
      i < lines.length &&
      !/^\s*$/.test(lines[i]) &&
      !isBlockStartLine(lines, i, enableVisuals, visualCount)
    ) {
      pLines.push(lines[i])
      i++
    }
    const pText = pLines.join('\n')
    blocks.push(makeMdBlock('paragraph', hashSignature(pText), { text: pText }))
  }
  return blocks
}

export function markdownNeedsFullBubbleWidth(raw: string, enableVisuals: boolean = false): boolean {
  const blocks = parseMarkdownBlocks(raw, enableVisuals)
  for (let i = 0; i < blocks.length; i++) {
    const kind = blocks[i].kind
    if (
      kind === 'quote' ||
      kind === 'list' ||
      kind === 'table' ||
      kind === 'code' ||
      kind === 'hr' ||
      kind === 'visual'
    ) {
      return true
    }
  }
  return false
}

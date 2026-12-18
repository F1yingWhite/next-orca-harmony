export type MdInlineSpanKind = 'text' | 'bold' | 'italic' | 'code' | 'strike' | 'link'

export type MdInlineSpan = {
  kind: MdInlineSpanKind
  text: string
  url: string
  bold?: boolean
}

export type MdTableAlignment = 'left' | 'center' | 'right'

export type MdTableData = {
  headers: string[]
  alignments: MdTableAlignment[]
  rows: string[][]
}

export type MdTableMetrics = {
  colWidths: number[]
  totalWidth: number
}

export type MdListItem = {
  text: string
  indent: number
  marker: string
  ordered: boolean
  taskState: '' | 'todo' | 'done'
}

export type MdBlock = {
  kind: 'heading' | 'paragraph' | 'code' | 'quote' | 'list' | 'table' | 'hr'
  level: number
  text: string
  language: string
  ordered: boolean
  items: string[]
  listItems: MdListItem[]
  table?: MdTableData
  signature: string
}

const BR_TAG_GLOBAL_REGEX = /[ \t]*<br\s*\/?>[ \t]*/gi
const BR_TAG_EXACT_REGEX = /^[ \t]*<br\s*\/?>[ \t]*$/i
const BR_TAG_DETECT_REGEX = /<br\s*\/?>/i

function replaceInlineBr(text: string): string {
  if (!BR_TAG_DETECT_REGEX.test(text)) {
    return text
  }
  return text.replace(BR_TAG_GLOBAL_REGEX, '\n')
}

function pushInlineSpan(spans: MdInlineSpan[], next: MdInlineSpan): void {
  if (next.text.length === 0) {
    return
  }
  const lastSpanIdx = spans.length - 1
  const prev = lastSpanIdx >= 0 ? spans[lastSpanIdx] : undefined
  if (
    prev &&
    prev.kind === next.kind &&
    prev.url === next.url &&
    Boolean(prev.bold) === Boolean(next.bold) &&
    (next.kind === 'text' || next.kind === 'bold')
  ) {
    prev.text += next.text
    return
  }
  spans.push(next)
}

export function parseInlineMarkdown(raw: string): MdInlineSpan[] {
  const spans: MdInlineSpan[] = []
  if (!raw) {
    return spans
  }
  const tokenRegex =
    /(`[^`\n]+`|\[[^\]\n]+\]\([^)\s]+\)|\*\*[^*\n]+\*\*|__[^_\n]+__|~~[^~\n]+~~|\*[^*\n]+\*|(?:^|\s)_[^_\n]+_(?=\s|$|[.,!?;:])|[ \t]*<br\s*\/?>[ \t]*|https?:\/\/[^\s<>)"]+)/gi
  let lastIdx = 0
  let match: RegExpExecArray | null = tokenRegex.exec(raw)
  while (match !== null) {
    let tokenStart = match.index
    let token = match[0]
    if (token.length > 1 && (token.startsWith(' _') || token.startsWith('\t_'))) {
      tokenStart += 1
      token = token.slice(1)
    }
    if (tokenStart > lastIdx) {
      pushInlineSpan(spans, { kind: 'text', text: raw.slice(lastIdx, tokenStart), url: '' })
    }
    if (token.startsWith('`') && token.endsWith('`') && token.length >= 2) {
      pushInlineSpan(spans, { kind: 'code', text: token.slice(1, -1), url: '' })
    } else if (token.startsWith('[') && token.includes('](') && token.endsWith(')')) {
      const splitIdx = token.indexOf('](')
      const label = replaceInlineBr(token.slice(1, splitIdx))
      const url = token.slice(splitIdx + 2, -1)
      pushInlineSpan(spans, { kind: 'link', text: label, url })
    } else if (
      (token.startsWith('**') && token.endsWith('**') && token.length > 4) ||
      (token.startsWith('__') && token.endsWith('__') && token.length > 4)
    ) {
      const inner = token.slice(2, -2)
      if (
        inner.includes('`') ||
        inner.includes('](') ||
        inner.includes('~~') ||
        BR_TAG_DETECT_REGEX.test(inner)
      ) {
        const nested = parseInlineMarkdown(inner)
        for (let nIdx = 0; nIdx < nested.length; nIdx++) {
          const item = nested[nIdx]
          if (item.kind === 'text') {
            pushInlineSpan(spans, { kind: 'bold', text: item.text, url: '' })
          } else {
            pushInlineSpan(spans, { kind: item.kind, text: item.text, url: item.url, bold: true })
          }
        }
      } else {
        pushInlineSpan(spans, { kind: 'bold', text: inner, url: '' })
      }
    } else if (token.startsWith('~~') && token.endsWith('~~') && token.length > 4) {
      pushInlineSpan(spans, { kind: 'strike', text: replaceInlineBr(token.slice(2, -2)), url: '' })
    } else if (
      (token.startsWith('*') && token.endsWith('*') && token.length > 2) ||
      (token.startsWith('_') && token.endsWith('_') && token.length > 2)
    ) {
      pushInlineSpan(spans, { kind: 'italic', text: replaceInlineBr(token.slice(1, -1)), url: '' })
    } else if (BR_TAG_EXACT_REGEX.test(token)) {
      pushInlineSpan(spans, { kind: 'text', text: '\n', url: '' })
    } else if (/^https?:\/\//i.test(token)) {
      pushInlineSpan(spans, { kind: 'link', text: token, url: token })
    } else {
      pushInlineSpan(spans, { kind: 'text', text: token, url: '' })
    }
    lastIdx = tokenRegex.lastIndex
    match = tokenRegex.exec(raw)
  }
  if (lastIdx < raw.length) {
    pushInlineSpan(spans, { kind: 'text', text: raw.slice(lastIdx), url: '' })
  }
  return spans
}

export function computeListOrderedMarkerWidth(listItems: MdListItem[], fontSize: number): number {
  let maxLen = 0
  for (let i = 0; i < listItems.length; i++) {
    if (listItems[i].ordered && listItems[i].marker.length > maxLen) {
      maxLen = listItems[i].marker.length
    }
  }
  if (maxLen >= 4) {
    return Math.ceil(fontSize * 2.6)
  }
  if (maxLen === 3) {
    return Math.ceil(fontSize * 2)
  }
  return Math.ceil(fontSize * 1.45)
}

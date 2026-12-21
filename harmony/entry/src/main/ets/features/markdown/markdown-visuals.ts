import type { MdVisualData } from './markdown-inline'

export type MarkdownVisualSegment = {
  kind: 'markdown' | 'visual'
  text: string
  visual?: MdVisualData
  signature: string
}

const VISUAL_DIRECTIVE_MARKER = '::orca-visual{'
const VISUAL_DIRECTIVE_MAX_LINE_LENGTH = 512
const VISUAL_FILE_MAX_LENGTH = 128
const VISUAL_TITLE_MAX_LENGTH = 120
export const MARKDOWN_VISUAL_MAX_PER_MESSAGE = 8

const VISUAL_FILE_NAME_PATTERN = /^[\p{L}\p{N}][\p{L}\p{M}\p{N}._-]*\.html$/u
const WINDOWS_DEVICE_BASE_NAME =
  /^(?:con|prn|aux|nul|com[0-9\u00B9\u00B2\u00B3]|lpt[0-9\u00B9\u00B2\u00B3]|conin\$|conout\$)$/i
const VISUAL_ATTR_PATTERN = /^([a-z]+)="([^"]*)"/
const VISUAL_LINE_SPACE = /^[ \t]*/

function hashVisualSignature(input: string): string {
  let h = 0x811c9dc5
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i)
    h = Math.imul(h, 0x01000193)
  }
  return `${input.length}:${(h >>> 0).toString(36)}`
}

function isValidVisualFileName(name: string): boolean {
  if (
    name.length === 0 ||
    name.length > VISUAL_FILE_MAX_LENGTH ||
    !VISUAL_FILE_NAME_PATTERN.test(name) ||
    name.includes('..')
  ) {
    return false
  }
  const dotIdx = name.indexOf('.')
  const baseName = dotIdx !== -1 ? name.slice(0, dotIdx) : name
  return !WINDOWS_DEVICE_BASE_NAME.test(baseName)
}

function isPlainVisualAttrValue(value: string): boolean {
  for (let idx = 0; idx < value.length; idx++) {
    const code = value.charCodeAt(idx)
    if (code < 0x20 || code === 0x7f || code === 0x5c) {
      return false
    }
  }
  return true
}

export function parseMarkdownVisualDirectiveLine(rawLine: string): MdVisualData | null {
  let line = rawLine
  if (line.endsWith('\r\n')) {
    line = line.slice(0, -2)
  } else if (line.endsWith('\n') || line.endsWith('\r')) {
    line = line.slice(0, -1)
  }
  if (line.length > VISUAL_DIRECTIVE_MAX_LINE_LENGTH || /[\r\n]/.test(line)) {
    return null
  }
  let indent = 0
  while (indent < line.length && line[indent] === ' ') {
    indent++
  }
  if (indent > 3 || !line.startsWith(VISUAL_DIRECTIVE_MARKER, indent)) {
    return null
  }
  const trimmedEnd = line.replace(/[ \t]+$/, '')
  if (!trimmedEnd.endsWith('}')) {
    return null
  }
  const attrs: Map<string, string> = new Map<string, string>()
  let rest = trimmedEnd
    .slice(indent + VISUAL_DIRECTIVE_MARKER.length, -1)
    .replace(VISUAL_LINE_SPACE, '')
  while (rest.length > 0) {
    const match = VISUAL_ATTR_PATTERN.exec(rest)
    if (!match) {
      return null
    }
    const whole = match[0]
    const key = match[1]
    const value = match[2]
    if (attrs.has(key) || !isPlainVisualAttrValue(value)) {
      return null
    }
    attrs.set(key, value)
    rest = rest.slice(whole.length)
    const sepMatch = VISUAL_LINE_SPACE.exec(rest)
    const sep = sepMatch ? sepMatch[0] : ''
    if (rest.length > 0 && sep.length === 0) {
      return null
    }
    rest = rest.slice(sep.length)
  }
  const file = attrs.get('file')
  if (file === undefined || !isValidVisualFileName(file)) {
    return null
  }
  const title = (attrs.get('title') ?? '').trim()
  if (title.length > VISUAL_TITLE_MAX_LENGTH) {
    return null
  }
  return { file, title }
}

export function hasMarkdownVisualDirective(raw: string): boolean {
  if (!raw || !raw.includes(VISUAL_DIRECTIVE_MARKER)) {
    return false
  }
  const segments = splitMarkdownVisualSegments(raw)
  for (let i = 0; i < segments.length; i++) {
    if (segments[i].kind === 'visual') {
      return true
    }
  }
  return false
}

export function splitMarkdownVisualSegments(raw: string): MarkdownVisualSegment[] {
  const segments: MarkdownVisualSegment[] = []
  if (!raw) {
    return segments
  }
  const lines = raw.replace(/\r\n/g, '\n').split('\n')
  const mdBuf: string[] = []
  let fenceChar = ''
  let fenceLen = 0
  let visualCount = 0

  const flushMd = (): void => {
    if (mdBuf.length === 0) {
      return
    }
    const joined = mdBuf.join('\n')
    mdBuf.length = 0
    if (joined.trim().length > 0) {
      segments.push({
        kind: 'markdown',
        text: joined,
        signature: hashVisualSignature(`md\u0000${joined}`)
      })
    }
  }

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    if (fenceChar) {
      mdBuf.push(line)
      const closeMatch = line.match(/^ {0,3}(`{3,}|~{3,})[ \t]*$/)
      if (closeMatch && closeMatch[1][0] === fenceChar && closeMatch[1].length >= fenceLen) {
        fenceChar = ''
        fenceLen = 0
      }
      continue
    }
    const openMatch = line.match(/^ {0,3}(`{3,}(?=[^`]*$)|~{3,})/)
    if (openMatch) {
      fenceChar = openMatch[1][0]
      fenceLen = openMatch[1].length
      mdBuf.push(line)
      continue
    }
    const directive =
      visualCount < MARKDOWN_VISUAL_MAX_PER_MESSAGE ? parseMarkdownVisualDirectiveLine(line) : null
    if (directive) {
      flushMd()
      visualCount++
      segments.push({
        kind: 'visual',
        text: '',
        visual: directive,
        signature: hashVisualSignature(`visual\u0000${directive.file}\u0000${directive.title}`)
      })
      continue
    }
    mdBuf.push(line)
  }
  flushMd()
  return segments
}

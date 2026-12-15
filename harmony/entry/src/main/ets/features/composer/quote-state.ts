export type ComposerQuote = {
  text: string
  sourceLabel: string
  rowId?: string
}

export function normalizeQuotedText(raw: string, maxChars: number = 1200): string {
  const collapsed = raw
    .replace(/\r\n?/g, '\n')
    .trim()
    .replace(/\n{3,}/g, '\n\n')
  if (collapsed.length <= maxChars) {
    return collapsed
  }
  return `${collapsed.slice(0, Math.max(1, maxChars - 1)).trimEnd()}…`
}

export function formatQuotedPrompt(quote: ComposerQuote, followUp: string): string {
  const normalized = normalizeQuotedText(quote.text)
  const body = followUp.trim()
  if (!normalized) {
    return body
  }
  const quoteLines = normalized
    .split('\n')
    .map((line: string) => (line.length > 0 ? `> ${line}` : '>'))
    .join('\n')
  if (!body) {
    return quoteLines
  }
  return `${quoteLines}\n\n${body}`
}

type ComposerReceipt = {
  accepted: boolean
  clearDraft: boolean
  clearQuote: boolean
}

export function composerReceipt(
  accepted: boolean,
  sameSession: boolean,
  sameQuote: boolean,
  transformed: boolean,
  sameDraft: boolean
): ComposerReceipt {
  const current = accepted && sameSession
  return {
    accepted: current,
    clearDraft: current && transformed && sameDraft,
    clearQuote: current && sameQuote
  }
}

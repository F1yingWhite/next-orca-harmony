/**
 * Picks the first non-empty background context candidate that adds detail
 * beyond the card's primary prompt text.
 */
export function resolveFeedStripContextText(
  promptText: string,
  candidates: (string | undefined | null)[]
): string {
  const normalizedPrompt = promptText.trim()
  const collapsedPrompt = normalizedPrompt.replace(/\s+/g, ' ')
  for (let i = 0; i < candidates.length; i++) {
    const raw = candidates[i]
    if (typeof raw !== 'string') {
      continue
    }
    const trimmed = raw.trim()
    if (!trimmed) {
      continue
    }
    if (!normalizedPrompt) {
      return trimmed
    }
    const collapsedCandidate = trimmed.replace(/\s+/g, ' ')
    if (collapsedCandidate === collapsedPrompt) {
      continue
    }
    if (collapsedPrompt.includes(collapsedCandidate)) {
      continue
    }
    return trimmed
  }
  return ''
}

/**
 * Returns true when feed context text exceeds the compact preview budget (4 lines or 140 chars).
 */
export function isFeedContextLong(text: string): boolean {
  const trimmed = text.trim()
  if (!trimmed) {
    return false
  }
  if (trimmed.length > 140) {
    return true
  }
  let lines = 1
  for (let i = 0; i < trimmed.length; i++) {
    if (trimmed.charCodeAt(i) === 10) {
      lines++
      if (lines > 4) {
        return true
      }
    }
  }
  return false
}

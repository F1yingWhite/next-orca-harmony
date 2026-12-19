export type ResolutionGuardEntry = {
  fingerprint: string
  expiresAt: number
}

const DEFAULT_GUARD_TTL_MS = 15000

/**
 * Prevents stale refresh responses from resurrecting recently answered/acted-upon pending items
 * while preserving visibility if the server pushes a newer question version.
 */
export class BotItemResolutionGuard {
  private readonly entries = new Map<string, ResolutionGuardEntry>()
  private readonly ttlMs: number

  constructor(ttlMs: number = DEFAULT_GUARD_TTL_MS) {
    this.ttlMs = ttlMs
  }

  recordResolved(key: string, fingerprint: string, nowMs: number = Date.now()): void {
    if (!key) {
      return
    }
    this.prune(nowMs)
    this.entries.set(key, {
      fingerprint,
      expiresAt: nowMs + this.ttlMs
    })
  }

  isStalePending(key: string, fingerprint: string, nowMs: number = Date.now()): boolean {
    if (!key) {
      return false
    }
    const hit = this.entries.get(key)
    if (!hit) {
      return false
    }
    if (nowMs >= hit.expiresAt) {
      this.entries.delete(key)
      return false
    }
    if (hit.fingerprint !== fingerprint) {
      this.entries.delete(key)
      return false
    }
    return true
  }

  prune(nowMs: number = Date.now()): void {
    const expired: string[] = []
    this.entries.forEach((entry: ResolutionGuardEntry, key: string) => {
      if (nowMs >= entry.expiresAt) {
        expired.push(key)
      }
    })
    for (let i = 0; i < expired.length; i++) {
      this.entries.delete(expired[i])
    }
  }

  clear(): void {
    this.entries.clear()
  }
}

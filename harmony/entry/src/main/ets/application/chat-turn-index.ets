interface TurnRecordMeta {
  isRunning: boolean;
  durationMs: number;
  startedAtMs: number;
  completedAtMs: number;
  hasExplicitDuration: boolean;
}

export class ChatTurnIndex {
  entries: Map<string, Record<string, Object>> = new Map();
  metadata: Map<string, TurnRecordMeta> = new Map();
  runningTurnId: string = '';
  private scopes: Map<string, string> = new Map();
  private userTurns: Map<string, string> = new Map();

  keyFor(id: string, baseId: string): string {
    // Prefer the turn opened by this user message over any stale turnScope stamped before the previous turn closed.
    return this.userTurns.get(id) ?? this.userTurns.get(baseId) ?? this.scopes.get(id) ?? this.scopes.get(baseId) ?? '';
  }

  record(itemId: string, rawEntry: Record<string, Object>, body: Record<string, Object>): void {
    this.entries.set(itemId, rawEntry);
    if (body['kind'] === 'context-clear') {
      this.runningTurnId = '';
    }
    const turnScope = rawEntry['turnScope'] as Record<string, Object> | undefined;
    if (turnScope && typeof turnScope === 'object' && turnScope['kind'] === 'turn') {
      const scopedId = turnScope['turnItemId'];
      if (typeof scopedId === 'string' && scopedId.length > 0) {
        this.scopes.set(itemId, scopedId);
      }
    }
    const turnBody = body['kind'] === 'turn'
      ? body
      : (body['kind'] === 'status' ? (body['turnLifecycle'] as Record<string, Object> | undefined) : undefined);
    if (turnBody && typeof turnBody === 'object') {
      const turnState = typeof turnBody['state'] === 'string' ? (turnBody['state'] as string) : '';
      const turnId = typeof turnBody['turnId'] === 'string' ? (turnBody['turnId'] as string) : '';
      this.runningTurnId = turnState === 'running' ? turnId : '';
      let turnDuration = 0;
      let hasExplicitDuration = false;
      const startedAtMs = typeof turnBody['startedAt'] === 'number' && Number.isFinite(turnBody['startedAt'])
        ? (turnBody['startedAt'] as number)
        : 0;
      const completedAtMs = typeof turnBody['completedAt'] === 'number' && Number.isFinite(turnBody['completedAt'])
        ? (turnBody['completedAt'] as number)
        : 0;
      if (
        typeof turnBody['durationMs'] === 'number' &&
        Number.isFinite(turnBody['durationMs']) &&
        (turnBody['durationMs'] as number) > 0
      ) {
        turnDuration = turnBody['durationMs'] as number;
        hasExplicitDuration = true;
      } else if (startedAtMs > 0 && completedAtMs > startedAtMs) {
        turnDuration = completedAtMs - startedAtMs;
      }
      this.metadata.set(itemId, {
        isRunning: turnState === 'running',
        durationMs: turnDuration,
        startedAtMs: startedAtMs,
        completedAtMs: completedAtMs,
        hasExplicitDuration: hasExplicitDuration
      });
      const userItemId = turnBody['userItemId'];
      if (typeof userItemId === 'string' && userItemId.length > 0) {
        this.userTurns.set(userItemId, itemId);
      }
    }
  }
}

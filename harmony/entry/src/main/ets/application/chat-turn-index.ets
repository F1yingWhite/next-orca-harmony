interface TurnRecordMeta {
  isRunning: boolean;
  durationMs: number;
}

export class ChatTurnIndex {
  entries: Map<string, Record<string, Object>> = new Map();
  metadata: Map<string, TurnRecordMeta> = new Map();
  runningTurnId: string = '';
  private scopes: Map<string, string> = new Map();
  private userTurns: Map<string, string> = new Map();

  keyFor(id: string, baseId: string): string {
    return this.scopes.get(id) ?? this.scopes.get(baseId) ?? this.userTurns.get(id) ?? '';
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
      if (
        typeof turnBody['durationMs'] === 'number' &&
        Number.isFinite(turnBody['durationMs']) &&
        (turnBody['durationMs'] as number) > 0
      ) {
        turnDuration = turnBody['durationMs'] as number;
      } else if (
        typeof turnBody['completedAt'] === 'number' &&
        typeof turnBody['startedAt'] === 'number' &&
        (turnBody['completedAt'] as number) > (turnBody['startedAt'] as number)
      ) {
        turnDuration = (turnBody['completedAt'] as number) - (turnBody['startedAt'] as number);
      }
      this.metadata.set(itemId, {
        isRunning: turnState === 'running',
        durationMs: turnDuration
      });
      const userItemId = turnBody['userItemId'];
      if (typeof userItemId === 'string' && userItemId.length > 0) {
        this.userTurns.set(userItemId, itemId);
      }
    }
  }
}

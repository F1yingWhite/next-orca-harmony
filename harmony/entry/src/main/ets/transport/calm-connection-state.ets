import { ConnectionState } from './transport-types';

// Clean reconnect measured ~4.1s at 400ms RTT including resubscribe/snapshot/TLS; beyond 5s likely includes a failed attempt.
export const CALM_STATUS_REVEAL_DELAY_MS = 5000;

// Avoid a flash and allow enough time to read the title.
export const CALM_STATUS_MIN_VISIBLE_MS = 2000;

// A quick redrop remains part of the same outage.
export const CALM_STATUS_HEALTHY_HOLD_MS = 1000;

export interface CalmStatusReveal {
  downSince: number | null;
  shownAt: number | null;
  healthySince: number | null;
}

export interface CalmConnectionInput {
  state: ConnectionState;
  lastConnectedAt: number | null;
  now: number;
  since?: number | null;
  shown?: ConnectionState;
  background?: boolean;
  resumedAt?: number | null;
}

export interface CalmConnectionStep {
  next: CalmStatusReveal;
  presented: ConnectionState;
  recheckInMs: number | null;
}

export function needsConnectionUpdate(
  presented: ConnectionState,
  displayed: ConnectionState | undefined,
  connected: boolean
): boolean {
  return displayed !== presented || (presented === 'connected') !== connected;
}

export function createCalmStatusIdle(): CalmStatusReveal {
  return {
    downSince: null,
    shownAt: null,
    healthySince: null
  };
}

// Hide short drops after a successful connection; show initial connects and refused pairings immediately.
export function stepCalmConnectionState(
  previous: CalmStatusReveal,
  input: CalmConnectionInput
): CalmConnectionStep {
  const healing = input.state !== 'auth-failed' && input.lastConnectedAt !== null;
  // Background drops must not burn the foreground calm window, but an already-visible outage stays visible.
  if (healing && input.background === true && previous.shownAt === null) {
    return {
      next: createCalmStatusIdle(),
      presented: 'connected',
      recheckInMs: null
    };
  }

  const resumedAt = healing && previous.shownAt === null ? (input.resumedAt ?? null) : null;
  const effectivePrevious: CalmStatusReveal =
    resumedAt !== null && previous.downSince !== null && previous.downSince < resumedAt
      ? createCalmStatusIdle()
      : previous;
  const effectiveSince: number | null | undefined =
    input.since !== undefined && input.since !== null && resumedAt !== null
      ? Math.max(input.since, resumedAt)
      : input.since;

  const down = input.state !== 'connected';
  const immediate = !healing;
  const now = input.now;

  let nextReveal: CalmStatusReveal;
  let visible: boolean;
  let recheckInMs: number | null;

  if (down) {
    const startCandidate = effectiveSince !== undefined && effectiveSince !== null ? effectiveSince : now;
    const downSince = effectivePrevious.downSince !== null
      ? effectivePrevious.downSince
      : Math.min(startCandidate, now);
    const shownAt = effectivePrevious.shownAt !== null
      ? effectivePrevious.shownAt
      : (immediate || now - downSince >= CALM_STATUS_REVEAL_DELAY_MS ? now : null);
    nextReveal = {
      downSince,
      shownAt,
      healthySince: null
    };
    visible = shownAt !== null;
    recheckInMs = shownAt === null ? Math.max(0, downSince + CALM_STATUS_REVEAL_DELAY_MS - now) : null;
  } else if (effectivePrevious.downSince === null) {
    nextReveal = createCalmStatusIdle();
    visible = false;
    recheckInMs = null;
  } else {
    const healthySince = effectivePrevious.healthySince !== null ? effectivePrevious.healthySince : now;
    const minVisibleEnd = effectivePrevious.shownAt === null
      ? 0
      : effectivePrevious.shownAt + CALM_STATUS_MIN_VISIBLE_MS;
    const hideAt = Math.max(healthySince + CALM_STATUS_HEALTHY_HOLD_MS, minVisibleEnd);
    if (now >= hideAt) {
      nextReveal = createCalmStatusIdle();
      visible = false;
      recheckInMs = null;
    } else {
      nextReveal = {
        downSince: effectivePrevious.downSince,
        shownAt: effectivePrevious.shownAt,
        healthySince
      };
      visible = effectivePrevious.shownAt !== null;
      recheckInMs = Math.max(0, hideAt - now);
    }
  }

  const presented: ConnectionState = visible
    ? (input.state === 'connected' ? (input.shown ?? 'disconnected') : input.state)
    : 'connected';

  return {
    next: nextReveal,
    presented,
    recheckInMs
  };
}

interface HostCalmRecord {
  rawState: ConnectionState;
  lastConnectedAt: number | null;
  reveal: CalmStatusReveal;
  presented: ConnectionState;
  timer: number;
}

export interface CalmConnectionClock {
  now: () => number;
  isBackground: () => boolean;
  getLastBackgroundResumeAt: () => number | null;
}

export type CalmPresentedChangeHandler = (
  hostId: string,
  presented: ConnectionState,
  rawState: ConnectionState
) => void;

export class CalmConnectionStateTracker {
  private readonly clock: CalmConnectionClock;
  private readonly onPresentedChange: CalmPresentedChangeHandler;
  private readonly records: Map<string, HostCalmRecord> = new Map();

  constructor(clock: CalmConnectionClock, onPresentedChange: CalmPresentedChangeHandler) {
    this.clock = clock;
    this.onPresentedChange = onPresentedChange;
  }

  update(hostId: string, rawState: ConnectionState): ConnectionState {
    const now = this.clock.now();
    let rec = this.records.get(hostId);
    if (!rec) {
      const initialLastConnectedAt = rawState === 'connected' ? now : null;
      const step = stepCalmConnectionState(createCalmStatusIdle(), {
        state: rawState,
        lastConnectedAt: initialLastConnectedAt,
        now,
        background: this.clock.isBackground(),
        resumedAt: this.clock.getLastBackgroundResumeAt()
      });
      rec = {
        rawState,
        lastConnectedAt: initialLastConnectedAt,
        reveal: step.next,
        presented: step.presented,
        timer: -1
      };
      this.records.set(hostId, rec);
      this.armTimer(hostId, rec, step.recheckInMs);
      return rec.presented;
    }

    rec.rawState = rawState;
    if (rawState === 'connected') {
      rec.lastConnectedAt = now;
    }
    this.evaluateRecord(hostId, rec, false);
    return rec.presented;
  }

  onLifecycleChanged(): void {
    this.records.forEach((rec: HostCalmRecord, hostId: string) => {
      this.evaluateRecord(hostId, rec, true);
    });
  }

  removeHost(hostId: string): void {
    const rec = this.records.get(hostId);
    if (!rec) {
      return;
    }
    this.clearTimer(rec);
    this.records.delete(hostId);
  }

  dispose(): void {
    this.records.forEach((rec: HostCalmRecord) => {
      this.clearTimer(rec);
    });
    this.records.clear();
  }

  private evaluateRecord(hostId: string, rec: HostCalmRecord, emitIfChanged: boolean): void {
    const prevPresented = rec.presented;
    const step = stepCalmConnectionState(rec.reveal, {
      state: rec.rawState,
      lastConnectedAt: rec.lastConnectedAt,
      now: this.clock.now(),
      shown: rec.presented,
      background: this.clock.isBackground(),
      resumedAt: this.clock.getLastBackgroundResumeAt()
    });
    rec.reveal = step.next;
    rec.presented = step.presented;
    this.armTimer(hostId, rec, step.recheckInMs);
    if (emitIfChanged && rec.presented !== prevPresented) {
      this.onPresentedChange(hostId, rec.presented, rec.rawState);
    }
  }

  private clearTimer(rec: HostCalmRecord): void {
    if (rec.timer >= 0) {
      clearTimeout(rec.timer);
      rec.timer = -1;
    }
  }

  private armTimer(hostId: string, rec: HostCalmRecord, recheckInMs: number | null): void {
    this.clearTimer(rec);
    if (recheckInMs === null) {
      return;
    }
    const delayMs = Math.max(0, recheckInMs);
    rec.timer = setTimeout(() => {
      rec.timer = -1;
      const current = this.records.get(hostId);
      if (!current || current !== rec) {
        return;
      }
      this.evaluateRecord(hostId, current, true);
    }, delayMs);
  }
}

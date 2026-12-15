import { appLog } from '../platform/diagnostic-log-service';
import { LogicalRpcTransport } from '../transport/logical-transport';

const EVENT_COALESCE_MS = 250;
const RETRY_BACKOFF_MS: number[] = [1000, 2000, 5000, 15000];

export interface BotChangeNotice {
  allBots: boolean;
  botIds: string[];
  allKinds: boolean;
  kinds: string[];
  itemUids: Record<string, string[]>;
}

export interface HostClientEventsSyncDeps {
  getClient: (hostId: string) => LogicalRpcTransport | undefined;
  isAlive: (hostId: string) => boolean;
  onReplayReady: (hostId: string) => void;
  onBotsChanged: (hostId: string, notice: BotChangeNotice) => void;
  onAutomationsChanged: (hostId: string) => void;
  onActivityMarksChanged: (hostId: string) => void;
  onWorkspacesChanged: (hostId: string) => void;
  onRelayedServersChanged?: (hostId: string) => void;
  onPeerMailReturned: (hostId: string) => void;
  onAgentCliUpdateFinished?: (hostId: string, agent: string) => void;
  onSshStateChanged?: (hostId: string, targetId: string, state: Record<string, Object> | null) => void;
  onSettingsChanged?: (hostId: string, keys: string[]) => void;
  onGitStatusChanged?: (hostId: string, repoId: string, worktreeIds: string[]) => void;
  onPullRequestChanged?: (hostId: string, worktreeId: string, repoId: string, branch: string) => void;
}

function readStringArray(raw: Object | undefined): string[] | null {
  if (!Array.isArray(raw)) {
    return null;
  }
  const out: string[] = [];
  for (let i = 0; i < raw.length; i++) {
    const item = raw[i] as Object;
    if (typeof item === 'string' && item.length > 0) {
      out.push(item);
    }
  }
  return out;
}

function readItemUidsMap(raw: Object | undefined): Record<string, string[]> {
  const out: Record<string, string[]> = {};
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    return out;
  }
  const rec = raw as Record<string, Object>;
  const keys = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const uids = readStringArray(rec[key]);
    if (uids && uids.length > 0) {
      out[key] = uids;
    }
  }
  return out;
}

function parseBotChangeNotice(event: Record<string, Object>): BotChangeNotice {
  const botIds = readStringArray(event['botIds']);
  const kinds = readStringArray(event['kinds']);
  const itemUids = readItemUidsMap(event['itemUids']);
  return {
    allBots: botIds === null,
    botIds: botIds ?? [],
    allKinds: kinds === null,
    kinds: kinds ?? [],
    itemUids: itemUids
  };
}

function mergeBotChangeNotices(prev: BotChangeNotice, next: BotChangeNotice): BotChangeNotice {
  const allBots = prev.allBots || next.allBots;
  const botIds: string[] = allBots ? [] : prev.botIds.slice();
  if (!allBots) {
    for (let i = 0; i < next.botIds.length; i++) {
      if (!botIds.includes(next.botIds[i])) {
        botIds.push(next.botIds[i]);
      }
    }
  }

  const allKinds = prev.allKinds || next.allKinds;
  const kinds: string[] = allKinds ? [] : prev.kinds.slice();
  if (!allKinds) {
    for (let i = 0; i < next.kinds.length; i++) {
      if (!kinds.includes(next.kinds[i])) {
        kinds.push(next.kinds[i]);
      }
    }
  }

  const itemUids: Record<string, string[]> = {};
  const prevKeys = Object.keys(prev.itemUids);
  for (let i = 0; i < prevKeys.length; i++) {
    const key = prevKeys[i];
    itemUids[key] = prev.itemUids[key].slice();
  }
  const nextKeys = Object.keys(next.itemUids);
  for (let i = 0; i < nextKeys.length; i++) {
    const key = nextKeys[i];
    const existing = itemUids[key];
    if (!existing) {
      itemUids[key] = next.itemUids[key].slice();
    } else {
      const incoming = next.itemUids[key];
      for (let j = 0; j < incoming.length; j++) {
        if (!existing.includes(incoming[j])) {
          existing.push(incoming[j]);
        }
      }
    }
  }

  return {
    allBots: allBots,
    botIds: botIds,
    allKinds: allKinds,
    kinds: kinds,
    itemUids: itemUids
  };
}

/**
 * Manages per-host `runtime.clientEvents.subscribe` streams with single logical registration
 * (so `LogicalRpcTransport.migrateTo` re-attaches cleanly on reconnect), backoff recovery on
 * stream loss, and per-host event coalescing.
 */
export class HostClientEventsSync {
  private readonly deps: HostClientEventsSyncDeps;
  private readonly subIds: Map<string, string> = new Map();
  private readonly readyHosts: Set<string> = new Set();
  private readonly seenReadyOnce: Set<string> = new Set();
  private readonly unsupportedHosts: Set<string> = new Set();
  private readonly retryAttempts: Map<string, number> = new Map();
  private readonly retryTimers: Map<string, number> = new Map();
  private readonly pendingBotsNotices: Map<string, BotChangeNotice> = new Map();
  private readonly botsTimers: Map<string, number> = new Map();
  private readonly automationsTimers: Map<string, number> = new Map();
  private readonly activityMarksTimers: Map<string, number> = new Map();
  private readonly workspacesTimers: Map<string, number> = new Map();
  private readonly relayedServersTimers: Map<string, number> = new Map();
  private readonly peerMailTimers: Map<string, number> = new Map();
  private readonly agentCliUpdateTimers: Map<string, number> = new Map();
  private readonly pendingAgentCliUpdates: Map<string, Set<string>> = new Map();
  private readonly sshStateTimers: Map<string, number> = new Map();
  private readonly settingsChangedTimers: Map<string, number> = new Map();
  private readonly pendingSettingsKeys: Map<string, Set<string>> = new Map();
  private readonly gitStatusTimers: Map<string, number> = new Map();
  private readonly pullRequestTimers: Map<string, number> = new Map();

  constructor(deps: HostClientEventsSyncDeps) {
    this.deps = deps;
  }

  isReady(hostId: string): boolean {
    return this.readyHosts.has(hostId);
  }

  /**
   * Registers `runtime.clientEvents.subscribe` once per logical client so `migrateTo`
   * automatically re-attaches it across physical reconnects without double-subscribing.
   */
  ensureSubscribed(hostId: string): void {
    if (!hostId || this.subIds.has(hostId) || this.unsupportedHosts.has(hostId) || !this.deps.isAlive(hostId)) {
      return;
    }
    const logical = this.deps.getClient(hostId);
    if (!logical) {
      return;
    }
    this.clearRetryTimer(hostId);
    try {
      const params: Record<string, Object> = {};
      let subId = '';
      subId = logical.subscribe('runtime.clientEvents.subscribe', params,
        (event: Record<string, Object>) => {
          if (this.subIds.get(hostId) !== subId) {
            return;
          }
          this.handleEvent(hostId, subId, logical, event);
        });
      this.subIds.set(hostId, subId);
    } catch (error) {
      appLog.warn('OrcaEvents', `subscribe clientEvents failed host=${hostId} err=${(error as Error).message}`);
      this.scheduleRetry(hostId);
    }
  }

  clearBackgroundTimers(): void {
    this.retryTimers.forEach((timer: number) => clearTimeout(timer));
    this.retryTimers.clear();
    this.botsTimers.forEach((timer: number) => clearTimeout(timer));
    this.botsTimers.clear();
    this.pendingBotsNotices.clear();
    this.automationsTimers.forEach((timer: number) => clearTimeout(timer));
    this.automationsTimers.clear();
    this.activityMarksTimers.forEach((timer: number) => clearTimeout(timer));
    this.activityMarksTimers.clear();
    this.workspacesTimers.forEach((timer: number) => clearTimeout(timer));
    this.workspacesTimers.clear();
    this.relayedServersTimers.forEach((timer: number) => clearTimeout(timer));
    this.relayedServersTimers.clear();
    this.peerMailTimers.forEach((timer: number) => clearTimeout(timer));
    this.peerMailTimers.clear();
    this.agentCliUpdateTimers.forEach((timer: number) => clearTimeout(timer));
    this.agentCliUpdateTimers.clear();
    this.pendingAgentCliUpdates.clear();
    this.sshStateTimers.forEach((timer: number) => clearTimeout(timer));
    this.sshStateTimers.clear();
    this.settingsChangedTimers.forEach((timer: number) => clearTimeout(timer));
    this.settingsChangedTimers.clear();
    this.pendingSettingsKeys.clear();
    this.gitStatusTimers.forEach((timer: number) => clearTimeout(timer));
    this.gitStatusTimers.clear();
    this.pullRequestTimers.forEach((timer: number) => clearTimeout(timer));
    this.pullRequestTimers.clear();
  }

  clearHost(hostId: string): void {
    this.clearRetryTimer(hostId);
    this.clearTimerFromMap(this.botsTimers, hostId);
    this.pendingBotsNotices.delete(hostId);
    this.clearTimerFromMap(this.automationsTimers, hostId);
    this.clearTimerFromMap(this.activityMarksTimers, hostId);
    this.clearTimerFromMap(this.workspacesTimers, hostId);
    this.clearTimerFromMap(this.relayedServersTimers, hostId);
    this.clearTimerFromMap(this.peerMailTimers, hostId);
    this.clearTimerFromMap(this.agentCliUpdateTimers, hostId);
    this.pendingAgentCliUpdates.delete(hostId);
    this.clearTimerFromMap(this.sshStateTimers, hostId);
    this.clearTimerFromMap(this.settingsChangedTimers, hostId);
    this.pendingSettingsKeys.delete(hostId);
    this.clearTimerFromMap(this.gitStatusTimers, hostId);
    this.clearTimerFromMap(this.pullRequestTimers, hostId);
    this.readyHosts.delete(hostId);
    this.seenReadyOnce.delete(hostId);
    this.unsupportedHosts.delete(hostId);
    this.retryAttempts.delete(hostId);
    const subId = this.subIds.get(hostId);
    this.subIds.delete(hostId);
    if (subId) {
      const logical = this.deps.getClient(hostId);
      if (logical) {
        void logical.unsubscribe(subId).catch(() => {});
      }
    }
  }

  clearAll(): void {
    this.clearBackgroundTimers();
    this.subIds.clear();
    this.readyHosts.clear();
    this.seenReadyOnce.clear();
    this.unsupportedHosts.clear();
    this.retryAttempts.clear();
  }

  private handleEvent(
    hostId: string,
    subId: string,
    logical: LogicalRpcTransport,
    event: Record<string, Object>
  ): void {
    const type = typeof event['type'] === 'string' ? event['type'] as string : '';
    if (!type) {
      return;
    }
    if (type === 'ready') {
      const replayed = this.seenReadyOnce.has(hostId);
      this.seenReadyOnce.add(hostId);
      this.readyHosts.add(hostId);
      this.retryAttempts.delete(hostId);
      if (replayed && this.deps.isAlive(hostId)) {
        this.deps.onReplayReady(hostId);
      }
      return;
    }
    if (type === 'end' || type === 'error') {
      this.readyHosts.delete(hostId);
      const code = typeof event['code'] === 'string' ? event['code'] as string : '';
      const message = typeof event['message'] === 'string' ? event['message'] as string : '';
      const isMethodNotFound = code === 'method_not_found' ||
        message.toLowerCase().includes('unknown method') ||
        message.toLowerCase().includes('method not found');
      if (this.subIds.get(hostId) === subId) {
        this.subIds.delete(hostId);
        void logical.unsubscribe(subId).catch(() => {});
      }
      if (isMethodNotFound) {
        this.unsupportedHosts.add(hostId);
        return;
      }
      if (this.deps.isAlive(hostId) && logical.isAuthenticated()) {
        this.scheduleRetry(hostId);
      }
      return;
    }
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    if (type === 'botsChanged') {
      this.enqueueBotsChanged(hostId, parseBotChangeNotice(event));
      return;
    }
    if (type === 'automationsChanged') {
      this.scheduleSimpleDebounce(this.automationsTimers, hostId, () => {
        this.deps.onAutomationsChanged(hostId);
      });
      return;
    }
    if (type === 'activityMarksChanged' || type === 'notificationAttentionAcknowledged') {
      this.scheduleSimpleDebounce(this.activityMarksTimers, hostId, () => {
        this.deps.onActivityMarksChanged(hostId);
      });
      return;
    }
    if (
      type === 'worktreesChanged' ||
      type === 'worktreeRowsChanged' ||
      type === 'reposChanged' ||
      type === 'agentListChanged' ||
      type === 'workspaceMetadataSet'
    ) {
      this.scheduleSimpleDebounce(this.workspacesTimers, hostId, () => {
        this.deps.onWorkspacesChanged(hostId);
      });
      return;
    }
    if (type === 'relayHostsChanged' || type === 'relayHostRowsChanged') {
      this.scheduleSimpleDebounce(this.relayedServersTimers, hostId, () => {
        if (this.deps.onRelayedServersChanged) {
          this.deps.onRelayedServersChanged(hostId);
        } else {
          this.deps.onWorkspacesChanged(hostId);
        }
      });
      return;
    }
    if (type === 'peerMailReturned') {
      this.scheduleSimpleDebounce(this.peerMailTimers, hostId, () => {
        this.deps.onPeerMailReturned(hostId);
      });
      return;
    }
    if (type === 'agentCliUpdateFinished') {
      const agent = typeof event['agent'] === 'string' ? event['agent'] as string : '';
      let pending = this.pendingAgentCliUpdates.get(hostId);
      if (!pending) {
        pending = new Set<string>();
        this.pendingAgentCliUpdates.set(hostId, pending);
      }
      pending.add(agent);
      this.scheduleSimpleDebounce(this.agentCliUpdateTimers, hostId, () => {
        const agents = this.pendingAgentCliUpdates.get(hostId);
        this.pendingAgentCliUpdates.delete(hostId);
        if (agents && this.deps.onAgentCliUpdateFinished) {
          agents.forEach((item: string) => {
            this.deps.onAgentCliUpdateFinished?.(hostId, item);
          });
        }
      });
      return;
    }
    if (type === 'sshStateChanged') {
      const targetId = typeof event['targetId'] === 'string' ? event['targetId'] as string : '';
      const rawState = event['state'];
      const state = rawState && typeof rawState === 'object' && !Array.isArray(rawState)
        ? rawState as Record<string, Object>
        : null;
      this.scheduleSimpleDebounce(this.sshStateTimers, hostId, () => {
        if (this.deps.onSshStateChanged) {
          this.deps.onSshStateChanged(hostId, targetId, state);
        } else {
          this.deps.onWorkspacesChanged(hostId);
        }
      });
      return;
    }
    if (type === 'settingsChanged') {
      const keys = readStringArray(event['keys']) ?? [];
      let pending = this.pendingSettingsKeys.get(hostId);
      if (!pending) {
        pending = new Set<string>();
        this.pendingSettingsKeys.set(hostId, pending);
      }
      for (let i = 0; i < keys.length; i++) {
        pending.add(keys[i]);
      }
      this.scheduleSimpleDebounce(this.settingsChangedTimers, hostId, () => {
        const collected = this.pendingSettingsKeys.get(hostId);
        this.pendingSettingsKeys.delete(hostId);
        if (collected && this.deps.onSettingsChanged) {
          const out: string[] = [];
          collected.forEach((key: string) => out.push(key));
          this.deps.onSettingsChanged(hostId, out);
        }
      });
      return;
    }
    if (type === 'gitStatusChanged') {
      const repoId = typeof event['repoId'] === 'string' ? event['repoId'] as string : '';
      const worktreeIds = readStringArray(event['worktreeIds']) ?? [];
      this.scheduleSimpleDebounce(this.gitStatusTimers, hostId, () => {
        this.deps.onGitStatusChanged?.(hostId, repoId, worktreeIds);
      });
      return;
    }
    if (type === 'pullRequestChanged') {
      const worktreeId = typeof event['worktreeId'] === 'string' ? event['worktreeId'] as string : '';
      const repoId = typeof event['repoId'] === 'string' ? event['repoId'] as string : '';
      const branch = typeof event['branch'] === 'string' ? event['branch'] as string : '';
      this.scheduleSimpleDebounce(this.pullRequestTimers, hostId, () => {
        if (this.deps.onPullRequestChanged) {
          this.deps.onPullRequestChanged(hostId, worktreeId, repoId, branch);
        } else {
          this.deps.onWorkspacesChanged(hostId);
        }
      });
      return;
    }
  }

  private enqueueBotsChanged(hostId: string, notice: BotChangeNotice): void {
    const existing = this.pendingBotsNotices.get(hostId);
    const merged = existing ? mergeBotChangeNotices(existing, notice) : notice;
    this.pendingBotsNotices.set(hostId, merged);
    this.clearTimerFromMap(this.botsTimers, hostId);
    const timer = setTimeout(() => {
      this.botsTimers.delete(hostId);
      const pending = this.pendingBotsNotices.get(hostId);
      this.pendingBotsNotices.delete(hostId);
      if (pending && this.deps.isAlive(hostId)) {
        this.deps.onBotsChanged(hostId, pending);
      }
    }, EVENT_COALESCE_MS);
    this.botsTimers.set(hostId, timer);
  }

  private scheduleSimpleDebounce(
    timers: Map<string, number>,
    hostId: string,
    callback: () => void
  ): void {
    this.clearTimerFromMap(timers, hostId);
    const timer = setTimeout(() => {
      timers.delete(hostId);
      if (this.deps.isAlive(hostId)) {
        callback();
      }
    }, EVENT_COALESCE_MS);
    timers.set(hostId, timer);
  }

  private scheduleRetry(hostId: string): void {
    if (this.unsupportedHosts.has(hostId) || !this.deps.isAlive(hostId)) {
      return;
    }
    this.clearRetryTimer(hostId);
    const attempt = this.retryAttempts.get(hostId) ?? 0;
    const delayMs = RETRY_BACKOFF_MS[Math.min(attempt, RETRY_BACKOFF_MS.length - 1)];
    this.retryAttempts.set(hostId, attempt + 1);
    const timer = setTimeout(() => {
      this.retryTimers.delete(hostId);
      const logical = this.deps.getClient(hostId);
      if (logical && logical.isAuthenticated() && this.deps.isAlive(hostId)) {
        this.ensureSubscribed(hostId);
      }
    }, delayMs);
    this.retryTimers.set(hostId, timer);
  }

  private clearRetryTimer(hostId: string): void {
    this.clearTimerFromMap(this.retryTimers, hostId);
  }

  private clearTimerFromMap(timers: Map<string, number>, hostId: string): void {
    const timer = timers.get(hostId);
    if (timer !== undefined) {
      clearTimeout(timer);
      timers.delete(hostId);
    }
  }
}

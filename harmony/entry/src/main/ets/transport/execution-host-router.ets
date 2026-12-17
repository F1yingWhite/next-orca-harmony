import { I18nParams, t } from '../i18n/harmony-i18n';
import { extractSessionIdFromPaneKey } from '../application/relayed-route-extract';
import { RpcRefusal, RpcResponse } from '../protocol/reply-readers';
import { DirectTransport } from './direct-transport';
import {
  ConnectionState,
  isRuntimeExecutionHostId,
  RpcEnvelopeFields,
  StreamListener
} from './transport-types';

export interface ExecutionHostTargetInfo {
  hostId: string;
  label: string;
  relay: string;
  isWsl: boolean;
  stoppedOnDesktop: boolean;
  unavailableOnDesktop: boolean;
}

export interface RelayedWorkspaceRouteEntry {
  worktreeId: string;
  executionHostId: string;
  path: string;
  terminalHandles: string[];
  sessionIds: string[];
  paneKeys: string[];
}

export interface ExecutionHostRouteVerdict {
  allowed: boolean;
  code: string;
  message: string;
}

const DESKTOP_ONLY_EXACT_METHODS: Set<string> = new Set([
  'status.get',
  'worktree.ps',
  'ui.get',
  'settings.get',
  'host.platform'
]);

const DESKTOP_ONLY_PREFIXES: string[] = [
  'mobileRelay.',
  'runtime.',
  'notifications.',
  'pairing.',
  'accounts.',
  'stats.'
];

export function isDesktopOnlyRpcMethod(method: string): boolean {
  if (!method) {
    return true;
  }
  if (DESKTOP_ONLY_EXACT_METHODS.has(method)) {
    return true;
  }
  for (let i = 0; i < DESKTOP_ONLY_PREFIXES.length; i++) {
    if (method.startsWith(DESKTOP_ONLY_PREFIXES[i])) {
      return true;
    }
  }
  return false;
}

function stripWorktreeIdPrefix(raw: string): string {
  if (raw.startsWith('id:')) {
    return raw.slice(3);
  }
  return raw;
}

function nonEmptyString(value: Object | undefined): string {
  return typeof value === 'string' && value.length > 0 ? value : '';
}

function buildI18nNameParams(name: string): I18nParams {
  const params: I18nParams = {};
  params['name'] = name;
  return params;
}

/**
 * Tracks desktop-relayed execution hosts (`mobile.desktop-relay.v1`) and maps relayed
 * worktrees, terminals, sessions, and paths to their `runtime:<id>` executionHost envelope.
 * Local desktop worktrees are explicitly excluded so non-relayed calls never carry an envelope.
 */
export class ExecutionHostRouteRegistry {
  private desktopRelayCapable: boolean = false;
  private readonly relayedHosts: Map<string, ExecutionHostTargetInfo> = new Map();
  private readonly localWorktreeIds: Set<string> = new Set();
  private readonly worktreeToHost: Map<string, string> = new Map();
  private readonly pathToHost: Map<string, string> = new Map();
  private readonly terminalToHost: Map<string, string> = new Map();
  private readonly sessionToHost: Map<string, string> = new Map();
  private readonly paneToHost: Map<string, string> = new Map();

  setDesktopRelayCapable(capable: boolean): void {
    this.desktopRelayCapable = capable;
  }

  isDesktopRelayCapable(): boolean {
    return this.desktopRelayCapable;
  }

  getRelayedHost(executionHostId: string): ExecutionHostTargetInfo | undefined {
    return this.relayedHosts.get(executionHostId);
  }

  replaceLocalWorktrees(worktreeIds: string[]): void {
    this.localWorktreeIds.clear();
    for (let i = 0; i < worktreeIds.length; i++) {
      const id = worktreeIds[i];
      if (!id) {
        continue;
      }
      this.localWorktreeIds.add(id);
      if (id.startsWith('folder:')) {
        this.localWorktreeIds.add(id.slice('folder:'.length));
      }
      // Local desktop worktrees always win over any stale relayed mapping.
      this.worktreeToHost.delete(id);
    }
  }

  replaceRelayedCatalog(hosts: ExecutionHostTargetInfo[], entries: RelayedWorkspaceRouteEntry[]): void {
    this.relayedHosts.clear();
    const activeHostIds: Set<string> = new Set();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (!isRuntimeExecutionHostId(host.hostId)) {
        continue;
      }
      this.relayedHosts.set(host.hostId, host);
      activeHostIds.add(host.hostId);
    }

    this.worktreeToHost.clear();
    this.pathToHost.clear();

    // Prune terminal/session/pane mappings for servers no longer listed by the desktop.
    this.pruneMapByActiveHosts(this.terminalToHost, activeHostIds);
    this.pruneMapByActiveHosts(this.sessionToHost, activeHostIds);
    this.pruneMapByActiveHosts(this.paneToHost, activeHostIds);

    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (!entry.worktreeId || !isRuntimeExecutionHostId(entry.executionHostId)) {
        continue;
      }
      if (this.localWorktreeIds.has(entry.worktreeId)) {
        continue;
      }
      this.worktreeToHost.set(entry.worktreeId, entry.executionHostId);
      if (entry.worktreeId.startsWith('folder:')) {
        const bareFolderId = entry.worktreeId.slice('folder:'.length);
        if (bareFolderId && !this.localWorktreeIds.has(bareFolderId)) {
          this.worktreeToHost.set(bareFolderId, entry.executionHostId);
        }
      }
      if (entry.path) {
        this.pathToHost.set(entry.path, entry.executionHostId);
      }
      for (let j = 0; j < entry.terminalHandles.length; j++) {
        const handle = entry.terminalHandles[j];
        if (handle) {
          this.terminalToHost.set(handle, entry.executionHostId);
        }
      }
      for (let j = 0; j < entry.sessionIds.length; j++) {
        const sid = entry.sessionIds[j];
        if (sid) {
          this.sessionToHost.set(sid, entry.executionHostId);
        }
      }
      for (let j = 0; j < entry.paneKeys.length; j++) {
        const paneKey = entry.paneKeys[j];
        if (paneKey) {
          this.paneToHost.set(paneKey, entry.executionHostId);
        }
      }
    }
  }

  registerSessionTabs(
    worktreeId: string,
    executionHostId: string,
    terminalHandles: string[],
    sessionIds: string[],
    paneKeys: string[]
  ): void {
    if (!isRuntimeExecutionHostId(executionHostId)) {
      return;
    }
    if (worktreeId && !this.localWorktreeIds.has(worktreeId)) {
      this.worktreeToHost.set(worktreeId, executionHostId);
    }
    for (let i = 0; i < terminalHandles.length; i++) {
      if (terminalHandles[i]) {
        this.terminalToHost.set(terminalHandles[i], executionHostId);
      }
    }
    for (let i = 0; i < sessionIds.length; i++) {
      if (sessionIds[i]) {
        this.sessionToHost.set(sessionIds[i], executionHostId);
      }
    }
    for (let i = 0; i < paneKeys.length; i++) {
      if (paneKeys[i]) {
        this.paneToHost.set(paneKeys[i], executionHostId);
      }
    }
  }

  registerResponseResources(executionHostId: string, result: Object | undefined): void {
    if (!isRuntimeExecutionHostId(executionHostId) || !result || typeof result !== 'object' || Array.isArray(result)) {
      return;
    }
    const rec = result as Record<string, Object>;
    const terminal = nonEmptyString(rec['terminal']) || nonEmptyString(rec['handle']);
    if (terminal) {
      this.terminalToHost.set(terminal, executionHostId);
    }
    const sessionId = nonEmptyString(rec['sessionId']);
    if (sessionId) {
      this.sessionToHost.set(sessionId, executionHostId);
    }
    const paneKey = nonEmptyString(rec['paneKey']);
    if (paneKey) {
      this.paneToHost.set(paneKey, executionHostId);
    }
    const worktreeId = nonEmptyString(rec['worktreeId']);
    if (worktreeId && !this.localWorktreeIds.has(worktreeId)) {
      this.worktreeToHost.set(worktreeId, executionHostId);
    }
    const sessionObj = rec['session'];
    if (sessionObj && typeof sessionObj === 'object' && !Array.isArray(sessionObj)) {
      const sRec = sessionObj as Record<string, Object>;
      const nestedSid = nonEmptyString(sRec['sessionId']) || nonEmptyString(sRec['id']);
      if (nestedSid) {
        this.sessionToHost.set(nestedSid, executionHostId);
      }
      const nestedTerminal = nonEmptyString(sRec['terminal']);
      if (nestedTerminal) {
        this.terminalToHost.set(nestedTerminal, executionHostId);
      }
    }
  }

  resolveExecutionHostForWorktree(worktreeId: string): string | undefined {
    if (!worktreeId) {
      return undefined;
    }
    const normalized = stripWorktreeIdPrefix(worktreeId);
    if (this.localWorktreeIds.has(normalized) || this.localWorktreeIds.has(worktreeId)) {
      return undefined;
    }
    return this.worktreeToHost.get(normalized) ?? this.worktreeToHost.get(worktreeId);
  }

  resolveExecutionHostForParams(method: string, params?: Object): string | undefined {
    if (isDesktopOnlyRpcMethod(method)) {
      return undefined;
    }
    if (!params || typeof params !== 'object' || Array.isArray(params)) {
      return undefined;
    }
    const rec = params as Record<string, Object>;

    const explicitHost = nonEmptyString(rec['executionHostId']);
    if (isRuntimeExecutionHostId(explicitHost)) {
      return explicitHost;
    }

    const worktreeCandidate =
      nonEmptyString(rec['worktree']) ||
      nonEmptyString(rec['worktreeId']) ||
      nonEmptyString(rec['workspaceId']);
    if (worktreeCandidate) {
      const resolved = this.resolveExecutionHostForWorktree(worktreeCandidate);
      if (resolved) {
        return resolved;
      }
    }

    const folderId = nonEmptyString(rec['folderWorkspaceId']);
    if (folderId) {
      const resolved =
        this.resolveExecutionHostForWorktree('folder:' + folderId) ??
        this.resolveExecutionHostForWorktree(folderId);
      if (resolved) {
        return resolved;
      }
    }

    const terminal = nonEmptyString(rec['terminal']);
    if (terminal) {
      const resolved = this.terminalToHost.get(terminal);
      if (resolved) {
        return resolved;
      }
    }

    const sessionId =
      nonEmptyString(rec['sessionId']) ||
      nonEmptyString(rec['chatSessionId']) ||
      nonEmptyString(rec['agentSessionId']);
    if (sessionId) {
      const resolved = this.sessionToHost.get(sessionId);
      if (resolved) {
        return resolved;
      }
    }

    const paneKey = nonEmptyString(rec['paneKey']) || nonEmptyString(rec['pane']);
    if (paneKey) {
      const resolved = this.paneToHost.get(paneKey);
      if (resolved) {
        return resolved;
      }
      const extractedSession = extractSessionIdFromPaneKey(paneKey);
      if (extractedSession) {
        const bySession = this.sessionToHost.get(extractedSession);
        if (bySession) {
          return bySession;
        }
      }
    }

    const paneKeys = rec['paneKeys'];
    if (Array.isArray(paneKeys)) {
      const list = paneKeys as Object[];
      for (let i = 0; i < list.length; i++) {
        const entry = nonEmptyString(list[i]);
        if (!entry) {
          continue;
        }
        const byPane = this.paneToHost.get(entry);
        if (byPane) {
          return byPane;
        }
        const extracted = extractSessionIdFromPaneKey(entry);
        if (extracted) {
          const bySession = this.sessionToHost.get(extracted);
          if (bySession) {
            return bySession;
          }
        }
      }
    }

    const selector = rec['selector'];
    if (selector && typeof selector === 'object' && !Array.isArray(selector)) {
      const selRec = selector as Record<string, Object>;
      const selWorktree =
        nonEmptyString(selRec['worktree']) ||
        nonEmptyString(selRec['worktreeId']) ||
        nonEmptyString(selRec['workspaceId']);
      if (selWorktree) {
        const resolved = this.resolveExecutionHostForWorktree(selWorktree);
        if (resolved) {
          return resolved;
        }
      }
      const selFolder = nonEmptyString(selRec['folderWorkspaceId']);
      if (selFolder) {
        const resolved =
          this.resolveExecutionHostForWorktree('folder:' + selFolder) ??
          this.resolveExecutionHostForWorktree(selFolder);
        if (resolved) {
          return resolved;
        }
      }
      const selPath = nonEmptyString(selRec['path']) || nonEmptyString(selRec['rootPath']);
      if (selPath) {
        const resolved = this.pathToHost.get(selPath);
        if (resolved) {
          return resolved;
        }
      }
    }

    const pathCandidate =
      nonEmptyString(rec['cwd']) ||
      nonEmptyString(rec['rootPath']) ||
      nonEmptyString(rec['worktreePath']);
    if (pathCandidate) {
      const resolved = this.pathToHost.get(pathCandidate);
      if (resolved) {
        return resolved;
      }
    }

    return undefined;
  }

  validateRoute(executionHostId: string): ExecutionHostRouteVerdict {
    if (!isRuntimeExecutionHostId(executionHostId)) {
      return { allowed: true, code: '', message: '' };
    }
    if (!this.desktopRelayCapable) {
      return {
        allowed: false,
        code: 'remote_runtime_unavailable',
        message: t('hosts.relay.desktopRelayUnsupported')
      };
    }
    const host = this.relayedHosts.get(executionHostId);
    if (!host) {
      return { allowed: true, code: '', message: '' };
    }
    if (host.stoppedOnDesktop) {
      return {
        allowed: false,
        code: 'remote_runtime_unavailable',
        message: t('hosts.relay.serverStopped', buildI18nNameParams(host.label))
      };
    }
    if (host.relay === 'update-needed') {
      return {
        allowed: false,
        code: 'remote_runtime_unavailable',
        message: t('hosts.relay.serverUpdateNeeded', buildI18nNameParams(host.label))
      };
    }
    if (host.relay !== 'ready' || host.unavailableOnDesktop) {
      return {
        allowed: false,
        code: 'remote_runtime_unavailable',
        message: t('hosts.relay.serverUnavailable', buildI18nNameParams(host.label))
      };
    }
    return { allowed: true, code: '', message: '' };
  }

  clear(): void {
    this.desktopRelayCapable = false;
    this.relayedHosts.clear();
    this.localWorktreeIds.clear();
    this.worktreeToHost.clear();
    this.pathToHost.clear();
    this.terminalToHost.clear();
    this.sessionToHost.clear();
    this.paneToHost.clear();
  }

  private pruneMapByActiveHosts(map: Map<string, string>, activeHostIds: Set<string>): void {
    const staleKeys: string[] = [];
    map.forEach((hostId: string, key: string) => {
      if (!activeHostIds.has(hostId)) {
        staleKeys.push(key);
      }
    });
    for (let i = 0; i < staleKeys.length; i++) {
      map.delete(staleKeys[i]);
    }
  }
}

/**
 * Execution-host-scoped view over a desktop's shared `DirectTransport` / `LogicalRpcTransport`.
 * Stamps `executionHost` on every request and subscription without owning the underlying socket.
 */
export class ExecutionHostScopedTransport extends DirectTransport {
  private readonly base: DirectTransport;
  readonly executionHostId: string;
  private readonly router: ExecutionHostRouteRegistry | null;

  constructor(
    base: DirectTransport,
    executionHostId: string,
    router: ExecutionHostRouteRegistry | null = null
  ) {
    super();
    this.base = base;
    this.executionHostId = executionHostId;
    this.router = router;
  }

  private buildEnvelope(override?: RpcEnvelopeFields): RpcEnvelopeFields {
    const target = override && isRuntimeExecutionHostId(override.executionHost)
      ? (override.executionHost as string)
      : this.executionHostId;
    return { executionHost: target };
  }

  getExecutionHostRouter(): ExecutionHostRouteRegistry | null {
    return this.router;
  }

  get lastInboundAt(): number {
    return this.base.lastInboundAt;
  }

  get ewmaRttMs(): number | null {
    return this.base.ewmaRttMs;
  }

  isAuthenticated(): boolean {
    return this.base.isAuthenticated();
  }

  getConnectionState(): ConnectionState {
    return this.base.getConnectionState();
  }

  getReconnectAttempt(): number {
    return this.base.getReconnectAttempt();
  }

  addConnectionListener(listener: (connected: boolean) => void): () => void {
    return this.base.addConnectionListener(listener);
  }

  addStateListener(listener: (state: ConnectionState) => void): () => void {
    return this.base.addStateListener(listener);
  }

  notifyForeground(reason?: string): void {
    this.base.notifyForeground(reason);
  }

  probeLivenessNow(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.base.probeLivenessNow(decisiveTimeoutMs, missedLimit);
  }

  probeAfterBackground(decisiveTimeoutMs?: number, missedLimit?: number): void {
    this.base.probeAfterBackground(decisiveTimeoutMs, missedLimit);
  }

  updateTerminalSubscriptionViewport(terminal: string, cols: number, rows: number): void {
    this.base.updateTerminalSubscriptionViewport(terminal, cols, rows);
  }

  subscribe(
    method: string,
    params: Object,
    listener: StreamListener,
    envelope?: RpcEnvelopeFields
  ): string {
    const effective = this.buildEnvelope(envelope);
    if (this.router && effective.executionHost) {
      const verdict = this.router.validateRoute(effective.executionHost);
      if (!verdict.allowed) {
        throw new RpcRefusal(verdict.message, verdict.code, false);
      }
    }
    return this.base.subscribe(method, params, listener, effective);
  }

  async request(
    method: string,
    params?: Object,
    listener?: StreamListener,
    timeoutMs?: number,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse> {
    const effective = this.buildEnvelope(envelope);
    if (this.router && effective.executionHost) {
      const verdict = this.router.validateRoute(effective.executionHost);
      if (!verdict.allowed) {
        throw new RpcRefusal(verdict.message, verdict.code, false);
      }
    }
    return await this.base.request(method, params, listener, timeoutMs, effective);
  }

  async unsubscribe(requestId: string): Promise<void> {
    await this.base.unsubscribe(requestId);
  }

  close(): void {
    // Scoped views never close the shared desktop transport.
  }
}

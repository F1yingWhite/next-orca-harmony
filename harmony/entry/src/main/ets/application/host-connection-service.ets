import { common } from '@kit.AbilityKit';
import { t } from '../i18n/harmony-i18n';
import { ConnectionLogEntry } from '../mobile/orca-mobile';
import { LocalNotificationController } from '../notifications/local-notification-controller';
import { PushKitService } from '../platform/contracts';
import { HostStore, PairedHost } from '../persistence/host-store';
import { evaluateCompat } from '../protocol/protocol-version';
import { readStatus } from '../protocol/reply-readers';
import { PairingOffer } from '../security/pairing-codec';
import { ConnectionState, DirectTransport } from '../transport/direct-transport';
import { ExecutionHostScopedTransport } from '../transport/execution-host-router';
import { DECISIVE_PROBE_TIMEOUT_MS, LAN_RESUME_PROBE_TIMEOUT_MS } from '../transport/liveness-watchdog';
import { LogicalRpcTransport } from '../transport/logical-transport';
import { scopeTransportToExecutionHost } from '../transport/scoped-execution-host-transport';
import { DialCancelToken, MultipathDialer } from '../transport/multipath-dialer';
import { appLifecycleBus, networkMonitor } from '../transport/network-monitor';
import { PathHealthStore } from '../transport/path-health';
import { RelayTransport } from '../transport/relay-transport';
import { onTailscaleStatusChange, TailscaleStatus } from '../transport/tailscale-bridge';
import {
  ConnectionPath,
  ConnectionPreference,
  isRuntimeExecutionHostId,
  NetworkSnapshot,
  PathHealthSnapshot
} from '../transport/transport-types';
import { loadWorkspaces, Workspace } from './agent-catalog-service';
import { AUTH_REJECTION_BUDGET, HostDialService, hostIdForPublicKey, numberField, stringArrayField } from './host-dial-service';
import { BotChangeNotice, HostClientEventsSync } from './host-client-events-sync';
import { HostDirectProbeService } from './host-direct-probe-service';
import { HostNotificationSync } from './host-notification-sync';
import {
  HostPairedServerAsksService,
  PairedServerAskCard,
  PairedServerAskDecision
} from './host-paired-server-asks-service';
import { HostRelayLeaseService } from './host-relay-lease-service';
import {
  extractRelayedRouteEntries,
  HostRelayServersService,
  MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY,
  RelayedServerInfo,
  RelayedServerTooLargeEntry,
  RelayedServerWorktreesSnapshot
} from './host-relay-servers-service';
import { extractHostDesktopIdentity, HostDesktopIdentity } from './host-updates-service';

const MAX_CONNECTION_DIAG_EVENTS = 60;

const RELAY_EVENT_COALESCE_MS = 250;

export class HostConnectionService {
  readonly hosts: HostStore;
  readonly notifications: LocalNotificationController = new LocalNotificationController();
  readonly pathHealth: PathHealthStore = new PathHealthStore();
  readonly relayServers: HostRelayServersService = new HostRelayServersService();
  readonly pairedServerAsks: HostPairedServerAsksService = new HostPairedServerAsksService();
  private readonly clients: Map<string, LogicalRpcTransport> = new Map();
  private readonly scopedClients: Map<string, Map<string, ExecutionHostScopedTransport>> = new Map();
  private readonly relayClientEventUnsubs: Map<string, () => void> = new Map();
  private readonly relayHostsChangedTimers: Map<string, number> = new Map();
  private readonly relayHostRowsChangedTimers: Map<string, number> = new Map();
  private readonly removed: Set<string> = new Set();
  private shuttingDown: boolean = false;
  private foreground: boolean = true;
  private lastNetworkFingerprint: string | null = null;
  private readonly unsubNetwork: () => void;
  private readonly unsubLifecycle: () => void;
  private readonly unsubTailscale: () => void;
  private pushController: PushKitService | null = null;
  private unsubPushToken: (() => void) | null = null;

  private readonly directProbe: HostDirectProbeService;
  private readonly relayLease: HostRelayLeaseService;
  private readonly dialService: HostDialService;
  private readonly notificationSync: HostNotificationSync;
  private readonly clientEventsSync: HostClientEventsSync;

  readonly capabilities: Map<string, string[]> = new Map();
  readonly activePaths: Map<string, ConnectionPath> = new Map();
  readonly hostIdentities: Map<string, HostDesktopIdentity> = new Map();
  private readonly connectionEvents: Map<string, ConnectionLogEntry[]> = new Map();
  private diagEventSeq: number = 0;
  onHostsChanged: () => void = () => {};
  onStateChange: (hostId: string, state: ConnectionState) => void = () => {};
  onPathChange: (hostId: string, path: ConnectionPath) => void = () => {};
  onCapabilities: (hostId: string, capabilities: string[]) => void = () => {};
  onWorkspaces: (hostId: string, workspaces: Workspace[], installationId: string) => void = () => {};
  onRelayedServers: (hostId: string, workspaces: Workspace[], tooLarge: RelayedServerTooLargeEntry[]) => void = () => {};
  onRelayedHosts: (hostId: string, hosts: RelayedServerInfo[]) => void = () => {};
  onAgentTaskCompleted: (hostId: string, workspace: string, pane: string) => void = () => {};
  onActivitySignal: (hostId: string) => void = () => {};
  onClientEventsReplay: (hostId: string) => void = () => {};
  onBotsChanged: (hostId: string, notice: BotChangeNotice) => void = () => {};
  onAutomationsChanged: (hostId: string) => void = () => {};
  onActivityMarksChanged: (hostId: string) => void = () => {};
  onWorkspacesChanged: (hostId: string) => void = () => {};
  onRelayedServersChanged: (hostId: string) => void = () => {};
  onPeerMailReturned: (hostId: string) => void = () => {};
  onAgentCliUpdateFinished: (hostId: string, agent: string) => void = () => {};
  onSshStateChanged: (hostId: string, targetId: string, state: Record<string, Object> | null) => void = () => {};
  onSettingsChanged: (hostId: string, keys: string[]) => void = () => {};
  onGitStatusChanged: (hostId: string, repoId: string, worktreeIds: string[]) => void = () => {};
  onPullRequestChanged: (hostId: string, worktreeId: string, repoId: string, branch: string) => void = () => {};
  onError: (hostId: string, message: string) => void = () => {};
  onReconnected: (hostId: string) => void = () => {};

  constructor(context: common.Context) {
    this.hosts = new HostStore(context);
    this.notifications.initPersistence(context);
    this.foreground = appLifecycleBus.isForeground();

    this.directProbe = new HostDirectProbeService({
      hosts: this.hosts,
      pathHealth: this.pathHealth,
      activePaths: this.activePaths,
      getClient: (hostId: string): LogicalRpcTransport | undefined => this.clients.get(hostId),
      listHosts: (): PairedHost[] => this.listHosts(),
      isAlive: (hostId: string): boolean => !this.shuttingDown && this.foreground && !this.removed.has(hostId),
      isOpening: (hostId: string): boolean => this.dialService.isOpening(hostId),
      onAdoptDirect: (host: PairedHost, client: DirectTransport, path: ConnectionPath): void => {
        this.attachPhysical(host, client, path, true);
        if (host.relay) {
          void this.relayLease.maybeRotateRelayCredential(host, client, this.pathHealth.isRelayAuthRejected(host.id));
        }
      },
      onHostsChanged: (): void => this.onHostsChanged()
    });

    this.relayLease = new HostRelayLeaseService({
      hosts: this.hosts,
      pathHealth: this.pathHealth,
      getDialer: (): MultipathDialer => this.dialService.dialer,
      clients: this.clients,
      activePaths: this.activePaths,
      listHosts: (): PairedHost[] => this.listHosts(),
      isAlive: (hostId: string): boolean => !this.shuttingDown && this.foreground && !this.removed.has(hostId),
      isOpening: (hostId: string): boolean => this.dialService.isOpening(hostId),
      registerOpeningSlot: (hostId: string, cancel: DialCancelToken, promise: Promise<void>): number =>
        this.dialService.registerOpeningSlot(hostId, cancel, promise),
      isCurrentOpeningSlot: (hostId: string, generation: number): boolean =>
        this.dialService.isCurrentOpeningSlot(hostId, generation),
      clearOpeningSlot: (hostId: string, generation: number): void => {
        this.dialService.clearOpeningSlot(hostId, generation);
      },
      attachPhysical: (host: PairedHost, physical: DirectTransport, path: ConnectionPath, seamless: boolean): void => {
        this.attachPhysical(host, physical, path, seamless);
      },
      onHostsChanged: (): void => this.onHostsChanged(),
      onStateChange: (hostId: string, state: ConnectionState): void => this.onStateChange(hostId, state)
    });

    this.notificationSync = new HostNotificationSync({
      notifications: this.notifications,
      getPushController: (): PushKitService | null => this.pushController,
      getClient: (hostId: string): LogicalRpcTransport | undefined => this.clients.get(hostId),
      requireClient: (hostId: string): DirectTransport => this.client(hostId),
      isAlive: (hostId: string): boolean => !this.shuttingDown && this.foreground && !this.removed.has(hostId),
      onAgentTaskCompleted: (hostId: string, workspace: string, pane: string): void => {
        this.onAgentTaskCompleted(hostId, workspace, pane);
      },
      onActivitySignal: (hostId: string): void => this.onActivitySignal(hostId)
    });

    this.clientEventsSync = new HostClientEventsSync({
      getClient: (hostId: string): LogicalRpcTransport | undefined => this.clients.get(hostId),
      isAlive: (hostId: string): boolean => !this.shuttingDown && this.foreground && !this.removed.has(hostId),
      onReplayReady: (hostId: string): void => this.onClientEventsReplay(hostId),
      onBotsChanged: (hostId: string, notice: BotChangeNotice): void => this.onBotsChanged(hostId, notice),
      onAutomationsChanged: (hostId: string): void => this.onAutomationsChanged(hostId),
      onActivityMarksChanged: (hostId: string): void => this.onActivityMarksChanged(hostId),
      onWorkspacesChanged: (hostId: string): void => this.onWorkspacesChanged(hostId),
      onRelayedServersChanged: (hostId: string): void => {
        void this.refreshRelayedServers(hostId);
        this.onRelayedServersChanged(hostId);
      },
      onPeerMailReturned: (hostId: string): void => this.onPeerMailReturned(hostId),
      onAgentCliUpdateFinished: (hostId: string, agent: string): void => {
        this.onAgentCliUpdateFinished(hostId, agent);
      },
      onSshStateChanged: (hostId: string, targetId: string, state: Record<string, Object> | null): void => {
        this.onSshStateChanged(hostId, targetId, state);
        this.onWorkspacesChanged(hostId);
      },
      onSettingsChanged: (hostId: string, keys: string[]): void => {
        this.onSettingsChanged(hostId, keys);
      },
      onGitStatusChanged: (hostId: string, repoId: string, worktreeIds: string[]): void => {
        this.onGitStatusChanged(hostId, repoId, worktreeIds);
      },
      onPullRequestChanged: (hostId: string, worktreeId: string, repoId: string, branch: string): void => {
        this.onPullRequestChanged(hostId, worktreeId, repoId, branch);
        this.onWorkspacesChanged(hostId);
      }
    });

    this.dialService = new HostDialService({
      hosts: this.hosts,
      pathHealth: this.pathHealth,
      relayLease: this.relayLease,
      clients: this.clients,
      activePaths: this.activePaths,
      listHosts: (): PairedHost[] => this.listHosts(),
      isAlive: (hostId: string): boolean => !this.shuttingDown && this.foreground && !this.removed.has(hostId),
      isShuttingDownOrRemoved: (hostId: string): boolean => this.shuttingDown || this.removed.has(hostId),
      isForeground: (): boolean => this.foreground,
      attachPhysical: (host: PairedHost, physical: DirectTransport, path: ConnectionPath, seamless: boolean): void => {
        this.attachPhysical(host, physical, path, seamless);
      },
      stopDirectReturnProbe: (hostId: string): void => this.directProbe.stopDirectReturnProbe(hostId),
      followDirectEndpoints: (host: PairedHost, client: DirectTransport, onRelay: boolean = false): Promise<void> =>
        this.directProbe.followDirectEndpoints(host, client, onRelay),
      discoverTailscalePeer: (host: PairedHost): Promise<boolean> =>
        this.directProbe.discoverAndAdoptTailscalePeer(host),
      subscribeNotifications: (host: PairedHost): void => this.notificationSync.subscribeNotifications(host),
      refreshHost: (hostId: string): Promise<void> => this.refresh(hostId),
      onHostsChanged: (): void => this.onHostsChanged(),
      onCapabilities: (hostId: string, capabilities: string[]): void => {
        this.capabilities.set(hostId, capabilities);
        const logical = this.clients.get(hostId);
        if (logical) {
          logical.getExecutionHostRouter().setDesktopRelayCapable(
            capabilities.includes(MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY)
          );
        }
        this.onCapabilities(hostId, capabilities);
      },
      onStateChange: (hostId: string, state: ConnectionState): void => this.onStateChange(hostId, state),
      onError: (hostId: string, message: string): void => this.onError(hostId, message),
      onReconnected: (hostId: string): void => this.onReconnected(hostId)
    });

    networkMonitor.start();
    this.unsubNetwork = networkMonitor.subscribe((snapshot: NetworkSnapshot) => {
      this.onNetworkChanged(snapshot);
    });
    this.unsubLifecycle = appLifecycleBus.subscribe((fg: boolean) => {
      if (fg) {
        this.onForeground();
      } else {
        this.onBackground();
      }
    });
    this.unsubTailscale = onTailscaleStatusChange((status: TailscaleStatus) => {
      this.onTailscaleStatusChanged(status);
    });
  }

  attachPushController(push: PushKitService | null): void {
    if (this.unsubPushToken) {
      this.unsubPushToken();
      this.unsubPushToken = null;
    }
    this.pushController = push;
    if (!push) {
      return;
    }
    this.unsubPushToken = push.subscribeTokenReady(() => {
      this.registerPushForConnectedHosts();
    });
    if (push.getCachedToken().trim().length > 0) {
      this.registerPushForConnectedHosts();
    }
  }

  registerPushForConnectedHosts(force: boolean = false): void {
    if (this.shuttingDown || !this.pushController) {
      return;
    }
    this.clients.forEach((logical: LogicalRpcTransport, hostId: string) => {
      if (logical.isAuthenticated() && !this.removed.has(hostId)) {
        void this.notificationSync.registerPushForHost(hostId, force);
      }
    });
  }

  isClientEventsReady(hostId: string): boolean {
    return this.clientEventsSync.isReady(hostId);
  }

  listHosts(): PairedHost[] {
    return this.hosts.listHosts();
  }

  getPathHealth(hostId: string): PathHealthSnapshot[] {
    return this.pathHealth.getAllSnapshots(hostId);
  }

  getHostIdentity(hostId: string): HostDesktopIdentity | undefined {
    return this.hostIdentities.get(hostId);
  }

  getConnectionEvents(hostId: string): ConnectionLogEntry[] {
    return this.connectionEvents.get(hostId) ?? [];
  }

  private recordConnectionEvent(hostId: string, entry: ConnectionLogEntry): void {
    let list = this.connectionEvents.get(hostId);
    if (!list) {
      list = [];
      this.connectionEvents.set(hostId, list);
    }
    list.push(entry);
    if (list.length > MAX_CONNECTION_DIAG_EVENTS) {
      list.splice(0, list.length - MAX_CONNECTION_DIAG_EVENTS);
    }
  }

  private pushHostDiagEvent(
    hostId: string,
    level: 'info' | 'success' | 'warn' | 'error',
    code: string,
    message: string,
    path?: ConnectionPath,
    detail?: string,
    relayCloseCode?: number,
    relayOriginKind?: 'edge' | 'cell' | 'director' | 'other',
    relayCredentialRejected?: boolean
  ): void {
    const entry: ConnectionLogEntry = {
      id: `diag-${++this.diagEventSeq}`,
      ts: Date.now(),
      level,
      code,
      message,
      path,
      detail,
      relayCloseCode,
      relayOriginKind,
      relayCredentialRejected
    };
    this.recordConnectionEvent(hostId, entry);
  }

  resetHostPathHealth(hostId: string): void {
    this.pathHealth.resetHost(hostId);
  }

  client(hostId: string): DirectTransport {
    const client = this.clients.get(hostId);
    if (!client) {
      throw new Error(t('application.hostConnection.notConnected'));
    }
    return client;
  }

  clientForExecutionHost(hostId: string, executionHost?: string): DirectTransport {
    const base = this.client(hostId);
    return scopeTransportToExecutionHost(base, executionHost);
  }

  logicalClient(hostId: string): LogicalRpcTransport {
    const client = this.clients.get(hostId);
    if (!client) {
      throw new Error(t('application.hostConnection.notConnected'));
    }
    return client;
  }

  scopedClient(hostId: string, executionHostId?: string): DirectTransport {
    const logical = this.logicalClient(hostId);
    if (!executionHostId || !isRuntimeExecutionHostId(executionHostId)) {
      return logical;
    }
    let byExecHost = this.scopedClients.get(hostId);
    if (!byExecHost) {
      byExecHost = new Map<string, ExecutionHostScopedTransport>();
      this.scopedClients.set(hostId, byExecHost);
    }
    let scoped = byExecHost.get(executionHostId);
    if (!scoped) {
      scoped = new ExecutionHostScopedTransport(logical, executionHostId, logical.getExecutionHostRouter());
      byExecHost.set(executionHostId, scoped);
    }
    return scoped;
  }

  executionHostForWorkspace(hostId: string, workspaceId: string): string | undefined {
    const logical = this.clients.get(hostId);
    if (!logical || !workspaceId) {
      return undefined;
    }
    return logical.getExecutionHostRouter().resolveExecutionHostForWorktree(workspaceId);
  }

  clientForWorkspace(hostId: string, workspaceId: string): DirectTransport {
    const execHost = this.executionHostForWorkspace(hostId, workspaceId);
    return this.scopedClient(hostId, execHost);
  }

  async suggestedVpn(host: PairedHost): Promise<string[]> {
    return this.directProbe.suggestedVpn(this.clients.get(host.id));
  }

  async verifyVpn(host: PairedHost, endpoint: string): Promise<boolean> {
    return this.directProbe.verifyVpn(host, endpoint);
  }

  async clearVpnEndpoint(hostId: string): Promise<void> {
    await this.hosts.setVpnEndpoint(hostId, undefined);
    this.onHostsChanged();
  }

  async setConnectionPreference(hostId: string, pref: ConnectionPreference): Promise<void> {
    await this.hosts.setConnectionPreference(hostId, pref);
    this.onHostsChanged();
    const updated = this.listHosts().find((item: PairedHost) => item.id === hostId);
    if (!updated) {
      return;
    }
    this.dialService.clearHost(hostId);
    this.directProbe.stopDirectReturnProbe(hostId);
    this.relayLease.clearRelayLeaseTimer(hostId);
    this.pathHealth.resetHost(hostId);

    const existing = this.clients.get(hostId);
    if (existing) {
      existing.detachPhysical();
    }
    this.dialService.resetReconnectAttempt(hostId);
    await this.openHost(updated, true);
  }

  async pair(offer: PairingOffer): Promise<PairedHost> {
    this.removed.delete(hostIdForPublicKey(offer.publicKeyB64));
    return await this.dialService.pair(offer);
  }

  async openHost(host: PairedHost, forceFresh: boolean = false, silent: boolean = false): Promise<void> {
    this.removed.delete(host.id);
    return this.dialService.openHost(host, forceFresh, silent);
  }

  private applyRelayedSnapshot(hostId: string, snapshot: RelayedServerWorktreesSnapshot): void {
    if (this.shuttingDown || this.removed.has(hostId)) {
      return;
    }
    const logical = this.clients.get(hostId);
    if (logical) {
      logical.getExecutionHostRouter().replaceRelayedCatalog(
        snapshot.hosts,
        extractRelayedRouteEntries(snapshot.workspaces)
      );
    }
    this.onRelayedHosts(hostId, snapshot.hosts);
    this.onRelayedServers(hostId, snapshot.workspaces, snapshot.tooLargeServers);
  }

  async refreshRelayedServers(hostId: string): Promise<void> {
    const client = this.clients.get(hostId);
    if (!client || !client.isAuthenticated() || this.shuttingDown || this.removed.has(hostId)) {
      return;
    }
    const caps = this.capabilities.get(hostId) ?? [];
    client.getExecutionHostRouter().setDesktopRelayCapable(caps.includes(MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY));
    try {
      const snapshot = await this.relayServers.loadRelayedServerWorktrees(hostId, client, caps);
      this.applyRelayedSnapshot(hostId, snapshot);
    } catch {
      // Ignore transient relay server refresh failures.
    }
  }

  async refreshRelayedServerRows(hostId: string, serverHostId: string): Promise<void> {
    const client = this.clients.get(hostId);
    if (!client || !client.isAuthenticated() || this.shuttingDown || this.removed.has(hostId)) {
      return;
    }
    const caps = this.capabilities.get(hostId) ?? [];
    const snapshot = await this.relayServers.refreshSingleServerWorktrees(hostId, serverHostId, client, caps);
    if (snapshot) {
      this.applyRelayedSnapshot(hostId, snapshot);
    }
  }

  async refreshWidgetHost(hostId: string): Promise<void> {
    if (this.shuttingDown || this.removed.has(hostId) || this.pathHealth.isAuthBlocked(hostId)) {
      return;
    }
    const logical = this.clients.get(hostId);
    if (logical?.isAuthenticated()) {
      try {
        await this.refresh(hostId);
        return;
      } catch (error) {
        if (logical.isAuthenticated()) {
          // The failed RPC can settle before the platform socket close callback.
          await new Promise<void>((resolve) => setTimeout(resolve, 250));
          if (logical.isAuthenticated()) {
            await this.refresh(hostId);
            return;
          }
        }
      }
    }
    // Harmony can suspend sockets while the launcher is visible. A widget tap gets
    // one normal dial (including its catalog read), without enabling background retries.
    const host = this.listHosts().find((item: PairedHost) => item.id === hostId);
    if (host && !this.shuttingDown && !this.removed.has(hostId) && !this.pathHealth.isAuthBlocked(hostId)) {
      await this.dialService.openHost(host, false, true);
      // The dialer treats its initial catalog load as best effort and suppresses
      // scheduled retries in the background. Confirm the catalog after cutover.
      if (this.clients.get(hostId)?.isAuthenticated() && !this.removed.has(hostId) && !this.shuttingDown) {
        await this.refresh(hostId);
      }
    }
  }

  async refresh(hostId: string): Promise<void> {
    const logical = this.logicalClient(hostId);
    const status = readStatus(await logical.request('status.get'));
    const identity = extractHostDesktopIdentity(status);
    if (identity.appVersion || identity.hostPlatform || identity.machineName || identity.installationId) {
      this.hostIdentities.set(hostId, identity);
    }
    const caps = stringArrayField(status, 'capabilities');
    this.capabilities.set(hostId, caps);
    logical.getExecutionHostRouter().setDesktopRelayCapable(caps.includes(MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY));
    this.onCapabilities(hostId, caps);
    const compat = evaluateCompat(numberField(status, 'protocolVersion'),
      numberField(status, 'minCompatibleMobileVersion'));
    if (!compat.compatible) {
      throw new Error(t('application.hostConnection.protocolIncompatible'));
    }
    const workspaces = await loadWorkspaces(logical);
    if (this.shuttingDown || this.removed.has(hostId) || this.clients.get(hostId) !== logical) {
      return;
    }
    const descriptor = status['hostDescriptor'] as Record<string, Object> | undefined;
    const installationId = descriptor?.['installationId'];
    logical.getExecutionHostRouter().replaceLocalWorktrees(workspaces.map((w: Workspace) => w.id));
    this.onWorkspaces(hostId, workspaces, typeof installationId === 'string' ? installationId : '');
    void this.relayServers.loadRelayedServerWorktrees(hostId, logical, caps).then((snapshot) => {
      this.applyRelayedSnapshot(hostId, snapshot);
    }).catch(() => {});
  }

  async retryTooLargeRelayedServers(hostId: string): Promise<void> {
    this.relayServers.requestRetryTooLarge(hostId);
    const client = this.clients.get(hostId);
    if (!client || !client.isAuthenticated()) {
      return;
    }
    const caps = this.capabilities.get(hostId) ?? [];
    const snapshot = await this.relayServers.loadRelayedServerWorktrees(hostId, client, caps);
    this.applyRelayedSnapshot(hostId, snapshot);
  }

  async listPairedServerAsks(hostId: string, botId?: string): Promise<PairedServerAskCard[]> {
    const client = this.clients.get(hostId);
    if (!client || !client.isAuthenticated()) {
      return [];
    }
    return this.pairedServerAsks.list(client, botId);
  }

  async decidePairedServerAsk(
    hostId: string,
    messageId: string,
    decision: PairedServerAskDecision
  ): Promise<boolean> {
    const client = this.clients.get(hostId);
    if (!client || !client.isAuthenticated()) {
      return false;
    }
    return this.pairedServerAsks.decide(hostId, client, messageId, decision);
  }

  async removeHost(host: PairedHost): Promise<void> {
    this.removed.add(host.id);
    this.dialService.clearHost(host.id);
    this.directProbe.stopDirectReturnProbe(host.id);
    this.directProbe.clearHostDiscovery(host.id);
    this.relayLease.clearHost(host.id);
    this.relayServers.clearHost(host.id);
    this.clearRelayEventTimersForHost(host.id);
    const unsubRelayEvents = this.relayClientEventUnsubs.get(host.id);
    if (unsubRelayEvents) {
      unsubRelayEvents();
      this.relayClientEventUnsubs.delete(host.id);
    }
    this.scopedClients.delete(host.id);
    this.pairedServerAsks.clearHost(host.id);
    this.notificationSync.clearHost(host.id);
    this.clientEventsSync.clearHost(host.id);
    this.pathHealth.resetHost(host.id);

    const client = this.clients.get(host.id);
    if (client) {
      client.getExecutionHostRouter().clear();
      client.onStateChange = () => {};
      client.close();
    }
    this.clients.delete(host.id);
    this.activePaths.delete(host.id);
    this.hostIdentities.delete(host.id);
    this.connectionEvents.delete(host.id);
    await this.notifications.removeHost(host);
    await this.hosts.removeHost(host);
    this.onHostsChanged();
  }

  closeAll(): void {
    this.shuttingDown = true;
    this.unsubNetwork();
    this.unsubLifecycle();
    this.unsubTailscale();
    if (this.unsubPushToken) {
      this.unsubPushToken();
      this.unsubPushToken = null;
    }
    this.dialService.clearAll();
    this.directProbe.stopAllProbes(true);
    this.relayLease.clearAll();
    this.relayServers.clearAll();
    this.clearAllRelayEventTimers();
    this.relayClientEventUnsubs.forEach((unsub: () => void) => unsub());
    this.relayClientEventUnsubs.clear();
    this.scopedClients.clear();
    this.pairedServerAsks.clearAll();
    this.notificationSync.clearAll();
    this.clientEventsSync.clearAll();
    this.clients.forEach((client: LogicalRpcTransport) => {
      client.getExecutionHostRouter().clear();
      client.onStateChange = () => {};
      client.close();
    });
    this.clients.clear();
    this.activePaths.clear();
    this.hostIdentities.clear();
    this.connectionEvents.clear();
  }

  private onNetworkChanged(snapshot: NetworkSnapshot): void {
    if (this.shuttingDown) {
      return;
    }
    const networkMoved = snapshot.fingerprint !== this.lastNetworkFingerprint;
    this.lastNetworkFingerprint = snapshot.fingerprint;
    this.pathHealth.onNetworkChanged(snapshot);
    if (!snapshot.online || !this.foreground) {
      return;
    }

    const hosts = this.listHosts();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (networkMoved) {
        this.pushHostDiagEvent(host.id, 'info', 'network-changed', `Network changed (${snapshot.bearer})`);
      }
      if (this.removed.has(host.id) || this.pathHealth.isAuthBlocked(host.id)) {
        continue;
      }
      const logical = this.clients.get(host.id);
      if (logical && logical.isAuthenticated()) {
        this.clientEventsSync.ensureSubscribed(host.id);
        const activePath = this.activePaths.get(host.id);
        // Verify active socket on network change unless traffic just arrived within the last 3s.
        if (Date.now() - logical.lastInboundAt >= 3000) {
          logical.probeLivenessNow(6000, 2);
        }
        if (networkMoved) {
          this.directProbe.onNetworkMoved(host, logical, activePath === 'relay');
        } else {
          void this.directProbe.followDirectEndpoints(host, logical, activePath === 'relay');
        }
        if (activePath === 'relay' &&
          (host.connectionPreference ?? 'auto') === 'auto' &&
          (snapshot.bearer === 'wifi' || snapshot.bearer === 'ethernet' || snapshot.bearer === 'vpn')) {
          this.directProbe.arriveOrStartDirectReturnProbe(host.id);
        }
      } else {
        this.dialService.clearReconnectTimer(host.id);
        this.dialService.resetReconnectAttempt(host.id);
        void this.openHost(host, false, true).catch(() => {});
      }
    }
  }

  private onTailscaleStatusChanged(status: TailscaleStatus): void {
    if (this.shuttingDown || !this.foreground || status !== 'running') {
      return;
    }
    const hosts = this.listHosts();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (this.removed.has(host.id) || this.pathHealth.isAuthBlocked(host.id)) {
        continue;
      }
      const logical = this.clients.get(host.id);
      if (logical && logical.isAuthenticated()) {
        if (this.activePaths.get(host.id) === 'relay' && (host.connectionPreference ?? 'auto') === 'auto') {
          this.directProbe.arriveOrStartDirectReturnProbe(host.id);
        }
      } else {
        const pref = host.connectionPreference ?? 'auto';
        if (host.vpnEndpoint || pref === 'tailscale' || pref === 'auto') {
          this.dialService.clearReconnectTimer(host.id);
          this.dialService.resetReconnectAttempt(host.id);
          void this.openHost(host, false, true).catch(() => {});
        }
      }
    }
  }

  private onBackground(): void {
    if (this.shuttingDown) {
      return;
    }
    this.foreground = false;
    this.directProbe.pauseDirectReturnProbes();
    this.dialService.clearBackgroundTimers();
    this.notificationSync.clearBackgroundTimers();
    this.clientEventsSync.clearBackgroundTimers();
    this.clearAllRelayEventTimers();
    this.relayLease.armBackgroundGraceTimers((): boolean => !this.foreground && !this.shuttingDown);
  }

  private onForeground(): void {
    if (this.shuttingDown) {
      return;
    }
    this.foreground = true;

    const hosts = this.listHosts();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      this.pushHostDiagEvent(host.id, 'info', 'app-resumed', 'App resumed');
      const blocked = this.removed.has(host.id) || this.pathHealth.isAuthBlocked(host.id);
      this.relayLease.consumeBackgroundGraceOnForeground(host.id, blocked);
      if (blocked) {
        continue;
      }

      const logical = this.clients.get(host.id);
      if (logical && logical.isAuthenticated()) {
        this.clientEventsSync.ensureSubscribed(host.id);
        const activePath = this.activePaths.get(host.id);
        this.dialService.noteConnectedAppResume(host.id);
        // LAN replies in <50ms; bound half-open post-background LAN sockets well inside the 5s calm window.
        // Use missedLimit = 2 and a wider timeout for Tailscale foreground probes; skip if traffic just arrived.
        const missedLimit = activePath === 'lan' ? 1 : 2;
        const probeTimeoutMs = activePath === 'lan'
          ? LAN_RESUME_PROBE_TIMEOUT_MS
          : (activePath === 'tailscale' ? 6000 : DECISIVE_PROBE_TIMEOUT_MS);
        if (activePath !== 'tailscale' || Date.now() - logical.lastInboundAt >= 3000) {
          logical.probeAfterBackground(probeTimeoutMs, missedLimit);
        }

        const pref = host.connectionPreference ?? 'auto';
        if (activePath === 'relay') {
          if (pref === 'auto') {
            this.directProbe.resumeOrStartDirectReturnProbe(host.id);
          }
          // Arm 750ms foreground hedge if Relay socket stays silent.
          this.dialService.armForegroundHedge(host, logical);
        }
      } else {
        this.dialService.clearReconnectTimer(host.id);
        this.dialService.resetReconnectAttempt(host.id);
        void this.openHost(host, false, true).catch(() => {});
      }
    }
  }

  private clearRelayEventTimersForHost(hostId: string): void {
    const hostsTimer = this.relayHostsChangedTimers.get(hostId);
    if (hostsTimer !== undefined) {
      clearTimeout(hostsTimer);
      this.relayHostsChangedTimers.delete(hostId);
    }
    const prefix = hostId + '\0';
    const staleRowKeys: string[] = [];
    this.relayHostRowsChangedTimers.forEach((timer: number, key: string) => {
      if (key.startsWith(prefix)) {
        clearTimeout(timer);
        staleRowKeys.push(key);
      }
    });
    for (let i = 0; i < staleRowKeys.length; i++) {
      this.relayHostRowsChangedTimers.delete(staleRowKeys[i]);
    }
  }

  private clearAllRelayEventTimers(): void {
    this.relayHostsChangedTimers.forEach((timer: number) => clearTimeout(timer));
    this.relayHostsChangedTimers.clear();
    this.relayHostRowsChangedTimers.forEach((timer: number) => clearTimeout(timer));
    this.relayHostRowsChangedTimers.clear();
  }

  private scheduleRelayHostsChanged(hostId: string): void {
    const existing = this.relayHostsChangedTimers.get(hostId);
    if (existing !== undefined) {
      clearTimeout(existing);
    }
    const timer = setTimeout(() => {
      this.relayHostsChangedTimers.delete(hostId);
      if (!this.shuttingDown && this.foreground && !this.removed.has(hostId)) {
        void this.refreshRelayedServers(hostId).catch(() => {});
      }
    }, RELAY_EVENT_COALESCE_MS);
    this.relayHostsChangedTimers.set(hostId, timer);
  }

  private scheduleRelayHostRowsChanged(hostId: string, serverHostId: string): void {
    if (!isRuntimeExecutionHostId(serverHostId)) {
      this.scheduleRelayHostsChanged(hostId);
      return;
    }
    const key = hostId + '\0' + serverHostId;
    const existing = this.relayHostRowsChangedTimers.get(key);
    if (existing !== undefined) {
      clearTimeout(existing);
    }
    const timer = setTimeout(() => {
      this.relayHostRowsChangedTimers.delete(key);
      if (!this.shuttingDown && this.foreground && !this.removed.has(hostId)) {
        void this.refreshRelayedServerRows(hostId, serverHostId).catch(() => {});
      }
    }, RELAY_EVENT_COALESCE_MS);
    this.relayHostRowsChangedTimers.set(key, timer);
  }

  private getOrCreateLogical(hostId: string): LogicalRpcTransport {
    let logical = this.clients.get(hostId);
    if (!logical) {
      logical = new LogicalRpcTransport();
      const unsubEvents = logical.addClientEventListener((event: Record<string, Object>) => {
        if (this.shuttingDown || !this.foreground || this.removed.has(hostId)) {
          return;
        }
        const type = typeof event['type'] === 'string' ? (event['type'] as string) : '';
        if (type === 'relayHostsChanged') {
          this.scheduleRelayHostsChanged(hostId);
        } else if (type === 'relayHostRowsChanged') {
          const serverHostId = typeof event['hostId'] === 'string' ? (event['hostId'] as string) : '';
          this.scheduleRelayHostRowsChanged(hostId, serverHostId);
        }
      });
      this.relayClientEventUnsubs.set(hostId, unsubEvents);
      logical.onStateChange = (state: ConnectionState) => {
        if (this.clients.get(hostId) !== logical) {
          return;
        }
        this.onStateChange(hostId, state);
        if (state === 'connected') {
          this.dialService.resetAuthRejectionCount(hostId);
          const connectedPath = this.activePaths.get(hostId);
          this.pushHostDiagEvent(
            hostId,
            'success',
            connectedPath === 'relay' ? 'relay-connected' : 'direct-connected',
            'Authenticated',
            connectedPath
          );
        } else if (state === 'auth-failed') {
          this.pushHostDiagEvent(
            hostId,
            'error',
            'authentication-rejected',
            'Device authentication rejected',
            this.activePaths.get(hostId)
          );
          const nextCount = this.dialService.incrementAuthRejection(hostId);
          if (nextCount >= AUTH_REJECTION_BUDGET) {
            this.pathHealth.markAuthBlocked(hostId);
            this.directProbe.stopDirectReturnProbe(hostId);
            this.dialService.clearReconnectTimer(hostId);
            this.relayLease.clearRelayLeaseTimer(hostId);
          } else {
            this.directProbe.stopDirectReturnProbe(hostId);
            this.relayLease.clearRelayLeaseTimer(hostId);
            this.dialService.scheduleReconnect(hostId);
          }
        } else if (state === 'disconnected') {
          const prevPhysical = logical?.getLastPhysical();
          if (prevPhysical instanceof RelayTransport && prevPhysical.lastOuterError) {
            const outerErr = prevPhysical.lastOuterError;
            this.pushHostDiagEvent(
              hostId,
              'warn',
              'relay-session-failed',
              outerErr.message || 'Active relay session failed',
              'relay',
              outerErr.closeReason,
              outerErr.code,
              outerErr.originKind,
              outerErr.isAuthFailure()
            );
            if (outerErr.isGoingAway()) {
              this.dialService.noteRelayGoingAway(hostId);
            }
          } else {
            this.pushHostDiagEvent(
              hostId,
              'warn',
              'socket-closed',
              'Connection closed',
              this.activePaths.get(hostId)
            );
          }
          this.pathHealth.notePromotedPathDisconnected(hostId);
          this.directProbe.stopDirectReturnProbe(hostId);
          this.relayLease.clearRelayLeaseTimer(hostId);
          this.dialService.clearForegroundHedgeTimer(hostId);
          if (
            this.dialService.consumeImmediateResumeRedial(hostId) &&
            !this.shuttingDown &&
            !this.removed.has(hostId) &&
            !this.pathHealth.isAuthBlocked(hostId)
          ) {
            const host = this.listHosts().find((item: PairedHost) => item.id === hostId);
            if (host) {
              void this.openHost(host, false, true).catch(() => {});
              return;
            }
          }
          this.dialService.scheduleReconnect(hostId);
        }
      };
      this.clients.set(hostId, logical);
    }
    return logical;
  }

  private attachPhysical(
    host: PairedHost,
    physical: DirectTransport,
    path: ConnectionPath,
    seamlessMigration: boolean
  ): void {
    const hostId = host.id;
    const pref = host.connectionPreference ?? 'auto';
    physical.onRttSample = (rttMs: number) => {
      this.dialService.clearConnectedAppResume(hostId);
      this.pathHealth.recordRttSample(hostId, path, rttMs);
    };

    const wasAuthenticated = this.clients.get(hostId)?.isAuthenticated() === true;
    const prevPath = this.activePaths.get(hostId);
    const fromLiveDirect = wasAuthenticated && prevPath !== undefined && prevPath !== 'relay';
    const logical = this.getOrCreateLogical(hostId);
    logical.migrateTo(physical, path);
    this.clientEventsSync.ensureSubscribed(hostId);

    this.activePaths.set(hostId, path);
    this.onPathChange(hostId, path);
    if (!seamlessMigration || !wasAuthenticated) {
      this.onStateChange(hostId, 'connected');
    }

    if (path === 'relay') {
      this.pathHealth.noteEnteredRelay(hostId, fromLiveDirect);
      if (pref === 'auto' && this.foreground) {
        this.directProbe.startDirectReturnProbe(hostId);
      } else {
        this.directProbe.stopDirectReturnProbe(hostId);
      }
    } else {
      this.directProbe.stopDirectReturnProbe(hostId);
      this.relayLease.clearRelayLeaseTimer(hostId);
      this.relayLease.clearRelayBgSuspendTimer(hostId);
    }
  }
}

import { workspaceCatalogs } from '../application/workspace-ownership';
import { AgentHostCounts } from '../application/feed-activity';
import {
  WorkspaceCardItem,
  WorkspaceHostGroup,
  WorkspaceHostInput,
  WorkspaceProjection
} from '../application/workspace-projection';
import { HostConnectionService } from '../application/host-connection-service';
import {
  mergePairedServerAskEntries,
  PairedServerAskCard,
  PairedServerAskDecision,
  PairedServerAskEntry
} from '../application/host-paired-server-asks-service';
import { RelayedServerInfo, RelayedServerTooLargeEntry } from '../application/host-relay-servers-service';
import {
  buildDeduplicatedFeedCatalogs,
  buildMergedBotGroups,
  buildMergedWorkspaceHostInputs,
  HostDedupSource,
  MergedBotGroup
} from '../application/remote-host-dedup';
import { pickWorkspaceExecutionHost } from '../application/relayed-route-extract';
import { HostViewMetadata, loadHostViewMetadata, Workspace } from '../application/agent-catalog-service';
import {
  createWorkspaceOnHost,
  loadRepoHooksSummary,
  loadReposForHost,
  RepoHooksSummary,
  suggestWorkspaceNameForHost,
  WorkspaceCreateOutcome
} from '../application/workspace-create-service';
import {
  archiveWorkspaceOnClient,
  renameWorkspaceOnClient,
  setWorkspacePinnedOnClient,
  sleepWorkspaceOnClient
} from '../application/workspace-tools-service';
import { t } from '../i18n/harmony-i18n';
import {
  agentSections,
  ChatAgent,
  chatAgents,
  ComputerSection,
  computerSections,
  FeedCatalog,
  HomeRow,
  PendingAgentActivity,
  RepoCatalogOption,
  RepoHostInput
} from '../mobile/orca-mobile';
import { CachedHostSummary, CatalogCacheStore, hydrateCachedWorkspace } from '../persistence/catalog-cache-store';
import { PairedHost } from '../persistence/host-store';
import {
  AgentGroupByPreference,
  AgentsFilterPreference,
  AppSettings,
  BotsFilterPreference,
  SystemKitsFacade,
  WorkspaceCreateRequest,
  WorkspacesFilterState,
  WorkspacesGroupBy
} from '../platform/contracts';
import { readResult } from '../protocol/reply-readers';
import { PairingOffer, parsePairingCode } from '../security/pairing-codec';
import { ConnectionState } from '../transport/direct-transport';
import { ConnectionPath, ConnectionPreference } from '../transport/transport-types';
import {
  findHostIndex,
  homeRowMatchesDemoFilter,
  isDemoFilterActive,
  isDemoModeEffective,
  isDemoShowcaseHostId,
  maskDemoEndpoint,
  maskDemoHostName,
  maskDemoIp,
  maskDemoTailnet,
  maskDemoText,
  parseDemoFilterTokens,
  workspaceMatchesDemoFilter
} from './demo-mode-mask';
import { DemoShowcaseDataset } from './demo-showcase-data';
import { buildI18nParams, SettingsState, StoreBridge } from './SettingsState';

export interface BotComputerGroup {
  groupKey: string;
  isRemoteGroup: boolean;
  hostId: string;
  hostName: string;
  connected: boolean;
  offlineSince: number;
  bots: HomeRow[];
}

export interface HostSummary {
  hostId: string;
  hostName: string;
  connected: boolean;
  state: ConnectionState;
  offlineSince: number;
  worktreeCount: number;
  activeAgentCount: number;
  worktreeSummary: string;
  machineLine: string;
  needsYouCount: number;
  latencyMs?: number;
}

interface RealCatalogBackup {
  hosts: PairedHost[];
  connectedIds: string[];
  hostStates: Map<string, ConnectionState>;
  hostPaths: Map<string, ConnectionPath>;
  hostCatalogs: Map<string, Workspace[]>;
  hostOfflineSince: Map<string, number>;
  hostBotsByHost: Map<string, HomeRow[]>;
  hostUiMap: Map<string, Record<string, Object>>;
  hostSettingsMap: Map<string, Record<string, Object>>;
  hostPlatformMap: Map<string, Record<string, Object>>;
  catalogHost: string;
  currentHost: PairedHost | null;
  workspaces: Workspace[];
  selectedWorkspace: string;
}

export function connectionStateLabel(state: ConnectionState, language: string): string {
  void language;
  if (state === 'connected') {
    return t('transport.state.connected');
  }
  if (state === 'connecting' || state === 'handshaking') {
    return t('transport.state.connecting');
  }
  if (state === 'auth-failed') {
    return t('transport.state.authFailed');
  }
  return t('transport.state.disconnected');
}

export interface CatalogProjectionHooks {
  getAgentCounts(hostId: string): AgentHostCounts | undefined;
  getFeedBots(): HomeRow[];
  getAccessRequestCount(hostId: string): number;
  onBotHostRemoved(hostId: string): void;
  onHostOpened(): void;
  onFeedBotsChanged(): void;
  onAgentsChanged(): void;
  onRelayedServersLoaded?(hostId: string): void;
  onCatalogHostLoaded(hostId: string): Promise<void>;
  onPairLoadCardSettings(hostId: string): void;
}

@ObservedV2
export class CatalogStore {
  @Trace hydratedFromCache: boolean = false;
  @Trace hosts: PairedHost[] = [];
  @Trace connectedIds: string[] = [];
  @Trace hostStates: Map<string, ConnectionState> = new Map();
  @Trace hostPaths: Map<string, ConnectionPath> = new Map();
  @Trace hostCatalogs: Map<string, Workspace[]> = new Map();
  @Trace hostInstallations: Map<string, string> = new Map();
  @Trace relayedWorkspacesByHost: Map<string, Workspace[]> = new Map();
  @Trace relayedHostsByHost: Map<string, RelayedServerInfo[]> = new Map();
  @Trace tooLargeRelayedServersByHost: Map<string, RelayedServerTooLargeEntry[]> = new Map();
  @Trace pairedServerAsksByHost: Map<string, PairedServerAskCard[]> = new Map();
  @Trace hostOfflineSince: Map<string, number> = new Map();
  @Trace hostBotsByHost: Map<string, HomeRow[]> = new Map();
  @Trace hostUiMap: Map<string, Record<string, Object>> = new Map();
  @Trace hostSettingsMap: Map<string, Record<string, Object>> = new Map();
  @Trace hostPlatformMap: Map<string, Record<string, Object>> = new Map();
  @Trace hostReposMap: Map<string, RepoCatalogOption[]> = new Map();
  @Trace hostDetectedAgentsMap: Map<string, string[]> = new Map();
  @Trace hostDisabledAgentsMap: Map<string, string[]> = new Map();
  @Trace hostDefaultAgentMap: Map<string, string> = new Map();
  @Trace hostChatCapableAgentsMap: Map<string, string[] | null> = new Map();
  @Trace hostSshTargetLabelsMap: Map<string, Map<string, string>> = new Map();
  @Trace currentHost: PairedHost | null = null;
  @Trace connectionState: ConnectionState = 'disconnected';
  @Trace connectionLabel: string = '';
  @Trace busy: boolean = false;

  // Multi-tab shell & sidebar state (0=Feed, 1=Bots, 2=Agents, 3=Workspaces, 4=Devices)
  @Trace activeTab: number = 0;
  @Trace deviceSidebarOpen: boolean = false;
  @Trace catalogHost: string = '';
  @Trace catalog: HomeRow[] = [];
  @Trace catalogLoading: boolean = false;
  @Trace devicesQuery: string = '';

  // Bots & Agents filters
  @Trace botQuery: string = '';
  @Trace botsFilter: BotsFilterPreference = 'all';
  @Trace needsOnly: boolean = false;
  @Trace showPaused: boolean = true;
  @Trace agentQuery: string = '';
  @Trace agentsFilter: AgentsFilterPreference = 'all';
  @Trace groupBy: AgentGroupByPreference = 'status';
  @Trace showWorkers: boolean = true;
  @Trace unreadOnly: boolean = false;
  @Trace idleOpen: boolean = false;
  @Trace expandedCoordinators: string[] = [];
  @Trace pendingAgentActivity: Record<string, PendingAgentActivity> = {};

  // Workspaces tab state
  @Trace workspacesFilterState: WorkspacesFilterState = {
    groupBy: 'desktop',
    onlyActive: false,
    hideFolders: false,
    searchQuery: ''
  };
  @Trace private workspaceProjection: WorkspaceProjection = new WorkspaceProjection(
    () => this.workspaceHostInputs(), this.workspacesFilterState
  );
  @Trace creatingWorkspace: boolean = false;

  // Host screen state
  @Trace workspaces: Workspace[] = [];
  @Trace selectedWorkspace: string = '';
  @Trace selectedExecutionHost: string = '';
  @Trace workspaceSearch: string = '';
  @Trace computerGroups: ComputerSection[] = [];
  @Trace foldedSections: string[] = [];
  @Trace unfoldedAgents: string[] = [];
  @Trace computerPlatform: Record<string, Object> = {};
  @Trace computerUi: Record<string, Object> = {};
  @Trace computerSettings: Record<string, Object> = {};
  @Trace allHostBots: boolean = false;
  @Trace selectedAgent: number = 0;

  // Pairing state
  @Trace pairingCode: string = '';
  @Trace pendingOffer: PairingOffer | null = null;

  private catalogRevision: number = 0;
  private hostLatencyMs: Map<string, number> = new Map();
  private realCatalogBackup: RealCatalogBackup | null = null;
  private demoShowcaseActive: boolean = false;
  private service: HostConnectionService | null = null;
  private kits: SystemKitsFacade | null = null;
  private catalogCache: CatalogCacheStore | null = null;
  private readonly settingsState: SettingsState;
  private readonly bridge: StoreBridge;
  private hooks: CatalogProjectionHooks | null = null;

  constructor(settingsState: SettingsState, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.bridge = bridge;
  }

  attachRuntime(
    service: HostConnectionService | null,
    kits: SystemKitsFacade | null,
    catalogCache: CatalogCacheStore | null,
    hooks: CatalogProjectionHooks
  ): void {
    this.service = service;
    this.kits = kits;
    this.catalogCache = catalogCache;
    this.hooks = hooks;
    if (service) {
      service.onRelayedServers = (
        hostId: string,
        workspaces: Workspace[],
        tooLarge: RelayedServerTooLargeEntry[]
      ): void => {
        this.applyRelayedServers(hostId, workspaces, tooLarge);
      };
      service.onRelayedHosts = (hostId: string, hosts: RelayedServerInfo[]): void => {
        this.applyRelayedHosts(hostId, hosts);
      };
    }
  }

  applyRelayedHosts(hostId: string, hosts: RelayedServerInfo[]): void {
    if (hosts.length > 0) {
      this.relayedHostsByHost.set(hostId, hosts);
    } else {
      this.relayedHostsByHost.delete(hostId);
    }
    this.bridge.notify();
  }

  relayedHostsForDesktop(hostId: string): RelayedServerInfo[] {
    return (this.relayedHostsByHost.get(hostId) ?? []).slice();
  }

  @Computed
  private get visibleCatalogs(): Map<string, Workspace[]> {
    return workspaceCatalogs(this.hosts.map((host: PairedHost) => host.id), this.connectedIds,
      this.hostInstallations, this.hostCatalogs, this.relayedHostsByHost, this.relayedWorkspacesByHost);
  }

  mergedWorkspacesForHost(hostId: string): Workspace[] {
    return this.visibleCatalogs.get(hostId) ?? [];
  }

  workspaceExecutionHost(workspace: Workspace | undefined): string {
    if (!workspace) {
      return '';
    }
    const execId = workspace.raw['executionHostId'];
    if (typeof execId === 'string' && execId.startsWith('runtime:')) {
      return execId;
    }
    const hostId = workspace.raw['hostId'];
    if (typeof hostId === 'string' && hostId.startsWith('runtime:')) {
      return hostId;
    }
    return '';
  }

  resolveExecutionHostForWorkspace(hostId: string, workspaceId: string): string {
    if (!hostId || !workspaceId) {
      return '';
    }
    const relayed = this.relayedWorkspacesByHost.get(hostId) ?? [];
    for (let i = 0; i < relayed.length; i++) {
      if (relayed[i].id === workspaceId) {
        const execHost = this.workspaceExecutionHost(relayed[i]);
        if (execHost) {
          return execHost;
        }
      }
    }
    const local = this.hostCatalogs.get(hostId) ?? [];
    for (let i = 0; i < local.length; i++) {
      if (local[i].id === workspaceId) {
        const execHost = this.workspaceExecutionHost(local[i]);
        if (execHost) {
          return execHost;
        }
      }
    }
    return this.service?.executionHostForWorkspace(hostId, workspaceId) ?? '';
  }

  effectiveExecutionHostForWorkspace(hostId: string, workspaceId: string): string {
    const resolved = this.resolveExecutionHostForWorkspace(hostId, workspaceId);
    let isKnownLocal = false;
    if (!resolved && hostId && workspaceId) {
      const local = this.hostCatalogs.get(hostId) ?? [];
      for (let i = 0; i < local.length; i++) {
        if (local[i].id === workspaceId && !this.workspaceExecutionHost(local[i])) {
          isKnownLocal = true;
          break;
        }
      }
    }
    return pickWorkspaceExecutionHost(
      resolved,
      isKnownLocal,
      workspaceId,
      this.selectedWorkspace,
      this.selectedExecutionHost
    );
  }

  refreshCurrentCatalog(): void {
    if (this.currentHost) {
      const next = this.mergedWorkspacesForHost(this.currentHost.id);
      if (next !== this.workspaces) {
        this.workspaces = next;
        this.updateComputerCards();
      }
    }
  }

  applyRelayedServers(
    hostId: string,
    workspaces: Workspace[],
    tooLarge: RelayedServerTooLargeEntry[]
  ): void {
    if (workspaces.length > 0) {
      this.relayedWorkspacesByHost.set(hostId, workspaces);
    } else {
      this.relayedWorkspacesByHost.delete(hostId);
    }
    if (tooLarge.length > 0) {
      this.tooLargeRelayedServersByHost.set(hostId, tooLarge);
    } else {
      this.tooLargeRelayedServersByHost.delete(hostId);
    }
    this.refreshCurrentCatalog();
    this.refreshWorkspacesTab();
    this.hooks?.onAgentsChanged();
    this.hooks?.onRelayedServersLoaded?.(hostId);
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  mergedHostWorkspaces(hostId: string): Workspace[] {
    return this.mergedWorkspacesForHost(hostId);
  }

  findWorkspace(hostId: string, workspaceId: string, executionHost?: string): Workspace | undefined {
    if (!hostId || !workspaceId) {
      return undefined;
    }
    if (executionHost && executionHost.startsWith('runtime:')) {
      const relayed = this.relayedWorkspacesByHost.get(hostId) ?? [];
      const exact = relayed.find((item: Workspace) =>
        item.id === workspaceId && this.workspaceExecutionHost(item) === executionHost
      );
      if (exact) {
        return exact;
      }
    }
    const local = this.hostCatalogs.get(hostId) ?? [];
    const localMatch = local.find((item: Workspace) => item.id === workspaceId);
    if (localMatch && (!executionHost || this.workspaceExecutionHost(localMatch) === executionHost)) {
      return localMatch;
    }
    const relayed = this.relayedWorkspacesByHost.get(hostId) ?? [];
    const relayedMatch = relayed.find((item: Workspace) => item.id === workspaceId);
    if (relayedMatch) {
      return relayedMatch;
    }
    return localMatch;
  }

  tooLargeRelayedServers(hostId?: string): RelayedServerTooLargeEntry[] {
    const out: RelayedServerTooLargeEntry[] = [];
    const targetHost = hostId !== undefined ? hostId : this.catalogHost;
    for (let i = 0; i < this.hosts.length; i++) {
      const host = this.hosts[i];
      if (targetHost && host.id !== targetHost) {
        continue;
      }
      if (!this.connectedIds.includes(host.id)) {
        continue;
      }
      const list = this.tooLargeRelayedServersByHost.get(host.id);
      if (list && list.length > 0) {
        for (let j = 0; j < list.length; j++) {
          out.push(list[j]);
        }
      }
    }
    return out;
  }

  async retryTooLargeRelayedServers(hostId: string): Promise<void> {
    if (!this.service || !hostId) {
      return;
    }
    await this.service.retryTooLargeRelayedServers(hostId);
  }

  async refreshPairedServerAsks(hostId: string, botId?: string): Promise<PairedServerAskCard[]> {
    if (!this.service || !hostId) {
      return [];
    }
    const cards = await this.service.listPairedServerAsks(hostId, botId);
    if (cards.length > 0) {
      this.pairedServerAsksByHost.set(hostId, cards);
    } else {
      this.pairedServerAsksByHost.delete(hostId);
    }
    this.bridge.notify();
    return cards;
  }

  pairedServerAsksForChat(
    homeHostId: string | null,
    senderChatId: string = ''
  ): PairedServerAskEntry[] {
    const homeCards = homeHostId ? (this.pairedServerAsksByHost.get(homeHostId) ?? []) : [];
    const senderEntries: PairedServerAskEntry[] = [];
    if (senderChatId.length > 0) {
      this.pairedServerAsksByHost.forEach((cards: PairedServerAskCard[], hostId: string) => {
        for (let i = 0; i < cards.length; i++) {
          if (cards[i].senderChatId === senderChatId) {
            senderEntries.push({ hostId, card: cards[i] });
          }
        }
      });
    }
    return mergePairedServerAskEntries(homeHostId, homeCards, senderEntries);
  }

  async decidePairedServerAsk(
    hostId: string,
    messageId: string,
    decision: PairedServerAskDecision
  ): Promise<boolean> {
    if (!this.service || !hostId || !messageId) {
      return false;
    }
    const ok = await this.service.decidePairedServerAsk(hostId, messageId, decision);
    if (ok) {
      const existing = this.pairedServerAsksByHost.get(hostId) ?? [];
      const remaining = existing.filter((card: PairedServerAskCard) => card.messageId !== messageId);
      if (remaining.length > 0) {
        this.pairedServerAsksByHost.set(hostId, remaining);
      } else {
        this.pairedServerAsksByHost.delete(hostId);
      }
      this.bridge.notify();
    }
    return ok;
  }

  applySavedPreferences(saved: AppSettings): void {
    this.groupBy = saved.agentGroupBy;
    this.showWorkers = saved.agentShowWorkers;
    this.unreadOnly = saved.agentUnreadOnly;
    this.botsFilter = saved.botsFilter;
    this.deviceSidebarOpen = saved.deviceSidebarOpen;
    this.agentsFilter = saved.agentsFilter;
    this.workspacesFilterState = {
      groupBy: saved.workspacesGroupBy,
      onlyActive: saved.workspacesOnlyActive,
      hideFolders: saved.workspacesHideFolders,
      searchQuery: ''
    };
    this.syncBotsFilterFlags();
  }

  recomputeConnectionLabel(language: string = this.settingsState.language): void {
    if (!this.currentHost) {
      this.connectionState = 'disconnected';
      this.connectionLabel = t('platform.state.notConnected');
      return;
    }
    this.connectionLabel = connectionStateLabel(this.connectionState, language);
  }

  setCurrentHostConnectionState(state: ConnectionState): void {
    this.connectionState = state;
    this.connectionLabel = connectionStateLabel(state, this.settingsState.language);
  }

  isDemoShowcaseActive(): boolean {
    return this.demoShowcaseActive && isDemoModeEffective(this.settingsState.demoModeEnabled);
  }

  private cloneHostList(list: PairedHost[]): PairedHost[] {
    return list.slice();
  }

  private cloneConnectionStateMap(src: Map<string, ConnectionState>): Map<string, ConnectionState> {
    const out: Map<string, ConnectionState> = new Map();
    src.forEach((v: ConnectionState, k: string) => out.set(k, v));
    return out;
  }

  private cloneConnectionPathMap(src: Map<string, ConnectionPath>): Map<string, ConnectionPath> {
    const out: Map<string, ConnectionPath> = new Map();
    src.forEach((v: ConnectionPath, k: string) => out.set(k, v));
    return out;
  }

  private cloneWorkspacesMap(src: Map<string, Workspace[]>): Map<string, Workspace[]> {
    const out: Map<string, Workspace[]> = new Map();
    src.forEach((v: Workspace[], k: string) => out.set(k, v.slice()));
    return out;
  }

  private cloneNumberMap(src: Map<string, number>): Map<string, number> {
    const out: Map<string, number> = new Map();
    src.forEach((v: number, k: string) => out.set(k, v));
    return out;
  }

  private cloneHomeRowsMap(src: Map<string, HomeRow[]>): Map<string, HomeRow[]> {
    const out: Map<string, HomeRow[]> = new Map();
    src.forEach((v: HomeRow[], k: string) => out.set(k, v.slice()));
    return out;
  }

  private cloneRecordMap(src: Map<string, Record<string, Object>>): Map<string, Record<string, Object>> {
    const out: Map<string, Record<string, Object>> = new Map();
    src.forEach((v: Record<string, Object>, k: string) => out.set(k, v));
    return out;
  }

  applyDemoShowcase(dataset: DemoShowcaseDataset): void {
    if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return;
    }
    if (!this.demoShowcaseActive) {
      this.realCatalogBackup = {
        hosts: this.cloneHostList(this.hosts),
        connectedIds: this.connectedIds.slice(),
        hostStates: this.cloneConnectionStateMap(this.hostStates),
        hostPaths: this.cloneConnectionPathMap(this.hostPaths),
        hostCatalogs: this.cloneWorkspacesMap(this.hostCatalogs),
        hostOfflineSince: this.cloneNumberMap(this.hostOfflineSince),
        hostBotsByHost: this.cloneHomeRowsMap(this.hostBotsByHost),
        hostUiMap: this.cloneRecordMap(this.hostUiMap),
        hostSettingsMap: this.cloneRecordMap(this.hostSettingsMap),
        hostPlatformMap: this.cloneRecordMap(this.hostPlatformMap),
        catalogHost: this.catalogHost,
        currentHost: this.currentHost,
        workspaces: this.workspaces.slice(),
        selectedWorkspace: this.selectedWorkspace
      };
      this.demoShowcaseActive = true;
    }
    this.hosts = this.cloneHostList(dataset.hosts);
    this.connectedIds = dataset.connectedIds.slice();
    this.hostStates = this.cloneConnectionStateMap(dataset.hostStates);
    this.hostPaths = this.cloneConnectionPathMap(dataset.hostPaths);
    this.hostLatencyMs = this.cloneNumberMap(dataset.hostLatencyMs);
    this.hostCatalogs = this.cloneWorkspacesMap(dataset.hostCatalogs);
    this.hostOfflineSince = new Map();
    this.hostBotsByHost = this.cloneHomeRowsMap(dataset.hostBotsByHost);
    this.hostUiMap = this.cloneRecordMap(dataset.hostUiMap);
    this.hostSettingsMap = this.cloneRecordMap(dataset.hostSettingsMap);
    this.hostPlatformMap = this.cloneRecordMap(dataset.hostPlatformMap);
    if (this.catalogHost && !dataset.hosts.some((h: PairedHost) => h.id === this.catalogHost)) {
      this.catalogHost = '';
    }
    this.currentHost = null;
    this.workspaces = [];
    this.selectedWorkspace = '';
    this.selectedExecutionHost = '';
    this.computerGroups = [];
    this.setCurrentHostConnectionState('disconnected');
  }

  restoreFromDemoShowcase(realHostsFromStore: PairedHost[]): void {
    const backup = this.realCatalogBackup;
    this.demoShowcaseActive = false;
    this.realCatalogBackup = null;
    this.hostLatencyMs.clear();

    const realIds = new Set<string>(realHostsFromStore.map((h: PairedHost) => h.id));
    this.hosts = realHostsFromStore.slice();
    if (backup) {
      this.connectedIds = backup.connectedIds.filter((id: string) => realIds.has(id));
      const nextStates: Map<string, ConnectionState> = new Map();
      backup.hostStates.forEach((v: ConnectionState, k: string) => {
        if (realIds.has(k)) {
          nextStates.set(k, v);
        }
      });
      this.hostStates = nextStates;
      const nextPaths: Map<string, ConnectionPath> = new Map();
      backup.hostPaths.forEach((v: ConnectionPath, k: string) => {
        if (realIds.has(k)) {
          nextPaths.set(k, v);
        }
      });
      this.hostPaths = nextPaths;
      const nextCatalogs: Map<string, Workspace[]> = new Map();
      backup.hostCatalogs.forEach((v: Workspace[], k: string) => {
        if (realIds.has(k)) {
          nextCatalogs.set(k, v);
        }
      });
      this.hostCatalogs = nextCatalogs;
      const nextOffline: Map<string, number> = new Map();
      backup.hostOfflineSince.forEach((v: number, k: string) => {
        if (realIds.has(k)) {
          nextOffline.set(k, v);
        }
      });
      this.hostOfflineSince = nextOffline;
      const nextBots: Map<string, HomeRow[]> = new Map();
      backup.hostBotsByHost.forEach((v: HomeRow[], k: string) => {
        if (realIds.has(k)) {
          nextBots.set(k, v);
        }
      });
      this.hostBotsByHost = nextBots;
      this.hostUiMap = backup.hostUiMap;
      this.hostSettingsMap = backup.hostSettingsMap;
      this.hostPlatformMap = backup.hostPlatformMap;
      this.catalogHost = realIds.has(backup.catalogHost) ? backup.catalogHost : '';
    } else {
      this.connectedIds = [];
      this.hostStates = new Map();
      this.hostPaths = new Map();
      this.hostCatalogs = new Map();
      this.hostOfflineSince = new Map();
      this.hostBotsByHost = new Map();
      this.hostUiMap = new Map();
      this.hostSettingsMap = new Map();
      this.hostPlatformMap = new Map();
      this.catalogHost = '';
    }
    this.currentHost = null;
    this.workspaces = [];
    this.selectedWorkspace = '';
    this.selectedExecutionHost = '';
    this.computerGroups = [];
    this.recomputeConnectionLabel(this.settingsState.language);
  }

  hydrateFromCache(): boolean {
    if (this.demoShowcaseActive || isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return false;
    }
    const snap = this.catalogCache?.loadSnapshot();
    if (!snap) {
      return false;
    }
    const knownHostIds = new Set<string>(this.hosts.map((h: PairedHost) => h.id));
    let restoredAny = false;
    for (const host of this.hosts) {
      const cachedWorkspaces = snap.workspacesByHost[host.id];
      if (Array.isArray(cachedWorkspaces) && cachedWorkspaces.length > 0 && !this.hostCatalogs.has(host.id)) {
        const hydrated = cachedWorkspaces.map((rec) => hydrateCachedWorkspace(rec));
        const summary = snap.hosts.find((item: CachedHostSummary) => item?.id === host.id);
        if (typeof summary?.installationId === 'string' && summary.installationId) {
          this.hostInstallations.set(host.id, summary.installationId);
        }
        this.hostCatalogs.set(host.id, hydrated);
        restoredAny = true;
      }
      const cachedBots = snap.botsByHost[host.id];
      if (Array.isArray(cachedBots) && cachedBots.length > 0 && !this.hostBotsByHost.has(host.id)) {
        this.hostBotsByHost.set(host.id, cachedBots);
        restoredAny = true;
      }
    }
    if (!restoredAny && snap.feedAgents.length > 0) {
      const filteredAgents = snap.feedAgents.filter((row: HomeRow) => !row.hostId || knownHostIds.has(row.hostId));
      if (filteredAgents.length > 0) {
        this.hydratedFromCache = true;
        return true;
      }
    }
    if (restoredAny) {
      this.hydratedFromCache = true;
    }
    return restoredAny;
  }

  getCachedFeedAgents(): HomeRow[] {
    const snap = this.catalogCache?.loadSnapshot();
    if (!snap || snap.feedAgents.length === 0) {
      return [];
    }
    const knownHostIds = new Set<string>(this.hosts.map((h: PairedHost) => h.id));
    return snap.feedAgents.filter((row: HomeRow) => !row.hostId || knownHostIds.has(row.hostId));
  }

  scheduleCatalogCacheSave(feedAgents: HomeRow[]): void {
    if (!this.catalogCache || this.demoShowcaseActive || isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return;
    }
    const hostSummaries: CachedHostSummary[] = this.hosts.map((h: PairedHost): CachedHostSummary => ({
      id: h.id,
      name: h.name,
      endpoint: h.endpoint,
      installationId: this.hostInstallations.get(h.id)
    }));
    this.catalogCache.scheduleSave(hostSummaries, this.hostBotsByHost, this.hostCatalogs, feedAgents);
  }

  flushCatalogCache(): void {
    this.catalogCache?.flushNow();
  }

  dispose(): void {
    this.catalogCache?.dispose();
  }

  setPendingAgentActivity(keys: string[], change: PendingAgentActivity | null): void {
    if (!keys.length) {
      return;
    }
    const changed = new Set<string>(keys);
    const next: Record<string, PendingAgentActivity> = {};
    for (const k of Object.keys(this.pendingAgentActivity)) {
      if (!changed.has(k)) {
        next[k] = this.pendingAgentActivity[k];
      }
    }
    if (change) {
      for (const key of keys) {
        next[key] = change;
      }
    }
    this.pendingAgentActivity = next;
  }

  isSidebarVisibleTab(tabIndex?: number): boolean {
    const idx = tabIndex !== undefined ? tabIndex : this.activeTab;
    return idx === 1 || idx === 2;
  }

  toggleDeviceSidebar(): void {
    this.setDeviceSidebarOpen(!this.deviceSidebarOpen);
  }

  setDeviceSidebarOpen(open: boolean): void {
    if (this.deviceSidebarOpen === open) {
      return;
    }
    this.deviceSidebarOpen = open;
    void this.kits?.settings.patch({ deviceSidebarOpen: open });
    this.bridge.notifyImmediate('home');
  }

  onlineDeviceCount(): number {
    let count = 0;
    for (const host of this.hosts) {
      if (this.connectedIds.includes(host.id)) {
        count++;
      }
    }
    return count;
  }

  selectDevice(hostId: string): void {
    this.setCatalogHost(hostId);
  }

  openAddDeviceByCode(code: string): boolean {
    this.pairingCode = code;
    if (this.acceptPairingCode(code)) {
      this.bridge.openRoute({ kind: 'confirm' });
      return true;
    }
    return false;
  }

  openPairingSheet(): void {
    this.bridge.openRoute({ kind: 'pair' });
  }

  syncBotsFilterFlags(): void {
    this.needsOnly = this.botsFilter === 'needs-you';
    this.showPaused = this.botsFilter !== 'active';
  }

  setBotQuery(query: string): void {
    this.botQuery = query;
    this.bridge.notify();
  }

  setBotsFilter(filter: BotsFilterPreference): void {
    this.botsFilter = filter;
    this.syncBotsFilterFlags();
    void this.kits?.settings.patch({ botsFilter: filter });
    this.bridge.notify();
  }

  resetBotFilters(): void {
    this.setBotsFilter('all');
  }

  activeBotsFilterCount(): number {
    let count = 0;
    if (this.botsFilter !== 'all') {
      count++;
    }
    if (this.catalogHost) {
      count++;
    }
    return count;
  }

  setAgentQuery(query: string): void {
    this.agentQuery = query;
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  setAgentsFilter(filter: AgentsFilterPreference): void {
    this.agentsFilter = filter;
    void this.kits?.settings.patch({ agentsFilter: filter });
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  setAgentGroupBy(groupBy: AgentGroupByPreference): void {
    this.groupBy = groupBy;
    void this.kits?.settings.patch({ agentGroupBy: groupBy });
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  setAgentShowWorkers(show: boolean): void {
    this.showWorkers = show;
    void this.kits?.settings.patch({ agentShowWorkers: show });
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  setAgentUnreadOnly(unreadOnly: boolean): void {
    this.unreadOnly = unreadOnly;
    void this.kits?.settings.patch({ agentUnreadOnly: unreadOnly });
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  resetAgentFilters(): void {
    this.agentsFilter = 'all';
    this.groupBy = 'status';
    this.showWorkers = true;
    this.unreadOnly = false;
    this.catalogHost = '';
    void this.kits?.settings.patch({
      agentsFilter: 'all',
      agentGroupBy: 'status',
      agentShowWorkers: true,
      agentUnreadOnly: false
    });
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  activeAgentFilterCount(): number {
    let count = 0;
    if (this.agentsFilter !== 'all') {
      count++;
    }
    if (this.groupBy !== 'status') {
      count++;
    }
    if (!this.showWorkers) {
      count++;
    }
    if (this.unreadOnly) {
      count++;
    }
    if (this.catalogHost) {
      count++;
    }
    return count;
  }

  setWorkspacesGroupBy(groupBy: WorkspacesGroupBy): void {
    this.workspacesFilterState = {
      groupBy: groupBy,
      onlyActive: this.workspacesFilterState.onlyActive,
      hideFolders: this.workspacesFilterState.hideFolders,
      searchQuery: this.workspacesFilterState.searchQuery
    };
    void this.kits?.settings.patch({ workspacesGroupBy: groupBy });
    this.refreshWorkspacesTab();
    this.bridge.notify();
  }

  setWorkspacesOnlyActive(onlyActive: boolean): void {
    this.workspacesFilterState = {
      groupBy: this.workspacesFilterState.groupBy,
      onlyActive: onlyActive,
      hideFolders: this.workspacesFilterState.hideFolders,
      searchQuery: this.workspacesFilterState.searchQuery
    };
    void this.kits?.settings.patch({ workspacesOnlyActive: onlyActive });
    this.refreshWorkspacesTab();
    this.bridge.notify();
  }

  setWorkspacesHideFolders(hideFolders: boolean): void {
    this.workspacesFilterState = {
      groupBy: this.workspacesFilterState.groupBy,
      onlyActive: this.workspacesFilterState.onlyActive,
      hideFolders: hideFolders,
      searchQuery: this.workspacesFilterState.searchQuery
    };
    void this.kits?.settings.patch({ workspacesHideFolders: hideFolders });
    this.refreshWorkspacesTab();
    this.bridge.notify();
  }

  setWorkspacesSearchQuery(query: string): void {
    this.workspacesFilterState = {
      groupBy: this.workspacesFilterState.groupBy,
      onlyActive: this.workspacesFilterState.onlyActive,
      hideFolders: this.workspacesFilterState.hideFolders,
      searchQuery: query
    };
    this.refreshWorkspacesTab();
    this.bridge.notify();
  }

  resetWorkspacesFilters(): void {
    this.workspacesFilterState = {
      groupBy: 'desktop',
      onlyActive: false,
      hideFolders: false,
      searchQuery: this.workspacesFilterState.searchQuery
    };
    void this.kits?.settings.patch({
      workspacesGroupBy: 'desktop',
      workspacesOnlyActive: false,
      workspacesHideFolders: false
    });
    this.refreshWorkspacesTab();
    this.bridge.notify();
  }

  activeWorkspacesFilterCount(): number {
    let count = 0;
    if (this.workspacesFilterState.groupBy !== 'desktop') {
      count++;
    }
    if (this.workspacesFilterState.onlyActive) {
      count++;
    }
    if (this.workspacesFilterState.hideFolders) {
      count++;
    }
    if (this.catalogHost) {
      count++;
    }
    return count;
  }

  setDevicesQuery(query: string): void {
    this.devicesQuery = query;
    this.bridge.notify();
  }

  setCatalogHost(hostId: string): void {
    this.catalogHost = hostId;
    if (this.activeTab === 2) {
      this.refreshAgentCatalog();
    } else if (this.activeTab === 1) {
      this.catalog = this.botsCatalog();
    } else if (this.activeTab === 3) {
      this.refreshWorkspacesTab();
    }
    this.bridge.notify();
  }

  toggleCoordinatorExpanded(key: string): void {
    if (!key) {
      return;
    }
    if (this.expandedCoordinators.includes(key)) {
      this.expandedCoordinators = this.expandedCoordinators.filter((item: string) => item !== key);
    } else {
      this.expandedCoordinators = this.expandedCoordinators.concat(key);
    }
    this.bridge.notify();
  }

  isCoordinatorExpanded(key: string): boolean {
    return !!key && this.expandedCoordinators.includes(key);
  }

  displayHostName(hostId: string, fallbackName: string = ''): string {
    let original = fallbackName;
    if (!original && hostId) {
      const host = this.hosts.find((item: PairedHost) => item.id === hostId);
      original = host?.name ?? '';
    }
    return maskDemoHostName(hostId, original, this.hosts, this.settingsState.demoModeEnabled);
  }

  displayEndpoint(endpoint: string, hostId: string = ''): string {
    const idx = findHostIndex(hostId, this.hosts);
    return maskDemoEndpoint(endpoint, this.settingsState.demoModeEnabled, idx);
  }

  displayIp(ip: string): string {
    return maskDemoIp(ip, this.settingsState.demoModeEnabled);
  }

  displayTailnet(tailnet: string): string {
    return maskDemoTailnet(tailnet, this.settingsState.demoModeEnabled);
  }

  maskText(text: string): string {
    return maskDemoText(text, this.hosts, this.settingsState.demoModeEnabled);
  }

  isShowcaseFilterBypassed(): boolean {
    if (!this.isDemoShowcaseActive()) {
      return false;
    }
    const tokens = parseDemoFilterTokens(this.settingsState.demoSessionFilter);
    if (tokens.length === 0) {
      return true;
    }
    return tokens.length === 1 && tokens[0] === 'demo';
  }

  filterHomeRowsForDemo(rows: HomeRow[]): HomeRow[] {
    if (!isDemoFilterActive(this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter) || this.isShowcaseFilterBypassed()) {
      return rows;
    }
    const matched = rows.filter((row: HomeRow) =>
      homeRowMatchesDemoFilter(row, this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter)
    );
    if (this.isDemoShowcaseActive() && matched.length === 0) {
      return rows;
    }
    return matched;
  }

  filterWorkspacesForDemo(workspaces: Workspace[]): Workspace[] {
    if (!isDemoFilterActive(this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter) || this.isShowcaseFilterBypassed()) {
      return workspaces;
    }
    const matched = workspaces.filter((w: Workspace) =>
      workspaceMatchesDemoFilter(w, this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter)
    );
    if (this.isDemoShowcaseActive() && matched.length === 0) {
      return workspaces;
    }
    return matched;
  }

  directHostInstallationId(hostId: string): string {
    return this.hostInstallations.get(hostId) || this.service?.hostIdentities.get(hostId)?.installationId || '';
  }

  private buildDedupSources(targetHosts: PairedHost[], excludeArchived: boolean): HostDedupSource[] {
    const sources: HostDedupSource[] = [];
    for (let i = 0; i < targetHosts.length; i++) {
      const host = targetHosts[i];
      const rawLocal = this.hostCatalogs.get(host.id);
      const connected = this.connectedIds.includes(host.id);
      const rawRelayed = connected ? this.relayedWorkspacesByHost.get(host.id) : undefined;
      if (!rawLocal && (!rawRelayed || rawRelayed.length === 0)) {
        continue;
      }
      const filteredLocal = this.filterWorkspacesForDemo(
        excludeArchived ? (rawLocal ?? []).filter((w: Workspace) => !w.raw['isArchived']) : (rawLocal ?? [])
      );
      const localWorkspaces = this.enrichWorkspacesWithRepoHosts(host.id, filteredLocal);
      const filteredRelayed = this.filterWorkspacesForDemo(
        excludeArchived ? (rawRelayed ?? []).filter((w: Workspace) => !w.raw['isArchived']) : (rawRelayed ?? [])
      );
      const relayedWorkspaces = this.enrichWorkspacesWithRepoHosts(host.id, filteredRelayed);
      sources.push({
        hostId: host.id,
        hostName: this.displayHostName(host.id, host.name),
        hostOrder: i,
        connected: connected,
        offlineSince: this.hostOfflineSince.get(host.id) ?? 0,
        directInstallationId: this.directHostInstallationId(host.id),
        localWorkspaces: localWorkspaces,
        relayedWorkspaces: relayedWorkspaces,
        relayedHosts: this.relayedHostsByHost.get(host.id) ?? [],
        sshTargetLabels: this.hostSshTargetLabelsMap.get(host.id) ?? new Map<string, string>(),
        bots: this.filterHomeRowsForDemo(this.hostBotsByHost.get(host.id) ?? []),
        ui: this.hostUiMap.get(host.id) ?? {},
        settings: this.hostSettingsMap.get(host.id) ?? {},
        platform: this.hostPlatformMap.get(host.id) ?? {}
      });
    }
    return sources;
  }

  allFeedCatalogs(): FeedCatalog[] {
    return buildDeduplicatedFeedCatalogs(this.buildDedupSources(this.hosts, true));
  }

  hostNameMap(): Map<string, string> {
    const map: Map<string, string> = new Map();
    for (const host of this.hosts) {
      map.set(host.id, this.displayHostName(host.id, host.name));
    }
    return map;
  }

  botsCatalog(): HomeRow[] {
    const feedBots = this.hooks ? this.hooks.getFeedBots() : [];
    const scoped = !this.catalogHost
      ? feedBots.slice()
      : feedBots.filter((row: HomeRow) => row.hostId === this.catalogHost);
    return this.filterHomeRowsForDemo(scoped);
  }

  private buildBotDedupSources(targetHosts: PairedHost[]): HostDedupSource[] {
    const sources: HostDedupSource[] = [];
    for (let i = 0; i < targetHosts.length; i++) {
      const host = targetHosts[i];
      const bots = this.filterHomeRowsForDemo(this.hostBotsByHost.get(host.id) ?? []);
      const connected = this.connectedIds.includes(host.id);
      if (bots.length === 0) {
        continue;
      }
      sources.push({
        hostId: host.id,
        hostName: this.displayHostName(host.id, host.name),
        hostOrder: i,
        connected: connected,
        offlineSince: this.hostOfflineSince.get(host.id) ?? 0,
        directInstallationId: this.directHostInstallationId(host.id),
        localWorkspaces: [],
        relayedWorkspaces: [],
        relayedHosts: this.relayedHostsByHost.get(host.id) ?? [],
        sshTargetLabels: this.hostSshTargetLabelsMap.get(host.id) ?? new Map<string, string>(),
        bots: bots,
        ui: this.hostUiMap.get(host.id) ?? {},
        settings: this.hostSettingsMap.get(host.id) ?? {},
        platform: this.hostPlatformMap.get(host.id) ?? {}
      });
    }
    return sources;
  }

  mergedBotGroups(hostFilter?: string): BotComputerGroup[] {
    const targetId = hostFilter !== undefined ? hostFilter : this.catalogHost;
    if (!targetId) {
      const merged: MergedBotGroup[] = buildMergedBotGroups(this.buildBotDedupSources(this.hosts));
      return merged.map((g: MergedBotGroup): BotComputerGroup => ({
        groupKey: g.groupKey,
        isRemoteGroup: g.isRemoteGroup,
        hostId: g.hostId,
        hostName: g.hostName,
        connected: g.connected,
        offlineSince: g.offlineSince,
        bots: g.bots
      }));
    }
    const targetHosts = this.hosts.filter((h: PairedHost) => h.id === targetId);
    const groups: BotComputerGroup[] = [];
    for (const host of targetHosts) {
      const rawBots = this.filterHomeRowsForDemo(this.hostBotsByHost.get(host.id) ?? []);
      if (rawBots.length === 0) {
        continue;
      }
      const seen = new Set<string>();
      const deduped: HomeRow[] = [];
      for (let i = 0; i < rawBots.length; i++) {
        const row = rawBots[i];
        const key = `${row.executionHostId ?? ''}|${row.botId || row.workspace || row.key}`;
        if (!seen.has(key)) {
          seen.add(key);
          deduped.push(row);
        }
      }
      groups.push({
        groupKey: `host:${host.id}`,
        isRemoteGroup: false,
        hostId: host.id,
        hostName: this.displayHostName(host.id, host.name),
        connected: this.connectedIds.includes(host.id),
        offlineSince: this.hostOfflineSince.get(host.id) ?? 0,
        bots: deduped
      });
    }
    return groups;
  }

  botsGroupedByComputer(): BotComputerGroup[] {
    return this.mergedBotGroups(this.catalogHost);
  }

  private workspaceCount(hostId: string): number {
    return this.filterWorkspacesForDemo(
      this.mergedWorkspacesForHost(hostId).filter((w: Workspace) => !w.raw['isArchived'])
    ).length;
  }

  worktreeSummary(hostId: string): string {
    return this.formatWorktreeSummary(this.workspaceCount(hostId), this.hooks?.getAgentCounts(hostId)?.active ?? 0);
  }

  private formatWorktreeSummary(total: number, activeCount: number): string {
    if (total === 0) {
      return activeCount > 0
        ? t('platform.state.worktreeEmptyActive', buildI18nParams('activeCount', activeCount))
        : t('platform.state.worktreeEmpty');
    }
    if (activeCount > 0) {
      return total === 1
        ? t('platform.state.worktreeSingleActive', buildI18nParams('count', total, 'activeCount', activeCount))
        : t('platform.state.worktreePluralActive', buildI18nParams('count', total, 'activeCount', activeCount));
    }
    return total === 1
      ? t('platform.state.worktreeSingle', buildI18nParams('count', total))
      : t('platform.state.worktreePlural', buildI18nParams('count', total));
  }

  machineLine(host: PairedHost): string {
    const endpoint = this.displayEndpoint(host.endpoint || '', host.id);
    const cleaned = endpoint.replace(/^wss?:\/\//, '').replace(/^https?:\/\//, '');
    if (cleaned) {
      return cleaned;
    }
    return this.settingsState.demoModeEnabled ? `demo-host-${findHostIndex(host.id, this.hosts) + 1}` : host.id;
  }

  hostNeedsYouCount(hostId: string): number {
    let count = this.hooks?.getAgentCounts(hostId)?.needsYou ?? 0;
    const bots = this.filterHomeRowsForDemo(this.hostBotsByHost.get(hostId) ?? []);
    for (const bot of bots) {
      if (!bot.offline && (bot.needsYou ?? 0) > 0) {
        count += bot.needsYou ?? 0;
      }
    }
    if (!isDemoFilterActive(this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter)) {
      count += this.hooks ? this.hooks.getAccessRequestCount(hostId) : 0;
    }
    return count;
  }

  hostSummary(host: PairedHost): HostSummary {
    const connected = this.connectedIds.includes(host.id);
    const state: ConnectionState = this.hostStates.get(host.id) ?? (connected ? 'connected' : 'disconnected');
    const total = this.workspaceCount(host.id);
    const activeCount = this.hooks?.getAgentCounts(host.id)?.active ?? 0;
    return {
      hostId: host.id,
      hostName: this.displayHostName(host.id, host.name),
      connected: connected,
      state: state,
      offlineSince: this.hostOfflineSince.get(host.id) ?? 0,
      worktreeCount: total,
      activeAgentCount: activeCount,
      worktreeSummary: this.formatWorktreeSummary(total, activeCount),
      machineLine: this.machineLine(host),
      needsYouCount: this.hostNeedsYouCount(host.id),
      latencyMs: this.hostLatencyMs.get(host.id)
    };
  }

  async loadCatalog(refreshFeedFn: () => Promise<void>): Promise<void> {
    const revision = ++this.catalogRevision;
    if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      if (this.activeTab === 0) {
        this.catalogLoading = false;
        await refreshFeedFn();
        return;
      }
      if (this.activeTab === 1) {
        this.catalog = this.botsCatalog();
      } else if (this.activeTab === 2) {
        this.catalog = this.agentCatalog(this.catalogHost);
      }
      this.catalogLoading = false;
      this.bridge.notify();
      return;
    }
    if (!this.service) {
      this.catalogLoading = false;
      this.bridge.notify();
      return;
    }
    if (this.activeTab === 0) {
      this.catalogLoading = false;
      await refreshFeedFn();
      return;
    }
    if (this.activeTab === 2) {
      this.catalog = this.agentCatalog(this.catalogHost);
      this.catalogLoading = false;
      this.bridge.notify();
      void this.refreshConnectedHostsForAgents(false);
      return;
    }
    if (this.activeTab === 3 || this.activeTab === 4) {
      this.catalogLoading = false;
      this.bridge.notify();
      return;
    }
    this.catalog = this.botsCatalog();
    const targets = this.catalogHost
      ? this.hosts.filter((h: PairedHost) => h.id === this.catalogHost)
      : this.hosts;
    if (targets.length === 0) {
      this.catalogLoading = false;
      this.bridge.notify();
      return;
    }
    this.catalogLoading = this.catalog.length === 0;
    this.bridge.notify();
    try {
      await Promise.all(
        targets.map(async (host: PairedHost): Promise<void> => {
          if (!this.service) {
            return;
          }
          try {
            if (!this.connectedIds.includes(host.id)) {
              await this.service.openHost(host);
            }
            if (revision !== this.catalogRevision) {
              return;
            }
            await this.hooks?.onCatalogHostLoaded(host.id);
          } catch {
            // Keep last-seen cached bots for offline hosts
          }
        })
      );
      if (revision === this.catalogRevision) {
        this.catalog = this.botsCatalog();
      }
    } finally {
      if (revision === this.catalogRevision) {
        this.catalogLoading = false;
        this.bridge.notify();
      }
    }
  }

  private matchesAgentsFilter(row: HomeRow): boolean {
    if (this.agentsFilter === 'all') {
      return true;
    }
    if (this.agentsFilter === 'unread') {
      return row.unread === true;
    }
    if (this.agentsFilter === 'needs-you') {
      return (row.needsYou ?? 0) > 0 || row.state === 'waiting' || row.state === 'blocked' || row.state === 'permission';
    }
    if (this.agentsFilter === 'running') {
      return row.state === 'working' || row.state === 'monitoring';
    }
    return true;
  }

  agentCatalog(id?: string): HomeRow[] {
    const filterHost = id !== undefined ? id : this.catalogHost;
    const effectiveUnreadOnly = this.unreadOnly || this.agentsFilter === 'unread';
    let rows = agentSections(
      this.allFeedCatalogs(),
      this.agentQuery,
      this.showWorkers,
      effectiveUnreadOnly,
      this.groupBy,
      filterHost ? filterHost : null,
      this.pendingAgentActivity
    );
    if (isDemoFilterActive(this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter) && !this.isShowcaseFilterBypassed()) {
      const matched = rows.filter((row: HomeRow) =>
        homeRowMatchesDemoFilter(row, this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter)
      );
      if (!this.isDemoShowcaseActive() || matched.length > 0) {
        rows = matched;
      }
    }
    if (this.agentsFilter === 'all' || this.agentsFilter === 'unread') {
      return rows;
    }
    return rows.filter((row: HomeRow) => this.matchesAgentsFilter(row));
  }

  private readonly lastAgentRefreshAtByHost: Map<string, number> = new Map();

  async refreshConnectedHostsForAgents(force: boolean = false): Promise<void> {
    if (!this.service || isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return;
    }
    const targets = this.catalogHost
      ? this.hosts.filter((h: PairedHost) => h.id === this.catalogHost)
      : this.hosts;
    const now = Date.now();
    const toRefresh = targets.filter((host: PairedHost) => {
      if (!this.connectedIds.includes(host.id)) {
        return false;
      }
      if (force) {
        return true;
      }
      const last = this.lastAgentRefreshAtByHost.get(host.id) ?? 0;
      return now - last >= 3000;
    });
    if (toRefresh.length === 0) {
      return;
    }
    await Promise.allSettled(
      toRefresh.map(async (host: PairedHost): Promise<void> => {
        if (!this.service) {
          return;
        }
        this.lastAgentRefreshAtByHost.set(host.id, Date.now());
        try {
          await this.service.refresh(host.id);
        } catch {
          // Keep cached catalog on transient host refresh failure.
        }
      })
    );
    this.refreshAgentCatalog();
    this.bridge.notify('home');
  }

  refreshAgentCatalog(): void {
    if (this.activeTab === 2) {
      this.catalog = this.agentCatalog(this.catalogHost);
    }
  }

  visibleCatalog(): HomeRow[] {
    if (this.activeTab === 2) {
      return this.agentQuery.trim()
        ? this.catalog
        : this.catalog.filter((row: HomeRow) => row.group !== 'idle');
    }
    const words = this.botQuery.trim().toLowerCase();
    return this.catalog.filter((row: HomeRow) => {
      if (this.botsFilter === 'needs-you' && (row.needsYou ?? 0) <= 0) {
        return false;
      }
      if (this.botsFilter === 'active' && row.paused) {
        return false;
      }
      if (this.botsFilter === 'paused' && !row.paused) {
        return false;
      }
      if (this.needsOnly && (row.needsYou ?? 0) <= 0) {
        return false;
      }
      if (!this.showPaused && row.paused) {
        return false;
      }
      if (!words) {
        return true;
      }
      return row.title.toLowerCase().includes(words) ||
        (row.desktopName ?? '').toLowerCase().includes(words) ||
        row.detail.toLowerCase().includes(words);
    });
  }

  idleCount(): number {
    return this.catalog.filter((row: HomeRow) => row.group === 'idle').length;
  }

  groupName(group: string): string {
    const host = this.hosts.find((item: PairedHost) => item.id === group);
    if (host) {
      return this.displayHostName(host.id, host.name);
    }
    if (group === 'needs-you') {
      return t('common.status.needsYou');
    }
    if (group === 'working') {
      return t('common.status.working');
    }
    if (group === 'done') {
      return t('common.status.done');
    }
    if (group === 'failed') {
      return t('platform.state.groupFailed');
    }
    if (group === 'idle') {
      return t('common.status.idle');
    }
    return group;
  }

  disconnectHost(hostId: string): void {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return;
    }
    if (!this.service || !hostId) {
      return;
    }
    try {
      this.service.client(hostId).close();
    } catch {
      // Already disconnected
    }
    if (!this.hostOfflineSince.has(hostId)) {
      this.hostOfflineSince.set(hostId, Date.now());
    }
    this.connectedIds = this.connectedIds.filter((id: string) => id !== hostId);
    this.hostStates.set(hostId, 'disconnected');
    this.refreshCurrentCatalog();
    this.refreshWorkspacesTab();
    if (this.currentHost?.id === hostId) {
      this.setCurrentHostConnectionState('disconnected');
    }
    this.hooks?.onAgentsChanged();
    this.refreshAgentCatalog();
    this.bridge.notify();
  }

  async reconnectHost(hostId: string, hydrateClientIds: (hosts: PairedHost[]) => void): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return;
    }
    if (!this.service || !hostId) {
      return;
    }
    const host = this.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return;
    }
    try {
      hydrateClientIds([host]);
      this.service.resetHostPathHealth(host.id);
      await this.service.openHost(host, true);
      await this.hooks?.onCatalogHostLoaded(hostId);
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
    } finally {
      this.bridge.notify();
    }
  }

  acceptPairingCode(code: string): boolean {
    const offer = parsePairingCode(code);
    if (!offer) {
      this.bridge.setBanner(t('platform.state.invalidPairingCode'), true);
      return false;
    }
    this.pendingOffer = offer;
    this.bridge.clearBanner();
    this.bridge.notify();
    return true;
  }

  async confirmPair(hydrateClientIds: (hosts: PairedHost[]) => void): Promise<PairedHost | null> {
    const offer = this.pendingOffer;
    if (!offer || !this.service) {
      return null;
    }
    this.busy = true;
    this.bridge.clearBanner();
    this.bridge.notify();
    try {
      const host = await this.service.pair(offer);
      this.hosts = this.service.listHosts();
      hydrateClientIds([host]);
      this.hostStates.set(host.id, 'connected');
      this.hostOfflineSince.delete(host.id);
      if (!this.connectedIds.includes(host.id)) {
        this.connectedIds = this.connectedIds.concat(host.id);
      }
      this.currentHost = host;
      this.setCurrentHostConnectionState('connected');
      this.pairingCode = '';
      this.settingsState.onboardingCompleted = true;
      void this.kits?.settings.patch({ onboardingCompleted: true });
      this.kits?.haptics.notify('success');
      this.bridge.emitToast(t('platform.state.pairedHost', buildI18nParams('name', host.name)));
      this.bridge.notify();
      try {
        await this.service.refresh(host.id);
        void this.loadCardSettings(host.id);
      } catch {
        // Pairing already succeeded and host is saved; background refresh/reconnect will retry
      }
      this.bridge.notify();
      return host;
    } catch (error) {
      this.kits?.haptics.notify('error');
      this.bridge.setBanner((error as Error).message, true);
      return null;
    } finally {
      this.busy = false;
      this.bridge.notify();
    }
  }

  async openHost(host: PairedHost, hydrateClientIds: (hosts: PairedHost[]) => void): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      this.hooks?.onHostOpened();
      this.currentHost = host;
      this.setCurrentHostConnectionState('connected');
      this.selectedWorkspace = '';
      this.selectedExecutionHost = '';
      this.workspaceSearch = '';
      this.foldedSections = [];
      this.unfoldedAgents = [];
      this.computerPlatform = this.hostPlatformMap.get(host.id) ?? {};
      this.computerUi = this.hostUiMap.get(host.id) ?? {};
      this.computerSettings = this.hostSettingsMap.get(host.id) ?? {};
      this.computerGroups = [];
      this.allHostBots = false;
      this.workspaces = this.mergedWorkspacesForHost(host.id);
      this.bridge.clearBanner();
      this.busy = false;
      this.updateComputerCards();
      this.bridge.notify();
      return;
    }
    hydrateClientIds([host]);
    this.hooks?.onHostOpened();
    this.service?.notifications.setViewingTarget('', '', '');
    this.currentHost = host;
    this.setCurrentHostConnectionState(this.connectedIds.includes(host.id) ? 'connected' : 'connecting');
    this.selectedWorkspace = '';
    this.selectedExecutionHost = '';
    this.workspaceSearch = '';
    this.foldedSections = [];
    this.unfoldedAgents = [];
    this.computerPlatform = {};
    this.computerUi = {};
    this.computerSettings = {};
    this.computerGroups = [];
    this.allHostBots = false;
    this.workspaces = this.mergedWorkspacesForHost(host.id);
    this.bridge.clearBanner();
    this.busy = true;
    this.updateComputerCards();
    this.bridge.notify();
    try {
      if (this.service) {
        // Opening a host screen retries any relayed server previously marked too large (092230022).
        this.service.relayServers.requestRetryTooLarge(host.id);
        await this.service.openHost(host);
        void this.loadCardSettings(host.id);
      }
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
    } finally {
      this.busy = false;
      this.bridge.notify();
    }
  }

  async refreshCurrentHost(): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      this.updateComputerCards();
      this.bridge.notify();
      return;
    }
    if (!this.currentHost || !this.service) {
      return;
    }
    this.busy = true;
    this.bridge.notify();
    try {
      await this.service.refresh(this.currentHost.id);
      this.bridge.clearBanner();
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
    } finally {
      this.busy = false;
      this.bridge.notify();
    }
  }

  async loadHostMetadata(hostId: string): Promise<void> {
    if (!this.service || !hostId || !this.connectedIds.includes(hostId)) {
      return;
    }
    try {
      const meta: HostViewMetadata = await loadHostViewMetadata(this.service.client(hostId));
      this.hostUiMap.set(hostId, meta.ui);
      this.hostSettingsMap.set(hostId, meta.settings);
      this.hostPlatformMap.set(hostId, meta.platform);
      if (meta.repos.length > 0) {
        this.hostReposMap.set(hostId, meta.repos);
      }
      if (meta.detectedAgents !== null) {
        this.hostDetectedAgentsMap.set(hostId, meta.detectedAgents);
      }
      this.hostDisabledAgentsMap.set(hostId, meta.disabledAgents);
      if (meta.defaultAgent) {
        this.hostDefaultAgentMap.set(hostId, meta.defaultAgent);
      } else {
        this.hostDefaultAgentMap.delete(hostId);
      }
      this.hostChatCapableAgentsMap.set(hostId, meta.chatCapableAgents);
      if (meta.sshTargetLabels.size > 0) {
        this.hostSshTargetLabelsMap.set(hostId, meta.sshTargetLabels);
        this.hooks?.onAgentsChanged();
        this.refreshAgentCatalog();
      }
      if (this.currentHost?.id === hostId) {
        this.computerUi = meta.ui;
        this.computerSettings = meta.settings;
        this.computerPlatform = meta.platform;
        this.updateComputerCards();
      }
      this.refreshWorkspacesTab();
      this.bridge.notify('all');
      void this.refreshPairedServerAsks(hostId);
    } catch {
      // Ignore background metadata fetch errors
    }
  }

  enabledAgentsForHost(hostId: string): ChatAgent[] {
    const targetHostId = hostId || this.currentHost?.id || '';
    const disabledList = targetHostId ? (this.hostDisabledAgentsMap.get(targetHostId) ?? []) : [];
    const disabledSet = new Set<string>(disabledList.map((id: string) => id.trim().toLowerCase()));
    const withoutDisabled = chatAgents.filter((agent: ChatAgent) => !disabledSet.has(agent.id.toLowerCase()));
    const base = withoutDisabled.length > 0 ? withoutDisabled : chatAgents.slice();

    let filtered: ChatAgent[] = base;
    if (targetHostId && this.hostDetectedAgentsMap.has(targetHostId)) {
      const detected = this.hostDetectedAgentsMap.get(targetHostId) ?? [];
      if (detected.length > 0) {
        const detectedSet = new Set<string>(detected.map((id: string) => id.trim().toLowerCase()));
        const matched = base.filter((agent: ChatAgent) => detectedSet.has(agent.id.toLowerCase()));
        if (matched.length > 0) {
          filtered = matched;
        }
      }
    }

    const defaultId = targetHostId ? (this.hostDefaultAgentMap.get(targetHostId) ?? '').trim().toLowerCase() : '';
    if (defaultId) {
      const defIdx = filtered.findIndex((agent: ChatAgent) => agent.id.toLowerCase() === defaultId);
      if (defIdx > 0) {
        const ordered = filtered.slice();
        const picked = ordered.splice(defIdx, 1)[0];
        ordered.unshift(picked);
        return ordered;
      }
    }
    return filtered;
  }

  defaultAgentForHost(hostId: string): string {
    const enabled = this.enabledAgentsForHost(hostId);
    if (enabled.length > 0) {
      return enabled[0].id;
    }
    return chatAgents[0]?.id ?? 'claude';
  }

  canAgentUseChat(hostId: string, agentId: string): boolean {
    const normalized = (agentId || '').trim().toLowerCase();
    if (!normalized || normalized === '__blank__') {
      return false;
    }
    const targetHostId = hostId || this.currentHost?.id || '';
    if (targetHostId && this.hostChatCapableAgentsMap.has(targetHostId)) {
      const chatCapable = this.hostChatCapableAgentsMap.get(targetHostId) ?? null;
      if (chatCapable !== null) {
        return chatCapable.some((id: string) => id.trim().toLowerCase() === normalized);
      }
    }
    if (!targetHostId || !this.service) {
      return false;
    }
    const caps = this.service.capabilities.get(targetHostId) ?? [];
    return caps.includes('agent-session.structured.v1');
  }

  private repoHostInputsForHost(hostId: string): RepoHostInput[] {
    const repos = hostId ? (this.hostReposMap.get(hostId) ?? []) : [];
    const out: RepoHostInput[] = [];
    for (const repo of repos) {
      out.push({
        id: repo.id,
        connectionId: repo.connectionId || null,
        executionHostId: repo.executionHostId || null
      });
    }
    return out;
  }

  private enrichWorkspacesWithRepoHosts(hostId: string, workspaces: Workspace[]): Workspace[] {
    const repos = this.hostReposMap.get(hostId);
    if (!repos || repos.length === 0) {
      return workspaces;
    }
    const repoHostById = new Map<string, string>();
    for (const repo of repos) {
      const resolved = repo.executionHostId
        ? repo.executionHostId
        : (repo.connectionId ? `ssh:${repo.connectionId}` : '');
      if (repo.id && resolved) {
        repoHostById.set(repo.id, resolved);
      }
    }
    if (repoHostById.size === 0) {
      return workspaces;
    }
    return workspaces.map((ws: Workspace): Workspace => {
      const existingExec = ws.raw['executionHostId'];
      const existingHost = ws.raw['hostId'];
      if (
        (typeof existingExec === 'string' && existingExec.trim().length > 0) ||
        (typeof existingHost === 'string' && existingHost.trim().length > 0)
      ) {
        return ws;
      }
      const repoId = typeof ws.raw['repoId'] === 'string' ? (ws.raw['repoId'] as string) : '';
      const mappedHost = repoId ? repoHostById.get(repoId) : undefined;
      if (!mappedHost) {
        return ws;
      }
      const clonedRaw: Record<string, Object> = {};
      const keys = Object.keys(ws.raw);
      for (const k of keys) {
        clonedRaw[k] = ws.raw[k];
      }
      clonedRaw['executionHostId'] = mappedHost;
      return new Workspace(ws.id, ws.name, ws.repo, ws.path, ws.status, ws.agents, clonedRaw);
    });
  }

  private workspaceHostInputs(hostFilter?: string): WorkspaceHostInput[] {
    const targetId = hostFilter !== undefined ? hostFilter : this.catalogHost;
    if (!targetId) {
      return buildMergedWorkspaceHostInputs(this.buildDedupSources(this.hosts, false));
    }
    const targetHosts = this.hosts.filter((h: PairedHost) => h.id === targetId);
    const inputs: WorkspaceHostInput[] = [];
    for (const host of targetHosts) {
      const localWorkspaces = this.hostCatalogs.get(host.id);
      const relayedWorkspaces = this.connectedIds.includes(host.id)
        ? this.relayedWorkspacesByHost.get(host.id)
        : undefined;
      if (!localWorkspaces && (!relayedWorkspaces || relayedWorkspaces.length === 0)) {
        continue;
      }
      const workspaces = this.mergedWorkspacesForHost(host.id);
      const enriched = this.enrichWorkspacesWithRepoHosts(host.id, this.filterWorkspacesForDemo(workspaces));
      inputs.push({
        groupKey: `host:${host.id}`,
        isRemoteGroup: false,
        hostId: host.id,
        hostName: this.displayHostName(host.id, host.name),
        connected: this.connectedIds.includes(host.id),
        offlineSince: this.hostOfflineSince.get(host.id) ?? 0,
        workspaces: enriched,
        bots: this.filterHomeRowsForDemo(this.hostBotsByHost.get(host.id) ?? []),
        ui: this.hostUiMap.get(host.id) ?? {},
        settings: this.hostSettingsMap.get(host.id) ?? {},
        platform: this.hostPlatformMap.get(host.id) ?? {}
      });
    }
    return inputs;
  }

  get workspaceGroups(): WorkspaceHostGroup[] {
    return this.workspaceProjection.groups;
  }

  get recentWorkspaces(): WorkspaceCardItem[] {
    return this.workspaceProjection.recentWorkspaces;
  }

  refreshWorkspacesTab(): void {
    this.workspaceProjection = new WorkspaceProjection(() => this.workspaceHostInputs(), this.workspacesFilterState);
  }

  async loadReposForHost(hostId: string, forceRefresh: boolean = false): Promise<RepoCatalogOption[]> {
    const cached = this.hostReposMap.get(hostId);
    if (!forceRefresh && cached && cached.length > 0) {
      return cached;
    }
    if (!this.service || !hostId) {
      return [];
    }
    try {
      const host = this.hosts.find((h: PairedHost) => h.id === hostId);
      if (host && !this.connectedIds.includes(hostId)) {
        await this.service.openHost(host);
      }
      const repos = await loadReposForHost(this.service.client(hostId));
      this.hostReposMap.set(hostId, repos);
      this.refreshWorkspacesTab();
      if (this.currentHost?.id === hostId) {
        this.updateComputerCards();
      }
      this.bridge.notify();
      return repos;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return cached ?? [];
    }
  }

  suggestWorkspaceName(hostId: string, repoId: string = ''): string {
    const workspaces = this.hostCatalogs.get(hostId) ?? [];
    const ui = this.hostUiMap.get(hostId);
    const retiredNames: string[] = [];
    if (ui && typeof ui['retiredNamesByRepo'] === 'object' && ui['retiredNamesByRepo'] !== null) {
      const byRepo = ui['retiredNamesByRepo'] as Record<string, Object>;
      if (repoId && Array.isArray(byRepo[repoId])) {
        const list = byRepo[repoId] as Object[];
        for (const entry of list) {
          if (typeof entry === 'string') {
            retiredNames.push(entry);
          }
        }
      } else {
        const keys = Object.keys(byRepo);
        for (const k of keys) {
          const list = byRepo[k];
          if (Array.isArray(list)) {
            for (const entry of list as Object[]) {
              if (typeof entry === 'string' && !retiredNames.includes(entry)) {
                retiredNames.push(entry);
              }
            }
          }
        }
      }
    }
    return suggestWorkspaceNameForHost(workspaces, retiredNames);
  }

  async loadRepoHooksSummary(
    hostId: string,
    repoId: string,
    baseBranch?: string
  ): Promise<RepoHooksSummary> {
    if (!this.service || !hostId || !repoId) {
      return { hasSetup: false, setupRunPolicy: 'run-by-default', command: '' };
    }
    try {
      return await loadRepoHooksSummary(this.service.client(hostId), repoId, baseBranch);
    } catch {
      return { hasSetup: false, setupRunPolicy: 'run-by-default', command: '' };
    }
  }

  async createWorkspace(req: WorkspaceCreateRequest): Promise<WorkspaceCreateOutcome | null> {
    if (!this.service || !req.hostId || this.creatingWorkspace) {
      return null;
    }
    this.creatingWorkspace = true;
    this.bridge.clearBanner();
    this.bridge.notify();
    try {
      const host = this.hosts.find((h: PairedHost) => h.id === req.hostId);
      if (host && !this.connectedIds.includes(req.hostId)) {
        await this.service.openHost(host);
      }
      const client = this.service.client(req.hostId);
      const caps = this.service.capabilities.get(req.hostId) ?? [];
      const outcome = await createWorkspaceOnHost(client, caps, req, this.settingsState.language);
      this.kits?.haptics.notify('success');
      if (outcome.warning) {
        this.bridge.setBanner(outcome.warning, false);
      }
      await this.service.refresh(req.hostId);
      if (host) {
        this.currentHost = host;
        this.setCurrentHostConnectionState(this.connectedIds.includes(host.id) ? 'connected' : this.connectionState);
        this.workspaces = this.mergedWorkspacesForHost(host.id);
        this.selectedWorkspace = outcome.worktreeId;
        this.selectedExecutionHost = this.resolveExecutionHostForWorkspace(host.id, outcome.worktreeId);
      }
      this.refreshWorkspacesTab();
      this.bridge.notify();
      return outcome;
    } catch (error) {
      this.kits?.haptics.notify('error');
      this.bridge.setBanner((error as Error).message, true);
      return null;
    } finally {
      this.creatingWorkspace = false;
      this.bridge.notify();
    }
  }

  async setWorkspacePinned(
    hostId: string,
    worktreeId: string,
    pinned: boolean,
    executionHost?: string
  ): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const list = this.hostCatalogs.get(hostId) ?? [];
      for (const ws of list) {
        if (ws.id === worktreeId) {
          ws.raw['isPinned'] = pinned;
        }
      }
      this.refreshWorkspacesTab();
      this.kits?.haptics.impact('light');
      this.bridge.notify();
      return true;
    }
    if (!this.service || !hostId || !worktreeId) {
      return false;
    }
    try {
      const resolvedExec = executionHost || this.resolveExecutionHostForWorkspace(hostId, worktreeId);
      const client = resolvedExec
        ? this.service.scopedClient(hostId, resolvedExec)
        : this.service.clientForWorkspace(hostId, worktreeId);
      await setWorkspacePinnedOnClient(client, worktreeId, pinned);
      await this.service.refresh(hostId);
      this.kits?.haptics.impact('light');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async archiveWorkspace(hostId: string, worktreeId: string, executionHost?: string): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const list = this.hostCatalogs.get(hostId) ?? [];
      for (const ws of list) {
        if (ws.id === worktreeId) {
          ws.raw['isArchived'] = true;
        }
      }
      this.refreshWorkspacesTab();
      this.kits?.haptics.notify('success');
      this.bridge.notify();
      return true;
    }
    if (!this.service || !hostId || !worktreeId) {
      return false;
    }
    try {
      const resolvedExec = executionHost || this.resolveExecutionHostForWorkspace(hostId, worktreeId);
      const client = resolvedExec
        ? this.service.scopedClient(hostId, resolvedExec)
        : this.service.clientForWorkspace(hostId, worktreeId);
      await archiveWorkspaceOnClient(client, worktreeId);
      await this.service.refresh(hostId);
      this.kits?.haptics.notify('success');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async renameWorkspace(
    hostId: string,
    worktreeId: string,
    displayName: string,
    executionHost?: string
  ): Promise<boolean> {
    const trimmed = displayName.trim();
    if (!hostId || !worktreeId || !trimmed) {
      return false;
    }
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const list = this.hostCatalogs.get(hostId) ?? [];
      const updated = list.map((ws: Workspace): Workspace => {
        if (ws.id !== worktreeId) {
          return ws;
        }
        ws.raw['displayName'] = trimmed;
        return new Workspace(ws.id, trimmed, ws.repo, ws.path, ws.status, ws.agents, ws.raw);
      });
      this.hostCatalogs.set(hostId, updated);
      this.refreshWorkspacesTab();
      this.kits?.haptics.notify('success');
      this.bridge.notify();
      return true;
    }
    if (!this.service) {
      return false;
    }
    try {
      const resolvedExec = executionHost || this.resolveExecutionHostForWorkspace(hostId, worktreeId);
      const client = this.service.clientForExecutionHost(hostId, resolvedExec);
      await renameWorkspaceOnClient(client, worktreeId, trimmed);
      await this.service.refresh(hostId);
      this.kits?.haptics.notify('success');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async sleepWorkspace(hostId: string, worktreeId: string, executionHost?: string): Promise<boolean> {
    if (!this.service || !hostId || !worktreeId) {
      return false;
    }
    try {
      const resolvedExec = executionHost || this.resolveExecutionHostForWorkspace(hostId, worktreeId);
      const client = this.service.clientForExecutionHost(hostId, resolvedExec);
      await sleepWorkspaceOnClient(client, worktreeId);
      await this.service.refresh(hostId);
      this.kits?.haptics.impact('light');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async loadCardSettings(hostId: string): Promise<void> {
    if (!this.service) {
      return;
    }
    const client = this.service.client(hostId);
    const read = async (method: string): Promise<Record<string, Object>> => {
      try {
        return readResult(await client.request(method));
      } catch {
        return {};
      }
    };
    const replies = await Promise.all([read('ui.get'), read('settings.get'), read('host.platform')]);
    const raw = replies[1]['settings'] as Record<string, Object>;
    const layout: Record<string, Object> = {};
    for (const key of ['compactWorktreeCards', 'experimentalNewWorktreeCardStyle', 'showPinnedWorktreesInGroups']) {
      if (typeof raw?.[key] === 'boolean') {
        layout[key] = raw[key];
      }
    }
    const settingsEnvelope: Record<string, Object> = { 'settings': layout };
    this.hostUiMap.set(hostId, replies[0]);
    this.hostSettingsMap.set(hostId, settingsEnvelope);
    this.hostPlatformMap.set(hostId, replies[2]);
    this.refreshWorkspacesTab();

    if (this.currentHost?.id !== hostId) {
      this.bridge.notify();
      return;
    }
    this.computerUi = replies[0];
    this.computerPlatform = replies[2];
    this.computerSettings = settingsEnvelope;
    this.updateComputerCards();
    this.bridge.notify();
  }

  updateComputerCards(): void {
    const feedBots = this.hooks ? this.hooks.getFeedBots() : [];
    const homes = feedBots
      .filter((row: HomeRow) => row.hostId === this.currentHost?.id)
      .map((row: HomeRow) => row.workspace);
    const filteredWorkspaces = this.filterWorkspacesForDemo(this.workspaces);
    const repoHosts = this.repoHostInputsForHost(this.currentHost?.id ?? '');
    this.computerGroups = computerSections(
      filteredWorkspaces.map((row: Workspace) => row.raw),
      this.workspaceSearch,
      this.computerUi,
      this.computerSettings,
      homes,
      this.computerPlatform,
      repoHosts
    );
  }

  hostBots(): HomeRow[] {
    const feedBots = this.hooks ? this.hooks.getFeedBots() : [];
    const query = this.workspaceSearch.trim().toLowerCase();
    return this.filterHomeRowsForDemo(feedBots).filter(
      (row: HomeRow) => row.hostId === this.currentHost?.id &&
        row.title.toLowerCase().includes(query)
    );
  }

  hostPath(hostId: string): ConnectionPath | null {
    if (!this.connectedIds.includes(hostId)) {
      return null;
    }
    return this.hostPaths.get(hostId) ?? this.service?.activePaths.get(hostId) ?? null;
  }

  async suggestedVpn(hostId: string): Promise<string[]> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const host = this.hosts.find((item: PairedHost) => item.id === hostId);
      return host?.vpnEndpoint ? [host.vpnEndpoint] : [];
    }
    if (!this.service) {
      return [];
    }
    const host = this.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return [];
    }
    return await this.service.suggestedVpn(host);
  }

  async verifyVpn(hostId: string, endpoint: string): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return endpoint.trim().length > 0;
    }
    if (!this.service) {
      return false;
    }
    const host = this.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return false;
    }
    try {
      const ok = await this.service.verifyVpn(host, endpoint);
      if (ok) {
        this.bridge.setBanner(t('platform.state.vpnVerified'), false);
      }
      return ok;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async clearVpnEndpoint(hostId: string): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return;
    }
    if (!this.service) {
      return;
    }
    await this.service.clearVpnEndpoint(hostId);
    this.bridge.notify();
  }

  async setConnectionPreference(hostId: string, pref: ConnectionPreference): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      this.hosts = this.hosts.map((h: PairedHost): PairedHost => {
        if (h.id !== hostId) {
          return h;
        }
        return {
          id: h.id,
          name: h.name,
          endpoint: h.endpoint,
          publicKeyB64: h.publicKeyB64,
          fingerprint: h.fingerprint,
          vpnEndpoint: h.vpnEndpoint,
          relay: h.relay,
          connectionPreference: pref
        };
      });
      this.bridge.notify();
      return;
    }
    if (!this.service) {
      return;
    }
    try {
      await this.service.setConnectionPreference(hostId, pref);
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
    }
  }

  chatWorkspaces(): Workspace[] {
    return this.workspaces.filter((w: Workspace) => !w.raw['isArchived']);
  }

  async removeHost(host: PairedHost): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) || isDemoShowcaseHostId(host.id)) {
      return false;
    }
    if (!this.service) {
      return false;
    }
    const ok = await this.settingsState.requireBiometricIfEnabled(
      t('home.screen.removeComputerTitle'),
      t('platform.state.verifyRemoveHost', buildI18nParams('name', host.name))
    );
    if (!ok) {
      return false;
    }
    await this.service.removeHost(host);
    this.hostInstallations.delete(host.id);
    this.hostCatalogs.delete(host.id);
    this.relayedWorkspacesByHost.delete(host.id);
    this.relayedHostsByHost.delete(host.id);
    this.tooLargeRelayedServersByHost.delete(host.id);
    this.hostOfflineSince.delete(host.id);
    this.hostBotsByHost.delete(host.id);
    this.hostUiMap.delete(host.id);
    this.hostSettingsMap.delete(host.id);
    this.hostPlatformMap.delete(host.id);
    this.hostReposMap.delete(host.id);
    this.hostDetectedAgentsMap.delete(host.id);
    this.hostDisabledAgentsMap.delete(host.id);
    this.hostDefaultAgentMap.delete(host.id);
    this.hostChatCapableAgentsMap.delete(host.id);
    this.refreshCurrentCatalog();
    this.hooks?.onBotHostRemoved(host.id);
    this.hooks?.onFeedBotsChanged();
    this.hooks?.onAgentsChanged();
    this.refreshAgentCatalog();
    this.refreshWorkspacesTab();
    if (this.activeTab === 1) {
      this.catalog = this.botsCatalog();
    }
    if (this.currentHost?.id === host.id) {
      this.hooks?.onHostOpened();
      this.currentHost = null;
      this.recomputeConnectionLabel();
      this.workspaces = [];
      this.service?.notifications.setViewingTarget('', '', '');
    }
    this.kits?.haptics.notify('success');
    this.bridge.notify();
    return true;
  }
}

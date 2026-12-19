import { AgentActivityBatch, AgentActivityHostBatch, AgentFeedSnapshot } from '../application/feed-activity';
import { BotItemResolutionGuard } from '../application/bot-item-resolution-guard';
import { util } from '@kit.ArkTS';
import { notificationManager } from '@kit.NotificationKit';
import { widgetPriority, compareActivityRows, isWorkingActivityRow, isNeedsYouActivityRow } from '../application/activity-ranking';
import { SessionTab, Workspace } from '../application/agent-catalog-service';
import {
  buildFeedItems,
  executeFeedQuickActionOnClient,
  FeedItemModel,
  hydrateAgentFeedActionStrip,
  hydrateBotFeedActionStrip,
  loadAllHostAccessRequests,
  setStripBusy,
  toggleQuestionOptionInStrip
} from '../application/feed-action-service';
import {
  applyCachedBotPictures,
  cloneHomeRowWithAvatarUri,
  loadBotPictures,
  loadHostBots
} from '../application/home-catalog';
import { HostConnectionService } from '../application/host-connection-service';
import { RelayedServerInfo } from '../application/host-relay-servers-service';
import { BotDedupHostContext, deduplicateBotRowsAcrossHosts } from '../application/remote-host-dedup';
import { t } from '../i18n/harmony-i18n';
import {
  activeFeedRows,
  BotAccessRequestEntry,
  HomeRow,
  sendAgentActivity
} from '../mobile/orca-mobile';
import { PairedHost } from '../persistence/host-store';
import {
  FeedCardActionStrip,
  FeedFilterPreference,
  FeedFilterState,
  FeedQuickActionOption,
  LiveViewAgentPayload,
  LiveViewPhase,
  LiveViewSessionItem,
  OrcaWidgetFocusItem,
  OrcaWidgetItemTone,
  SystemKitsFacade
} from '../platform/contracts';
import { appLog } from '../platform/diagnostic-log-service';
import { RpcRefusal } from '../protocol/reply-readers';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { CatalogStore } from './CatalogStore';
import {
  feedItemMatchesDemoFilter,
  isDemoFilterActive,
  isDemoModeEffective,
  isDemoShowcaseHostId,
  maskDemoHostName
} from './demo-mode-mask';
import { SettingsState, StoreBridge } from './SettingsState';

export interface FeedActionHooks {
  openFeedItem(item: FeedItemModel): Promise<boolean>;
  openHost(host: PairedHost): Promise<void>;
  toggleBotActive(hostId: string, botId: string, active: boolean): Promise<boolean>;
  scheduleLiveSync(): void;
  syncActiveBotAvatar(hostId: string, botId: string, version: string, uri: string): void;
  refreshActiveBotDetailIfMatching(hostId: string, botId?: string): void;
  loadHostBotGroups?(hostId: string): void;
}

const LIVE_VIEW_COALESCE_MS = 800;
const LIVE_VIEW_RECENT_DONE_TTL_MS = 2 * 60 * 1000;

interface RecentCompletedLiveViewEntry {
  key: string;
  item: LiveViewSessionItem;
  completedAt: number;
}

function isStaleOfflineStateWord(stateWord: string | undefined): boolean {
  if (!stateWord) {
    return false;
  }
  const trimmed = stateWord.trim();
  return trimmed === 'Offline' || trimmed === t('bots.harmony.row.offline');
}

function cloneHomeRowWithOffline(row: HomeRow, offline: boolean): HomeRow {
  const nextStateWord = !offline && isStaleOfflineStateWord(row.stateWord)
    ? ''
    : row.stateWord;
  return {
    key: row.key,
    title: row.title,
    detail: row.detail,
    workspace: row.workspace,
    pane: row.pane,
    age: row.age,
    state: row.state,
    botId: row.botId,
    botSession: row.botSession,
    uploadBotId: row.uploadBotId,
    avatarVersion: row.avatarVersion,
    avatarUri: row.avatarUri,
    mascot: row.mascot,
    avatarColor: row.avatarColor,
    avatarText: row.avatarText,
    paused: row.paused,
    botAgent: row.botAgent,
    needsYou: row.needsYou,
    groupTitle: row.groupTitle,
    group: row.group,
    place: row.place,
    hostId: row.hostId,
    unread: row.unread,
    agentType: row.agentType,
    stateWord: nextStateWord,
    forked: row.forked,
    clearable: row.clearable,
    parentId: row.parentId,
    depth: row.depth,
    workerCount: row.workerCount,
    workers: row.workers,
    desktopName: row.desktopName,
    executionHost: row.executionHost,
    executionHostId: row.executionHostId,
    asking: row.asking,
    dot: row.dot,
    stale: row.stale,
    offline: offline,
    activityAt: row.activityAt
  };
}

@ObservedV2
export class FeedStore {
  @Trace feedBots: HomeRow[] = [];
  @Trace agentSnapshot: AgentFeedSnapshot = new AgentFeedSnapshot([]);

  get feedAgents(): HomeRow[] {
    return this.agentSnapshot.rows;
  }

  set feedAgents(rows: HomeRow[]) {
    this.agentSnapshot = new AgentFeedSnapshot(rows);
  }

  @Trace feedItems: FeedItemModel[] = [];
  @Trace feedLoading: boolean = false;
  @Trace feedNeedsYou: number = 0;
  @Trace feedFilterState: FeedFilterState = { filter: 'all', searchQuery: '' };
  @Trace botsNeedsYou: number = 0;
  @Trace agentsNeedsYou: number = 0;
  @Trace activeBotCount: number = 0;
  @Trace activeAgentCount: number = 0;

  accessRequestsByHost: Map<string, BotAccessRequestEntry[]> = new Map();
  private feedStripCache: Map<string, FeedCardActionStrip> = new Map();
  private showcaseStripCache: Map<string, FeedCardActionStrip> = new Map();
  private resolvedShowcaseFeedIds: Set<string> = new Set();
  private feedStripActivityCache: Map<string, string> = new Map();
  private feedMultiSelectCache: Map<string, boolean> = new Map();
  private feedHydrationRevision: number = 0;
  private feedRefreshInFlight: boolean = false;
  private feedHasLoadedOnce: boolean = false;

  private liveViewTask: LiveViewAgentPayload | null = null;
  private activeLiveViewAnchor: LiveViewAgentPayload | null = null;
  private liveViewTimeout: number = -1;
  private liveViewCoalesceTimer: number = -1;
  private lastLiveViewSignature: string = '';
  private liveViewHadActive: boolean = false;
  private readonly liveViewStartedAt: Map<string, number> = new Map();
  private readonly liveViewSessionWaiting: Map<string, boolean> = new Map();
  private readonly liveViewRecentCompleted: Map<string, RecentCompletedLiveViewEntry> = new Map();
  private lastSyncedAppBadge: number = -1;
  private formWidgetCoalesceTimer: number = -1;
  private lastFormWidgetSignature: string = '';

  private readonly pendingActivityTokens: Map<string, number> = new Map();
  private nextActivityToken: number = 0;

  private service: HostConnectionService | null = null;
  private kits: SystemKitsFacade | null = null;
  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly bridge: StoreBridge;
  private hooks: FeedActionHooks | null = null;

  constructor(settingsState: SettingsState, catalogStore: CatalogStore, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.bridge = bridge;
  }

  attachRuntime(
    service: HostConnectionService | null,
    kits: SystemKitsFacade | null,
    hooks: FeedActionHooks
  ): void {
    this.service = service;
    this.kits = kits;
    this.hooks = hooks;
  }

  isFeedRefreshInFlight(): boolean {
    return this.feedRefreshInFlight;
  }

  applySavedFilter(filter: FeedFilterPreference): void {
    this.feedFilterState = {
      filter: filter,
      searchQuery: ''
    };
  }

  applyDemoShowcaseStrips(strips: Map<string, FeedCardActionStrip>): void {
    if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return;
    }
    this.showcaseStripCache = new Map();
    strips.forEach((strip: FeedCardActionStrip, key: string) => {
      this.showcaseStripCache.set(key, strip);
      if (!this.resolvedShowcaseFeedIds.has(key)) {
        this.feedStripCache.set(key, strip);
      }
    });
    this.accessRequestsByHost = new Map();
  }

  clearDemoShowcaseState(): void {
    this.showcaseStripCache.clear();
    this.resolvedShowcaseFeedIds.clear();
    const dropKeys: string[] = [];
    this.feedStripCache.forEach((strip: FeedCardActionStrip, key: string) => {
      if (isDemoShowcaseHostId(strip.hostId)) {
        dropKeys.push(key);
      }
    });
    for (const k of dropKeys) {
      this.feedStripCache.delete(k);
      this.feedStripActivityCache.delete(k);
      this.feedMultiSelectCache.delete(k);
    }
  }

  dispose(): void {
    clearTimeout(this.liveViewTimeout);
    this.liveViewTimeout = -1;
    clearTimeout(this.liveViewCoalesceTimer);
    this.liveViewCoalesceTimer = -1;
    clearTimeout(this.formWidgetCoalesceTimer);
    this.formWidgetCoalesceTimer = -1;
    this.lastFormWidgetSignature = '';
    this.liveViewTask = null;
    this.activeLiveViewAnchor = null;
    this.lastLiveViewSignature = '';
    this.liveViewStartedAt.clear();
    this.liveViewSessionWaiting.clear();
    this.liveViewRecentCompleted.clear();
    if (this.liveViewHadActive) {
      this.liveViewHadActive = false;
      void this.kits?.liveView.stopAll();
    }
  }

  getAccessRequestCount(hostId: string): number {
    return (this.accessRequestsByHost.get(hostId) ?? []).length;
  }

  totalNeedsYouCount(): number {
    let accessCount = 0;
    this.accessRequestsByHost.forEach((reqs: BotAccessRequestEntry[]) => {
      accessCount += reqs.length;
    });
    return this.botsNeedsYou + this.agentsNeedsYou + accessCount;
  }

  setFeedFilter(filter: FeedFilterPreference): void {
    this.feedFilterState = {
      filter: filter,
      searchQuery: this.feedFilterState.searchQuery
    };
    void this.kits?.settings.patch({ feedFilter: filter });
    this.rebuildFeedItems();
    this.bridge.notify();
  }

  setFeedSearchQuery(query: string): void {
    this.feedFilterState = {
      filter: this.feedFilterState.filter,
      searchQuery: query
    };
    this.rebuildFeedItems();
    this.bridge.notify();
  }

  resetFeedFilters(): void {
    this.feedFilterState = {
      filter: 'all',
      searchQuery: this.feedFilterState.searchQuery
    };
    void this.kits?.settings.patch({ feedFilter: 'all' });
    this.rebuildFeedItems();
    this.bridge.notify();
  }

  activeFeedFilterCount(): number {
    return this.feedFilterState.filter !== 'all' ? 1 : 0;
  }

  hasActiveOrPendingWork(): boolean {
    if (this.feedNeedsYou > 0 || this.botsNeedsYou > 0 || this.agentsNeedsYou > 0) {
      return true;
    }
    for (let i = 0; i < this.feedBots.length; i++) {
      const st = this.feedBots[i].state;
      if (st === 'working' || st === 'monitoring') {
        return true;
      }
    }
    for (let i = 0; i < this.feedAgents.length; i++) {
      const st = this.feedAgents[i].state;
      if (st === 'working' || st === 'monitoring') {
        return true;
      }
    }
    return false;
  }

  rebuildFeedBots(): void {
    const merged: HomeRow[] = [];
    for (const host of this.catalogStore.hosts) {
      const hostConnected = this.catalogStore.connectedIds.includes(host.id);
      const rows = this.catalogStore.hostBotsByHost.get(host.id);
      if (rows && rows.length > 0) {
        let effectiveRows = rows;
        if (hostConnected && rows.some((row: HomeRow) => row.offline === true)) {
          effectiveRows = rows.map((row: HomeRow): HomeRow =>
            row.offline ? cloneHomeRowWithOffline(row, false) : row
          );
          this.catalogStore.hostBotsByHost.set(host.id, effectiveRows);
        }
        const visibleRows = this.catalogStore.filterHomeRowsForDemo(effectiveRows);
        for (const row of visibleRows) {
          merged.push(row);
        }
      }
    }
    const directInstallByHost = new Map<string, string>();
    for (const host of this.catalogStore.hosts) {
      const installId = this.catalogStore.directHostInstallationId(host.id);
      if (installId) {
        directInstallByHost.set(host.id, installId);
      }
    }
    const dedupCtx: BotDedupHostContext = {
      directInstallationIdByHost: directInstallByHost,
      relayedHostsByHost: this.catalogStore.relayedHostsByHost,
      connectedHostIds: new Set<string>(this.catalogStore.connectedIds)
    };
    const deduped = deduplicateBotRowsAcrossHosts(merged, dedupCtx);
    deduped.sort((a: HomeRow, b: HomeRow) => compareActivityRows(a, b, true));
    this.feedBots = deduped;
    this.recomputeBadgeCounts();
    this.rebuildFeedItems();
  }

  recomputeBadgeCounts(): void {
    let botsCount = 0;
    let runningBots = 0;
    let unreadCount = this.agentSnapshot.unread;
    for (const row of this.feedBots) {
      if (row.offline) {
        continue;
      }
      const needs = row.needsYou ?? 0;
      if (needs > 0) {
        botsCount += needs;
      } else if (needs === 0 && row.unread) {
        unreadCount++;
      }
      if (isWorkingActivityRow(row, true)) {
        runningBots++;
      }
    }
    this.botsNeedsYou = botsCount;
    this.agentsNeedsYou = this.agentSnapshot.needsYou;
    this.activeBotCount = runningBots;
    this.activeAgentCount = this.agentSnapshot.running;
    this.feedNeedsYou = this.totalNeedsYouCount();
    const totalBadge = Math.max(0, this.feedNeedsYou + unreadCount);
    if (totalBadge !== this.lastSyncedAppBadge) {
      this.lastSyncedAppBadge = totalBadge;
      try {
        void notificationManager.setBadgeNumber(totalBadge).catch(() => {});
      } catch {
        // Ignore badge sync errors on unsupported environments
      }
    }

    void this.syncLiveViewStatus();
    void this.syncFormWidgetStatus();
  }

  private resolveWidgetItemTone(row: HomeRow, isBot: boolean, category?: string): OrcaWidgetItemTone {
    if (category === 'needs-you' || isNeedsYouActivityRow(row)) {
      return 'attention';
    }
    if (isWorkingActivityRow(row, isBot)) {
      return 'running';
    }
    if (row.state === 'done' || row.state === 'completed') {
      return 'done';
    }
    return 'idle';
  }

  private collectWidgetFocusItems(): OrcaWidgetFocusItem[] {
    const maxItems = 4;
    const items: OrcaWidgetFocusItem[] = [];
    const seenKeys: Set<string> = new Set();

    const pushCandidate = (
      title: string,
      subtitle: string,
      tone: OrcaWidgetItemTone,
      badge: string,
      hostId: string,
      worktreeId: string,
      paneKey: string,
      targetTab: string,
      canCancel: boolean
    ): void => {
      const cleanTitle = title.trim();
      if (!cleanTitle) {
        return;
      }
      const dedupeKey = `${hostId}::${worktreeId}::${paneKey || cleanTitle}`;
      if (seenKeys.has(dedupeKey)) {
        return;
      }
      seenKeys.add(dedupeKey);
      items.push({
        title: cleanTitle,
        subtitle: subtitle.trim(),
        tone,
        badge: tone === 'running' ? t('application.feedAction.running') : badge.trim(),
        hostId,
        worktreeId,
        paneKey,
        targetTab,
        canCancel: tone === 'running' && canCancel && Boolean(hostId && worktreeId && paneKey)
      });
    };

    for (let i = 0; i < this.feedItems.length; i++) {
      const item = this.feedItems[i];
      if (item.offline) {
        continue;
      }
      const tone = this.resolveWidgetItemTone(item.row, item.sourceKind === 'bot', item.category);
      const subtitle = item.hostName && item.subtitle && !item.subtitle.includes(item.hostName)
        ? `${item.hostName} · ${item.subtitle}`
        : (item.subtitle || item.hostName || item.detail);
      const targetTab = item.sourceKind === 'agent' ? 'agents' : 'bots';
      const worktreeId = item.row.workspace || item.workspace || '';
      const paneKey = item.row.pane || item.pane || '';
      const canCancel = tone === 'running' && item.sourceKind === 'agent';
      pushCandidate(
        item.title,
        subtitle,
        tone,
        item.stateWord,
        item.hostId,
        worktreeId,
        paneKey,
        targetTab,
        canCancel
      );
    }

    if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      const hostNames = this.catalogStore.hostNameMap();
      const appendFromRows = (rows: HomeRow[], targetTab: string): void => {
        for (let i = 0; i < rows.length; i++) {
          const row = rows[i];
          if (row.offline || row.paused) {
            continue;
          }
          const tone = this.resolveWidgetItemTone(row, targetTab === 'bots');
          if (tone !== 'attention' && tone !== 'running') {
            continue;
          }
          const hostName = row.desktopName || hostNames.get(row.hostId ?? '') || '';
          const subtitle = hostName && row.detail && !row.detail.includes(hostName)
            ? `${hostName} · ${row.detail}`
            : (row.detail || hostName);
          const canCancel = tone === 'running' && targetTab === 'agents';
          pushCandidate(
            row.title || row.agentType || 'Agent',
            subtitle,
            tone,
            row.stateWord || '',
            row.hostId ?? '',
            row.workspace || '',
            row.pane || '',
            targetTab,
            canCancel
          );
        }
      };
      appendFromRows(this.feedAgents, 'agents');
      appendFromRows(this.feedBots, 'bots');
    }

    return items.sort((a: OrcaWidgetFocusItem, b: OrcaWidgetFocusItem) =>
      widgetPriority(a.tone) - widgetPriority(b.tone)).slice(0, maxItems);
  }

  private widgetWrite: Promise<void> = Promise.resolve();

  syncFormWidgetStatus(immediate: boolean = false): Promise<void> {
    // Read counts and rows together after synchronous rebuilds, serialize Form Kit updates.
    const write = this.widgetWrite.then(() => this.publishWidgetStatus(immediate));
    this.widgetWrite = write.catch(() => {});
    return this.widgetWrite;
  }

  private async publishWidgetStatus(immediate: boolean): Promise<void> {
    if (!this.kits) {
      return;
    }
    const hostCount = this.catalogStore.hosts.length;
    const onlineHostCount = this.catalogStore.connectedIds.length;
    const activeAgents = this.activeAgentCount + this.activeBotCount;
    const pendingApprovals = this.feedNeedsYou;
    const items = this.collectWidgetFocusItems();

    const itemSig = items
      .map((item: OrcaWidgetFocusItem) =>
        `${item.title}|${item.subtitle}|${item.tone}|${item.badge}|${item.hostId}|${item.worktreeId}|${item.paneKey}|${item.canCancel ? '1' : '0'}`
      )
      .join(';');
    const signature = [
      String(hostCount),
      String(onlineHostCount),
      String(activeAgents),
      String(pendingApprovals),
      this.settingsState.language,
      itemSig
    ].join('::');

    if (!immediate && signature === this.lastFormWidgetSignature) {
      return;
    }

    const urgent = immediate || pendingApprovals > 0 || this.lastFormWidgetSignature.length === 0;
    if (!urgent) {
      if (this.formWidgetCoalesceTimer === -1) {
        this.formWidgetCoalesceTimer = setTimeout(() => {
          this.formWidgetCoalesceTimer = -1;
          void this.syncFormWidgetStatus(true);
        }, LIVE_VIEW_COALESCE_MS);
      }
      return;
    }
    if (this.formWidgetCoalesceTimer !== -1) {
      clearTimeout(this.formWidgetCoalesceTimer);
      this.formWidgetCoalesceTimer = -1;
    }

    this.lastFormWidgetSignature = signature;
    await this.kits.syncWidgetSummary({
      hostCount,
      onlineHostCount,
      activeAgents,
      pendingApprovals,
      items
    });
  }

  beginUserLiveView(host: PairedHost, workspace: string, session: SessionTab): void {
    if (!this.settingsState.liveViewEnabled || this.settingsState.demoModeEnabled || !workspace || !session.paneKey) {
      return;
    }
    clearTimeout(this.liveViewTimeout);
    const key = this.liveViewTaskKey(host.id, workspace, session.paneKey);
    const startedAtMs = this.ensureStartedAt(key);
    const agentName = session.agent || 'Agent';
    const rawTitle = (session.title || '').trim();
    const title = rawTitle && rawTitle !== agentName ? rawTitle : t('settings.harmony.about.appName');
    this.liveViewTask = {
      hostId: host.id,
      hostName: host.name,
      worktreeId: workspace,
      paneKey: session.paneKey,
      agentName: agentName,
      agentType: session.agent || '',
      title: title,
      statusText: '',
      phase: 'running',
      startedAtMs: startedAtMs
    };
    this.liveViewTimeout = setTimeout(() => {
      this.liveViewTask = null;
      this.liveViewTimeout = -1;
      void this.syncLiveViewStatus();
    }, 8 * 60 * 60 * 1000);
    void this.syncLiveViewStatus();
    void this.syncFormWidgetStatus();
  }

  updateSessionInteractionState(hostId: string, workspace: string, paneKey: string, waiting: boolean): void {
    if (!hostId || !workspace || !paneKey) {
      return;
    }
    const key = this.liveViewTaskKey(hostId, workspace, paneKey);
    const prev = this.liveViewSessionWaiting.get(key) === true;
    if (prev === waiting) {
      return;
    }
    if (waiting) {
      this.liveViewSessionWaiting.set(key, true);
    } else {
      this.liveViewSessionWaiting.delete(key);
    }
    void this.syncLiveViewStatus();
    void this.syncFormWidgetStatus();
  }

  endUserLiveView(): void {
    clearTimeout(this.liveViewTimeout);
    this.liveViewTimeout = -1;
    clearTimeout(this.liveViewCoalesceTimer);
    this.liveViewCoalesceTimer = -1;
    this.liveViewTask = null;
    this.activeLiveViewAnchor = null;
    this.lastLiveViewSignature = '';
    this.liveViewStartedAt.clear();
    this.liveViewRecentCompleted.clear();
    if (this.liveViewHadActive) {
      this.liveViewHadActive = false;
      void this.kits?.liveView.stopAgentStatus();
    }
  }

  handleAgentTaskCompleted(hostId: string, workspace: string, pane: string): void {
    const key = this.liveViewTaskKey(hostId, workspace, pane);
    const completedRow = this.findLiveViewRow(hostId, workspace, pane);
    const task = this.liveViewTask;
    const anchor = this.activeLiveViewAnchor;
    const hostNames = this.catalogStore.hostNameMap();
    const agentName = completedRow?.botAgent || completedRow?.agentType || task?.agentName || 'Agent';
    const rawTitle = (completedRow?.title || task?.title || '').trim();
    const title = rawTitle && rawTitle !== agentName
      ? rawTitle
      : ((completedRow?.workspace || workspace || '').trim() || agentName);
    const dedupKey = `${hostId}:${pane || completedRow?.botId || workspace || title}`;
    if (completedRow || (task && task.hostId === hostId && task.worktreeId === workspace && task.paneKey === pane)) {
      this.liveViewRecentCompleted.set(dedupKey, {
        key: dedupKey,
        item: {
          title: title,
          agentName: agentName,
          hostName: completedRow?.desktopName || hostNames.get(hostId) || task?.hostName || '',
          phase: 'completed',
          isBot: Boolean(completedRow?.botId || task?.isBot)
        },
        completedAt: Date.now()
      });
    }

    this.liveViewSessionWaiting.delete(key);
    this.liveViewStartedAt.delete(key);
    if (task && task.hostId === hostId && task.worktreeId === workspace && task.paneKey === pane) {
      clearTimeout(this.liveViewTimeout);
      this.liveViewTimeout = -1;
      this.liveViewTask = null;
    }
    if (
      anchor &&
      anchor.hostId === hostId &&
      anchor.worktreeId === workspace &&
      anchor.paneKey === pane &&
      this.selectLiveViewCandidate() === null
    ) {
      void this.emitTerminalLiveView(anchor, 'completed');
      return;
    }
    void this.syncLiveViewStatus(true);
  }

  async syncLiveViewStatus(immediate: boolean = false): Promise<void> {
    if (!this.kits) {
      return;
    }
    if (this.settingsState.demoModeEnabled || !this.settingsState.liveViewEnabled) {
      this.endUserLiveView();
      return;
    }

    let terminalAnchor: LiveViewAgentPayload | null = null;
    let terminalPhase: 'completed' | 'error' = 'completed';

    const trackedTask = this.liveViewTask;
    if (trackedTask) {
      const trackedRow = this.findLiveViewRow(trackedTask.hostId, trackedTask.worktreeId, trackedTask.paneKey);
      if (trackedRow) {
        if (this.isErrorRowState(trackedRow.state)) {
          terminalAnchor = trackedTask;
          terminalPhase = 'error';
          clearTimeout(this.liveViewTimeout);
          this.liveViewTimeout = -1;
          this.liveViewTask = null;
        } else if (this.isCompletedRowState(trackedRow.state)) {
          terminalAnchor = trackedTask;
          terminalPhase = 'completed';
          clearTimeout(this.liveViewTimeout);
          this.liveViewTimeout = -1;
          this.liveViewTask = null;
        } else if (trackedRow.stale || trackedRow.offline) {
          clearTimeout(this.liveViewTimeout);
          this.liveViewTimeout = -1;
          this.liveViewTask = null;
        }
      }
    }

    const candidate = this.selectLiveViewCandidate();
    if (!candidate) {
      clearTimeout(this.liveViewCoalesceTimer);
      this.liveViewCoalesceTimer = -1;
      const anchor = terminalAnchor ?? this.activeLiveViewAnchor;
      if (anchor && this.liveViewHadActive) {
        if (terminalAnchor) {
          await this.emitTerminalLiveView(anchor, terminalPhase);
          return;
        }
        const anchorRow = this.findLiveViewRow(anchor.hostId, anchor.worktreeId, anchor.paneKey);
        if (anchorRow && this.isErrorRowState(anchorRow.state)) {
          await this.emitTerminalLiveView(anchor, 'error');
          return;
        }
        if (anchorRow && this.isCompletedRowState(anchorRow.state)) {
          await this.emitTerminalLiveView(anchor, 'completed');
          return;
        }
      }
      this.endUserLiveView();
      return;
    }

    const sessionSig = (candidate.sessions ?? [])
      .map((s: LiveViewSessionItem) => `${s.title}|${s.phase}|${s.agentName}|${s.hostName ?? ''}`)
      .join(';');
    const signature = [
      candidate.hostId,
      candidate.worktreeId,
      candidate.paneKey,
      candidate.phase,
      candidate.isBot ? 'bot' : 'agent',
      candidate.agentName,
      candidate.title,
      String(candidate.totalSessionCount ?? 1),
      sessionSig,
      this.settingsState.language,
      this.settingsState.notifySound ? '1' : '0'
    ].join(':');
    if (signature === this.lastLiveViewSignature) {
      return;
    }

    const urgent =
      immediate ||
      !this.liveViewHadActive ||
      candidate.phase === 'approval' ||
      candidate.phase === 'error';
    if (!urgent) {
      if (this.liveViewCoalesceTimer === -1) {
        this.liveViewCoalesceTimer = setTimeout(() => {
          this.liveViewCoalesceTimer = -1;
          void this.syncLiveViewStatus(true);
        }, LIVE_VIEW_COALESCE_MS);
      }
      return;
    }
    if (this.liveViewCoalesceTimer !== -1) {
      clearTimeout(this.liveViewCoalesceTimer);
      this.liveViewCoalesceTimer = -1;
    }

    this.lastLiveViewSignature = signature;
    this.liveViewHadActive = true;
    this.activeLiveViewAnchor = candidate;
    const result = await this.kits.liveView.upsertAgentStatus(candidate);
    if (!result.ok && this.lastLiveViewSignature === signature) {
      this.lastLiveViewSignature = '';
    }
  }

  private async emitTerminalLiveView(anchor: LiveViewAgentPayload, phase: 'completed' | 'error'): Promise<void> {
    const key = this.liveViewTaskKey(anchor.hostId, anchor.worktreeId, anchor.paneKey);
    this.liveViewStartedAt.delete(key);
    this.liveViewSessionWaiting.delete(key);
    this.activeLiveViewAnchor = null;
    this.lastLiveViewSignature = '';
    if (!this.liveViewHadActive || !this.kits) {
      return;
    }
    this.liveViewHadActive = false;
    await this.kits.liveView.upsertAgentStatus({
      liveViewId: anchor.liveViewId,
      hostId: anchor.hostId,
      hostName: anchor.hostName,
      worktreeId: anchor.worktreeId,
      paneKey: anchor.paneKey,
      agentName: anchor.agentName,
      agentType: anchor.agentType,
      botId: anchor.botId,
      botMascot: anchor.botMascot,
      isBot: anchor.isBot,
      title: anchor.title,
      statusText: phase === 'error' ? t('platform.liveView.detailFailed') : t('platform.liveView.detailDone'),
      phase: phase,
      sound: this.settingsState.notifySound
    });
  }

  private selectLiveViewCandidate(): LiveViewAgentPayload | null {
    interface LiveViewCandidateEntry {
      key: string;
      priority: number;
      activityAt: number;
      hostId: string;
      hostName: string;
      worktreeId: string;
      paneKey: string;
      agentName: string;
      agentType: string;
      botId?: string;
      botMascot?: string;
      isBot: boolean;
      title: string;
      phase: LiveViewPhase;
      startedAtMs: number;
    }

    const hostNames = this.catalogStore.hostNameMap();
    const collected: LiveViewCandidateEntry[] = [];
    const seenKeys: Set<string> = new Set();

    const addCandidate = (entry: LiveViewCandidateEntry): void => {
      if (seenKeys.has(entry.key)) {
        return;
      }
      seenKeys.add(entry.key);
      collected.push(entry);
    };

    const tracked = this.liveViewTask;
    if (tracked) {
      const row = this.findLiveViewRow(tracked.hostId, tracked.worktreeId, tracked.paneKey);
      const key = this.liveViewTaskKey(tracked.hostId, tracked.worktreeId, tracked.paneKey);
      const waiting = (row !== undefined && this.isWaitingRow(row)) ||
        this.liveViewSessionWaiting.get(key) === true;
      const phase: LiveViewPhase = waiting ? 'approval' : 'running';
      const agentName = row?.agentType || tracked.agentName;
      const rawTitle = (row?.title || tracked.title || '').trim();
      const title = rawTitle && rawTitle !== agentName
        ? rawTitle
        : ((row?.workspace || tracked.worktreeId || '').trim() || t('settings.harmony.about.appName'));
      addCandidate({
        key: `${tracked.hostId}:${tracked.paneKey || tracked.worktreeId}`,
        priority: waiting ? 0 : 1,
        activityAt: Date.now(),
        hostId: tracked.hostId,
        hostName: tracked.hostName,
        worktreeId: tracked.worktreeId,
        paneKey: tracked.paneKey,
        agentName: agentName,
        agentType: row?.agentType || tracked.agentType || '',
        botId: row?.botId ?? tracked.botId,
        botMascot: row?.mascot ?? tracked.botMascot,
        isBot: tracked.isBot === true,
        title: title,
        phase: phase,
        startedAtMs: tracked.startedAtMs ?? this.ensureStartedAt(key)
      });
    }

    const collectRows = (rows: HomeRow[], isBot: boolean): void => {
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        if (row.stale || row.offline || (isBot && row.paused)) {
          continue;
        }
        const waiting = this.isWaitingRow(row);
        const running = !waiting && this.isRunningRow(row);
        const errored = !waiting && !running && this.isErrorRowState(row.state);
        const unreadDone = !waiting && !running && !errored && row.unread === true;
        if (!waiting && !running && !errored && !unreadDone) {
          continue;
        }
        const priority = waiting ? 0 : (running ? 1 : (errored ? 2 : 3));
        const phase: LiveViewPhase = waiting
          ? 'approval'
          : (running ? 'running' : (errored ? 'error' : 'completed'));
        const hostId = row.hostId || '';
        const worktreeId = row.workspace || '';
        const paneKey = row.pane || row.botId || '';
        const dedupKey = `${hostId}:${paneKey || worktreeId || row.title}`;
        const liveKey = this.liveViewTaskKey(hostId, worktreeId, paneKey);
        const hostName = row.desktopName || hostNames.get(hostId) || '';
        const agentName = isBot
          ? (row.botAgent || row.agentType || row.title || 'Bot')
          : (row.agentType || 'Agent');
        const rawTitle = (row.title || '').trim();
        const title = rawTitle && rawTitle !== agentName
          ? rawTitle
          : ((row.workspace || '').trim() || t('settings.harmony.about.appName'));
        addCandidate({
          key: dedupKey,
          priority: priority,
          activityAt: row.activityAt ?? 0,
          hostId: hostId,
          hostName: hostName,
          worktreeId: worktreeId,
          paneKey: paneKey,
          agentName: agentName,
          agentType: row.agentType || row.botAgent || '',
          botId: row.botId,
          botMascot: row.mascot,
          isBot: isBot,
          title: title,
          phase: phase,
          startedAtMs: this.ensureStartedAt(liveKey)
        });
      }
    };

    const now = Date.now();
    const expiredRecentKeys: string[] = [];
    this.liveViewRecentCompleted.forEach((entry: RecentCompletedLiveViewEntry, k: string) => {
      if (now - entry.completedAt > LIVE_VIEW_RECENT_DONE_TTL_MS) {
        expiredRecentKeys.push(k);
      }
    });
    for (const k of expiredRecentKeys) {
      this.liveViewRecentCompleted.delete(k);
    }

    collectRows(this.feedBots, true);
    collectRows(this.feedAgents, false);

    const hasActiveWork = collected.some((item: LiveViewCandidateEntry) =>
      item.phase === 'approval' || item.phase === 'running'
    );
    if (!hasActiveWork || collected.length === 0) {
      return null;
    }

    this.liveViewRecentCompleted.forEach((recent: RecentCompletedLiveViewEntry) => {
      if (seenKeys.has(recent.key)) {
        return;
      }
      seenKeys.add(recent.key);
      collected.push({
        key: recent.key,
        priority: 3,
        activityAt: recent.completedAt,
        hostId: '',
        hostName: recent.item.hostName ?? '',
        worktreeId: '',
        paneKey: '',
        agentName: recent.item.agentName,
        agentType: recent.item.agentName,
        isBot: recent.item.isBot === true,
        title: recent.item.title,
        phase: 'completed',
        startedAtMs: recent.completedAt
      });
    });

    collected.sort((a: LiveViewCandidateEntry, b: LiveViewCandidateEntry) => {
      if (a.priority !== b.priority) {
        return a.priority - b.priority;
      }
      return b.activityAt - a.activityAt;
    });

    const primary = collected[0];
    const sessions: LiveViewSessionItem[] = collected.slice(0, 4).map((entry: LiveViewCandidateEntry): LiveViewSessionItem => ({
      title: entry.title,
      agentName: entry.agentName,
      hostName: entry.hostName,
      phase: entry.phase,
      isBot: entry.isBot
    }));

    return {
      hostId: primary.hostId,
      hostName: primary.hostName,
      worktreeId: primary.worktreeId,
      paneKey: primary.paneKey,
      agentName: primary.agentName,
      agentType: primary.agentType,
      botId: primary.botId,
      botMascot: primary.botMascot,
      isBot: primary.isBot,
      title: primary.title,
      statusText: primary.phase === 'approval'
        ? t('platform.state.liveViewWaiting')
        : t('platform.state.liveViewInProgress'),
      phase: primary.phase,
      startedAtMs: primary.startedAtMs,
      sound: this.settingsState.notifySound,
      sessions: sessions,
      totalSessionCount: collected.length
    };
  }

  private findLiveViewRow(hostId: string, worktreeId: string, paneKey: string): HomeRow | undefined {
    const agentMatch = this.feedAgents.find((candidate: HomeRow) =>
      candidate.hostId === hostId && candidate.workspace === worktreeId && candidate.pane === paneKey
    );
    if (agentMatch) {
      return agentMatch;
    }
    return this.feedBots.find((candidate: HomeRow) =>
      candidate.hostId === hostId &&
      ((paneKey && (candidate.pane === paneKey || candidate.botId === paneKey)) ||
        (worktreeId && candidate.workspace === worktreeId))
    );
  }

  private isWaitingRow(row: HomeRow): boolean {
    const key = this.liveViewTaskKey(row.hostId || '', row.workspace || '', row.pane || row.botId || '');
    return (row.needsYou ?? 0) > 0 ||
      row.state === 'waiting' ||
      row.state === 'blocked' ||
      row.state === 'permission' ||
      this.liveViewSessionWaiting.get(key) === true;
  }

  private isRunningRow(row: HomeRow): boolean {
    return row.state === 'working' ||
      row.state === 'monitoring' ||
      row.dot === 'working' ||
      row.dot === 'monitoring';
  }

  private isErrorRowState(state?: string): boolean {
    return state === 'failed' || state === 'error';
  }

  private isCompletedRowState(state?: string): boolean {
    return state === 'completed' || state === 'done';
  }

  private ensureStartedAt(key: string): number {
    const existing = this.liveViewStartedAt.get(key);
    if (existing !== undefined) {
      return existing;
    }
    const now = Date.now();
    this.liveViewStartedAt.set(key, now);
    return now;
  }

  private liveViewTaskKey(hostId: string, worktreeId: string, paneKey: string): string {
    return `${hostId}:${worktreeId}:${paneKey}`;
  }

  private readonly feedResolutionGuard: BotItemResolutionGuard = new BotItemResolutionGuard();

  private feedItemGuardFingerprint(item: FeedItemModel): string {
    return `${item.activityAt}|${item.needsYou}|${item.detail}`;
  }

  rebuildFeedItems(): void {
    const demoEffective = isDemoModeEffective(this.settingsState.demoModeEnabled);
    const demoFilterOn = !this.catalogStore.isShowcaseFilterBypassed() &&
      isDemoFilterActive(this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter);
    const rawItems = buildFeedItems(
      this.feedAgents,
      this.feedBots,
      (demoFilterOn || demoEffective) ? new Map() : this.accessRequestsByHost,
      this.catalogStore.hostNameMap(),
      this.feedStripCache,
      this.feedMultiSelectCache,
      this.feedFilterState,
      this.settingsState.language
    );
    const items = rawItems.filter((entry: FeedItemModel) =>
      !this.feedResolutionGuard.isStalePending(entry.id, this.feedItemGuardFingerprint(entry))
    );
    let filtered = demoFilterOn
      ? items.filter((item: FeedItemModel) =>
          feedItemMatchesDemoFilter(item, this.settingsState.demoModeEnabled, this.settingsState.demoSessionFilter)
        )
      : items;
    if (this.catalogStore.isDemoShowcaseActive() && filtered.length === 0) {
      filtered = items;
    }
    if (demoEffective) {
      for (const item of filtered) {
        const rawHostName = item.hostName;
        const maskedHostName = maskDemoHostName(
          item.hostId,
          rawHostName,
          this.catalogStore.hosts,
          this.settingsState.demoModeEnabled
        );
        item.hostName = maskedHostName;
        if (item.title) {
          item.title = this.catalogStore.maskText(item.title);
        }
        if (item.detail) {
          item.detail = this.catalogStore.maskText(item.detail);
        }
        if (item.subtitle) {
          const sub = rawHostName && maskedHostName && rawHostName !== maskedHostName
            ? item.subtitle.split(rawHostName).join(maskedHostName)
            : item.subtitle;
          item.subtitle = this.catalogStore.maskText(sub);
        }
        if (item.actionStrip && item.actionStrip.promptText) {
          item.actionStrip.promptText = this.catalogStore.maskText(item.actionStrip.promptText);
        }
        if (item.actionStrip && item.actionStrip.contextText) {
          item.actionStrip.contextText = this.catalogStore.maskText(item.actionStrip.contextText);
        }
      }
    }
    if (this.feedItems.length === 0 && filtered.length === 0) {
      void this.syncFormWidgetStatus();
      return;
    }
    this.feedItems = filtered;
    void this.syncFormWidgetStatus();
  }

  refreshActiveFeed(): void {
    const rawAgents = activeFeedRows(this.catalogStore.allFeedCatalogs(), this.catalogStore.pendingAgentActivity);
    this.feedAgents = this.catalogStore.filterHomeRowsForDemo(rawAgents);
    this.recomputeBadgeCounts();
    this.rebuildFeedItems();
  }

  clearFeedStripCachesForLocale(): void {
    this.feedStripCache.clear();
    this.feedStripActivityCache.clear();
  }

  private readonly pendingQuickActionRequestIds: Map<string, string> = new Map();

  invalidateBotFeedStrips(hostId: string, botIds?: string[]): void {
    if (!hostId) {
      return;
    }
    const filterBots = botIds && botIds.length > 0;
    const keysToDelete: string[] = [];
    this.feedStripCache.forEach((strip: FeedCardActionStrip, key: string) => {
      if (strip.hostId === hostId && strip.kind === 'bot-item-options') {
        if (!filterBots || (strip.botId && botIds!.includes(strip.botId))) {
          keysToDelete.push(key);
        }
      }
    });
    for (let i = 0; i < this.feedItems.length; i++) {
      const item = this.feedItems[i];
      if (item.sourceKind === 'bot' && item.hostId === hostId) {
        if (!filterBots || (item.botId && botIds!.includes(item.botId))) {
          if (!keysToDelete.includes(item.id)) {
            keysToDelete.push(item.id);
          }
        }
      }
    }
    for (let i = 0; i < keysToDelete.length; i++) {
      const key = keysToDelete[i];
      this.feedStripCache.delete(key);
      this.feedStripActivityCache.delete(key);
      this.feedMultiSelectCache.delete(key);
    }
  }

  reprojectForLocale(): void {
    this.clearFeedStripCachesForLocale();
    this.refreshActiveFeed();
    this.rebuildFeedBots();
    this.catalogStore.refreshAgentCatalog();
    this.catalogStore.refreshWorkspacesTab();
    if (this.catalogStore.activeTab === 1) {
      this.catalogStore.catalog = this.catalogStore.botsCatalog();
    }
    void this.syncLiveViewStatus();
    if (this.catalogStore.activeTab === 0 && this.catalogStore.connectedIds.length > 0 && !this.feedRefreshInFlight) {
      void this.refreshFeed(false, true);
    }
  }

  async refreshFeed(refreshHosts: boolean = false, silent: boolean = false): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      this.showcaseStripCache.forEach((strip: FeedCardActionStrip, key: string) => {
        if (!this.resolvedShowcaseFeedIds.has(key) && !this.feedStripCache.has(key)) {
          this.feedStripCache.set(key, strip);
        }
      });
      this.accessRequestsByHost = new Map();
      this.feedLoading = false;
      this.refreshActiveFeed();
      this.rebuildFeedBots();
      this.bridge.notify();
      return;
    }
    if (!this.service) {
      return;
    }
    const rev = ++this.feedHydrationRevision;
    this.feedRefreshInFlight = true;
    if (!silent && !this.feedHasLoadedOnce && this.feedItems.length === 0) {
      this.feedLoading = true;
    }
    this.refreshActiveFeed();
    this.bridge.notify();

    try {
      if (refreshHosts && this.catalogStore.connectedIds.length > 0) {
        const targets = this.catalogStore.connectedIds.slice();
        await Promise.allSettled(
          targets.map(async (hostId: string): Promise<void> => {
            if (!this.service) {
              return;
            }
            await Promise.allSettled([
              this.service.refresh(hostId),
              this.loadFeedBots(hostId, true)
            ]);
          })
        );
        if (rev !== this.feedHydrationRevision) {
          return;
        }
        this.refreshActiveFeed();
      }
      const accessMap = await loadAllHostAccessRequests(
        this.catalogStore.connectedIds,
        (hostId: string) => {
          try {
            return this.service ? this.service.client(hostId) : null;
          } catch {
            return null;
          }
        }
      );
      if (rev !== this.feedHydrationRevision) {
        return;
      }
      this.accessRequestsByHost = accessMap;
      this.recomputeBadgeCounts();
      this.rebuildFeedItems();
      this.bridge.notify();

      const toHydrate = this.feedItems.filter((item: FeedItemModel) => {
        if (item.category !== 'needs-you' || item.sourceKind === 'bot-access') {
          return false;
        }
        const fingerprint = `${item.activityAt}|${item.needsYou}|${item.detail}`;
        const cachedFingerprint = this.feedStripActivityCache.get(item.id);
        return cachedFingerprint !== fingerprint || !this.feedStripCache.has(item.id);
      });

      if (toHydrate.length > 0) {
        await Promise.all(
          toHydrate.map(async (item: FeedItemModel): Promise<void> => {
            if (!this.service || !item.hostId || !this.catalogStore.connectedIds.includes(item.hostId)) {
              return;
            }
            try {
              const execHost = item.row.executionHostId ||
                this.catalogStore.resolveExecutionHostForWorkspace(item.hostId, item.workspace);
              const client = this.service.scopedClient(item.hostId, execHost);
              const workspaces = this.catalogStore.mergedWorkspacesForHost(item.hostId);
              const hydrated = item.sourceKind === 'bot'
                ? await hydrateBotFeedActionStrip(client, item, this.settingsState.language)
                : await hydrateAgentFeedActionStrip(client, item, workspaces);
              if (rev !== this.feedHydrationRevision) {
                return;
              }
              if (hydrated.strip) {
                this.feedStripCache.set(item.id, hydrated.strip);
                this.feedStripActivityCache.set(item.id, `${item.activityAt}|${item.needsYou}|${item.detail}`);
                this.feedMultiSelectCache.set(item.id, hydrated.multiSelect);
              } else {
                this.feedStripCache.delete(item.id);
                this.feedStripActivityCache.delete(item.id);
                this.feedMultiSelectCache.delete(item.id);
              }
            } catch {
              // Keep fallback strip on hydration error
            }
          })
        );
        if (rev === this.feedHydrationRevision) {
          this.rebuildFeedItems();
        }
      }
    } finally {
      if (rev === this.feedHydrationRevision) {
        this.feedRefreshInFlight = false;
        this.feedHasLoadedOnce = true;
        if (this.feedLoading) {
          this.feedLoading = false;
        }
        this.bridge.notify();
      }
    }
  }

  toggleFeedQuestionOption(item: FeedItemModel, optionId: string): void {
    const strip = item.actionStrip;
    if (!strip) {
      return;
    }
    const nextStrip = toggleQuestionOptionInStrip(strip, optionId);
    this.feedStripCache.set(item.id, nextStrip);
    this.rebuildFeedItems();
    this.bridge.notify();
  }

  async executeFeedQuickAction(
    item: FeedItemModel,
    option: FeedQuickActionOption,
    customText?: string
  ): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(item.hostId)) {
      if (option.id === 'open-chat' && this.hooks) {
        return await this.hooks.openFeedItem(item);
      }
      if (option.id === 'mark-read') {
        this.feedStripCache.delete(item.id);
        if (item.sourceKind === 'bot' && item.botId) {
          return await this.markBotRead(item.hostId, item.botId, item.pane);
        }
        return await this.markAgentRead(item.hostId, item.row.key ?? item.pane, false);
      }
      this.kits?.haptics.notify('success');
      this.resolvedShowcaseFeedIds.add(item.id);
      this.feedStripCache.delete(item.id);
      this.feedStripActivityCache.delete(item.id);
      this.feedMultiSelectCache.delete(item.id);
      this.optimisticallyResolveFeedItem(item);
      this.bridge.notifyImmediate('home');
      return true;
    }
    if (!this.service || !item.hostId || !item.actionStrip) {
      return false;
    }
    const currentStrip = item.actionStrip;
    if (currentStrip.busy || this.feedStripCache.get(item.id)?.busy) {
      return false;
    }
    const requestKey = `${item.id}|${currentStrip.kind}|${currentStrip.askEventId || currentStrip.itemId}|${option.id}|${(customText ?? '').trim()}`;
    let stableRequestId = this.pendingQuickActionRequestIds.get(requestKey);
    if (!stableRequestId) {
      stableRequestId = util.generateRandomUUID();
      this.pendingQuickActionRequestIds.set(requestKey, stableRequestId);
    }
    this.feedStripCache.set(item.id, setStripBusy(currentStrip, true, ''));
    this.rebuildFeedItems();
    this.bridge.notify();

    const targetHostId = item.hostId;
    const targetBotId = item.sourceKind === 'bot' ? item.botId : '';
    const triggerStaleRefresh = (): void => {
      this.feedStripCache.delete(item.id);
      this.feedStripActivityCache.delete(item.id);
      this.feedMultiSelectCache.delete(item.id);
      this.pendingQuickActionRequestIds.delete(requestKey);
      this.rebuildFeedItems();
      if (this.service) {
        void Promise.allSettled([
          this.service.refresh(targetHostId),
          this.loadFeedBots(targetHostId, true)
        ]).then(() => this.refreshFeed(false, true));
      }
      if (targetBotId && this.hooks) {
        this.hooks.refreshActiveBotDetailIfMatching(targetHostId, targetBotId);
      }
    };

    try {
      const execHost = item.row.executionHostId ||
        this.catalogStore.resolveExecutionHostForWorkspace(item.hostId, item.workspace);
      const client = this.service.scopedClient(item.hostId, execHost);
      const outcome = await executeFeedQuickActionOnClient(
        client,
        item,
        option,
        customText,
        this.settingsState.language,
        stableRequestId,
        this.service.capabilities.get(item.hostId) ?? []
      );
      if (!outcome.ok) {
        const msg = outcome.errorMessage || t('platform.state.actionFailed');
        if (outcome.staleItem) {
          triggerStaleRefresh();
        } else {
          this.feedStripCache.set(item.id, setStripBusy(currentStrip, false, msg));
          this.rebuildFeedItems();
        }
        this.bridge.setBanner(msg, true);
        return false;
      }

      this.pendingQuickActionRequestIds.delete(requestKey);
      if (outcome.openSession && this.hooks) {
        this.feedStripCache.set(item.id, setStripBusy(currentStrip, false, ''));
        return await this.hooks.openFeedItem(item);
      }
      if (outcome.openHost && this.hooks) {
        this.feedStripCache.set(item.id, setStripBusy(currentStrip, false, ''));
        const host = this.catalogStore.hosts.find((h: PairedHost) => h.id === item.hostId);
        if (host) {
          await this.hooks.openHost(host);
          this.catalogStore.selectedWorkspace = item.workspace;
          this.catalogStore.selectedExecutionHost = item.row.executionHostId ||
            this.catalogStore.resolveExecutionHostForWorkspace(host.id, item.workspace);
          this.bridge.openRoute({ kind: 'host', hostId: host.id });
          return true;
        }
        return false;
      }
      if (outcome.markReadAgent) {
        this.feedStripCache.delete(item.id);
        if (item.sourceKind === 'bot' && item.botId && item.hostId) {
          return await this.markBotRead(item.hostId, item.botId, item.pane);
        }
        return await this.markAgentRead(item.hostId, item.row.key ?? item.pane, false);
      }
      if (outcome.togglePauseBot && this.hooks) {
        this.feedStripCache.delete(item.id);
        return await this.hooks.toggleBotActive(item.hostId, item.botId, false);
      }

      this.kits?.haptics.notify('success');
      this.feedStripCache.delete(item.id);
      this.feedStripActivityCache.delete(item.id);
      this.feedMultiSelectCache.delete(item.id);
      this.optimisticallyResolveFeedItem(item);
      this.bridge.notifyImmediate('home');
      void Promise.allSettled([
        this.service.refresh(targetHostId),
        this.loadFeedBots(targetHostId, true)
      ]).then(() => this.refreshFeed(false, true));
      if (targetBotId && this.hooks) {
        this.hooks.refreshActiveBotDetailIfMatching(targetHostId, targetBotId);
      }
      return true;
    } catch (error) {
      const msg = (error as Error).message || t('platform.state.actionFailed');
      if (error instanceof RpcRefusal) {
        triggerStaleRefresh();
      } else {
        this.feedStripCache.set(item.id, setStripBusy(currentStrip, false, msg));
        this.rebuildFeedItems();
      }
      this.bridge.setBanner(msg, true);
      return false;
    }
  }

  async replyFeedCustomText(item: FeedItemModel, text: string): Promise<boolean> {
    const trimmed = text.trim();
    if (!trimmed) {
      return false;
    }
    const strip = item.actionStrip;
    if (!strip) {
      return false;
    }
    const syntheticOpt: FeedQuickActionOption = {
      id: strip.kind === 'agent-approval'
        ? (strip.options[0]?.id ?? 'allow')
        : 'custom-reply',
      label: trimmed,
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    };
    return await this.executeFeedQuickAction(item, syntheticOpt, trimmed);
  }

  private optimisticallyResolveFeedItem(item: FeedItemModel): void {
    this.feedResolutionGuard.recordResolved(item.id, this.feedItemGuardFingerprint(item));
    this.feedItems = this.feedItems.filter((entry: FeedItemModel) => entry.id !== item.id);
    if (item.sourceKind === 'bot' && item.botId && item.hostId) {
      const hostBots = this.catalogStore.hostBotsByHost.get(item.hostId);
      if (hostBots) {
        const updated = hostBots.map((row: HomeRow): HomeRow => {
          if (row.botId !== item.botId) {
            return row;
          }
          const nextNeeds = Math.max(0, (row.needsYou ?? 0) - 1);
          return {
            key: row.key,
            botId: row.botId,
            hostId: row.hostId,
            desktopName: row.desktopName,
            executionHost: row.executionHost,
            executionHostId: row.executionHostId,
            title: row.title,
            detail: row.detail,
            workspace: row.workspace,
            pane: row.pane,
            age: row.age,
            state: nextNeeds > 0 ? row.state : 'working',
            dot: nextNeeds > 0 ? row.dot : 'working',
            botSession: row.botSession,
            uploadBotId: row.uploadBotId,
            avatarVersion: row.avatarVersion,
            avatarUri: row.avatarUri,
            mascot: row.mascot,
            avatarColor: row.avatarColor,
            avatarText: row.avatarText,
            paused: row.paused,
            botAgent: row.botAgent,
            agentType: row.agentType,
            needsYou: nextNeeds,
            unread: false,
            asking: false,
            offline: row.offline,
            stale: row.stale,
            activityAt: Date.now()
          };
        });
        this.catalogStore.hostBotsByHost.set(item.hostId, updated);
        this.rebuildFeedBots();
      }
    } else if (item.sourceKind === 'agent') {
      const targetKey = item.row.key || item.pane;
      this.feedAgents = this.feedAgents.map((row: HomeRow): HomeRow => {
        if ((row.key || row.pane) !== targetKey || row.hostId !== item.hostId) {
          return row;
        }
        return {
          key: row.key,
          botId: row.botId,
          hostId: row.hostId,
          desktopName: row.desktopName,
          executionHost: row.executionHost,
          executionHostId: row.executionHostId,
          title: row.title,
          detail: row.detail,
          workspace: row.workspace,
          pane: row.pane,
          age: row.age,
          state: 'working',
          dot: 'working',
          botSession: row.botSession,
          uploadBotId: row.uploadBotId,
          avatarVersion: row.avatarVersion,
          avatarUri: row.avatarUri,
          mascot: row.mascot,
          avatarColor: row.avatarColor,
          avatarText: row.avatarText,
          paused: row.paused,
          botAgent: row.botAgent,
          agentType: row.agentType,
          needsYou: 0,
          unread: false,
          asking: false,
          offline: row.offline,
          stale: row.stale,
          activityAt: Date.now()
        };
      });
    } else if (item.sourceKind === 'bot-access' && item.hostId) {
      const targetReqId = item.accessRequest?.requestId ?? item.actionStrip?.accessRequestId ?? '';
      const existing = this.accessRequestsByHost.get(item.hostId) ?? [];
      this.accessRequestsByHost.set(
        item.hostId,
        existing.filter((req: BotAccessRequestEntry) => req.requestId !== targetReqId)
      );
    }
    this.recomputeBadgeCounts();
  }

  async loadFeedBots(hostId: string, force: boolean = false): Promise<void> {
    if (!this.service || (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId))) {
      return;
    }
    const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return;
    }
    try {
      const workspaces = (this.catalogStore.hostCatalogs.get(hostId) ?? [])
        .filter((w: Workspace) => !w.raw['isArchived'])
        .map((w: Workspace) => w.raw);
      const client = this.service.client(hostId);
      const isOnline = this.catalogStore.connectedIds.includes(hostId) || client.isAuthenticated();
      const rows = await loadHostBots(client, workspaces, {
        id: host.id,
        name: host.name,
        offline: !isOnline
      }, force);
      if (!this.catalogStore.hosts.some((item: PairedHost) => item.id === hostId)) {
        return;
      }
      const readyRelayedServers: RelayedServerInfo[] = isOnline
        ? this.service.relayServers.getReadyRelayedHosts(hostId)
        : [];
      const relayedWorkspaces = this.catalogStore.relayedWorkspacesByHost.get(hostId) ?? [];
      for (let i = 0; i < readyRelayedServers.length; i++) {
        const server = readyRelayedServers[i];
        try {
          const serverWorkspaces = relayedWorkspaces
            .filter((w: Workspace) =>
              !w.raw['isArchived'] && this.catalogStore.workspaceExecutionHost(w) === server.hostId
            )
            .map((w: Workspace) => w.raw);
          const serverClient = this.service.clientForExecutionHost(hostId, server.hostId);
          const serverBots = await loadHostBots(serverClient, serverWorkspaces, {
            id: host.id,
            name: server.label,
            offline: false
          }, force);
          for (let j = 0; j < serverBots.length; j++) {
            const botRow = serverBots[j];
            botRow.executionHost = server.label;
            botRow.executionHostId = server.hostId;
            applyCachedBotPictures(serverClient, [botRow]);
            rows.push(botRow);
          }
        } catch {
          // Relayed server may not support bots or may be temporarily unreachable.
        }
      }
      if (!this.catalogStore.hosts.some((item: PairedHost) => item.id === hostId)) {
        return;
      }
      const previousRows = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
      const previousAvatarByKey: Map<string, string> = new Map();
      for (const prev of previousRows) {
        if (prev.uploadBotId && prev.avatarVersion && prev.avatarUri) {
          previousAvatarByKey.set(
            `${prev.executionHostId ?? ''}:${prev.uploadBotId}:${prev.avatarVersion}`,
            prev.avatarUri
          );
        }
      }
      const rowOnline = this.catalogStore.connectedIds.includes(hostId) || client.isAuthenticated();
      for (const row of rows) {
        row.hostId = hostId;
        row.desktopName = host.name;
        if (rowOnline) {
          row.offline = false;
          if (isStaleOfflineStateWord(row.stateWord)) {
            row.stateWord = '';
          }
        }
        if (!row.avatarUri && row.uploadBotId && row.avatarVersion) {
          const prevUri = previousAvatarByKey.get(
            `${row.executionHostId ?? ''}:${row.uploadBotId}:${row.avatarVersion}`
          );
          if (prevUri) {
            row.avatarUri = prevUri;
          }
        }
      }
      const localBotRows = rows.filter((row: HomeRow) => !row.executionHostId);
      applyCachedBotPictures(client, localBotRows);
      let mascotCount = 0;
      let uploadCount = 0;
      let resolvedUriCount = 0;
      for (const row of rows) {
        if (row.mascot) {
          mascotCount++;
        }
        if (row.uploadBotId) {
          uploadCount++;
        }
        if (row.avatarUri) {
          resolvedUriCount++;
        }
      }
      appLog.info(
        'OrcaAvatar',
        `loadFeedBots host=${hostId} total=${rows.length} mascots=${mascotCount} uploads=${uploadCount} resolvedUris=${resolvedUriCount}`
      );
      this.catalogStore.hostBotsByHost.set(hostId, rows);
      this.rebuildFeedBots();
      this.catalogStore.refreshWorkspacesTab();
      this.catalogStore.scheduleCatalogCacheSave(this.feedAgents);
      this.hooks?.scheduleLiveSync();
      this.hooks?.loadHostBotGroups?.(hostId);
      if (this.catalogStore.activeTab === 1) {
        this.catalogStore.catalog = this.catalogStore.botsCatalog();
      } else if (this.catalogStore.activeTab === 0 && !this.feedRefreshInFlight) {
        void this.refreshFeed(false, true);
      }
      if (this.catalogStore.currentHost?.id === hostId) {
        this.catalogStore.updateComputerCards();
        this.bridge.notify('all');
      } else {
        this.bridge.notify('home');
      }
      const onAvatarResolved = (execHost: string, botId: string, version: string, uri: string): void => {
        const currentRows = this.catalogStore.hostBotsByHost.get(hostId);
        let updatedAny = false;
        if (currentRows) {
          const nextRows: HomeRow[] = [];
          for (const currentRow of currentRows) {
            if (
              (currentRow.executionHostId ?? '') === execHost &&
              currentRow.uploadBotId === botId &&
              currentRow.avatarVersion === version &&
              currentRow.avatarUri !== uri
            ) {
              nextRows.push(cloneHomeRowWithAvatarUri(currentRow, uri));
              updatedAny = true;
            } else {
              nextRows.push(currentRow);
            }
          }
          if (updatedAny) {
            this.catalogStore.hostBotsByHost.set(hostId, nextRows);
          }
        }
        this.hooks?.syncActiveBotAvatar(hostId, botId, version, uri);
        if (updatedAny || rows === currentRows) {
          this.rebuildFeedBots();
          if (this.catalogStore.activeTab === 1) {
            this.catalogStore.catalog = this.catalogStore.botsCatalog();
          }
          if (this.catalogStore.currentHost?.id === hostId) {
            this.catalogStore.updateComputerCards();
          }
          this.bridge.notify(this.catalogStore.currentHost?.id === hostId ? 'all' : 'home');
        }
      };
      void loadBotPictures(client, localBotRows, (botId: string, version: string, uri: string) => {
        onAvatarResolved('', botId, version, uri);
      });
      for (let i = 0; i < readyRelayedServers.length; i++) {
        const server = readyRelayedServers[i];
        const serverRows = rows.filter((row: HomeRow) => row.executionHostId === server.hostId);
        if (serverRows.length > 0 && this.service) {
          const serverClient = this.service.clientForExecutionHost(hostId, server.hostId);
          void loadBotPictures(serverClient, serverRows, (botId: string, version: string, uri: string) => {
            onAvatarResolved(server.hostId, botId, version, uri);
          });
        }
      }
    } catch (err) {
      appLog.warn('OrcaAvatar', `loadFeedBots failed host=${hostId} err=${(err as Error).message}`);
    }
  }

  private resolveAgentActivityTarget(hostId: string, key: string): AgentActivityHostBatch {
    const findInRows = (rows: HomeRow[]): HomeRow | null => {
      for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        if (row.key === key) {
          return row;
        }
        if (row.workers && row.workers.length > 0) {
          const nested = findInRows(row.workers);
          if (nested) {
            return nested;
          }
        }
      }
      return null;
    };
    const match = findInRows(this.feedAgents) ?? findInRows(this.catalogStore.agentCatalog(hostId));
    if (match && match.pane) {
      return {
        hostId,
        executionHost: match.executionHostId ?? '',
        panes: [match.pane]
      };
    }
    return {
      hostId,
      executionHost: '',
      panes: [this.paneKeyFromRowKey(hostId, key)]
    };
  }

  private paneKeyFromRowKey(hostId: string, key: string): string {
    const prefix = hostId + ':';
    return key.startsWith(prefix) ? key.slice(prefix.length) : key;
  }

  async markAgentRead(hostId: string, key: string, unread: boolean): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      if (!hostId || !key) {
        return false;
      }
      this.catalogStore.setPendingAgentActivity([key], { unread: unread });
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.notifyImmediate('home');
      return true;
    }
    if (!this.service || !hostId || !key) {
      return false;
    }
    const token = ++this.nextActivityToken;
    this.pendingActivityTokens.set(key, token);
    const target = this.resolveAgentActivityTarget(hostId, key);
    this.catalogStore.setPendingAgentActivity([key], { unread: unread });
    this.refreshActiveFeed();
    this.catalogStore.refreshAgentCatalog();
    this.bridge.notifyImmediate('home');
    try {
      await sendAgentActivity(
        toRpcClientPort(this.service.clientForExecutionHost(hostId, target.executionHost)),
        target.panes,
        { unread: unread }
      );
      await this.service.refresh(hostId);
      this.finishActivity([key], token);
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.notify('home');
      return true;
    } catch (error) {
      void this.service.refresh(hostId);
      this.finishActivity([key], token);
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async markBotRead(hostId: string, botId: string, paneKey: string = ''): Promise<boolean> {
    if (!hostId || !botId) {
      return false;
    }
    const hostBots = this.catalogStore.hostBotsByHost.get(hostId);
    if (hostBots) {
      const updated = hostBots.map((row: HomeRow): HomeRow => {
        if (row.botId !== botId) {
          return row;
        }
        return {
          key: row.key,
          botId: row.botId,
          hostId: row.hostId,
          desktopName: row.desktopName,
          executionHost: row.executionHost,
          executionHostId: row.executionHostId,
          title: row.title,
          detail: row.detail,
          workspace: row.workspace,
          pane: row.pane,
          age: row.age,
          state: row.state,
          dot: row.dot,
          botSession: row.botSession,
          uploadBotId: row.uploadBotId,
          avatarVersion: row.avatarVersion,
          avatarUri: row.avatarUri,
          mascot: row.mascot,
          avatarColor: row.avatarColor,
          avatarText: row.avatarText,
          paused: row.paused,
          botAgent: row.botAgent,
          agentType: row.agentType,
          needsYou: row.needsYou,
          unread: false,
          asking: row.asking,
          offline: row.offline,
          stale: row.stale,
          activityAt: row.activityAt
        };
      });
      this.catalogStore.hostBotsByHost.set(hostId, updated);
      this.rebuildFeedBots();
    } else {
      this.rebuildFeedItems();
      this.recomputeBadgeCounts();
    }
    this.bridge.notifyImmediate('home');

    if (this.service && paneKey && !(isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId))) {
      const matchedBot = (this.catalogStore.hostBotsByHost.get(hostId) ?? []).find((row: HomeRow) => row.botId === botId);
      try {
        await sendAgentActivity(
          toRpcClientPort(this.service.clientForExecutionHost(hostId, matchedBot?.executionHostId)),
          [paneKey],
          { unread: false }
        );
      } catch {
        // Best-effort remote ack; optimistic clear remains in effect until next sync
      }
    }
    return true;
  }

  async clearFinishedAgent(hostId: string, key: string): Promise<boolean> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      if (!hostId || !key) {
        return false;
      }
      this.catalogStore.setPendingAgentActivity([key], { cleared: true });
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.notify();
      return true;
    }
    if (!this.service || !hostId || !key) {
      return false;
    }
    const token = ++this.nextActivityToken;
    this.pendingActivityTokens.set(key, token);
    const target = this.resolveAgentActivityTarget(hostId, key);
    this.catalogStore.setPendingAgentActivity([key], { cleared: true });
    this.refreshActiveFeed();
    this.catalogStore.refreshAgentCatalog();
    this.bridge.notify();
    try {
      await sendAgentActivity(
        toRpcClientPort(this.service.clientForExecutionHost(hostId, target.executionHost)),
        target.panes,
        { cleared: true }
      );
      await this.service.refresh(hostId);
      this.finishActivity([key], token);
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.notify();
      return true;
    } catch (error) {
      void this.service.refresh(hostId);
      this.finishActivity([key], token);
      this.refreshActiveFeed();
      this.catalogStore.refreshAgentCatalog();
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  private finishActivity(keys: string[], token: number): void {
    const finished: string[] = [];
    for (const key of keys) {
      if (this.pendingActivityTokens.get(key) === token) {
        this.pendingActivityTokens.delete(key);
        finished.push(key);
      }
    }
    this.catalogStore.setPendingAgentActivity(finished, null);
  }

  markAllAgentsRead(): Promise<boolean> {
    return this.updateAgentBatch(false);
  }

  clearAllFinishedAgents(): Promise<boolean> {
    return this.updateAgentBatch(true);
  }

  private async updateAgentBatch(clear: boolean): Promise<boolean> {
    const demo = isDemoModeEffective(this.settingsState.demoModeEnabled);
    const service = this.service;
    if (!demo && !service) {
      return false;
    }
    const batch = new AgentActivityBatch();
    batch.collect(this.catalogStore.agentCatalog(this.catalogStore.catalogHost), clear, demo);
    if (!demo && batch.byHost.size === 0) {
      return true;
    }
    const token = ++this.nextActivityToken;
    if (!demo) {
      for (const key of batch.keys) {
        this.pendingActivityTokens.set(key, token);
      }
    }
    this.catalogStore.setPendingAgentActivity(batch.keys, clear ? { cleared: true } : { unread: false });
    this.refreshActiveFeed();
    this.catalogStore.refreshAgentCatalog();
    this.bridge.notify();
    if (demo || !service) {
      return true;
    }
    const writes: Promise<boolean>[] = [];
    batch.byTarget.forEach((entry: AgentActivityHostBatch) => {
      writes.push(this.sendHostActivity(service, entry.hostId, entry.executionHost, entry.panes, clear));
    });
    const results = await Promise.all(writes);
    this.finishActivity(batch.keys, token);
    this.refreshActiveFeed();
    this.catalogStore.refreshAgentCatalog();
    this.bridge.notify();
    return results.every((ok: boolean) => ok);
  }

  private async sendHostActivity(
    service: HostConnectionService,
    hostId: string,
    executionHost: string,
    panes: string[],
    clear: boolean
  ): Promise<boolean> {
    try {
      const port = toRpcClientPort(service.clientForExecutionHost(hostId, executionHost));
      if (clear) {
        await sendAgentActivity(port, panes, { cleared: true });
      } else {
        await sendAgentActivity(port, panes, { unread: false });
      }
      await service.refresh(hostId);
      return true;
    } catch (error) {
      void service.refresh(hostId).catch(() => {});
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }
}

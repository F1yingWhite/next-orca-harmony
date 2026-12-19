import {
  BotAutomationEntry,
  BotItemRespondExtra,
  BotSettingsData,
  BotSettingsPatch,
  CreateBotInput,
  createHostBot,
  deleteHostBot,
  filterOpenBotChats,
  filterOpenBotItems,
  loadBotAutomationsList,
  loadBotDetailSnapshot,
  loadBotWorkspaceTarget,
  respondToBotItem,
  setBotAutomationEnabled,
  triggerBotAutomationNow,
  updateHostBot
} from '../application/home-catalog';
import { BotItemResolutionGuard } from '../application/bot-item-resolution-guard';
import { HostConnectionService } from '../application/host-connection-service';
import { t } from '../i18n/harmony-i18n';
import { BotChatEntry, BotItemEntry, HomeRow } from '../mobile/orca-mobile';
import { PairedHost } from '../persistence/host-store';
import { SystemKitsFacade } from '../platform/contracts';
import { RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { CatalogStore } from './CatalogStore';
import { isDemoModeEffective, isDemoShowcaseHostId } from './demo-mode-mask';
import { getDemoShowcaseBotDetail } from './demo-showcase-data';
import { FeedStore } from './FeedStore';
import { SettingsState, StoreBridge } from './SettingsState';

@ObservedV2
export class BotDetailStore {
  @Trace activeBotHostId: string = '';
  @Trace activeBotExecutionHost: string = '';
  @Trace activeBotId: string = '';
  @Trace activeBotRow: HomeRow | null = null;
  @Trace botDetailLoading: boolean = false;
  @Trace botDetailError: string = '';
  @Trace botDetailItems: BotItemEntry[] = [];
  @Trace botDetailChats: BotChatEntry[] = [];
  @Trace botDetailAutomations: BotAutomationEntry[] = [];
  @Trace botDetailAutomationsLoading: boolean = false;
  @Trace botDetailSettings: BotSettingsData | null = null;
  @Trace botDetailItemsSupported: boolean = true;
  @Trace botDetailChatsSupported: boolean = true;
  @Trace botActionBusy: boolean = false;
  @Trace itemsRefreshSeq: number = 0;

  onChatsLoaded: (hostId: string) => void = () => {};

  private botDetailRevision: number = 0;
  private botAutomationsRevision: number = 0;
  readonly itemResolutionGuard: BotItemResolutionGuard = new BotItemResolutionGuard();
  private service: HostConnectionService | null = null;
  private kits: SystemKitsFacade | null = null;
  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly feedStore: FeedStore;
  private readonly bridge: StoreBridge;

  constructor(settingsState: SettingsState, catalogStore: CatalogStore, feedStore: FeedStore, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.feedStore = feedStore;
    this.bridge = bridge;
  }

  attachRuntime(service: HostConnectionService | null, kits: SystemKitsFacade | null): void {
    this.service = service;
    this.kits = kits;
  }

  clearActiveBotState(): void {
    this.botDetailRevision++;
    this.botAutomationsRevision++;
    this.activeBotHostId = '';
    this.activeBotExecutionHost = '';
    this.activeBotId = '';
    this.activeBotRow = null;
    this.botDetailItems = [];
    this.botDetailChats = [];
    this.botDetailAutomations = [];
    this.botDetailSettings = null;
    this.botDetailError = '';
    this.botDetailLoading = false;
    this.botDetailAutomationsLoading = false;
  }

  private resolveBotExecutionHost(hostId: string, botId?: string): string {
    if (botId) {
      const bots = this.catalogStore.hostBotsByHost.get(hostId) ?? this.feedStore.feedBots;
      const match = bots.find((row: HomeRow) => row.botId === botId && (row.hostId === hostId || !row.hostId))
        ?? bots.find((row: HomeRow) => row.botId === botId);
      if (match?.executionHostId) {
        return match.executionHostId;
      }
    }
    if (this.activeBotHostId === hostId && (!botId || this.activeBotId === botId)) {
      return this.activeBotExecutionHost;
    }
    return '';
  }

  private botClient(hostId: string, botId?: string): DirectTransport {
    return this.service!.scopedClient(hostId, this.resolveBotExecutionHost(hostId, botId));
  }

  async openBotDetail(hostId: string, botId: string): Promise<void> {
    this.activeBotHostId = hostId;
    this.activeBotId = botId;
    const bots = this.catalogStore.hostBotsByHost.get(hostId) ?? this.feedStore.feedBots;
    this.activeBotRow = bots.find((row: HomeRow) => row.botId === botId && row.hostId === hostId)
      ?? bots.find((row: HomeRow) => row.botId === botId)
      ?? null;
    this.activeBotExecutionHost = this.activeBotRow?.executionHostId ?? '';
    this.botDetailError = '';
    this.bridge.notify();
    await this.loadBotDetail(hostId, botId);
  }

  async loadBotDetail(hostId: string, botId: string, silent: boolean = false): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const bundle = getDemoShowcaseBotDetail(hostId, botId, this.settingsState.language);
      this.activeBotHostId = hostId;
      this.activeBotId = botId;
      this.botDetailItems = bundle.items;
      this.botDetailChats = bundle.chats;
      this.botDetailAutomations = bundle.automations;
      this.botDetailSettings = bundle.settings;
      this.botDetailItemsSupported = true;
      this.botDetailChatsSupported = true;
      this.botDetailError = '';
      this.botDetailLoading = false;
      this.botDetailAutomationsLoading = false;
      this.itemsRefreshSeq++;
      this.bridge.notify();
      return;
    }
    if (!this.service || !hostId || !botId) {
      return;
    }
    const revision = ++this.botDetailRevision;
    this.activeBotHostId = hostId;
    this.activeBotId = botId;
    if (!silent) {
      this.botDetailLoading = true;
      this.botDetailError = '';
      this.bridge.notify();
    }
    try {
      const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
      if (host && !this.catalogStore.connectedIds.includes(hostId)) {
        if (silent) {
          return;
        }
        await this.service.openHost(host);
      }
      const bots = this.catalogStore.hostBotsByHost.get(hostId) ?? this.feedStore.feedBots;
      const latestBotRow = bots.find((row: HomeRow) => row.botId === botId && row.hostId === hostId)
        ?? bots.find((row: HomeRow) => row.botId === botId)
        ?? this.activeBotRow;
      this.activeBotExecutionHost = latestBotRow?.executionHostId ?? this.activeBotExecutionHost;
      const snapshot = await loadBotDetailSnapshot(
        this.botClient(hostId, botId),
        hostId,
        botId,
        latestBotRow
      );
      if (revision !== this.botDetailRevision) {
        return;
      }
      if (latestBotRow) {
        this.activeBotRow = latestBotRow;
      }
      this.botDetailItems = this.filterGuardedBotItems(hostId, botId, snapshot.items);
      this.botDetailChats = snapshot.chats;
      this.botDetailSettings = snapshot.settings;
      this.onChatsLoaded(hostId);
      this.botDetailItemsSupported = snapshot.itemsSupported;
      this.botDetailChatsSupported = snapshot.chatsSupported;
      this.botDetailError = '';
      this.itemsRefreshSeq++;
      void this.loadBotAutomations(hostId, botId, silent);
    } catch (error) {
      if (revision === this.botDetailRevision && (!silent || this.botDetailItems.length === 0)) {
        this.botDetailError = (error as Error).message;
      }
    } finally {
      if (revision === this.botDetailRevision) {
        if (!silent) {
          this.botDetailLoading = false;
        }
        this.bridge.notify();
      }
    }
  }

  updateChatTitle(hostId: string, chatId: string, title: string): void {
    if (!hostId || !chatId || !title || this.activeBotHostId !== hostId) {
      return;
    }
    let changed = false;
    const next = this.botDetailChats.map((entry: BotChatEntry): BotChatEntry => {
      if (entry.id !== chatId || entry.title === title) {
        return entry;
      }
      changed = true;
      return {
        id: entry.id,
        title: title,
        lastActivityAt: entry.lastActivityAt,
        age: entry.age,
        lastAsked: entry.lastAsked,
        lastSaid: entry.lastSaid,
        home: entry.home,
        closed: entry.closed
      };
    });
    if (changed) {
      this.botDetailChats = next;
    }
  }

  refreshActiveBotDetailIfMatching(hostId: string, botIds?: string[]): void {
    if (!hostId || this.activeBotHostId !== hostId || !this.activeBotId) {
      return;
    }
    if (botIds && botIds.length > 0 && !botIds.includes(this.activeBotId)) {
      return;
    }
    void this.loadBotDetail(this.activeBotHostId, this.activeBotId, true);
  }

  refreshActiveBotAutomationsIfMatching(hostId: string, botIds?: string[]): void {
    if (!hostId || this.activeBotHostId !== hostId || !this.activeBotId) {
      return;
    }
    if (botIds && botIds.length > 0 && !botIds.includes(this.activeBotId)) {
      return;
    }
    void this.loadBotAutomations(this.activeBotHostId, this.activeBotId, true);
  }

  reprojectOnLocaleChange(): void {
    if (this.activeBotHostId && this.activeBotId && this.catalogStore.connectedIds.includes(this.activeBotHostId)) {
      void this.loadBotDetail(this.activeBotHostId, this.activeBotId);
    } else if (this.botDetailItems.length > 0 || this.botDetailChats.length > 0 || this.botDetailAutomations.length > 0) {
      this.botDetailItems = this.botDetailItems.slice();
      this.botDetailChats = this.botDetailChats.slice();
      this.botDetailAutomations = this.botDetailAutomations.slice();
    }
  }

  activeBotChats(): BotChatEntry[] {
    return filterOpenBotChats(this.botDetailChats);
  }

  activeBotItems(): BotItemEntry[] {
    return filterOpenBotItems(this.botDetailItems);
  }

  activeBotItemsCount(): number {
    return this.activeBotItems().length;
  }

  needsYouBotItemsCount(): number {
    let count = 0;
    for (const item of this.activeBotItems()) {
      if (item.needsYou || item.status === 'needs_you') {
        count++;
      }
    }
    return count;
  }

  async loadBotAutomations(hostId: string, botId: string, silent: boolean = false): Promise<BotAutomationEntry[]> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const bundle = getDemoShowcaseBotDetail(hostId, botId, this.settingsState.language);
      this.botDetailAutomations = bundle.automations;
      this.botDetailAutomationsLoading = false;
      return bundle.automations;
    }
    if (!this.service || !hostId || !botId) {
      return [];
    }
    const revision = ++this.botAutomationsRevision;
    if (!silent) {
      this.botDetailAutomationsLoading = true;
      this.bridge.notify();
    }
    try {
      const bots = this.catalogStore.hostBotsByHost.get(hostId) ?? this.feedStore.feedBots;
      const botRow = bots.find((b: HomeRow) => b.botId === botId && (b.hostId === hostId || !b.hostId))
        ?? bots.find((b: HomeRow) => b.botId === botId);
      const rows = await loadBotAutomationsList(
        this.botClient(hostId, botId),
        botId,
        botRow?.workspace
      );
      if (revision === this.botAutomationsRevision) {
        this.botDetailAutomations = rows;
      }
      return rows;
    } catch {
      return this.botDetailAutomations;
    } finally {
      if (revision === this.botAutomationsRevision) {
        this.botDetailAutomationsLoading = false;
        this.bridge.notify();
      }
    }
  }

  async toggleBotAutomation(
    hostId: string,
    botId: string,
    automationId: string,
    enabled: boolean
  ): Promise<boolean> {
    if (!this.service || !hostId || !automationId) {
      return false;
    }
    try {
      await setBotAutomationEnabled(this.botClient(hostId, botId), automationId, enabled);
      this.kits?.haptics.notify('success');
      await this.loadBotAutomations(hostId, botId);
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async runBotAutomationNow(hostId: string, automationId: string): Promise<boolean> {
    if (!this.service || !hostId || !automationId) {
      return false;
    }
    try {
      await triggerBotAutomationNow(this.botClient(hostId), automationId);
      this.kits?.haptics.notify('success');
      this.bridge.emitToast(t('platform.state.automationQueued'));
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async openBotFiles(hostId: string, botId: string): Promise<boolean> {
    const resolvedHostId = hostId || this.activeBotHostId || this.catalogStore.currentHost?.id || '';
    const host = this.catalogStore.hosts.find((h: PairedHost) => h.id === resolvedHostId) ?? this.catalogStore.currentHost;
    if (host) {
      this.catalogStore.currentHost = host;
      this.catalogStore.workspaces = this.catalogStore.hostCatalogs.get(host.id) ?? this.catalogStore.workspaces;
    }
    const bots = resolvedHostId
      ? (this.catalogStore.hostBotsByHost.get(resolvedHostId) ?? this.feedStore.feedBots)
      : this.feedStore.feedBots;
    const botRow = bots.find((b: HomeRow) => b.botId === botId && (b.hostId === resolvedHostId || !b.hostId))
      ?? bots.find((b: HomeRow) => b.botId === botId)
      ?? (this.activeBotRow?.botId === botId ? this.activeBotRow : null);
    let workspaceKey = botRow?.workspace && !botRow.workspace.startsWith('bot:') ? botRow.workspace : '';
    if (!workspaceKey && this.service && resolvedHostId && botId) {
      try {
        if (host && !this.catalogStore.connectedIds.includes(host.id)) {
          await this.service.openHost(host);
        }
        const target = await loadBotWorkspaceTarget(this.botClient(resolvedHostId, botId), botId);
        if (target && target.workspaceKey) {
          workspaceKey = target.workspaceKey;
          if (botRow) {
            botRow.workspace = workspaceKey;
          }
        }
      } catch {
        // Fall through to unavailable guard below
      }
    }
    if (!workspaceKey) {
      this.bridge.setBanner(t('platform.state.botFolderUnavailable'), true);
      return false;
    }
    if (resolvedHostId) {
      this.activeBotHostId = resolvedHostId;
    }
    if (botId) {
      this.activeBotId = botId;
    }
    if (botRow) {
      this.activeBotRow = botRow;
    }
    this.catalogStore.selectedWorkspace = workspaceKey;
    this.catalogStore.selectedExecutionHost = botRow?.executionHostId ?? this.activeBotExecutionHost;
    this.bridge.openRoute({
      kind: 'files',
      hostId: resolvedHostId,
      workspaceId: workspaceKey,
      workspaceName: botRow?.title || '',
      workspacePath: ''
    });
    return true;
  }

  private botItemGuardKey(hostId: string, botId: string, itemUid: string): string {
    return `${hostId}:${botId}:${itemUid}`;
  }

  private botItemFingerprint(updatedAt: number, othersLastEventId: string): string {
    return `${updatedAt}|${othersLastEventId}`;
  }

  private cloneResolvedBotItem(item: BotItemEntry): BotItemEntry {
    return {
      uid: item.uid,
      number: item.number,
      title: item.title,
      description: item.description,
      status: item.status === 'needs_you' ? 'in_progress' : item.status,
      updatedAt: item.updatedAt,
      createdAt: item.createdAt,
      age: item.age,
      needsYou: false,
      chatId: item.chatId,
      chatTitle: item.chatTitle,
      chatKind: item.chatKind,
      assigneeName: item.assigneeName,
      othersLastEventId: item.othersLastEventId,
      wait: item.wait,
      snoozedUntil: item.snoozedUntil,
      doneMeans: item.doneMeans,
      closeNote: item.closeNote,
      question: undefined
    };
  }

  private filterGuardedBotItems(hostId: string, botId: string, items: BotItemEntry[]): BotItemEntry[] {
    return items.map((entry: BotItemEntry): BotItemEntry => {
      if (!entry.needsYou && entry.status !== 'needs_you') {
        return entry;
      }
      const key = this.botItemGuardKey(hostId, botId, entry.uid);
      const fp = this.botItemFingerprint(entry.updatedAt, entry.othersLastEventId);
      if (!this.itemResolutionGuard.isStalePending(key, fp)) {
        return entry;
      }
      return this.cloneResolvedBotItem(entry);
    });
  }

  optimisticallyMarkItemAnswered(
    hostId: string,
    botId: string,
    itemUid: string,
    updatedAt: number,
    othersLastEventId: string
  ): void {
    if (!hostId || !itemUid) {
      return;
    }
    this.itemResolutionGuard.recordResolved(
      this.botItemGuardKey(hostId, botId, itemUid),
      this.botItemFingerprint(updatedAt, othersLastEventId)
    );
    let updated = false;
    const next = this.botDetailItems.map((entry: BotItemEntry): BotItemEntry => {
      if (entry.uid !== itemUid) {
        return entry;
      }
      updated = true;
      return this.cloneResolvedBotItem(entry);
    });
    if (updated) {
      this.botDetailItems = next;
      this.bridge.notify();
    }
  }

  async respondBotItem(
    hostId: string,
    botId: string,
    itemId: string,
    action: string,
    reply?: string,
    extra?: BotItemRespondExtra
  ): Promise<boolean> {
    if (!this.service || !hostId || !itemId || this.botActionBusy) {
      return false;
    }
    this.botActionBusy = true;
    this.bridge.notify();
    try {
      const targetItem = this.botDetailItems.find((entry: BotItemEntry) => entry.uid === itemId);
      await respondToBotItem(this.botClient(hostId, botId), itemId, action, reply, extra);
      if (targetItem) {
        this.optimisticallyMarkItemAnswered(
          hostId,
          botId,
          itemId,
          targetItem.updatedAt,
          targetItem.othersLastEventId
        );
      }
      this.kits?.haptics.notify('success');
      this.feedStore.invalidateBotFeedStrips(hostId, botId ? [botId] : undefined);
      await this.loadBotDetail(hostId, botId, true);
      await this.feedStore.loadFeedBots(hostId, true);
      this.feedStore.recomputeBadgeCounts();
      void this.feedStore.refreshFeed(false, true);
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      if (error instanceof RpcRefusal && (error.code === 'item_changed' || error.code === 'item_closed')) {
        this.feedStore.invalidateBotFeedStrips(hostId, botId ? [botId] : undefined);
        void this.loadBotDetail(hostId, botId, true);
        void this.feedStore.loadFeedBots(hostId, true).then(() => this.feedStore.refreshFeed(false, true));
      }
      return false;
    } finally {
      this.botActionBusy = false;
      this.bridge.notify();
    }
  }

  async createBot(hostId: string, input: CreateBotInput): Promise<HomeRow | null> {
    if (!this.service || !hostId || !input.name.trim() || this.botActionBusy) {
      return null;
    }
    this.botActionBusy = true;
    this.bridge.notify();
    try {
      const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
      if (host && !this.catalogStore.connectedIds.includes(hostId)) {
        await this.service.openHost(host);
      }
      const createdId = await createHostBot(this.service.client(hostId), input);
      await this.feedStore.loadFeedBots(hostId, true);
      this.kits?.haptics.notify('success');
      const bots = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
      return bots.find((row: HomeRow) => row.botId === createdId) ?? null;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return null;
    } finally {
      this.botActionBusy = false;
      this.bridge.notify();
    }
  }

  async updateBotSettings(
    hostId: string,
    botId: string,
    patch: BotSettingsPatch
  ): Promise<boolean> {
    if (!this.service || !hostId || !botId || this.botActionBusy) {
      return false;
    }
    this.botActionBusy = true;
    this.bridge.notify();
    try {
      const resolvedPatch: BotSettingsPatch = {
        name: patch.name,
        agent: patch.agent,
        paused: patch.paused,
        mascot: patch.mascot,
        avatarColor: patch.avatarColor,
        notificationsEnabled: patch.notificationsEnabled,
        notifyNeedsPermission: patch.notifyNeedsPermission,
        notifyTaskComplete: patch.notifyTaskComplete,
        notifyCouldNotFinish: patch.notifyCouldNotFinish,
        currentNotifications: patch.currentNotifications ?? (
          this.botDetailSettings && this.botDetailSettings.botId === botId
            ? {
                needsPermission: this.botDetailSettings.notifyNeedsPermission,
                taskComplete: this.botDetailSettings.notifyTaskComplete,
                couldNotFinish: this.botDetailSettings.notifyCouldNotFinish
              }
            : {
                needsPermission: true,
                taskComplete: true,
                couldNotFinish: true
              }
        ),
        permissionMode: patch.permissionMode,
        model: patch.model,
        clearLaunch: patch.clearLaunch
      };
      await updateHostBot(this.botClient(hostId, botId), botId, resolvedPatch);
      this.kits?.haptics.notify('success');
      await this.feedStore.loadFeedBots(hostId, true);
      if (this.activeBotHostId === hostId && this.activeBotId === botId) {
        await this.loadBotDetail(hostId, botId);
      }
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    } finally {
      this.botActionBusy = false;
      this.bridge.notify();
    }
  }

  async toggleBotActive(hostId: string, botId: string, active: boolean): Promise<boolean> {
    return await this.updateBotSettings(hostId, botId, { paused: !active });
  }

  async deleteBot(hostId: string, botId: string): Promise<boolean> {
    if (!this.service || !hostId || !botId || this.botActionBusy) {
      return false;
    }
    this.botActionBusy = true;
    this.bridge.notify();
    try {
      await deleteHostBot(this.botClient(hostId, botId), botId);
      const current = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
      this.catalogStore.hostBotsByHost.set(hostId, current.filter((row: HomeRow) => row.botId !== botId));
      this.feedStore.rebuildFeedBots();
      if (this.catalogStore.activeTab === 1) {
        this.catalogStore.catalog = this.catalogStore.botsCatalog();
      }
      if (this.activeBotHostId === hostId && this.activeBotId === botId) {
        this.clearActiveBotState();
      }
      this.kits?.haptics.notify('success');
      this.bridge.notify();
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    } finally {
      this.botActionBusy = false;
      this.bridge.notify();
    }
  }
}

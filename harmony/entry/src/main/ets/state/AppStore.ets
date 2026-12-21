import { AgentHostCounts } from '../application/feed-activity';
import { WorkspaceCardItem, WorkspaceHostGroup } from '../application/workspace-projection';
import { common } from '@kit.AbilityKit';
import { loadSessions, SessionTab, Workspace } from '../application/agent-catalog-service';
import { FeedItemModel } from '../application/feed-action-service';
import {
  BotAutomationEntry,
  BotDetailSnapshot,
  BotItemRespondExtra,
  BotSettingsData,
  BotSettingsPatch,
  cloneHomeRowWithAvatarUri,
  CreateBotInput
} from '../application/home-catalog';
import { BotChangeNotice } from '../application/host-client-events-sync';
import { HostConnectionService } from '../application/host-connection-service';
import { SendOutcome, SessionCommandService } from '../application/session-command-service';
import {
  AgentSessionCreateOutcome,
  RepoHooksSummary,
  WorkspaceCreateOutcome
} from '../application/workspace-create-service';
import { t } from '../i18n/harmony-i18n';
import {
  ApprovalCard,
  ApprovalChoice,
  BotAccessRequestEntry,
  BotChatEntry,
  BotItemEntry,
  ChatAgent,
  ComputerSection,
  FeedCatalog,
  HarmonyVisualReadResult,
  HarmonyVisualReadyResult,
  HomeRow,
  PendingAgentActivity,
  QuestionAnswer,
  QuestionCard,
  RepoCatalogOption,
  RepoOption,
  TaskHydrationSettings,
  TaskItemEntry,
  TaskSectionGroup
} from '../mobile/orca-mobile';
import { cancelChatTurn, ChatRow, readChat } from '../application/chat-transcript';
import { AppRouteCommand, legacyRouteNameForCommand } from '../navigation/Routes';
import { NotificationSubjectMeta } from '../notifications/notification-avatar-composer';
import { NotificationRoute, notificationRoutes } from '../notifications/notification-route';
import { CatalogCacheStore } from '../persistence/catalog-cache-store';
import { DraftStore } from '../persistence/draft-store';
import { PairedHost } from '../persistence/host-store';
import {
  AgentGroupByPreference,
  AgentSessionCreateRequest,
  AgentsFilterPreference,
  BotsFilterPreference,
  DeepLinkTarget,
  FeedFilterPreference,
  FeedFilterState,
  FeedQuickActionOption,
  LiveViewSupportIssue,
  PickedAttachment,
  SetupDecisionMode,
  SystemKitsFacade,
  TaskDetailModel,
  TasksFilterState,
  TasksProvider,
  TerminalCustomKey,
  UiLanguagePreference,
  WorkspaceCreateRequest,
  WorkspacesFilterState,
  WorkspacesGroupBy
} from '../platform/contracts';
import { appLog } from '../platform/diagnostic-log-service';
import { PairingOffer } from '../security/pairing-codec';
import { CalmConnectionStateTracker, needsConnectionUpdate } from '../transport/calm-connection-state';
import { ConnectionState } from '../transport/direct-transport';
import { appLifecycleBus } from '../transport/network-monitor';
import { ConnectionPath, ConnectionPreference } from '../transport/transport-types';
import { BotDetailStore } from './BotDetailStore';
import { BotGroupStore } from './BotGroupStore';
import {
  BotComputerGroup,
  CatalogProjectionHooks,
  CatalogStore,
  connectionStateLabel,
  HostSummary
} from './CatalogStore';
import { isDemoModeEffective, isDemoShowcaseHostId } from './demo-mode-mask';
import { buildDemoShowcaseDataset } from './demo-showcase-data';
import { FeedActionHooks, FeedStore } from './FeedStore';
import {
  ForkChatOutcome,
  MobileStructuredChatPromptSuggestion,
  MobileStructuredChatQueuePause,
  QueuedChatMessageItem,
  RewindCheckpointAvailability,
  SessionContextUsage,
  SessionFindResult,
  SessionOptionItem,
  SessionOptionsState,
  SessionStore,
  SessionTargetSelection,
  StructuredMutationOutcome
} from './SessionStore';
import { SettingsState, StoreBridge, StoreNotifyScope } from './SettingsState';
import { TasksFilterPatch, TasksStore } from './TasksStore';
import { UsageStore } from './UsageStore';

export { CreateBotInput, BotSettingsData, BotSettingsPatch, BotDetailSnapshot };
export { BotItemEntry, BotChatEntry, BotAccessRequestEntry };
export { FeedItemModel };
export {
  WorkspaceHostGroup,
  WorkspaceCardItem,
  WorkspaceCreateOutcome,
  AgentSessionCreateOutcome,
  RepoHooksSummary
};
export { TaskItemEntry, TaskSectionGroup, TaskHydrationSettings, RepoCatalogOption };
export { TasksFilterPatch };
export { BotComputerGroup, HostSummary, connectionStateLabel };
export {
  SessionOptionItem,
  SessionContextUsage,
  SessionOptionsState,
  SessionTargetSelection,
  RewindCheckpointAvailability,
  SessionFindResult,
  StructuredMutationOutcome,
  ForkChatOutcome,
  QueuedChatMessageItem,
  MobileStructuredChatPromptSuggestion,
  MobileStructuredChatQueuePause
};
export { StoreNotifyScope };

let activeAppStoreInstance: AppStore | null = null;

export function getActiveAppStore(): AppStore | null {
  return activeAppStoreInstance;
}

const LIVE_SYNC_ACTIVE_MS = 4000;
const LIVE_SYNC_IDLE_MS = 15000;

let activeWidgetActionStore: AppStore | null = null;

export async function cancelAgentTurnFromWidget(
  hostId: string,
  worktreeId: string,
  paneKey: string
): Promise<boolean> {
  if (!activeWidgetActionStore) {
    return false;
  }
  return await activeWidgetActionStore.cancelAgentTurnForWidget(hostId, worktreeId, paneKey);
}

class AppStoreBridge implements StoreBridge {
  private readonly owner: AppStore;

  constructor(owner: AppStore) {
    this.owner = owner;
  }

  notify(scope?: StoreNotifyScope): void {
    this.owner.notify(scope);
  }

  notifyImmediate(scope?: StoreNotifyScope): void {
    this.owner.notifyImmediate(scope);
  }

  notifyChatStream(): void {
    this.owner.notifyChatStream();
  }

  setBanner(message: string, isError?: boolean): void {
    this.owner.setBanner(message, isError);
  }

  clearBanner(): void {
    this.owner.clearBanner();
  }

  emitToast(message: string): void {
    this.owner.emitToast(message);
  }

  openRoute(command: AppRouteCommand): void {
    this.owner.openRoute(command);
  }
}

class AppCatalogHooks implements CatalogProjectionHooks {
  private readonly owner: AppStore;

  constructor(owner: AppStore) {
    this.owner = owner;
  }

  getAgentCounts(hostId: string): AgentHostCounts | undefined {
    return this.owner.feedStore.agentSnapshot.byHost.get(hostId);
  }

  getFeedBots(): HomeRow[] {
    return this.owner.feedStore.feedBots;
  }

  getAccessRequestCount(hostId: string): number {
    return this.owner.feedStore.getAccessRequestCount(hostId);
  }

  onBotHostRemoved(hostId: string): void {
    this.owner.feedStore.accessRequestsByHost.delete(hostId);
    this.owner.usageStore.onHostRemoved(hostId);
    this.owner.drafts?.removeHost(hostId);
    this.owner.removeCalmConnectionHost(hostId);
    this.owner.botGroupStore.clearHost(hostId);
  }

  onHostOpened(): void {
    if (this.owner.sessionStore.isPreservingOpeningSession()) {
      return;
    }
    this.owner.botDetailStore.clearActiveBotState();
    this.owner.sessionStore.stopChat();
    this.owner.sessionStore.sessions = [];
    this.owner.sessionStore.currentSession = null;
  }

  onFeedBotsChanged(): void {
    this.owner.feedStore.rebuildFeedBots();
  }

  onAgentsChanged(): void {
    this.owner.feedStore.refreshActiveFeed();
  }

  onRelayedServersLoaded(hostId: string): void {
    void this.owner.feedStore.loadFeedBots(hostId, false);
  }

  async onCatalogHostLoaded(hostId: string): Promise<void> {
    await this.owner.feedStore.loadFeedBots(hostId, true);
  }

  onPairLoadCardSettings(hostId: string): void {
    void this.owner.catalogStore.loadCardSettings(hostId);
  }
}

class AppFeedHooks implements FeedActionHooks {
  private readonly owner: AppStore;

  constructor(owner: AppStore) {
    this.owner = owner;
  }

  async openFeedItem(item: FeedItemModel): Promise<boolean> {
    return await this.owner.openFeedItem(item);
  }

  async openHost(host: PairedHost): Promise<void> {
    await this.owner.openHost(host);
  }

  async toggleBotActive(hostId: string, botId: string, active: boolean): Promise<boolean> {
    return await this.owner.botDetailStore.toggleBotActive(hostId, botId, active);
  }

  scheduleLiveSync(): void {
    this.owner.notifyScheduleLiveSync();
  }

  syncActiveBotAvatar(hostId: string, botId: string, version: string, uri: string): void {
    this.owner.syncActiveBotAvatar(hostId, botId, version, uri);
  }

  refreshActiveBotDetailIfMatching(hostId: string, botId?: string): void {
    this.owner.botDetailStore.refreshActiveBotDetailIfMatching(hostId, botId ? [botId] : undefined);
  }

  loadHostBotGroups(hostId: string): void {
    void this.owner.botGroupStore.loadGroupsForHost(hostId);
  }
}

@ObservedV2
export class AppStore {
  @Trace context: common.UIAbilityContext | null = null;
  @Trace service: HostConnectionService | null = null;
  drafts: DraftStore | null = null;
  kits: SystemKitsFacade | null = null;

  // Retained for HomeScreen sheet props until those sheets drop rev
  readonly rev: number = 0;

  // Global feedback (UI layer observes bannerMessage / bannerSeq / toastSequence / onToastMessage)
  @Trace bannerMessage: string = '';
  @Trace bannerIsError: boolean = false;
  @Trace bannerSeq: number = 0;
  @Trace toastMessage: string = '';
  @Trace toastSequence: number = 0;

  onRouteCommand: ((command: AppRouteCommand) => void) | null = null;
  onOpenRouteCallback: (route: string) => void = () => {};
  onToastMessage: ((message: string) => void) | null = null;
  onSessionBackRequest: (() => boolean) | null = null;
  onSessionEscapeKey: (() => boolean) | null = null;

  private readonly bridge: StoreBridge = new AppStoreBridge(this);

  readonly settingsState: SettingsState = new SettingsState(this.bridge);
  readonly catalogStore: CatalogStore = new CatalogStore(this.settingsState, this.bridge);
  readonly feedStore: FeedStore = new FeedStore(this.settingsState, this.catalogStore, this.bridge);
  readonly botDetailStore: BotDetailStore = new BotDetailStore(
    this.settingsState,
    this.catalogStore,
    this.feedStore,
    this.bridge
  );
  readonly botGroupStore: BotGroupStore = new BotGroupStore(
    this.settingsState,
    this.catalogStore,
    this.bridge
  );
  readonly tasksStore: TasksStore = new TasksStore(this.settingsState, this.catalogStore, this.bridge);
  readonly usageStore: UsageStore = new UsageStore(this.settingsState, this.catalogStore, this.bridge);
  readonly sessionStore: SessionStore = new SessionStore(
    this.settingsState,
    this.catalogStore,
    this.feedStore,
    this.botDetailStore,
    this.bridge
  );

  private unsubscribeDeepLink: (() => void) | null = null;
  private unsubscribeLocaleChange: (() => void) | null = null;
  private unsubscribeLifecycle: (() => void) | null = null;
  private readonly calmConnectionTracker: CalmConnectionStateTracker = new CalmConnectionStateTracker(
    {
      now: (): number => Date.now(),
      isBackground: (): boolean => appLifecycleBus.isInBackground(),
      getLastBackgroundResumeAt: (): number | null => appLifecycleBus.getLastBackgroundResumeAt()
    },
    (hostId: string, presented: ConnectionState, _rawState: ConnectionState): void => {
      this.applyPresentedHostState(hostId, presented);
    }
  );
  private appInForeground: boolean = true;
  private widgetBackgroundHosts: string[] = [];
  private currentNavDepth: number = 0;
  private liveSyncTimer: number = -1;
  private liveSyncInFlight: boolean = false;
  private activityRefreshInFlight: Set<string> = new Set();

  // -------------------------------------------------------------------------
  // Delegated properties (preserving compatibility for Index.ets & features/**)
  // -------------------------------------------------------------------------
  get commands(): SessionCommandService {
    return this.sessionStore.commands;
  }

  get hydratedFromCache(): boolean {
    return this.catalogStore.hydratedFromCache;
  }
  set hydratedFromCache(value: boolean) {
    this.catalogStore.hydratedFromCache = value;
  }

  get sessionOpening(): boolean {
    return this.sessionStore.sessionOpening;
  }
  set sessionOpening(value: boolean) {
    this.sessionStore.sessionOpening = value;
  }

  get language(): string {
    return this.settingsState.language;
  }
  set language(value: string) {
    this.settingsState.language = value;
  }

  get languagePreference(): UiLanguagePreference {
    return this.settingsState.languagePreference;
  }
  set languagePreference(value: UiLanguagePreference) {
    this.settingsState.languagePreference = value;
  }

  get themeIndex(): number {
    return this.settingsState.themeIndex;
  }
  set themeIndex(value: number) {
    this.settingsState.themeIndex = value;
  }

  get terminalFont(): number {
    return this.settingsState.terminalFont;
  }
  set terminalFont(value: number) {
    this.settingsState.terminalFont = value;
  }

  get terminalFontFamily(): string {
    return this.settingsState.terminalFontFamily;
  }
  set terminalFontFamily(value: string) {
    this.settingsState.terminalFontFamily = value;
  }

  get splitLayout(): string {
    return this.settingsState.splitLayout;
  }
  set splitLayout(value: string) {
    this.settingsState.splitLayout = value;
  }

  get smartRail(): boolean {
    return this.settingsState.smartRail;
  }
  set smartRail(value: boolean) {
    this.settingsState.smartRail = value;
  }

  get hiddenKeys(): string[] {
    return this.settingsState.hiddenKeys;
  }
  set hiddenKeys(value: string[]) {
    this.settingsState.hiddenKeys = value;
  }

  get customTerminalKeys(): TerminalCustomKey[] {
    return this.settingsState.customTerminalKeys;
  }
  set customTerminalKeys(value: TerminalCustomKey[]) {
    this.settingsState.customTerminalKeys = value;
  }

  get keepScreenOn(): boolean {
    return this.settingsState.keepScreenOn;
  }
  set keepScreenOn(value: boolean) {
    this.settingsState.keepScreenOn = value;
  }

  get hapticsEnabled(): boolean {
    return this.settingsState.hapticsEnabled;
  }
  set hapticsEnabled(value: boolean) {
    this.settingsState.hapticsEnabled = value;
  }

  get biometricGuardEnabled(): boolean {
    return this.settingsState.biometricGuardEnabled;
  }
  set biometricGuardEnabled(value: boolean) {
    this.settingsState.biometricGuardEnabled = value;
  }

  get notificationsEnabled(): boolean {
    return this.settingsState.notificationsEnabled;
  }
  set notificationsEnabled(value: boolean) {
    this.settingsState.notificationsEnabled = value;
  }

  get notifyOnlyWhenDesktopAway(): boolean {
    return this.settingsState.notifyOnlyWhenDesktopAway;
  }
  set notifyOnlyWhenDesktopAway(value: boolean) {
    this.settingsState.notifyOnlyWhenDesktopAway = value;
  }

  get notifyOnlyWhenAgentNeedsInput(): boolean {
    return this.settingsState.notifyOnlyWhenAgentNeedsInput;
  }
  set notifyOnlyWhenAgentNeedsInput(value: boolean) {
    this.settingsState.notifyOnlyWhenAgentNeedsInput = value;
  }

  get notifySound(): boolean {
    return this.settingsState.notifySound;
  }
  set notifySound(value: boolean) {
    this.settingsState.notifySound = value;
  }

  get notifySuppressWhileViewing(): boolean {
    return this.settingsState.notifySuppressWhileViewing;
  }
  set notifySuppressWhileViewing(value: boolean) {
    this.settingsState.notifySuppressWhileViewing = value;
  }

  get liveViewEnabled(): boolean {
    return this.settingsState.liveViewEnabled;
  }

  get diagnosticLogsEnabled(): boolean {
    return this.settingsState.diagnosticLogsEnabled;
  }
  set diagnosticLogsEnabled(value: boolean) {
    this.settingsState.diagnosticLogsEnabled = value;
  }

  get demoModeEnabled(): boolean {
    return this.settingsState.demoModeEnabled;
  }
  set demoModeEnabled(value: boolean) {
    this.settingsState.demoModeEnabled = value;
  }

  get demoSessionFilter(): string {
    return this.settingsState.demoSessionFilter;
  }
  set demoSessionFilter(value: string) {
    this.settingsState.demoSessionFilter = value;
  }

  displayHostName(hostId: string, fallbackName: string = ''): string {
    return this.catalogStore.displayHostName(hostId, fallbackName);
  }

  displayEndpoint(endpoint: string, hostId: string = ''): string {
    return this.catalogStore.displayEndpoint(endpoint, hostId);
  }

  displayIp(ip: string): string {
    return this.catalogStore.displayIp(ip);
  }

  displayTailnet(tailnet: string): string {
    return this.catalogStore.displayTailnet(tailnet);
  }

  maskText(text: string): string {
    return this.catalogStore.maskText(text);
  }

  filterWorkspacesForDemo(workspaces: Workspace[]): Workspace[] {
    return this.catalogStore.filterWorkspacesForDemo(workspaces);
  }

  private applyDemoShowcaseIfEffective(): boolean {
    if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return false;
    }
    const dataset = buildDemoShowcaseDataset(this.settingsState.language);
    this.catalogStore.applyDemoShowcase(dataset);
    this.feedStore.applyDemoShowcaseStrips(dataset.feedStrips);
    this.usageStore.applyDemoShowcase(dataset.usageSnapshotsByHost, dataset.usageStatsByHost);
    this.reprojectForDemoMode();
    return true;
  }

  private reprojectForDemoMode(): void {
    this.feedStore.refreshActiveFeed();
    this.feedStore.rebuildFeedBots();
    this.catalogStore.refreshAgentCatalog();
    this.catalogStore.refreshWorkspacesTab();
    if (this.activeTab === 1) {
      this.catalog = this.botsCatalog();
    }
    this.catalogStore.updateComputerCards();
    this.recomputeBadgeCounts();
    void this.feedStore.syncLiveViewStatus();
    void this.feedStore.syncFormWidgetStatus(true);
    this.notifyImmediate('all');
  }

  setDemoModeEnabled(enabled: boolean): void {
    this.settingsState.setDemoModeEnabled(enabled);
    const effective = isDemoModeEffective(this.settingsState.demoModeEnabled);
    this.service?.notifications.setDemoModeSuppressed(effective);
    if (effective) {
      this.stopLiveSyncTimer();
      this.bannerMessage = '';
      this.bannerIsError = false;
      this.toastMessage = '';
      this.feedStore.endUserLiveView();
      this.applyDemoShowcaseIfEffective();
      return;
    }
    this.stopLiveSyncTimer();
    this.sessionStore.stopChat();
    this.feedStore.clearDemoShowcaseState();
    this.usageStore.restoreFromDemoShowcase();
    const realHosts = this.service
      ? this.service.listHosts()
      : this.hosts.filter((h: PairedHost) => !isDemoShowcaseHostId(h.id));
    this.catalogStore.restoreFromDemoShowcase(realHosts);
    if (this.hostCatalogs.size === 0 && this.catalogStore.hydrateFromCache() && this.feedStore.feedAgents.length === 0) {
      const cachedAgents = this.catalogStore.getCachedFeedAgents();
      if (cachedAgents.length > 0) {
        this.feedStore.feedAgents = cachedAgents;
      }
    }
    this.reprojectForDemoMode();
    if (this.service) {
      for (const host of this.hosts) {
        void this.service.openHost(host, false, true).catch(() => {});
      }
      this.scheduleLiveSync();
    }
  }

  setDemoSessionFilter(filter: string): void {
    this.settingsState.setDemoSessionFilter(filter);
    this.reprojectForDemoMode();
  }
  set liveViewEnabled(value: boolean) {
    this.settingsState.liveViewEnabled = value;
  }

  get liveViewSupported(): boolean {
    return this.settingsState.liveViewSupported;
  }
  set liveViewSupported(value: boolean) {
    this.settingsState.liveViewSupported = value;
  }

  get liveViewSupportIssue(): LiveViewSupportIssue {
    return this.settingsState.liveViewSupportIssue;
  }

  get onboardingCompleted(): boolean {
    return this.settingsState.onboardingCompleted;
  }
  set onboardingCompleted(value: boolean) {
    this.settingsState.onboardingCompleted = value;
  }

  get hosts(): PairedHost[] {
    return this.catalogStore.hosts;
  }
  set hosts(value: PairedHost[]) {
    this.catalogStore.hosts = value;
  }

  get connectedIds(): string[] {
    return this.catalogStore.connectedIds;
  }
  set connectedIds(value: string[]) {
    this.catalogStore.connectedIds = value;
  }

  get hostStates(): Map<string, ConnectionState> {
    return this.catalogStore.hostStates;
  }
  get hostPaths(): Map<string, ConnectionPath> {
    return this.catalogStore.hostPaths;
  }
  get hostCatalogs(): Map<string, Workspace[]> {
    return this.catalogStore.hostCatalogs;
  }
  get hostOfflineSince(): Map<string, number> {
    return this.catalogStore.hostOfflineSince;
  }
  get hostBotsByHost(): Map<string, HomeRow[]> {
    return this.catalogStore.hostBotsByHost;
  }
  get hostUiMap(): Map<string, Record<string, Object>> {
    return this.catalogStore.hostUiMap;
  }
  get hostSettingsMap(): Map<string, Record<string, Object>> {
    return this.catalogStore.hostSettingsMap;
  }
  get hostPlatformMap(): Map<string, Record<string, Object>> {
    return this.catalogStore.hostPlatformMap;
  }
  get hostReposMap(): Map<string, RepoCatalogOption[]> {
    return this.catalogStore.hostReposMap;
  }
  get hostDetectedAgentsMap(): Map<string, string[]> {
    return this.catalogStore.hostDetectedAgentsMap;
  }
  get hostDisabledAgentsMap(): Map<string, string[]> {
    return this.catalogStore.hostDisabledAgentsMap;
  }
  get hostDefaultAgentMap(): Map<string, string> {
    return this.catalogStore.hostDefaultAgentMap;
  }
  get hostChatCapableAgentsMap(): Map<string, string[] | null> {
    return this.catalogStore.hostChatCapableAgentsMap;
  }

  get currentHost(): PairedHost | null {
    return this.catalogStore.currentHost;
  }
  set currentHost(value: PairedHost | null) {
    this.catalogStore.currentHost = value;
  }

  get connectionState(): ConnectionState {
    return this.catalogStore.connectionState;
  }
  set connectionState(value: ConnectionState) {
    this.catalogStore.connectionState = value;
  }

  get connectionLabel(): string {
    return this.catalogStore.connectionLabel;
  }
  set connectionLabel(value: string) {
    this.catalogStore.connectionLabel = value;
  }

  get busy(): boolean {
    return this.catalogStore.busy;
  }
  set busy(value: boolean) {
    this.catalogStore.busy = value;
  }

  get activeTab(): number {
    return this.catalogStore.activeTab;
  }
  set activeTab(value: number) {
    this.catalogStore.activeTab = value;
  }

  get tab(): number {
    return this.catalogStore.activeTab;
  }
  set tab(value: number) {
    this.catalogStore.activeTab = value;
  }

  get deviceSidebarOpen(): boolean {
    return this.catalogStore.deviceSidebarOpen;
  }
  set deviceSidebarOpen(value: boolean) {
    this.catalogStore.deviceSidebarOpen = value;
  }

  get catalogHost(): string {
    return this.catalogStore.catalogHost;
  }
  set catalogHost(value: string) {
    this.catalogStore.catalogHost = value;
  }

  get catalog(): HomeRow[] {
    return this.catalogStore.catalog;
  }
  set catalog(value: HomeRow[]) {
    this.catalogStore.catalog = value;
  }

  get catalogLoading(): boolean {
    return this.catalogStore.catalogLoading;
  }
  set catalogLoading(value: boolean) {
    this.catalogStore.catalogLoading = value;
  }

  get devicesQuery(): string {
    return this.catalogStore.devicesQuery;
  }
  set devicesQuery(value: string) {
    this.catalogStore.devicesQuery = value;
  }

  get feedBots(): HomeRow[] {
    return this.feedStore.feedBots;
  }
  set feedBots(value: HomeRow[]) {
    this.feedStore.feedBots = value;
  }

  get feedAgents(): HomeRow[] {
    return this.feedStore.feedAgents;
  }
  set feedAgents(value: HomeRow[]) {
    this.feedStore.feedAgents = value;
  }

  get feedItems(): FeedItemModel[] {
    return this.feedStore.feedItems;
  }
  set feedItems(value: FeedItemModel[]) {
    this.feedStore.feedItems = value;
  }

  get feedLoading(): boolean {
    return this.feedStore.feedLoading;
  }
  set feedLoading(value: boolean) {
    this.feedStore.feedLoading = value;
  }

  get feedNeedsYou(): number {
    return this.feedStore.feedNeedsYou;
  }
  set feedNeedsYou(value: number) {
    this.feedStore.feedNeedsYou = value;
  }

  get feedFilterState(): FeedFilterState {
    return this.feedStore.feedFilterState;
  }
  set feedFilterState(value: FeedFilterState) {
    this.feedStore.feedFilterState = value;
  }

  get botsNeedsYou(): number {
    return this.feedStore.botsNeedsYou;
  }
  set botsNeedsYou(value: number) {
    this.feedStore.botsNeedsYou = value;
  }

  get agentsNeedsYou(): number {
    return this.feedStore.agentsNeedsYou;
  }
  set agentsNeedsYou(value: number) {
    this.feedStore.agentsNeedsYou = value;
  }

  get activeBotCount(): number {
    return this.feedStore.activeBotCount;
  }
  set activeBotCount(value: number) {
    this.feedStore.activeBotCount = value;
  }

  get activeAgentCount(): number {
    return this.feedStore.activeAgentCount;
  }
  set activeAgentCount(value: number) {
    this.feedStore.activeAgentCount = value;
  }

  get botQuery(): string {
    return this.catalogStore.botQuery;
  }
  set botQuery(value: string) {
    this.catalogStore.botQuery = value;
  }

  get botsFilter(): BotsFilterPreference {
    return this.catalogStore.botsFilter;
  }
  set botsFilter(value: BotsFilterPreference) {
    this.catalogStore.botsFilter = value;
  }

  get needsOnly(): boolean {
    return this.catalogStore.needsOnly;
  }
  set needsOnly(value: boolean) {
    this.catalogStore.needsOnly = value;
  }

  get showPaused(): boolean {
    return this.catalogStore.showPaused;
  }
  set showPaused(value: boolean) {
    this.catalogStore.showPaused = value;
  }

  get agentQuery(): string {
    return this.catalogStore.agentQuery;
  }
  set agentQuery(value: string) {
    this.catalogStore.agentQuery = value;
  }

  get agentsFilter(): AgentsFilterPreference {
    return this.catalogStore.agentsFilter;
  }
  set agentsFilter(value: AgentsFilterPreference) {
    this.catalogStore.agentsFilter = value;
  }

  get groupBy(): AgentGroupByPreference {
    return this.catalogStore.groupBy;
  }
  set groupBy(value: AgentGroupByPreference) {
    this.catalogStore.groupBy = value;
  }

  get showWorkers(): boolean {
    return this.catalogStore.showWorkers;
  }
  set showWorkers(value: boolean) {
    this.catalogStore.showWorkers = value;
  }

  get unreadOnly(): boolean {
    return this.catalogStore.unreadOnly;
  }
  set unreadOnly(value: boolean) {
    this.catalogStore.unreadOnly = value;
  }

  get idleOpen(): boolean {
    return this.catalogStore.idleOpen;
  }
  set idleOpen(value: boolean) {
    this.catalogStore.idleOpen = value;
  }

  get expandedCoordinators(): string[] {
    return this.catalogStore.expandedCoordinators;
  }
  set expandedCoordinators(value: string[]) {
    this.catalogStore.expandedCoordinators = value;
  }

  get pendingAgentActivity(): Record<string, PendingAgentActivity> {
    return this.catalogStore.pendingAgentActivity;
  }
  set pendingAgentActivity(value: Record<string, PendingAgentActivity>) {
    this.catalogStore.pendingAgentActivity = value;
  }

  get workspacesFilterState(): WorkspacesFilterState {
    return this.catalogStore.workspacesFilterState;
  }
  set workspacesFilterState(value: WorkspacesFilterState) {
    this.catalogStore.workspacesFilterState = value;
  }

  get workspaceGroups(): WorkspaceHostGroup[] {
    return this.catalogStore.workspaceGroups;
  }

  get recentWorkspaces(): WorkspaceCardItem[] {
    return this.catalogStore.recentWorkspaces;
  }

  get creatingWorkspace(): boolean {
    return this.catalogStore.creatingWorkspace;
  }
  set creatingWorkspace(value: boolean) {
    this.catalogStore.creatingWorkspace = value;
  }

  get creatingAgentSession(): boolean {
    return this.sessionStore.creatingAgentSession;
  }
  set creatingAgentSession(value: boolean) {
    this.sessionStore.creatingAgentSession = value;
  }

  get activeBotHostId(): string {
    return this.botDetailStore.activeBotHostId;
  }
  set activeBotHostId(value: string) {
    this.botDetailStore.activeBotHostId = value;
  }

  get activeBotId(): string {
    return this.botDetailStore.activeBotId;
  }
  set activeBotId(value: string) {
    this.botDetailStore.activeBotId = value;
  }

  get activeBotRow(): HomeRow | null {
    return this.botDetailStore.activeBotRow;
  }
  set activeBotRow(value: HomeRow | null) {
    this.botDetailStore.activeBotRow = value;
  }

  get botDetailLoading(): boolean {
    return this.botDetailStore.botDetailLoading;
  }
  set botDetailLoading(value: boolean) {
    this.botDetailStore.botDetailLoading = value;
  }

  get botDetailError(): string {
    return this.botDetailStore.botDetailError;
  }
  set botDetailError(value: string) {
    this.botDetailStore.botDetailError = value;
  }

  get botDetailItems(): BotItemEntry[] {
    return this.botDetailStore.botDetailItems;
  }
  set botDetailItems(value: BotItemEntry[]) {
    this.botDetailStore.botDetailItems = value;
  }

  get botDetailChats(): BotChatEntry[] {
    return this.botDetailStore.botDetailChats;
  }
  set botDetailChats(value: BotChatEntry[]) {
    this.botDetailStore.botDetailChats = value;
  }

  get botDetailAutomations(): BotAutomationEntry[] {
    return this.botDetailStore.botDetailAutomations;
  }
  set botDetailAutomations(value: BotAutomationEntry[]) {
    this.botDetailStore.botDetailAutomations = value;
  }

  get botDetailAutomationsLoading(): boolean {
    return this.botDetailStore.botDetailAutomationsLoading;
  }
  set botDetailAutomationsLoading(value: boolean) {
    this.botDetailStore.botDetailAutomationsLoading = value;
  }

  get botDetailSettings(): BotSettingsData | null {
    return this.botDetailStore.botDetailSettings;
  }
  set botDetailSettings(value: BotSettingsData | null) {
    this.botDetailStore.botDetailSettings = value;
  }

  get botDetailItemsSupported(): boolean {
    return this.botDetailStore.botDetailItemsSupported;
  }
  set botDetailItemsSupported(value: boolean) {
    this.botDetailStore.botDetailItemsSupported = value;
  }

  get botDetailChatsSupported(): boolean {
    return this.botDetailStore.botDetailChatsSupported;
  }
  set botDetailChatsSupported(value: boolean) {
    this.botDetailStore.botDetailChatsSupported = value;
  }

  get botActionBusy(): boolean {
    return this.botDetailStore.botActionBusy;
  }
  set botActionBusy(value: boolean) {
    this.botDetailStore.botActionBusy = value;
  }

  get workspaces(): Workspace[] {
    return this.catalogStore.workspaces;
  }
  set workspaces(value: Workspace[]) {
    this.catalogStore.workspaces = value;
  }

  get sessions(): SessionTab[] {
    return this.sessionStore.sessions;
  }
  set sessions(value: SessionTab[]) {
    this.sessionStore.sessions = value;
  }

  get selectedWorkspace(): string {
    return this.catalogStore.selectedWorkspace;
  }
  set selectedWorkspace(value: string) {
    this.catalogStore.selectedWorkspace = value;
  }

  get selectedExecutionHost(): string {
    return this.catalogStore.selectedExecutionHost;
  }
  set selectedExecutionHost(value: string) {
    this.catalogStore.selectedExecutionHost = value;
  }

  get workspaceSearch(): string {
    return this.catalogStore.workspaceSearch;
  }
  set workspaceSearch(value: string) {
    this.catalogStore.workspaceSearch = value;
  }

  get computerGroups(): ComputerSection[] {
    return this.catalogStore.computerGroups;
  }
  set computerGroups(value: ComputerSection[]) {
    this.catalogStore.computerGroups = value;
  }

  get foldedSections(): string[] {
    return this.catalogStore.foldedSections;
  }
  set foldedSections(value: string[]) {
    this.catalogStore.foldedSections = value;
  }

  get unfoldedAgents(): string[] {
    return this.catalogStore.unfoldedAgents;
  }
  set unfoldedAgents(value: string[]) {
    this.catalogStore.unfoldedAgents = value;
  }

  get computerPlatform(): Record<string, Object> {
    return this.catalogStore.computerPlatform;
  }
  set computerPlatform(value: Record<string, Object>) {
    this.catalogStore.computerPlatform = value;
  }

  get computerUi(): Record<string, Object> {
    return this.catalogStore.computerUi;
  }
  set computerUi(value: Record<string, Object>) {
    this.catalogStore.computerUi = value;
  }

  get computerSettings(): Record<string, Object> {
    return this.catalogStore.computerSettings;
  }
  set computerSettings(value: Record<string, Object>) {
    this.catalogStore.computerSettings = value;
  }

  get allHostBots(): boolean {
    return this.catalogStore.allHostBots;
  }
  set allHostBots(value: boolean) {
    this.catalogStore.allHostBots = value;
  }

  get creatingChat(): boolean {
    return this.sessionStore.creatingChat;
  }
  set creatingChat(value: boolean) {
    this.sessionStore.creatingChat = value;
  }

  get selectedAgent(): number {
    return this.catalogStore.selectedAgent;
  }
  set selectedAgent(value: number) {
    this.catalogStore.selectedAgent = value;
  }

  get pairingCode(): string {
    return this.catalogStore.pairingCode;
  }
  set pairingCode(value: string) {
    this.catalogStore.pairingCode = value;
  }

  get pendingOffer(): PairingOffer | null {
    return this.catalogStore.pendingOffer;
  }
  set pendingOffer(value: PairingOffer | null) {
    this.catalogStore.pendingOffer = value;
  }

  get taskHost(): string {
    return this.tasksStore.taskHost;
  }
  set taskHost(value: string) {
    this.tasksStore.taskHost = value;
  }

  get taskRepos(): RepoOption[] {
    return this.tasksStore.taskRepos;
  }
  set taskRepos(value: RepoOption[]) {
    this.tasksStore.taskRepos = value;
  }

  get taskRepo(): number {
    return this.tasksStore.taskRepo;
  }
  set taskRepo(value: number) {
    this.tasksStore.taskRepo = value;
  }

  get tasks(): HomeRow[] {
    return this.tasksStore.tasks;
  }
  set tasks(value: HomeRow[]) {
    this.tasksStore.tasks = value;
  }

  get tasksFilterState(): TasksFilterState {
    return this.tasksStore.tasksFilterState;
  }
  set tasksFilterState(value: TasksFilterState) {
    this.tasksStore.tasksFilterState = value;
  }

  get tasksSupported(): boolean {
    return this.tasksStore.tasksSupported;
  }
  set tasksSupported(value: boolean) {
    this.tasksStore.tasksSupported = value;
  }

  get taskHydration(): TaskHydrationSettings | null {
    return this.tasksStore.taskHydration;
  }
  set taskHydration(value: TaskHydrationSettings | null) {
    this.tasksStore.taskHydration = value;
  }

  get taskRepoCatalog(): RepoCatalogOption[] {
    return this.tasksStore.taskRepoCatalog;
  }
  set taskRepoCatalog(value: RepoCatalogOption[]) {
    this.tasksStore.taskRepoCatalog = value;
  }

  get taskItems(): TaskItemEntry[] {
    return this.tasksStore.taskItems;
  }
  set taskItems(value: TaskItemEntry[]) {
    this.tasksStore.taskItems = value;
  }

  get taskSections(): TaskSectionGroup[] {
    return this.tasksStore.taskSections;
  }
  set taskSections(value: TaskSectionGroup[]) {
    this.tasksStore.taskSections = value;
  }

  get tasksLoading(): boolean {
    return this.tasksStore.tasksLoading;
  }
  set tasksLoading(value: boolean) {
    this.tasksStore.tasksLoading = value;
  }

  get tasksLoadingMore(): boolean {
    return this.tasksStore.tasksLoadingMore;
  }
  set tasksLoadingMore(value: boolean) {
    this.tasksStore.tasksLoadingMore = value;
  }

  get tasksHasMore(): boolean {
    return this.tasksStore.tasksHasMore;
  }
  set tasksHasMore(value: boolean) {
    this.tasksStore.tasksHasMore = value;
  }

  get tasksPage(): number {
    return this.tasksStore.tasksPage;
  }
  set tasksPage(value: number) {
    this.tasksStore.tasksPage = value;
  }

  get tasksNotice(): string {
    return this.tasksStore.tasksNotice;
  }
  set tasksNotice(value: string) {
    this.tasksStore.tasksNotice = value;
  }

  get tasksError(): string {
    return this.tasksStore.tasksError;
  }
  set tasksError(value: string) {
    this.tasksStore.tasksError = value;
  }

  get taskDetail(): TaskDetailModel | null {
    return this.tasksStore.taskDetail;
  }
  set taskDetail(value: TaskDetailModel | null) {
    this.tasksStore.taskDetail = value;
  }

  get taskDetailLoading(): boolean {
    return this.tasksStore.taskDetailLoading;
  }
  set taskDetailLoading(value: boolean) {
    this.tasksStore.taskDetailLoading = value;
  }

  get taskCommentBusy(): boolean {
    return this.tasksStore.taskCommentBusy;
  }
  set taskCommentBusy(value: boolean) {
    this.tasksStore.taskCommentBusy = value;
  }

  get taskCreateWorkspaceBusy(): boolean {
    return this.tasksStore.taskCreateWorkspaceBusy;
  }
  set taskCreateWorkspaceBusy(value: boolean) {
    this.tasksStore.taskCreateWorkspaceBusy = value;
  }

  get currentSession(): SessionTab | null {
    return this.sessionStore.currentSession;
  }
  set currentSession(value: SessionTab | null) {
    this.sessionStore.currentSession = value;
  }

  get chatMode(): boolean {
    return this.sessionStore.chatMode;
  }
  set chatMode(value: boolean) {
    this.sessionStore.chatMode = value;
  }

  get chat(): ChatRow[] {
    return this.sessionStore.chat;
  }
  set chat(value: ChatRow[]) {
    this.sessionStore.chat = value;
  }

  get chatFence(): number {
    return this.sessionStore.chatFence;
  }
  set chatFence(value: number) {
    this.sessionStore.chatFence = value;
  }

  get chatHasOlder(): boolean {
    return this.sessionStore.chatHasOlder;
  }
  set chatHasOlder(value: boolean) {
    this.sessionStore.chatHasOlder = value;
  }

  get chatLoadingEarlier(): boolean {
    return this.sessionStore.chatLoadingEarlier;
  }
  set chatLoadingEarlier(value: boolean) {
    this.sessionStore.chatLoadingEarlier = value;
  }

  get approvals(): ApprovalCard[] {
    return this.sessionStore.approvals;
  }
  set approvals(value: ApprovalCard[]) {
    this.sessionStore.approvals = value;
  }

  get questions(): QuestionCard[] {
    return this.sessionStore.questions;
  }
  set questions(value: QuestionCard[]) {
    this.sessionStore.questions = value;
  }

  get workerCards(): ApprovalCard[] {
    return this.sessionStore.workerCards;
  }
  set workerCards(value: ApprovalCard[]) {
    this.sessionStore.workerCards = value;
  }

  get draft(): string {
    return this.sessionStore.draft;
  }
  set draft(value: string) {
    this.sessionStore.draft = value;
  }

  get sending(): boolean {
    return this.sessionStore.sending;
  }
  set sending(value: boolean) {
    this.sessionStore.sending = value;
  }

  get runningTurnId(): string {
    return this.sessionStore.runningTurnId;
  }
  set runningTurnId(value: string) {
    this.sessionStore.runningTurnId = value;
  }

  get stoppingTurn(): boolean {
    return this.sessionStore.stoppingTurn;
  }
  set stoppingTurn(value: boolean) {
    this.sessionStore.stoppingTurn = value;
  }

  get terminalEpoch(): number {
    return this.sessionStore.terminalEpoch;
  }
  set terminalEpoch(value: number) {
    this.sessionStore.terminalEpoch = value;
  }

  // -------------------------------------------------------------------------
  // Notification bridge no-ops (V2 @Trace drives UI updates directly)
  // -------------------------------------------------------------------------
  scheduleNotify(_scope: StoreNotifyScope = 'all'): void {
    void _scope;
  }

  notifyImmediate(_scope: StoreNotifyScope = 'all'): void {
    void _scope;
  }

  notifyChatStream(): void {
    return;
  }

  notify(_scope: StoreNotifyScope = 'all'): void {
    void _scope;
  }

  setNavDepth(depth: number): void {
    const prevDepth = this.currentNavDepth;
    this.currentNavDepth = depth;
    if (depth > 0) {
      this.stopLiveSyncTimer();
    } else if (prevDepth > 0 && depth === 0 && this.appInForeground) {
      void this.reconcileConnectedHosts();
      this.scheduleLiveSync();
    }
  }

  emitToast(message: string): void {
    if (!message || this.settingsState.demoModeEnabled) {
      return;
    }
    this.toastMessage = message;
    this.toastSequence++;
    this.onToastMessage?.(message);
    this.notifyImmediate('all');
  }

  setBanner(message: string, isError: boolean = false): void {
    if (this.settingsState.demoModeEnabled || !message) {
      this.clearBanner();
      return;
    }
    if (this.bannerMessage === message && this.bannerIsError === isError) {
      return;
    }
    this.bannerMessage = message;
    this.bannerIsError = isError;
    this.bannerSeq += 1;
    this.notifyImmediate('all');
  }

  clearBanner(expectedSeq?: number): void {
    if (expectedSeq !== undefined && expectedSeq !== this.bannerSeq) {
      return;
    }
    if (this.bannerMessage || this.bannerIsError) {
      this.bannerMessage = '';
      this.bannerIsError = false;
      this.notifyImmediate('all');
    }
  }

  openRoute(command: AppRouteCommand): void {
    if (this.onRouteCommand) {
      this.onRouteCommand(command);
      return;
    }
    this.onOpenRouteCallback(legacyRouteNameForCommand(command));
  }

  tabLabel(index: number): string {
    const safeIdx = Math.max(0, Math.min(4, index));
    if (safeIdx === 0) {
      return t('home.tabs.feed');
    }
    if (safeIdx === 1) {
      return t('home.tabs.bots');
    }
    if (safeIdx === 2) {
      return t('home.tabs.agents');
    }
    if (safeIdx === 3) {
      return t('home.tabs.usage');
    }
    return t('home.tabs.me');
  }

  emptyTitle(tabIndex: number): string {
    const safeIdx = Math.max(0, Math.min(4, tabIndex));
    if (safeIdx === 0) {
      return t('home.empty.feed');
    }
    if (safeIdx === 1) {
      return t('home.empty.bots');
    }
    if (safeIdx === 2) {
      return t('home.empty.agents');
    }
    if (safeIdx === 3) {
      return t('home.empty.workspaces');
    }
    return t('home.empty.default');
  }

  themeName(i: number): string {
    return this.settingsState.themeName(i);
  }

  // -------------------------------------------------------------------------
  // Lifecycle & Runtime Wiring
  // -------------------------------------------------------------------------
  async init(context: common.UIAbilityContext, kits: SystemKitsFacade | null): Promise<void> {
    activeAppStoreInstance = this;
    this.context = context;
    this.kits = kits;

    const saved = await this.settingsState.init(context, kits);
    if (saved) {
      this.catalogStore.applySavedPreferences(saved);
      this.feedStore.applySavedFilter(saved.feedFilter);
      this.tasksStore.applySavedProvider(saved.tasksProvider);
    }
    this.catalogStore.recomputeConnectionLabel(this.settingsState.language);

    this.service = new HostConnectionService(context);
    if (this.service.hosts.initError) {
      this.setBanner(this.service.hosts.initError, true);
    }
    this.drafts = new DraftStore(context);
    const catalogCache = new CatalogCacheStore(context);

    this.settingsState.attachRuntime(
      context,
      kits,
      (prefs) => {
        this.service?.notifications.setDeliveryPreferences(prefs);
        this.service?.registerPushForConnectedHosts();
      },
      (enabled) => {
        this.service?.notifications.setEnabled(enabled);
        if (enabled) {
          this.service?.registerPushForConnectedHosts();
        }
      },
      () => {
        void this.feedStore.syncLiveViewStatus();
      }
    );

    activeWidgetActionStore = this;
    if (kits) {
      this.service.attachPushController(kits.push);
      kits.setWidgetRefreshHandler(async () => {
        const service = this.service;
        if (service && !isDemoModeEffective(this.settingsState.demoModeEnabled)) {
          const targets = new Set<string>(this.connectedIds.concat(this.widgetBackgroundHosts));
          await Promise.allSettled(Array.from(targets).map(async (hostId: string): Promise<void> => {
            await service.refreshWidgetHost(hostId);
            if (this.connectedIds.includes(hostId)) {
              await this.feedStore.loadFeedBots(hostId, true);
            }
          }));
          this.feedStore.refreshActiveFeed();
        }
        await this.feedStore.syncFormWidgetStatus(true);
      });
    }

    this.service.notifications.setEnabled(this.settingsState.notificationsEnabled);
    this.service.notifications.setDemoModeSuppressed(this.settingsState.demoModeEnabled);
    this.service.notifications.setDeliveryPreferences(this.settingsState.buildNotificationDeliveryPrefs());
    this.service.notifications.setMetadataResolver(
      (hostId: string, worktreeId: string, paneKey: string, event: Record<string, Object>): NotificationSubjectMeta | null =>
        this.resolveNotificationSubject(hostId, worktreeId, paneKey, event)
    );
    this.service.onCapabilities = (hostId: string, caps: string[]) => {
      this.sessionStore.commands.setHostCapabilities(hostId, caps);
    };

    this.catalogStore.attachRuntime(this.service, kits, catalogCache, new AppCatalogHooks(this));

    this.feedStore.attachRuntime(this.service, kits, new AppFeedHooks(this));

    this.botDetailStore.attachRuntime(this.service, kits);
    this.botGroupStore.attachRuntime(this.service, kits);
    this.tasksStore.attachRuntime(this.service, kits);
    this.usageStore.attachRuntime(this.service);
    this.sessionStore.attachRuntime(this.service, this.drafts, kits, (host: PairedHost) => this.openHost(host));

    this.hosts = this.service.listHosts();
    this.sessionStore.hydrateHostClientIds(this.hosts);

    const demoEffectiveAtBoot = isDemoModeEffective(this.settingsState.demoModeEnabled);
    if (demoEffectiveAtBoot) {
      this.service.notifications.setDemoModeSuppressed(true);
      this.applyDemoShowcaseIfEffective();
    } else {
      // Hydrate SWR snapshot synchronously before network handshakes so Frame 1 renders cached data immediately
      const restoredFromCache = this.catalogStore.hydrateFromCache();
      if (restoredFromCache) {
        if (this.feedStore.feedAgents.length === 0) {
          const cachedAgents = this.catalogStore.getCachedFeedAgents();
          if (cachedAgents.length > 0) {
            this.feedStore.feedAgents = cachedAgents;
          }
        }
        this.feedStore.rebuildFeedBots();
        this.feedStore.refreshActiveFeed();
        this.catalogStore.refreshAgentCatalog();
        this.catalogStore.refreshWorkspacesTab();
        if (this.activeTab === 1) {
          this.catalog = this.catalogStore.botsCatalog();
        }
        this.feedStore.recomputeBadgeCounts();
      }
    }

    if (this.hosts.length > 0 && !this.onboardingCompleted) {
      this.onboardingCompleted = true;
      void kits?.settings.patch({ onboardingCompleted: true });
    }

    this.service.onHostsChanged = () => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
        return;
      }
      if (this.service) {
        this.hosts = this.service.listHosts();
        this.sessionStore.hydrateHostClientIds(this.hosts);
        if (this.currentHost) {
          const refreshed = this.hosts.find((item: PairedHost) => item.id === this.currentHost!.id);
          if (refreshed) {
            this.currentHost = refreshed;
          }
        }
      }
      this.refreshWorkspacesTab();
      this.notify();
    };

    this.service.onPathChange = (hostId: string, path: ConnectionPath) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.hostPaths.set(hostId, path);
      this.notify();
    };

    this.service.onStateChange = (hostId: string, rawState: ConnectionState) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      const presented = this.calmConnectionTracker.update(hostId, rawState);
      if (needsConnectionUpdate(presented, this.hostStates.get(hostId), this.connectedIds.includes(hostId))) {
        this.applyPresentedHostState(hostId, presented);
      } else if (rawState === 'connected' && this.currentHost?.id === hostId) {
        this.bannerMessage = '';
        this.bannerIsError = false;
      }
    };

    this.service.onWorkspaces = (hostId: string, workspaces: Workspace[], installationId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.catalogStore.hostInstallations.set(hostId, installationId);
      this.hostCatalogs.set(hostId, workspaces);
      this.catalogStore.refreshCurrentCatalog();
      this.hostOfflineSince.delete(hostId);
      void this.feedStore.loadFeedBots(hostId, false);
      if (!this.hostUiMap.has(hostId)) {
        void this.catalogStore.loadHostMetadata(hostId);
      }
      this.refreshActiveFeed();
      this.refreshAgentCatalog();
      this.refreshWorkspacesTab();
      this.catalogStore.scheduleCatalogCacheSave(this.feedAgents);
      this.scheduleLiveSync();
      if (this.currentHost?.id === hostId) {
        this.sessionStore.syncWorkspaceChatTitle(this.workspaces);
        this.notify('all');
      } else {
        this.notify('home');
      }
    };

    this.service.onAgentTaskCompleted = (hostId: string, workspace: string, pane: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.feedStore.handleAgentTaskCompleted(hostId, workspace, pane);
    };
    this.service.onActivitySignal = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      void this.handleHostActivitySignal(hostId);
    };
    this.service.onClientEventsReplay = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.feedStore.invalidateBotFeedStrips(hostId);
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId);
      void this.handleHostActivitySignal(hostId);
    };
    this.service.onBotsChanged = (hostId: string, notice: BotChangeNotice) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.handleBotsChangedEvent(hostId, notice);
    };
    this.service.onAutomationsChanged = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      this.botDetailStore.refreshActiveBotAutomationsIfMatching(hostId);
      if (this.tasksStore.taskHost === hostId) {
        void this.tasksStore.loadTasksForCurrentFilter(false);
      }
    };
    this.service.onActivityMarksChanged = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      void this.feedStore.loadFeedBots(hostId, true).then(() => {
        if (!this.feedStore.isFeedRefreshInFlight()) {
          void this.feedStore.refreshFeed(false, true);
        }
      });
    };
    this.service.onWorkspacesChanged = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      if (!this.service || !this.connectedIds.includes(hostId)) {
        return;
      }
      void this.service.refresh(hostId).then(() => {
        if (!this.feedStore.isFeedRefreshInFlight()) {
          void this.feedStore.refreshFeed(false, true);
        }
      }).catch(() => {});
    };
    this.service.onPeerMailReturned = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      void this.catalogStore.refreshPairedServerAsks(hostId).catch(() => {});
    };

    this.appInForeground = appLifecycleBus.isForeground();
    this.unsubscribeLifecycle = appLifecycleBus.subscribe((fg: boolean) => {
      this.widgetBackgroundHosts = fg ? [] : this.connectedIds.slice();
      this.appInForeground = fg;
      this.calmConnectionTracker.onLifecycleChanged();
      if (!fg) {
        this.stopLiveSyncTimer();
        this.catalogStore.flushCatalogCache();
        void this.feedStore.syncFormWidgetStatus(true);
      } else {
        void this.settingsState.refreshLiveViewSupport().then(() => {
          void this.feedStore.syncLiveViewStatus();
        });
        if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
          void this.reconcileConnectedHosts();
          this.scheduleLiveSync();
          this.sessionStore.resumeChatPollingIfStopped();
        }
      }
    });

    this.service.onError = (hostId: string, error: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      if (!this.currentHost || this.currentHost.id === hostId) {
        this.setBanner(error, true);
      }
    };

    this.service.onReconnected = (hostId: string) => {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && !isDemoShowcaseHostId(hostId)) {
        return;
      }
      if (this.currentHost?.id === hostId && this.currentSession?.terminal) {
        this.terminalEpoch++;
        this.notify();
      }
      this.sessionStore.resumeChatPollingIfStopped(hostId);
      this.feedStore.invalidateBotFeedStrips(hostId);
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId);
      void this.feedStore.loadFeedBots(hostId, true).then(() => {
        if (!this.feedStore.isFeedRefreshInFlight()) {
          void this.feedStore.refreshFeed(false, true);
        }
      });
    };

    notificationRoutes.listener = (route: NotificationRoute) => {
      void this.openNotificationRoute(route);
    };

    if (kits) {
      this.unsubscribeLocaleChange = kits.subscribeLocaleChange((resolvedLocale: string) => {
        this.settingsState.syncSystemLocale(resolvedLocale);
        if (this.settingsState.languagePreference === 'system') {
          this.reprojectAllOnLocaleChange();
        }
      });
      this.unsubscribeDeepLink = kits.appLinking.subscribe((target: DeepLinkTarget) => {
        void this.handleDeepLink(target);
      });
      const pendingDeepLink = kits.appLinking.consumePendingDeepLink();
      if (pendingDeepLink) {
        void this.handleDeepLink(pendingDeepLink);
      }
    }

    const pendingRoute = demoEffectiveAtBoot ? null : notificationRoutes.consume();
    if (pendingRoute) {
      void this.openNotificationRoute(pendingRoute);
    } else if (!demoEffectiveAtBoot) {
      for (const host of this.hosts) {
        void this.service.openHost(host, false, true).catch(() => {});
      }
      this.scheduleLiveSync();
    }
    this.notifyImmediate('all');
  }

  private reprojectAllOnLocaleChange(): void {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      this.feedStore.clearFeedStripCachesForLocale();
      this.applyDemoShowcaseIfEffective();
      return;
    }
    this.catalogStore.recomputeConnectionLabel(this.settingsState.language);
    this.feedStore.reprojectForLocale();
    this.tasksStore.reprojectOnLocaleChange();
    this.botDetailStore.reprojectOnLocaleChange();
    this.notifyImmediate('all');
  }

  notifyScheduleLiveSync(): void {
    this.scheduleLiveSync();
  }

  syncActiveBotAvatar(hostId: string, botId: string, version: string, uri: string): void {
    const active = this.botDetailStore.activeBotRow;
    if (!active) {
      return;
    }
    const matchesHost = !active.hostId || active.hostId === hostId;
    const matchesBot = active.uploadBotId === botId || active.botId === botId;
    const matchesVersion = !active.avatarVersion || active.avatarVersion === version;
    if (!matchesHost || !matchesBot || !matchesVersion || active.avatarUri === uri) {
      return;
    }
    this.botDetailStore.activeBotRow = cloneHomeRowWithAvatarUri(active, uri);
    this.notify('all');
  }

  removeCalmConnectionHost(hostId: string): void {
    this.calmConnectionTracker.removeHost(hostId);
  }

  private applyPresentedHostState(hostId: string, state: ConnectionState): void {
    const prevState = this.hostStates.get(hostId);
    if (prevState !== state) {
      appLog.info('OrcaHost', `host state host=${hostId} ${prevState ?? 'none'} -> ${state}`);
    }
    this.hostStates.set(hostId, state);
    this.connectedIds = this.connectedIds.filter((id: string) => id !== hostId);
    if (state === 'connected') {
      this.connectedIds = this.connectedIds.concat(hostId);
      this.hostOfflineSince.delete(hostId);
      const cachedBots = this.hostBotsByHost.get(hostId);
      if (cachedBots && cachedBots.length > 0) {
        const revived: HomeRow[] = cachedBots.map((row: HomeRow): HomeRow => ({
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
          unread: row.unread,
          asking: row.asking,
          offline: false,
          stale: row.stale,
          activityAt: row.activityAt
        }));
        this.hostBotsByHost.set(hostId, revived);
        this.feedStore.rebuildFeedBots();
      }
      void this.feedStore.loadFeedBots(hostId, true);
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId);
      const existingCatalog = this.hostCatalogs.get(hostId);
      if (this.service && (!existingCatalog || existingCatalog.length === 0 || this.hydratedFromCache)) {
        void this.service.refresh(hostId).catch(() => {});
      }
      if (!this.hostUiMap.has(hostId)) {
        void this.catalogStore.loadHostMetadata(hostId);
      }
      this.usageStore.onHostConnected(hostId, this.activeTab === 3);
    } else if (state === 'disconnected' || state === 'auth-failed') {
      this.usageStore.onHostDisconnected(hostId);
      if (!this.hostOfflineSince.has(hostId)) {
        this.hostOfflineSince.set(hostId, Date.now());
      }
      this.feedStore.accessRequestsByHost.delete(hostId);
      const cachedBots = this.hostBotsByHost.get(hostId);
      if (cachedBots && cachedBots.length > 0) {
        const dimmed: HomeRow[] = cachedBots.map((row: HomeRow): HomeRow => ({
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
          state: 'inactive',
          dot: 'inactive',
          botSession: row.botSession,
          uploadBotId: row.uploadBotId,
          avatarVersion: row.avatarVersion,
          avatarUri: row.avatarUri,
          mascot: row.mascot,
          avatarColor: row.avatarColor,
          avatarText: row.avatarText,
          paused: row.paused,
          botAgent: row.botAgent,
          needsYou: 0,
          unread: false,
          asking: false,
          offline: true,
          activityAt: row.activityAt
        }));
        this.hostBotsByHost.set(hostId, dimmed);
        this.feedStore.rebuildFeedBots();
      }
      if (this.sessionStore.getWorkerHost() === hostId) {
        this.sessionStore.stopWorkerCards();
      }
    }
    this.catalogStore.refreshCurrentCatalog();
    this.refreshActiveFeed();
    this.refreshAgentCatalog();
    this.refreshWorkspacesTab();
    if (this.activeTab === 1) {
      this.catalog = this.botsCatalog();
    }
    if (this.currentHost?.id === hostId) {
      this.catalogStore.setCurrentHostConnectionState(state);
      if (state === 'connected') {
        this.bannerMessage = '';
        this.bannerIsError = false;
      }
    }
    this.scheduleLiveSync();
    void this.feedStore.syncFormWidgetStatus(true);
    this.notify('home');
  }

  private stopLiveSyncTimer(): void {
    if (this.liveSyncTimer !== -1) {
      clearTimeout(this.liveSyncTimer);
      this.liveSyncTimer = -1;
    }
  }

  private shouldFallbackSyncActiveBot(): boolean {
    const activeHostId = this.botDetailStore.activeBotHostId;
    const activeBotId = this.botDetailStore.activeBotId;
    return activeHostId.length > 0 &&
      activeBotId.length > 0 &&
      this.connectedIds.includes(activeHostId) &&
      this.service !== null &&
      !this.service.isClientEventsReady(activeHostId);
  }

  private scheduleLiveSync(): void {
    this.stopLiveSyncTimer();
    const allowNavFallback = this.currentNavDepth > 0 && this.shouldFallbackSyncActiveBot();
    if (
      isDemoModeEffective(this.settingsState.demoModeEnabled) ||
      !this.appInForeground ||
      (this.currentNavDepth > 0 && !allowNavFallback) ||
      this.connectedIds.length === 0 ||
      !this.service
    ) {
      return;
    }
    const intervalMs = (allowNavFallback || this.feedStore.hasActiveOrPendingWork())
      ? LIVE_SYNC_ACTIVE_MS
      : LIVE_SYNC_IDLE_MS;
    this.liveSyncTimer = setTimeout(() => {
      this.liveSyncTimer = -1;
      void this.runLiveSyncTick();
    }, intervalMs);
  }

  private async runLiveSyncTick(): Promise<void> {
    const allowNavFallback = this.currentNavDepth > 0 && this.shouldFallbackSyncActiveBot();
    if (
      isDemoModeEffective(this.settingsState.demoModeEnabled) ||
      !this.appInForeground ||
      (this.currentNavDepth > 0 && !allowNavFallback) ||
      this.connectedIds.length === 0 ||
      !this.service
    ) {
      return;
    }
    if (allowNavFallback) {
      this.botDetailStore.refreshActiveBotDetailIfMatching(this.botDetailStore.activeBotHostId);
    } else {
      await this.reconcileConnectedHosts();
    }
    this.scheduleLiveSync();
  }

  private async reconcileConnectedHosts(): Promise<void> {
    if (
      isDemoModeEffective(this.settingsState.demoModeEnabled) ||
      !this.service ||
      this.liveSyncInFlight ||
      this.connectedIds.length === 0
    ) {
      return;
    }
    this.liveSyncInFlight = true;
    try {
      const targets = this.connectedIds.slice();
      await Promise.allSettled(
        targets.map(async (hostId: string) => {
          if (!this.service) {
            return;
          }
          await Promise.allSettled([
            this.service.refresh(hostId),
            this.feedStore.loadFeedBots(hostId, true)
          ]);
        })
      );
      if (this.botDetailStore.activeBotHostId && targets.includes(this.botDetailStore.activeBotHostId)) {
        this.botDetailStore.refreshActiveBotDetailIfMatching(this.botDetailStore.activeBotHostId);
      }
      if (!this.feedStore.isFeedRefreshInFlight()) {
        await this.refreshFeed(false, true);
      }
    } finally {
      this.liveSyncInFlight = false;
    }
  }

  private handleBotsChangedEvent(hostId: string, notice: BotChangeNotice): void {
    const kinds = notice.kinds;
    const hasItemsOrWorkers = notice.allKinds || kinds.includes('items') || kinds.includes('workers');
    const hasBotCore = notice.allKinds ||
      kinds.includes('bot') ||
      kinds.includes('chats') ||
      kinds.includes('status') ||
      kinds.includes('settings');
    const hasAutomations = notice.allKinds || kinds.includes('automations');
    const hasAccess = notice.allKinds || kinds.includes('access');
    const botFilter = notice.allBots ? undefined : notice.botIds;

    if (hasItemsOrWorkers) {
      this.feedStore.invalidateBotFeedStrips(hostId, botFilter);
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId, botFilter);
      void this.feedStore.loadFeedBots(hostId, true).then(() => {
        if (!this.feedStore.isFeedRefreshInFlight()) {
          void this.feedStore.refreshFeed(false, true);
        }
      });
    } else if (hasBotCore) {
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId, botFilter);
      void this.feedStore.loadFeedBots(hostId, true).then(() => {
        if (!this.feedStore.isFeedRefreshInFlight()) {
          void this.feedStore.refreshFeed(false, true);
        }
      });
    }

    if (hasAutomations) {
      this.botDetailStore.refreshActiveBotAutomationsIfMatching(hostId, botFilter);
      if (this.tasksStore.taskHost === hostId) {
        void this.tasksStore.loadTasksForCurrentFilter(false);
      }
    }

    if (hasAccess && !hasItemsOrWorkers && !hasBotCore) {
      if (!this.feedStore.isFeedRefreshInFlight()) {
        void this.feedStore.refreshFeed(false, true);
      }
    }
  }

  private async handleHostActivitySignal(hostId: string): Promise<void> {
    if (!this.service || !this.connectedIds.includes(hostId)) {
      return;
    }
    if (this.activityRefreshInFlight.has(hostId)) {
      return;
    }
    this.activityRefreshInFlight.add(hostId);
    try {
      await Promise.allSettled([
        this.service.refresh(hostId),
        this.feedStore.loadFeedBots(hostId, true)
      ]);
      this.botDetailStore.refreshActiveBotDetailIfMatching(hostId);
      if (!this.feedStore.isFeedRefreshInFlight()) {
        await this.refreshFeed(false, true);
      }
      this.scheduleLiveSync();
    } finally {
      this.activityRefreshInFlight.delete(hostId);
    }
  }

  dispose(): void {
    this.sessionStore.dispose();
    this.feedStore.dispose();
    this.usageStore.dispose();
    this.stopLiveSyncTimer();
    if (this.unsubscribeLifecycle) {
      this.unsubscribeLifecycle();
      this.unsubscribeLifecycle = null;
    }
    this.calmConnectionTracker.dispose();
    this.catalogStore.dispose();
    notificationRoutes.listener = null;
    if (this.unsubscribeDeepLink) {
      this.unsubscribeDeepLink();
      this.unsubscribeDeepLink = null;
    }
    if (this.unsubscribeLocaleChange) {
      this.unsubscribeLocaleChange();
      this.unsubscribeLocaleChange = null;
    }
    if (activeWidgetActionStore === this) {
      activeWidgetActionStore = null;
    }
    this.kits?.setWidgetRefreshHandler(null);
    this.service?.closeAll();
  }

  // -------------------------------------------------------------------------
  // Settings delegation
  // -------------------------------------------------------------------------
  completeOnboarding(): void {
    this.settingsState.completeOnboarding();
  }

  setThemeIndex(index: number): void {
    this.settingsState.setThemeIndex(index);
  }

  async changeLanguage(locale: string): Promise<void> {
    await this.settingsState.applyLanguageChange(locale);
    this.reprojectAllOnLocaleChange();
  }

  setTerminalFont(size: number): void {
    this.settingsState.setTerminalFont(size);
  }

  setTerminalFontFamily(family: string): void {
    this.settingsState.setTerminalFontFamily(family);
  }

  setSmartRail(enabled: boolean): void {
    this.settingsState.setSmartRail(enabled);
  }

  toggleHiddenKey(keyId: string, show: boolean): void {
    this.settingsState.toggleHiddenKey(keyId, show);
  }

  addCustomTerminalKey(label: string, sequence: string, enter: boolean): void {
    this.settingsState.addCustomTerminalKey(label, sequence, enter);
  }

  removeCustomTerminalKey(id: string): void {
    this.settingsState.removeCustomTerminalKey(id);
  }

  setSplitLayout(layout: string): void {
    this.settingsState.setSplitLayout(layout);
  }

  setKeepScreenOn(enabled: boolean): void {
    this.settingsState.setKeepScreenOn(enabled);
  }

  setHapticsEnabled(enabled: boolean): void {
    this.settingsState.setHapticsEnabled(enabled);
  }

  setBiometricGuardEnabled(enabled: boolean): void {
    this.settingsState.setBiometricGuardEnabled(enabled);
  }

  setLiveViewEnabled(enabled: boolean): void {
    this.settingsState.setLiveViewEnabled(enabled);
  }

  setDiagnosticLogsEnabled(enabled: boolean): void {
    this.settingsState.setDiagnosticLogsEnabled(enabled);
  }

  async refreshLiveViewSupport(): Promise<boolean> {
    return await this.settingsState.refreshLiveViewSupport();
  }

  setNotifyOnlyWhenDesktopAway(enabled: boolean): void {
    this.settingsState.setNotifyOnlyWhenDesktopAway(enabled);
  }

  setNotifyOnlyWhenAgentNeedsInput(enabled: boolean): void {
    this.settingsState.setNotifyOnlyWhenAgentNeedsInput(enabled);
  }

  setNotifySuppressWhileViewing(enabled: boolean): void {
    this.settingsState.setNotifySuppressWhileViewing(enabled);
  }

  setNotifySound(enabled: boolean): void {
    this.settingsState.setNotifySound(enabled);
  }

  async setNotificationsEnabled(enabled: boolean): Promise<boolean> {
    if (!enabled) {
      this.settingsState.setNotificationsEnabledState(false);
      return false;
    }
    const granted = (this.context && this.service)
      ? await this.service.notifications.requestPermission(this.context)
      : false;
    this.settingsState.setNotificationsEnabledState(granted);
    return granted;
  }

  async requireBiometricIfEnabled(title: string, reason: string): Promise<boolean> {
    return await this.settingsState.requireBiometricIfEnabled(title, reason);
  }

  applyTheme(): void {
    this.settingsState.applyTheme();
  }

  // -------------------------------------------------------------------------
  // Tab Navigation, Sidebar, Filters & Catalog delegation
  // -------------------------------------------------------------------------
  isSidebarVisibleTab(tabIndex?: number): boolean {
    return this.catalogStore.isSidebarVisibleTab(tabIndex);
  }

  setActiveTab(index: number): void {
    const safeIdx = Math.max(0, Math.min(4, index));
    if (this.activeTab === safeIdx) {
      return;
    }
    this.activeTab = safeIdx;
    this.bannerMessage = '';
    this.bannerIsError = false;
    if (!this.isSidebarVisibleTab(safeIdx) && this.catalogStore.deviceSidebarOpen) {
      this.catalogStore.deviceSidebarOpen = false;
      void this.kits?.settings.patch({ deviceSidebarOpen: false });
    }
    this.notifyImmediate('home');
    setTimeout(() => {
      if (this.activeTab !== safeIdx) {
        return;
      }
      if (safeIdx === 0) {
        void this.refreshFeed();
      } else if (safeIdx === 1 || safeIdx === 2) {
        void this.loadCatalog();
      } else if (safeIdx === 3) {
        this.usageStore.ensureActiveUsage();
      }
    }, 32);
  }

  toggleDeviceSidebar(): void {
    this.catalogStore.toggleDeviceSidebar();
  }

  setDeviceSidebarOpen(open: boolean): void {
    this.catalogStore.setDeviceSidebarOpen(open);
  }

  onlineDeviceCount(): number {
    return this.catalogStore.onlineDeviceCount();
  }

  totalNeedsYouCount(): number {
    return this.feedStore.totalNeedsYouCount();
  }

  selectDevice(hostId: string): void {
    this.catalogStore.selectDevice(hostId);
  }

  openAddDeviceByCode(code: string): boolean {
    return this.catalogStore.openAddDeviceByCode(code);
  }

  openPairingSheet(): void {
    this.catalogStore.openPairingSheet();
  }

  setFeedFilter(filter: FeedFilterPreference): void {
    this.feedStore.setFeedFilter(filter);
  }

  setFeedSearchQuery(query: string): void {
    this.feedStore.setFeedSearchQuery(query);
  }

  resetFeedFilters(): void {
    this.feedStore.resetFeedFilters();
  }

  activeFeedFilterCount(): number {
    return this.feedStore.activeFeedFilterCount();
  }

  setBotQuery(query: string): void {
    this.catalogStore.setBotQuery(query);
  }

  setBotsFilter(filter: BotsFilterPreference): void {
    this.catalogStore.setBotsFilter(filter);
  }

  resetBotFilters(): void {
    this.catalogStore.resetBotFilters();
  }

  activeBotsFilterCount(): number {
    return this.catalogStore.activeBotsFilterCount();
  }

  setAgentQuery(query: string): void {
    this.catalogStore.setAgentQuery(query);
  }

  setAgentsFilter(filter: AgentsFilterPreference): void {
    this.catalogStore.setAgentsFilter(filter);
  }

  setAgentGroupBy(groupBy: AgentGroupByPreference): void {
    this.catalogStore.setAgentGroupBy(groupBy);
  }

  setAgentShowWorkers(show: boolean): void {
    this.catalogStore.setAgentShowWorkers(show);
  }

  setAgentUnreadOnly(unreadOnly: boolean): void {
    this.catalogStore.setAgentUnreadOnly(unreadOnly);
  }

  resetAgentFilters(): void {
    this.catalogStore.resetAgentFilters();
  }

  activeAgentFilterCount(): number {
    return this.catalogStore.activeAgentFilterCount();
  }

  setWorkspacesGroupBy(groupBy: WorkspacesGroupBy): void {
    this.catalogStore.setWorkspacesGroupBy(groupBy);
  }

  setWorkspacesOnlyActive(onlyActive: boolean): void {
    this.catalogStore.setWorkspacesOnlyActive(onlyActive);
  }

  setWorkspacesHideFolders(hideFolders: boolean): void {
    this.catalogStore.setWorkspacesHideFolders(hideFolders);
  }

  setWorkspacesSearchQuery(query: string): void {
    this.catalogStore.setWorkspacesSearchQuery(query);
  }

  resetWorkspacesFilters(): void {
    this.catalogStore.resetWorkspacesFilters();
  }

  activeWorkspacesFilterCount(): number {
    return this.catalogStore.activeWorkspacesFilterCount();
  }

  setTasksProvider(provider: TasksProvider): void {
    this.tasksStore.setTasksProvider(provider);
  }

  setTasksSearchQuery(query: string): void {
    this.tasksStore.setTasksSearchQuery(query);
  }

  setTasksFilter(patch: TasksFilterPatch, reload: boolean = true): void {
    this.tasksStore.setTasksFilter(patch, reload);
  }

  resetTasksFilters(): void {
    this.tasksStore.resetTasksFilters();
  }

  activeTasksFilterCount(): number {
    return this.tasksStore.activeTasksFilterCount();
  }

  setDevicesQuery(query: string): void {
    this.catalogStore.setDevicesQuery(query);
  }

  getSearchQueryForTab(tabIndex: number): string {
    if (tabIndex === 0) {
      return this.feedFilterState.searchQuery;
    }
    if (tabIndex === 1) {
      return this.botQuery;
    }
    if (tabIndex === 2) {
      return this.agentQuery;
    }
    if (tabIndex === 3) {
      return '';
    }
    if (tabIndex === 4) {
      return this.devicesQuery;
    }
    return '';
  }

  setSearchQueryForTab(tabIndex: number, query: string): void {
    if (tabIndex === 0) {
      this.setFeedSearchQuery(query);
    } else if (tabIndex === 1) {
      this.setBotQuery(query);
    } else if (tabIndex === 2) {
      this.setAgentQuery(query);
    } else if (tabIndex === 3) {
      return;
    } else if (tabIndex === 4) {
      this.setDevicesQuery(query);
    }
  }

  activeFilterCountForTab(tabIndex: number): number {
    if (tabIndex === 0) {
      return this.activeFeedFilterCount();
    }
    if (tabIndex === 1) {
      return this.activeBotsFilterCount();
    }
    if (tabIndex === 2) {
      return this.activeAgentFilterCount();
    }
    if (tabIndex === 3) {
      return 0;
    }
    return 0;
  }

  setCatalogHost(hostId: string): void {
    this.catalogStore.setCatalogHost(hostId);
  }

  toggleCoordinatorExpanded(key: string): void {
    this.catalogStore.toggleCoordinatorExpanded(key);
  }

  isCoordinatorExpanded(key: string): boolean {
    return this.catalogStore.isCoordinatorExpanded(key);
  }

  allFeedCatalogs(): FeedCatalog[] {
    return this.catalogStore.allFeedCatalogs();
  }

  recomputeBadgeCounts(): void {
    this.feedStore.recomputeBadgeCounts();
  }

  rebuildFeedItems(): void {
    this.feedStore.rebuildFeedItems();
  }

  refreshActiveFeed(): void {
    this.feedStore.refreshActiveFeed();
  }

  isFeedRefreshInFlight(): boolean {
    return this.feedStore.isFeedRefreshInFlight();
  }

  async refreshFeed(refreshHosts: boolean = false, silent: boolean = false): Promise<void> {
    await this.feedStore.refreshFeed(refreshHosts, silent);
  }

  toggleFeedQuestionOption(item: FeedItemModel, optionId: string): void {
    this.feedStore.toggleFeedQuestionOption(item, optionId);
  }

  async executeFeedQuickAction(
    item: FeedItemModel,
    option: FeedQuickActionOption,
    customText?: string
  ): Promise<boolean> {
    return await this.feedStore.executeFeedQuickAction(item, option, customText);
  }

  async replyFeedCustomText(item: FeedItemModel, text: string): Promise<boolean> {
    return await this.feedStore.replyFeedCustomText(item, text);
  }

  async openFeedItem(item: FeedItemModel): Promise<boolean> {
    if (item.sourceKind === 'bot' && item.hostId && item.botId) {
      await this.openBotDetail(item.hostId, item.botId);
      this.openRoute({ kind: 'bot-detail', hostId: item.hostId, botId: item.botId });
      return true;
    }
    if (item.sourceKind === 'bot-access') {
      return false;
    }
    if (!item.row.botId) {
      this.clearActiveBotState();
    }
    const opened = await this.openCatalogRow(item.row);
    if (opened) {
      this.openRoute({
        kind: 'session',
        hostId: this.currentHost?.id ?? '',
        worktreeId: this.selectedWorkspace,
        sessionKey: this.currentSession?.id ?? ''
      });
    }
    return opened;
  }

  async loadFeedBots(hostId: string, force: boolean = false): Promise<void> {
    await this.feedStore.loadFeedBots(hostId, force);
  }

  botsCatalog(): HomeRow[] {
    return this.catalogStore.botsCatalog();
  }

  botsGroupedByComputer(): BotComputerGroup[] {
    return this.catalogStore.botsGroupedByComputer();
  }

  worktreeSummary(hostId: string): string {
    return this.catalogStore.worktreeSummary(hostId);
  }

  machineLine(host: PairedHost): string {
    return this.catalogStore.machineLine(host);
  }

  hostNeedsYouCount(hostId: string): number {
    return this.catalogStore.hostNeedsYouCount(hostId);
  }

  hostSummary(host: PairedHost): HostSummary {
    return this.catalogStore.hostSummary(host);
  }

  async loadCatalog(): Promise<void> {
    await this.catalogStore.loadCatalog(() => this.refreshFeed());
  }

  async refreshAllHosts(): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      this.applyDemoShowcaseIfEffective();
      this.notify('home');
      return;
    }
    if (!this.service) {
      return;
    }
    await Promise.allSettled(
      this.hosts.map((host: PairedHost) => this.service!.openHost(host))
    );
    if (this.activeTab === 0) {
      await Promise.allSettled(
        this.hosts
          .filter((host: PairedHost) => this.connectedIds.includes(host.id))
          .map((host: PairedHost) => this.loadFeedBots(host.id, true))
      );
      this.refreshActiveFeed();
      await this.refreshFeed();
    } else if (this.activeTab === 3) {
      await this.usageStore.refreshUsage();
    } else if (this.activeTab !== 4) {
      await this.loadCatalog();
    }
    this.scheduleLiveSync();
    void this.feedStore.syncFormWidgetStatus(true);
    this.notify('home');
  }

  agentCatalog(id?: string): HomeRow[] {
    return this.catalogStore.agentCatalog(id);
  }

  refreshAgentCatalog(): void {
    this.catalogStore.refreshAgentCatalog();
  }

  visibleCatalog(): HomeRow[] {
    return this.catalogStore.visibleCatalog();
  }

  idleCount(): number {
    return this.catalogStore.idleCount();
  }

  groupName(group: string): string {
    return this.catalogStore.groupName(group);
  }

  // -------------------------------------------------------------------------
  // Agent & Host Actions
  // -------------------------------------------------------------------------
  async markAgentRead(hostId: string, key: string, unread: boolean): Promise<boolean> {
    return await this.feedStore.markAgentRead(hostId, key, unread);
  }

  async markBotRead(hostId: string, botId: string, paneKey: string = ''): Promise<boolean> {
    return await this.feedStore.markBotRead(hostId, botId, paneKey);
  }

  async markAllAgentsRead(): Promise<boolean> {
    return await this.feedStore.markAllAgentsRead();
  }

  async clearFinishedAgent(hostId: string, key: string): Promise<boolean> {
    return await this.feedStore.clearFinishedAgent(hostId, key);
  }

  async clearAllFinishedAgents(): Promise<boolean> {
    return await this.feedStore.clearAllFinishedAgents();
  }

  disconnectHost(hostId: string): void {
    this.catalogStore.disconnectHost(hostId);
  }

  async reconnectHost(hostId: string): Promise<void> {
    await this.catalogStore.reconnectHost(hostId, (hosts: PairedHost[]) => {
      this.sessionStore.hydrateHostClientIds(hosts);
    });
  }

  // -------------------------------------------------------------------------
  // Bot Detail delegation
  // -------------------------------------------------------------------------
  clearActiveBotState(): void {
    this.botDetailStore.clearActiveBotState();
  }

  async openBotDetail(hostId: string, botId: string): Promise<void> {
    await this.botDetailStore.openBotDetail(hostId, botId);
  }

  async loadBotDetail(hostId: string, botId: string, silent: boolean = false): Promise<void> {
    await this.botDetailStore.loadBotDetail(hostId, botId, silent);
  }

  openSessionTabs(): SessionTab[] {
    return this.sessionStore.openSessionTabs();
  }

  openTabCount(): number {
    return this.sessionStore.openTabCount();
  }

  activeBotChats(): BotChatEntry[] {
    return this.botDetailStore.activeBotChats();
  }

  isBotChatsExpanded(hostId: string, botId: string): boolean {
    return this.botDetailStore.isBotChatsExpanded(hostId, botId);
  }

  isBotChatsLoading(hostId: string, botId: string): boolean {
    return this.botDetailStore.isBotChatsLoading(hostId, botId);
  }

  isBotChatsUnsupported(hostId: string, botId: string): boolean {
    return this.botDetailStore.isBotChatsUnsupported(hostId, botId);
  }

  cachedBotChats(hostId: string, botId: string): BotChatEntry[] {
    return this.botDetailStore.cachedBotChats(hostId, botId);
  }

  toggleBotChatsExpanded(hostId: string, botId: string): void {
    this.botDetailStore.toggleBotChatsExpanded(hostId, botId);
  }

  async refreshExpandedBotChats(): Promise<void> {
    await this.botDetailStore.refreshExpandedBotChats();
  }

  activeBotTabCount(fallbackSessionId?: string): number {
    return this.sessionStore.activeBotTabCount(fallbackSessionId);
  }

  activeBotItems(): BotItemEntry[] {
    return this.botDetailStore.activeBotItems();
  }

  activeBotItemsCount(): number {
    return this.botDetailStore.activeBotItemsCount();
  }

  needsYouBotItemsCount(): number {
    return this.botDetailStore.needsYouBotItemsCount();
  }

  async loadBotAutomations(hostId: string, botId: string): Promise<BotAutomationEntry[]> {
    return await this.botDetailStore.loadBotAutomations(hostId, botId);
  }

  async toggleBotAutomation(
    hostId: string,
    botId: string,
    automationId: string,
    enabled: boolean
  ): Promise<boolean> {
    return await this.botDetailStore.toggleBotAutomation(hostId, botId, automationId, enabled);
  }

  async runBotAutomationNow(hostId: string, automationId: string): Promise<boolean> {
    return await this.botDetailStore.runBotAutomationNow(hostId, automationId);
  }

  async openBotFiles(hostId: string, botId: string): Promise<boolean> {
    return await this.botDetailStore.openBotFiles(hostId, botId);
  }

  async respondBotItem(
    hostId: string,
    botId: string,
    itemId: string,
    action: string,
    reply?: string,
    extra?: BotItemRespondExtra
  ): Promise<boolean> {
    return await this.botDetailStore.respondBotItem(hostId, botId, itemId, action, reply, extra);
  }

  optimisticallyMarkItemAnswered(
    hostId: string,
    botId: string,
    itemUid: string,
    updatedAt: number,
    othersLastEventId: string
  ): void {
    this.botDetailStore.optimisticallyMarkItemAnswered(hostId, botId, itemUid, updatedAt, othersLastEventId);
  }

  async createBot(hostId: string, input: CreateBotInput): Promise<HomeRow | null> {
    return await this.botDetailStore.createBot(hostId, input);
  }

  async updateBotSettings(
    hostId: string,
    botId: string,
    patch: BotSettingsPatch
  ): Promise<boolean> {
    return await this.botDetailStore.updateBotSettings(hostId, botId, patch);
  }

  async toggleBotActive(hostId: string, botId: string, active: boolean): Promise<boolean> {
    return await this.botDetailStore.toggleBotActive(hostId, botId, active);
  }

  async deleteBot(hostId: string, botId: string): Promise<boolean> {
    return await this.botDetailStore.deleteBot(hostId, botId);
  }

  // -------------------------------------------------------------------------
  // Pairing & Host/Workspaces delegation
  // -------------------------------------------------------------------------
  acceptPairingCode(code: string): boolean {
    return this.catalogStore.acceptPairingCode(code);
  }

  async confirmPair(): Promise<PairedHost | null> {
    return await this.catalogStore.confirmPair((hosts: PairedHost[]) => {
      this.sessionStore.hydrateHostClientIds(hosts);
    });
  }

  async openHost(host: PairedHost): Promise<void> {
    await this.catalogStore.openHost(host, (hosts: PairedHost[]) => {
      this.sessionStore.hydrateHostClientIds(hosts);
    });
  }

  async refreshCurrentHost(): Promise<void> {
    await this.catalogStore.refreshCurrentHost();
  }

  async loadHostMetadata(hostId: string): Promise<void> {
    await this.catalogStore.loadHostMetadata(hostId);
  }

  enabledAgentsForHost(hostId: string): ChatAgent[] {
    return this.catalogStore.enabledAgentsForHost(hostId);
  }

  defaultAgentForHost(hostId: string): string {
    return this.catalogStore.defaultAgentForHost(hostId);
  }

  canAgentUseChat(hostId: string, agentId: string): boolean {
    return this.catalogStore.canAgentUseChat(hostId, agentId);
  }

  refreshWorkspacesTab(): void {
    this.catalogStore.refreshWorkspacesTab();
  }

  async loadReposForHost(hostId: string, forceRefresh: boolean = false): Promise<RepoCatalogOption[]> {
    return await this.catalogStore.loadReposForHost(hostId, forceRefresh);
  }

  suggestWorkspaceName(hostId: string, repoId: string = ''): string {
    return this.catalogStore.suggestWorkspaceName(hostId, repoId);
  }

  async loadRepoHooksSummary(
    hostId: string,
    repoId: string,
    baseBranch?: string
  ): Promise<RepoHooksSummary> {
    return await this.catalogStore.loadRepoHooksSummary(hostId, repoId, baseBranch);
  }

  async createWorkspace(req: WorkspaceCreateRequest): Promise<WorkspaceCreateOutcome | null> {
    return await this.catalogStore.createWorkspace(req);
  }

  async createAgentSession(req: AgentSessionCreateRequest): Promise<boolean> {
    return await this.sessionStore.createAgentSession(req);
  }

  async openWorkspaceCard(
    hostId: string,
    workspaceId: string,
    pane: string = '',
    executionHost?: string,
    onEmpty?: (workspace: Workspace) => void
  ): Promise<boolean> {
    const host = this.hosts.find((h: PairedHost) => h.id === hostId);
    if (!host) {
      return false;
    }
    await this.openHost(host);
    return this.currentHost?.id === hostId && await this.openCardPane(workspaceId, pane, executionHost, onEmpty);
  }

  async setWorkspacePinned(
    hostId: string,
    worktreeId: string,
    pinned: boolean,
    executionHost?: string
  ): Promise<boolean> {
    return await this.catalogStore.setWorkspacePinned(hostId, worktreeId, pinned, executionHost);
  }

  async archiveWorkspace(
    hostId: string,
    worktreeId: string,
    executionHost?: string
  ): Promise<boolean> {
    return await this.catalogStore.archiveWorkspace(hostId, worktreeId, executionHost);
  }

  async loadCardSettings(hostId: string): Promise<void> {
    await this.catalogStore.loadCardSettings(hostId);
  }

  updateComputerCards(): void {
    this.catalogStore.updateComputerCards();
  }

  hostBots(): HomeRow[] {
    return this.catalogStore.hostBots();
  }

  hostPath(hostId: string): ConnectionPath | null {
    return this.catalogStore.hostPath(hostId);
  }

  async suggestedVpn(hostId: string): Promise<string[]> {
    return await this.catalogStore.suggestedVpn(hostId);
  }

  async verifyVpn(hostId: string, endpoint: string): Promise<boolean> {
    return await this.catalogStore.verifyVpn(hostId, endpoint);
  }

  async clearVpnEndpoint(hostId: string): Promise<void> {
    await this.catalogStore.clearVpnEndpoint(hostId);
  }

  async setConnectionPreference(hostId: string, pref: ConnectionPreference): Promise<void> {
    await this.catalogStore.setConnectionPreference(hostId, pref);
  }

  chatWorkspaces(): Workspace[] {
    return this.catalogStore.chatWorkspaces();
  }

  async removeHost(host: PairedHost): Promise<boolean> {
    return await this.catalogStore.removeHost(host);
  }

  // -------------------------------------------------------------------------
  // Session & Chat delegation
  // -------------------------------------------------------------------------
  async openCardPane(
    workspaceId: string,
    pane: string,
    executionHost?: string,
    onEmpty?: (workspace: Workspace) => void
  ): Promise<boolean> {
    return await this.sessionStore.openCardPane(workspaceId, pane, executionHost, onEmpty);
  }

  async openCatalogRow(row: HomeRow): Promise<boolean> {
    return await this.sessionStore.openCatalogRow(row);
  }

  async createChat(workspaceId: string, agentIndex: number): Promise<boolean> {
    return await this.sessionStore.createChat(workspaceId, agentIndex);
  }

  async createChatByAgentId(workspaceId: string, agentId: string): Promise<boolean> {
    return await this.sessionStore.createChatByAgentId(workspaceId, agentId);
  }

  async createTerminalTab(workspaceId: string): Promise<boolean> {
    return await this.sessionStore.createTerminalTab(workspaceId);
  }

  async createBrowserTab(workspaceId: string, url: string = 'http://localhost:3000'): Promise<boolean> {
    return await this.sessionStore.createBrowserTab(workspaceId, url);
  }

  async createMarkdownNoteTab(workspaceId: string, title?: string): Promise<boolean> {
    return await this.sessionStore.createMarkdownNoteTab(workspaceId, title);
  }

  async resetBotHomeChat(hostId: string, botId: string): Promise<boolean> {
    return await this.sessionStore.resetBotHomeChat(hostId, botId);
  }

  async createBotSideChat(hostId: string, botId: string, peerBotId?: string): Promise<boolean> {
    return await this.sessionStore.createBotSideChat(hostId, botId, peerBotId);
  }

  async closeWorkspaceTab(hostId: string, worktreeId: string, tab: SessionTab): Promise<boolean> {
    return await this.sessionStore.closeWorkspaceTab(hostId, worktreeId, tab);
  }

  async closeBotChatTab(hostId: string, botId: string, chatId: string): Promise<boolean> {
    return await this.sessionStore.closeBotChatTab(hostId, botId, chatId);
  }

  get stagedTargetSelection(): SessionTargetSelection | null {
    return this.sessionStore.stagedTargetSelection;
  }

  get queuedMessages(): QueuedChatMessageItem[] {
    return this.sessionStore.queuedMessages;
  }

  get queuePause(): MobileStructuredChatQueuePause | null {
    return this.sessionStore.queuePause;
  }

  get nextQueuedMessageId(): string {
    return this.sessionStore.nextQueuedMessageId;
  }

  get promptSuggestion(): MobileStructuredChatPromptSuggestion | null {
    return this.sessionStore.promptSuggestion;
  }

  get commandsVersion(): number {
    return this.sessionStore.commandsVersion;
  }

  get queueActionBusyId(): string {
    return this.sessionStore.queueActionBusyId;
  }

  canSendAllQueuedMessages(): boolean {
    return this.sessionStore.canSendAllQueuedMessages();
  }

  dismissPromptSuggestion(): void {
    this.sessionStore.dismissPromptSuggestion();
  }

  async removeQueuedMessage(messageId: string): Promise<boolean> {
    return await this.sessionStore.removeQueuedMessage(messageId);
  }

  async sendQueuedMessageNow(messageId: string): Promise<boolean> {
    return await this.sessionStore.sendQueuedMessageNow(messageId);
  }

  async sendAllQueuedMessages(): Promise<boolean> {
    return await this.sessionStore.sendAllQueuedMessages();
  }

  async resumeQueuedMessages(): Promise<boolean> {
    return await this.sessionStore.resumeQueuedMessages();
  }

  hostCapabilities(hostId?: string): string[] {
    return this.sessionStore.hostCapabilities(hostId);
  }

  hostSupportsRewind(hostId?: string): boolean {
    return this.sessionStore.hostSupportsRewind(hostId);
  }

  hostSupportsRewindFiles(hostId?: string): boolean {
    return this.sessionStore.hostSupportsRewindFiles(hostId);
  }

  hostSupportsFork(hostId?: string): boolean {
    return this.sessionStore.hostSupportsFork(hostId);
  }

  hostSupportsSwitchProvider(hostId?: string): boolean {
    return this.sessionStore.hostSupportsSwitchProvider(hostId);
  }

  hostSupportsThreadGoal(hostId?: string): boolean {
    return this.sessionStore.hostSupportsThreadGoal(hostId);
  }

  hostSupportsModelRelist(hostId?: string): boolean {
    return this.sessionStore.hostSupportsModelRelist(hostId);
  }

  async loadSessionOptions(
    hostId: string,
    sessionId: string,
    relistModels: boolean = false
  ): Promise<SessionOptionsState | null> {
    return await this.sessionStore.loadSessionOptions(hostId, sessionId, relistModels);
  }

  async updateSessionOption(
    hostId: string,
    sessionId: string,
    key: string,
    value: string | boolean
  ): Promise<boolean> {
    return await this.sessionStore.updateSessionOption(hostId, sessionId, key, value);
  }

  async compactSession(hostId: string, sessionId: string, instructions?: string): Promise<boolean> {
    return await this.sessionStore.compactSession(hostId, sessionId, instructions);
  }

  async setStagedTargetSelection(
    hostId: string,
    sessionId: string,
    target: SessionTargetSelection | null
  ): Promise<boolean> {
    return await this.sessionStore.setStagedTargetSelection(hostId, sessionId, target);
  }

  async probeRewindCheckpoint(
    hostId: string,
    sessionId: string,
    itemId: string
  ): Promise<RewindCheckpointAvailability> {
    return await this.sessionStore.probeRewindCheckpoint(hostId, sessionId, itemId);
  }

  async rewindSessionToItem(
    hostId: string,
    sessionId: string,
    itemId: string,
    restoreFiles?: boolean
  ): Promise<StructuredMutationOutcome> {
    return await this.sessionStore.rewindSessionToItem(hostId, sessionId, itemId, restoreFiles);
  }

  async forkStructuredChat(throughItemId?: string): Promise<boolean> {
    return await this.sessionStore.forkStructuredChat(throughItemId);
  }

  async updateThreadGoal(
    hostId: string,
    sessionId: string,
    kind: 'set' | 'status' | 'clear',
    objective?: string,
    status?: 'active' | 'paused'
  ): Promise<StructuredMutationOutcome> {
    return await this.sessionStore.updateThreadGoal(hostId, sessionId, kind, objective, status);
  }

  async findInCurrentChat(query: string, index?: number): Promise<SessionFindResult> {
    return await this.sessionStore.findInCurrentChat(query, index);
  }

  async listWorkspaceFilesAndSkills(hostId: string, worktreeId: string): Promise<string[]> {
    return await this.sessionStore.listWorkspaceFilesAndSkills(hostId, worktreeId);
  }

  prepareSession(session: SessionTab): void {
    this.sessionStore.prepareSession(session);
  }

  updateDraft(value: string): void {
    this.sessionStore.updateDraft(value);
  }

  startChat(): void {
    this.sessionStore.startChat();
  }

  async loadEarlierChat(): Promise<void> {
    await this.sessionStore.loadEarlierChat();
  }

  stopChat(): void {
    const hadSession = this.sessionStore.currentSession !== null;
    this.sessionStore.stopChat();
    if (hadSession) {
      void this.catalogStore.refreshConnectedHostsForAgents(true);
    }
  }

  async sendText(
    text: string,
    enter: boolean,
    attachments: PickedAttachment[] = []
  ): Promise<SendOutcome | null> {
    return await this.sessionStore.sendText(text, enter, attachments);
  }

  hostSupportsConversationStop(hostId?: string): boolean {
    return this.sessionStore.hostSupportsConversationStop(hostId);
  }

  async cancelActiveTurn(): Promise<boolean> {
    return await this.sessionStore.cancelActiveTurn();
  }

  async sendTerminalBytes(sequence: string): Promise<void> {
    await this.sessionStore.sendTerminalBytes(sequence);
  }

  async answerApprovalCard(card: ApprovalCard, choice: ApprovalChoice, feedback?: string): Promise<void> {
    await this.sessionStore.answerApprovalCard(card, choice, feedback);
  }

  async answerQuestionCard(card: QuestionCard, answers: QuestionAnswer[]): Promise<void> {
    await this.sessionStore.answerQuestionCard(card, answers);
  }

  activeVisualScopeKey(): string {
    return this.sessionStore.activeVisualScopeKey();
  }

  peekSessionVisual(
    file: string,
    sessionIdOverride?: string,
    hostIdOverride?: string,
    executionHostOverride?: string
  ): HarmonyVisualReadyResult | null {
    return this.sessionStore.peekSessionVisual(
      file,
      sessionIdOverride,
      hostIdOverride,
      executionHostOverride
    );
  }

  async readSessionVisual(
    file: string,
    forceRefresh: boolean = false,
    sessionIdOverride?: string,
    hostIdOverride?: string,
    executionHostOverride?: string
  ): Promise<HarmonyVisualReadResult> {
    return await this.sessionStore.readSessionVisual(
      file,
      forceRefresh,
      sessionIdOverride,
      hostIdOverride,
      executionHostOverride
    );
  }

  // -------------------------------------------------------------------------
  // Tasks delegation
  // -------------------------------------------------------------------------
  async hydrateTasksForHost(hostId: string): Promise<void> {
    await this.tasksStore.hydrateTasksForHost(hostId);
  }

  async loadTasksForCurrentFilter(resetPage: boolean = true): Promise<void> {
    await this.tasksStore.loadTasksForCurrentFilter(resetPage);
  }

  async loadMoreTasks(): Promise<void> {
    await this.tasksStore.loadMoreTasks();
  }

  async loadTaskDetail(item: TaskItemEntry): Promise<TaskDetailModel | null> {
    return await this.tasksStore.loadTaskDetail(item);
  }

  async addTaskComment(item: TaskItemEntry, body: string): Promise<boolean> {
    return await this.tasksStore.addTaskComment(item, body);
  }

  async createWorkspaceFromTask(
    item: TaskItemEntry,
    hostId: string,
    targetRepoId: string = '',
    setupDecision: SetupDecisionMode = 'inherit',
    agent: string = 'claude',
    workspaceName: string = ''
  ): Promise<WorkspaceCreateOutcome | null> {
    return await this.tasksStore.createWorkspaceFromTask(
      item,
      hostId,
      targetRepoId,
      setupDecision,
      agent,
      workspaceName
    );
  }

  async loadTasks(hostId: string, reloadRepos: boolean): Promise<void> {
    await this.tasksStore.loadTasks(hostId, reloadRepos);
  }

  // -------------------------------------------------------------------------
  // Notification & DeepLink routing
  // -------------------------------------------------------------------------
  private resolveNotificationSubject(
    hostId: string,
    worktreeId: string,
    paneKey: string,
    event: Record<string, Object>
  ): NotificationSubjectMeta | null {
    const eventBotId = typeof event['botId'] === 'string' ? (event['botId'] as string).trim() : '';
    const bots = this.feedStore.feedBots;
    let botFallback: HomeRow | null = null;
    for (let i = 0; i < bots.length; i++) {
      const row = bots[i];
      if (row.hostId && row.hostId !== hostId) {
        continue;
      }
      if ((eventBotId.length > 0 && row.botId === eventBotId) ||
        (paneKey.length > 0 && (row.pane === paneKey || row.botSession === paneKey))) {
        return {
          kind: 'bot',
          name: row.title || 'Bot',
          botId: row.botId,
          mascot: row.mascot,
          avatarColor: row.avatarColor,
          avatarUri: row.avatarUri,
          agentType: row.botAgent || row.agentType
        };
      }
      if (!botFallback && worktreeId.length > 0 && row.workspace === worktreeId) {
        botFallback = row;
      }
    }

    const agents = this.feedStore.feedAgents;
    let agentFallback: HomeRow | null = null;
    for (let i = 0; i < agents.length; i++) {
      const row = agents[i];
      if (row.hostId && row.hostId !== hostId) {
        continue;
      }
      if (paneKey.length > 0 && row.pane === paneKey) {
        return {
          kind: 'agent',
          name: row.title || 'Agent',
          agentType: row.agentType || row.botAgent
        };
      }
      if (!agentFallback && worktreeId.length > 0 && row.workspace === worktreeId) {
        agentFallback = row;
      }
    }

    if (botFallback) {
      return {
        kind: 'bot',
        name: botFallback.title || 'Bot',
        botId: botFallback.botId,
        mascot: botFallback.mascot,
        avatarColor: botFallback.avatarColor,
        avatarUri: botFallback.avatarUri,
        agentType: botFallback.botAgent || botFallback.agentType
      };
    }
    if (agentFallback) {
      return {
        kind: 'agent',
        name: agentFallback.title || 'Agent',
        agentType: agentFallback.agentType || agentFallback.botAgent
      };
    }
    return null;
  }

  private async dispatchNotificationReply(replyText: string): Promise<void> {
    const trimmed = replyText.trim();
    if (!trimmed) {
      return;
    }
    const outcome = await this.sendText(trimmed, true);
    const ok = outcome === 'accepted';
    this.setBanner(ok ? t('home.feed.replySent') : t('home.feed.replyFailed'), !ok);
  }

  async openNotificationRoute(route: NotificationRoute): Promise<void> {
    const host = this.hosts.find((item: PairedHost) => item.id === route.hostId);
    if (!host) {
      this.setBanner(t('platform.state.notificationHostRemoved'), true);
      return;
    }
    await this.openHost(host);
    if (route.botId) {
      await this.openBotDetail(host.id, route.botId);
      if (route.replyText) {
        const targetWorkspace = route.worktreeId || this.botDetailStore.activeBotRow?.workspace || '';
        const targetPane = route.paneKey || this.botDetailStore.activeBotRow?.pane || '';
        const opened = targetWorkspace ? await this.openCardPane(targetWorkspace, targetPane) : false;
        if (opened) {
          this.openRoute({
            kind: 'session',
            hostId: host.id,
            worktreeId: targetWorkspace,
            sessionKey: this.currentSession?.id ?? ''
          });
          await this.dispatchNotificationReply(route.replyText);
          return;
        }
        this.openRoute({ kind: 'bot-detail', hostId: host.id, botId: route.botId });
        this.setBanner(t('home.feed.replyFailed'), true);
        return;
      }
      this.openRoute({ kind: 'bot-detail', hostId: host.id, botId: route.botId });
      return;
    }
    this.openRoute({ kind: 'host', hostId: host.id });
    const workspace = this.workspaces.find((item: Workspace) => item.id === route.worktreeId);
    if (!workspace && !route.paneKey) {
      this.setBanner(t('platform.state.notificationWorkspaceMissing'), true);
      return;
    }
    const targetWorkspaceId = workspace ? workspace.id : route.worktreeId;
    const opened = targetWorkspaceId ? await this.openCardPane(targetWorkspaceId, route.paneKey ?? '') : false;
    if (opened) {
      this.openRoute({
        kind: 'session',
        hostId: host.id,
        worktreeId: targetWorkspaceId,
        sessionKey: this.currentSession?.id ?? ''
      });
      if (route.replyText) {
        await this.dispatchNotificationReply(route.replyText);
      }
    } else if (!workspace) {
      this.setBanner(t('platform.state.notificationWorkspaceMissing'), true);
    } else if (route.replyText) {
      this.setBanner(t('home.feed.replyFailed'), true);
    }
  }

  async cancelAgentTurnForWidget(hostId: string, worktreeId: string, paneKey: string): Promise<boolean> {
    const cleanHostId = hostId.trim();
    const cleanWorktreeId = worktreeId.trim();
    const cleanPaneKey = paneKey.trim();
    if (!cleanHostId || !cleanWorktreeId || !cleanPaneKey) {
      return false;
    }

    let cancelled = false;
    try {
      if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(cleanHostId)) {
        cancelled = true;
      } else if (this.service) {
        const execHost = this.catalogStore.resolveExecutionHostForWorkspace(cleanHostId, cleanWorktreeId);
        const client = this.service.scopedClient(cleanHostId, execHost);
        if (client.isAuthenticated()) {
          const tabs = await loadSessions(client, cleanWorktreeId);
          const matched = tabs.find((tab: SessionTab) => tab.paneKey === cleanPaneKey);
          if (matched && (matched.status === 'working' || matched.status === 'monitoring' ||
            matched.status === 'running' || matched.status === 'streaming')) {
            if (matched.terminal) {
              const result = await this.commands.sendApproval(
                client,
                matched.terminal,
                '\x1b',
                this.commands.getClientId(cleanHostId)
              );
              cancelled = result === 'accepted';
            } else if (matched.providerId) {
              const page = await readChat(client, matched);
              const supportsConversationStop = this.hostSupportsConversationStop(cleanHostId);
              if (page.fence >= 0 && (supportsConversationStop || page.runningTurnId)) {
                const outcome = await cancelChatTurn(
                  client,
                  matched.providerId,
                  page.fence,
                  supportsConversationStop ? undefined : page.runningTurnId
                );
                cancelled = outcome === 'accepted';
              }
            }
          }
        }
      }
      if (cancelled) {
        void this.feedStore.refreshActiveFeed();
      }
    } catch (error) {
      appLog.warn('OrcaWidget', `cancelAgentTurnForWidget failed: ${(error as Error).message}`);
    } finally {
      await this.feedStore.syncFormWidgetStatus(true);
    }
    return cancelled;
  }

  async handleDeepLink(target: DeepLinkTarget): Promise<void> {
    if (target.kind === 'pair' && target.pairCode) {
      this.pairingCode = target.pairCode;
      if (this.acceptPairingCode(target.pairCode)) {
        this.openRoute({ kind: 'confirm' });
      } else {
        this.openRoute({ kind: 'pair' });
      }
      return;
    }
    if (target.kind === 'settings') {
      this.openRoute({ kind: 'settings' });
      return;
    }
    if (target.kind === 'tasks') {
      const targetHostId = this.connectedIds[0] ?? '';
      if (targetHostId) {
        void this.loadTasks(targetHostId, true);
      }
      this.openRoute({ kind: 'tasks', hostId: targetHostId });
      return;
    }
    if (target.hostId) {
      const host = this.hosts.find((item: PairedHost) => item.id === target.hostId);
      if (host) {
        await this.openHost(host);
        this.openRoute({ kind: 'host', hostId: host.id });
        if (target.worktreeId) {
          const opened = await this.openCardPane(target.worktreeId, target.paneKey);
          if (opened) {
            this.openRoute({
              kind: 'session',
              hostId: host.id,
              worktreeId: target.worktreeId,
              sessionKey: this.currentSession?.id ?? ''
            });
          }
        }
      }
    }
  }
}

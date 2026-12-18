import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { AppStore, connectionStateLabel } from '../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../state/WindowMetricsState';
import {
  getWindowStorageString,
  setWindowStorageString,
  WINDOW_STORAGE_KEYS
} from '../state/WindowStorageKeys';
import { AppNavigator } from '../navigation/AppNavigator';
import { AppRouteCommand, BotDetailRouteParam, BotGroupRouteParam, BreakpointType, BrowserRouteParam, HostRouteParam, ROUTE_AUTOMATIONS, ROUTE_BOT_DETAIL, ROUTE_BOT_GROUP, ROUTE_BROWSER, ROUTE_CONFIRM, ROUTE_DETAIL_HOME, ROUTE_FILES, ROUTE_HOST, ROUTE_MCP, ROUTE_ONBOARDING, ROUTE_PAIR, ROUTE_SESSION, ROUTE_SETTINGS, ROUTE_SETTINGS_ABOUT, ROUTE_SETTINGS_APPEARANCE, ROUTE_SETTINGS_BROWSER, ROUTE_SETTINGS_CHAT, ROUTE_SETTINGS_DEFAULT_AGENT_VIEW, ROUTE_SETTINGS_DEMO_MODE, ROUTE_SETTINGS_DEVICES, ROUTE_SETTINGS_DIAGNOSTICS, ROUTE_SETTINGS_NOTIFICATIONS, ROUTE_SETTINGS_SECURITY, ROUTE_SETTINGS_TAILSCALE, ROUTE_SETTINGS_TERMINAL, ROUTE_SETTINGS_VOICE, ROUTE_SETTINGS_WORKSPACES, ROUTE_SOURCE_CONTROL, ROUTE_TASKS, SessionRouteParam, TasksRouteParam, WorkspaceToolParam } from '../navigation/Routes';
import { t } from '../i18n/harmony-i18n';
import { buildI18nParams } from '../state/SettingsState';
import { PairedHost } from '../persistence/host-store';
import { systemKits } from '../platform/system-kits-facade';
import { dismissHarmonySnackBar, showHarmonySnackBar, showToastMessage } from '../ui/Feedback';
import { OrcaGroupedCard, OrcaIconButton, OrcaPrimaryButton, OrcaSecondaryButton } from '../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../ui/OrcaTheme';
import { OrcaActivityGlyph, OrcaLiveState, normalizeOrcaLiveState } from '../ui/OrcaStatusIndicator';
import { StatusDot } from '../ui/StatusViews';
import { OnboardingScreen } from '../features/onboarding/OnboardingScreen';
import { HomeRow, relativePathInsideRoot } from '../mobile/orca-mobile';
import { resolveAgentIcon } from '../mobile/agent-icons';
import { FeedItemModel } from '../application/feed-action-service';
import { Workspace } from '../application/agent-catalog-service';
import { HomeScreen } from '../features/home/HomeScreen';
import { WorkspacesScreen } from '../features/home/WorkspacesScreen';
import { DeviceSidebar } from '../features/home/DeviceSidebar';
import { HostScreen } from '../features/hosts/HostScreen';
import { DevicesTabView } from '../features/hosts/DevicesTabView';
import { SessionScreen } from '../features/session/SessionScreen';
import { PairingScreen } from '../features/pairing/PairingScreen';
import { PairConfirmScreen } from '../features/pairing/PairConfirmScreen';
import { TasksScreen } from '../features/tasks/TasksScreen';
import { AutomationsScreen } from '../features/automations/AutomationsScreen';
import { BotDetailScreen } from '../features/bots/BotDetailScreen';
import { BotGroupRoomScreen } from '../features/bots/BotGroupRoomScreen';
import { SourceControlScreen } from '../features/source-control/SourceControlScreen';
import { FilesScreen } from '../features/files/FilesScreen';
import { McpServersScreen } from '../features/mcp/McpServersScreen';
import { BrowserScreen } from '../features/browser/BrowserScreen';
import { SettingsScreen } from '../features/settings/SettingsScreen';
import { DefaultAgentViewSettings } from '../features/settings/DefaultAgentViewSettings';
import { AppearanceSettings } from '../features/settings/AppearanceSettings';
import { ChatSettings } from '../features/settings/ChatSettings';
import { VoiceSettings } from '../features/settings/VoiceSettings';
import { BrowserSettings } from '../features/settings/BrowserSettings';
import { NotificationSettings } from '../features/settings/NotificationSettings';
import { TerminalSettings } from '../features/settings/TerminalSettings';
import { SecuritySettings } from '../features/settings/SecuritySettings';
import { DiagnosticsSettings } from '../features/settings/DiagnosticsSettings';
import { AboutSettings } from '../features/settings/AboutSettings';
import { TailscaleSettings } from '../features/settings/TailscaleSettings';
import { DemoModeSettings } from '../features/settings/DemoModeSettings';
import { LegalDocumentKind } from '../features/legal/legal-content';
import { LegalDocumentSheet } from '../features/legal/LegalDocumentSheet';
import { PrivacyConsentDialog } from '../features/legal/PrivacyConsentDialog';

interface QuickResumeEntry {
  key: string;
  title: string;
  subtitle: string;
  age: string;
  liveState: OrcaLiveState;
  needsYou: boolean;
  agentId: string;
  feedItem: FeedItemModel | null;
  catalogRow: HomeRow | null;
}

@Entry
@ComponentV2
struct Index {
  private readonly store: AppStore = new AppStore();
  private readonly nav: AppNavigator = new AppNavigator();
  private readonly metrics: WindowMetricsState = getWindowMetrics();
  private lastShownBannerSeq: number = 0;
  private bannerShowing: boolean = false;
  private bannerAutoClearTimer: number = -1;
  private lastToastSequence: number = 0;
  private lastActiveTab: number = 0;

  @Local private showPrivacyConsent: boolean = false;
  @Local private privacyAccepting: boolean = false;
  @Local private legalSheetOpen: boolean = false;
  @Local private legalDocKind: LegalDocumentKind = 'privacy';
  @Local private showOnboarding: boolean = false;
  @Local private navDepth: number = 0;
  @Local private sidebarBounce: number = 0;
  @Local private splitSidebarCollapsed: boolean = false;

  private storeInitialized: boolean = false;
  private syncingSplitDetailRoot: boolean = false;

  @Computed
  private get breakpoint(): BreakpointType {
    return this.metrics.windowBreakpoint;
  }

  @Computed
  private get is2in1(): boolean {
    return this.metrics.is2in1;
  }

  @Computed
  private get isFloatingWindow(): boolean {
    return this.metrics.isFloatingWindow;
  }

  @Computed
  private get windowWidthVp(): number {
    return this.metrics.windowWidthVp;
  }

  @Computed
  private get statusBarHeightVp(): number {
    return this.metrics.statusBarHeightVp;
  }

  @Computed
  private get navIndicatorHeightVp(): number {
    return this.metrics.navIndicatorHeightVp;
  }

  @Computed
  private get cutoutLeftVp(): number {
    return this.metrics.cutoutLeftVp;
  }

  @Computed
  private get cutoutRightVp(): number {
    return this.metrics.cutoutRightVp;
  }

  @Computed
  private get isAppForeground(): boolean {
    return this.metrics.appForeground;
  }

  @Computed
  private get hostCount(): number {
    return this.store.catalogStore.hosts.length;
  }

  @Computed
  private get activeTab(): number {
    return this.store.catalogStore.activeTab;
  }

  @Computed
  private get deviceSidebarOpen(): boolean {
    return this.store.catalogStore.deviceSidebarOpen;
  }

  private isXlSplit(): boolean {
    return !this.isFloatingWindow && this.breakpoint === 'xl';
  }

  private isSplitEligible(): boolean {
    if (this.isFloatingWindow) {
      return false;
    }
    if (this.breakpoint === 'xl' || this.breakpoint === 'lg') {
      return true;
    }
    return this.breakpoint === 'md' && this.windowWidthVp >= 720;
  }

  private showEmbeddedXlSidebar(): boolean {
    return this.isXlSplit() && !this.splitSidebarCollapsed;
  }

  private shouldShowFloatingSidebarButton(): boolean {
    return !this.isXlSplit() &&
      !this.splitSidebarCollapsed &&
      this.store.isSidebarVisibleTab(this.activeTab) &&
      (this.navDepth === 0 || this.deviceSidebarOpen || this.isSplitEligible());
  }

  @Computed
  private get storeToastSequence(): number {
    return this.store.toastSequence;
  }

  @Computed
  private get trackedBannerSeq(): number {
    return this.store.bannerSeq;
  }

  @Computed
  private get trackedBannerMessage(): string {
    return this.store.settingsState.demoModeEnabled ? '' : this.store.bannerMessage;
  }

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch {
      // Ignore if keyboard avoid mode is unavailable
    }

    this.nav.setListener(() => {
      const prevDepth = this.navDepth;
      this.navDepth = this.nav.depth();
      this.store.setNavDepth(this.navDepth);
      if (this.navDepth === 0 || this.nav.currentRoute() === ROUTE_DETAIL_HOME) {
        this.splitSidebarCollapsed = false;
      }
      if (this.navDepth > prevDepth && !this.isSplitEligible() && this.store.deviceSidebarOpen) {
        this.store.setDeviceSidebarOpen(false);
      }
      if (!this.syncingSplitDetailRoot && this.isXlSplit() && !this.showPrivacyConsent && !this.showOnboarding && this.navDepth === 0) {
        this.ensureSplitDetailRoot();
      }
    });

    this.lastToastSequence = this.store.toastSequence;
    this.store.onToastMessage = (message: string) => {
      this.lastToastSequence = this.store.toastSequence;
      if (this.store.demoModeEnabled) {
        return;
      }
      try {
        showToastMessage(message, 2200, this.getUIContext());
      } catch {
        // Ignore if UI context is not attached yet
      }
    };

    this.store.onRouteCommand = (command: AppRouteCommand) => {
      this.dispatchRouteCommand(command);
    };

    this.store.onOpenRouteCallback = (route: string) => {
      if (route === 'host') {
        this.dispatchRouteCommand({ kind: 'host', hostId: this.store.currentHost?.id ?? '' });
      } else if (route === 'session') {
        this.dispatchRouteCommand({
          kind: 'session',
          hostId: this.store.currentHost?.id ?? '',
          worktreeId: this.store.selectedWorkspace,
          sessionKey: this.store.currentSession?.id ?? ''
        });
      } else if (route === 'pair' || route === 'confirm' || route === 'mcp' || route === 'automations') {
        this.dispatchRouteCommand({ kind: route });
      } else if (route === 'tasks') {
        this.dispatchRouteCommand({
          kind: 'tasks',
          hostId: this.store.taskHost || this.store.currentHost?.id || ''
        });
      } else if (route === 'bot-detail') {
        this.dispatchRouteCommand({
          kind: 'bot-detail',
          hostId: this.store.activeBotRow?.hostId ?? this.store.activeBotHostId ?? this.store.currentHost?.id ?? '',
          botId: this.store.activeBotRow?.botId ?? this.store.activeBotId ?? ''
        });
      } else if (
        route === 'settings' ||
        route === ROUTE_SETTINGS_DEFAULT_AGENT_VIEW ||
        route === ROUTE_SETTINGS_APPEARANCE ||
        route === ROUTE_SETTINGS_CHAT ||
        route === ROUTE_SETTINGS_VOICE ||
        route === ROUTE_SETTINGS_BROWSER ||
        route === ROUTE_SETTINGS_NOTIFICATIONS ||
        route === ROUTE_SETTINGS_TERMINAL ||
        route === ROUTE_SETTINGS_SECURITY ||
        route === ROUTE_SETTINGS_DIAGNOSTICS ||
        route === ROUTE_SETTINGS_ABOUT ||
        route === ROUTE_SETTINGS_TAILSCALE ||
        route === ROUTE_SETTINGS_DEMO_MODE ||
        route === ROUTE_SETTINGS_DEVICES
      ) {
        this.dispatchRouteCommand({ kind: 'settings', route: route });
      } else if (route === 'source-control' || route === ROUTE_SOURCE_CONTROL) {
        return;
      } else if (route === 'files' || route === ROUTE_FILES) {
        this.dispatchRouteCommand({
          kind: 'files',
          hostId: this.store.currentHost?.id ?? '',
          workspaceId: this.store.selectedWorkspace,
          workspaceName: '',
          workspacePath: ''
        });
      }
    };

    void this.store.init(context, systemKits).then(() => {
      this.storeInitialized = true;
      this.lastActiveTab = this.store.activeTab;
      if (!this.store.settingsState.privacyPolicyAccepted) {
        this.showPrivacyConsent = true;
        this.showOnboarding = false;
        return;
      }
      this.showOnboarding = !this.store.onboardingCompleted && this.store.hosts.length === 0;
      this.ensureSplitDetailRoot();
      this.consumePendingTab();
    }).catch((err: Error) => {
      this.storeInitialized = true;
      if (!this.store.settingsState.privacyPolicyAccepted) {
        this.showPrivacyConsent = true;
        this.showOnboarding = false;
      }
      this.store.setBanner(err?.message || 'Initialization failed', true);
    });
  }

  onPageShow(): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch {
      // Ignore if UI context is unavailable
    }
    if (this.storeInitialized && !this.showPrivacyConsent) {
      this.consumePendingTab();
    }
  }

  @Monitor('isAppForeground')
  private onForegroundChanged(): void {
    if (this.isAppForeground && this.storeInitialized && !this.showPrivacyConsent) {
      this.consumePendingTab();
    }
  }

  @Monitor('hostCount')
  private onHostCountChanged(): void {
    if (this.hostCount > 0 && this.showOnboarding) {
      this.showOnboarding = false;
    }
  }

  @Monitor('storeToastSequence')
  private onStoreToastSequenceChanged(): void {
    if (this.storeToastSequence !== this.lastToastSequence) {
      this.lastToastSequence = this.storeToastSequence;
      if (this.store.toastMessage && !this.store.demoModeEnabled) {
        try {
          showToastMessage(this.store.toastMessage, 2200, this.getUIContext());
        } catch {
          // Ignore if UI context is not attached yet
        }
      }
    }
  }

  @Monitor('activeTab')
  private onActiveTabChanged(): void {
    if (this.activeTab !== this.lastActiveTab) {
      this.lastActiveTab = this.activeTab;
      this.clearBannerAutoClearTimer();
      if (this.bannerShowing) {
        this.bannerShowing = false;
        try {
          dismissHarmonySnackBar(this.getUIContext());
        } catch {
          // Ignore if UI context is not attached yet
        }
      }
    }
  }

  @Monitor('trackedBannerSeq', 'trackedBannerMessage')
  private onBannerChanged(): void {
    const msg = this.trackedBannerMessage;
    const err = this.store.bannerIsError;
    const seq = this.trackedBannerSeq;
    const shouldShow = msg.length > 0 && seq !== this.lastShownBannerSeq;
    const shouldDismiss = msg.length === 0 && this.bannerShowing;
    if (shouldShow) {
      this.lastShownBannerSeq = seq;
      this.bannerShowing = true;
      this.clearBannerAutoClearTimer();
      const shownSeq = seq;
      const clearDelayMs = err ? 5200 : 3200;
      this.bannerAutoClearTimer = setTimeout(() => {
        this.bannerAutoClearTimer = -1;
        if (this.lastShownBannerSeq === shownSeq) {
          this.bannerShowing = false;
        }
        this.store.clearBanner(shownSeq);
      }, clearDelayMs);
      try {
        showHarmonySnackBar(
          this.getUIContext(),
          msg,
          err,
          undefined,
          undefined,
          undefined,
          () => {
            this.clearBannerAutoClearTimer();
            if (this.lastShownBannerSeq === shownSeq) {
              this.bannerShowing = false;
            }
            this.store.clearBanner(shownSeq);
          }
        );
      } catch {
        // Ignore if UI context is not attached yet
      }
    } else if (shouldDismiss) {
      this.bannerShowing = false;
      this.clearBannerAutoClearTimer();
      try {
        dismissHarmonySnackBar(this.getUIContext());
      } catch {
        // Ignore if UI context is not attached yet
      }
    }
  }

  private consumePendingTab(): void {
    const raw = (getWindowStorageString(WINDOW_STORAGE_KEYS.PENDING_TAB) || '').trim().toLowerCase();
    if (!raw) {
      return;
    }
    setWindowStorageString(WINDOW_STORAGE_KEYS.PENDING_TAB, '');
    const tabIndex = raw === 'bots' ? 1 : (raw === 'agents' ? 2 : (raw === 'feed' ? 0 : -1));
    if (tabIndex < 0) {
      return;
    }
    this.nav.clearToHome(false);
    this.store.setActiveTab(tabIndex);
    this.lastActiveTab = this.store.activeTab;
  }

  private dispatchRouteCommand(command: AppRouteCommand): void {
    if (command.kind === 'files' && !command.workspaceName) {
      const ws = this.store.workspaces.find((item) => item.id === command.workspaceId);
      const matchedBot = !ws && this.store.activeBotRow && this.store.activeBotRow.workspace === command.workspaceId
        ? this.store.activeBotRow
        : null;
      this.nav.dispatch({
        kind: 'files',
        hostId: command.hostId,
        workspaceId: command.workspaceId,
        workspaceName: ws?.name || matchedBot?.title || '',
        workspacePath: command.workspacePath
      });
      return;
    }
    this.nav.dispatch(command);
  }

  @Monitor('breakpoint', 'isFloatingWindow')
  private onBreakpointChange(): void {
    if (!this.isSplitEligible()) {
      this.splitSidebarCollapsed = false;
      if (this.navDepth > 0 && this.store.deviceSidebarOpen) {
        this.store.setDeviceSidebarOpen(false);
      }
    }
    this.ensureSplitDetailRoot();
  }

  private ensureSplitDetailRoot(): void {
    if (this.showPrivacyConsent || this.showOnboarding || this.syncingSplitDetailRoot) {
      return;
    }
    if (this.isXlSplit()) {
      if (this.nav.depth() === 0) {
        this.syncingSplitDetailRoot = true;
        try {
          this.nav.push(ROUTE_DETAIL_HOME, undefined, false);
        } finally {
          this.syncingSplitDetailRoot = false;
        }
      }
    } else if (this.nav.pathStack.getAllPathName().includes(ROUTE_DETAIL_HOME)) {
      this.syncingSplitDetailRoot = true;
      try {
        this.nav.pathStack.removeByName(ROUTE_DETAIL_HOME);
        this.navDepth = this.nav.depth();
        this.store.setNavDepth(this.navDepth);
      } finally {
        this.syncingSplitDetailRoot = false;
      }
    }
  }

  private resetStackToBase(): void {
    this.nav.clearToHome(false);
  }

  private clearBannerAutoClearTimer(): void {
    if (this.bannerAutoClearTimer !== -1) {
      clearTimeout(this.bannerAutoClearTimer);
      this.bannerAutoClearTimer = -1;
    }
  }

  aboutToDisappear(): void {
    this.clearBannerAutoClearTimer();
    this.store.onToastMessage = null;
    this.store.onRouteCommand = null;
    this.store.dispose();
  }

  private async acceptPrivacyConsent(): Promise<void> {
    if (this.privacyAccepting) {
      return;
    }
    this.privacyAccepting = true;
    try {
      await this.store.settingsState.acceptPrivacyPolicy();
      this.legalSheetOpen = false;
      this.showPrivacyConsent = false;
      this.showOnboarding = !this.store.onboardingCompleted && this.store.hosts.length === 0;
      this.ensureSplitDetailRoot();
      this.consumePendingTab();
    } finally {
      this.privacyAccepting = false;
    }
  }

  private declinePrivacyConsent(): void {
    this.legalSheetOpen = false;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void ctx.terminateSelf().catch(() => {});
    } catch {
      // Ignore terminateSelf failure in unsupported contexts
    }
  }

  @Builder
  private legalDocumentSheetBuilder() {
    LegalDocumentSheet({
      kind: this.legalDocKind,
      language: this.store.language,
      breakpoint: this.breakpoint,
      onClose: () => {
        this.legalSheetOpen = false;
      }
    })
  }

  onBackPress(): boolean {
    if (this.legalSheetOpen) {
      this.legalSheetOpen = false;
      return true;
    }
    if (this.showPrivacyConsent) {
      return true;
    }
    if (this.showOnboarding) {
      this.store.completeOnboarding();
      this.showOnboarding = false;
      this.ensureSplitDetailRoot();
      return true;
    }
    if (!this.isXlSplit() && this.deviceSidebarOpen && this.store.isSidebarVisibleTab(this.activeTab)) {
      this.store.setDeviceSidebarOpen(false);
      return true;
    }
    if (this.isXlSplit() && this.navDepth <= 1 && this.nav.currentRoute() === ROUTE_DETAIL_HOME) {
      return false;
    }
    if (this.nav.currentRoute() === ROUTE_SESSION && this.store.onSessionBackRequest) {
      return this.store.onSessionBackRequest();
    }
    return this.nav.pop();
  }

  private async triggerScanPair(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const res = await systemKits.scan.scanQrCode(ctx);
    if (res.ok && res.text) {
      this.store.pairingCode = res.text;
      if (this.store.acceptPairingCode(res.text)) {
        this.nav.push(ROUTE_CONFIRM);
      }
    } else if (!res.cancelled) {
      this.store.setBanner(res.message || t('home.harmony.scanFailed'), true);
    }
  }

  private quickResumeEntries(): QuickResumeEntry[] {
    const entries: QuickResumeEntry[] = [];
    const seenKeys = new Set<string>();
    const maxItems = 4;

    const feedItems = this.store.feedItems;
    for (let i = 0; i < feedItems.length && entries.length < maxItems; i++) {
      const item = feedItems[i];
      if (item.sourceKind === 'bot-access') {
        continue;
      }
      const dedupeKey = item.botId
        ? `bot:${item.hostId}:${item.botId}`
        : `row:${item.hostId}:${item.workspace}:${item.pane || item.id}`;
      if (seenKeys.has(dedupeKey)) {
        continue;
      }
      seenKeys.add(dedupeKey);
      const hostLabel = item.hostName ? this.store.displayHostName(item.hostId, item.hostName) : '';
      const rawSub = item.subtitle || item.detail || '';
      const subParts: string[] = [];
      if (hostLabel) {
        subParts.push(hostLabel);
      }
      if (rawSub) {
        subParts.push(this.store.maskText(rawSub));
      }
      entries.push({
        key: `feed:${item.id}:${item.state}:${item.needsYou}`,
        title: this.store.maskText(item.title || t('session.screen.terminal')),
        subtitle: subParts.join(' · '),
        age: item.age || '',
        liveState: item.category === 'needs-you' ? 'needs_you' : normalizeOrcaLiveState(item.state),
        needsYou: item.category === 'needs-you' || item.needsYou > 0,
        agentId: item.agentType || item.botAgent || '',
        feedItem: item,
        catalogRow: null
      });
    }

    if (entries.length < maxItems) {
      const catalogRows = this.store.catalogStore.agentCatalog('').slice();
      catalogRows.sort((a: HomeRow, b: HomeRow) => {
        const aOnline = a.hostId && this.store.connectedIds.includes(a.hostId) ? 1 : 0;
        const bOnline = b.hostId && this.store.connectedIds.includes(b.hostId) ? 1 : 0;
        if (aOnline !== bOnline) {
          return bOnline - aOnline;
        }
        return (b.activityAt ?? 0) - (a.activityAt ?? 0);
      });
      for (let i = 0; i < catalogRows.length && entries.length < maxItems; i++) {
        const row = catalogRows[i];
        const hostId = row.hostId ?? '';
        const dedupeKey = row.botId
          ? `bot:${hostId}:${row.botId}`
          : `row:${hostId}:${row.workspace}:${row.pane || row.key || row.title}`;
        if (seenKeys.has(dedupeKey)) {
          continue;
        }
        seenKeys.add(dedupeKey);
        const hostLabel = row.desktopName ? this.store.displayHostName(hostId, row.desktopName) : '';
        const placeOrDetail = row.place || row.detail || '';
        const subParts: string[] = [];
        if (hostLabel) {
          subParts.push(hostLabel);
        }
        if (placeOrDetail) {
          subParts.push(this.store.maskText(placeOrDetail));
        }
        const liveState = normalizeOrcaLiveState(row.state ?? '');
        entries.push({
          key: `cat:${dedupeKey}:${row.state ?? ''}`,
          title: this.store.maskText(row.title || t('session.screen.terminal')),
          subtitle: subParts.join(' · '),
          age: row.age ?? '',
          liveState,
          needsYou: (row.needsYou ?? 0) > 0 || Boolean(row.asking) || liveState === 'needs_you',
          agentId: row.agentType || row.botAgent || '',
          feedItem: null,
          catalogRow: row
        });
      }
    }

    return entries;
  }

  private async openQuickResumeEntry(entry: QuickResumeEntry): Promise<void> {
    systemKits.haptics.impact('selection');
    if (entry.feedItem !== null) {
      await this.store.openFeedItem(entry.feedItem);
      return;
    }
    if (entry.catalogRow !== null) {
      if (!entry.catalogRow.botId) {
        this.store.clearActiveBotState();
      }
      const opened = await this.store.openCatalogRow(entry.catalogRow);
      if (opened) {
        this.nav.openSession(
          this.store.currentHost?.id ?? '',
          this.store.selectedWorkspace,
          this.store.currentSession?.id ?? ''
        );
      }
    }
  }

  @Builder
  tabletDetailHomeView() {
    Scroll() {
      Column() {
        Column({ space: 20 }) {
        Stack() {
          Image($r('app.media.orca_laptop'))
            .width(34)
            .height(34)
            .opacity(0.85)
        }
        .width(72)
        .height(72)
        .borderRadius(OrcaRadius.CARD)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })

        Column({ space: OrcaSpacing.XSM }) {
          Text(t('settings.harmony.about.appName'))
            .fontSize($r('app.float.orca_pagetitle_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
          Text(this.store.hosts.length > 0
            ? t('home.harmony.pairedOnline', buildI18nParams('paired', this.store.hosts.length, 'online', this.store.connectedIds.length))
            : t('home.harmony.selectDesktopHint'))
            .fontSize($r('app.float.orca_body_size'))
            .lineHeight($r('app.float.orca_body_line'))
            .fontColor($r('app.color.orca_muted'))
            .textAlign(TextAlign.Center)
        }
        .alignItems(HorizontalAlign.Center)

        if (this.quickResumeEntries().length > 0) {
          Column({ space: OrcaSpacing.SM }) {
            Row({ space: OrcaSpacing.SM }) {
              Text(
                this.quickResumeEntries().some((item: QuickResumeEntry) => item.needsYou)
                  ? t('home.feed.needsYourAction')
                  : t('home.workspaces.recent')
              )
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_text_tertiary'))
                .maxLines(1)
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                .layoutWeight(1)
              Text(String(this.quickResumeEntries().length))
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            }
            .width('100%')
            .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })

            OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
              ForEach(this.quickResumeEntries(), (entry: QuickResumeEntry, idx: number) => {
                if (idx > 0) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 48 })
                }
                Row({ space: OrcaSpacing.MD }) {
                  if (entry.agentId && resolveAgentIcon(entry.agentId) !== undefined) {
                    Image(resolveAgentIcon(entry.agentId) as Resource)
                      .width(OrcaIconSize.LG)
                      .height(OrcaIconSize.LG)
                      .accessibilityText(entry.agentId)
                  } else {
                    OrcaActivityGlyph({
                      state: entry.liveState,
                      glyphSize: 14
                    })
                  }
                  Column({ space: OrcaSpacing.XXS }) {
                    Text(entry.title)
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_foreground'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (entry.subtitle) {
                      Text(entry.subtitle)
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontColor($r('app.color.orca_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (entry.needsYou) {
                    Text(t('home.feed.needsYou'))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_question'))
                      .backgroundColor($r('app.color.orca_question_tint'))
                      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                      .borderRadius(OrcaRadius.PILL)
                      .maxLines(1)
                      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  } else if (entry.liveState === 'working' || entry.liveState === 'monitoring') {
                    OrcaActivityGlyph({
                      state: entry.liveState,
                      glyphSize: 12
                    })
                  } else if (entry.age) {
                    Text(entry.age)
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                      .maxLines(1)
                      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  }

                  SymbolGlyph($r('sys.symbol.chevron_right'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width('100%')
                .constraintSize({ minHeight: 56 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
                .alignItems(VerticalAlign.Center)
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                .hoverEffect(HoverEffect.Highlight)
                .accessibilityGroup(true)
                .onClick(() => {
                  void this.openQuickResumeEntry(entry);
                })
              }, (entry: QuickResumeEntry) => entry.key)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        if (this.store.hosts.length > 0) {
          OrcaGroupedCard({ cardRadius: OrcaRadius.CARD }) {
            ForEach(this.store.hosts, (host: PairedHost, idx: number) => {
              if (idx > 0) {
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 48 })
              }
              Row({ space: OrcaSpacing.MD }) {
                StatusDot({
                  state: this.store.hostSummary(host).connected
                    ? 'connected'
                    : (this.store.hostSummary(host).state === 'auth-failed' ? 'auth-failed' : 'inactive'),
                  dotSize: 8
                })
                Column({ space: OrcaSpacing.XXS }) {
                  Text(this.store.displayHostName(host.id, host.name))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(this.store.hostSummary(host).connected
                    ? this.store.hostSummary(host).worktreeSummary
                    : connectionStateLabel(this.store.hostSummary(host).state, this.store.language))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(OrcaIconSize.MD)
                  .fontColor([$r('app.color.orca_muted')])
              }
              .width('100%')
              .constraintSize({ minHeight: 58 })
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
              .hoverEffect(HoverEffect.Highlight)
              .accessibilityGroup(true)
              .onClick(() => {
                void this.store.openHost(host);
                this.nav.openHost(host.id);
              })
            }, (host: PairedHost) => `detail-host:${host.id}`)
          }
        }

        Row({ space: OrcaSpacing.MD }) {
          Column() {
            OrcaPrimaryButton({
              label: t('app.pairScan.scanCode'),
              leadingSymbol: $r('sys.symbol.qrcode'),
              onTap: () => void this.triggerScanPair()
            })
          }
          .layoutWeight(1)

          Column() {
            OrcaSecondaryButton({
              label: t('app.pairScan.pasteCode'),
              leadingSymbol: $r('sys.symbol.clipboard_sharing'),
              onTap: () => this.nav.push(ROUTE_PAIR)
            })
          }
          .layoutWeight(1)
        }
        .width('100%')

        Row({ space: OrcaSpacing.MD }) {
          if (this.store.connectedIds.length > 0) {
            Column() {
              OrcaSecondaryButton({
                label: t('home.sections.tasks'),
                onTap: () => {
                  const targetHostId = this.store.connectedIds[0];
                  void this.store.loadTasks(targetHostId, true);
                  this.nav.openTasks(targetHostId);
                }
              })
            }
            .layoutWeight(1)
          }
          Column() {
            OrcaSecondaryButton({
              label: t('common.settings'),
              onTap: () => this.nav.push(ROUTE_SETTINGS)
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxWidth: 440 })
      .padding({
        left: 28 + this.cutoutLeftVp,
        right: 28 + this.cutoutRightVp,
        top: this.statusBarHeightVp + 32,
        bottom: this.navIndicatorHeightVp + 32
      })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: '100%' })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .scrollBar(orcaScrollBarState(this.breakpoint, this.is2in1))
    .scrollBarWidth(orcaScrollBarWidth(this.breakpoint, this.is2in1))
    .fadingEdge(true)
    .edgeEffect(EdgeEffect.Spring)
    .backgroundColor($r('app.color.orca_background'))
  }

  @Builder
  destinationBuilder(name: string, param: Object | null) {
    NavDestination() {
      if (name === ROUTE_DETAIL_HOME) {
        this.tabletDetailHomeView()
      } else if (name === ROUTE_HOST) {
        HostScreen({
          store: this.store,
          routeHostId: (param as HostRouteParam | null)?.hostId ?? '',
          onBack: () => {
            this.nav.pop();
          },
          onOpenSession: () => {
            this.nav.openSession(
              this.store.currentHost?.id ?? '',
              this.store.selectedWorkspace,
              this.store.currentSession?.id ?? ''
            );
          },
          onOpenSourceControl: (_workspaceId: string, _workspaceName: string) => {
            // Source Control is disabled for this release.
          },
          onOpenFiles: (workspaceId: string, workspaceName: string, rootPath: string) => {
            let safeRootPath = '';
            if (rootPath) {
              if (!rootPath.startsWith('/') && !/^[a-zA-Z]:[\\/]/.test(rootPath)) {
                safeRootPath = rootPath;
              } else {
                const ws = this.store.workspaces.find((w: Workspace) => w.id === workspaceId);
                safeRootPath = ws && ws.path ? (relativePathInsideRoot(ws.path, rootPath) ?? '') : '';
              }
            }
            this.nav.push(
              ROUTE_FILES,
              new WorkspaceToolParam(this.store.currentHost?.id ?? '', workspaceId, workspaceName, safeRootPath)
            );
          },
          onOpenMcp: () => {
            this.nav.push(ROUTE_MCP);
          },
          onOpenBrowser: (url: string) => {
            this.nav.push(ROUTE_BROWSER, new BrowserRouteParam(url));
          },
          onOpenTasks: () => {
            const targetHostId = this.store.currentHost?.id ?? '';
            if (targetHostId) {
              void this.store.loadTasks(targetHostId, true);
            }
            this.nav.openTasks(targetHostId);
          }
        })
      } else if (name === ROUTE_SESSION) {
        SessionScreen({
          store: this.store,
          routeHostId: (param as SessionRouteParam | null)?.hostId ?? '',
          routeWorktreeId: (param as SessionRouteParam | null)?.worktreeId ?? '',
          routeSessionKey: (param as SessionRouteParam | null)?.sessionKey ?? '',
          canToggleSplitSidebar: this.isSplitEligible(),
          splitSidebarCollapsed: this.splitSidebarCollapsed,
          onToggleSplitSidebar: () => {
            this.store.kits?.haptics.impact('selection');
            this.splitSidebarCollapsed = !this.splitSidebarCollapsed;
          },
          onBack: () => {
            this.nav.pop();
          },
          onOpenBrowser: (url: string) => {
            this.nav.push(ROUTE_BROWSER, new BrowserRouteParam(url));
          }
        })
      } else if (name === ROUTE_PAIR) {
        PairingScreen({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          },
          onOfferReady: () => {
            this.nav.push(ROUTE_CONFIRM);
          }
        })
      } else if (name === ROUTE_CONFIRM) {
        PairConfirmScreen({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          },
          onPaired: () => {
            const pairedHostId = this.store.currentHost?.id ?? '';
            this.showOnboarding = false;
            this.resetStackToBase();
            this.store.pendingOffer = null;
            if (pairedHostId) {
              this.nav.openHost(pairedHostId);
            }
          }
        })
      } else if (name === ROUTE_TASKS) {
        TasksScreen({
          store: this.store,
          breakpoint: this.breakpoint,
          embeddedInTab: false,
          routeHostId: (param as TasksRouteParam | null)?.hostId ?? '',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_BOT_DETAIL) {
        BotDetailScreen({
          store: this.store,
          hostId: (param as BotDetailRouteParam | null)?.hostId ?? '',
          botId: (param as BotDetailRouteParam | null)?.botId ?? '',
          onBack: () => {
            this.nav.pop();
          },
          onOpenSession: () => {
            this.nav.openSession(
              this.store.currentHost?.id ?? '',
              this.store.selectedWorkspace,
              this.store.currentSession?.id ?? ''
            );
          }
        })
      } else if (name === ROUTE_BOT_GROUP) {
        BotGroupRoomScreen({
          store: this.store,
          hostId: (param as BotGroupRouteParam | null)?.hostId ?? '',
          groupId: (param as BotGroupRouteParam | null)?.groupId ?? '',
          executionHostId: (param as BotGroupRouteParam | null)?.executionHostId ?? '',
          threadId: (param as BotGroupRouteParam | null)?.threadId ?? '',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SOURCE_CONTROL) {
        SourceControlScreen({
          store: this.store,
          hostId: (param as WorkspaceToolParam | null)?.hostId ?? '',
          workspaceId: (param as WorkspaceToolParam | null)?.workspaceId ?? '',
          workspaceName: (param as WorkspaceToolParam | null)?.workspaceName ?? '',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_FILES) {
        FilesScreen({
          store: this.store,
          hostId: (param as WorkspaceToolParam | null)?.hostId ?? '',
          workspaceId: (param as WorkspaceToolParam | null)?.workspaceId ?? '',
          workspaceName: (param as WorkspaceToolParam | null)?.workspaceName ?? '',
          rootPath: (param as WorkspaceToolParam | null)?.workspacePath ?? '',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_MCP) {
        McpServersScreen({
          store: this.store,
          hostId: this.store.currentHost?.id ?? '',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_BROWSER) {
        BrowserScreen({
          store: this.store,
          initialUrl: (param as BrowserRouteParam | null)?.initialUrl ?? 'http://localhost:3000',
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS) {
        SettingsScreen({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          },
          onNavigate: (route: string) => {
            this.nav.push(route);
          }
        })
      } else if (name === ROUTE_SETTINGS_DEFAULT_AGENT_VIEW) {
        DefaultAgentViewSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_APPEARANCE) {
        AppearanceSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_CHAT) {
        ChatSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_VOICE) {
        VoiceSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_BROWSER) {
        BrowserSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_NOTIFICATIONS) {
        NotificationSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_TERMINAL) {
        TerminalSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_SECURITY) {
        SecuritySettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_DIAGNOSTICS) {
        DiagnosticsSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_ABOUT) {
        AboutSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          },
          onOpenOnboarding: () => {
            this.nav.clearToHome();
            this.showOnboarding = true;
          }
        })
      } else if (name === ROUTE_SETTINGS_TAILSCALE) {
        TailscaleSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_DEMO_MODE) {
        DemoModeSettings({
          store: this.store,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_SETTINGS_DEVICES) {
        DevicesTabView({
          store: this.store,
          breakpoint: this.breakpoint,
          onBack: () => {
            this.nav.pop();
          },
          onOpenPairSheet: () => {
            this.store.openPairingSheet();
          }
        })
      } else if (name === ROUTE_SETTINGS_WORKSPACES) {
        WorkspacesScreen({
          store: this.store,
          breakpoint: this.breakpoint,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_AUTOMATIONS) {
        AutomationsScreen({
          store: this.store,
          breakpoint: this.breakpoint,
          onBack: () => {
            this.nav.pop();
          }
        })
      } else if (name === ROUTE_ONBOARDING) {
        OnboardingScreen({
          store: this.store,
          onFinish: () => {
            this.nav.pop();
          },
          onStartPair: () => {
            this.nav.replace(ROUTE_PAIR);
          }
        })
      }
    }
    .hideTitleBar(true)
    .backgroundColor($r('app.color.orca_background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onBackPressed(() => {
      if (name === ROUTE_SESSION && this.store.onSessionBackRequest) {
        return this.store.onSessionBackRequest();
      }
      return false;
    })
    .onDisAppear(() => {
      this.navDepth = this.nav.depth();
      this.store.setNavDepth(this.navDepth);
      if (this.navDepth === 0 || this.nav.currentRoute() === ROUTE_DETAIL_HOME) {
        this.splitSidebarCollapsed = false;
      }
      if (!this.syncingSplitDetailRoot && this.isXlSplit() && !this.showPrivacyConsent && !this.showOnboarding && this.navDepth === 0) {
        this.ensureSplitDetailRoot();
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.showOnboarding) {
        Column() {
          OnboardingScreen({
            store: this.store,
            onFinish: () => {
              this.showOnboarding = false;
              this.ensureSplitDetailRoot();
            },
            onStartPair: () => {
              this.showOnboarding = false;
              this.ensureSplitDetailRoot();
              this.nav.push(ROUTE_PAIR);
            }
          })
        }
        .width('100%')
        .height('100%')
        .padding({ top: this.statusBarHeightVp, bottom: this.navIndicatorHeightVp })
      } else {
        Stack({ alignContent: Alignment.TopStart }) {
          Row() {
            Column() {
              if (this.showEmbeddedXlSidebar()) {
                DeviceSidebar({
                  store: this.store,
                  breakpoint: this.breakpoint,
                  embedded: true,
                  onOpenPair: () => {
                    this.nav.push(ROUTE_PAIR);
                  },
                  onScanPair: () => {
                    void this.triggerScanPair();
                  },
                  onOpenHost: (host: PairedHost) => {
                    void this.store.openHost(host);
                    this.nav.openHost(host.id);
                  }
                })
              }
            }
            .width(this.showEmbeddedXlSidebar() ? 256 : 0)
            .height('100%')
            .clip(true)

            Stack() {
              Navigation(this.nav.pathStack) {
                HomeScreen({
                  store: this.store,
                  breakpoint: this.breakpoint,
                  navDepth: this.navDepth,
                  onOpenSettings: () => {
                    this.nav.push(ROUTE_SETTINGS);
                  },
                  onOpenPair: () => {
                    this.nav.push(ROUTE_PAIR);
                  },
                  onScanPair: () => {
                    void this.triggerScanPair();
                  },
                  onOpenHost: (host: PairedHost) => {
                    void this.store.openHost(host);
                    this.nav.openHost(host.id);
                  },
                  onOpenSession: () => {
                    this.nav.openSession(
                      this.store.currentHost?.id ?? '',
                      this.store.selectedWorkspace,
                      this.store.currentSession?.id ?? ''
                    );
                  },
                  onOpenTasks: () => {
                    const targetHostId = this.store.connectedIds.length > 0 ? this.store.connectedIds[0] : '';
                    if (targetHostId) {
                      void this.store.loadTasks(targetHostId, true);
                    }
                    this.nav.openTasks(targetHostId);
                  }
                })
              }
              .mode(
                !this.splitSidebarCollapsed && (this.isXlSplit() || (this.isSplitEligible() && this.navDepth > 0))
                  ? NavigationMode.Split
                  : NavigationMode.Stack
              )
              .navBarWidth(this.breakpoint === 'xl' ? 360 : (this.breakpoint === 'lg' ? 380 : 280))
              .navBarWidthRange([260, 440])
              .minContentWidth(320)
              .enableDragBar(!this.is2in1)
              .hideTitleBar(true)
              .hideToolBar(true)
              .navDestination(this.destinationBuilder)
              .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
              .width('100%')
              .height('100%')
            }
            .layoutWeight(1)
            .height('100%')
          }
          .width('100%')
          .height('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

          if (!this.isXlSplit() && this.deviceSidebarOpen && this.store.isSidebarVisibleTab(this.activeTab)) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor($r('app.color.orca_scrim'))
              .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
              .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseOut }))
              .onClick(() => {
                this.store.kits?.haptics.impact('light');
                this.store.setDeviceSidebarOpen(false);
              })

            Column() {
              DeviceSidebar({
                store: this.store,
                breakpoint: this.breakpoint,
                embedded: false,
                onOpenPair: () => {
                  this.nav.push(ROUTE_PAIR);
                },
                onScanPair: () => {
                  void this.triggerScanPair();
                },
                onOpenHost: (host: PairedHost) => {
                  void this.store.openHost(host);
                  this.nav.openHost(host.id);
                }
              })
            }
            .width(this.breakpoint === 'lg' ? 280 : 268)
            .height('100%')
            .transition(TransitionEffect.move(TransitionEdge.START).animation({ duration: 220, curve: Curve.EaseOut }))
          }

          if (this.shouldShowFloatingSidebarButton()) {
            OrcaIconButton({
              symbol: this.deviceSidebarOpen ? $r('sys.symbol.open_sidebar') : $r('sys.symbol.close_sidebar'),
              iconSize: OrcaIconSize.XL,
              buttonSize: OrcaTouch.ICON_BUTTON,
              active: this.deviceSidebarOpen,
              glass: true,
              bounceTrigger: this.sidebarBounce,
              a11yLabel: this.deviceSidebarOpen ? t('home.sidebar.closeSidebar') : t('home.harmony.toggleSidebar'),
              onTap: () => {
                this.sidebarBounce++;
                this.store.toggleDeviceSidebar();
              }
            })
              .margin({
                top: this.statusBarHeightVp + Math.floor((56 - OrcaTouch.ICON_BUTTON) / 2),
                left: OrcaSpacing.MD + this.cutoutLeftVp
              })
              .zIndex(20)
          }
        }
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }

      if (this.showPrivacyConsent) {
        PrivacyConsentDialog({
          language: this.store.language,
          breakpoint: this.breakpoint,
          accepting: this.privacyAccepting,
          onAccept: () => {
            void this.acceptPrivacyConsent();
          },
          onDecline: () => {
            this.declinePrivacyConsent();
          },
          onOpenDocument: (kind: LegalDocumentKind) => {
            this.legalDocKind = kind;
            this.legalSheetOpen = true;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet(
      this.legalSheetOpen!!,
      this.legalDocumentSheetBuilder(),
      orcaSheetOptions(this.breakpoint, SheetSize.LARGE, () => {
        this.legalSheetOpen = false;
      })
    )
    .keyboardShortcut(',', [ModifierKey.CTRL], () => {
      if (!this.showPrivacyConsent && !this.showOnboarding && this.nav.currentRoute() !== ROUTE_SETTINGS) {
        this.nav.push(ROUTE_SETTINGS);
      }
    })
    .keyboardShortcut(FunctionKey.ESC, [], () => {
      if (
        !this.legalSheetOpen &&
        !this.showPrivacyConsent &&
        !this.showOnboarding &&
        !(
          !this.isXlSplit() &&
          this.deviceSidebarOpen &&
          this.store.isSidebarVisibleTab(this.activeTab)
        ) &&
        this.nav.currentRoute() === ROUTE_SESSION &&
        this.store.onSessionEscapeKey
      ) {
        if (this.store.onSessionEscapeKey()) {
          return;
        }
      }
      this.onBackPress();
    })
    .keyboardShortcut('b', [ModifierKey.CTRL], () => {
      if (!this.showPrivacyConsent && !this.showOnboarding && !this.isXlSplit() && this.store.isSidebarVisibleTab(this.activeTab)) {
        this.store.kits?.haptics.impact('light');
        this.store.toggleDeviceSidebar();
      }
    })
    .keyboardShortcut('r', [ModifierKey.CTRL], () => {
      if (this.showPrivacyConsent || this.showOnboarding) {
        return;
      }
      this.store.kits?.haptics.impact('light');
      if (this.nav.currentRoute() === ROUTE_HOST) {
        void this.store.refreshCurrentHost();
      } else {
        this.store.refreshActiveFeed();
        this.store.refreshWorkspacesTab();
        this.store.refreshAgentCatalog();
      }
    })
  }
}

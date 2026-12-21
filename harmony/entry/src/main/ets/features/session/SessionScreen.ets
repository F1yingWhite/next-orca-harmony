import { util } from '@kit.ArkTS';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { loadSessions, SessionTab, Workspace } from '../../application/agent-catalog-service';
import { DesktopSpeechService } from '../../application/desktop-speech-service';
import {
  ChatRow,
  clearCachedSessionQuestions,
  getCachedSessionQuestions
} from '../../application/chat-transcript';
import {
  PairedServerAskDecision,
  PairedServerAskEntry,
  pairedServerAskEntryKey
} from '../../application/host-paired-server-asks-service';
import {
  AgentSlashCommandEntry,
  clearTerminalBufferOnClient,
  closeBulkSessionTabsOnClient,
  continueTerminalInChatOnClient,
  createTerminalTabOnClient,
  launchQuickCommandInWorkspace,
  listAiVaultHistorySessions,
  loadAgentSlashCatalog,
  mutateTerminalQuickCommandsOnClient,
  parseAgentSessionInteractionCommand,
  QuickCommandMutationDraft,
  readHostComposerImageUri,
  readTerminalDisplayState,
  renameSessionOnClient,
  resumeHistorySessionOnClient,
  setTerminalDisplayModeOnClient,
  setWorkerTerminalKeepOpenOnClient,
  switchInteractionModeConfirmed
} from '../../application/session-options-service';
import { readWorkspaceFilePreview } from '../../application/workspace-tools-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import {
  activeSessionTabOf,
  BotChatEntry,
  canForkChatToTerminal,
  chatAgents,
  ChatStreamingRowSummary,
  deriveChatStreamingPreview,
  HomeRow,
  insertDictationText,
  AGENT_SESSION_PHONE_RENAME_RUNTIME_CAPABILITY,
  isMarkdownFilePath,
  MobileDictationAnchor,
  QuestionAnswer,
  QuestionCard,
  ResolvedMarkdownFileLink,
  resolveMarkdownFileLinkTarget,
  selectBulkCloseTabs,
  SmartKey,
  smartKeyDelay,
  terminalChatAction
} from '../../mobile/orca-mobile';
import { BreakpointType, computeBreakpoint, ROUTE_FILES, WorkspaceToolParam } from '../../navigation/Routes';
import { PickedAttachment } from '../../platform/contracts';
import { RichContinuationState } from '../../platform/continuation-state-service';
import {
  buildSessionKnockSharePayload,
  KnockSharePayload
} from '../../platform/knock-share-context-service';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore, connectionStateLabel, HostSummary, SessionOptionsState } from '../../state/AppStore';
import { BasicDataSource } from '../../state/DataSource';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { showConfirmDialog } from '../../ui/Feedback';
import { BANNER_TRANSITION, SPRING_SMOOTH } from '../../ui/OrcaMotion';
import { OrcaSkeletonCard } from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader, orcaSheetOptions } from '../../ui/OrcaSheet';
import { normalizeOrcaLiveState, OrcaLiveState, OrcaStreamingBanner } from '../../ui/OrcaStatusIndicator';
import {
  contentMaxWidth,
  OrcaIconSize,
  OrcaRadius,
  OrcaShadow,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { hostOfflineDiagnosticText } from '../hosts/host-device-actions';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';
import { LeaveDraftSheet } from '../composer/LeaveDraftSheet';
import { ComposerQuote, composerReceipt, formatQuotedPrompt, normalizeQuotedText } from '../composer/quote-state';
import { QuickSlashCommand, RichComposer } from '../composer/RichComposer';
import { TerminalPane } from '../terminal/TerminalPane';
import {
  HistoryScope,
  QuickCommandDraft,
  TerminalPanelKind,
  TerminalPanels
} from '../terminal/TerminalPanels';
import {
  ChatEmptyStateView,
  ChatTimelineRowView,
  ChatToolRunRowView,
  ChatTurnSummaryRowView,
  computeReplyActionRowIds
} from './ChatTimelineRows';
import {
  buildCollapsedChatTimeline,
  ChatTimelineEntry,
  getAlwaysShowFullMessages,
  getExpandedTurnKeys,
  setAlwaysShowFullMessages,
  timelineEntryEquals,
  timelineEntryKey,
  toggleExpandedTurnKey
} from './chat-turn-collapse';
import { SessionHeaderBar } from './SessionHeaderBar';
import {
  InlineApprovalCardsView,
  InlinePairedServerAsksView,
  InlineQuestionCardsView
} from './SessionInteractiveCards';
import { NewAgentChatSheetView, UnifiedPanelSheetView } from './SessionPanelSheets';

// Tracks the most recently mounted SessionScreen so an outgoing instance destroyed by
// NavPathStack.replacePathByName never tears down the newly mounted session's chat stream.
let latestSessionScreenMountToken: number = 0;

interface ChatTerminalPair {
  hostId: string;
  workspace: string;
  chatId: string;
  providerId: string;
  terminalId: string;
  handle: string;
}

@ComponentV2
export struct SessionScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param routeHostId: string = '';
  @Param routeWorktreeId: string = '';
  @Param routeSessionKey: string = '';
  @Param canToggleSplitSidebar: boolean = false;
  @Param splitSidebarCollapsed: boolean = false;
  @Event onBack: () => void = () => {};
  @Event onToggleSplitSidebar: () => void = () => {};
  @Event onOpenBrowser: (url: string) => void = () => {};

  private readonly chatScroll: Scroller = new Scroller();
  private readonly panelSwiper: SwiperController = new SwiperController();
  private chatSource: BasicDataSource<ChatTimelineEntry> = new BasicDataSource<ChatTimelineEntry>();
  @Local private followChat: boolean = true;
  private lastChatCount: number = 0;
  @Local private expandedTurnKeys: string[] = [];
  @Local private alwaysShowFullMessages: boolean = false;

  @Local private terminalMode: string = 'auto';
  @Local private chatAction: string = '';
  @Local private chatTerminalPair: ChatTerminalPair | null = null;
  @Local private workerKept: boolean = false;
  @Local private splitHandle: string = '';
  @Local private paneWidth: number = 360;
  @Local private terminalPanelVisible: boolean = false;
  @Local private terminalPanelKind: TerminalPanelKind = 'quick';
  @Local private terminalPanelBusy: boolean = false;
  @Local private terminalPanelError: string = '';
  @Local private terminalRows: Record<string, Object>[] = [];
  @Local private historyRows: Record<string, Object>[] = [];
  @Local private historyBusy: boolean = false;
  @Local private historyError: string = '';
  @Local private quickCommandRows: Record<string, Object>[] = [];
  @Local private quickCommandBusy: boolean = false;
  @Local private quickCommandError: string = '';
  @Local private historyScope: HistoryScope = 'workspace';
  @Local private historyScopePaths: string[] = [];
  @Local private attachments: PickedAttachment[] = [];
  @Local private resolvedThumbnails: Record<string, string> = {};
  @Local private loadingThumbnailKeys: string[] = [];
  @Local private pendingQuote: ComposerQuote | null = null;
  @Local private sessionOptions: SessionOptionsState | null = null;
  @Local private slashCommands: QuickSlashCommand[] = [];
  @Local private supportsInteractionMode: boolean = false;
  @Local private optionsLoading: boolean = false;
  private optionsLoadSeq: number = 0;
  private pendingThumbnailRetry: Map<string, PickedAttachment> = new Map();
  private lastAttachmentSessionKey: string = '';
  @Local private mentionCandidates: string[] = [];
  @Local private planFirst: boolean = false;
  @Local private firstUnreadRowId: string = '';
  private lastOptionsSessionKey: string = '';
  @Local private isDictating: boolean = false;
  @Local private isDictationTranscribing: boolean = false;
  @Local private dictationEngine: 'local' | 'desktop' = 'local';
  @Local private activeDictationEngine: 'local' | 'desktop' = 'local';
  @Local private desktopDictationAvailable: boolean = false;
  private desktopDictationModelId: string = '';
  private readonly desktopSpeech: DesktopSpeechService = new DesktopSpeechService();
  @Local private leaveSheetOpen: boolean = false;
  @Local private moreKeysOpen: boolean = false;
  @Local private newAgentSheetOpen: boolean = false;
  @Local private panelSheetOpen: boolean = false;
  @Local private panelIndex: number = 0;
  @Local private screenWidthVp: number = 0;
  @Local private creatingTerminal: boolean = false;
  @Local private lastSessionKey: string = '';
  @Local private filePreviewOpen: boolean = false;
  @Local private filePreviewName: string = '';
  @Local private filePreviewPath: string = '';
  @Local private filePreviewContent: string = '';
  @Local private filePreviewLoading: boolean = false;
  @Local private filePreviewAsSource: boolean = false;
  @Local private filePreviewFromAttachment: boolean = false;
  @Local private reconnectingHost: boolean = false;
  private lastEscHandledAt: number = 0;

  @Computed
  private get paneCompact(): boolean {
    return this.screenWidthVp > 0 ? this.screenWidthVp < 440 : getWindowMetrics().windowBreakpoint === 'sm';
  }

  @Computed
  private get replyActionRowIds(): Set<string> {
    return computeReplyActionRowIds(this.store.chat, this.activeLiveState() === 'working');
  }

  @Computed
  private get isAppForeground(): boolean {
    return getWindowMetrics().appForeground;
  }

  @Computed
  private get trackedChat(): ChatRow[] {
    return this.store.chat;
  }

  @Computed
  private get activeBotCached(): HomeRow | null {
    return this.resolvedActiveBot();
  }

  @Computed
  private get trackedSessionKey(): string {
    const activeBot = this.activeBotCached;
    return `${this.store.currentHost?.id ?? ''}|${this.store.selectedWorkspace}|${this.store.currentSession?.id ?? ''}|${this.store.currentSession?.providerId ?? ''}|${activeBot?.botId ?? ''}`;
  }

  @Computed
  private get activeQuestions(): QuestionCard[] {
    if (this.store.questions.length > 0) {
      return this.store.questions;
    }
    const sid = this.store.currentSession?.providerId ?? '';
    return sid ? getCachedSessionQuestions(sid) : [];
  }

  @Computed
  private get trackedTurnCollapseSignal(): string {
    const live = this.activeLiveState();
    return `${live}|${this.store.sending ? 1 : 0}|${this.alwaysShowFullMessages ? 1 : 0}|${this.expandedTurnKeys.join(',')}`;
  }

  private subscriberId: string = '';
  private mountToken: number = 0;
  private phoneCols: number = 80;
  private phoneRows: number = 24;
  private terminalRevision: number = 0;
  private railTimer: number = -1;
  private tabReadRevision: number = 0;
  private displayReadRevision: number = 0;
  private railRevision: number = 0;
  private resumeMutations: Map<string, string> = new Map();
  private composerSelStart: number = -1;
  private composerSelEnd: number = -1;
  private unregisterKnockShare: (() => void) | null = null;
  private unsubscribeContinuationRestore: (() => void) | null = null;
  @Local private decidingPairedAskKey: string = '';

  private activePairedServerAsks(): PairedServerAskEntry[] {
    return this.store.catalogStore.pairedServerAsksForChat(
      this.store.currentHost?.id ?? null,
      this.store.currentSession?.providerId ?? ''
    );
  }

  private async handleDecidePairedAsk(
    entry: PairedServerAskEntry,
    decision: PairedServerAskDecision
  ): Promise<void> {
    const key = pairedServerAskEntryKey(entry.hostId, entry.card.messageId);
    if (this.decidingPairedAskKey === key) {
      return;
    }
    this.decidingPairedAskKey = key;
    try {
      await this.store.catalogStore.decidePairedServerAsk(entry.hostId, entry.card.messageId, decision);
    } finally {
      if (this.decidingPairedAskKey === key) {
        this.decidingPairedAskKey = '';
      }
    }
  }

  aboutToAppear(): void {
    this.mountToken = ++latestSessionScreenMountToken;
    this.store.onSessionBackRequest = (): boolean => this.handleSessionBackRequest();
    this.store.onSessionEscapeKey = (): boolean => this.handleSessionEscapeKey();
    if (this.routeHostId && this.store.currentHost?.id !== this.routeHostId) {
      const target = this.store.hosts.find((item) => item.id === this.routeHostId);
      if (target) {
        void this.store.openHost(target);
      }
    }
    if (this.routeWorktreeId) {
      if (this.store.selectedWorkspace !== this.routeWorktreeId) {
        this.store.selectedWorkspace = this.routeWorktreeId;
      }
      const routeExecHostId = this.routeHostId || this.store.currentHost?.id || '';
      if (routeExecHostId) {
        this.store.selectedExecutionHost =
          this.store.catalogStore.effectiveExecutionHostForWorkspace(routeExecHostId, this.routeWorktreeId);
      }
    }
    if (this.routeSessionKey && this.store.currentSession?.id !== this.routeSessionKey) {
      const targetTab = this.store.sessions.find((tab) => tab.id === this.routeSessionKey || tab.paneKey === this.routeSessionKey);
      if (targetTab) {
        this.store.prepareSession(targetTab);
      }
    }
    const session = this.store.currentSession;
    if (session && !session.terminal && session.providerId && !this.store.chatMode) {
      this.store.startChat();
    }
    this.syncChatSource();
    if (session?.terminal) {
      this.chatAction = terminalChatAction(
        session.raw,
        this.store.service?.capabilities.get(this.store.currentHost?.id ?? '') ?? [],
        false
      );
      void this.readTerminalState(session);
      this.scheduleRailRefresh();
    }
    const activeBot = this.resolvedActiveBot();
    const hostId = this.store.currentHost?.id ?? '';
    const botId = activeBot?.botId || this.store.activeBotId;
    if (activeBot && hostId && botId) {
      this.store.activeBotHostId = hostId;
      this.store.activeBotId = botId;
      if (!this.store.activeBotRow) {
        this.store.activeBotRow = activeBot;
      }
      if (!this.store.botDetailLoading && (this.store.botDetailChats.length === 0 || this.store.botDetailSettings?.botId !== botId)) {
        void this.store.loadBotDetail(hostId, botId);
      }
    }
    this.unregisterKnockShare = systemKits.knockShare.registerContext('session-screen', 'session', () => {
      return this.buildSessionKnockShareContext();
    });
    this.unsubscribeContinuationRestore = systemKits.continuationState.subscribeRestored(
      (restored: RichContinuationState) => {
        this.applyRestoredContinuationIfMatching(restored);
      }
    );
    this.tryConsumePendingContinuation();
    this.syncRichContinuationState();
    void this.probeDesktopSpeechAvailability();
  }

  @Monitor('isAppForeground')
  private onAppForegroundChanged(): void {
    if (!this.isAppForeground && (this.isDictating || this.desktopSpeech.isBusy())) {
      this.isDictating = false;
      this.isDictationTranscribing = false;
      if (this.desktopSpeech.isBusy()) {
        void this.desktopSpeech.cancel();
      }
      void this.store.kits?.dictation.stopListening();
      if (!this.store.keepScreenOn) {
        void this.store.kits?.keepAwake.setKeepScreenOn(false);
      }
    }
  }

  aboutToDisappear(): void {
    this.tabReadRevision++;
    this.displayReadRevision++;
    this.railRevision++;
    clearTimeout(this.railTimer);
    if (this.unregisterKnockShare) {
      this.unregisterKnockShare();
      this.unregisterKnockShare = null;
    }
    if (this.unsubscribeContinuationRestore) {
      this.unsubscribeContinuationRestore();
      this.unsubscribeContinuationRestore = null;
    }
    if (this.isDictating || this.desktopSpeech.isBusy()) {
      this.isDictating = false;
      this.isDictationTranscribing = false;
      if (this.desktopSpeech.isBusy()) {
        void this.desktopSpeech.cancel();
      }
      void this.store.kits?.dictation.stopListening();
      if (!this.store.keepScreenOn) {
        void this.store.kits?.keepAwake.setKeepScreenOn(false);
      }
    }
    if (this.mountToken === latestSessionScreenMountToken) {
      this.store.onSessionBackRequest = null;
      this.store.onSessionEscapeKey = null;
      this.store.stopChat();
      this.store.clearBanner();
    }
  }

  private transportClient(hostId: string): DirectTransport | null {
    if (!this.store.service) {
      return null;
    }
    const workspaceId = this.routeWorktreeId || this.store.selectedWorkspace;
    const execHost = this.store.catalogStore.effectiveExecutionHostForWorkspace(hostId, workspaceId);
    return this.store.service.scopedClient(hostId, execHost);
  }

  private buildSessionKnockShareContext(): KnockSharePayload | null {
    const hostId = this.store.currentHost?.id ?? '';
    const session = this.store.currentSession;
    if (!hostId || !session) {
      return null;
    }
    const hostName = this.store.displayHostName(hostId, this.store.currentHost?.name ?? '');
    const worktreeId = this.store.selectedWorkspace || this.resolvedActiveBot()?.workspace || '';
    const ws = this.store.workspaces.find((w: Workspace) => w.id === worktreeId);
    const workspaceName = ws?.name || worktreeId;
    let lastSnippet = '';
    for (let i = this.store.chat.length - 1; i >= 0; i--) {
      const row = this.store.chat[i];
      if (row.role === 'assistant' && row.text.trim().length > 0) {
        lastSnippet = row.text.trim();
        break;
      }
    }
    return buildSessionKnockSharePayload({
      hostId,
      hostName,
      worktreeId,
      workspaceName,
      paneKey: session.paneKey || session.id || session.providerId || '',
      sessionTitle: session.title || this.resolvedActiveBot()?.title || 'Orca Session',
      agentLabel: session.agent || this.resolvedActiveBot()?.botAgent || '',
      statusLabel: this.activeLiveState(),
      lastSnippet
    });
  }

  private currentScrollOffsetY(): number {
    try {
      const offset = this.chatScroll.currentOffset();
      return offset && typeof offset.yOffset === 'number' && Number.isFinite(offset.yOffset)
        ? Math.max(0, Math.round(offset.yOffset))
        : 0;
    } catch {
      return 0;
    }
  }

  private syncRichContinuationState(): void {
    const hostId = this.store.currentHost?.id ?? '';
    const session = this.store.currentSession;
    if (!hostId || !session) {
      return;
    }
    const worktreeId = this.store.selectedWorkspace || this.resolvedActiveBot()?.workspace || '';
    const paneKey = session.paneKey || session.id || session.providerId || '';
    systemKits.continuationState.updateState({
      hostId,
      worktreeId,
      paneKey,
      providerId: session.providerId || '',
      draftText: this.store.draft || '',
      quote: this.pendingQuote,
      followChat: this.followChat,
      scrollOffsetY: this.followChat ? 0 : this.currentScrollOffsetY(),
      alwaysShowFullMessages: this.alwaysShowFullMessages
    });
  }

  private tryConsumePendingContinuation(): void {
    const hostId = this.store.currentHost?.id ?? '';
    const session = this.store.currentSession;
    const paneKey = session?.paneKey || session?.id || this.routeSessionKey || '';
    const providerId = session?.providerId || '';
    const restored = systemKits.continuationState.consumePendingRestore(hostId, paneKey, providerId);
    if (restored) {
      this.applyRestoredContinuation(restored);
    }
  }

  private applyRestoredContinuationIfMatching(restored: RichContinuationState): void {
    const hostId = this.store.currentHost?.id ?? '';
    const session = this.store.currentSession;
    const paneKey = session?.paneKey || session?.id || this.routeSessionKey || '';
    const providerId = session?.providerId || '';
    if (restored.hostId && hostId && restored.hostId !== hostId) {
      return;
    }
    const targetKey = restored.paneKey || restored.providerId;
    if (targetKey && paneKey && targetKey !== paneKey && (!providerId || targetKey !== providerId)) {
      return;
    }
    const consumed = systemKits.continuationState.consumePendingRestore(hostId, paneKey, providerId);
    this.applyRestoredContinuation(consumed ?? restored);
  }

  private applyRestoredContinuation(restored: RichContinuationState): void {
    if (restored.draftText.length > 0 && restored.draftText !== this.store.draft) {
      this.store.updateDraft(restored.draftText);
    }
    if (restored.quote && restored.quote.text.length > 0) {
      this.pendingQuote = {
        text: restored.quote.text,
        sourceLabel: restored.quote.sourceLabel,
        rowId: restored.quote.rowId
      };
    }
    if (this.alwaysShowFullMessages !== restored.alwaysShowFullMessages) {
      this.alwaysShowFullMessages = restored.alwaysShowFullMessages;
    }
    this.followChat = restored.followChat;
    if (!restored.followChat && restored.scrollOffsetY > 0) {
      const targetY = restored.scrollOffsetY;
      setTimeout(() => {
        try {
          this.chatScroll.scrollTo({ xOffset: 0, yOffset: targetY, animation: false });
        } catch {
          // Ignore scroll restore error if list not laid out
        }
      }, 120);
    }
  }

  private isDarkTheme(): boolean {
    if (this.store.themeIndex === 2) {
      return true;
    }
    if (this.store.themeIndex === 1) {
      return false;
    }
    return this.store.context?.config?.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }

  private chatRowEquals(a: ChatRow, b: ChatRow): boolean {
    if (a === b) {
      return true;
    }
    if (
      a.id !== b.id ||
      a.role !== b.role ||
      a.text !== b.text ||
      a.pending !== b.pending ||
      a.messageCategory !== b.messageCategory ||
      a.categoryDetail !== b.categoryDetail ||
      a.botItemNote?.noteId !== b.botItemNote?.noteId ||
      a.turnDurationMs !== b.turnDurationMs ||
      a.turnKey !== b.turnKey ||
      a.turnIsRunning !== b.turnIsRunning ||
      a.turnRecordDurationMs !== b.turnRecordDurationMs
    ) {
      return false;
    }
    const aTools = a.tools ?? [];
    const bTools = b.tools ?? [];
    if (aTools.length !== bTools.length) {
      return false;
    }
    for (let i = 0; i < aTools.length; i++) {
      if (
        aTools[i].state !== bTools[i].state ||
        aTools[i].output.length !== bTools[i].output.length ||
        aTools[i].summary !== bTools[i].summary ||
        aTools[i].taskList?.completedCount !== bTools[i].taskList?.completedCount ||
        aTools[i].taskList?.tasks.length !== bTools[i].taskList?.tasks.length
      ) {
        return false;
      }
      const aTasks = aTools[i].taskList?.tasks;
      const bTasks = bTools[i].taskList?.tasks;
      if (aTasks && bTasks) {
        for (let tIdx = 0; tIdx < aTasks.length; tIdx++) {
          if (aTasks[tIdx].status !== bTasks[tIdx].status || aTasks[tIdx].label !== bTasks[tIdx].label) {
            return false;
          }
        }
      }
    }
    const aSubs = a.subagents ?? [];
    const bSubs = b.subagents ?? [];
    if (aSubs.length !== bSubs.length) {
      return false;
    }
    for (let i = 0; i < aSubs.length; i++) {
      if (aSubs[i].state !== bSubs[i].state || aSubs[i].lastMessage.length !== bSubs[i].lastMessage.length) {
        return false;
      }
    }
    const aTasks = a.backgroundTasks ?? [];
    const bTasks = b.backgroundTasks ?? [];
    if (aTasks.length !== bTasks.length) {
      return false;
    }
    for (let i = 0; i < aTasks.length; i++) {
      if (aTasks[i].state !== bTasks[i].state) {
        return false;
      }
    }
    return true;
  }

  private runningToolName(): string {
    const start = Math.max(0, this.store.chat.length - 4);
    for (let i = this.store.chat.length - 1; i >= start; i--) {
      const tools = this.store.chat[i].tools;
      if (tools) {
        for (let idx = tools.length - 1; idx >= 0; idx--) {
          if (tools[idx].state === 'running') {
            return tools[idx].name;
          }
        }
      }
    }
    return '';
  }

  private runningSubagentLabel(): string {
    const start = Math.max(0, this.store.chat.length - 4);
    for (let i = this.store.chat.length - 1; i >= start; i--) {
      const subs = this.store.chat[i].subagents;
      if (subs) {
        for (let s = subs.length - 1; s >= 0; s--) {
          if (subs[s].state === 'working') {
            return subs[s].label;
          }
        }
      }
    }
    return '';
  }

  private activeLiveState(): OrcaLiveState {
    if (this.store.approvals.length > 0 || this.store.workerCards.length > 0 || this.activeQuestions.length > 0) {
      return 'needs_you';
    }
    if (this.store.sending || this.runningToolName() || this.runningSubagentLabel()) {
      return 'working';
    }
    const botState: string = this.resolvedActiveBot()?.state ?? '';
    const sessionRawState = this.store.currentSession?.raw?.['state'];
    const sessionState: string = typeof sessionRawState === 'string' ? (sessionRawState as string) : '';
    return normalizeOrcaLiveState(botState || sessionState);
  }

  private canStopActiveTurn(): boolean {
    const session = this.store.currentSession;
    if (!session || !this.store.chatMode) {
      return false;
    }
    const isRunning = this.store.runningTurnId.length > 0 || this.activeLiveState() === 'working';
    if (!isRunning) {
      return false;
    }
    if (session.terminal) {
      return true;
    }
    if (this.store.chatFence < 0) {
      return false;
    }
    return this.store.runningTurnId.length > 0 || this.store.hostSupportsConversationStop();
  }

  private activeStreamingPreview(): string {
    const raw = this.store.currentSession?.raw;
    if (!raw) {
      return '';
    }
    const statusObj = raw['status'] as Record<string, Object> | undefined;
    const rawPreview = raw['lastAssistantMessage'] ?? statusObj?.['lastAssistantMessage'];
    const previewText = typeof rawPreview === 'string' ? (rawPreview as string) : '';
    if (!previewText.trim()) {
      return '';
    }
    const rawIsTool = raw['lastAssistantMessageIsToolOutput'] ?? statusObj?.['lastAssistantMessageIsToolOutput'];
    const previewIsToolOutput = rawIsTool === true;
    const working = this.activeLiveState() === 'working';
    if (!working || previewIsToolOutput) {
      return '';
    }
    const chat = this.store.chat;
    let startIdx = 0;
    for (let i = chat.length - 1; i >= 0; i--) {
      const r = chat[i];
      if (!r || r.pending) {
        continue;
      }
      if (r.role === 'user' || (r.role === 'assistant' && r.text.trim().length > 0)) {
        startIdx = i;
        break;
      }
    }
    const summaries: ChatStreamingRowSummary[] = [];
    for (let i = startIdx; i < chat.length; i++) {
      const r = chat[i];
      summaries.push({
        role: r.role,
        text: r.text,
        pending: r.pending,
        hasTools: Boolean(r.tools && r.tools.length > 0)
      });
    }
    return deriveChatStreamingPreview(
      summaries,
      previewText,
      working,
      previewIsToolOutput
    );
  }

  private hasLiveStepActivity(): boolean {
    if (this.runningToolName() || this.runningSubagentLabel()) {
      return true;
    }
    const state = this.activeLiveState();
    if (state === 'monitoring') {
      return true;
    }
    const lastRow = this.store.chat.length > 0 ? this.store.chat[this.store.chat.length - 1] : null;
    if (lastRow && lastRow.role === 'reasoning') {
      return true;
    }
    return this.activeStreamingPreview().length > 0;
  }

  private isStreamingBannerVisible(): boolean {
    if (this.store.sessionOpening) {
      return false;
    }
    const state = this.activeLiveState();
    if (state !== 'working' && state !== 'monitoring') {
      return false;
    }
    // Avoid duplicating the live step banner when a running tool row in the transcript already names it.
    if (this.runningToolName().length > 0) {
      return false;
    }
    // Avoid repeating a bare "Working…" / "Responding…" banner when no real step or unarrived preview is active.
    return this.hasLiveStepActivity();
  }

  private streamingBannerLabel(): string {
    if (this.runningToolName()) {
      return t('session.screen.runningTool');
    }
    if (this.runningSubagentLabel()) {
      return t('session.screen.subagentWorking');
    }
    const state = this.activeLiveState();
    if (state === 'monitoring') {
      return t('common.status.monitoringProgress');
    }
    const lastRow = this.store.chat.length > 0 ? this.store.chat[this.store.chat.length - 1] : null;
    if (lastRow && lastRow.role === 'reasoning') {
      return t('session.screen.thinking');
    }
    return t('common.status.responding');
  }

  private streamingBannerDetail(): string {
    return this.runningToolName() || this.runningSubagentLabel() || this.activeStreamingPreview();
  }

  private currentChatKey(): string {
    const hostId = this.store.currentHost?.id ?? '';
    const sid = this.store.currentSession?.providerId || this.store.currentSession?.id || '';
    if (hostId && sid) {
      return `${hostId}|${sid}`;
    }
    return this.trackedSessionKey;
  }

  private isSessionWorkingForTurns(): boolean {
    const live = this.activeLiveState();
    return (
      live === 'working' ||
      live === 'monitoring' ||
      this.store.sending ||
      this.activeStreamingPreview().length > 0
    );
  }

  private toggleTurnExpanded(turnKey: string): void {
    const chatKey = this.currentChatKey();
    this.expandedTurnKeys = toggleExpandedTurnKey(chatKey, turnKey);
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.syncChatSource();
      });
    } catch {
      this.syncChatSource();
    }
  }

  private toggleAlwaysShowFullMessages(): void {
    systemKits.haptics.impact('selection');
    const chatKey = this.currentChatKey();
    const next = !this.alwaysShowFullMessages;
    setAlwaysShowFullMessages(chatKey, next);
    this.alwaysShowFullMessages = next;
    try {
      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
        this.syncChatSource();
      });
    } catch {
      this.syncChatSource();
    }
  }

  @Monitor('trackedChat', 'trackedSessionKey', 'rev', 'trackedTurnCollapseSignal')
  private onChatStoreChanged(): void {
    this.syncChatSource();
  }

  private syncChatSource(): void {
    const activeBot = this.resolvedActiveBot();
    const sessionKey = `${this.store.currentHost?.id ?? ''}|${this.store.selectedWorkspace}|${this.store.currentSession?.id ?? ''}|${this.store.currentSession?.providerId ?? ''}|${activeBot?.botId ?? ''}`;
    if (!this.lastSessionKey || this.lastSessionKey !== sessionKey) {
      if (this.lastSessionKey) {
        this.panelSheetOpen = false;
        this.newAgentSheetOpen = false;
        this.terminalPanelVisible = false;
        this.firstUnreadRowId = '';
        this.pendingQuote = null;
      }
      const chatKey = this.currentChatKey();
      const nextFull = getAlwaysShowFullMessages(chatKey);
      if (this.alwaysShowFullMessages !== nextFull) {
        this.alwaysShowFullMessages = nextFull;
      }
      this.expandedTurnKeys = getExpandedTurnKeys(chatKey);
      this.tryConsumePendingContinuation();
    }
    if (!this.firstUnreadRowId && activeBot?.unread && this.store.chat.length > 0) {
      for (let i = this.store.chat.length - 1; i >= 0; i--) {
        if (this.store.chat[i].role === 'assistant') {
          this.firstUnreadRowId = this.store.chat[i].id;
          break;
        }
      }
    }
    this.lastSessionKey = sessionKey;
    const hostId = this.store.currentHost?.id ?? '';
    const sessionProviderId = this.store.currentSession?.providerId ?? '';
    const draftTerminalKey = this.store.currentSession?.terminal || sessionProviderId;
    const attachKey = `${hostId}|${draftTerminalKey}`;
    if (attachKey !== this.lastAttachmentSessionKey) {
      this.lastAttachmentSessionKey = attachKey;
      this.resolvedThumbnails = {};
      this.loadingThumbnailKeys = [];
      this.pendingThumbnailRetry.clear();
      if (hostId && draftTerminalKey && !this.store.demoModeEnabled) {
        this.attachments = this.store.drafts?.getAttachments(hostId, draftTerminalKey) ?? [];
      } else {
        this.attachments = [];
      }
    } else if (hostId && this.pendingThumbnailRetry.size > 0 && this.store.connectedIds.includes(hostId)) {
      const toRetry: PickedAttachment[] = [];
      this.pendingThumbnailRetry.forEach((item: PickedAttachment) => toRetry.push(item));
      this.pendingThumbnailRetry.clear();
      for (let i = 0; i < toRetry.length; i++) {
        void this.restoreAttachmentThumbnail(toRetry[i]);
      }
    }
    const optKey = `${hostId}|${sessionProviderId}`;
    if (hostId && sessionProviderId && optKey !== this.lastOptionsSessionKey) {
      this.lastOptionsSessionKey = optKey;
      void this.refreshSessionOptions(hostId, sessionProviderId);
    }
    const timelineEntries = buildCollapsedChatTimeline(this.store.chat, {
      isBotSession: activeBot !== null,
      isSessionWorking: this.isSessionWorkingForTurns(),
      expandedTurnKeys: new Set<string>(this.expandedTurnKeys),
      alwaysShowFullMessages: this.alwaysShowFullMessages,
      firstUnreadRowId: this.firstUnreadRowId
    });
    this.chatSource.syncItems(
      timelineEntries,
      (entry: ChatTimelineEntry, idx: number) => timelineEntryKey(entry, idx),
      (a: ChatTimelineEntry, b: ChatTimelineEntry) =>
        timelineEntryEquals(a, b, (ra: ChatRow, rb: ChatRow) => this.chatRowEquals(ra, rb))
    );
    if (this.followChat && this.store.chatMode && this.store.chat.length > this.lastChatCount) {
      setTimeout(() => {
        if (this.followChat && this.store.chatMode) {
          this.chatScroll.scrollEdge(Edge.Bottom);
        }
      }, 60);
    }
    this.lastChatCount = this.store.chat.length;
  }

  private dismissOpenSheet(): boolean {
    if (this.panelSheetOpen) {
      this.panelSheetOpen = false;
      return true;
    }
    if (this.terminalPanelVisible) {
      this.terminalPanelVisible = false;
      return true;
    }
    if (this.newAgentSheetOpen) {
      this.newAgentSheetOpen = false;
      return true;
    }
    if (this.filePreviewOpen) {
      this.filePreviewOpen = false;
      return true;
    }
    if (this.leaveSheetOpen) {
      this.leaveSheetOpen = false;
      return true;
    }
    return false;
  }

  private handleSessionBackRequest(): boolean {
    if (this.dismissOpenSheet()) {
      return true;
    }
    this.requestLeave();
    return true;
  }

  private handleSessionEscapeKey(): boolean {
    const now = Date.now();
    if (now - this.lastEscHandledAt < 80) {
      return true;
    }
    if (this.dismissOpenSheet()) {
      this.lastEscHandledAt = now;
      return true;
    }
    if (!this.store.chatMode && this.store.currentSession?.terminal) {
      this.lastEscHandledAt = now;
      void this.store.sendTerminalBytes('\x1b');
      return true;
    }
    return false;
  }

  private currentHostSummary(): HostSummary | null {
    const host = this.store.currentHost;
    return host ? this.store.hostSummary(host) : null;
  }

  private isHostDisconnected(): boolean {
    if (this.store.demoModeEnabled) {
      return false;
    }
    const summary = this.currentHostSummary();
    return summary !== null && !summary.connected;
  }

  private isHostAuthFailed(): boolean {
    const summary = this.currentHostSummary();
    return summary !== null && summary.state === 'auth-failed';
  }

  private isHostReconnecting(): boolean {
    const summary = this.currentHostSummary();
    return this.reconnectingHost || (summary !== null && (summary.state === 'connecting' || summary.state === 'handshaking'));
  }

  private hostStatusText(): string {
    const summary = this.currentHostSummary();
    if (!summary || summary.connected) {
      return '';
    }
    const effectiveState = this.reconnectingHost ? 'connecting' : summary.state;
    return connectionStateLabel(effectiveState, this.store.language);
  }

  private hostConnectionDiagnostic(): string {
    const host = this.store.currentHost;
    const summary = this.currentHostSummary();
    if (!host || !summary || summary.connected) {
      return '';
    }
    if (this.isHostReconnecting()) {
      return t('hosts.tab.reconnecting');
    }
    return hostOfflineDiagnosticText(this.store, host, summary);
  }

  private async handleReconnectHost(): Promise<void> {
    const host = this.store.currentHost;
    if (!host || this.reconnectingHost) {
      return;
    }
    systemKits.haptics.impact('selection');
    this.reconnectingHost = true;
    try {
      await this.store.reconnectHost(host.id);
      if (this.store.connectedIds.includes(host.id)) {
        const session = this.store.currentSession;
        if (session?.terminal) {
          this.store.terminalEpoch++;
          void this.readTerminalState(session);
        } else if (session?.providerId && this.store.chatMode) {
          this.store.startChat();
        }
      }
    } finally {
      this.reconnectingHost = false;
    }
  }

  private requestLeave(): void {
    if (this.store.draft.trim().length > 0 || this.attachments.length > 0) {
      this.leaveSheetOpen = true;
      return;
    }
    this.exitSession();
  }

  private exitSession(): void {
    const sid = this.store.currentSession?.providerId ?? '';
    if (sid) {
      clearCachedSessionQuestions(sid);
    }
    this.terminalRevision++;
    this.terminalPanelVisible = false;
    this.railRevision++;
    clearTimeout(this.railTimer);
    this.store.stopChat();
    this.store.currentSession = null;
    this.store.notify();
    this.onBack();
  }

  private botMatchesActiveContext(bot: HomeRow, hostId: string, sessionId: string, workspaceId: string): boolean {
    if (hostId && bot.hostId && bot.hostId !== hostId) {
      return false;
    }
    if (workspaceId && (workspaceId === `bot:${bot.botId}` || (!!bot.workspace && workspaceId === bot.workspace))) {
      return true;
    }
    if (sessionId) {
      if (bot.botSession === sessionId) {
        return true;
      }
      if (
        this.store.activeBotId === bot.botId &&
        this.store.botDetailChats.some((chat: BotChatEntry) => chat.id === sessionId)
      ) {
        return true;
      }
      return false;
    }
    return !workspaceId && !this.store.currentSession && this.store.activeBotId === bot.botId;
  }

  private resolvedActiveBot(): HomeRow | null {
    if (this.store.currentSession?.terminal) {
      return null;
    }
    const hostId = this.store.currentHost?.id ?? '';
    const sessionId = this.store.currentSession?.providerId ?? '';
    const workspaceId = this.store.selectedWorkspace;
    const activeBot = this.store.activeBotRow;
    if (activeBot && this.botMatchesActiveContext(activeBot, hostId, sessionId, workspaceId)) {
      return activeBot;
    }
    const list = hostId ? (this.store.hostBotsByHost.get(hostId) ?? this.store.feedBots) : this.store.feedBots;
    for (const bot of list) {
      if (this.botMatchesActiveContext(bot, hostId, sessionId, workspaceId)) {
        return bot;
      }
    }
    return null;
  }

  private sessionSubtitle(): string {
    const ws = this.store.workspaces.find((w: Workspace) => w.id === this.store.selectedWorkspace);
    if (ws?.name) {
      return ws.name;
    }
    const bot = this.resolvedActiveBot();
    if (bot) {
      const hostName = this.store.displayHostName(bot.hostId || this.store.currentHost?.id || '', bot.desktopName || this.store.currentHost?.name || '');
      return hostName ? `${bot.title} · ${hostName}` : bot.title;
    }
    return this.store.displayHostName(this.store.currentHost?.id ?? '', this.store.currentHost?.name ?? '');
  }

  private panelCount(): number {
    return this.resolvedActiveBot() ? 4 : 3;
  }

  private async refreshSessionOptions(hostId: string, sessionId: string): Promise<void> {
    if (!hostId || !sessionId) {
      return;
    }
    const seq = ++this.optionsLoadSeq;
    this.optionsLoading = true;
    try {
      const client = this.transportClient(hostId);
      const agentId = this.store.currentSession?.agent || this.resolvedActiveBot()?.botAgent || '';
      const worktreeId = this.store.selectedWorkspace || this.resolvedActiveBot()?.workspace || '';
      const opts = await this.store.loadSessionOptions(hostId, sessionId);
      void this.store.catalogStore.refreshPairedServerAsks(hostId);
      const slashCatalog = await loadAgentSlashCatalog(
        client,
        sessionId,
        agentId,
        worktreeId,
        this.store.language
      );
      if (`${this.store.currentHost?.id ?? ''}|${this.store.currentSession?.providerId ?? ''}` === `${hostId}|${sessionId}`) {
        if (opts) {
          this.sessionOptions = opts;
          this.planFirst = opts.planFirst;
        }
        this.supportsInteractionMode = slashCatalog.supportsInteractionMode;
        this.slashCommands = slashCatalog.commands.map((entry: AgentSlashCommandEntry): QuickSlashCommand => ({
          id: entry.id,
          command: entry.command,
          label: entry.label,
          description: entry.description
        }));
      }
    } finally {
      if (seq === this.optionsLoadSeq) {
        this.optionsLoading = false;
      }
    }
  }

  private async loadMentionCandidates(): Promise<void> {
    const hostId = this.store.currentHost?.id ?? '';
    const worktreeId = this.store.selectedWorkspace;
    if (!hostId || !worktreeId) {
      return;
    }
    const list = await this.store.listWorkspaceFilesAndSkills(hostId, worktreeId);
    if (list.length > 0) {
      this.mentionCandidates = list;
    }
  }

  private async handleCloseSessionTab(tab: SessionTab): Promise<void> {
    const hostId = this.store.currentHost?.id ?? '';
    const worktreeId = this.store.selectedWorkspace;
    if (!hostId || !worktreeId) {
      return;
    }
    systemKits.haptics.impact('light');
    const ok = await this.store.closeWorkspaceTab(hostId, worktreeId, tab);
    if (ok) {
      this.store.setBanner(t('session.screen.tabClosed'), false);
    }
  }

  private async handleCloseBotChat(chat: BotChatEntry): Promise<void> {
    const hostId = this.store.currentHost?.id ?? '';
    const botId = this.resolvedActiveBot()?.botId || this.store.activeBotId;
    if (!hostId || !botId || !chat.id) {
      return;
    }
    systemKits.haptics.impact('light');
    const ok = await this.store.closeBotChatTab(hostId, botId, chat.id);
    if (ok) {
      this.store.setBanner(t('session.screen.chatTabClosed'), false);
    }
  }

  private ensurePanelDataLoaded(index: number): void {
    const bot = this.resolvedActiveBot();
    const hostId = this.store.currentHost?.id ?? '';
    if (bot) {
      const botId = bot.botId || this.store.activeBotId;
      if (hostId && botId) {
        if ((index === 0 || index === 1 || index === 3) && !this.store.botDetailLoading) {
          void this.store.loadBotDetail(hostId, botId);
        }
        if (index === 2 && !this.store.botDetailAutomationsLoading) {
          void this.store.loadBotAutomations(hostId, botId);
        }
      }
      return;
    }
    if (index === 0) {
      this.historyError = '';
      void this.runTerminalAction('history');
    } else if (index === 1 && hostId && this.store.currentSession) {
      void this.refreshSessionTabs(this.store.currentSession, hostId);
    } else if (index === 2) {
      this.quickCommandError = '';
      void this.runTerminalAction('quick');
    }
  }

  private openPanelSheet(index: number): void {
    const clamped = Math.max(0, Math.min(this.panelCount() - 1, index));
    systemKits.haptics.impact('selection');
    this.panelIndex = clamped;
    this.ensurePanelDataLoaded(clamped);
    if (this.panelSheetOpen) {
      try {
        this.panelSwiper.changeIndex(clamped, true);
      } catch {}
    } else {
      this.panelSheetOpen = true;
    }
  }

  private stepPanel(delta: number): void {
    const count = this.panelCount();
    if (count <= 1) {
      return;
    }
    const next = (this.panelIndex + delta + count) % count;
    systemKits.haptics.impact('selection');
    this.panelIndex = next;
    this.ensurePanelDataLoaded(next);
    try {
      if (delta < 0) {
        this.panelSwiper.showPrevious();
      } else {
        this.panelSwiper.showNext();
      }
    } catch {}
  }

  private onPanelSwiped(index: number): void {
    if (index === this.panelIndex) {
      return;
    }
    this.panelIndex = index;
    this.ensurePanelDataLoaded(index);
  }

  private availableHostBots(): HomeRow[] {
    const hostId = this.store.currentHost?.id ?? '';
    return hostId ? (this.store.hostBotsByHost.get(hostId) ?? this.store.feedBots) : this.store.feedBots;
  }

  private async createNewAgentChatById(agentId: string): Promise<void> {
    const activeBot = this.resolvedActiveBot();
    const workspace = (activeBot?.workspace && activeBot.workspace.length > 0 ? activeBot.workspace : '') || this.store.selectedWorkspace;
    if (!workspace) {
      return;
    }
    const ok = await this.store.createChatByAgentId(workspace, agentId);
    if (ok) {
      this.splitHandle = '';
      this.store.kits?.haptics.notify('success');
    }
  }

  private async createNewBrowserTab(): Promise<void> {
    const workspace = this.store.selectedWorkspace;
    if (workspace) {
      const ok = await this.store.createBrowserTab(workspace);
      if (ok) {
        this.store.kits?.haptics.notify('success');
        return;
      }
    }
    this.onOpenBrowser('http://localhost:3000');
  }

  private async createNewMarkdownNote(): Promise<void> {
    const workspace = this.store.selectedWorkspace;
    if (!workspace) {
      return;
    }
    const ok = await this.store.createMarkdownNoteTab(workspace);
    if (ok) {
      this.store.kits?.haptics.notify('success');
    }
  }

  private async startNewBotHomeChat(): Promise<void> {
    const bot = this.resolvedActiveBot();
    const hostId = this.store.currentHost?.id ?? '';
    const botId = bot?.botId || this.store.activeBotId;
    if (!hostId || !botId) {
      return;
    }
    const ok = await this.store.resetBotHomeChat(hostId, botId);
    if (ok) {
      this.splitHandle = '';
      this.store.kits?.haptics.notify('success');
    }
  }

  private async startNewBotSideChatFor(peerBotId: string = ''): Promise<void> {
    const bot = this.resolvedActiveBot();
    const hostId = this.store.currentHost?.id ?? '';
    const botId = bot?.botId || this.store.activeBotId;
    if (!hostId || !botId) {
      return;
    }
    const targetPeer = peerBotId && peerBotId !== botId ? peerBotId : undefined;
    const ok = await this.store.createBotSideChat(hostId, botId, targetPeer);
    if (ok) {
      this.splitHandle = '';
      this.store.kits?.haptics.notify('success');
    }
  }

  private currentBreakpoint(): BreakpointType {
    return this.screenWidthVp > 0 ? computeBreakpoint(this.screenWidthVp) : getWindowMetrics().windowBreakpoint;
  }

  private openBotLinkedChat(chatId: string): void {
    const bot = this.resolvedActiveBot();
    const hostId = this.store.currentHost?.id ?? '';
    const botId = bot?.botId || this.store.activeBotId;
    if (!chatId || chatId === this.store.currentSession?.providerId) {
      return;
    }
    this.splitHandle = '';
    const matchedChat = this.store.botDetailChats.find((c: BotChatEntry) => c.id === chatId);
    const nextTab = new SessionTab(
      chatId,
      matchedChat?.title || bot?.title || 'Bot',
      '',
      '',
      bot?.botAgent || this.store.currentSession?.agent || '',
      chatId,
      '',
      chatId
    );
    if (hostId && botId) {
      this.store.activeBotHostId = hostId;
      this.store.activeBotId = botId;
    }
    this.store.prepareSession(nextTab);
  }

  private resolvedHostPlatform(): string {
    const hostId = this.store.currentHost?.id ?? '';
    const hostPlat = hostId ? this.store.hostPlatformMap.get(hostId)?.['platform'] : undefined;
    if (typeof hostPlat === 'string') {
      return hostPlat as string;
    }
    const compPlat = this.store.computerPlatform['platform'];
    return typeof compPlat === 'string' ? (compPlat as string) : '';
  }

  @Computed
  private get railTarget(): string {
    const session = this.store.currentSession;
    if (!session?.terminal || this.store.chatMode || !this.isAppForeground || (!this.store.smartRail && !this.moreKeysOpen && !!session.providerId && !!this.chatAction)) {
      return '';
    }
    return this.trackedSessionKey + '|' + session.terminal;
  }

  @Monitor('railTarget')
  private scheduleRailRefresh(): void {
    this.railRevision++;
    clearTimeout(this.railTimer);
    const session = this.store.currentSession;
    const hostId = this.store.currentHost?.id;
    if (!session?.terminal || !hostId || !this.railTarget) {
      return;
    }
    this.railTimer = setTimeout(() => {
      void this.refreshRail(session, hostId);
    }, 4000);
  }

  private isRailTarget(session: SessionTab, hostId: string): boolean {
    return this.store.currentHost?.id === hostId && this.store.currentSession?.id === session.id &&
      this.store.currentSession?.terminal === session.terminal && this.railTarget.length > 0;
  }

  private async refreshRail(session: SessionTab, hostId: string): Promise<void> {
    const revision = this.railRevision;
    if (this.isRailTarget(session, hostId)) {
      await this.refreshSessionTabs(session, hostId, revision);
    }
    if (revision === this.railRevision && this.isRailTarget(session, hostId)) {
      this.scheduleRailRefresh();
    }
  }

  private async refreshSessionTabs(session: SessionTab, hostId: string, poll?: number): Promise<void> {
    const client = this.transportClient(hostId);
    const workspace = this.store.selectedWorkspace;
    if (!client || !workspace) {
      return;
    }
    const request = ++this.tabReadRevision;
    const previous = this.store.sessions;
    try {
      const tabs = await loadSessions(client, workspace);
      const current = this.store.currentSession;
      if (request !== this.tabReadRevision || (poll !== undefined && poll !== this.railRevision) ||
        this.store.currentHost?.id !== hostId || this.store.selectedWorkspace !== workspace ||
        this.store.sessions !== previous || current?.id !== session.id || current.terminal !== session.terminal ||
        current.providerId !== session.providerId) {
        return;
      }
      this.store.sessions = tabs;
      const latest = tabs.find((tab: SessionTab) => tab.terminal === session.terminal && tab.id === session.id);
      if (latest && session.terminal && !this.store.chatMode && (latest.providerId || !session.providerId)) {
        this.store.currentSession = latest;
        if (latest.providerId !== session.providerId || latest.transcriptPath !== session.transcriptPath ||
          latest.agent !== session.agent || (!this.chatAction && !!latest.providerId)) {
          this.chatAction = '';
          void this.readTerminalState(latest);
        }
      }
      this.store.notify();
    } catch {
      // Keep the last successful list while the host reconnects.
    }
  }

  private async readTerminalState(tab: SessionTab): Promise<void> {
    const host = this.store.currentHost;
    const client = host ? this.transportClient(host.id) : null;
    if (!host || !client || !tab.terminal) {
      return;
    }
    const request = ++this.displayReadRevision;
    const revision = this.terminalRevision;
    const caps = this.store.service?.capabilities.get(host.id) ?? [];
    try {
      const state = await readTerminalDisplayState(client, tab, this.store.selectedWorkspace, caps);
      if (request !== this.displayReadRevision || revision !== this.terminalRevision ||
        this.store.currentSession?.terminal !== tab.terminal || this.store.currentSession?.providerId !== tab.providerId ||
        this.store.currentHost?.id !== host.id) {
        return;
      }
      if (state.terminalMode) {
        this.terminalMode = state.terminalMode;
      }
      this.chatAction = state.chatAction;
      this.workerKept = state.workerKept;
    } catch {
      // Non-fatal
    }
  }

  private workspaceMenuAllowed(): boolean {
    const ws = this.store.selectedWorkspace;
    if (!ws || ws.startsWith('folder:') || ws.startsWith('bot:') || ws === 'global-floating-terminal') {
      return false;
    }
    return this.resolvedActiveBot() === null;
  }

  private canContinueInTerminal(): boolean {
    const session = this.store.currentSession;
    const hostId = this.store.currentHost?.id ?? '';
    if (!session || session.terminal || !session.providerId || !this.workspaceMenuAllowed()) {
      return false;
    }
    return canForkChatToTerminal(session.agent, this.store.service?.capabilities.get(hostId) ?? []);
  }

  private pairedTab(): SessionTab | undefined {
    const pair = this.chatTerminalPair;
    const tab = this.store.currentSession;
    if (!pair || !tab || pair.hostId !== this.store.currentHost?.id || pair.workspace !== this.store.selectedWorkspace) {
      return undefined;
    }
    if (tab.id === pair.chatId && tab.providerId === pair.providerId && !tab.terminal) {
      return this.store.sessions.find((item: SessionTab) => item.id === pair.terminalId && item.terminal === pair.handle);
    }
    if (tab.id === pair.terminalId && tab.terminal === pair.handle) {
      return this.store.sessions.find((item: SessionTab) => item.id === pair.chatId && item.providerId === pair.providerId && !item.terminal);
    }
    return undefined;
  }

  private switchChatSurface(): void {
    const tab = this.store.currentSession;
    if (!tab || this.terminalPanelBusy || !this.store.connectedIds.includes(this.store.currentHost?.id ?? '')) {
      return;
    }
    const paired = this.pairedTab();
    if (paired) {
      this.splitHandle = '';
      this.chatAction = '';
      this.store.prepareSession(paired);
      if (paired.terminal) {
        void this.readTerminalState(paired);
      }
    } else if (this.canContinueInTerminal()) {
      void this.runTerminalAction('continueInTerminal');
    } else if (tab.terminal && tab.providerId && this.chatAction === 'toggle') {
      if (this.store.chatMode) {
        this.store.stopChat();
      } else {
        this.store.startChat();
      }
    } else {
      return;
    }
    systemKits.haptics.impact('selection');
  }

  private canRenameChatSession(): boolean {
    const session = this.store.currentSession;
    const hostId = this.store.currentHost?.id ?? '';
    if (!session || session.terminal || !session.providerId) {
      return false;
    }
    const caps = this.store.service?.capabilities.get(hostId) ?? [];
    return caps.includes(AGENT_SESSION_PHONE_RENAME_RUNTIME_CAPABILITY);
  }

  private canCloseCurrentTab(): boolean {
    const session = this.store.currentSession;
    if (!session) {
      return false;
    }
    return this.store.sessions.some((item: SessionTab) => item.id === session.id);
  }

  private hasSessionMenuItems(): boolean {
    const session = this.store.currentSession;
    if (!session) {
      return false;
    }
    if (session.terminal || this.store.chatMode) {
      return true;
    }
    if (this.canContinueInTerminal() || this.canRenameChatSession()) {
      return true;
    }
    if (this.workspaceMenuAllowed() || this.store.sessions.filter((tab: SessionTab) => !!tab.terminal).length > 1 || !!this.splitHandle) {
      return true;
    }
    return this.canCloseCurrentTab();
  }

  private effectiveTabCount(): number {
    if (this.resolvedActiveBot()) {
      return this.store.activeBotTabCount(this.store.currentSession?.providerId);
    }
    return this.store.openTabCount();
  }

  private swipeWorkspaceTab(delta: number): void {
    if (delta === 0) {
      return;
    }
    if (this.resolvedActiveBot()) {
      const chats = this.store.activeBotChats();
      if (chats.length <= 1) {
        return;
      }
      const currentProviderId = this.store.currentSession?.providerId ?? '';
      const currentSessionId = this.store.currentSession?.id ?? '';
      const currentIdx = chats.findIndex(
        (chat: BotChatEntry) => chat.id === currentProviderId || chat.id === currentSessionId
      );
      if (currentIdx < 0) {
        return;
      }
      const targetIdx = currentIdx + delta;
      if (targetIdx < 0 || targetIdx >= chats.length) {
        return;
      }
      systemKits.haptics.impact('selection');
      this.openBotLinkedChat(chats[targetIdx].id);
      return;
    }
    const tabs = this.store.sessions;
    if (tabs.length <= 1) {
      return;
    }
    const currentIdx = tabs.findIndex((tab: SessionTab) => tab.id === this.store.currentSession?.id);
    if (currentIdx < 0) {
      return;
    }
    const targetIdx = currentIdx + delta;
    if (targetIdx < 0 || targetIdx >= tabs.length) {
      return;
    }
    const target = tabs[targetIdx];
    systemKits.haptics.impact('selection');
    this.splitHandle = '';
    this.store.prepareSession(target);
    if (target.terminal) {
      void this.readTerminalState(target);
    }
  }

  private currentBotPendingCount(): number {
    const activeNeedsYou = this.store.needsYouBotItemsCount();
    if (activeNeedsYou > 0 || !this.store.botDetailLoading) {
      return activeNeedsYou;
    }
    return this.resolvedActiveBot()?.needsYou ?? 0;
  }

  private showPanel(kind: TerminalPanelKind): void {
    if (!this.resolvedActiveBot() && (kind === 'history' || kind === 'quick')) {
      this.openPanelSheet(kind === 'history' ? 0 : 2);
      return;
    }
    this.terminalPanelKind = kind;
    this.terminalPanelError = '';
    this.terminalRows = [];
    this.terminalPanelVisible = true;
    if (kind === 'quick' || kind === 'history') {
      void this.runTerminalAction(kind);
    }
  }

  private async pressSmartKey(key: SmartKey): Promise<void> {
    const host = this.store.currentHost;
    const session = this.store.currentSession;
    const client = host ? this.transportClient(host.id) : null;
    if (!host || !session?.terminal || !client || this.store.sending || this.store.chatMode) {
      return;
    }
    this.store.sending = true;
    this.store.notify();
    try {
      const tabs = await loadSessions(client, this.store.selectedWorkspace);
      const live = tabs.find((tab: SessionTab) => tab.terminal === session.terminal && tab.id === session.id);
      const action = live?.keys.find((k: SmartKey) => JSON.stringify(k) === JSON.stringify(key));
      if (!action || !this.isRailTarget(session, host.id) || this.store.chatMode) {
        this.store.setBanner(t('session.screen.smartKeyStateChanged'), true);
        return;
      }
      for (let i = 0; i < action.writes.length; i++) {
        if (i > 0) {
          await new Promise<void>((done) => {
            setTimeout(done, smartKeyDelay);
          });
        }
        if (!this.isRailTarget(session, host.id)) {
          return;
        }
        const outcome = await this.store.commands.sendCommand(
          client,
          session.terminal,
          action.writes[i],
          false,
          this.store.commands.getClientId(host.id)
        );
        if (outcome !== 'accepted') {
          this.store.setBanner(t('session.screen.smartKeyUnconfirmed'), true);
          return;
        }
      }
      this.store.kits?.haptics.impact('light');
    } catch (error) {
      this.store.setBanner((error as Error).message, true);
    } finally {
      this.store.sending = false;
      this.store.notify();
    }
  }

  private async runTerminalAction(
    action: string,
    targets: SessionTab[] = [],
    row?: Record<string, Object>,
    renameText: string = '',
    quickDraft?: QuickCommandDraft
  ): Promise<void> {
    const tab = this.store.currentSession;
    const host = this.store.currentHost;
    const client = host ? this.transportClient(host.id) : null;
    const isHistoryAction = action === 'history';
    const isQuickAction = action === 'quick' || action === 'saveQuick' || action === 'deleteQuick';
    if (!tab || !host || !client) {
      return;
    }
    if (isHistoryAction ? this.historyBusy : (isQuickAction ? this.quickCommandBusy : this.terminalPanelBusy)) {
      return;
    }
    const revision = this.terminalRevision;
    const workspace = this.store.selectedWorkspace;
    const ws = this.store.workspaces.find((item: Workspace) => item.id === workspace);
    const caps = this.store.service?.capabilities.get(host.id) ?? [];
    const sourceKey = this.trackedSessionKey;
    const isCurrent = (): boolean => revision === this.terminalRevision && this.store.currentSession !== null &&
      ((action !== 'continueInTerminal' && action !== 'rename') || sourceKey === this.trackedSessionKey);
    if (isHistoryAction) {
      this.historyBusy = true;
      this.historyError = '';
    } else if (isQuickAction) {
      this.quickCommandBusy = true;
      this.quickCommandError = '';
    } else {
      this.terminalPanelBusy = true;
      this.terminalPanelError = '';
    }
    try {
      if (action === 'mode') {
        if (!tab.terminal) {
          return;
        }
        const mode = this.terminalMode === 'desktop' ? 'auto' : 'desktop';
        const nextMode = await setTerminalDisplayModeOnClient(
          client,
          tab.terminal,
          mode,
          this.subscriberId || undefined,
          this.phoneCols,
          this.phoneRows
        );
        if (isCurrent() && nextMode === mode) {
          this.terminalMode = mode;
        }
        return;
      }
      if (action === 'worker') {
        if (!tab.terminal) {
          return;
        }
        const kept = await setWorkerTerminalKeepOpenOnClient(client, tab.terminal, false);
        if (isCurrent()) {
          this.workerKept = kept;
        }
        return;
      }
      if (action === 'clear') {
        if (!tab.terminal) {
          return;
        }
        await clearTerminalBufferOnClient(client, tab.terminal);
        if (isCurrent()) {
          this.store.terminalEpoch++;
          this.store.notify();
        }
        return;
      }
      if (action === 'quick' || action === 'saveQuick' || action === 'deleteQuick') {
        const repoId = String(ws?.raw['repoId'] ?? '');
        const mutationDraft: QuickCommandMutationDraft | undefined = quickDraft
          ? {
              id: quickDraft.id || undefined,
              label: quickDraft.label,
              body: quickDraft.body,
              agent: quickDraft.agent,
              appendEnter: quickDraft.appendEnter,
              projectScope: quickDraft.projectScope
            }
          : undefined;
        const rows = await mutateTerminalQuickCommandsOnClient(
          client,
          action as 'quick' | 'saveQuick' | 'deleteQuick',
          repoId,
          mutationDraft,
          row?.['id']
        );
        if (isCurrent()) {
          this.terminalPanelKind = 'quick';
          this.quickCommandRows = rows;
          this.terminalRows = rows;
        }
        return;
      }
      if (action === 'history') {
        const result = await listAiVaultHistorySessions(client, this.historyScope, ws, this.store.workspaces);
        this.historyScopePaths = result.scopePaths;
        if (isCurrent()) {
          this.historyRows = result.sessions;
          this.terminalRows = result.sessions;
        }
        return;
      }

      let nextId = tab.id;
      let nextSession = '';
      if (action === 'continue') {
        if (!tab.terminal) {
          return;
        }
        nextSession = await continueTerminalInChatOnClient(client, workspace, tab.raw, caps, isCurrent);
      } else if (action === 'continueInTerminal') {
        if (tab.terminal || !tab.providerId) {
          return;
        }
        const created = await createTerminalTabOnClient(client, workspace, tab.id, tab.providerId);
        if (!created.tabId) {
          throw new Error(t('application.workspaceCreate.terminalListPending'));
        }
        nextId = created.tabId;
      } else if (action === 'rename') {
        const trimmed = renameText.trim();
        await renameSessionOnClient(client, tab, trimmed);
        if (!tab.terminal && tab.providerId) {
          if (!isCurrent()) {
            return;
          }
          this.store.sessionStore.updateChatTitle(trimmed);
          this.terminalPanelVisible = false;
          if (this.resolvedActiveBot()) {
            this.store.botDetailStore.updateChatTitle(host.id, tab.providerId, trimmed);
            this.store.notify();
            this.store.botDetailStore.refreshActiveBotDetailIfMatching(host.id);
            return;
          }
          this.store.notify();
        }
        void this.store.service?.refresh(host.id).catch(() => {});
      } else if (action === 'close') {
        await closeBulkSessionTabsOnClient(
          client,
          workspace,
          tab.id,
          targets,
          isCurrent,
          (closedTab: SessionTab) => {
            this.store.sessions = this.store.sessions.filter((item: SessionTab) => item.id !== closedTab.id);
          }
        );
      } else if (action === 'launch' && row) {
        nextId = await launchQuickCommandInWorkspace(
          client,
          this.store.commands,
          host.id,
          workspace,
          tab.id,
          row,
          isCurrent
        );
      } else if (action === 'resume' && row) {
        const key = host.id + '|' + workspace + '|' + String(row['id']);
        const mutation = this.resumeMutations.get(key) ?? util.generateRandomUUID(true);
        this.resumeMutations.set(key, mutation);
        nextId = await resumeHistorySessionOnClient(
          client,
          workspace,
          row,
          mutation,
          this.store.sessions,
          this.store.workspaces,
          isCurrent
        );
        this.resumeMutations.delete(key);
      }

      if (!isCurrent()) {
        return;
      }
      const tabs = await loadSessions(client, workspace);
      if (!isCurrent()) {
        return;
      }
      this.store.sessions = tabs;
      this.terminalPanelVisible = false;
      if (action === 'continueInTerminal') {
        const fork = tabs.find((item: SessionTab) => item.id === nextId && !!item.terminal);
        if (!fork) {
          throw new Error(t('application.workspaceCreate.terminalListPending'));
        }
        this.chatTerminalPair = {
          hostId: host.id, workspace, chatId: tab.id, providerId: tab.providerId,
          terminalId: fork.id, handle: fork.terminal
        };
        this.splitHandle = '';
        this.chatAction = '';
        this.store.prepareSession(fork);
        void this.readTerminalState(fork);
        this.store.setBanner(t('session.screen.tuiBranchCreated'), false);
        return;
      }
      const next = nextSession
        ? tabs.find((item: SessionTab) => item.providerId === nextSession)
        : (tabs.find((item: SessionTab) => item.id === nextId) ?? activeSessionTabOf(tabs));
      if (nextSession && !next) {
        throw new Error(t('session.errors.chatCreatedRefresh'));
      }
      if (!next) {
        this.exitSession();
      } else if (next.id === tab.id) {
        this.store.currentSession = next;
        this.store.notify();
      } else {
        this.store.prepareSession(next);
        if (next.terminal) {
          void this.readTerminalState(next);
        }
      }
    } catch (error) {
      if (isCurrent()) {
        if (isHistoryAction) {
          this.historyError = (error as Error).message;
        } else if (isQuickAction) {
          this.quickCommandError = (error as Error).message;
        } else if (this.terminalPanelVisible) {
          this.terminalPanelError = (error as Error).message;
        } else {
          this.store.setBanner((error as Error).message, true);
        }
      }
    } finally {
      if (revision === this.terminalRevision) {
        if (isHistoryAction) {
          this.historyBusy = false;
        } else if (isQuickAction) {
          this.quickCommandBusy = false;
        } else {
          this.terminalPanelBusy = false;
        }
      }
    }
  }

  private confirmCloseTabs(others: boolean): void {
    const tab = this.store.currentSession;
    if (!tab) {
      return;
    }
    if (!others) {
      void this.runTerminalAction('close', [tab]);
      return;
    }
    const targets = selectBulkCloseTabs(this.store.sessions, tab.id);
    const params: I18nParams = {};
    params['count'] = targets.length;
    showConfirmDialog({
      title: t('session.screen.closeOtherTabs'),
      message: t('session.screen.confirmCloseOtherTabs_one', params),
      confirmLabel: t('session.screen.close'),
      cancelLabel: t('session.screen.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.runTerminalAction('close', targets);
      }
    });
  }

  private persistDraftAttachments(next: PickedAttachment[]): void {
    this.attachments = next;
    const hostId = this.store.currentHost?.id ?? '';
    const key = this.store.currentSession?.terminal || this.store.currentSession?.providerId || '';
    if (hostId && key && !this.store.demoModeEnabled) {
      this.store.drafts?.setAttachments(hostId, key, next);
    }
  }

  private async restoreAttachmentThumbnail(item: PickedAttachment): Promise<void> {
    if (item.kind !== 'image' || !item.uri) {
      return;
    }
    if (this.resolvedThumbnails[item.uri] || this.loadingThumbnailKeys.includes(item.uri)) {
      return;
    }
    const hostId = this.store.currentHost?.id ?? '';
    const client = hostId ? this.transportClient(hostId) : null;
    if (!hostId || !client || !client.isAuthenticated()) {
      this.pendingThumbnailRetry.set(item.uri, item);
      return;
    }
    this.loadingThumbnailKeys = this.loadingThumbnailKeys.concat(item.uri);
    const worktreeId = this.store.selectedWorkspace || this.resolvedActiveBot()?.workspace || '';
    try {
      const resolved = await readHostComposerImageUri(client, worktreeId, item.uri);
      if (resolved) {
        const nextMap: Record<string, string> = {};
        const keys = Object.keys(this.resolvedThumbnails);
        for (let i = 0; i < keys.length; i++) {
          nextMap[keys[i]] = this.resolvedThumbnails[keys[i]];
        }
        nextMap[item.uri] = resolved;
        this.resolvedThumbnails = nextMap;
        this.pendingThumbnailRetry.delete(item.uri);
      } else if (!client.isAuthenticated()) {
        this.pendingThumbnailRetry.set(item.uri, item);
      }
    } finally {
      this.loadingThumbnailKeys = this.loadingThumbnailKeys.filter((k: string) => k !== item.uri);
    }
  }

  private async handleComposerSend(text: string, picked: PickedAttachment[], enter: boolean): Promise<void> {
    const hostId = this.store.currentHost?.id ?? '';
    const session = this.store.currentSession;
    const sessionKey = this.trackedSessionKey;
    const quote = this.pendingQuote;
    let prompt = text;
    const isStructuredChat = Boolean(this.store.chatMode && session && !session.terminal && session.providerId);
    if (isStructuredChat && session && hostId) {
      const agentId = session.agent || this.resolvedActiveBot()?.botAgent || '';
      const parsed = parseAgentSessionInteractionCommand(agentId, text);
      if (parsed !== null) {
        const isZh = this.store.language.toLowerCase().startsWith('zh');
        const client = this.transportClient(hostId);
        if (!client || !client.isAuthenticated()) {
          this.store.setBanner(
            isZh ? '当前未连接，未能切换模式，消息未发送。' : 'Not connected; mode was not switched and message was not sent.',
            true
          );
          return;
        }
        const switchResult = await switchInteractionModeConfirmed(
          client,
          session.providerId,
          this.store.chatFence,
          parsed.mode
        );
        if (sessionKey !== this.trackedSessionKey) {
          return;
        }
        if (switchResult.status !== 'accepted') {
          const notice = switchResult.status === 'unconfirmed'
            ? (isZh ? '未能确认模式切换，消息未发送。' : 'Could not confirm mode switch; message was not sent.')
            : (switchResult.error || (isZh ? '切换模式失败，消息未发送。' : 'Failed to switch mode; message was not sent.'));
          this.store.setBanner(notice, true);
          return;
        }
        const nextPlanFirst = parsed.mode === 'plan';
        this.planFirst = nextPlanFirst;
        if (this.sessionOptions) {
          this.sessionOptions = {
            models: this.sessionOptions.models,
            efforts: this.sessionOptions.efforts,
            permissionModes: this.sessionOptions.permissionModes,
            currentModel: this.sessionOptions.currentModel,
            currentEffort: this.sessionOptions.currentEffort,
            currentPermissionMode: this.sessionOptions.currentPermissionMode,
            planFirst: nextPlanFirst,
            contextUsage: this.sessionOptions.contextUsage,
            commands: this.sessionOptions.commands
          };
        }
        void this.refreshSessionOptions(hostId, session.providerId);

        if (parsed.prompt.length === 0 && picked.length === 0) {
          this.store.updateDraft('');
          this.store.kits?.haptics.impact('light');
          this.store.setBanner(
            nextPlanFirst
              ? (isZh ? '已切换到计划模式' : 'Switched to Plan mode')
              : (isZh ? '已切换到默认模式' : 'Switched to Default mode'),
            false
          );
          return;
        }

        prompt = parsed.prompt;
      }
    }

    const finalText = quote ? formatQuotedPrompt(quote, prompt) : prompt;
    const outcome = await this.store.sendText(finalText, enter, picked);
    const receipt = composerReceipt(outcome === 'accepted', sessionKey === this.trackedSessionKey,
      this.pendingQuote === quote, finalText !== text, this.store.draft === text);
    if (!receipt.accepted) {
      return;
    }
    if (receipt.clearQuote) {
      this.pendingQuote = null;
    }
    if (receipt.clearDraft) {
      this.store.updateDraft('');
    }
    if (this.attachments === picked) {
      this.persistDraftAttachments([]);
    }
    this.syncRichContinuationState();
  }

  private handleQuoteReply(quote: ComposerQuote): void {
    const normalized = normalizeQuotedText(quote.text);
    if (!normalized) {
      return;
    }
    this.pendingQuote = {
      text: normalized,
      sourceLabel: quote.sourceLabel,
      rowId: quote.rowId
    };
    this.syncRichContinuationState();
    try {
      this.getUIContext().getFocusController().requestFocus('orca-composer');
    } catch {}
  }

  private async handlePickFile(): Promise<void> {
    if (!this.store.kits) {
      return;
    }
    const picked = await this.store.kits.files.pickDocuments({ maxSelectNumber: 5 });
    if (picked.length > 0) {
      this.persistDraftAttachments(this.attachments.concat(picked));
    }
  }

  private async handlePickImage(): Promise<void> {
    if (!this.store.kits) {
      return;
    }
    const picked = await this.store.kits.photos.pickMedia({ maxSelectNumber: 5, allowVideo: false });
    if (picked.length > 0) {
      this.persistDraftAttachments(this.attachments.concat(picked));
    }
  }

  private async probeDesktopSpeechAvailability(): Promise<boolean> {
    const hostId = this.store.currentHost?.id ?? '';
    const client = hostId ? this.transportClient(hostId) : null;
    const probe = await this.desktopSpeech.probeAvailability(
      client,
      this.store.selectedWorkspace || undefined,
      t('session.screen.dictationLocale')
    );
    this.desktopDictationAvailable = probe.available;
    this.desktopDictationModelId = probe.modelId;
    return probe.available;
  }

  private async handleToggleDictationEngine(): Promise<void> {
    if (this.isDictating || this.isDictationTranscribing) {
      return;
    }
    if (this.dictationEngine === 'local') {
      const available = await this.probeDesktopSpeechAvailability();
      if (!available) {
        this.store.setBanner(t('session.dictation.desktopNoReadyModel'), false);
        return;
      }
      this.dictationEngine = 'desktop';
      this.store.setBanner(t('session.dictation.switchedToDesktop'), false);
    } else {
      this.dictationEngine = 'local';
      this.store.setBanner(t('session.dictation.switchedToLocal'), false);
    }
  }

  private releaseDictationKeepAwake(): void {
    if (!this.store.keepScreenOn) {
      void this.store.kits?.keepAwake.setKeepScreenOn(false);
    }
  }

  private async startDesktopDictation(
    baseDraft: string,
    anchor: MobileDictationAnchor | null
  ): Promise<boolean> {
    if (!this.store.kits) {
      return false;
    }
    const hostId = this.store.currentHost?.id ?? '';
    const client = hostId ? this.transportClient(hostId) : null;
    if (!client) {
      this.store.setBanner(t('session.dictation.desktopDisconnected'), true);
      return false;
    }
    const granted = await systemKits.dictation.ensureMicrophonePermission();
    if (!granted) {
      this.store.setBanner(t('platform.dictation.micPermissionDenied'), true);
      return false;
    }
    if (!this.desktopDictationAvailable) {
      const ready = await this.probeDesktopSpeechAvailability();
      if (!ready) {
        this.store.setBanner(t('session.dictation.desktopNoReadyModel'), true);
        return false;
      }
    }
    this.activeDictationEngine = 'desktop';
    const started = await this.desktopSpeech.start(
      client,
      {
        worktreeId: this.store.selectedWorkspace || undefined,
        modelId: this.desktopDictationModelId || undefined
      },
      {
        onPartialResult: (text: string) => {
          const next = insertDictationText(baseDraft, text, anchor);
          this.store.updateDraft(next.text);
        },
        onFinalResult: (text: string) => {
          if (text) {
            const next = insertDictationText(baseDraft, text, anchor);
            this.store.updateDraft(next.text);
            this.composerSelStart = next.caret;
            this.composerSelEnd = next.caret;
          }
          this.isDictating = false;
          this.isDictationTranscribing = false;
          this.releaseDictationKeepAwake();
        },
        onError: (message: string) => {
          this.isDictating = false;
          this.isDictationTranscribing = false;
          this.releaseDictationKeepAwake();
          this.store.setBanner(message, true);
        },
        onStateChange: (recording: boolean) => {
          this.isDictating = recording;
          if (!recording && !this.isDictationTranscribing) {
            this.releaseDictationKeepAwake();
          }
        },
        onTranscribingChange: (transcribing: boolean) => {
          this.isDictationTranscribing = transcribing;
          if (!transcribing && !this.isDictating) {
            this.releaseDictationKeepAwake();
          }
        }
      }
    );
    if (!started) {
      this.isDictating = false;
      this.isDictationTranscribing = false;
      this.releaseDictationKeepAwake();
    }
    return started;
  }

  private async handleToggleDictation(): Promise<void> {
    if (!this.store.kits || this.isDictationTranscribing) {
      return;
    }
    if (this.isDictating) {
      if (this.activeDictationEngine === 'desktop' || this.desktopSpeech.isRecording()) {
        await this.desktopSpeech.stopAndFinish();
      } else {
        await this.store.kits.dictation.stopListening();
        this.isDictating = false;
        this.releaseDictationKeepAwake();
      }
      return;
    }
    if (!this.store.keepScreenOn) {
      void this.store.kits.keepAwake.setKeepScreenOn(true);
    }
    const baseDraft = this.store.draft;
    const anchor: MobileDictationAnchor | null = this.composerSelStart >= 0
      ? {
          start: Math.min(this.composerSelStart, baseDraft.length),
          end: Math.max(Math.min(this.composerSelStart, baseDraft.length), Math.min(this.composerSelEnd, baseDraft.length)),
          text: baseDraft
        }
      : null;

    if (this.dictationEngine === 'desktop') {
      await this.startDesktopDictation(baseDraft, anchor);
      return;
    }

    this.activeDictationEngine = 'local';
    let startingLocal = true;
    let receivedLocalResult = false;
    let fallbackTriggered = false;
    const tryDesktopFallback = async (localErrorMessage: string): Promise<boolean> => {
      if (fallbackTriggered || receivedLocalResult) {
        return false;
      }
      fallbackTriggered = true;
      const available = await this.probeDesktopSpeechAvailability();
      if (!available) {
        return false;
      }
      this.store.setBanner(t('session.dictation.fallbackToDesktop'), false);
      const started = await this.startDesktopDictation(baseDraft, anchor);
      if (!started && localErrorMessage) {
        this.store.setBanner(localErrorMessage, true);
      }
      return started;
    };

    const res = await this.store.kits.dictation.startListening(
      { language: t('session.screen.dictationLocale') },
      {
        onPartialResult: (text: string) => {
          receivedLocalResult = true;
          const next = insertDictationText(baseDraft, text, anchor);
          this.store.updateDraft(next.text);
        },
        onFinalResult: (text: string) => {
          receivedLocalResult = true;
          if (text) {
            const next = insertDictationText(baseDraft, text, anchor);
            this.store.updateDraft(next.text);
            this.composerSelStart = next.caret;
            this.composerSelEnd = next.caret;
          }
          this.isDictating = false;
          this.releaseDictationKeepAwake();
        },
        onError: (code: number, message: string) => {
          if (startingLocal) {
            return;
          }
          if (code !== 201 && !receivedLocalResult && !fallbackTriggered) {
            void tryDesktopFallback(message).then((switched: boolean) => {
              if (!switched) {
                this.isDictating = false;
                this.releaseDictationKeepAwake();
                this.store.setBanner(message, true);
              }
            });
            return;
          }
          this.isDictating = false;
          this.releaseDictationKeepAwake();
          this.store.setBanner(message, true);
        },
        onStateChange: (listening: boolean) => {
          if (this.activeDictationEngine !== 'local') {
            return;
          }
          this.isDictating = listening;
          if (!listening) {
            this.releaseDictationKeepAwake();
          }
        }
      }
    );
    startingLocal = false;
    if (!res.ok) {
      if (res.code !== 201) {
        const switched = await tryDesktopFallback(res.message);
        if (switched) {
          return;
        }
      }
      this.isDictating = false;
      this.releaseDictationKeepAwake();
      this.store.setBanner(res.message, true);
    }
  }

  private openCurrentWorkspaceTool(route: string): void {
    systemKits.haptics.impact('selection');
    const hostId = this.store.currentHost?.id ?? '';
    const wsId = this.store.selectedWorkspace;
    if (!hostId || !wsId) {
      return;
    }
    const ws = this.store.workspaces.find((item: Workspace) => item.id === wsId) ?? null;
    const navInfo = this.queryNavigationInfo();
    if (navInfo && navInfo.pathStack) {
      navInfo.pathStack.pushPathByName(
        route,
        ws
          ? new WorkspaceToolParam(hostId, ws.id, ws.name, ws.path)
          : new WorkspaceToolParam(hostId, wsId, this.store.currentSession?.title || wsId, ''),
        true
      );
    }
  }

  private async createNewTerminal(): Promise<void> {
    const host = this.store.currentHost;
    const workspace = this.store.selectedWorkspace;
    const client = host ? this.transportClient(host.id) : null;
    if (!host || !workspace || !client || this.creatingTerminal) {
      return;
    }
    this.creatingTerminal = true;
    try {
      const created = await createTerminalTabOnClient(client, workspace, this.store.currentSession?.id);
      const tabs = await loadSessions(client, workspace);
      this.store.sessions = tabs;
      const next = created.tabId
        ? (tabs.find((item: SessionTab) => item.id === created.tabId) ?? activeSessionTabOf(tabs))
        : activeSessionTabOf(tabs);
      if (next) {
        this.splitHandle = '';
        this.store.prepareSession(next);
        if (next.terminal) {
          void this.readTerminalState(next);
        }
        this.store.kits?.haptics.notify('success');
      } else {
        this.store.notify();
      }
    } catch (error) {
      this.store.setBanner((error as Error).message, true);
    } finally {
      this.creatingTerminal = false;
    }
  }

  private currentSplitSession(): SessionTab | undefined {
    if (!this.splitHandle) {
      return undefined;
    }
    return this.store.sessions.find(
      (tab: SessionTab) => tab.terminal === this.splitHandle && tab.id !== this.store.currentSession?.id
    );
  }

  private shareCodeText(code: string, lang: string): void {
    let title = t('session.screen.codeSnippetTitle');
    if (lang) {
      const p: I18nParams = {};
      p['lang'] = lang;
      title = t('session.screen.codeLangTitle', p);
    }
    void this.store.kits?.share.shareText({ title: title, text: code });
  }

  @Builder
  private terminalPanelSheet() {
    TerminalPanels({
      panelKind: this.terminalPanelKind,
      busy: this.terminalPanelBusy,
      errorMessage: this.terminalPanelError,
      initialName: this.store.currentSession?.title ?? '',
      rows: this.terminalRows,
      paneWidth: this.paneWidth,
      currentSplitLayout: this.store.splitLayout,
      currentWorkspacePath: this.store.workspaces.find((w: Workspace) => w.id === this.store.selectedWorkspace)?.path ?? '',
      historyScopePaths: this.historyScopePaths,
      onHistoryScopeChange: (scope: HistoryScope) => {
        this.historyScope = scope;
        void this.runTerminalAction('history');
      },
      onRenameCancel: () => {
        this.terminalPanelVisible = false;
      },
      onRenameSave: (newName: string) => void this.runTerminalAction('rename', [], undefined, newName),
      onSelectLayout: (layout: string) => {
        this.store.setSplitLayout(layout);
        this.splitHandle = this.store.sessions.find((tab: SessionTab) => !!tab.terminal && tab.id !== this.store.currentSession?.id)?.terminal ?? '';
        if (this.store.chatMode) {
          this.store.stopChat();
        }
        this.terminalPanelVisible = false;
      },
      onClearSplit: () => {
        this.splitHandle = '';
        this.terminalPanelVisible = false;
      },
      onLaunchQuickCommand: (row: Record<string, Object>) => void this.runTerminalAction('launch', [], row),
      onSaveQuickCommand: (draft: QuickCommandDraft) => void this.runTerminalAction('saveQuick', [], undefined, '', draft),
      onDeleteQuickCommand: (row: Record<string, Object>) => void this.runTerminalAction('deleteQuick', [], row),
      onResumeHistory: (row: Record<string, Object>) => void this.runTerminalAction('resume', [], row),
      onSwitchPanel: (kind: TerminalPanelKind) => {
        this.terminalPanelKind = kind;
      },
      onError: (msg: string) => {
        this.terminalPanelError = msg;
      }
    })
  }

  @Builder
  private unifiedPanelSheetBuilder() {
    UnifiedPanelSheetView({
      store: this.store,
      rev: this.rev,
      panelIndex: this.panelIndex,
      breakpoint: this.currentBreakpoint(),
      activeBot: this.resolvedActiveBot(),
      terminalPanelKind: this.terminalPanelKind,
      historyBusy: this.historyBusy,
      historyError: this.historyError,
      historyRows: this.historyRows,
      quickCommandBusy: this.quickCommandBusy,
      quickCommandError: this.quickCommandError,
      quickCommandRows: this.quickCommandRows,
      paneWidth: this.paneWidth,
      historyScopePaths: this.historyScopePaths,
      creatingTerminal: this.creatingTerminal,
      availableBots: this.availableHostBots(),
      panelSwiper: this.panelSwiper,
      onSelectTab: (idx: number) => this.openPanelSheet(idx),
      onStepPanel: (delta: number) => this.stepPanel(delta),
      onPanelSwiped: (idx: number) => this.onPanelSwiped(idx),
      onClose: () => {
        this.panelSheetOpen = false;
      },
      onOpenBotLinkedChat: (chatId: string) => this.openBotLinkedChat(chatId),
      onStartNewBotHomeChat: () => void this.startNewBotHomeChat(),
      onStartNewBotSideChat: () => void this.startNewBotSideChatFor(),
      onStartNewBotSideChatFor: (peerBotId: string) => void this.startNewBotSideChatFor(peerBotId),
      onCreateNewAgentChatById: (agentId: string) => void this.createNewAgentChatById(agentId),
      onOpenNewAgentSheet: () => {
        this.newAgentSheetOpen = true;
      },
      onCreateNewTerminal: () => void this.createNewTerminal(),
      onCreateNewBrowserTab: () => void this.createNewBrowserTab(),
      onCreateNewMarkdownNote: () => void this.createNewMarkdownNote(),
      onSelectSession: (tab: SessionTab) => {
        if (tab.id !== this.store.currentSession?.id) {
          this.splitHandle = '';
          this.store.prepareSession(tab);
          if (tab.terminal) {
            void this.readTerminalState(tab);
          }
        }
      },
      onCloseSessionTab: (tab: SessionTab) => void this.handleCloseSessionTab(tab),
      onCloseBotChat: (chat: BotChatEntry) => void this.handleCloseBotChat(chat),
      onHistoryScopeChange: (scope: HistoryScope) => {
        this.historyScope = scope;
        void this.runTerminalAction('history');
      },
      onRenameSave: (newName: string) => void this.runTerminalAction('rename', [], undefined, newName),
      onSelectLayout: (layout: string) => {
        this.store.setSplitLayout(layout);
        this.splitHandle = this.store.sessions.find((tab: SessionTab) => !!tab.terminal && tab.id !== this.store.currentSession?.id)?.terminal ?? '';
        if (this.store.chatMode) {
          this.store.stopChat();
        }
      },
      onClearSplit: () => {
        this.splitHandle = '';
      },
      onLaunchQuickCommand: (row: Record<string, Object>) => void this.runTerminalAction('launch', [], row),
      onSaveQuickCommand: (draft: QuickCommandDraft) => void this.runTerminalAction('saveQuick', [], undefined, '', draft),
      onDeleteQuickCommand: (row: Record<string, Object>) => void this.runTerminalAction('deleteQuick', [], row),
      onResumeHistory: (row: Record<string, Object>) => void this.runTerminalAction('resume', [], row),
      onSwitchTerminalPanelKind: (nextKind: TerminalPanelKind) => {
        this.terminalPanelKind = nextKind;
      },
      onTerminalPanelError: (kind: TerminalPanelKind, msg: string) => {
        if (kind === 'history') {
          this.historyError = msg;
        } else {
          this.quickCommandError = msg;
        }
      }
    })
  }

  @Builder
  private newAgentSheetBuilder() {
    NewAgentChatSheetView({
      agents: this.store.enabledAgentsForHost(this.store.currentHost?.id ?? ''),
      defaultAgentId: chatAgents[this.store.selectedAgent]?.id ?? this.store.defaultAgentForHost(this.store.currentHost?.id ?? ''),
      onSelectAgent: (agentId: string) => {
        this.store.kits?.haptics.impact('light');
        void this.createNewAgentChatById(agentId);
      },
      onClose: () => {
        this.newAgentSheetOpen = false;
      }
    })
  }

  private resolveSessionWorktreeSelector(): string {
    const bot = this.resolvedActiveBot();
    let raw = this.store.selectedWorkspace || bot?.workspace || '';
    if (raw.startsWith('bot:')) {
      raw = bot?.workspace || '';
    }
    if (!raw) {
      return '';
    }
    return raw.startsWith('id:') ? raw : `id:${raw}`;
  }

  private async openWorkspaceFilePreview(target: ResolvedMarkdownFileLink, fromChatAttachment: boolean): Promise<void> {
    const hostId = this.store.currentHost?.id ?? '';
    const selector = this.resolveSessionWorktreeSelector();
    if (!hostId || !selector || !this.store.service) {
      this.store.setBanner(t('files.harmony.unableToOpenFile'), true);
      return;
    }
    const parts = target.relativePath.split('/');
    this.filePreviewName = parts[parts.length - 1] || target.relativePath;
    this.filePreviewPath = target.relativePath;
    this.filePreviewFromAttachment = fromChatAttachment;
    this.filePreviewAsSource = false;
    this.filePreviewContent = '';
    this.filePreviewLoading = true;
    this.filePreviewOpen = true;
    try {
      const rawSelector = selector.startsWith('id:') ? selector.slice(3) : selector;
      const execHost = this.store.catalogStore.effectiveExecutionHostForWorkspace(hostId, rawSelector);
      const content = await readWorkspaceFilePreview(
        this.store.service.scopedClient(hostId, execHost),
        selector,
        target.relativePath
      );
      this.filePreviewContent = content || t('files.harmony.emptyOrBinary');
    } catch (err) {
      const msg = (err as Error).message || t('files.harmony.unableToOpenFile');
      this.filePreviewOpen = false;
      this.store.setBanner(msg, true);
    } finally {
      this.filePreviewLoading = false;
    }
  }

  private handleChatOpenLink(url: string, fromPreviewSheet: boolean = false): void {
    const target = resolveMarkdownFileLinkTarget(
      url,
      fromPreviewSheet ? this.filePreviewPath : '',
      fromPreviewSheet ? this.filePreviewFromAttachment : true
    );
    if (target) {
      void this.openWorkspaceFilePreview(target, false);
      return;
    }
    if (url.startsWith('http://') || url.startsWith('https://')) {
      this.onOpenBrowser(url);
      return;
    }
    this.store.setBanner(t('files.harmony.unableToOpenFile'), true);
  }

  @Builder
  private chatFilePreviewSheetBuilder() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.filePreviewName,
        cancelLabel: t('common.close'),
        actionLabel: this.store.kits && this.filePreviewContent ? t('common.copy') : '',
        actionEnabled: !this.filePreviewLoading && this.filePreviewContent.length > 0,
        onCancel: () => {
          this.filePreviewOpen = false;
        },
        onAction: () => {
          void this.store.kits?.pasteboard.copyText(this.filePreviewContent);
          this.store.setBanner(t('files.harmony.copiedContent'), false);
        }
      })

      if (!this.filePreviewLoading && isMarkdownFilePath(this.filePreviewPath)) {
        Row({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.XXS }) {
            Button(t('files.harmony.previewMode'), { type: ButtonType.Capsule })
              .height(30)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(!this.filePreviewAsSource ? FontWeight.Medium : FontWeight.Normal)
              .backgroundColor(!this.filePreviewAsSource ? $r('app.color.orca_button_primary_bg') : Color.Transparent)
              .fontColor(!this.filePreviewAsSource ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_muted'))
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.filePreviewAsSource = false;
              })
            Button(t('files.harmony.sourceMode'), { type: ButtonType.Capsule })
              .height(30)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(this.filePreviewAsSource ? FontWeight.Medium : FontWeight.Normal)
              .backgroundColor(this.filePreviewAsSource ? $r('app.color.orca_button_primary_bg') : Color.Transparent)
              .fontColor(this.filePreviewAsSource ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_muted'))
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.filePreviewAsSource = true;
              })
          }
          .padding(2)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_composer_control'))
          Blank()
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      }

      if (this.filePreviewLoading) {
        Column() {
          OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else {
        Scroll() {
          if (isMarkdownFilePath(this.filePreviewPath) && !this.filePreviewAsSource) {
            MarkdownMessageView({
              content: this.filePreviewContent,
              isDark: this.isDarkTheme(),
              fontSize: 15,
              role: 'assistant',
              showBubble: false,
              onCopyCode: (code: string) => {
                void this.store.kits?.pasteboard.copyText(code);
                this.store.setBanner(t('files.harmony.copiedContent'), false);
              },
              onOpenLink: (url: string) => this.handleChatOpenLink(url, true)
            })
          } else {
            Text(this.filePreviewContent)
              .fontSize($r('app.float.orca_codedense_size'))
              .lineHeight($r('app.float.orca_codedense_line'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_foreground'))
              .width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
        }
        .align(Alignment.TopStart)
        .layoutWeight(1)
        .width('100%')
        .padding(OrcaSpacing.MD)
        .margin({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
        })
        .backgroundColor($r('app.color.orca_chat_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private leaveDraftSheetBuilder() {
    LeaveDraftSheet({
      draftPreview: this.store.draft,
      attachmentCount: this.attachments.length,
      onKeepDraftAndLeave: () => {
        this.leaveSheetOpen = false;
        this.exitSession();
      },
      onDiscardAndLeave: () => {
        this.leaveSheetOpen = false;
        this.store.updateDraft('');
        this.persistDraftAttachments([]);
        this.exitSession();
      },
      onContinueEditing: () => {
        this.leaveSheetOpen = false;
      }
    })
  }

  build() {
    Column() {
      Column() {
        SessionHeaderBar({
          title: this.store.currentSession?.title ?? t('session.screen.terminal'),
          subtitle: this.sessionSubtitle(),
          liveState: this.activeLiveState(),
          chatMode: this.store.chatMode,
          activeBot: this.resolvedActiveBot(),
          agentId: this.store.currentSession?.agent ?? '',
          breakpoint: this.currentBreakpoint(),
          paneCompact: this.paneCompact,
          botPendingCount: this.currentBotPendingCount(),
          hasHost: this.store.currentHost !== null,
          tabCount: this.effectiveTabCount(),
          showSessionMenu: this.hasSessionMenuItems(),
          isTerminalSession: !!this.store.currentSession?.terminal,
          hasProviderId: !!this.store.currentSession?.providerId,
          chatAction: this.chatAction,
          terminalMode: this.terminalMode,
          workerKept: this.workerKept,
          canContinueInTerminal: this.canContinueInTerminal(),
          hasPairedTab: !!this.pairedTab(),
          onSwitchSurface: () => this.switchChatSurface(),
          canRenameChatSession: this.canRenameChatSession(),
          workspaceMenuAllowed: this.workspaceMenuAllowed(),
          supportsAiVault: Boolean(
            this.store.service?.capabilities.get(this.store.currentHost?.id ?? '')?.includes('aiVault.v1')
          ),
          hasMultipleTerminalOrSplit:
            this.store.sessions.filter((tab: SessionTab) => !!tab.terminal).length > 1 || !!this.splitHandle,
          canCloseCurrentTab: this.canCloseCurrentTab(),
          hasOtherClosableTabs: Boolean(
            this.store.currentSession && selectBulkCloseTabs(this.store.sessions, this.store.currentSession.id).length > 0
          ),
          menuEnabled: !this.terminalPanelBusy && this.store.connectedIds.includes(this.store.currentHost?.id ?? ''),
          alwaysShowFullMessages: this.alwaysShowFullMessages,
          canStop: this.canStopActiveTurn(),
          stoppingTurn: this.store.stoppingTurn,
          showSidebarToggle: this.canToggleSplitSidebar,
          sidebarCollapsed: this.splitSidebarCollapsed,
          hostDisconnected: this.isHostDisconnected(),
          hostAuthFailed: this.isHostAuthFailed(),
          hostReconnecting: this.isHostReconnecting(),
          hostStatusText: this.hostStatusText(),
          onToggleSidebar: () => this.onToggleSplitSidebar(),
          onToggleAlwaysShowFullMessages: () => this.toggleAlwaysShowFullMessages(),
          onStopTurn: () => {
            void this.store.cancelActiveTurn();
          },
          onBackTap: () => {
            this.store.kits?.haptics.impact('selection');
            this.requestLeave();
          },
          onSwipeTab: (delta: number) => this.swipeWorkspaceTab(delta),
          onCloseHub: () => {},
          onOpenBotItems: () => this.openPanelSheet(0),
          onOpenBotChats: () => this.openPanelSheet(1),
          onOpenBotFiles: () => {
            systemKits.haptics.impact('selection');
            const bot = this.resolvedActiveBot();
            const hostId = this.store.currentHost?.id ?? '';
            const botId = bot?.botId || this.store.activeBotId;
            if (hostId && botId) {
              void this.store.openBotFiles(hostId, botId);
            }
          },
          onOpenBotAutomations: () => this.openPanelSheet(2),
          onOpenHistory: () => {
            systemKits.haptics.impact('selection');
            this.showPanel('history');
          },
          onOpenFiles: () => this.openCurrentWorkspaceTool(ROUTE_FILES),
          onToggleHub: () => this.openPanelSheet(this.resolvedActiveBot() ? 3 : 1),
          onToggleChatMode: () => {
            if (this.store.chatMode) {
              this.store.stopChat();
            } else {
              this.store.startChat();
            }
          },
          onContinueInChat: () => void this.runTerminalAction('continue'),
          onContinueInTerminal: () => void this.runTerminalAction('continueInTerminal'),
          onToggleDisplayMode: () => void this.runTerminalAction('mode'),
          onRename: () => this.showPanel('rename'),
          onClearTerminal: () => void this.runTerminalAction('clear'),
          onAllowWorkerAutoClose: () => void this.runTerminalAction('worker'),
          onOpenQuickCommands: () => this.showPanel('quick'),
          onOpenLayout: () => this.showPanel('layout'),
          onCloseCurrentTab: () => this.confirmCloseTabs(false),
          onCloseOtherTabs: () => this.confirmCloseTabs(true)
        })
      }
      .width('100%')
      .bindSheet(
        this.panelSheetOpen!!,
        this.unifiedPanelSheetBuilder(),
        orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.LARGE)
      )

      if (this.isHostDisconnected()) {
        Row({ space: OrcaSpacing.SM }) {
          SymbolGlyph(
            this.isHostReconnecting()
              ? $r('sys.symbol.arrow_clockwise')
              : $r('sys.symbol.exclamationmark_triangle_fill')
          )
            .fontSize(OrcaIconSize.MD)
            .fontColor([
              this.isHostAuthFailed()
                ? $r('app.color.orca_destructive')
                : $r('app.color.orca_question')
            ])
          Text(this.hostConnectionDiagnostic())
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.isHostAuthFailed()) {
            Button(t('home.computers.pairComputer'), { type: ButtonType.Capsule })
              .height(32)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_button_primary_fg'))
              .backgroundColor($r('app.color.orca_destructive'))
              .responseRegion({ x: -4, y: -6, width: '110%', height: OrcaTouch.MIN_TARGET })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.store.openPairingSheet();
              })
          } else {
            Button(
              this.isHostReconnecting() ? t('hosts.tab.reconnecting') : t('hosts.devices.reconnect'),
              { type: ButtonType.Capsule }
            )
              .height(32)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_button_secondary_fg'))
              .backgroundColor($r('app.color.orca_button_secondary_bg'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .enabled(!this.isHostReconnecting())
              .opacity(this.isHostReconnecting() ? 0.6 : 1)
              .responseRegion({ x: -4, y: -6, width: '110%', height: OrcaTouch.MIN_TARGET })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .onClick(() => {
                void this.handleReconnectHost();
              })
          }
        }
        .width('100%')
        .constraintSize({ minHeight: 42 })
        .padding({
          left: OrcaSpacing.MD + getWindowMetrics().cutoutLeftVp,
          right: OrcaSpacing.MD + getWindowMetrics().cutoutRightVp,
          top: OrcaSpacing.XS,
          bottom: OrcaSpacing.XS
        })
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_separator') })
        .alignItems(VerticalAlign.Center)
        .transition(BANNER_TRANSITION)
      }

      Column() {
        Stack() {
          if (this.store.currentSession?.terminal && this.store.currentHost && this.store.service) {
            TerminalPane({
              client: this.transportClient(this.store.currentHost.id) ?? undefined,
              commands: this.store.commands,
              hostId: this.store.currentHost.id,
              handle: this.store.currentSession.terminal,
              epoch: this.store.terminalEpoch,
              fontSize: this.store.terminalFont,
              fontFamily: this.store.terminalFontFamily === 'monospace' ? 'system' : this.store.terminalFontFamily,
              isDark: this.isDarkTheme(),
              terminalTheme: this.store.currentSession.terminalTheme,
              splitSession: this.currentSplitSession(),
              splitLayout: this.store.splitLayout,
              agentId: this.store.currentSession.keyProfile,
              smartKeys: this.store.currentSession.keys,
              customKeys: this.store.customTerminalKeys,
              showSmartRail: this.store.smartRail,
              showKeyDock: !this.store.chatMode,
              hiddenKeys: this.store.hiddenKeys,
              sending: this.store.sending,
              hostPlatform: this.resolvedHostPlatform(),
              onMode: (mode: string) => {
                this.terminalMode = mode;
              },
              onFontSizeChange: (nextSize: number) => {
                this.store.setTerminalFont(nextSize);
              },
              onSubscriber: (id: string, cols: number, rows: number) => {
                this.subscriberId = id;
                this.phoneCols = cols;
                this.phoneRows = rows;
              },
              onSendText: (text: string, enter: boolean) => void this.store.sendText(text, enter),
              onSendSequence: (bytes: string) => void this.store.sendTerminalBytes(bytes),
              onPressSmartKey: (key: SmartKey) => void this.pressSmartKey(key),
              onAddCustomKey: (label: string, sequence: string, enter: boolean) => {
                this.store.addCustomTerminalKey(label, sequence, enter);
              },
              onRemoveCustomKey: (id: string) => {
                this.store.removeCustomTerminalKey(id);
              },
              onSwapSplitSession: (tab: SessionTab) => {
                const prior = this.store.currentSession?.terminal ?? '';
                this.store.prepareSession(tab);
                this.splitHandle = prior;
              },
              onCloseSplit: () => {
                this.splitHandle = '';
              },
              onCopyText: (text: string) => {
                void this.store.kits?.pasteboard.copyText(text);
                this.store.setBanner(t('session.screen.copiedTerminalText'), false);
              },
              onOpenLink: (url: string) => this.onOpenBrowser(url),
              onMoreKeysToggle: (open: boolean) => {
                this.moreKeysOpen = open;
              },
              onHapticTap: () => {
                this.store.kits?.haptics.impact('selection');
              },
              onError: (msg: string) => this.store.setBanner(msg, true)
            })
              .width('100%')
              .height('100%')
              .visibility(this.store.chatMode ? Visibility.Hidden : Visibility.Visible)
              .hitTestBehavior(this.store.chatMode ? HitTestMode.None : HitTestMode.Default)
              .enabled(!this.store.chatMode)
              .focusable(!this.store.chatMode)
              .onAreaChange((_old, area) => {
                this.paneWidth = Number(area.width);
              })
          }
          if (this.store.chatMode || (!this.store.currentSession?.terminal && this.store.sessionOpening)) {
            Column() {
              if (this.store.chat.length === 0) {
              ChatEmptyStateView({
                activeBot: this.resolvedActiveBot(),
                sessionTitle: this.store.currentSession?.title ?? '',
                sessionAgent: this.store.currentSession?.agent ?? '',
                sessionOpening: this.store.sessionOpening,
                chatFence: this.store.chatFence,
                breakpoint: this.currentBreakpoint()
              })
            } else {
              Stack({ alignContent: Alignment.BottomEnd }) {
                List({ space: OrcaSpacing.XSM, scroller: this.chatScroll }) {
                  if (this.store.chatHasOlder) {
                    ListItem() {
                      Row() {
                        Button({ type: ButtonType.Capsule }) {
                          Text(
                            this.store.chatLoadingEarlier
                              ? t('session.screen.loadingEarlier')
                              : t('session.screen.loadEarlier')
                          )
                            .fontSize($r('app.float.orca_meta_size'))
                            .fontWeight(FontWeight.Medium)
                            .fontColor($r('app.color.orca_blue'))
                        }
                        .height(32)
                        .padding({ left: 14, right: 14 })
                        .backgroundColor($r('app.color.orca_chat_panel'))
                        .enabled(!this.store.chatLoadingEarlier)
                        .onClick(() => {
                          this.followChat = false;
                          void this.store.loadEarlierChat();
                        })
                      }
                      .width('100%')
                      .justifyContent(FlexAlign.Center)
                      .padding({ top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                    }
                  }
                  LazyForEach(this.chatSource, (entry: ChatTimelineEntry) => {
                    ListItem() {
                      if (entry.kind === 'turnSummary') {
                        ChatTurnSummaryRowView({
                          expanded: entry.expanded,
                          durationMs: entry.durationMs,
                          toolCount: entry.toolCount,
                          intermediateStepCount: entry.intermediateStepCount,
                          breakpoint: this.currentBreakpoint(),
                          isFirstUnread: entry.isFirstUnread,
                          activeBot: this.activeBotCached,
                          sessionAgent: this.store.currentSession?.agent ?? '',
                          showSenderHeader: entry.showSenderHeader,
                          isContinuation: entry.isContinuation,
                          onToggle: () => this.toggleTurnExpanded(entry.turnKey)
                        })
                      } else if (entry.kind === 'toolRun' && entry.tools && entry.tools.length > 0) {
                        ChatToolRunRowView({
                          runKey: entry.entryKey,
                          runState: entry.toolRunState ?? null,
                          tools: entry.tools,
                          live: entry.toolRunLive === true,
                          breakpoint: this.currentBreakpoint(),
                          compactWidth: this.paneCompact,
                          isFirstUnread: entry.isFirstUnread,
                          activeBot: this.activeBotCached,
                          sessionAgent: this.store.currentSession?.agent ?? '',
                          agentFromName: entry.agentFromName ?? '',
                          subagentOwner: entry.subagentOwner ?? '',
                          messageCategory: entry.messageCategory,
                          showSenderHeader: entry.showSenderHeader,
                          isContinuation: entry.isContinuation,
                          isZh: this.store.language.toLowerCase().startsWith('zh'),
                          maskText: (text: string) => this.store.maskText(text),
                          onQuoteReply: (quote: ComposerQuote) => this.handleQuoteReply(quote)
                        })
                      } else if (entry.row) {
                        ChatTimelineRowView({
                          row: entry.row,
                          isDark: this.isDarkTheme(),
                          activeBot: this.activeBotCached,
                          sessionAgent: this.store.currentSession?.agent ?? '',
                          breakpoint: this.currentBreakpoint(),
                          isFirstUnread: entry.isFirstUnread,
                          demoMode: this.store.demoModeEnabled,
                          hideInlineWorkParts: entry.hideInlineWorkParts,
                          suppressInlineWorkSummary: entry.suppressInlineWorkSummary,
                          showReplyActions: this.replyActionRowIds.has(entry.row.id),
                          compactWidth: this.paneCompact,
                          showSenderHeader: entry.showSenderHeader,
                          isContinuation: entry.isContinuation,
                          maskText: (text: string) => this.store.maskText(text),
                          visualScopeKey: this.store.activeVisualScopeKey(),
                          loadVisual: (file: string, forceRefresh?: boolean) =>
                            this.store.readSessionVisual(file, forceRefresh === true),
                          peekVisual: (file: string) => this.store.peekSessionVisual(file),
                          onOpenLink: (url: string) => this.handleChatOpenLink(url, false),
                          onCopyText: (text: string, bannerMsg: string) => {
                            void this.store.kits?.pasteboard.copyText(text);
                            this.store.setBanner(bannerMsg, false);
                          },
                          onShareCode: (code: string, lang: string) => this.shareCodeText(code, lang),
                          onOpenBotItems: () => this.openPanelSheet(0),
                          onQuoteReply: (quote: ComposerQuote) => this.handleQuoteReply(quote)
                        })
                      }
                    }
                  }, (entry: ChatTimelineEntry, idx: number) => {
                    if (entry.kind === 'turnSummary') {
                      return `${timelineEntryKey(entry, idx)}:${entry.expanded ? 1 : 0}:${entry.durationMs}:${entry.toolCount}:${entry.intermediateStepCount}:${entry.isFirstUnread ? 1 : 0}:${entry.showSenderHeader ? 1 : 0}:${entry.isContinuation ? 1 : 0}`;
                    }
                    if (entry.kind === 'toolRun') {
                      return `${timelineEntryKey(entry, idx)}:${entry.senderKey ?? ''}:${entry.isFirstUnread ? 1 : 0}:${entry.showSenderHeader ? 1 : 0}:${entry.isContinuation ? 1 : 0}:${this.paneCompact ? 1 : 0}:${this.store.demoModeEnabled ? 1 : 0}:${this.store.language}`;
                    }
                    const replyActionBit =
                      entry.row && this.replyActionRowIds.has(entry.row.id)
                        ? 1
                        : 0;
                    return `${timelineEntryKey(entry, idx)}:${entry.hideInlineWorkParts ? 1 : 0}:${entry.suppressInlineWorkSummary ? 1 : 0}:${entry.isFirstUnread ? 1 : 0}:${this.store.demoModeEnabled ? 1 : 0}:${replyActionBit}:${this.paneCompact ? 1 : 0}:${entry.showSenderHeader ? 1 : 0}:${entry.isContinuation ? 1 : 0}`;
                  })
                }
                .width('100%')
                .height('100%')
                .cachedCount(8)
                .scrollBar(orcaScrollBarState(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
                .scrollBarWidth(orcaScrollBarWidth(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
                .fadingEdge(true)
                .contentStartOffset(8)
                .contentEndOffset(16)
                .edgeEffect(EdgeEffect.Spring)
                .onWillScroll((offset: number, _state: ScrollState, source: ScrollSource) => {
                  if (source === ScrollSource.DRAG && offset < 0 && this.followChat) {
                    try {
                      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
                        this.followChat = false;
                      });
                    } catch {
                      this.followChat = false;
                    }
                  }
                })
                .onReachEnd(() => {
                  if (!this.followChat) {
                    try {
                      this.getUIContext().animateTo({ curve: SPRING_SMOOTH }, () => {
                        this.followChat = true;
                      });
                    } catch {
                      this.followChat = true;
                    }
                    this.syncRichContinuationState();
                  }
                })
                .onScrollStop(() => {
                  this.syncRichContinuationState();
                })

                if (!this.followChat) {
                  Button({ type: ButtonType.Capsule }) {
                    Row({ space: OrcaSpacing.XSM }) {
                      SymbolGlyph($r('sys.symbol.chevron_down'))
                        .fontSize(OrcaIconSize.MD)
                        .fontWeight(FontWeight.Bold)
                        .fontColor([$r('app.color.orca_foreground')])
                      Text(t('session.screen.scrollToBottom'))
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    }
                    .alignItems(VerticalAlign.Center)
                  }
                  .height(36)
                  .padding({ left: 14, right: 14 })
                  .margin({ right: OrcaSpacing.LG, bottom: OrcaSpacing.MD })
                  .backgroundColor($r('app.color.orca_composer_surface'))
                  .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
                  .border({ width: 0.5, color: $r('app.color.orca_floating_border') })
                  .shadow(OrcaShadow.FLOATING)
                  .responseRegion({ x: -4, y: -6, width: '115%', height: OrcaTouch.MIN_TARGET })
                  .stateEffect(false)
                  .stateStyles({
                    normal: { .opacity(1) },
                    pressed: { .opacity(0.84) }
                  })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .hoverEffect(HoverEffect.Scale)
                  .accessibilityText(t('session.screen.scrollToBottom'))
                  .transition(BANNER_TRANSITION)
                  .onClick(() => {
                    systemKits.haptics.impact('light');
                    this.followChat = true;
                    this.chatScroll.scrollEdge(Edge.Bottom);
                  })
                }
              }
              .width('100%')
              .layoutWeight(1)
              .backgroundColor($r('app.color.orca_chat_canvas'))
            }

            Column() {
              if (this.isStreamingBannerVisible()) {
                OrcaStreamingBanner({
                  visible: true,
                  state: this.activeLiveState(),
                  label: this.streamingBannerLabel(),
                  detail: this.streamingBannerDetail(),
                  compact: true
                })
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: contentMaxWidth(this.currentBreakpoint()) })
            .padding(
              this.isStreamingBannerVisible()
                ? { left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS }
                : { left: 0, right: 0, top: 0, bottom: 0 }
            )
            .alignItems(HorizontalAlign.Start)

            if (
              this.store.approvals.length > 0 ||
              this.store.workerCards.length > 0 ||
              this.activeQuestions.length > 0 ||
              this.activePairedServerAsks().length > 0
            ) {
              Scroll() {
                Column() {
                  if (this.store.approvals.length > 0 || this.store.workerCards.length > 0) {
                    InlineApprovalCardsView({
                      cards: this.store.approvals.concat(this.store.workerCards),
                      sending: this.store.sending,
                      chatFence: this.store.chatFence,
                      breakpoint: this.currentBreakpoint(),
                      language: this.store.language,
                      onAnswer: (card, choice) => void this.store.answerApprovalCard(card, choice)
                    })
                  }

                  if (this.activePairedServerAsks().length > 0) {
                    InlinePairedServerAsksView({
                      entries: this.activePairedServerAsks(),
                      decidingKey: this.decidingPairedAskKey,
                      breakpoint: this.currentBreakpoint(),
                      language: this.store.language,
                      onDecide: (entry: PairedServerAskEntry, decision: PairedServerAskDecision) => {
                        void this.handleDecidePairedAsk(entry, decision);
                      }
                    })
                  }

                  if (this.activeQuestions.length > 0) {
                    InlineQuestionCardsView({
                      questions: this.activeQuestions,
                      sending: this.store.sending,
                      chatFence: this.store.chatFence,
                      breakpoint: this.currentBreakpoint(),
                      onSubmitAnswers: async (card: QuestionCard, answers: QuestionAnswer[]) => {
                        await this.store.answerQuestionCard(card, answers);
                      }
                    })
                  }
                }
                .width('100%')
              }
              .width('100%')
              .constraintSize({ maxHeight: '60%' })
              .scrollBar(orcaScrollBarState(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
              .scrollBarWidth(orcaScrollBarWidth(getWindowMetrics().windowBreakpoint, getWindowMetrics().is2in1))
              .edgeEffect(EdgeEffect.Spring)
            }

            Column() {
              Column() {
                RichComposer({
                  value: this.store.draft,
                  attachments: this.attachments,
                  sending: this.store.sending,
                  canStop: this.canStopActiveTurn(),
                  stopping: this.store.stoppingTurn,
                  composerEnabled: !!this.store.currentSession?.terminal || this.store.chatFence >= 0,
                  isDictating: this.isDictating,
                  supportsDictation: (this.store.kits?.dictation.isAvailable() ?? false) || this.desktopDictationAvailable,
                  dictationEngine: this.isDictating || this.isDictationTranscribing ? this.activeDictationEngine : this.dictationEngine,
                  desktopDictationAvailable: this.desktopDictationAvailable,
                  isDictationTranscribing: this.isDictationTranscribing,
                  supportsAttachments: !!this.store.kits,
                  showRawSend: !!this.store.currentSession?.terminal,
                  quickCommands: this.slashCommands,
                  sessionOptions: this.sessionOptions,
                  optionsLoading: this.optionsLoading,
                  mentionCandidates: this.mentionCandidates,
                  planFirst: this.planFirst,
                  supportsInteractionMode: this.supportsInteractionMode,
                  resolvedThumbnails: this.resolvedThumbnails,
                  loadingThumbnailKeys: this.loadingThumbnailKeys,
                  paneCompact: this.paneCompact,
                  pendingQuote: this.pendingQuote,
                  onClearQuote: () => {
                    this.pendingQuote = null;
                    this.syncRichContinuationState();
                  },
                  onChange: (text: string) => {
                    this.store.updateDraft(text);
                    this.syncRichContinuationState();
                  },
                  onStop: () => {
                    void this.store.cancelActiveTurn();
                  },
                  onSelectModel: (modelId: string, effort?: string) => {
                    const hostId = this.store.currentHost?.id ?? '';
                    const sid = this.store.currentSession?.providerId ?? '';
                    if (!hostId || !sid) {
                      return;
                    }
                    if (this.sessionOptions) {
                      this.sessionOptions = {
                        models: this.sessionOptions.models,
                        efforts: this.sessionOptions.efforts,
                        permissionModes: this.sessionOptions.permissionModes,
                        currentModel: modelId || this.sessionOptions.currentModel,
                        currentEffort: effort !== undefined ? effort : this.sessionOptions.currentEffort,
                        currentPermissionMode: this.sessionOptions.currentPermissionMode,
                        planFirst: this.sessionOptions.planFirst,
                        contextUsage: this.sessionOptions.contextUsage,
                        commands: this.sessionOptions.commands
                      };
                    }
                    void (async () => {
                      if (modelId) {
                        await this.store.updateSessionOption(hostId, sid, 'model', modelId);
                      }
                      if (effort) {
                        await this.store.updateSessionOption(hostId, sid, 'effort', effort);
                      }
                      await this.refreshSessionOptions(hostId, sid);
                    })();
                  },
                  onSelectPermission: (modeId: string) => {
                    const hostId = this.store.currentHost?.id ?? '';
                    const sid = this.store.currentSession?.providerId ?? '';
                    if (!hostId || !sid || !modeId) {
                      return;
                    }
                    if (this.sessionOptions) {
                      this.sessionOptions = {
                        models: this.sessionOptions.models,
                        efforts: this.sessionOptions.efforts,
                        permissionModes: this.sessionOptions.permissionModes,
                        currentModel: this.sessionOptions.currentModel,
                        currentEffort: this.sessionOptions.currentEffort,
                        currentPermissionMode: modeId,
                        planFirst: this.sessionOptions.planFirst,
                        contextUsage: this.sessionOptions.contextUsage,
                        commands: this.sessionOptions.commands
                      };
                    }
                    void this.store.updateSessionOption(hostId, sid, 'permissionMode', modeId).then(() => {
                      void this.refreshSessionOptions(hostId, sid);
                    });
                  },
                  onTogglePlanFirst: (next: boolean) => {
                    this.planFirst = next;
                    const hostId = this.store.currentHost?.id ?? '';
                    const sid = this.store.currentSession?.providerId ?? '';
                    if (hostId && sid) {
                      void this.store.updateSessionOption(hostId, sid, 'planFirst', next).then(() => {
                        void this.refreshSessionOptions(hostId, sid);
                      });
                    }
                  },
                  onCompact: () => {
                    const hostId = this.store.currentHost?.id ?? '';
                    const sid = this.store.currentSession?.providerId ?? '';
                    if (!hostId || !sid) {
                      return;
                    }
                    void this.store.compactSession(hostId, sid).then((ok: boolean) => {
                      if (ok) {
                        this.store.setBanner(t('session.screen.compactionStarted'), false);
                        void this.refreshSessionOptions(hostId, sid);
                      }
                    });
                  },
                  onRequestMentions: () => void this.loadMentionCandidates(),
                  onRefreshOptions: () => {
                    const hostId = this.store.currentHost?.id ?? '';
                    const sid = this.store.currentSession?.providerId ?? '';
                    if (hostId && sid) {
                      void this.refreshSessionOptions(hostId, sid);
                    }
                  },
                  onSend: (text: string, picked: PickedAttachment[], enter: boolean) => {
                    void this.handleComposerSend(text, picked, enter);
                  },
                  onPickFile: () => void this.handlePickFile(),
                  onPickImage: () => void this.handlePickImage(),
                  onCollaborationAttachment: (item: PickedAttachment) => {
                    this.persistDraftAttachments(this.attachments.concat([item]));
                  },
                  onCollaborationError: (message: string) => {
                    this.store.setBanner(message, true);
                  },
                  onRemoveAttachment: (uri: string) => {
                    this.persistDraftAttachments(this.attachments.filter((a: PickedAttachment) => a.uri !== uri));
                  },
                  onRequestThumbnailRestore: (item: PickedAttachment) => {
                    void this.restoreAttachmentThumbnail(item);
                  },
                  onToggleDictation: () => void this.handleToggleDictation(),
                  onToggleDictationEngine: () => void this.handleToggleDictationEngine(),
                  onSelectionChange: (start: number, end: number) => {
                    this.composerSelStart = start;
                    this.composerSelEnd = end;
                  },
                  onTriggerQuickCommand: (cmd: QuickSlashCommand) => {
                    this.store.updateDraft(cmd.command + ' ');
                  },
                  onOpenQuickCommandsSheet: () => this.showPanel('quick')
                })
              }
              .width('100%')
              .constraintSize({ maxWidth: contentMaxWidth(this.currentBreakpoint()) })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .padding({ bottom: getWindowMetrics().navIndicatorHeightVp })
            .backgroundColor($r('app.color.orca_chat_canvas'))
            .bindSheet(
              this.filePreviewOpen!!,
              this.chatFilePreviewSheetBuilder(),
              orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.LARGE)
            )
            }
            .width('100%')
            .height('100%')
            .backgroundColor($r('app.color.orca_chat_canvas'))
          }
        }
        .layoutWeight(1)
        .width('100%')
        .bindSheet(
          this.terminalPanelVisible!!,
          this.terminalPanelSheet(),
          orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.LARGE)
        )
      }
      .layoutWeight(1)
      .width('100%')
      .backgroundColor(this.store.chatMode ? $r('app.color.orca_chat_canvas') : $r('app.color.orca_background'))
      .bindSheet(
        this.newAgentSheetOpen!!,
        this.newAgentSheetBuilder(),
        orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.LARGE)
      )
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.store.chatMode ? $r('app.color.orca_chat_canvas') : $r('app.color.orca_background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((_old, area) => {
      const nextWidth = Number(area.width);
      if (nextWidth > 0 && Math.abs(nextWidth - this.screenWidthVp) >= 1) {
        this.screenWidthVp = nextWidth;
      }
    })
    .bindSheet(
      this.leaveSheetOpen!!,
      this.leaveDraftSheetBuilder(),
      orcaSheetOptions(getWindowMetrics().windowBreakpoint, SheetSize.FIT_CONTENT)
    )
    .keyboardShortcut('t', [ModifierKey.CTRL], () => this.switchChatSurface())
    .keyboardShortcut(FunctionKey.ESC, [], () => {
      this.handleSessionEscapeKey();
    })
  }
}

import { DirectTransport } from '../transport/direct-transport';
import { extractSessionIdFromPaneKey } from '../application/relayed-route-extract';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { loadSessions, SessionTab, Workspace } from '../application/agent-catalog-service';
import { readSessionPromptSnapshot } from '../application/feed-action-service';
import {
  cancelChatTurn,
  ChatProjectionCache,
  ChatRow,
  projectChatPageFromEntries,
  readChat,
  sendChat,
  UploadedSessionAttachment,
  uploadSessionAttachment
} from '../application/chat-transcript';
import {
  filterOpenBotChats,
  loadBotChats,
  openBotHomeChat,
  resetBotHomeChat as resetBotHomeChatOnHost,
  startBotHomeChat,
  startBotSession
} from '../application/home-catalog';
import { HostConnectionService } from '../application/host-connection-service';
import { SendOutcome, SessionCommandService } from '../application/session-command-service';
import { AgentSessionCreateOutcome, createAgentSessionOnHost } from '../application/workspace-create-service';
import { t } from '../i18n/harmony-i18n';
import {
  activeSessionTabOf,
  AGENT_SESSION_ATTACHMENT_MAX_BYTES,
  AGENT_SESSION_CONVERSATION_STOP_RUNTIME_CAPABILITY,
  ApprovalCard,
  ApprovalChoice,
  approvalRequest,
  HarmonyVisualImageLabels,
  HarmonyVisualReadResult,
  HarmonyVisualReadyResult,
  HarmonyVisualRpcResponse,
  HarmonyVisualRpcSource,
  peekCachedVisual,
  readHarmonyVisual,
  BotChatEntry,
  chatAgents,
  conversationCommandRequest,
  createChatParams,
  createMobileNativeChatController,
  createMobileStructuredChatController,
  HomeRow,
  MessageAttachmentRef,
  MobileChatSubscriptionController,
  MobileNativeChatSnapshot,
  MobileStructuredChatSnapshot,
  QuestionAnswer,
  QuestionCard,
  questionRequest,
  setOptionRequest,
  workerCapability,
  workerFrame,
  workerParty
} from '../mobile/orca-mobile';
import { DraftStore } from '../persistence/draft-store';
import { findNotificationPaneTab } from '../notifications/notification-route';
import { PairedHost } from '../persistence/host-store';
import { executeWithReconnectRetry } from '../transport/logical-transport';
import { appLifecycleBus } from '../transport/network-monitor';
import { AgentSessionCreateRequest, PickedAttachment, SystemKitsFacade } from '../platform/contracts';
import { BotSettingsPatch } from '../application/home-catalog';
import { readResult, RpcRefusal } from '../protocol/reply-readers';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { BotDetailStore } from './BotDetailStore';
import { CatalogStore } from './CatalogStore';
import { isDemoModeEffective, isDemoShowcaseHostId } from './demo-mode-mask';
import {
  getDemoShowcaseChatPage,
  getDemoShowcaseSessionOptions,
  getDemoShowcaseSessions
} from './demo-showcase-data';
import { FeedStore } from './FeedStore';
import { SettingsState, StoreBridge } from './SettingsState';

export interface SessionOptionItem {
  id: string;
  label: string;
  efforts?: string[];
}

export interface SessionContextUsage {
  usedTokens: number;
  maxTokens: number;
  percent: number;
}

export interface SessionOptionsState {
  models: SessionOptionItem[];
  efforts: string[];
  permissionModes: SessionOptionItem[];
  currentModel: string;
  currentEffort: string;
  currentPermissionMode: string;
  planFirst: boolean;
  contextUsage: SessionContextUsage | null;
  commands: string[];
}

interface CatalogQueryScope {
  label: string;
  params: Record<string, Object>;
}

@ObservedV2
export class SessionStore {
  readonly commands: SessionCommandService = new SessionCommandService();

  @Trace sessionOpening: boolean = false;
  @Trace sessions: SessionTab[] = [];
  @Trace creatingChat: boolean = false;
  @Trace creatingAgentSession: boolean = false;
  @Trace currentSession: SessionTab | null = null;
  @Trace chatMode: boolean = false;
  @Trace chat: ChatRow[] = [];
  @Trace chatFence: number = -1;
  @Trace chatHasOlder: boolean = false;
  @Trace chatLoadingEarlier: boolean = false;
  @Trace approvals: ApprovalCard[] = [];
  @Trace questions: QuestionCard[] = [];
  @Trace workerCards: ApprovalCard[] = [];
  @Trace draft: string = '';
  @Trace sending: boolean = false;
  @Trace runningTurnId: string = '';
  @Trace stoppingTurn: boolean = false;
  @Trace terminalEpoch: number = 0;

  private chatRevision: number = 0;
  private chatTimer: number = -1;
  private chatController: MobileChatSubscriptionController | null = null;
  private chatConnectionUnsub: (() => void) | null = null;
  private chatPollingFallback: boolean = false;
  private chatPollPermanentFailure: boolean = false;
  private lastChatError: string = '';
  private chatPollFailures: number = 0;
  private workerStream: string = '';
  private workerHost: string = '';
  private sessionOpenToken: number = 0;
  private pendingUserMessages: Map<string, ChatRow[]> = new Map();

  private service: HostConnectionService | null = null;
  private drafts: DraftStore | null = null;
  private kits: SystemKitsFacade | null = null;
  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly feedStore: FeedStore;
  private readonly botDetailStore: BotDetailStore;
  private readonly bridge: StoreBridge;
  private openHostFn: (host: PairedHost) => Promise<void> = async () => {};

  constructor(
    settingsState: SettingsState,
    catalogStore: CatalogStore,
    feedStore: FeedStore,
    botDetailStore: BotDetailStore,
    bridge: StoreBridge
  ) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.feedStore = feedStore;
    this.botDetailStore = botDetailStore;
    botDetailStore.onChatsLoaded = (hostId: string) => this.syncBotChatTitle(hostId);
    this.bridge = bridge;
  }

  attachRuntime(
    service: HostConnectionService | null,
    drafts: DraftStore | null,
    kits: SystemKitsFacade | null,
    openHostFn: (host: PairedHost) => Promise<void>
  ): void {
    this.service = service;
    this.drafts = drafts;
    this.kits = kits;
    this.openHostFn = openHostFn;
  }

  getWorkerHost(): string {
    return this.workerHost;
  }

  openSessionTabs(): SessionTab[] {
    return this.sessions.filter(
      (tab: SessionTab) => tab.raw['closed'] !== true && tab.raw['isClosed'] !== true && tab.raw['archived'] !== true
    );
  }

  openTabCount(): number {
    const open = this.openSessionTabs();
    return Math.max(open.length, this.currentSession ? 1 : 0);
  }

  activeBotTabCount(fallbackSessionId?: string): number {
    const openIds: string[] = [];
    for (const tab of this.openSessionTabs()) {
      const sid = tab.providerId || tab.id;
      if (sid && !openIds.includes(sid)) {
        openIds.push(sid);
      }
    }
    if (fallbackSessionId && openIds.length === 0) {
      openIds.push(fallbackSessionId);
    }
    return Math.max(openIds.length, this.currentSession ? 1 : 0);
  }

  private extractSessionIdFromPane(pane: string): string {
    return extractSessionIdFromPaneKey(pane);
  }

  private sessionClient(hostId: string, executionHost?: string): DirectTransport {
    const resolved = executionHost !== undefined ? executionHost : this.catalogStore.selectedExecutionHost;
    return this.service!.scopedClient(hostId, resolved);
  }

  private resolveBotExecutionHost(hostId: string, botId: string): string {
    const hostBots = this.catalogStore.hostBotsByHost.get(hostId) ?? [];
    const match = hostBots.find((row: HomeRow) => row.botId === botId);
    if (match?.executionHostId) {
      return match.executionHostId;
    }
    if (this.botDetailStore.activeBotHostId === hostId && this.botDetailStore.activeBotId === botId) {
      return this.botDetailStore.activeBotExecutionHost;
    }
    return '';
  }

  private findBotMatchForSession(hostId: string, workspaceId: string, pane: string): HomeRow | undefined {
    const hostBots = this.catalogStore.hostBotsByHost.get(hostId) ?? this.feedStore.feedBots;
    return hostBots.find((b: HomeRow) =>
      (b.hostId === hostId || !b.hostId) &&
      (
        (workspaceId && (b.workspace === workspaceId || b.botId === workspaceId)) ||
        (pane && (b.pane === pane || b.botSession === pane || ('chat:' + (b.botSession ?? '')) === pane))
      )
    );
  }

  async openCardPane(workspaceId: string, pane: string, onEmpty?: (workspace: Workspace) => void): Promise<boolean> {
    const hostId = this.catalogStore.currentHost?.id;
    if (hostId && isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      const tabs = getDemoShowcaseSessions(workspaceId, this.settingsState.language);
      const tab = pane
        ? (findNotificationPaneTab(tabs, pane) ?? activeSessionTabOf(tabs))
        : activeSessionTabOf(tabs);
      if (tab) {
        this.botDetailStore.clearActiveBotState();
        this.sessions = tabs;
        this.catalogStore.selectedWorkspace = workspaceId;
        this.catalogStore.selectedExecutionHost = '';
        this.prepareSession(tab);
        return true;
      }
      return false;
    }
    if (!hostId || !this.service) {
      return false;
    }
    const workspace = this.catalogStore.workspaces.find((item: Workspace) => item.id === workspaceId);
    const botMatch = this.findBotMatchForSession(hostId, workspaceId, pane);
    const extractedId = this.extractSessionIdFromPane(pane);
    if (!workspace && !botMatch && !extractedId) {
      return false;
    }
    const resolvedExecutionHost =
      this.catalogStore.resolveExecutionHostForWorkspace(hostId, workspaceId) ||
      this.catalogStore.workspaceExecutionHost(workspace) ||
      botMatch?.executionHostId ||
      '';
    this.catalogStore.selectedExecutionHost = resolvedExecutionHost;
    const matchedBotId = botMatch?.botId ?? '';
    if (!botMatch || !matchedBotId) {
      this.botDetailStore.clearActiveBotState();
    } else if (this.botDetailStore.activeBotId !== matchedBotId || this.botDetailStore.activeBotHostId !== hostId) {
      this.botDetailStore.activeBotHostId = hostId;
      this.botDetailStore.activeBotExecutionHost = resolvedExecutionHost;
      this.botDetailStore.activeBotId = matchedBotId;
      this.botDetailStore.activeBotRow = botMatch;
      void this.botDetailStore.loadBotDetail(hostId, matchedBotId);
    }
    this.bridge.clearBanner();
    try {
      let tabs: SessionTab[] = [];
      try {
        tabs = await loadSessions(this.sessionClient(hostId, resolvedExecutionHost), workspaceId, resolvedExecutionHost);
      } catch (error) {
        if (!extractedId && !botMatch?.botSession) {
          if (this.catalogStore.currentHost?.id === hostId) {
            this.bridge.setBanner((error as Error).message, true);
          }
          return false;
        }
      }
      if (this.catalogStore.currentHost?.id !== hostId) {
        return false;
      }
      const tab = pane
        ? findNotificationPaneTab(tabs, pane)
        : activeSessionTabOf(tabs);
      if (tab) {
        this.sessions = tabs;
        this.catalogStore.selectedWorkspace = workspaceId;
        this.prepareSession(tab);
        return true;
      }

      const fallbackSessionId = extractedId || botMatch?.botSession || '';
      if (fallbackSessionId && (botMatch || extractedId)) {
        const paneKey = pane || ('chat:' + fallbackSessionId);
        const title = botMatch?.title || workspace?.name || 'Chat';
        const agent = botMatch?.botAgent || '';
        const botTab = new SessionTab(paneKey, title, '', '', agent, fallbackSessionId, '', paneKey);
        this.catalogStore.selectedWorkspace = workspaceId || botMatch?.workspace || '';
        this.sessions = [botTab];
        this.prepareSession(botTab);
        return true;
      }

      if (!pane && workspace && onEmpty && !botMatch && workspace.raw['isArchived'] !== true) {
        onEmpty(workspace);
        return false;
      }
      this.bridge.setBanner(
        pane ? t('platform.state.sessionMissing') : t('platform.state.workspaceNoTabs'),
        true
      );
      return false;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  private bindBotRow(hostId: string, row: HomeRow): void {
    const bot = this.botDetailStore;
    const sameBot = bot.activeBotHostId === hostId && bot.activeBotId === row.botId;
    bot.activeBotHostId = hostId;
    bot.activeBotExecutionHost = row.executionHostId ?? '';
    bot.activeBotId = row.botId ?? '';
    bot.activeBotRow = row;
    if (row.botId && (!sameBot || !bot.botDetailLoading)) {
      void bot.loadBotDetail(hostId, row.botId);
    }
  }

  async openCatalogRow(row: HomeRow): Promise<boolean> {
    const hostId = row.hostId || this.catalogStore.catalogHost || this.catalogStore.currentHost?.id || '';
    const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return false;
    }
    let resolvedBotSession = row.botSession || this.extractSessionIdFromPane(row.pane);
    if (!row.workspace && !resolvedBotSession && !row.botId) {
      return false;
    }

    const resolvedExecutionHost = row.executionHostId ||
      this.catalogStore.resolveExecutionHostForWorkspace(host.id, row.workspace || '');
    const token = ++this.sessionOpenToken;
    const prevHostId = this.catalogStore.currentHost?.id ?? '';
    this.catalogStore.currentHost = host;
    this.catalogStore.selectedWorkspace = row.workspace || '';
    this.catalogStore.selectedExecutionHost = resolvedExecutionHost;
    if (!row.botId) {
      this.botDetailStore.clearActiveBotState();
    }

    const optimisticPaneKey = row.pane || (resolvedBotSession ? ('chat:' + resolvedBotSession) : ('bot:' + (row.botId || row.title || 'session')));
    const optimisticTab = new SessionTab(
      optimisticPaneKey,
      row.title || 'Chat',
      '',
      row.state || '',
      row.botAgent || row.agentType || '',
      resolvedBotSession,
      '',
      optimisticPaneKey
    );
    const isDirectChatTarget = Boolean(resolvedBotSession && (row.botSession || row.botId || this.extractSessionIdFromPane(row.pane)));
    const hostAlreadyReady = prevHostId === host.id && this.catalogStore.connectedIds.includes(host.id);

    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      if (prevHostId !== host.id || !this.catalogStore.connectedIds.includes(host.id)) {
        await this.openHostFn(host);
      }
      if (row.botId) {
        this.bindBotRow(host.id, row);
        const sid = resolvedBotSession || ('demo-sess-bot-' + row.botId);
        const paneKey = 'chat:' + sid;
        const botTab = new SessionTab(
          paneKey,
          row.title || 'Bot',
          '',
          row.state || '',
          row.botAgent || row.agentType || '',
          sid,
          '',
          paneKey
        );
        this.catalogStore.selectedWorkspace = row.workspace || '';
        this.sessionOpening = false;
        this.sessions = [botTab];
        this.prepareSession(botTab);
        return true;
      }
      this.sessionOpening = false;
      return await this.openCardPane(row.workspace, row.pane);
    }

    if (isDirectChatTarget && hostAlreadyReady && !row.botId) {
      this.sessionOpening = false;
      this.sessions = [optimisticTab];
      this.prepareSession(optimisticTab);
      return true;
    }

    this.stopChat();
    this.sessions = [optimisticTab];
    this.currentSession = optimisticTab;
    this.chatMode = Boolean(row.botId || isDirectChatTarget);
    this.sessionOpening = true;
    this.bridge.notifyImmediate('all');

    try {
      if (prevHostId !== host.id || !this.catalogStore.connectedIds.includes(host.id)) {
        await this.openHostFn(host);
        if (token !== this.sessionOpenToken) {
          return false;
        }
        this.catalogStore.currentHost = host;
        this.catalogStore.selectedWorkspace = row.workspace || '';
        this.catalogStore.selectedExecutionHost = resolvedExecutionHost ||
          this.catalogStore.resolveExecutionHostForWorkspace(host.id, row.workspace || '');
      }
      const effectiveExecutionHost = this.catalogStore.selectedExecutionHost || resolvedExecutionHost ||
        this.catalogStore.resolveExecutionHostForWorkspace(host.id, row.workspace || '');
      if (row.botId && this.service && this.catalogStore.currentHost?.id === host.id) {
        this.bindBotRow(host.id, row);
        const client = this.sessionClient(host.id, effectiveExecutionHost);
        const opened = await openBotHomeChat(client, row.botId);
        if (token !== this.sessionOpenToken) {
          return false;
        }
        if (opened.sessionId) {
          resolvedBotSession = opened.sessionId;
        }
        if (!resolvedBotSession) {
          const chats = await loadBotChats(client, row.botId);
          if (token !== this.sessionOpenToken) {
            return false;
          }
          const openChats = filterOpenBotChats(chats);
          const homeChat = openChats.find((c: BotChatEntry) => c.home) ?? openChats[0] ?? chats[0];
          if (homeChat && homeChat.id) {
            resolvedBotSession = homeChat.id;
          } else {
            resolvedBotSession = await startBotHomeChat(client, row.botId);
            if (token !== this.sessionOpenToken) {
              return false;
            }
          }
        }
      }
      if (token !== this.sessionOpenToken) {
        return false;
      }
      if (resolvedBotSession && this.catalogStore.currentHost?.id === host.id && (row.botSession || row.botId || this.extractSessionIdFromPane(row.pane))) {
        this.catalogStore.selectedWorkspace = row.workspace || '';
        this.catalogStore.selectedExecutionHost = effectiveExecutionHost;
        const paneKey = (row.botId && resolvedBotSession !== row.botSession)
          ? ('chat:' + resolvedBotSession)
          : (row.pane || ('chat:' + resolvedBotSession));
        const botTab = new SessionTab(paneKey, row.title || 'Bot', '', '', row.botAgent || row.agentType || '', resolvedBotSession, '', paneKey);
        this.sessionOpening = false;
        this.sessions = [botTab];
        this.prepareSession(botTab);
        return true;
      }
      const opened = await this.openCardPane(row.workspace, row.pane);
      if (token === this.sessionOpenToken) {
        this.sessionOpening = false;
        this.bridge.notifyImmediate('all');
      }
      return opened;
    } catch (error) {
      if (token === this.sessionOpenToken) {
        this.sessionOpening = false;
        this.bridge.setBanner((error as Error).message, true);
      }
      return false;
    }
  }

  async createAgentSession(req: AgentSessionCreateRequest): Promise<boolean> {
    if (!this.service || !req.hostId || !req.worktreeId || this.creatingAgentSession) {
      return false;
    }
    this.creatingAgentSession = true;
    this.bridge.clearBanner();
    this.bridge.notify();
    try {
      const host = this.catalogStore.hosts.find((h: PairedHost) => h.id === req.hostId);
      if (!host) {
        return false;
      }
      if (!this.catalogStore.connectedIds.includes(req.hostId)) {
        await this.service.openHost(host);
      }
      const resolvedExecutionHost = this.catalogStore.resolveExecutionHostForWorkspace(req.hostId, req.worktreeId);
      const client = this.sessionClient(req.hostId, resolvedExecutionHost);
      const caps = this.service.capabilities.get(req.hostId) ?? [];
      const outcome: AgentSessionCreateOutcome = await createAgentSessionOnHost(
        client,
        req,
        this.settingsState.language,
        caps
      );
      this.catalogStore.currentHost = host;
      this.catalogStore.selectedExecutionHost = resolvedExecutionHost;
      this.catalogStore.setCurrentHostConnectionState(
        this.catalogStore.connectedIds.includes(host.id) ? 'connected' : this.catalogStore.connectionState
      );
      this.catalogStore.workspaces = this.catalogStore.hostCatalogs.get(host.id) ?? [];
      this.catalogStore.selectedWorkspace = outcome.worktreeId;
      if (!this.findBotMatchForSession(host.id, outcome.worktreeId, outcome.sessionTab.paneKey)) {
        this.botDetailStore.clearActiveBotState();
      }
      this.sessions = await loadSessions(client, outcome.worktreeId).catch(() => [outcome.sessionTab]);
      if (outcome.promptDelivered) {
        this.feedStore.beginUserLiveView(host, outcome.worktreeId, outcome.sessionTab);
      }
      this.prepareSession(outcome.sessionTab);
      this.kits?.haptics.notify('success');
      void this.service.refresh(host.id).catch(() => {});
      return true;
    } catch (error) {
      this.kits?.haptics.notify('error');
      this.bridge.setBanner((error as Error).message, true);
      return false;
    } finally {
      this.creatingAgentSession = false;
      this.bridge.notify();
    }
  }

  async createChat(workspaceId: string, agentIndex: number): Promise<boolean> {
    const agent = chatAgents[agentIndex]?.id ?? this.catalogStore.defaultAgentForHost(this.catalogStore.currentHost?.id ?? '');
    return await this.createChatByAgentId(workspaceId, agent);
  }

  async createChatByAgentId(workspaceId: string, agentId: string): Promise<boolean> {
    const host = this.catalogStore.currentHost;
    if (!host || this.creatingChat || !this.service) {
      return false;
    }
    this.creatingChat = true;
    this.catalogStore.selectedWorkspace = workspaceId;
    this.bridge.clearBanner();
    this.bridge.notify();
    const resolvedExecutionHost = this.catalogStore.effectiveExecutionHostForWorkspace(host.id, workspaceId);
    this.catalogStore.selectedExecutionHost = resolvedExecutionHost;
    const agent = (agentId || '').trim() || this.catalogStore.defaultAgentForHost(host.id);
    const id = util.generateRandomUUID();
    const client = this.sessionClient(host.id, resolvedExecutionHost);
    let submitted = false;
    try {
      const probe: Record<string, Object> = { 'agent': agent, 'worktree': 'id:' + workspaceId };
      const support = readResult(await client.request('agentSession.createSupport', probe));
      if (support['supported'] !== true) {
        throw new Error(t('platform.state.tuiModeOnly'));
      }
      submitted = true;
      const result = readResult(await client.request('agentSession.create', createChatParams(workspaceId, agent, id, util.generateRandomUUID())));
      const value = result['value'] as Record<string, Object>;
      if (result['ok'] !== true || value?.['sessionId'] !== id) {
        throw new Error(t('platform.state.sessionCreateUnconfirmed'));
      }
      const tabs = await loadSessions(client, workspaceId);
      this.sessions = tabs;
      const created = tabs.find((tab: SessionTab) => tab.providerId === id && !tab.terminal);
      if (!created) {
        throw new Error(t('platform.state.sessionListPending'));
      }
      if (!this.findBotMatchForSession(host.id, workspaceId, created.paneKey)) {
        this.botDetailStore.clearActiveBotState();
      }
      this.prepareSession(created);
      return true;
    } catch (error) {
      if (!submitted && error instanceof RpcRefusal && error.code === 'structured_agent_session_unsupported') {
        this.bridge.setBanner(t('platform.state.tuiModeOnly'), true);
        return false;
      }
      const suffix = submitted ? t('platform.state.refreshBeforeRetry') : '';
      this.bridge.setBanner((error as Error).message + suffix, true);
      return false;
    } finally {
      this.creatingChat = false;
      this.bridge.notify();
    }
  }

  async createTerminalTab(workspaceId: string): Promise<boolean> {
    const host = this.catalogStore.currentHost;
    if (!host || !this.service || !workspaceId) {
      return false;
    }
    const execHost = this.catalogStore.effectiveExecutionHostForWorkspace(host.id, workspaceId);
    const client = this.sessionClient(host.id, execHost);
    try {
      const params: Record<string, Object> = { 'worktree': workspaceId };
      try {
        await client.request('terminal.create', params);
      } catch {
        const altParams: Record<string, Object> = { 'worktreeId': workspaceId };
        await client.request('terminal.create', altParams);
      }
      const tabs = await loadSessions(client, workspaceId);
      this.sessions = tabs;
      const latestTerminal = tabs.slice().reverse().find((tab: SessionTab) => Boolean(tab.terminal));
      if (latestTerminal) {
        this.prepareSession(latestTerminal);
      } else {
        this.bridge.notifyImmediate('chat');
      }
      this.kits?.haptics.impact('light');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async createBrowserTab(workspaceId: string, url: string = 'http://localhost:3000'): Promise<boolean> {
    const host = this.catalogStore.currentHost;
    if (!host || !this.service || !workspaceId) {
      return false;
    }
    const execHost = this.catalogStore.effectiveExecutionHostForWorkspace(host.id, workspaceId);
    const client = this.sessionClient(host.id, execHost);
    try {
      const params: Record<string, Object> = {
        'worktree': workspaceId,
        'url': url
      };
      await client.request('browser.tabCreate', params);
      const tabs = await loadSessions(client, workspaceId);
      this.sessions = tabs;
      this.kits?.haptics.impact('light');
      this.bridge.notifyImmediate('chat');
      return true;
    } catch {
      return false;
    }
  }

  async createMarkdownNoteTab(workspaceId: string, title?: string): Promise<boolean> {
    const host = this.catalogStore.currentHost;
    if (!host || !this.service || !workspaceId) {
      return false;
    }
    const execHost = this.catalogStore.effectiveExecutionHostForWorkspace(host.id, workspaceId);
    const client = this.sessionClient(host.id, execHost);
    const cleaned = (title ?? '').trim().replace(/[^a-zA-Z0-9_\u4e00-\u9fa5-]+/g, '-');
    const stamp = Date.now().toString(36);
    const fileName = cleaned ? `${cleaned}.md` : `note-${stamp}.md`;
    const notePath = `notes/${fileName}`;
    const heading = (title ?? '').trim() || t('platform.state.newNoteTitle');
    try {
      const params: Record<string, Object> = {
        'worktree': workspaceId,
        'path': notePath,
        'content': `# ${heading}\n\n`
      };
      await client.request('files.createFile', params);
      const tabs = await loadSessions(client, workspaceId).catch(() => this.sessions);
      this.sessions = tabs;
      this.kits?.haptics.notify('success');
      this.bridge.notifyImmediate('all');
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  private openCreatedBotSessionTab(host: PairedHost, targetBotId: string, sessionId: string): void {
    const hostBots = this.catalogStore.hostBotsByHost.get(host.id) ?? [];
    const targetBotRow = hostBots.find((r: HomeRow) => r.botId === targetBotId)
      ?? this.botDetailStore.activeBotRow;
    this.botDetailStore.activeBotHostId = host.id;
    this.botDetailStore.activeBotId = targetBotId;
    if (targetBotRow) {
      this.botDetailStore.activeBotRow = targetBotRow;
    }
    const paneKey = 'chat:' + sessionId;
    const title = targetBotRow?.title || 'Bot';
    const agent = targetBotRow?.botAgent || '';
    const botTab = new SessionTab(paneKey, title, '', '', agent, sessionId, '', paneKey);
    const existingOpen = this.openSessionTabs().filter((tItem: SessionTab) => tItem.providerId !== sessionId);
    this.sessions = existingOpen.concat(botTab);
    this.prepareSession(botTab);
    void this.botDetailStore.loadBotDetail(host.id, targetBotId);
    this.kits?.haptics.impact('light');
  }

  async resetBotHomeChat(hostId: string, botId: string): Promise<boolean> {
    if (!this.service || !hostId || !botId) {
      return false;
    }
    const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return false;
    }
    try {
      const botExecHost = this.resolveBotExecutionHost(host.id, botId);
      if (this.catalogStore.currentHost?.id !== host.id || !this.catalogStore.connectedIds.includes(host.id)) {
        await this.openHostFn(host);
      }
      this.catalogStore.selectedExecutionHost = botExecHost;
      const client = this.sessionClient(host.id, botExecHost);
      const sessionId = await resetBotHomeChatOnHost(client, botId);
      if (!sessionId) {
        return false;
      }
      const hostBots = this.catalogStore.hostBotsByHost.get(host.id) ?? [];
      for (let i = 0; i < hostBots.length; i++) {
        if (hostBots[i].botId === botId) {
          hostBots[i].botSession = sessionId;
        }
      }
      if (this.botDetailStore.activeBotRow && this.botDetailStore.activeBotRow.botId === botId) {
        this.botDetailStore.activeBotRow.botSession = sessionId;
      }
      this.openCreatedBotSessionTab(host, botId, sessionId);
      void this.service.refresh(host.id).catch(() => {});
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async createBotSideChat(hostId: string, botId: string, peerBotId?: string): Promise<boolean> {
    if (!this.service || !hostId || !botId) {
      return false;
    }
    const host = this.catalogStore.hosts.find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return false;
    }
    try {
      const targetBotId = peerBotId || botId;
      const botExecHost = this.resolveBotExecutionHost(host.id, targetBotId);
      if (this.catalogStore.currentHost?.id !== host.id || !this.catalogStore.connectedIds.includes(host.id)) {
        await this.openHostFn(host);
      }
      this.catalogStore.selectedExecutionHost = botExecHost;
      const client = this.sessionClient(host.id, botExecHost);
      const sessionId = await startBotSession(client, targetBotId);
      if (!sessionId) {
        return false;
      }
      this.openCreatedBotSessionTab(host, targetBotId, sessionId);
      return true;
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
      return false;
    }
  }

  async closeWorkspaceTab(hostId: string, worktreeId: string, tab: SessionTab): Promise<boolean> {
    const targetHostId = hostId || this.catalogStore.currentHost?.id || '';
    const targetWorktreeId = worktreeId || this.catalogStore.selectedWorkspace || '';
    if (!targetHostId || !tab) {
      return false;
    }
    const prevSessions = this.sessions.slice();
    const removedIdx = prevSessions.findIndex((item: SessionTab) =>
      item.id === tab.id || (Boolean(tab.providerId) && item.providerId === tab.providerId)
    );
    const nextSessions = prevSessions.filter((item: SessionTab) =>
      item.id !== tab.id && (!tab.providerId || item.providerId !== tab.providerId)
    );
    const wasCurrent = this.currentSession !== null && (
      this.currentSession.id === tab.id ||
      (Boolean(tab.providerId) && this.currentSession.providerId === tab.providerId)
    );

    this.sessions = nextSessions;
    if (wasCurrent) {
      const openNext = this.openSessionTabs();
      if (openNext.length > 0) {
        const pickIdx = Math.min(Math.max(0, removedIdx), openNext.length - 1);
        this.prepareSession(openNext[pickIdx]);
      } else {
        this.stopChat();
        this.currentSession = null;
      }
    }
    this.kits?.haptics.impact('light');
    this.bridge.notifyImmediate('all');

    if (this.service && this.catalogStore.connectedIds.includes(targetHostId)) {
      const execHost = this.catalogStore.effectiveExecutionHostForWorkspace(targetHostId, targetWorktreeId);
      const client = this.sessionClient(targetHostId, execHost);
      let closedRemotely = false;
      try {
        const params: Record<string, Object> = {
          'worktree': targetWorktreeId ? ('id:' + targetWorktreeId) : '',
          'tabId': tab.id
        };
        if (tab.paneKey) {
          params['paneKey'] = tab.paneKey;
        }
        await client.request('session.tabs.close', params);
        closedRemotely = true;
      } catch {
        // Fall back to terminal.close when tab is terminal-backed
      }
      if (!closedRemotely && tab.terminal) {
        try {
          const termParams: Record<string, Object> = { 'handle': tab.terminal };
          await client.request('terminal.close', termParams);
        } catch {
          // Best-effort remote close
        }
      }
      if (targetWorktreeId) {
        try {
          const refreshed = await loadSessions(client, targetWorktreeId);
          this.sessions = refreshed;
          this.bridge.notify('chat');
        } catch {
          // Keep optimistic list
        }
      }
    }
    return true;
  }

  async closeBotChatTab(hostId: string, botId: string, chatId: string): Promise<boolean> {
    const targetHostId = hostId || this.botDetailStore.activeBotHostId || this.catalogStore.currentHost?.id || '';
    const targetBotId = botId || this.botDetailStore.activeBotId || '';
    if (!targetHostId || !chatId) {
      return false;
    }
    const wasCurrent = this.currentSession !== null && (
      this.currentSession.providerId === chatId || this.currentSession.id === chatId
    );
    this.sessions = this.sessions.filter((item: SessionTab) =>
      item.providerId !== chatId && item.id !== chatId
    );
    if (wasCurrent) {
      const homeChat = this.botDetailStore.botDetailChats.find((c: BotChatEntry) => c.home && c.id !== chatId);
      const fallbackId = homeChat?.id || (this.botDetailStore.activeBotRow?.botSession && this.botDetailStore.activeBotRow.botSession !== chatId
        ? this.botDetailStore.activeBotRow.botSession
        : '');
      const remaining = this.openSessionTabs();
      if (remaining.length > 0) {
        this.prepareSession(remaining[0]);
      } else if (fallbackId) {
        const paneKey = 'chat:' + fallbackId;
        const homeTab = new SessionTab(
          paneKey,
          this.botDetailStore.activeBotRow?.title || 'Bot',
          '',
          '',
          this.botDetailStore.activeBotRow?.botAgent || '',
          fallbackId,
          '',
          paneKey
        );
        this.sessions = [homeTab];
        this.prepareSession(homeTab);
      } else {
        this.stopChat();
        this.currentSession = null;
      }
    }
    this.kits?.haptics.impact('light');
    this.bridge.notifyImmediate('all');

    if (this.service && this.catalogStore.connectedIds.includes(targetHostId)) {
      const client = this.sessionClient(targetHostId, this.resolveBotExecutionHost(targetHostId, targetBotId) || this.catalogStore.selectedExecutionHost);
      try {
        const params: Record<string, Object> = { 'sessionId': chatId };
        await client.request('agentSession.close', params);
      } catch {
        const botWorktree = targetBotId ? `bot:${targetBotId}` : '';
        if (botWorktree) {
          try {
            const fallbackParams: Record<string, Object> = {
              'worktree': botWorktree,
              'tabId': chatId
            };
            await client.request('session.tabs.close', fallbackParams);
          } catch {
            // Best-effort close
          }
        }
      }
      if (targetBotId) {
        void this.botDetailStore.loadBotDetail(targetHostId, targetBotId);
      }
    }
    return true;
  }

  private parseModelOptionsFromRaw(rawModels: Object | undefined): SessionOptionItem[] {
    const models: SessionOptionItem[] = [];
    if (!Array.isArray(rawModels)) {
      return models;
    }
    for (let i = 0; i < (rawModels as Object[]).length; i++) {
      const m = (rawModels as Object[])[i] as Record<string, Object>;
      if (!m || typeof m !== 'object') {
        continue;
      }
      const id = typeof m['id'] === 'string' ? (m['id'] as string).trim() : '';
      if (!id) {
        continue;
      }
      const label = typeof m['label'] === 'string' && (m['label'] as string).trim()
        ? (m['label'] as string).trim()
        : (typeof m['name'] === 'string' && (m['name'] as string).trim() ? (m['name'] as string).trim() : id);
      const effortsRaw = m['efforts'] ?? m['chatEfforts'] ?? m['reasoningEfforts'];
      const modelEfforts: string[] = [];
      if (Array.isArray(effortsRaw)) {
        for (let j = 0; j < (effortsRaw as Object[]).length; j++) {
          const ef = (effortsRaw as Object[])[j];
          if (typeof ef === 'string' && ef.trim()) {
            if (!modelEfforts.includes(ef.trim())) {
              modelEfforts.push(ef.trim());
            }
          } else if (ef && typeof ef === 'object') {
            const efRec = ef as Record<string, Object>;
            const efVal = typeof efRec['value'] === 'string'
              ? (efRec['value'] as string).trim()
              : (typeof efRec['id'] === 'string' ? (efRec['id'] as string).trim() : '');
            if (efVal && !modelEfforts.includes(efVal)) {
              modelEfforts.push(efVal);
            }
          }
        }
      }
      models.push({
        id: id,
        label: label,
        efforts: modelEfforts.length > 0 ? modelEfforts : undefined
      });
    }
    return models;
  }

  async loadSessionOptions(hostId: string, sessionId: string): Promise<SessionOptionsState | null> {
    const targetHostId = hostId || this.catalogStore.currentHost?.id || '';
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(targetHostId)) {
      return getDemoShowcaseSessionOptions();
    }
    const permissionModes: SessionOptionItem[] = [
      { id: 'default', label: t('platform.state.permissionDefault') },
      { id: 'auto', label: t('platform.state.permissionAuto') },
      { id: 'plan', label: t('platform.state.permissionPlan') },
      { id: 'bypass', label: t('platform.state.permissionBypass') }
    ];
    const fallbackModel = this.botDetailStore.botDetailSettings?.model ?? '';
    const fallbackPerm = this.botDetailStore.botDetailSettings?.permissionMode || 'default';

    let models: SessionOptionItem[] = [];
    let modelsKnown = true;
    let listedModelCount = -1;
    let currentModel = fallbackModel;
    let currentEffort = '';
    let currentPermissionMode = fallbackPerm;
    let planFirst = false;
    let contextUsage: SessionContextUsage | null = null;
    const commands: string[] = [];

    if (this.service && targetHostId && sessionId && this.catalogStore.connectedIds.includes(targetHostId)) {
      const client = this.sessionClient(targetHostId);
      try {
        const params: Record<string, Object> = { 'sessionId': sessionId };
        const raw = readResult(await client.request('agentSession.options', params));
        models = this.parseModelOptionsFromRaw(raw['models'] ?? raw['options']);
        modelsKnown = raw['modelsKnown'] !== false;
        listedModelCount = Array.isArray(raw['listedModelIds']) ? (raw['listedModelIds'] as Object[]).length : -1;

        const currentObj = (raw['current'] ?? {}) as Record<string, Object>;
        const reportedModel = typeof currentObj['model'] === 'string' && (currentObj['model'] as string).trim()
          ? (currentObj['model'] as string).trim()
          : (typeof currentObj['reportedModel'] === 'string' ? (currentObj['reportedModel'] as string).trim() : '');
        if (reportedModel) {
          currentModel = reportedModel;
        }
        currentEffort = typeof currentObj['effort'] === 'string' && (currentObj['effort'] as string).trim()
          ? (currentObj['effort'] as string).trim()
          : (typeof currentObj['reportedEffort'] === 'string' ? (currentObj['reportedEffort'] as string).trim() : '');
        const reportedPerm = typeof currentObj['permissionMode'] === 'string' && (currentObj['permissionMode'] as string).trim()
          ? (currentObj['permissionMode'] as string).trim()
          : (typeof currentObj['reportedPermissionMode'] === 'string' ? (currentObj['reportedPermissionMode'] as string).trim() : '');
        if (reportedPerm) {
          currentPermissionMode = reportedPerm;
        }
        planFirst = currentObj['interactionMode'] === 'plan';

        const ctxWrap = raw['contextUsage'] as Record<string, Object> | undefined;
        const ctxCurrent = (ctxWrap?.['current'] ?? ctxWrap) as Record<string, Object> | undefined;
        if (ctxCurrent && typeof ctxCurrent === 'object') {
          const used = typeof ctxCurrent['usedTokens'] === 'number'
            ? (ctxCurrent['usedTokens'] as number)
            : (typeof ctxCurrent['totalTokens'] === 'number'
              ? (ctxCurrent['totalTokens'] as number)
              : (typeof ctxCurrent['inputTokens'] === 'number' ? (ctxCurrent['inputTokens'] as number) : 0));
          const max = typeof ctxCurrent['maxTokens'] === 'number'
            ? (ctxCurrent['maxTokens'] as number)
            : (typeof ctxCurrent['contextWindow'] === 'number' ? (ctxCurrent['contextWindow'] as number) : 0);
          let pct = typeof ctxCurrent['percent'] === 'number' ? (ctxCurrent['percent'] as number) : -1;
          if (pct < 0 && typeof ctxCurrent['ratio'] === 'number') {
            pct = Math.round((ctxCurrent['ratio'] as number) * 100);
          }
          if (pct < 0 && max > 0) {
            pct = Math.min(100, Math.round((used / max) * 100));
          }
          if (used > 0 || max > 0 || pct >= 0) {
            contextUsage = {
              usedTokens: Math.max(0, used),
              maxTokens: Math.max(0, max),
              percent: Math.max(0, Math.min(100, pct >= 0 ? pct : 0))
            };
          }
        }

        const rawCommands = raw['conversationCommands'];
        if (Array.isArray(rawCommands)) {
          for (let i = 0; i < (rawCommands as Object[]).length; i++) {
            const cmd = (rawCommands as Object[])[i];
            if (typeof cmd === 'string' && cmd.trim()) {
              commands.push(cmd.trim());
            } else if (cmd && typeof cmd === 'object') {
              const name = (cmd as Record<string, Object>)['name'];
              if (typeof name === 'string' && name.trim()) {
                commands.push(name.trim());
              }
            }
          }
        }
      } catch {
        // Fall through to modelCatalog / bot fallback
      }

      if (models.length <= 1 || !modelsKnown || listedModelCount === 0) {
        const hostBotMatch = this.botDetailStore.activeBotId
          ? (this.catalogStore.hostBotsByHost.get(targetHostId) ?? []).find((b: HomeRow) => b.botId === this.botDetailStore.activeBotId)
          : undefined;
        const agentId = (
          this.currentSession?.agent ||
          this.botDetailStore.activeBotRow?.botAgent ||
          hostBotMatch?.botAgent ||
          this.botDetailStore.botDetailSettings?.agent ||
          ''
        ).trim().toLowerCase();
        const workspaceId = (
          this.botDetailStore.activeBotRow?.workspace ||
          hostBotMatch?.workspace ||
          this.catalogStore.selectedWorkspace ||
          ''
        ).trim();
        if (agentId) {
          const CATALOG_TIMEOUT_MS = 35000;
          const CATALOG_MAX_WAITS = 3;
          const queryCatalogScope = async (
            baseScope: Record<string, Object>,
            scopeLabel: string
          ): Promise<SessionOptionItem[]> => {
            try {
              let catRaw = readResult(
                await client.request('agentSession.modelCatalog', baseScope, undefined, CATALOG_TIMEOUT_MS)
              );
              let catModels = this.parseModelOptionsFromRaw(catRaw['models']);
              for (let wait = 0; wait < CATALOG_MAX_WAITS && catRaw['listingInProgress'] === true; wait++) {
                const waitScope: Record<string, Object> = {};
                const keys = Object.keys(baseScope);
                for (let k = 0; k < keys.length; k++) {
                  waitScope[keys[k]] = baseScope[keys[k]];
                }
                waitScope['waitForListing'] = true;
                catRaw = readResult(
                  await client.request('agentSession.modelCatalog', waitScope, undefined, CATALOG_TIMEOUT_MS)
                );
                catModels = this.parseModelOptionsFromRaw(catRaw['models']);
              }
              if (catModels.length <= 1) {
                hilog.warn(
                  0x0001,
                  'OrcaModelCatalog',
                  'scope=%{public}s agent=%{public}s count=%{public}d origin=%{public}s listing=%{public}s',
                  scopeLabel,
                  agentId,
                  catModels.length,
                  typeof catRaw['origin'] === 'string' ? (catRaw['origin'] as string) : 'none',
                  String(catRaw['listingInProgress'] === true)
                );
              }
              return catModels;
            } catch (err) {
              hilog.warn(
                0x0001,
                'OrcaModelCatalog',
                'scope=%{public}s agent=%{public}s failed: %{public}s',
                scopeLabel,
                agentId,
                (err as Error).message || 'unknown'
              );
              return [];
            }
          };

          const scopes: CatalogQueryScope[] = [];
          if (workspaceId) {
            const wtSelector = workspaceId.startsWith('id:') ? workspaceId : ('id:' + workspaceId);
            const wtParams: Record<string, Object> = { 'agent': agentId, 'worktree': wtSelector };
            scopes.push({ label: 'worktree', params: wtParams });
          }
          if (sessionId) {
            const sessParams: Record<string, Object> = { 'agent': agentId, 'sessionId': sessionId };
            scopes.push({ label: 'session', params: sessParams });
          }
          const agentOnlyParams: Record<string, Object> = { 'agent': agentId };
          scopes.push({ label: 'agent-only', params: agentOnlyParams });

          let bestCatalog: SessionOptionItem[] = [];
          for (let s = 0; s < scopes.length; s++) {
            const candidate = await queryCatalogScope(scopes[s].params, scopes[s].label);
            if (candidate.length > bestCatalog.length) {
              bestCatalog = candidate;
            }
            if (bestCatalog.length > 1) {
              break;
            }
          }

          if (bestCatalog.length > 0) {
            const merged: SessionOptionItem[] = [];
            const seenIds = new Set<string>();
            for (let i = 0; i < bestCatalog.length; i++) {
              if (!seenIds.has(bestCatalog[i].id)) {
                seenIds.add(bestCatalog[i].id);
                merged.push(bestCatalog[i]);
              }
            }
            for (let i = 0; i < models.length; i++) {
              if (!seenIds.has(models[i].id)) {
                seenIds.add(models[i].id);
                merged.push(models[i]);
              }
            }
            models = merged;
          }
        } else {
          hilog.warn(0x0001, 'OrcaModelCatalog', 'skipping modelCatalog: empty agentId for session=%{public}s', sessionId);
        }
      }
    }

    if (currentModel && !models.some((item: SessionOptionItem) => item.id === currentModel)) {
      models.unshift({ id: currentModel, label: currentModel });
    }
    if (currentPermissionMode && !permissionModes.some((p: SessionOptionItem) => p.id === currentPermissionMode)) {
      permissionModes.push({ id: currentPermissionMode, label: currentPermissionMode });
    }
    const selectedModelItem = models.find((item: SessionOptionItem) => item.id === currentModel);
    const efforts: string[] = selectedModelItem?.efforts && selectedModelItem.efforts.length > 0
      ? selectedModelItem.efforts.slice()
      : ['low', 'medium', 'high'];

    return {
      models: models,
      efforts: efforts,
      permissionModes: permissionModes,
      currentModel: currentModel,
      currentEffort: currentEffort,
      currentPermissionMode: currentPermissionMode,
      planFirst: planFirst,
      contextUsage: contextUsage,
      commands: commands
    };
  }

  async updateSessionOption(
    hostId: string,
    sessionId: string,
    key: string,
    value: string | boolean
  ): Promise<boolean> {
    const targetHostId = hostId || this.catalogStore.currentHost?.id || '';
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(targetHostId)) {
      this.kits?.haptics.impact('light');
      this.bridge.notifyImmediate('chat');
      return true;
    }
    if (!this.service || !targetHostId || !this.catalogStore.connectedIds.includes(targetHostId)) {
      return false;
    }
    const client = this.sessionClient(targetHostId);
    const wireKey = key === 'planFirst' ? 'interactionMode' : key;
    const wireVal = key === 'planFirst' ? (value === true ? 'plan' : 'default') : String(value);
    if (sessionId) {
      const fetchFreshFence = async (): Promise<number> => {
        try {
          const histParams: Record<string, Object> = {
            'sessionId': sessionId,
            'direction': 'tail',
            'limit': 1
          };
          const hist = readResult(await client.request('agentSession.history', histParams));
          const page = hist['page'] as Record<string, Object> | undefined;
          if (page && typeof page['fence'] === 'number' && (page['fence'] as number) > 0) {
            return page['fence'] as number;
          }
        } catch {
          // Ignore history fence probe failure
        }
        return -1;
      };
      try {
        let fence = this.chatFence;
        if (fence <= 0) {
          fence = await fetchFreshFence();
        }
        if (fence > 0) {
          const req = setOptionRequest(sessionId, fence, wireKey, wireVal, util.generateRandomUUID());
          let resp = await client.request('agentSession.setOption', req);
          if (!resp.ok) {
            const freshFence = await fetchFreshFence();
            if (freshFence > 0 && freshFence !== fence) {
              this.chatFence = freshFence;
              const retryReq = setOptionRequest(sessionId, freshFence, wireKey, wireVal, util.generateRandomUUID());
              resp = await client.request('agentSession.setOption', retryReq);
            }
          }
          if (resp.ok) {
            this.kits?.haptics.impact('light');
            this.bridge.notifyImmediate('chat');
            return true;
          }
        }
      } catch {
        // Fall through to bots.update if this is a bot session
      }
    }
    if (this.botDetailStore.activeBotId && (key === 'model' || key === 'permissionMode') && typeof value === 'string') {
      const patch: BotSettingsPatch = {};
      if (key === 'model') {
        patch.model = value;
      } else {
        patch.permissionMode = value;
      }
      return await this.botDetailStore.updateBotSettings(targetHostId, this.botDetailStore.activeBotId, patch);
    }
    this.bridge.setBanner(t('platform.state.updateOptionFailed'), true);
    return false;
  }

  async compactSession(hostId: string, sessionId: string): Promise<boolean> {
    const targetHostId = hostId || this.catalogStore.currentHost?.id || '';
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(targetHostId)) {
      this.kits?.haptics.notify('success');
      this.bridge.notifyImmediate('chat');
      return true;
    }
    if (!this.service || !targetHostId || !sessionId || !this.catalogStore.connectedIds.includes(targetHostId)) {
      return false;
    }
    const client = this.sessionClient(targetHostId);
    if (this.chatFence >= 0) {
      try {
        const params = conversationCommandRequest(sessionId, this.chatFence, 'compact', util.generateRandomUUID());
        const res = readResult(await client.request('agentSession.conversationCommand', params));
        if (res['accepted'] !== false && res['state'] !== 'unknown') {
          this.kits?.haptics.notify('success');
          this.bridge.notifyImmediate('chat');
          return true;
        }
      } catch {
        // Fall back to /compact slash message on older hosts
      }
    }
    const outcome = await sendChat(client, sessionId, this.chatFence, '/compact');
    if (outcome === 'accepted') {
      this.kits?.haptics.notify('success');
      return true;
    }
    return false;
  }

  async listWorkspaceFilesAndSkills(hostId: string, worktreeId: string): Promise<string[]> {
    const targetHostId = hostId || this.catalogStore.currentHost?.id || '';
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(targetHostId)) {
      return [
        '@Sources/Sync/SyncQueueStore.swift',
        '@src/limiter/token_bucket.ts',
        '@guides/sdk-v2.md',
        '/compact',
        '/plan',
        '/review'
      ];
    }
    if (!this.service || !targetHostId || !this.catalogStore.connectedIds.includes(targetHostId)) {
      return [];
    }
    const client = this.sessionClient(targetHostId);
    const collected: string[] = [];
    const seen = new Set<string>();
    const addEntry = (entry: string): void => {
      const clean = entry.trim();
      if (clean && !seen.has(clean)) {
        seen.add(clean);
        collected.push(clean);
      }
    };

    if (worktreeId) {
      try {
        const fileParams: Record<string, Object> = { 'worktree': worktreeId, 'limit': 50 };
        const res = readResult(await client.request('files.list', fileParams));
        const list = (res['files'] ?? res['entries'] ?? res['items']) as Object[] | undefined;
        if (Array.isArray(list)) {
          for (let i = 0; i < list.length && collected.length < 50; i++) {
            const item = list[i];
            if (typeof item === 'string') {
              addEntry('@' + item);
            } else if (item && typeof item === 'object') {
              const rec = item as Record<string, Object>;
              const p = typeof rec['path'] === 'string'
                ? (rec['path'] as string)
                : (typeof rec['name'] === 'string' ? (rec['name'] as string) : '');
              if (p) {
                addEntry('@' + p);
              }
            }
          }
        }
      } catch {
        // Optional RPC
      }
    }

    try {
      const skillParams: Record<string, Object> = worktreeId ? { 'worktreeId': worktreeId } : {};
      const res = readResult(await client.request('skills.discover', skillParams));
      const skills = (res['skills'] ?? res['items']) as Object[] | undefined;
      if (Array.isArray(skills)) {
        for (let i = 0; i < skills.length; i++) {
          const item = skills[i];
          if (typeof item === 'string') {
            addEntry('/' + item.replace(/^\//, ''));
          } else if (item && typeof item === 'object') {
            const name = (item as Record<string, Object>)['name'];
            if (typeof name === 'string' && name.trim()) {
              addEntry('/' + name.trim().replace(/^\//, ''));
            }
          }
        }
      }
    } catch {
      // Optional RPC
    }

    return collected;
  }

  updateChatTitle(title: string): void {
    const tab = this.currentSession;
    if (!tab || tab.terminal || !tab.providerId || !title || title === tab.title) {
      return;
    }
    const renamed = new SessionTab(tab.id, title, tab.terminal, tab.status, tab.agent, tab.providerId,
      tab.transcriptPath, tab.paneKey, tab.keys, tab.isActive, tab.terminalTheme, tab.raw);
    this.currentSession = renamed;
    this.sessions = this.sessions.map((item: SessionTab) =>
      item.id === tab.id && item.providerId === tab.providerId ? renamed : item);
  }

  syncWorkspaceChatTitle(workspaces: Workspace[]): void {
    const tab = this.currentSession;
    if (!tab || tab.terminal || !tab.providerId || this.botDetailStore.activeBotId) {
      return;
    }
    const workspace = workspaces.find((item: Workspace) => item.id === this.catalogStore.selectedWorkspace);
    const row = workspace?.agents.find((item: HomeRow) =>
      (!!item.pane && item.pane === tab.paneKey) || this.extractSessionIdFromPane(item.pane) === tab.providerId);
    if (row) {
      this.updateChatTitle(row.title);
    }
  }

  private syncBotChatTitle(hostId: string): void {
    const bot = this.botDetailStore;
    const tab = this.currentSession;
    if (!hostId || this.catalogStore.currentHost?.id !== hostId || bot.activeBotHostId !== hostId ||
      !bot.activeBotId || !tab?.providerId || tab.terminal) {
      return;
    }
    const chat = bot.botDetailChats.find((entry: BotChatEntry) => entry.id === tab.providerId);
    if (chat && chat.title !== chat.id) {
      this.updateChatTitle(chat.title);
    }
  }

  prepareSession(session: SessionTab): void {
    this.currentSession = session;
    this.syncBotChatTitle(this.catalogStore.currentHost?.id ?? '');
    const demoActive = isDemoModeEffective(this.settingsState.demoModeEnabled);
    if (!demoActive && this.catalogStore.currentHost) {
      this.draft = this.drafts?.get(this.catalogStore.currentHost.id, session.terminal || session.providerId) ?? '';
    } else {
      this.draft = '';
    }
    this.bridge.clearBanner();
    if (!session.terminal && session.providerId) {
      this.startChat();
    } else {
      this.stopChat();
    }
    if (!demoActive) {
      this.service?.notifications.setViewingTarget(
        this.catalogStore.currentHost?.id ?? '',
        this.catalogStore.selectedWorkspace,
        session.paneKey || session.id
      );
    }
    this.bridge.notifyImmediate('all');
  }

  updateDraft(value: string): void {
    this.draft = value;
    if (!isDemoModeEffective(this.settingsState.demoModeEnabled) && this.catalogStore.currentHost && this.currentSession) {
      this.drafts?.set(
        this.catalogStore.currentHost.id,
        this.currentSession.terminal || this.currentSession.providerId,
        value
      );
    }
    this.bridge.notifyImmediate('chat');
  }

  private mergePendingUserRows(sessionId: string, serverRows: ChatRow[]): ChatRow[] {
    const pending = this.pendingUserMessages.get(sessionId);
    if (!pending || pending.length === 0) {
      return serverRows;
    }
    const tailStart = Math.max(0, serverRows.length - Math.max(6, pending.length * 2 + 2));
    const recentUserTexts: string[] = [];
    for (let i = tailStart; i < serverRows.length; i++) {
      if (serverRows[i].role === 'user') {
        recentUserTexts.push(serverRows[i].text.trim());
      }
    }
    const remaining: ChatRow[] = [];
    for (let i = 0; i < pending.length; i++) {
      const candidate = pending[i];
      const matchIdx = recentUserTexts.indexOf(candidate.text.trim());
      if (matchIdx >= 0) {
        recentUserTexts.splice(matchIdx, 1);
      } else {
        remaining.push(candidate);
      }
    }
    if (remaining.length === 0) {
      this.pendingUserMessages.delete(sessionId);
      return serverRows;
    }
    this.pendingUserMessages.set(sessionId, remaining);
    return serverRows.concat(remaining);
  }

  private removePendingUserRow(sessionId: string, pendingId: string): void {
    const pending = this.pendingUserMessages.get(sessionId);
    if (!pending) {
      return;
    }
    const next = pending.filter((row: ChatRow) => row.id !== pendingId);
    if (next.length === 0) {
      this.pendingUserMessages.delete(sessionId);
    } else {
      this.pendingUserMessages.set(sessionId, next);
    }
    this.chat = this.chat.filter((row: ChatRow) => row.id !== pendingId);
  }

  private async recoverTerminalTranscript(revision: number, session: SessionTab, client: DirectTransport): Promise<void> {
    try {
      const page = await readChat(client, session);
      if (revision !== this.chatRevision || !this.chatMode || this.chat.length || !page.rows.length ||
        this.currentSession?.terminal !== session.terminal || this.currentSession?.providerId !== session.providerId) {
        return;
      }
      this.chat = this.mergePendingUserRows(session.providerId, page.rows);
      this.bridge.notifyChatStream();
    } catch {
      // Keep the subscription alive until the initial transcript deadline.
    }
  }

  startChat(): void {
    this.stopChat();
    this.chatMode = true;
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    if (host && session && session.providerId &&
      isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      const page = getDemoShowcaseChatPage(session.providerId, this.settingsState.language);
      this.chat = page.rows;
      this.approvals = page.approvals;
      this.questions = page.questions ?? [];
      this.chatFence = page.fence;
      this.runningTurnId = page.runningTurnId ?? '';
      this.chatHasOlder = false;
      this.sessionOpening = false;
      this.bridge.notifyChatStream();
      this.bridge.notify();
      return;
    }
    this.watchWorkerCards();
    const service = this.service;
    if (!host || !session || !service || !session.providerId) {
      this.bridge.notify();
      return;
    }
    const revision = this.chatRevision;
    const transport = this.sessionClient(host.id);
    const rpcClient = toRpcClientPort(transport);
    const projectionCache = new ChatProjectionCache();
    if (!session.terminal) {
      this.chatController = createMobileStructuredChatController({
        client: rpcClient,
        sessionId: session.providerId,
        capabilities: service.capabilities.get(host.id) ?? [],
        subscribeRetryNow: (retryNow: () => void): (() => void) => {
          const unsubForeground = appLifecycleBus.subscribe((fg: boolean) => {
            if (fg) {
              retryNow();
            }
          });
          const unsubConnected = transport.addConnectionListener((connected: boolean) => {
            if (connected) {
              retryNow();
            }
          });
          return () => {
            unsubForeground();
            unsubConnected();
          };
        },
        onUpdate: (snap: MobileStructuredChatSnapshot) => {
          if (revision !== this.chatRevision || !this.currentSession) {
            return;
          }
          if (snap.status === 'error' && snap.error) {
            if (!snap.items.length && snap.error !== this.lastChatError) {
              this.lastChatError = snap.error;
              hilog.warn(
                0x0001,
                'OrcaChat',
                'structured chat error session=%{public}s msg=%{public}s',
                session.providerId,
                snap.error
              );
              this.bridge.setBanner(snap.error, true);
              this.bridge.notify();
            }
            return;
          }
          this.lastChatError = '';
          const page = projectChatPageFromEntries(
            true,
            snap.items as Object[],
            snap.fence,
            session,
            snap.approvals,
            snap.questions,
            { projectionCache }
          );
          if (this.workerCards.length > 0) {
            const nowMs = Date.now();
            const liveWorkerCards = this.workerCards.filter((c: ApprovalCard) => !c.expires || c.expires > nowMs);
            if (liveWorkerCards.length !== this.workerCards.length) {
              this.workerCards = liveWorkerCards;
            }
          }
          this.chat = this.mergePendingUserRows(session.providerId, page.rows);
          if (page.approvals.length > 0 || this.approvals.length > 0) {
            this.approvals = page.approvals;
          }
          const nextQuestions = page.questions ?? [];
          if (nextQuestions.length > 0 || this.questions.length > 0) {
            this.questions = nextQuestions;
          }
          this.chatFence = page.fence;
          this.runningTurnId = snap.runningTurnId ?? '';
          this.chatHasOlder = snap.hasOlder;
          this.syncOpenSessionLiveViewState();
          this.bridge.notifyChatStream();
        },
        onMethodNotFound: () => {
          if (revision !== this.chatRevision) {
            return;
          }
          if (this.chatConnectionUnsub) {
            this.chatConnectionUnsub();
            this.chatConnectionUnsub = null;
          }
          this.chatController = null;
          this.chatPollingFallback = true;
          this.chatPollPermanentFailure = false;
          void this.refreshChat(revision);
        }
      });
      this.chatConnectionUnsub = transport.addConnectionListener((connected: boolean) => {
        if (connected && revision === this.chatRevision && this.chatController?.reacquireHold) {
          this.chatController.reacquireHold();
        }
      });
    } else {
      // A pending transcript may never emit another frame until the next CLI turn.
      this.chatTimer = setTimeout(() => {
        if (revision !== this.chatRevision || !this.chatMode || this.chat.length) {
          return;
        }
        void this.recoverTerminalTranscript(revision, session, transport);
        this.chatTimer = setTimeout(() => {
          if (revision === this.chatRevision && this.chatMode && !this.chat.length) {
            this.stopChat();
            this.bridge.setBanner(t('session.screen.transcriptPending'), true);
          }
        }, 8000);
      }, 4000);
      this.chatController = createMobileNativeChatController({
        client: rpcClient,
        agent: session.agent,
        sessionId: session.providerId,
        transcriptPath: session.transcriptPath,
        subscriptionNonce: util.generateRandomUUID(),
        onUpdate: (snap: MobileNativeChatSnapshot) => {
          if (revision !== this.chatRevision || !this.currentSession) {
            return;
          }
          if (snap.status === 'ready' && !snap.messages.length && !this.chat.length && session.terminal) {
            this.stopChat();
            this.bridge.setBanner(t('session.screen.transcriptPending'), true);
            return;
          }
          if (snap.status === 'error' && snap.error) {
            if (snap.error !== this.lastChatError) {
              this.lastChatError = snap.error;
              hilog.warn(
                0x0001,
                'OrcaChat',
                'native chat error session=%{public}s msg=%{public}s',
                session.providerId,
                snap.error
              );
              this.bridge.setBanner(snap.error, true);
              this.bridge.notify();
            }
            return;
          }
          this.lastChatError = '';
          const page = projectChatPageFromEntries(false, snap.messages as Object[], -1, session, [], [], { projectionCache });
          this.chat = this.mergePendingUserRows(session.providerId, page.rows);
          if (this.chat.length > 0) {
            clearTimeout(this.chatTimer);
          }
          this.chatFence = -1;
          this.runningTurnId = '';
          this.chatHasOlder = snap.hasMore;
          this.bridge.notifyChatStream();
        },
        onMethodNotFound: () => {
          if (revision !== this.chatRevision) {
            return;
          }
          this.chatController = null;
          this.chatPollingFallback = true;
          void this.refreshChat(revision);
        }
      });
    }
    this.bridge.notify();
  }

  async loadEarlierChat(): Promise<void> {
    if (!this.chatController || this.chatLoadingEarlier || !this.chatHasOlder) {
      return;
    }
    const revision = this.chatRevision;
    this.chatLoadingEarlier = true;
    this.bridge.notify();
    try {
      await this.chatController.loadEarlier();
    } finally {
      if (revision === this.chatRevision) {
        this.chatLoadingEarlier = false;
        this.bridge.notify();
      }
    }
  }

  stopChat(): void {
    this.chatRevision++;
    clearTimeout(this.chatTimer);
    if (this.chatConnectionUnsub) {
      this.chatConnectionUnsub();
      this.chatConnectionUnsub = null;
    }
    if (this.chatController) {
      this.chatController.dispose();
      this.chatController = null;
    }
    this.chatPollingFallback = false;
    this.chatPollPermanentFailure = false;
    this.lastChatError = '';
    this.chatPollFailures = 0;
    this.chatHasOlder = false;
    this.chatLoadingEarlier = false;
    this.chatFence = -1;
    this.runningTurnId = '';
    this.stoppingTurn = false;
    this.chatMode = false;
    this.stopWorkerCards();
    this.chat = [];
    this.approvals = [];
    this.questions = [];
    this.bridge.notifyImmediate('chat');
  }

  private isPermanentChatPollError(error: Object): boolean {
    if (!(error instanceof RpcRefusal)) {
      return false;
    }
    const code = error.code;
    return code === 'method_not_found' ||
      code === 'method_not_supported' ||
      code === 'structured_agent_session_unsupported' ||
      code === 'agent_session_identity_required' ||
      code === 'agent_session_journal_unreadable' ||
      code === 'invalid_argument' ||
      code === 'unauthorized' ||
      code === 'forbidden';
  }

  private async refreshChat(revision: number): Promise<void> {
    if (this.chatRevision !== revision || !this.catalogStore.currentHost || !this.currentSession || !this.service) {
      return;
    }
    try {
      const page = await readChat(this.sessionClient(this.catalogStore.currentHost.id), this.currentSession);
      if (revision !== this.chatRevision) {
        return;
      }
      this.chatPollFailures = 0;
      this.lastChatError = '';
      if (!page.rows.length && !this.chat.length && this.currentSession.terminal) {
        this.stopChat();
        return;
      }
      if (!this.workerStream && !this.currentSession.terminal) {
        this.watchWorkerCards();
      }
      if (this.workerCards.length > 0) {
        const nowMs = Date.now();
        const liveWorkerCards = this.workerCards.filter((c: ApprovalCard) => !c.expires || c.expires > nowMs);
        if (liveWorkerCards.length !== this.workerCards.length) {
          this.workerCards = liveWorkerCards;
        }
      }
      this.chat = this.mergePendingUserRows(this.currentSession.providerId, page.rows);
      if (page.approvals.length > 0 || this.approvals.length > 0) {
        this.approvals = page.approvals;
      }
      const nextQuestions = page.questions ?? [];
      if (nextQuestions.length > 0 || this.questions.length > 0) {
        this.questions = nextQuestions;
      }
      this.chatFence = page.fence;
      this.runningTurnId = page.runningTurnId ?? '';
      this.syncOpenSessionLiveViewState();
      this.bridge.notifyChatStream();
      clearTimeout(this.chatTimer);
      this.chatTimer = setTimeout(() => void this.refreshChat(revision), 4000);
    } catch (error) {
      if (revision === this.chatRevision) {
        if (this.currentSession?.terminal) {
          this.stopChat();
        } else {
          this.chatPollFailures++;
          const errMsg = (error as Error).message || '';
          const permanent = this.isPermanentChatPollError(error as Object);
          if (permanent) {
            this.chatPollPermanentFailure = true;
          }
          hilog.warn(
            0x0001,
            'OrcaChat',
            'refreshChat failed session=%{public}s attempt=%{public}d permanent=%{public}s msg=%{public}s',
            this.currentSession?.providerId ?? '',
            this.chatPollFailures,
            String(permanent),
            errMsg
          );
          if (errMsg && errMsg !== this.lastChatError) {
            this.lastChatError = errMsg;
            this.bridge.setBanner(errMsg, true);
          }
          this.chatFence = -1;
          this.runningTurnId = '';
          this.approvals = [];
          this.questions = [];
          this.bridge.notify();
          if (!permanent && this.chatPollFailures < 3) {
            this.chatTimer = setTimeout(() => void this.refreshChat(revision), 5000 * this.chatPollFailures);
          }
        }
      }
    }
  }

  resumeChatPollingIfStopped(hostId?: string): void {
    if (
      !this.chatPollingFallback ||
      this.chatPollPermanentFailure ||
      !this.currentSession ||
      this.currentSession.terminal
    ) {
      return;
    }
    if (hostId && this.catalogStore.currentHost?.id !== hostId) {
      return;
    }
    if (this.chatPollFailures >= 3 || (hostId !== undefined && this.chatPollFailures > 0)) {
      this.chatPollFailures = 0;
      clearTimeout(this.chatTimer);
      void this.refreshChat(this.chatRevision);
    }
  }

  stopWorkerCards(): void {
    if (this.workerStream && this.workerHost && this.service) {
      this.service.client(this.workerHost).unsubscribe(this.workerStream).catch(() => {});
    }
    this.workerStream = '';
    this.workerCards = [];
    this.workerHost = '';
  }

  private watchWorkerCards(): void {
    this.stopWorkerCards();
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    if (!host || !session || !this.service || session.terminal || !this.chatMode ||
      !this.service.capabilities.get(host.id)?.includes(workerCapability)) {
      return;
    }
    const party = workerParty(session.providerId);
    if (!party) {
      return;
    }
    const params: Record<string, Object> = { 'party': party };
    let pending: ApprovalCard[] | null = null;
    this.workerHost = host.id;
    try {
      this.workerStream = this.sessionClient(host.id).subscribe(
        'orchestration.workerApprovalsSubscribe',
        params,
        (raw: Record<string, Object>) => {
          if (this.workerHost !== host.id || this.currentSession?.providerId !== session.providerId) {
            return;
          }
          const frame = workerFrame(raw);
          if (frame.type === 'begin') {
            pending = [];
          } else if (frame.type === 'approval' && frame.card && pending) {
            pending.push(frame.card);
          } else if (frame.type === 'complete' && pending) {
            this.workerCards = pending.filter((c: ApprovalCard) => !c.expires || c.expires > Date.now());
            pending = null;
            this.bridge.notify();
          } else if (frame.type === 'end' || raw['type'] === 'error') {
            pending = null;
            this.workerCards = [];
            this.workerStream = '';
            this.bridge.notify();
          }
        }
      );
    } catch {
      this.workerCards = [];
    }
  }

  hydrateHostClientIds(hosts: PairedHost[]): void {
    const svc = this.service;
    if (!svc) {
      return;
    }
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      void svc.hosts.offerForHost(host).then((offer) => {
        if (offer.deviceToken) {
          this.commands.setClientId(host.id, offer.deviceToken);
        }
      }).catch(() => {});
    }
  }

  async sendText(
    text: string,
    enter: boolean,
    attachments: PickedAttachment[] = []
  ): Promise<SendOutcome | null> {
    if (!this.catalogStore.currentHost || !this.currentSession) {
      return null;
    }
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      const trimmed = text.trim();
      if (!trimmed && attachments.length === 0) {
        return null;
      }
      const userRow: ChatRow = {
        id: 'demo-user-' + util.generateRandomUUID(),
        role: 'user',
        text: trimmed || attachments.map((a: PickedAttachment) => a.name).join(', '),
        messageCategory: 'user'
      };
      const isZh = this.settingsState.language.toLowerCase().startsWith('zh');
      const replyRow: ChatRow = {
        id: 'demo-assistant-' + util.generateRandomUUID(),
        role: 'assistant',
        hasRichContent: false,
        text: isZh
          ? '（演示模式离线响应）已收到指令，当前使用本地展示数据进行预览，不会向真实桌面端发送任何请求。'
          : '(Demo Mode offline reply) Instruction acknowledged locally. No network requests are sent while Demo Mode is active.',
        messageCategory: 'assistant'
      };
      this.draft = '';
      this.chat = this.chat.concat([userRow, replyRow]);
      this.kits?.haptics.impact('light');
      this.bridge.notifyChatStream();
      return 'accepted';
    }
    if (!this.service) {
      return null;
    }
    const workspace = this.catalogStore.selectedWorkspace;
    const key = session.terminal || session.providerId;
    const client = this.sessionClient(host.id);

    if (session.terminal) {
      if (attachments.length > 0) {
        this.bridge.setBanner(t('session.failure.attachmentUnsupportedType'), true);
        return 'rejected';
      }
      if (!client.isAuthenticated()) {
        this.showSendOutcome('disconnected');
        return 'disconnected';
      }
      try {
        const outcome: SendOutcome = await this.commands.sendCommand(
          client,
          session.terminal,
          text,
          enter,
          this.commands.getClientId(host.id)
        );
        if (outcome === 'accepted' && this.drafts?.get(host.id, key) === text) {
          this.drafts.set(host.id, key, '');
        }
        if (this.catalogStore.currentHost?.id === host.id && this.currentSession?.id === session.id) {
          if (outcome === 'accepted' && this.draft === text) {
            this.draft = '';
          }
          this.showSendOutcome(outcome);
        }
        if (outcome === 'accepted') {
          this.kits?.haptics.impact('light');
        }
        this.bridge.notify();
        return outcome;
      } catch (error) {
        this.bridge.setBanner((error as Error).message, true);
        return null;
      }
    }

    if (this.sending) {
      return null;
    }
    if (attachments.length > 0 && !this.kits?.files) {
      this.bridge.setBanner(t('session.failure.attachmentUnreadable'), true);
      return 'rejected';
    }
    const previousDraft = this.draft;
    const pendingId = 'pending:' + util.generateRandomUUID();
    const pendingAttachmentsLabel = attachments.map((item: PickedAttachment) => item.name).join(', ');
    const pendingText = text.trim().length > 0 ? text : pendingAttachmentsLabel;
    const pendingRow: ChatRow = {
      id: pendingId,
      role: 'user',
      text: pendingText,
      pending: true,
      pendingClientId: pendingId,
      messageCategory: 'user'
    };
    const existingPending = this.pendingUserMessages.get(session.providerId) ?? [];
    this.pendingUserMessages.set(session.providerId, existingPending.concat(pendingRow));

    if (this.drafts?.get(host.id, key) === text) {
      this.drafts.set(host.id, key, '');
    }
    if (this.draft === text) {
      this.draft = '';
    }
    this.chat = this.chat.concat(pendingRow);
    this.sending = true;
    this.kits?.haptics.impact('light');
    this.bridge.notifyImmediate('chat');

    try {
      const uploadedAttachments: UploadedSessionAttachment[] = [];
      for (let i = 0; i < attachments.length; i++) {
        const picked = attachments[i];
        if (!this.kits?.files) {
          throw new Error(t('session.failure.attachmentUnreadable'));
        }
        const base64: string = await this.kits.files.readFileAsBase64(picked.uri, AGENT_SESSION_ATTACHMENT_MAX_BYTES);
        if (!base64 || base64.length === 0) {
          throw new Error(t('session.failure.attachmentEmpty'));
        }
        const isImage = picked.kind === 'image' || picked.mimeType.toLowerCase().startsWith('image/');
        const logical = this.service.logicalClient(host.id);
        const uploaded = await executeWithReconnectRetry(
          logical,
          () => uploadSessionAttachment(
            client,
            session.providerId,
            picked.name,
            base64,
            picked.uri,
            isImage
          ),
          2,
          15000
        );
        uploadedAttachments.push(uploaded);
      }

      const outcome: SendOutcome = await sendChat(
        client,
        session.providerId,
        this.chatFence,
        text,
        uploadedAttachments
      );
      if (outcome === 'accepted') {
        this.feedStore.beginUserLiveView(host, workspace, session);
      }
      if (outcome !== 'accepted') {
        this.removePendingUserRow(session.providerId, pendingId);
        if (this.catalogStore.currentHost?.id === host.id && this.currentSession?.id === session.id) {
          if (!this.draft) {
            this.draft = previousDraft;
            this.drafts?.set(host.id, key, previousDraft);
          }
          this.showSendOutcome(outcome);
        }
      } else if (this.catalogStore.currentHost?.id === host.id && this.currentSession?.id === session.id) {
        this.showSendOutcome(outcome);
      }
      return outcome;
    } catch (error) {
      this.removePendingUserRow(session.providerId, pendingId);
      if (this.catalogStore.currentHost?.id === host.id && this.currentSession?.id === session.id && !this.draft) {
        this.draft = previousDraft;
        this.drafts?.set(host.id, key, previousDraft);
      }
      this.bridge.setBanner((error as Error).message || t('session.failure.attachmentUnreadable'), true);
      return attachments.length > 0 ? 'rejected' : null;
    } finally {
      this.sending = false;
      this.bridge.notifyImmediate('chat');
    }
  }

  hostSupportsConversationStop(hostId?: string): boolean {
    const resolvedHostId = hostId ?? this.catalogStore.currentHost?.id ?? '';
    if (!resolvedHostId || !this.service) {
      return false;
    }
    return Boolean(
      this.service.capabilities
        .get(resolvedHostId)
        ?.includes(AGENT_SESSION_CONVERSATION_STOP_RUNTIME_CAPABILITY)
    );
  }

  async cancelActiveTurn(): Promise<boolean> {
    if (this.stoppingTurn) {
      return false;
    }
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    if (!host || !session) {
      return false;
    }
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      this.runningTurnId = '';
      this.kits?.haptics.impact('light');
      this.bridge.notifyChatStream();
      return true;
    }
    if (!this.service) {
      return false;
    }
    const revision = this.chatRevision;
    if (session.terminal) {
      const client = this.sessionClient(host.id);
      if (!client.isAuthenticated()) {
        this.showSendOutcome('disconnected');
        return false;
      }
      this.stoppingTurn = true;
      this.bridge.notifyImmediate('chat');
      try {
        await this.sendTerminalBytes('\x1b');
        this.kits?.haptics.impact('light');
        return true;
      } finally {
        if (revision === this.chatRevision) {
          this.stoppingTurn = false;
          this.bridge.notifyImmediate('chat');
        }
      }
    }
    if (!session.providerId || this.chatFence < 0) {
      this.bridge.setBanner(t('session.useNativeChatStop.stopNotSent'), true);
      return false;
    }
    const supportsConversationStop = this.hostSupportsConversationStop(host.id);
    const turnId = this.runningTurnId;
    if (!supportsConversationStop && !turnId) {
      this.bridge.setBanner(t('session.useNativeChatStop.stopNotSent'), true);
      return false;
    }
    const client = this.sessionClient(host.id);
    if (!client.isAuthenticated()) {
      this.showSendOutcome('disconnected');
      return false;
    }
    const targetFence = this.chatFence;
    this.stoppingTurn = true;
    this.bridge.notifyImmediate('chat');
    try {
      const outcome = await cancelChatTurn(
        client,
        session.providerId,
        targetFence,
        supportsConversationStop ? undefined : turnId
      );
      if (revision !== this.chatRevision) {
        return outcome === 'accepted';
      }
      if (outcome === 'accepted') {
        this.kits?.haptics.impact('light');
        if (this.chatPollingFallback) {
          void this.refreshChat(revision);
        }
        return true;
      }
      if (outcome === 'unknown') {
        this.bridge.setBanner(t('session.useNativeChatStop.stopUnconfirmed'), true);
      } else {
        this.bridge.setBanner(t('session.useNativeChatStop.stopNotSent'), true);
      }
      return false;
    } finally {
      if (revision === this.chatRevision) {
        this.stoppingTurn = false;
        this.bridge.notifyImmediate('chat');
      }
    }
  }

  async sendTerminalBytes(sequence: string): Promise<void> {
    if (!this.catalogStore.currentHost || !this.currentSession?.terminal || !this.service) {
      return;
    }
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    const client = this.sessionClient(host.id);
    if (!client.isAuthenticated()) {
      return;
    }
    try {
      const result = await this.commands.sendApproval(
        client,
        session.terminal,
        sequence,
        this.commands.getClientId(host.id)
      );
      if (
        result !== 'dropped' &&
        result !== 'disconnected' &&
        this.catalogStore.currentHost?.id === host.id &&
        this.currentSession?.id === session.id
      ) {
        this.showSendOutcome(result);
      }
    } catch (error) {
      this.bridge.setBanner((error as Error).message, true);
    }
  }

  async answerApprovalCard(card: ApprovalCard, choice: ApprovalChoice): Promise<void> {
    const session = this.currentSession;
    const host = this.catalogStore.currentHost;
    if (session && host && isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      this.approvals = this.approvals.filter((item: ApprovalCard) => item.itemId !== card.itemId);
      const denied = choice.send === 'deny';
      const isZh = this.settingsState.language.toLowerCase().startsWith('zh');
      const statusRow: ChatRow = {
        id: 'demo-approval-status-' + util.generateRandomUUID(),
        role: 'system',
        text: isZh
          ? (denied ? `已拒绝命令：${card.detail}` : `已确认执行：${card.detail}`)
          : (denied ? `Denied: ${card.detail}` : `Approved: ${card.detail}`),
        messageCategory: 'approval',
        categoryDetail: denied ? 'denied' : 'allowed'
      };
      this.chat = this.chat.concat(statusRow);
      this.kits?.haptics.notify('success');
      this.bridge.notifyChatStream();
      return;
    }
    if (!session || !host || !this.service || this.sending || (!card.dispatch && this.chatFence < 0) || !this.chatMode) {
      return;
    }
    if (card.dispatch) {
      const live = this.workerCards.find((c: ApprovalCard) => c.dispatch === card.dispatch && c.itemId === card.itemId);
      if (!live || (live.expires && live.expires <= Date.now()) || !live.options.some((o: ApprovalChoice) => o.send === choice.send)) {
        return;
      }
      this.sending = true;
      this.bridge.notify();
      try {
        const params: Record<string, Object> = {
          'dispatch': card.dispatch,
          'prompt': card.itemId,
          'decision': choice.send
        };
        if (choice.send === 'deny') {
          params['reason'] = 'Denied by the owner.';
        }
        const result = readResult(await this.sessionClient(host.id).request('orchestration.approvalAnswer', params));
        if (result['approvalId'] !== card.itemId) {
          throw new Error(t('platform.state.workerApprovalUnconfirmed'));
        }
        if (this.currentSession?.providerId === session.providerId && this.catalogStore.currentHost?.id === host.id) {
          this.workerCards = this.workerCards.filter((c: ApprovalCard) => c.itemId !== card.itemId || c.dispatch !== card.dispatch);
          this.syncOpenSessionLiveViewState();
        }
        this.kits?.haptics.notify('success');
        void this.service.refresh(host.id).catch(() => {});
      } catch (error) {
        this.bridge.setBanner((error as Error).message, true);
      } finally {
        this.sending = false;
        this.bridge.notify();
      }
      return;
    }

    const current = this.approvals.find((item: ApprovalCard) => item.itemId === card.itemId && item.revision === card.revision);
    if (!current?.options.some((item: ApprovalChoice) => item.send === choice.send)) {
      return;
    }
    const revision = this.chatRevision;
    let shouldReconcile = false;
    this.sending = true;
    this.bridge.notify();
    try {
      const request = approvalRequest(session.providerId, this.chatFence, card.itemId, card.revision, choice.send, util.generateRandomUUID());
      const response = readResult(await this.sessionClient(host.id).request('agentSession.respondToApproval', request));
      if (response['ok'] !== true) {
        shouldReconcile = true;
        throw new Error(t('application.feedAction.approvalNotConfirmed'));
      }
      this.approvals = this.approvals.filter((item: ApprovalCard) => item.itemId !== card.itemId);
      this.syncOpenSessionLiveViewState();
      this.kits?.haptics.notify('success');
      void this.service.refresh(host.id).catch(() => {});
    } catch (error) {
      shouldReconcile = true;
      if (revision === this.chatRevision) {
        this.bridge.setBanner((error as Error).message, true);
      }
    } finally {
      if (revision === this.chatRevision && this.chatPollingFallback) {
        clearTimeout(this.chatTimer);
        this.chatFence = -1;
        this.approvals = [];
        this.questions = [];
        await this.refreshChat(++this.chatRevision);
      } else if (revision === this.chatRevision && shouldReconcile) {
        await this.reconcileOpenChatPrompts(revision);
      }
      this.sending = false;
      this.bridge.notify();
    }
  }

  async answerQuestionCard(card: QuestionCard, answers: QuestionAnswer[]): Promise<void> {
    const session = this.currentSession;
    const host = this.catalogStore.currentHost;
    if (session && host && isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(host.id)) {
      this.questions = this.questions.filter((item: QuestionCard) => item.itemId !== card.itemId);
      this.kits?.haptics.notify('success');
      this.bridge.notifyChatStream();
      return;
    }
    if (!session || !host || !this.service || this.sending || this.chatFence < 0 || !this.chatMode) {
      return;
    }
    const revision = this.chatRevision;
    let shouldReconcile = false;
    this.sending = true;
    this.bridge.notify();
    try {
      const request = questionRequest(session.providerId, this.chatFence, card.itemId, card.revision, answers, util.generateRandomUUID());
      const response = readResult(await this.sessionClient(host.id).request('agentSession.respondToQuestion', request));
      if (response['ok'] !== true) {
        shouldReconcile = true;
        throw new Error(t('application.feedAction.answerNotConfirmed'));
      }
      this.questions = this.questions.filter((item: QuestionCard) => item.itemId !== card.itemId);
      this.syncOpenSessionLiveViewState();
      this.kits?.haptics.notify('success');
      void this.service.refresh(host.id).catch(() => {});
    } catch (error) {
      shouldReconcile = true;
      if (revision === this.chatRevision) {
        this.bridge.setBanner((error as Error).message, true);
      }
    } finally {
      if (revision === this.chatRevision && this.chatPollingFallback) {
        clearTimeout(this.chatTimer);
        this.chatFence = -1;
        this.approvals = [];
        this.questions = [];
        await this.refreshChat(++this.chatRevision);
      } else if (revision === this.chatRevision && shouldReconcile) {
        await this.reconcileOpenChatPrompts(revision);
      }
      this.sending = false;
      this.bridge.notify();
    }
  }

  private async reconcileOpenChatPrompts(revision: number): Promise<void> {
    const host = this.catalogStore.currentHost;
    const session = this.currentSession;
    if (
      revision !== this.chatRevision ||
      !host ||
      !session ||
      !this.service ||
      !this.chatMode ||
      session.terminal ||
      !session.providerId
    ) {
      return;
    }
    try {
      const snap = await readSessionPromptSnapshot(this.sessionClient(host.id), session.providerId);
      if (!snap || revision !== this.chatRevision) {
        return;
      }
      this.approvals = snap.approvals;
      this.questions = snap.questions;
      if (snap.fence >= 0) {
        this.chatFence = snap.fence;
      }
      this.syncOpenSessionLiveViewState();
      this.bridge.notifyChatStream();
    } catch {
      // Best-effort prompt reconciliation on failure
    }
  }

  private syncOpenSessionLiveViewState(): void {
    const hostId = this.catalogStore.currentHost?.id ?? '';
    const workspace = this.catalogStore.selectedWorkspace;
    const paneKey = this.currentSession?.paneKey ?? '';
    if (!hostId || !workspace || !paneKey) {
      return;
    }
    const waiting = this.approvals.length > 0 || this.questions.length > 0 || this.workerCards.length > 0;
    this.feedStore.updateSessionInteractionState(hostId, workspace, paneKey, waiting);
  }

  private showSendOutcome(outcome: SendOutcome): void {
    if (outcome === 'accepted') {
      this.bridge.clearBanner();
    } else if (outcome === 'dropped') {
      return;
    } else if (outcome === 'disconnected') {
      this.bridge.setBanner(t('platform.state.sendDisconnected'), true);
    } else if (outcome === 'rejected') {
      this.bridge.setBanner(t('platform.state.sendRejected'), true);
    } else {
      this.bridge.setBanner(t('platform.state.sendUnconfirmed'), true);
    }
  }

  private visualSourceKey(hostId: string, executionHost: string): string {
    return `${hostId}::${executionHost}`;
  }

  private resolveVisualTarget(
    sessionIdOverride?: string,
    hostIdOverride?: string,
    executionHostOverride?: string
  ): [string, string, string] {
    const hostId = hostIdOverride || this.catalogStore.currentHost?.id || '';
    const sessionId = sessionIdOverride || this.currentSession?.providerId || this.currentSession?.id || '';
    const executionHost =
      executionHostOverride !== undefined
        ? executionHostOverride
        : this.catalogStore.effectiveExecutionHostForWorkspace(hostId, this.catalogStore.selectedWorkspace);
    return [hostId, executionHost, sessionId];
  }

  activeVisualScopeKey(): string {
    const target = this.resolveVisualTarget();
    return `${target[0]}::${target[1]}::${target[2]}`;
  }

  peekSessionVisual(
    file: string,
    sessionIdOverride?: string,
    hostIdOverride?: string,
    executionHostOverride?: string
  ): HarmonyVisualReadyResult | null {
    const target = this.resolveVisualTarget(sessionIdOverride, hostIdOverride, executionHostOverride);
    const hostId = target[0];
    const executionHost = target[1];
    const sessionId = target[2];
    if (!hostId || !sessionId || !file) {
      return null;
    }
    return peekCachedVisual(this.visualSourceKey(hostId, executionHost), sessionId, file);
  }

  async readSessionVisual(
    file: string,
    forceRefresh: boolean = false,
    sessionIdOverride?: string,
    hostIdOverride?: string,
    executionHostOverride?: string
  ): Promise<HarmonyVisualReadResult> {
    const target = this.resolveVisualTarget(sessionIdOverride, hostIdOverride, executionHostOverride);
    const hostId = target[0];
    const executionHost = target[1];
    const sessionId = target[2];
    if (!hostId || !sessionId || !file || !this.service) {
      return {
        kind: 'unreachable',
        html: '',
        revision: '',
        hasLocalImages: true,
        hasRetryableImageFailure: false,
        staticLinks: []
      };
    }
    const client = this.sessionClient(hostId, executionHost);
    const source: HarmonyVisualRpcSource = {
      sourceKey: this.visualSourceKey(hostId, executionHost),
      sessionId,
      request: async (
        method: string,
        params: Record<string, object | string | number | boolean>,
        timeoutMs: number
      ): Promise<HarmonyVisualRpcResponse> => {
        const res = await client.request(method, params as Object, undefined, timeoutMs);
        return {
          ok: res.ok,
          result: res.result as object | undefined,
          errorCode: res.error?.code,
          errorMessage: res.error?.message
        };
      }
    };
    const labels: HarmonyVisualImageLabels = {
      notFound: t('chat.nativeChatVisual.imageNotFound'),
      notAnImage: t('chat.nativeChatVisual.imageNotAnImage'),
      tooLarge: t('chat.nativeChatVisual.imageTooLarge'),
      unavailable: t('chat.nativeChatVisual.imageUnavailable')
    };
    return await readHarmonyVisual(source, file, labels, forceRefresh);
  }

  dispose(): void {
    this.stopChat();
  }
}

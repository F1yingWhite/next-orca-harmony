import { util } from '@kit.ArkTS';
import {
  AGENT_SESSION_CURRENT_REQUESTS_CLIENT_CAPABILITY,
  ApprovalChoice,
  approvalRequest,
  ApprovalCard,
  BotAccessRequestEntry,
  BotItemDecision,
  BotItemEntry,
  BotItemOpenAsk,
  BotItemReply,
  createAgentSessionCurrentRequestsReader,
  HomeRow,
  promptCards,
  QuestionAnswer,
  QuestionCard,
  QuestionOption,
  questionRequest,
  resolveChatAsk,
  ResolvedChatAsk
} from '../mobile/orca-mobile';
import {
  FeedCardActionStrip,
  FeedFilterState,
  FeedQuickActionKind,
  FeedQuickActionOption
} from '../platform/contracts';
import { t } from '../i18n/harmony-i18n';
import { readResult, RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { resolveFeedStripContextText } from './feed-context-text';
import {
  isNeedsYouActivityRow,
  isWorkingActivityRow
} from './activity-ranking';
import { loadSessions, SessionTab, Workspace } from './agent-catalog-service';
import {
  decideBotAccessRequest,
  isClosedBotItemStatus,
  loadBotAccessRequests,
  loadBotChats,
  loadBotItems,
  readBotItemDetail,
  readBotItemOpenAsk,
  respondToBotItem
} from './home-catalog';

export type FeedRowSourceKind = 'agent' | 'bot' | 'bot-access';
export type FeedRowCategory = 'needs-you' | 'running' | 'unread';

export interface FeedItemModel {
  id: string;
  sourceKind: FeedRowSourceKind;
  category: FeedRowCategory;
  hostId: string;
  hostName: string;
  title: string;
  subtitle: string;
  detail: string;
  state: string;
  stateWord: string;
  age: string;
  activityAt: number;
  needsYou: number;
  unread: boolean;
  offline: boolean;
  paused: boolean;
  workspace: string;
  pane: string;
  botId: string;
  botSession: string;
  botAgent: string;
  agentType: string;
  avatarUri: string;
  mascot: string;
  avatarColor: string;
  avatarText: string;
  questionMultiSelect: boolean;
  row: HomeRow;
  accessRequest?: BotAccessRequestEntry;
  actionStrip: FeedCardActionStrip | null;
}

export interface FeedQuickExecuteResult {
  ok: boolean;
  openSession?: boolean;
  openHost?: boolean;
  togglePauseBot?: boolean;
  markReadAgent?: boolean;
  staleItem?: boolean;
  errorMessage?: string;
}

export const FEED_BOT_DONE_OPTION_ID = '__bot_done__';
export const FEED_BOT_SNOOZE_OPTION_ID = '__bot_snooze__';

const CHAT_PANE_PREFIX = 'structured-agent-session-';

export function extractSessionIdFromPane(pane: string): string {
  if (!pane || !pane.startsWith(CHAT_PANE_PREFIX)) {
    return '';
  }
  const sep = pane.lastIndexOf(':');
  if (sep <= CHAT_PANE_PREFIX.length) {
    return '';
  }
  return pane.slice(CHAT_PANE_PREFIX.length, sep);
}

function isAgentNeedsYou(row: HomeRow): boolean {
  return isNeedsYouActivityRow(row);
}

function isAgentRunning(row: HomeRow): boolean {
  return isWorkingActivityRow(row, false);
}

function isBotNeedsYou(row: HomeRow): boolean {
  return isNeedsYouActivityRow(row);
}

function isBotRunning(row: HomeRow): boolean {
  return isWorkingActivityRow(row, true);
}

function isItemActivelyRunning(item: FeedItemModel): boolean {
  if (item.offline || (item.sourceKind === 'bot' && item.paused)) {
    return false;
  }
  const st = (item.state || '').toLowerCase();
  return st === 'working' || st === 'monitoring' || st === 'running' || st === 'streaming';
}

function createEmptyStrip(
  kind: FeedQuickActionKind,
  hostId: string
): FeedCardActionStrip {
  return {
    kind: kind,
    hostId: hostId,
    sessionId: '',
    fence: -1,
    itemId: '',
    revision: 0,
    questionId: '',
    botId: '',
    botItemUid: '',
    askEventId: '',
    othersLastEventId: '',
    decisionIndex: 0,
    accessRequestId: '',
    promptText: '',
    contextText: '',
    options: [],
    supportsOtherInput: false,
    supportsFeedback: false,
    supportsOpenChat: true,
    busy: false,
    errorText: ''
  };
}

function createRunningAgentStrip(row: HomeRow, hostId: string): FeedCardActionStrip {
  const strip = createEmptyStrip('running-controls', hostId);
  const options: FeedQuickActionOption[] = [
    {
      id: 'open-chat',
      label: t('application.feedAction.viewChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    }
  ];
  if (row.unread) {
    options.push({
      id: 'mark-read',
      label: t('application.feedAction.markRead'),
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    });
  }
  strip.options = options;
  strip.supportsOpenChat = true;
  return strip;
}

function createRunningBotStrip(row: HomeRow, hostId: string): FeedCardActionStrip {
  const strip = createEmptyStrip('running-controls', hostId);
  strip.botId = row.botId ?? '';
  strip.options = [
    {
      id: 'open-chat',
      label: t('application.feedAction.openChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    },
    {
      id: 'pause-bot',
      label: t('application.feedAction.pause'),
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    }
  ];
  strip.supportsOpenChat = true;
  return strip;
}

function createUnreadRowStrip(row: HomeRow, hostId: string, isBot: boolean): FeedCardActionStrip {
  const strip = createEmptyStrip('running-controls', hostId);
  strip.botId = isBot ? (row.botId ?? '') : '';
  strip.options = [
    {
      id: 'open-chat',
      label: t('application.feedAction.viewChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    },
    {
      id: 'mark-read',
      label: t('application.feedAction.markRead'),
      detail: '',
      tone: 'neutral',
      recommended: false,
      selected: false
    }
  ];
  strip.supportsOpenChat = true;
  return strip;
}

function createAccessRequestStrip(
  req: BotAccessRequestEntry,
  hostId: string
): FeedCardActionStrip {
  const strip = createEmptyStrip('bot-access-request', hostId);
  strip.botId = req.botId;
  strip.accessRequestId = req.requestId;
  strip.promptText = `${req.person} · ${req.source}`;
  strip.supportsOpenChat = false;
  strip.options = [
    {
      id: 'grant',
      label: t('common.allow'),
      detail: '',
      tone: 'primary',
      recommended: true,
      selected: false
    },
    {
      id: 'decline',
      label: t('common.deny'),
      detail: '',
      tone: 'danger',
      recommended: false,
      selected: false
    }
  ];
  return strip;
}

function fallbackNeedsYouBotStrip(row: HomeRow, hostId: string): FeedCardActionStrip {
  const strip = createEmptyStrip('bot-item-options', hostId);
  strip.botId = row.botId ?? '';
  strip.promptText = row.detail;
  strip.supportsOtherInput = false;
  strip.supportsOpenChat = true;
  strip.options = [
    {
      id: 'open-chat',
      label: t('application.feedAction.openChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    }
  ];
  return strip;
}

function fallbackNeedsYouAgentStrip(row: HomeRow, hostId: string): FeedCardActionStrip {
  const strip = createEmptyStrip('running-controls', hostId);
  strip.promptText = row.detail;
  strip.supportsOpenChat = true;
  strip.options = [
    {
      id: 'open-chat',
      label: t('application.feedAction.openChat'),
      detail: '',
      tone: 'primary',
      recommended: false,
      selected: false
    }
  ];
  return strip;
}

function cloneStripWithOptions(
  strip: FeedCardActionStrip,
  options: FeedQuickActionOption[],
  busy: boolean,
  errorText: string
): FeedCardActionStrip {
  return {
    kind: strip.kind,
    hostId: strip.hostId,
    sessionId: strip.sessionId,
    fence: strip.fence,
    itemId: strip.itemId,
    revision: strip.revision,
    questionId: strip.questionId,
    botId: strip.botId,
    botItemUid: strip.botItemUid,
    askEventId: strip.askEventId,
    othersLastEventId: strip.othersLastEventId,
    decisionIndex: strip.decisionIndex,
    accessRequestId: strip.accessRequestId,
    promptText: strip.promptText,
    contextText: strip.contextText ?? '',
    options: options,
    supportsOtherInput: strip.supportsOtherInput,
    supportsFeedback: strip.supportsFeedback,
    supportsOpenChat: strip.supportsOpenChat,
    busy: busy,
    errorText: errorText
  };
}

export function buildFeedItems(
  feedAgents: HomeRow[],
  feedBots: HomeRow[],
  accessRequestsByHost: Map<string, BotAccessRequestEntry[]>,
  hostNames: Map<string, string>,
  cachedStrips: Map<string, FeedCardActionStrip>,
  multiSelectByItemId: Map<string, boolean>,
  filterState: FeedFilterState,
  language: string
): FeedItemModel[] {
  void language;
  const items: FeedItemModel[] = [];

  // Index live bots so bot-access and bot-owned workspace rows inherit identical avatar/mascot metadata
  const botsByHostAndId: Map<string, HomeRow> = new Map();
  const botsByHostAndWorkspace: Map<string, HomeRow> = new Map();
  const botsByHostAndPane: Map<string, HomeRow> = new Map();
  for (const bot of feedBots) {
    const bHost = bot.hostId ?? '';
    if (bot.botId) {
      botsByHostAndId.set(`${bHost}:${bot.botId}`, bot);
    }
    if (bot.workspace) {
      botsByHostAndWorkspace.set(`${bHost}:${bot.workspace}`, bot);
    }
    if (bot.pane) {
      botsByHostAndPane.set(`${bHost}:${bot.pane}`, bot);
    }
  }

  accessRequestsByHost.forEach((reqs: BotAccessRequestEntry[], hostId: string) => {
    const hostName = hostNames.get(hostId) ?? '';
    for (const req of reqs) {
      const id = `bot-access:${hostId}:${req.requestId}`;
      const matchedBot = req.botId ? botsByHostAndId.get(`${hostId}:${req.botId}`) : undefined;
      const accessRow: HomeRow = {
        key: id,
        hostId: hostId,
        desktopName: hostName,
        botId: req.botId,
        title: req.botName || t('application.feedAction.botAccessRequestTitle'),
        detail: `${req.person} (${req.source})`,
        workspace: matchedBot?.workspace ?? '',
        pane: matchedBot?.pane ?? '',
        age: req.age,
        state: 'permission',
        stateWord: t('application.feedAction.botAccessRequestState'),
        needsYou: 1,
        avatarUri: matchedBot?.avatarUri,
        mascot: matchedBot?.mascot,
        avatarColor: matchedBot?.avatarColor,
        avatarText: matchedBot?.avatarText,
        activityAt: req.createdAt
      };
      items.push({
        id: id,
        sourceKind: 'bot-access',
        category: 'needs-you',
        hostId: hostId,
        hostName: hostName,
        title: accessRow.title,
        subtitle: [req.workspaceName, hostName].filter((s: string) => !!s).join(' · '),
        detail: `${req.person} · ${req.source}`,
        state: 'permission',
        stateWord: accessRow.stateWord ?? '',
        age: req.age,
        activityAt: req.createdAt,
        needsYou: 1,
        unread: true,
        offline: false,
        paused: false,
        workspace: matchedBot?.workspace ?? '',
        pane: matchedBot?.pane ?? '',
        botId: req.botId,
        botSession: matchedBot?.botSession ?? '',
        botAgent: matchedBot?.botAgent ?? '',
        agentType: matchedBot?.botAgent ?? '',
        avatarUri: matchedBot?.avatarUri ?? '',
        mascot: matchedBot?.mascot ?? '',
        avatarColor: matchedBot?.avatarColor ?? '',
        avatarText: matchedBot?.avatarText || (req.botName ? req.botName.slice(0, 1).toUpperCase() : 'B'),
        questionMultiSelect: false,
        row: accessRow,
        accessRequest: req,
        actionStrip: cachedStrips.get(id) ?? createAccessRequestStrip(req, hostId)
      });
    }
  });

  const emittedBotPanes: Set<string> = new Set();
  for (const row of feedBots) {
    if (row.offline) {
      continue;
    }
    const needsYou = isBotNeedsYou(row);
    const unread = !needsYou && row.unread === true;
    const running = !needsYou && !unread && isBotRunning(row);
    if (!needsYou && !unread && !running) {
      continue;
    }
    const hostId = row.hostId ?? '';
    if (row.pane) {
      emittedBotPanes.add(`${hostId}:${row.pane}`);
    }
    const hostName = row.desktopName || hostNames.get(hostId) || '';
    const botId = row.botId ?? '';
    const id = `bot:${hostId}:${botId || row.key || row.title}`;
    const category: FeedRowCategory = needsYou ? 'needs-you' : (unread ? 'unread' : 'running');
    const defaultStrip = needsYou
      ? fallbackNeedsYouBotStrip(row, hostId)
      : (unread
        ? createUnreadRowStrip(row, hostId, true)
        : createRunningBotStrip(row, hostId));
    items.push({
      id: id,
      sourceKind: 'bot',
      category: category,
      hostId: hostId,
      hostName: hostName,
      title: row.title,
      subtitle: hostName,
      detail: row.detail,
      state: row.state || row.dot || (needsYou ? 'permission' : (running ? 'working' : 'completed')),
      stateWord: needsYou
        ? t('application.feedAction.needsYou')
        : (running ? t('application.feedAction.running') : t('application.feedAction.completedUnread')),
      age: row.age ?? '',
      activityAt: row.activityAt ?? 0,
      needsYou: row.needsYou ?? (needsYou ? 1 : 0),
      unread: row.unread === true,
      offline: false,
      paused: row.paused === true,
      workspace: row.workspace,
      pane: row.pane,
      botId: botId,
      botSession: row.botSession ?? '',
      botAgent: row.botAgent ?? '',
      agentType: row.botAgent ?? '',
      avatarUri: row.avatarUri ?? '',
      mascot: row.mascot ?? '',
      avatarColor: row.avatarColor ?? '',
      avatarText: row.avatarText ?? '',
      questionMultiSelect: multiSelectByItemId.get(id) === true,
      row: row,
      actionStrip: cachedStrips.get(id) ?? defaultStrip
    });
  }

  for (const row of feedAgents) {
    if (row.stale || row.offline) {
      continue;
    }
    const hostId = row.hostId ?? '';
    if (row.pane && emittedBotPanes.has(`${hostId}:${row.pane}`)) {
      continue;
    }
    const needsYou = isAgentNeedsYou(row);
    const unread = !needsYou && row.unread === true;
    const running = !needsYou && !unread && isAgentRunning(row);
    if (!needsYou && !unread && !running) {
      continue;
    }
    const hostName = row.desktopName || hostNames.get(hostId) || '';
    const id = `agent:${hostId}:${row.pane || row.key || row.workspace}`;
    const category: FeedRowCategory = needsYou ? 'needs-you' : (unread ? 'unread' : 'running');
    const subtitleParts: string[] = [];
    if (row.place) {
      subtitleParts.push(row.place);
    }
    if (hostName && !row.place?.includes(hostName)) {
      subtitleParts.push(hostName);
    }
    const defaultStrip = needsYou
      ? fallbackNeedsYouAgentStrip(row, hostId)
      : (unread
        ? createUnreadRowStrip(row, hostId, false)
        : createRunningAgentStrip(row, hostId));
    const matchedBot =
      (row.botId ? botsByHostAndId.get(`${hostId}:${row.botId}`) : undefined) ??
      (row.pane ? botsByHostAndPane.get(`${hostId}:${row.pane}`) : undefined) ??
      (row.workspace ? botsByHostAndWorkspace.get(`${hostId}:${row.workspace}`) : undefined);
    items.push({
      id: id,
      sourceKind: 'agent',
      category: category,
      hostId: hostId,
      hostName: hostName,
      title: row.title,
      subtitle: subtitleParts.join(' · '),
      detail: row.detail,
      state: row.state || row.dot || (needsYou ? 'waiting' : (running ? 'working' : 'completed')),
      stateWord: row.stateWord || (needsYou
        ? t('application.feedAction.needsYou')
        : (running ? t('application.feedAction.running') : t('application.feedAction.completedUnread'))),
      age: row.age ?? '',
      activityAt: row.activityAt ?? 0,
      needsYou: row.needsYou ?? (needsYou ? 1 : 0),
      unread: row.unread === true,
      offline: false,
      paused: false,
      workspace: row.workspace,
      pane: row.pane,
      botId: matchedBot?.botId ?? row.botId ?? '',
      botSession: matchedBot?.botSession ?? row.botSession ?? '',
      botAgent: matchedBot?.botAgent ?? row.botAgent ?? '',
      agentType: row.agentType ?? matchedBot?.botAgent ?? '',
      avatarUri: matchedBot?.avatarUri ?? row.avatarUri ?? '',
      mascot: matchedBot?.mascot ?? row.mascot ?? '',
      avatarColor: matchedBot?.avatarColor ?? row.avatarColor ?? '',
      avatarText: matchedBot?.avatarText ?? row.avatarText ?? '',
      questionMultiSelect: multiSelectByItemId.get(id) === true,
      row: row,
      actionStrip: cachedStrips.get(id) ?? defaultStrip
    });
  }

  const words = filterState.searchQuery.trim().toLowerCase();
  const filtered = items.filter((item: FeedItemModel) => {
    if (filterState.filter === 'needs-you' && item.category !== 'needs-you') {
      return false;
    }
    if (filterState.filter === 'running' && item.category !== 'running' && !isItemActivelyRunning(item)) {
      return false;
    }
    if (!words) {
      return true;
    }
    return item.title.toLowerCase().includes(words) ||
      item.subtitle.toLowerCase().includes(words) ||
      item.detail.toLowerCase().includes(words) ||
      (item.actionStrip?.promptText ?? '').toLowerCase().includes(words) ||
      (item.actionStrip?.contextText ?? '').toLowerCase().includes(words);
  });

  filtered.sort((a: FeedItemModel, b: FeedItemModel) => {
    const aCat = a.category === 'needs-you' ? 0 : (a.category === 'unread' ? 1 : 2);
    const bCat = b.category === 'needs-you' ? 0 : (b.category === 'unread' ? 1 : 2);
    if (aCat !== bCat) {
      return aCat - bCat;
    }
    if (b.activityAt !== a.activityAt) {
      return b.activityAt - a.activityAt;
    }
    return a.title.localeCompare(b.title);
  });

  return filtered;
}

export async function loadAllHostAccessRequests(
  hosts: string[],
  clientForHost: (hostId: string) => DirectTransport | null
): Promise<Map<string, BotAccessRequestEntry[]>> {
  const result: Map<string, BotAccessRequestEntry[]> = new Map();
  await Promise.all(
    hosts.map(async (hostId: string): Promise<void> => {
      const client = clientForHost(hostId);
      if (!client) {
        return;
      }
      const list = await loadBotAccessRequests(client);
      if (list.length > 0) {
        result.set(hostId, list);
      }
    })
  );
  return result;
}

function findSessionIdInWorkspaces(
  workspaces: Workspace[],
  workspaceId: string,
  pane: string
): string {
  const ws = workspaces.find((w: Workspace) => w.id === workspaceId);
  const rawAgents = ws?.raw['agents'];
  if (!Array.isArray(rawAgents)) {
    return '';
  }
  for (const entry of rawAgents as Object[]) {
    const agent = entry as Record<string, Object>;
    if (agent['paneKey'] !== pane) {
      continue;
    }
    const providerSession = agent['providerSession'] as Record<string, Object> | undefined;
    if (providerSession && typeof providerSession['id'] === 'string') {
      return providerSession['id'] as string;
    }
  }
  return '';
}

async function resolveAgentSessionId(
  client: DirectTransport,
  item: FeedItemModel,
  workspaces: Workspace[]
): Promise<string> {
  const fromPane = extractSessionIdFromPane(item.pane);
  if (fromPane) {
    return fromPane;
  }
  const fromCatalog = findSessionIdInWorkspaces(workspaces, item.workspace, item.pane);
  if (fromCatalog) {
    return fromCatalog;
  }
  if (!item.workspace) {
    return '';
  }
  try {
    const tabs: SessionTab[] = await loadSessions(client, item.workspace);
    const matched = tabs.find((tab: SessionTab) => tab.paneKey === item.pane || tab.id === item.pane);
    if (matched && !matched.terminal && matched.providerId) {
      return matched.providerId;
    }
  } catch {
    // Ignore session list lookup failure
  }
  return '';
}

async function readCurrentRequestsItems(
  client: DirectTransport,
  sessionId: string,
  page?: Record<string, Object>
): Promise<object[] | null> {
  const pageReq = page?.['currentRequests'] as Record<string, Object> | undefined;
  const pageMarker = (pageReq?.['marker'] ?? page?.['currentRequestsMarker']) as Record<string, Object> | undefined;
  if (
    pageMarker &&
    typeof pageMarker === 'object' &&
    typeof pageMarker['version'] === 'string' &&
    pageMarker['contract'] === AGENT_SESSION_CURRENT_REQUESTS_CLIENT_CAPABILITY
  ) {
    return await new Promise<object[] | null>((resolve) => {
      let settled = false;
      const done = (items: object[] | null): void => {
        if (!settled) {
          settled = true;
          reader.invalidate();
          resolve(items);
        }
      };
      const reader = createAgentSessionCurrentRequestsReader({
        read: async (req: CurrentRequestsReadArgs): Promise<object> => {
          const params: Record<string, Object> = {
            'sessionId': req.sessionId,
            'version': req.version,
            'cursor': req.cursor
          };
          return readResult(await client.request('agentSession.currentRequests', params));
        },
        complete: (_marker: Record<string, object>, items: Array<Record<string, object>>): void => {
          done(items as object[]);
        },
        replaceMarker: (): void => {},
        error: (): void => {
          done(null);
        }
      });
      reader.observe(pageMarker as Record<string, object>);
      setTimeout(() => done(null), 5000);
    });
  }
  try {
    let version = util.generateRandomUUID();
    let cursor = 0;
    const chunks: string[] = [];
    for (let step = 0; step < 16; step++) {
      const params: Record<string, Object> = {
        'sessionId': sessionId,
        'version': version,
        'cursor': cursor
      };
      const raw = readResult(await client.request('agentSession.currentRequests', params));
      if (raw['restart'] === true) {
        const marker = raw['marker'] as Record<string, Object> | undefined;
        const nextVersion = marker && typeof marker['version'] === 'string' ? marker['version'] as string : '';
        if (!nextVersion || nextVersion === version) {
          return null;
        }
        version = nextVersion;
        cursor = 0;
        chunks.length = 0;
        continue;
      }
      const jsonPiece = typeof raw['json'] === 'string' ? raw['json'] as string : '';
      chunks.push(jsonPiece);
      const nextCursor = raw['nextCursor'];
      if (typeof nextCursor === 'number') {
        cursor = nextCursor;
      } else {
        const parsed = JSON.parse(chunks.join('')) as Object;
        return Array.isArray(parsed) ? parsed as object[] : null;
      }
    }
    return null;
  } catch {
    return null;
  }
}

function buildStripFromApproval(
  hostId: string,
  sessionId: string,
  fence: number,
  approval: ApprovalCard
): FeedCardActionStrip {
  if (approval.inlineAllowed === false || approval.options.length === 0) {
    const openStrip = createEmptyStrip('running-controls', hostId);
    openStrip.sessionId = sessionId;
    openStrip.fence = fence;
    openStrip.itemId = approval.itemId;
    openStrip.revision = approval.revision;
    openStrip.promptText = approval.title || approval.detail;
    openStrip.supportsOpenChat = true;
    openStrip.options = [
      {
        id: 'open-chat',
        label: t('application.feedAction.openChat'),
        detail: '',
        tone: 'primary',
        recommended: false,
        selected: false
      }
    ];
    return openStrip;
  }
  const strip = createEmptyStrip('agent-approval', hostId);
  strip.sessionId = sessionId;
  strip.fence = fence;
  strip.itemId = approval.itemId;
  strip.revision = approval.revision;
  strip.promptText = approval.title || approval.detail;
  strip.contextText = resolveFeedStripContextText(strip.promptText, [approval.detail]);
  strip.supportsFeedback = true;
  strip.supportsOpenChat = true;
  strip.options = approval.options.map((opt: ApprovalChoice): FeedQuickActionOption => {
    const trimmed = opt.send.trim();
    const colonIdx = trimmed.lastIndexOf(':');
    const normalized = (colonIdx >= 0 ? trimmed.slice(colonIdx + 1) : trimmed).toLowerCase();
    const isDeny =
      normalized === 'deny' ||
      normalized === 'decline' ||
      normalized === 'reject_once' ||
      normalized === 'reject';
    const isAllow =
      normalized === 'allow' || normalized === 'accept' || normalized === 'allow_once';
    return {
      id: opt.send,
      label: opt.label,
      detail: '',
      tone: isDeny ? 'danger' : isAllow ? 'primary' : 'neutral',
      recommended: false,
      selected: false
    };
  });
  return strip;
}

export interface HydratedPromptResult {
  strip: FeedCardActionStrip | null;
  multiSelect: boolean;
}

export interface SessionPromptSnapshot {
  fence: number;
  approvals: ApprovalCard[];
  questions: QuestionCard[];
}

export async function readSessionPromptSnapshot(
  client: DirectTransport,
  sessionId: string
): Promise<SessionPromptSnapshot | null> {
  if (!sessionId) {
    return null;
  }
  try {
    const historyParams: Record<string, Object> = {
      'sessionId': sessionId,
      'direction': 'tail',
      'limit': 20
    };
    const historyRaw = readResult(await client.request('agentSession.history', historyParams));
    const page = historyRaw['page'] as Record<string, Object> | undefined;
    const fence = page && typeof page['fence'] === 'number' ? page['fence'] as number : -1;
    if (fence < 0 || !page) {
      return null;
    }
    const currentItems = await readCurrentRequestsItems(client, sessionId, page);
    if (currentItems !== null) {
      const syntheticPage: Record<string, Object> = {
        'items': currentItems,
        'fence': fence
      };
      const cards = promptCards(syntheticPage);
      return {
        fence: fence,
        approvals: cards.approvals,
        questions: cards.questions
      };
    }
    const cards = promptCards(page);
    return {
      fence: fence,
      approvals: cards.approvals,
      questions: cards.questions
    };
  } catch {
    return null;
  }
}

interface CurrentRequestsReadArgs {
  sessionId: string;
  version: string;
  cursor: number;
}

function buildStripFromQuestion(
  hostId: string,
  sessionId: string,
  fence: number,
  question: QuestionCard
): HydratedPromptResult {
  const strip = createEmptyStrip('agent-question', hostId);
  const firstField = question.questions.length > 0 ? question.questions[0] : undefined;
  const multiSelect = firstField ? firstField.multiSelect : false;
  strip.sessionId = sessionId;
  strip.fence = fence;
  strip.itemId = question.itemId;
  strip.revision = question.revision;
  strip.questionId = firstField?.id ?? '';
  strip.promptText = firstField?.question || question.question;
  strip.supportsOtherInput = firstField ? firstField.freeTextSupported : true;
  strip.supportsOpenChat = true;
  const fieldOpts: QuestionOption[] = firstField?.options ?? [];
  strip.options = fieldOpts.map((opt: QuestionOption): FeedQuickActionOption => ({
    id: opt.id,
    label: opt.label,
    detail: opt.description,
    tone: opt.recommended ? 'recommended' : 'neutral',
    recommended: opt.recommended,
    selected: false
  }));
  return { strip: strip, multiSelect: multiSelect };
}

export async function hydrateSessionPromptStrip(
  client: DirectTransport,
  hostId: string,
  sessionId: string
): Promise<HydratedPromptResult> {
  if (!sessionId) {
    return { strip: null, multiSelect: false };
  }
  try {
    const historyParams: Record<string, Object> = {
      'sessionId': sessionId,
      'direction': 'tail',
      'limit': 20
    };
    const historyRaw = readResult(await client.request('agentSession.history', historyParams));
    const page = historyRaw['page'] as Record<string, Object> | undefined;
    const fence = page && typeof page['fence'] === 'number' ? page['fence'] as number : -1;
    if (fence < 0 || !page) {
      return { strip: null, multiSelect: false };
    }

    const currentItems = await readCurrentRequestsItems(client, sessionId, page);
    if (currentItems && currentItems.length > 0) {
      const resolved: ResolvedChatAsk | null = resolveChatAsk(currentItems, fence);
      if (resolved?.kind === 'approval' && resolved.approval) {
        return {
          strip: buildStripFromApproval(hostId, sessionId, fence, resolved.approval),
          multiSelect: false
        };
      }
      if (resolved?.kind === 'question' && resolved.question) {
        return buildStripFromQuestion(hostId, sessionId, fence, resolved.question);
      }
    }

    const cards = promptCards(page);
    if (cards.approvals.length > 0) {
      return {
        strip: buildStripFromApproval(hostId, sessionId, fence, cards.approvals[0]),
        multiSelect: false
      };
    }
    if (cards.questions.length > 0) {
      return buildStripFromQuestion(hostId, sessionId, fence, cards.questions[0]);
    }
  } catch {
    // Graceful fallback to default open-chat strip
  }
  return { strip: null, multiSelect: false };
}

export async function hydrateAgentFeedActionStrip(
  client: DirectTransport,
  item: FeedItemModel,
  workspaces: Workspace[]
): Promise<HydratedPromptResult> {
  const sessionId = await resolveAgentSessionId(client, item, workspaces);
  if (!sessionId) {
    return { strip: null, multiSelect: false };
  }
  return await hydrateSessionPromptStrip(client, item.hostId, sessionId);
}

function buildBotItemStrip(
  hostId: string,
  botId: string,
  botItem: BotItemEntry,
  openAsk: BotItemOpenAsk | null
): HydratedPromptResult {
  const strip = createEmptyStrip('bot-item-options', hostId);
  strip.botId = botId;
  strip.botItemUid = botItem.uid;
  strip.askEventId = openAsk?.askId ?? botItem.question?.eventId ?? '';
  strip.othersLastEventId = botItem.othersLastEventId ?? '';
  strip.decisionIndex = openAsk?.openIndices[0] ?? 0;
  strip.supportsOtherInput = true;
  strip.supportsOpenChat = true;

  const decisions: BotItemDecision[] = openAsk?.decisions ?? botItem.question?.decisions ?? [];
  const firstDecision = decisions.length > 0 ? decisions[0] : undefined;
  strip.promptText = firstDecision?.question || openAsk?.body || botItem.question?.text || botItem.title;
  strip.contextText = resolveFeedStripContextText(strip.promptText, [
    openAsk?.body,
    botItem.question?.text,
    botItem.description
  ]);
  const multiSelect = firstDecision?.multi === true;

  if (firstDecision && firstDecision.replies.length > 0) {
    strip.options = firstDecision.replies.map((reply: BotItemReply): FeedQuickActionOption => ({
      id: reply.label,
      label: reply.label,
      detail: reply.detail,
      tone: reply.recommended ? 'recommended' : 'neutral',
      recommended: reply.recommended,
      selected: false
    }));
  } else {
    strip.options = [
      {
        id: FEED_BOT_DONE_OPTION_ID,
        label: t('application.feedAction.approveDone'),
        detail: '',
        tone: 'primary',
        recommended: true,
        selected: false
      },
      {
        id: FEED_BOT_SNOOZE_OPTION_ID,
        label: t('application.feedAction.snooze1h'),
        detail: '',
        tone: 'neutral',
        recommended: false,
        selected: false
      }
    ];
  }
  return { strip: strip, multiSelect: multiSelect };
}

export async function hydrateBotFeedActionStrip(
  client: DirectTransport,
  item: FeedItemModel,
  language: string
): Promise<HydratedPromptResult> {
  void language;
  if (item.botId) {
    try {
      const items = await loadBotItems(client, item.botId);
      const waitingItems = items
        .filter((entry: BotItemEntry) => entry.needsYou || entry.status === 'needs_you')
        .sort((a: BotItemEntry, b: BotItemEntry) => b.updatedAt - a.updatedAt);
      if (waitingItems.length > 0) {
        const waitingItem = waitingItems[0];
        let openAsk: BotItemOpenAsk | null = null;
        try {
          openAsk = await readBotItemOpenAsk(client, waitingItem.uid, item.botId);
        } catch {
          openAsk = null;
        }
        return buildBotItemStrip(item.hostId, item.botId, waitingItem, openAsk);
      }
    } catch {
      // Fallback to botSession / chats prompt check if items.owner.list is unsupported
    }
  }
  if (item.botSession) {
    const direct = await hydrateSessionPromptStrip(client, item.hostId, item.botSession);
    if (direct.strip) {
      return direct;
    }
  }
  if (item.botId) {
    const chats = await loadBotChats(client, item.botId);
    const openChats = chats
      .filter((chat) => !chat.closed && chat.id && chat.id !== item.botSession)
      .sort((a, b) => b.lastActivityAt - a.lastActivityAt)
      .slice(0, 4);
    for (const chat of openChats) {
      const hydrated = await hydrateSessionPromptStrip(client, item.hostId, chat.id);
      if (hydrated.strip) {
        return hydrated;
      }
    }
  }
  return { strip: null, multiSelect: false };
}

export function toggleQuestionOptionInStrip(
  strip: FeedCardActionStrip,
  optionId: string
): FeedCardActionStrip {
  const nextOptions = strip.options.map((opt: FeedQuickActionOption): FeedQuickActionOption => ({
    id: opt.id,
    label: opt.label,
    detail: opt.detail,
    tone: opt.tone,
    recommended: opt.recommended,
    selected: opt.id === optionId ? !opt.selected : opt.selected
  }));
  return cloneStripWithOptions(strip, nextOptions, strip.busy, strip.errorText);
}

export function setStripBusy(
  strip: FeedCardActionStrip,
  busy: boolean,
  errorText: string = ''
): FeedCardActionStrip {
  return cloneStripWithOptions(strip, strip.options, busy, errorText);
}

export async function executeFeedQuickActionOnClient(
  client: DirectTransport,
  item: FeedItemModel,
  option: FeedQuickActionOption,
  customText?: string,
  language: string = 'zh',
  requestId?: string,
  hostCapabilities?: string[]
): Promise<FeedQuickExecuteResult> {
  void language;
  const strip = item.actionStrip;
  if (!strip) {
    return { ok: false, errorMessage: t('application.feedAction.actionUnavailable') };
  }

  if (strip.kind === 'running-controls') {
    if (option.id === 'mark-read') {
      return { ok: true, markReadAgent: true };
    }
    if (option.id === 'pause-bot') {
      return { ok: true, togglePauseBot: true };
    }
    return { ok: true, openSession: true };
  }

  if (strip.kind === 'bot-access-request') {
    const decision = option.id === 'grant' ? 'granted' : 'declined';
    try {
      await decideBotAccessRequest(client, strip.accessRequestId, decision);
      return { ok: true };
    } catch (error) {
      if (error instanceof RpcRefusal) {
        return {
          ok: false,
          staleItem: true,
          errorMessage: error.message || t('application.feedAction.actionUnavailable')
        };
      }
      throw error as Error;
    }
  }

  if (strip.kind === 'agent-approval') {
    if (!strip.sessionId || strip.fence < 0 || !strip.itemId) {
      return { ok: false, staleItem: true, errorMessage: t('application.feedAction.approvalExpired') };
    }
    const req = approvalRequest(
      strip.sessionId,
      strip.fence,
      strip.itemId,
      strip.revision,
      option.id,
      requestId || util.generateRandomUUID(),
      customText
    );
    try {
      const resp = readResult(await client.request('agentSession.respondToApproval', req));
      if (resp['ok'] !== true) {
        return {
          ok: false,
          staleItem: true,
          errorMessage: t('application.feedAction.approvalNotConfirmed')
        };
      }
      return { ok: true };
    } catch (error) {
      if (error instanceof RpcRefusal) {
        return {
          ok: false,
          staleItem: true,
          errorMessage: error.message || t('application.feedAction.approvalNotConfirmed')
        };
      }
      throw error as Error;
    }
  }

  if (strip.kind === 'agent-question') {
    if (!strip.sessionId || strip.fence < 0 || !strip.itemId) {
      return { ok: false, staleItem: true, errorMessage: t('application.feedAction.questionExpired') };
    }
    const trimmedCustom = (customText ?? '').trim();
    const selectedIds = strip.options
      .filter((opt: FeedQuickActionOption) => opt.selected)
      .map((opt: FeedQuickActionOption) => opt.id);
    const chosenIds = trimmedCustom
      ? []
      : (selectedIds.length > 0 ? selectedIds : (option.id ? [option.id] : []));
    const answer: QuestionAnswer = {
      questionId: strip.questionId,
      optionIds: chosenIds
    };
    if (trimmedCustom) {
      answer.other = trimmedCustom;
    }
    const req = questionRequest(
      strip.sessionId,
      strip.fence,
      strip.itemId,
      strip.revision,
      [answer],
      requestId || util.generateRandomUUID()
    );
    try {
      const resp = readResult(await client.request('agentSession.respondToQuestion', req));
      if (resp['ok'] !== true) {
        return {
          ok: false,
          staleItem: true,
          errorMessage: t('application.feedAction.answerNotConfirmed')
        };
      }
      return { ok: true };
    } catch (error) {
      if (error instanceof RpcRefusal) {
        return {
          ok: false,
          staleItem: true,
          errorMessage: error.message || t('application.feedAction.answerNotConfirmed')
        };
      }
      throw error as Error;
    }
  }

  if (strip.kind === 'bot-item-options') {
    if (!strip.botItemUid) {
      return { ok: true, openSession: true };
    }
    if (option.id === FEED_BOT_DONE_OPTION_ID) {
      try {
        await respondToBotItem(client, strip.botItemUid, 'done', customText);
        return { ok: true };
      } catch (error) {
        if (error instanceof RpcRefusal && (error.code === 'item_changed' || error.code === 'item_closed')) {
          return { ok: false, staleItem: true, errorMessage: error.message };
        }
        throw error as Error;
      }
    }
    if (option.id === FEED_BOT_SNOOZE_OPTION_ID) {
      try {
        await respondToBotItem(client, strip.botItemUid, 'snooze', undefined, {
          othersLastEventId: strip.othersLastEventId || undefined
        });
        return { ok: true };
      } catch (error) {
        if (error instanceof RpcRefusal && (error.code === 'item_changed' || error.code === 'item_closed')) {
          return { ok: false, staleItem: true, errorMessage: error.message };
        }
        throw error as Error;
      }
    }

    // Freshness check via bots.items.owner.show before submitting reply comment
    let questionId = strip.askEventId;
    try {
      const detail = await readBotItemDetail(client, strip.botItemUid);
      if (detail) {
        if (isClosedBotItemStatus(detail.item.status)) {
          return {
            ok: false,
            staleItem: true,
            errorMessage: t('application.feedAction.itemClosed')
          };
        }
        if (!detail.openAsk) {
          return {
            ok: false,
            staleItem: true,
            errorMessage: t('application.feedAction.noLongerWaiting')
          };
        }
        if (strip.askEventId && detail.openAsk.askId && detail.openAsk.askId !== strip.askEventId) {
          return {
            ok: false,
            staleItem: true,
            errorMessage: t('application.feedAction.questionUpdated')
          };
        }
        questionId = detail.openAsk.askId || questionId;
      }
    } catch {
      // Allow comment attempt if show is unsupported
    }
    const replyText = (customText ?? option.label).trim();
    if (!replyText) {
      return { ok: false, errorMessage: t('application.feedAction.replyEmpty') };
    }
    try {
      await respondToBotItem(client, strip.botItemUid, 'comment', replyText, {
        questionId: questionId || undefined,
        requestId: requestId || util.generateRandomUUID(),
        hostCapabilities: hostCapabilities
      });
      return { ok: true };
    } catch (error) {
      if (error instanceof RpcRefusal && (error.code === 'item_changed' || error.code === 'item_closed')) {
        return { ok: false, staleItem: true, errorMessage: error.message };
      }
      throw error as Error;
    }
  }

  return { ok: false };
}

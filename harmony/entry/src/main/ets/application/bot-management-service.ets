import { formatShortDateTime } from '../i18n/harmony-date-format';
import { I18nParams, t } from '../i18n/harmony-i18n';
import {
  BotAccessRequestEntry,
  botAccessRequestsFromReply,
  BotChatEntry,
  botChatsFromReply,
  BotItemActivityEvent,
  BotItemDetailResult,
  botItemDetailFromShow,
  BotItemEntry,
  BotItemOpenAsk,
  botItemOpenAskFromShow,
  botItemsFromReply,
  botsListRead,
  HomeRow,
  phoneBotSchema
} from '../mobile/orca-mobile';
import { readResult, RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export { BotItemActivityEvent, BotItemDetailResult };

export interface BotItemRespondExtra {
  questionId?: string;
  requestId?: string;
  skipped?: number[];
  othersLastEventId?: string;
}

export interface CreateBotInput {
  name: string;
  agent: string;
  mascot?: string;
  avatarColor?: string;
  purpose?: string;
}

export interface BotSettingsData {
  botId: string;
  hostId: string;
  name: string;
  agent: string;
  paused: boolean;
  mascot: string;
  avatarColor: string;
  notificationsEnabled: boolean;
  notifyNeedsPermission: boolean;
  notifyTaskComplete: boolean;
  notifyCouldNotFinish: boolean;
  permissionMode: string;
  model: string;
}

export interface BotNotificationsPatchBase {
  needsPermission: boolean;
  taskComplete: boolean;
  couldNotFinish: boolean;
}

export interface BotSettingsPatch {
  name?: string;
  agent?: string;
  paused?: boolean;
  mascot?: string;
  avatarColor?: string;
  notificationsEnabled?: boolean;
  notifyNeedsPermission?: boolean;
  notifyTaskComplete?: boolean;
  notifyCouldNotFinish?: boolean;
  currentNotifications?: BotNotificationsPatchBase;
  permissionMode?: string;
  model?: string;
  clearLaunch?: boolean;
}

export type BotAutomationTriggerKind = 'scheduled' | 'event' | 'wait' | 'tidy';

export interface BotAutomationEntry {
  id: string;
  name: string;
  enabled: boolean;
  nextRunAt: number;
  nextRunLabel?: string;
  updatedAt: number;
  rrule: string;
  workspaceId: string;
  failing: boolean;
  lastRunStatus: string;
  lastRunAt: number;
  isWait: boolean;
  triggerKind?: BotAutomationTriggerKind;
  triggersSummary: string;
}

export interface BotDetailSnapshot {
  items: BotItemEntry[];
  chats: BotChatEntry[];
  settings: BotSettingsData | null;
  itemsSupported: boolean;
  chatsSupported: boolean;
}

export interface BotWorkspaceTarget {
  workspaceKey: string;
  name: string;
}

export type BotItemGroup = 'closed' | 'snoozed' | 'needs_you' | 'working' | 'waiting' | 'planned';

interface CachedBotsListReply {
  fetchedAt: number;
  result: Record<string, Object>;
}

const inFlightBotsList: WeakMap<DirectTransport, Promise<Record<string, Object>>> = new WeakMap();
const cachedBotsList: WeakMap<DirectTransport, CachedBotsListReply> = new WeakMap();
const BOTS_LIST_DEDUP_MS = 2000;
const EVENT_ONLY_DTSTART_MS = Date.UTC(9999, 0, 1);

export async function fetchBotsListDeduped(
  client: DirectTransport,
  force: boolean = false
): Promise<Record<string, Object>> {
  if (!force) {
    const existing = inFlightBotsList.get(client);
    if (existing) {
      return existing;
    }
    const cached = cachedBotsList.get(client);
    if (cached && Date.now() - cached.fetchedAt < BOTS_LIST_DEDUP_MS) {
      return cached.result;
    }
  }
  const req = (async (): Promise<Record<string, Object>> => {
    try {
      const result = readResult(await client.request('bots.list'));
      cachedBotsList.set(client, { fetchedAt: Date.now(), result });
      return result;
    } finally {
      inFlightBotsList.delete(client);
    }
  })();
  inFlightBotsList.set(client, req);
  return req;
}

export function isClosedBotItemStatus(status: string): boolean {
  const normalized = (status || '').toLowerCase();
  return normalized === 'done' ||
    normalized === 'canceled' ||
    normalized === 'cancelled' ||
    normalized === 'closed' ||
    normalized === 'dismissed';
}

export function isOpenBotItemStatus(status: string): boolean {
  return !isClosedBotItemStatus(status);
}

export function isSnoozedBotItem(item: BotItemEntry, nowMs: number = Date.now()): boolean {
  if (item.snoozedUntil !== null && item.snoozedUntil !== undefined && item.snoozedUntil > nowMs) {
    return true;
  }
  return item.status === 'snoozed';
}

export function botItemGroupOf(item: BotItemEntry, nowMs: number = Date.now()): BotItemGroup {
  if (isClosedBotItemStatus(item.status)) {
    return 'closed';
  }
  if (isSnoozedBotItem(item, nowMs)) {
    return 'snoozed';
  }
  if (item.needsYou || item.status === 'needs_you') {
    return 'needs_you';
  }
  if (item.status === 'working' || item.status === 'in_progress') {
    return 'working';
  }
  if (item.status === 'waiting') {
    return 'waiting';
  }
  return 'planned';
}

export function filterOpenBotItems(items: BotItemEntry[]): BotItemEntry[] {
  return items.filter((item: BotItemEntry) => isOpenBotItemStatus(item.status));
}

export function filterOpenBotChats(chats: BotChatEntry[]): BotChatEntry[] {
  return chats.filter((chat: BotChatEntry) => !chat.closed && !!chat.id);
}

export async function loadBotDetailSnapshot(
  client: DirectTransport,
  hostId: string,
  botId: string,
  fallbackRow?: HomeRow | null
): Promise<BotDetailSnapshot> {
  let items: BotItemEntry[] = [];
  let itemsSupported = true;
  let chats: BotChatEntry[] = [];
  let chatsSupported = true;
  let settings: BotSettingsData | null = fallbackRow
    ? {
        botId: botId,
        hostId: hostId,
        name: fallbackRow.title,
        agent: fallbackRow.botAgent ?? '',
        paused: fallbackRow.paused === true,
        mascot: fallbackRow.mascot ?? '',
        avatarColor: fallbackRow.avatarColor ?? '',
        notificationsEnabled: true,
        notifyNeedsPermission: true,
        notifyTaskComplete: true,
        notifyCouldNotFinish: true,
        permissionMode: '',
        model: ''
      }
    : null;

  const itemsParams: Record<string, Object> = { 'botId': botId };
  const chatsParams: Record<string, Object> = { 'botId': botId };

  const loadItemsTask = async (): Promise<void> => {
    try {
      const raw = readResult(await client.request('bots.items.owner.list', itemsParams));
      items = botItemsFromReply(raw);
    } catch {
      itemsSupported = false;
      items = [];
    }
  };

  const loadChatsTask = async (): Promise<void> => {
    try {
      const raw = readResult(await client.request('bots.chats', chatsParams));
      chats = botChatsFromReply(raw);
    } catch {
      chatsSupported = false;
      chats = [];
    }
  };

  const loadSettingsTask = async (): Promise<void> => {
    try {
      const raw = await fetchBotsListDeduped(client, false);
      const decoded = botsListRead.interpret({ id: 'bots-list', ok: true, result: raw });
      const botsField: Array<Record<string, object>> = decoded.accepted && decoded.value
        ? decoded.value.bots
        : (Array.isArray(raw['bots']) ? raw['bots'] as Array<Record<string, object>> : []);
      if (botsField.length === 0) {
        return;
      }
      for (const entry of botsField) {
        let bot: Record<string, Object> = entry as Record<string, Object>;
        try {
          bot = phoneBotSchema.parse(entry) as Record<string, Object>;
        } catch {
          // Keep raw entry if partial fields come from an older host
        }
        if (bot['id'] !== botId) {
          continue;
        }
        const notifications = bot['notifications'] as Record<string, Object> | undefined;
        const launch = bot['launch'] as Record<string, Object> | undefined;
        const avatarRaw = typeof bot['avatar'] === 'string' ? bot['avatar'] as string : '';
        const mascot = avatarRaw.startsWith('mascot:') ? avatarRaw.slice('mascot:'.length) : (fallbackRow?.mascot ?? '');
        const notifEnabled = notifications
          ? notifications['enabled'] !== false && notifications['muted'] !== true
          : true;
        const notifyNeedsPermission = notifications
          ? notifications['needsPermission'] !== false
          : notifEnabled;
        const notifyTaskComplete = notifications
          ? notifications['taskComplete'] !== false
          : notifEnabled;
        const notifyCouldNotFinish = notifications
          ? notifications['couldNotFinish'] !== false
          : notifEnabled;
        settings = {
          botId: botId,
          hostId: hostId,
          name: typeof bot['name'] === 'string' ? bot['name'] as string : (fallbackRow?.title ?? ''),
          agent: typeof bot['agent'] === 'string' ? bot['agent'] as string : (fallbackRow?.botAgent ?? ''),
          paused: bot['paused'] === true,
          mascot: mascot,
          avatarColor: typeof bot['avatarColor'] === 'string' ? bot['avatarColor'] as string : (fallbackRow?.avatarColor ?? ''),
          notificationsEnabled: notifEnabled,
          notifyNeedsPermission: notifyNeedsPermission,
          notifyTaskComplete: notifyTaskComplete,
          notifyCouldNotFinish: notifyCouldNotFinish,
          permissionMode: typeof bot['permissionMode'] === 'string' ? bot['permissionMode'] as string : '',
          model: typeof launch?.['model'] === 'string' ? launch['model'] as string : ''
        };
        break;
      }
    } catch {
      // Keep fallback settings if desktop cannot answer bots.list
    }
  };

  await Promise.all([loadItemsTask(), loadChatsTask(), loadSettingsTask()]);
  return {
    items: items,
    chats: chats,
    settings: settings,
    itemsSupported: itemsSupported,
    chatsSupported: chatsSupported
  };
}

export async function loadBotItems(
  client: DirectTransport,
  botId: string
): Promise<BotItemEntry[]> {
  const params: Record<string, Object> = { 'botId': botId };
  const raw = readResult(await client.request('bots.items.owner.list', params));
  return botItemsFromReply(raw);
}

export async function readBotItemOpenAsk(
  client: DirectTransport,
  itemUid: string,
  botId?: string
): Promise<BotItemOpenAsk | null> {
  const params: Record<string, Object> = { 'item': itemUid, 'newest': true };
  if (botId) {
    params['botId'] = botId;
  }
  const raw = readResult(await client.request('bots.items.owner.show', params));
  return botItemOpenAskFromShow(raw);
}

export interface BotHomeChatOpenResult {
  sessionId: string;
  unsupported: boolean;
}

export async function openBotHomeChat(
  client: DirectTransport,
  botId: string
): Promise<BotHomeChatOpenResult> {
  const params: Record<string, Object> = { 'botId': botId };
  try {
    const opened = readResult(await client.request('bots.chat.open', params));
    const sid = opened['sessionId'];
    return {
      sessionId: typeof sid === 'string' ? sid : '',
      unsupported: false
    };
  } catch (error) {
    const err = error instanceof RpcRefusal ? error : null;
    const code = err?.code ?? '';
    const msg = (error as Error)?.message ?? '';
    const unsupported = code === 'method_not_found' ||
      code === 'method_not_supported' ||
      msg.includes('method_not_found') ||
      msg.includes('method_not_supported');
    return {
      sessionId: '',
      unsupported
    };
  }
}

export async function loadBotChats(
  client: DirectTransport,
  botId: string
): Promise<BotChatEntry[]> {
  try {
    const params: Record<string, Object> = { 'botId': botId };
    const raw = readResult(await client.request('bots.chats', params));
    return botChatsFromReply(raw);
  } catch {
    return [];
  }
}

export async function resetBotHomeChat(
  client: DirectTransport,
  botId: string
): Promise<string> {
  const params: Record<string, Object> = { 'botId': botId };
  const resetRes = readResult(await client.request('bots.chat.reset', params));
  const sid = resetRes['sessionId'] ?? resetRes['chatId'];
  return typeof sid === 'string' ? sid : '';
}

export async function startBotSession(
  client: DirectTransport,
  botId: string,
  agent?: string
): Promise<string> {
  const params: Record<string, Object> = { 'botId': botId };
  if (agent && agent.trim().length > 0) {
    params['agent'] = agent.trim();
  }
  const started = readResult(await client.request('bots.session.start', params));
  const sid = started['sessionId'] ?? started['chatId'];
  return typeof sid === 'string' ? sid : '';
}

export async function startBotHomeChat(
  client: DirectTransport,
  botId: string
): Promise<string> {
  try {
    const resetId = await resetBotHomeChat(client, botId);
    if (resetId) {
      return resetId;
    }
  } catch {
    // Fall back to bots.session.start if an older host does not support bots.chat.reset
  }
  try {
    return await startBotSession(client, botId);
  } catch {
    return '';
  }
}

function formatAutomationTriggers(rec: Record<string, Object>): string {
  const on = rec['on'];
  if (Array.isArray(on) && on.length > 0) {
    const parts: string[] = [];
    for (const trig of on as Object[]) {
      if (trig && typeof trig === 'object') {
        const tRec = trig as Record<string, Object>;
        const source = typeof tRec['source'] === 'string' ? tRec['source'] as string : '';
        const evt = typeof tRec['event'] === 'string' ? tRec['event'] as string : '';
        if (source) {
          parts.push(evt ? `${source}: ${evt}` : source);
        }
      }
    }
    if (parts.length > 0) {
      return parts.join(', ');
    }
  }
  const rrule = typeof rec['rrule'] === 'string' ? rec['rrule'] as string : '';
  return rrule;
}

function formatCompactNextRun(ts: number, nowMs: number): string {
  if (!Number.isFinite(ts) || ts <= 0) {
    return '';
  }
  const ms = ts > 1e12 ? ts : ts * 1000;
  return formatShortDateTime(ms, nowMs);
}

function resolveAutomationTriggerKind(
  rrule: string,
  dtstart: number,
  nextRunAt: number,
  isWait: boolean
): BotAutomationTriggerKind {
  if (isWait) {
    return 'wait';
  }
  if ((dtstart > 0 && dtstart >= EVENT_ONLY_DTSTART_MS) || (nextRunAt > 0 && nextRunAt >= EVENT_ONLY_DTSTART_MS)) {
    return 'event';
  }
  const clean = rrule.trim();
  const lower = clean.toLowerCase();
  if (clean.length > 0 && lower !== 'event-only' && lower !== 'event_only' && lower !== 'none' && !lower.startsWith('event')) {
    return 'scheduled';
  }
  return 'event';
}

function mapBotAutomationEntry(
  rawAuto: Record<string, Object>,
  failing: boolean,
  lastRunStatus: string,
  lastRunAt: number,
  isWait: boolean,
  nowMs: number
): BotAutomationEntry | null {
  const id = typeof rawAuto['id'] === 'string' ? rawAuto['id'] as string : '';
  if (!id) {
    return null;
  }
  const rrule = typeof rawAuto['rrule'] === 'string' ? rawAuto['rrule'] as string : '';
  const dtstart = typeof rawAuto['dtstart'] === 'number' ? rawAuto['dtstart'] as number : 0;
  const nextRunAt = typeof rawAuto['upcomingAt'] === 'number' && (rawAuto['upcomingAt'] as number) > 0
    ? (rawAuto['upcomingAt'] as number)
    : (typeof rawAuto['nextRunAt'] === 'number' ? rawAuto['nextRunAt'] as number : 0);
  const triggerKind = resolveAutomationTriggerKind(rrule, dtstart, nextRunAt, isWait);
  return {
    id: id,
    name: typeof rawAuto['name'] === 'string' ? rawAuto['name'] as string : id,
    enabled: rawAuto['enabled'] !== false,
    nextRunAt: nextRunAt,
    nextRunLabel: triggerKind === 'scheduled' && nextRunAt > 0 ? formatCompactNextRun(nextRunAt, nowMs) : '',
    updatedAt: typeof rawAuto['updatedAt'] === 'number' ? rawAuto['updatedAt'] as number : 0,
    rrule: rrule,
    workspaceId: typeof rawAuto['workspaceId'] === 'string' ? rawAuto['workspaceId'] as string : '',
    failing: failing,
    lastRunStatus: lastRunStatus,
    lastRunAt: lastRunAt,
    isWait: isWait,
    triggerKind: triggerKind,
    triggersSummary: formatAutomationTriggers(rawAuto)
  };
}

export async function loadBotAutomationsList(
  client: DirectTransport,
  botId: string,
  botWorkspaceId?: string
): Promise<BotAutomationEntry[]> {
  const nowMs = Date.now();
  const result: BotAutomationEntry[] = [];
  const seenIds: string[] = [];
  const appendActivityRows = (rows: Object | undefined, isWait: boolean): void => {
    if (!Array.isArray(rows)) {
      return;
    }
    for (const item of rows as Object[]) {
      if (!item || typeof item !== 'object') {
        continue;
      }
      const row = item as Record<string, Object>;
      const auto = row['automation'] as Record<string, Object> | undefined;
      if (!auto || typeof auto !== 'object') {
        continue;
      }
      const lastRun = row['lastRun'] as Record<string, Object> | undefined;
      const status = lastRun && typeof lastRun['status'] === 'string' ? lastRun['status'] as string : '';
      const at = lastRun && typeof lastRun['at'] === 'number' ? lastRun['at'] as number : 0;
      const mapped = mapBotAutomationEntry(auto, row['failing'] === true, status, at, isWait, nowMs);
      if (mapped && !seenIds.includes(mapped.id)) {
        seenIds.push(mapped.id);
        result.push(mapped);
      }
    }
  };

  try {
    const params: Record<string, Object> = { 'botId': botId };
    const raw = readResult(await client.request('bots.activity', params));
    const activity = raw['activity'] as Record<string, Object> | undefined;
    if (activity && typeof activity === 'object') {
      appendActivityRows(activity['automations'], false);
      appendActivityRows(activity['waits'], true);
      const tidyRaw = activity['tidyUp'] as Record<string, Object> | undefined;
      if (tidyRaw && typeof tidyRaw === 'object') {
        const cadence = typeof tidyRaw['cadence'] === 'string' ? (tidyRaw['cadence'] as string) : '';
        const cadenceText = cadence === 'weekly'
          ? t('application.bots.cadenceWeekly')
          : (cadence === 'daily' || cadence === 'nightly' ? t('application.bots.cadenceNightly') : cadence);
        result.push({
          id: '__tidy_up__',
          name: t('application.bots.tidyMemory'),
          enabled: tidyRaw['enabled'] !== false && cadence !== 'off',
          nextRunAt: 0,
          nextRunLabel: '',
          updatedAt: 0,
          rrule: '',
          workspaceId: botWorkspaceId ?? '',
          failing: false,
          lastRunStatus: '',
          lastRunAt: 0,
          isWait: false,
          triggerKind: 'tidy',
          triggersSummary: cadenceText
        });
      }
      return result;
    }
  } catch {
    // Fallback to automation.list for older hosts
  }

  try {
    const raw = readResult(await client.request('automation.list'));
    const list = raw['automations'];
    if (Array.isArray(list)) {
      for (const item of list as Object[]) {
        if (!item || typeof item !== 'object') {
          continue;
        }
        const rec = item as Record<string, Object>;
        const botField = rec['bot'] as Record<string, Object> | undefined;
        const ownerBotId = botField && typeof botField['botId'] === 'string' ? botField['botId'] as string : '';
        const wsId = typeof rec['workspaceId'] === 'string' ? rec['workspaceId'] as string : '';
        const matches = ownerBotId === botId || (!!botWorkspaceId && wsId === botWorkspaceId);
        if (!matches) {
          continue;
        }
        const once = rec['once'];
        const mapped = mapBotAutomationEntry(rec, false, '', 0, once !== undefined && once !== null, nowMs);
        if (mapped && !seenIds.includes(mapped.id)) {
          seenIds.push(mapped.id);
          result.push(mapped);
        }
      }
    }
  } catch {
    // Graceful empty fallback if host does not support automations
  }
  return result;
}

export async function setBotAutomationEnabled(
  client: DirectTransport,
  automationId: string,
  enabled: boolean
): Promise<boolean> {
  const updates: Record<string, Object> = { 'enabled': enabled };
  const params: Record<string, Object> = { 'id': automationId, 'updates': updates };
  readResult(await client.request('automation.update', params));
  return true;
}

export async function triggerBotAutomationNow(
  client: DirectTransport,
  automationId: string
): Promise<boolean> {
  const params: Record<string, Object> = { 'id': automationId };
  readResult(await client.request('automation.runNow', params));
  return true;
}

export async function loadBotAccessRequests(
  client: DirectTransport
): Promise<BotAccessRequestEntry[]> {
  try {
    const raw = readResult(await client.request('bots.access.list'));
    return botAccessRequestsFromReply(raw);
  } catch {
    return [];
  }
}

export async function decideBotAccessRequest(
  client: DirectTransport,
  requestId: string,
  decision: 'granted' | 'declined'
): Promise<void> {
  const params: Record<string, Object> = {
    'requestId': requestId,
    'decision': decision
  };
  readResult(await client.request('bots.access.decide', params));
}

export async function readBotItemDetail(
  client: DirectTransport,
  itemUid: string
): Promise<BotItemDetailResult | null> {
  if (!itemUid) {
    return null;
  }
  try {
    const params: Record<string, Object> = { 'item': itemUid, 'newest': true };
    const raw = readResult(await client.request('bots.items.owner.show', params));
    return botItemDetailFromShow(raw);
  } catch {
    return null;
  }
}

export async function respondToBotItem(
  client: DirectTransport,
  itemId: string,
  action: string,
  reply?: string,
  extra?: BotItemRespondExtra
): Promise<void> {
  const trimmed = (reply ?? '').trim();
  if (action === 'reply' || action === 'comment') {
    const params: Record<string, Object> = {
      'item': itemId,
      'text': trimmed
    };
    if (extra?.questionId) {
      params['questionId'] = extra.questionId;
    }
    if (extra?.requestId) {
      params['requestId'] = extra.requestId;
    }
    if (extra?.skipped && extra.skipped.length > 0) {
      params['skipped'] = extra.skipped;
    }
    readResult(await client.request('bots.items.owner.comment', params));
    return;
  }
  if (action === 'snooze' || action === 'unsnooze') {
    const itemRef: Record<string, Object> = { 'item': itemId };
    if (extra?.othersLastEventId) {
      itemRef['othersLastEventId'] = extra.othersLastEventId;
    }
    const params: Record<string, Object | null> = {
      'items': [itemRef],
      'until': action === 'unsnooze' ? null : (Date.now() + 60 * 60 * 1000)
    };
    readResult(await client.request('bots.items.owner.snooze', params as Object));
    return;
  }
  const statusMap: Record<string, string> = {
    'done': 'done',
    'approve': 'done',
    'cancel': 'canceled',
    'canceled': 'canceled',
    'reject': 'canceled',
    'working': 'working',
    'waiting': 'waiting',
    'planned': 'planned'
  };
  const nextStatus = statusMap[action] ?? action;
  const params: Record<string, Object> = {
    'items': [itemId],
    'status': nextStatus
  };
  if (trimmed) {
    params[nextStatus === 'canceled' ? 'reason' : 'note'] = trimmed;
  }
  readResult(await client.request('bots.items.owner.status', params));
}

export async function createHostBot(
  client: DirectTransport,
  input: CreateBotInput
): Promise<string> {
  const params: Record<string, Object> = {
    'name': input.name.trim(),
    'agent': input.agent.trim() || 'claude'
  };
  if (input.mascot) {
    params['avatar'] = input.mascot.startsWith('mascot:') ? input.mascot : 'mascot:' + input.mascot;
  }
  if (input.avatarColor) {
    const normalizedColor = input.avatarColor.trim().toLowerCase();
    if (/^#[0-9a-f]{6}$/.test(normalizedColor)) {
      params['avatarColor'] = normalizedColor;
    }
  }
  const trimmedPurpose = input.purpose ? input.purpose.trim() : '';
  if (trimmedPurpose) {
    const seed: Record<string, Object> = { 'purpose': trimmedPurpose };
    params['seed'] = seed;
  }
  const result = readResult(await client.request('bots.create', params));
  const bot = result['bot'] as Record<string, Object> | undefined;
  return typeof bot?.['id'] === 'string' ? bot['id'] as string : '';
}

export async function updateHostBot(
  client: DirectTransport,
  botId: string,
  patch: BotSettingsPatch
): Promise<void> {
  const updates: Record<string, Object | null> = {};
  if (patch.name !== undefined) {
    updates['name'] = patch.name.trim();
  }
  if (patch.agent !== undefined) {
    updates['agent'] = patch.agent;
  }
  if (patch.paused !== undefined) {
    updates['paused'] = patch.paused;
  }
  if (patch.mascot !== undefined) {
    updates['avatar'] = patch.mascot.startsWith('mascot:') ? patch.mascot : 'mascot:' + patch.mascot;
  }
  if (patch.avatarColor !== undefined) {
    const normalizedColor = patch.avatarColor.trim().toLowerCase();
    if (/^#[0-9a-f]{6}$/.test(normalizedColor)) {
      updates['avatarColor'] = normalizedColor;
    }
  }
  if (patch.permissionMode !== undefined) {
    updates['permissionMode'] = patch.permissionMode;
  }
  if (patch.notificationsEnabled !== undefined ||
    patch.notifyNeedsPermission !== undefined ||
    patch.notifyTaskComplete !== undefined ||
    patch.notifyCouldNotFinish !== undefined) {
    const base = patch.currentNotifications;
    const defaultVal = patch.notificationsEnabled !== undefined ? patch.notificationsEnabled : true;
    const notif: Record<string, Object> = {
      'needsPermission': patch.notifyNeedsPermission !== undefined
        ? patch.notifyNeedsPermission
        : (base ? base.needsPermission : defaultVal),
      'taskComplete': patch.notifyTaskComplete !== undefined
        ? patch.notifyTaskComplete
        : (base ? base.taskComplete : defaultVal),
      'couldNotFinish': patch.notifyCouldNotFinish !== undefined
        ? patch.notifyCouldNotFinish
        : (base ? base.couldNotFinish : defaultVal)
    };
    updates['notifications'] = notif;
  }
  if (patch.clearLaunch) {
    updates['launch'] = null;
  } else if (patch.model !== undefined) {
    const trimmedModel = patch.model.trim();
    if (trimmedModel.length > 0) {
      const launch: Record<string, Object> = { 'model': trimmedModel };
      updates['launch'] = launch;
    }
  }
  const params: Record<string, Object> = {
    'botId': botId,
    'updates': updates
  };
  readResult(await client.request('bots.update', params));
}

export async function loadBotWorkspaceTarget(
  client: DirectTransport,
  botId: string
): Promise<BotWorkspaceTarget | null> {
  const raw = await fetchBotsListDeduped(client, false);
  const decoded = botsListRead.interpret({ id: 'bots-list', ok: true, result: raw });
  const botsField: Array<Record<string, object>> = decoded.accepted && decoded.value
    ? decoded.value.bots
    : (Array.isArray(raw['bots']) ? raw['bots'] as Array<Record<string, object>> : []);
  if (botsField.length === 0) {
    return null;
  }
  for (const entry of botsField) {
    if (!entry || typeof entry !== 'object') {
      continue;
    }
    const bot = entry as Record<string, Object>;
    if (bot['id'] !== botId) {
      continue;
    }
    const folderId = typeof bot['folderWorkspaceId'] === 'string'
      ? bot['folderWorkspaceId'] as string
      : '';
    if (!folderId) {
      return null;
    }
    return {
      workspaceKey: folderId.startsWith('folder:') ? folderId : 'folder:' + folderId,
      name: typeof bot['name'] === 'string' ? bot['name'] as string : ''
    };
  }
  return null;
}

export async function deleteHostBot(
  client: DirectTransport,
  botId: string
): Promise<void> {
  const params: Record<string, Object> = { 'botId': botId };
  readResult(await client.request('bots.delete', params));
}

export interface BotItemActivityFoldSplit {
  earlier: BotItemActivityEvent[];
  recent: BotItemActivityEvent[];
}

export function normalizeBotSearchQuery(query: string): string {
  const trimmed = query.trim().replace(/^@/, '');
  if (!trimmed) {
    return '';
  }
  return trimmed.normalize('NFC').toLowerCase();
}

export function matchesBotSearchText(candidate: string, normalizedQuery: string): boolean {
  if (!normalizedQuery) {
    return true;
  }
  if (!candidate) {
    return false;
  }
  return candidate.normalize('NFC').toLowerCase().includes(normalizedQuery);
}

export function formatBotCountBadge(count: number): string {
  if (count > 99) {
    return '99+';
  }
  return String(Math.max(0, count));
}

export function stripSentImagePromptMarkers(raw: string): string {
  if (!raw) {
    return '';
  }
  return raw
    .replace(/\[(?:Attached )?image(?:\s+#?\d+)?[^\]]*\]/gi, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export function botItemQuestionSummary(
  item: BotItemEntry,
  hydratedAsk?: BotItemOpenAsk | null
): string {
  const decisions = hydratedAsk && hydratedAsk.decisions.length > 0
    ? hydratedAsk.decisions
    : (item.question ? item.question.decisions : []);
  if (decisions.length > 1) {
    const firstLine = stripSentImagePromptMarkers(decisions[0].question);
    if (firstLine) {
      const p: I18nParams = { 'question': firstLine, 'count': decisions.length };
      return t('bots.harmony.itemsSheet.questionWithCount', p);
    }
    const countParams: I18nParams = { 'count': decisions.length };
    return t('bots.harmony.itemsSheet.questionsCount', countParams);
  }
  if (decisions.length === 1) {
    const line = stripSentImagePromptMarkers(decisions[0].question);
    if (line) {
      return line;
    }
  }
  const gist = item.question?.gist ? stripSentImagePromptMarkers(item.question.gist) : '';
  if (gist) {
    return gist;
  }
  const prose = item.question?.text ? stripSentImagePromptMarkers(item.question.text) : '';
  if (prose) {
    return prose;
  }
  const body = hydratedAsk?.body ? stripSentImagePromptMarkers(hydratedAsk.body) : '';
  return body;
}

export function isResolvedBotItemAskEvent(ev: BotItemActivityEvent, liveAskId: string): boolean {
  if (!ev.id || (liveAskId && ev.id === liveAskId)) {
    return false;
  }
  const kind = (ev.kind || '').toLowerCase();
  const summary = (ev.summary || '').toLowerCase();
  return kind === 'ask' ||
    kind === 'question' ||
    kind === 'ask_answered' ||
    kind === 'ask_skipped' ||
    kind === 'ask_replaced' ||
    summary.includes('asked') ||
    summary.includes('question') ||
    summary.includes('answered') ||
    summary.includes('提问') ||
    summary.includes('已回答');
}

export function splitBotItemActivityBeforeLiveAsk(
  events: BotItemActivityEvent[],
  liveAskId: string,
  hasOpenAsk: boolean
): BotItemActivityFoldSplit {
  if (!hasOpenAsk || events.length <= 2) {
    return { earlier: [], recent: events.slice() };
  }
  let liveIndex = -1;
  if (liveAskId) {
    liveIndex = events.findIndex((ev: BotItemActivityEvent) => ev.id === liveAskId);
  }
  if (liveIndex < 0) {
    for (let i = events.length - 1; i >= 0; i--) {
      const kind = (events[i].kind || '').toLowerCase();
      if (kind === 'ask' || kind === 'question' || kind === 'comment') {
        liveIndex = i;
        break;
      }
    }
  }
  if (liveIndex <= 0) {
    return { earlier: [], recent: events.slice() };
  }
  const liveEvent = events[liveIndex];
  const prevEvent = events[liveIndex - 1];
  const hasOwnContext = (liveEvent.text || '').trim().length > 0;
  const keepPrevContext = !hasOwnContext &&
    prevEvent !== undefined &&
    !isResolvedBotItemAskEvent(prevEvent, liveAskId);
  const cut = keepPrevContext ? liveIndex - 1 : liveIndex;
  if (cut <= 0) {
    return { earlier: [], recent: events.slice() };
  }
  return {
    earlier: events.slice(0, cut),
    recent: events.slice(cut)
  };
}

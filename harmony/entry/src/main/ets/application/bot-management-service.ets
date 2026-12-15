import { util } from '@kit.ArkTS';
import { fetchBotsListDeduped } from './bot-list-reader';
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

export const BOTS_ITEM_COMMENT_REQUEST_ID_CAPABILITY = 'bots.item-comment-request-id.v1';
export const BOTS_ITEM_COMMENT_QUESTION_ID_CAPABILITY = 'bots.item-comment-question-id.v1';
export const BOTS_ITEM_COMMENT_SKIPPED_CAPABILITY = 'bots.item-comment-skipped.v1';
export const BOTS_ITEM_REASSIGN_CAPABILITY = 'bots.item-reassign.v1';

export type BotSnoozePreset = '1h' | 'tomorrow' | 'next-week';

export function computeBotSnoozeUntil(preset: BotSnoozePreset, nowMs: number = Date.now()): number {
  if (preset === 'tomorrow') {
    const d = new Date(nowMs);
    d.setDate(d.getDate() + 1);
    d.setHours(9, 0, 0, 0);
    return d.getTime();
  }
  if (preset === 'next-week') {
    const d = new Date(nowMs);
    const day = d.getDay();
    const daysUntilMonday = ((8 - day) % 7) || 7;
    d.setDate(d.getDate() + daysUntilMonday);
    d.setHours(9, 0, 0, 0);
    return d.getTime();
  }
  return nowMs + 60 * 60 * 1000;
}

export interface BotItemRespondExtra {
  questionId?: string;
  requestId?: string;
  skipped?: number[];
  othersLastEventId?: string;
  until?: number;
  hostCapabilities?: string[];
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
  folderWorkspaceId?: string;
  connectorsSummary?: string[];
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

const EVENT_ONLY_DTSTART_MS = Date.UTC(9999, 0, 1);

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

  const itemsParams: Record<string, Object> = { 'botId': botId, 'summary': true };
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
        const folderWorkspaceId = typeof bot['folderWorkspaceId'] === 'string'
          ? (bot['folderWorkspaceId'] as string).trim()
          : '';
        const connectorsSummary: string[] = [];
        const rawBot = entry as Record<string, Object>;
        const slackApps = rawBot['slackApps'];
        if ((Array.isArray(slackApps) && (slackApps as Object[]).length > 0) || rawBot['slack']) {
          connectorsSummary.push('Slack');
        }
        const linearWs = rawBot['linearWorkspaces'];
        if ((Array.isArray(linearWs) && (linearWs as Object[]).length > 0) || rawBot['linear']) {
          connectorsSummary.push('Linear');
        }
        const discordServers = rawBot['discordServers'];
        if (Array.isArray(discordServers) && (discordServers as Object[]).length > 0) {
          connectorsSummary.push('Discord');
        }
        const telegramBots = rawBot['telegramBots'];
        if (Array.isArray(telegramBots) && (telegramBots as Object[]).length > 0) {
          connectorsSummary.push('Telegram');
        }
        const larkApps = rawBot['larkApps'];
        if (Array.isArray(larkApps) && (larkApps as Object[]).length > 0) {
          connectorsSummary.push('Lark');
        }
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
          model: typeof launch?.['model'] === 'string' ? launch['model'] as string : '',
          folderWorkspaceId: folderWorkspaceId,
          connectorsSummary: connectorsSummary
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
  const params: Record<string, Object> = { 'botId': botId, 'summary': true };
  const raw = readResult(await client.request('bots.items.owner.list', params));
  return botItemsFromReply(raw);
}

export async function markBotItemsOpened(
  client: DirectTransport,
  botId: string,
  seenEventId?: string
): Promise<void> {
  if (!botId || !client.isAuthenticated()) {
    return;
  }
  try {
    const params: Record<string, Object> = { 'botId': botId };
    if (seenEventId && seenEventId.trim().length > 0) {
      params['seenEventId'] = seenEventId.trim();
    }
    await client.request('bots.items.owner.opened', params);
  } catch {
    // Older hosts may not expose bots.items.owner.opened
  }
}

export async function markBotChatsSeen(
  client: DirectTransport,
  sessionIds: string[]
): Promise<void> {
  if (!client.isAuthenticated()) {
    return;
  }
  const clean: string[] = [];
  for (let i = 0; i < sessionIds.length && clean.length < 100; i++) {
    const id = sessionIds[i].trim();
    if (id.length > 0 && !clean.includes(id)) {
      clean.push(id);
    }
  }
  if (clean.length === 0) {
    return;
  }
  try {
    const params: Record<string, Object> = { 'sessionIds': clean };
    await client.request('bots.chats.seen', params);
  } catch {
    // Older hosts may not expose bots.chats.seen
  }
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

async function resolveOthersLastEventIdForSnooze(
  client: DirectTransport,
  itemId: string,
  provided?: string
): Promise<string> {
  const trimmed = (provided ?? '').trim();
  if (trimmed.length > 0) {
    return trimmed;
  }
  try {
    const params: Record<string, Object> = { 'item': itemId, 'newest': true };
    const raw = readResult(await client.request('bots.items.owner.show', params));
    const itemObj = raw['item'] as Record<string, Object> | undefined;
    if (itemObj && typeof itemObj['othersLastEventId'] === 'string') {
      const fromItem = (itemObj['othersLastEventId'] as string).trim();
      if (fromItem.length > 0) {
        return fromItem;
      }
    }
    const events = raw['events'];
    if (Array.isArray(events)) {
      const list = events as Object[];
      for (let i = list.length - 1; i >= 0; i--) {
        const ev = list[i] as Record<string, Object>;
        if (!ev || typeof ev !== 'object') {
          continue;
        }
        const actor = ev['actor'] as Record<string, Object> | undefined;
        const actorKind = actor && typeof actor['kind'] === 'string' ? (actor['kind'] as string) : '';
        const evId = typeof ev['id'] === 'string' ? (ev['id'] as string).trim() : '';
        if (evId.length > 0 && actorKind !== 'owner') {
          return evId;
        }
      }
      for (let i = list.length - 1; i >= 0; i--) {
        const ev = list[i] as Record<string, Object>;
        const evId = ev && typeof ev['id'] === 'string' ? (ev['id'] as string).trim() : '';
        if (evId.length > 0) {
          return evId;
        }
      }
    }
  } catch {
    // Fall through if show fails
  }
  return '';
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
    const caps = extra?.hostCapabilities;
    const canQuestionId = !caps || caps.includes(BOTS_ITEM_COMMENT_QUESTION_ID_CAPABILITY);
    const canRequestId = !caps || caps.includes(BOTS_ITEM_COMMENT_REQUEST_ID_CAPABILITY);
    const canSkipped = !caps || caps.includes(BOTS_ITEM_COMMENT_SKIPPED_CAPABILITY);
    if (extra?.questionId && canQuestionId) {
      params['questionId'] = extra.questionId;
    }
    if (extra?.requestId && canRequestId) {
      params['requestId'] = extra.requestId;
    }
    if (extra?.skipped && extra.skipped.length > 0 && canSkipped) {
      params['skipped'] = extra.skipped;
    }
    readResult(await client.request('bots.items.owner.comment', params));
    return;
  }
  if (action === 'snooze' || action === 'unsnooze') {
    const othersLastEventId = await resolveOthersLastEventIdForSnooze(
      client,
      itemId,
      extra?.othersLastEventId
    );
    const itemRef: Record<string, Object> = { 'item': itemId };
    if (othersLastEventId.length > 0) {
      itemRef['othersLastEventId'] = othersLastEventId;
    }
    const snoozeUntil = extra?.until !== undefined && extra.until > Date.now()
      ? Math.floor(extra.until)
      : computeBotSnoozeUntil('1h');
    const params: Record<string, Object | null> = {
      'items': [itemRef],
      'until': action === 'unsnooze' ? null : snoozeUntil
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
    const trimmedPerm = patch.permissionMode.trim();
    updates['permissionMode'] = trimmedPerm.length > 0 ? trimmedPerm : null;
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

// ---------------------------------------------------------------------------
// Bot Settings Sub-pages: Model Catalog, Soul & Memory, Skills, Tools/MCP, Webhooks
// ---------------------------------------------------------------------------

export interface BotModelOption {
  id: string;
  label: string;
}

export interface BotHomeFileContent {
  content: string;
  diskSignature: string;
  exists: boolean;
}

export interface BotFileWriteOutcome {
  ok: boolean;
  error: string;
}

export interface BotMemoryHistoryEntry {
  id: string;
  action: string;
  fact: string;
  beforeText: string;
  atLabel: string;
  undone: boolean;
}

export interface BotSkillSummaryItem {
  name: string;
  description: string;
  scope: string;
}

export interface BotToolSummaryItem {
  name: string;
  source: 'own' | 'inherited';
  status: string;
  detail: string;
}

export interface BotToolsSummary {
  own: BotToolSummaryItem[];
  inherited: BotToolSummaryItem[];
  hostMcpServers: boolean;
}

export interface BotWebhookSummaryItem {
  hookId: string;
  automationName: string;
  state: string;
  url: string;
  adapter: string;
  lastCallLabel: string;
}

function parseBotModelOptions(rawModels: Object | undefined): BotModelOption[] {
  const out: BotModelOption[] = [];
  if (!Array.isArray(rawModels)) {
    return out;
  }
  const seen = new Set<string>();
  const list = rawModels as Object[];
  for (let i = 0; i < list.length; i++) {
    const item = list[i] as Record<string, Object>;
    if (!item || typeof item !== 'object') {
      continue;
    }
    const id = typeof item['id'] === 'string' ? (item['id'] as string).trim() : '';
    if (!id || seen.has(id)) {
      continue;
    }
    seen.add(id);
    const label = typeof item['label'] === 'string' && (item['label'] as string).trim()
      ? (item['label'] as string).trim()
      : (typeof item['name'] === 'string' && (item['name'] as string).trim() ? (item['name'] as string).trim() : id);
    out.push({ id: id, label: label });
  }
  return out;
}

export async function loadBotModelCatalog(
  client: DirectTransport,
  agent: string,
  hostCapabilities: string[] = []
): Promise<BotModelOption[]> {
  const cleanAgent = agent.trim().toLowerCase();
  if (!cleanAgent || !client.isAuthenticated()) {
    return [];
  }
  try {
    const supportsSavedOnly = hostCapabilities.includes('agent-session.model-catalog.saved-only.v1');
    const firstParams: Record<string, Object> = { 'agent': cleanAgent };
    if (supportsSavedOnly) {
      firstParams['savedOnly'] = true;
    }
    let raw = readResult(await client.request('agentSession.modelCatalog', firstParams, undefined, 25000));
    let models = parseBotModelOptions(raw['models']);
    if (supportsSavedOnly && models.length <= 1) {
      const fullParams: Record<string, Object> = { 'agent': cleanAgent };
      raw = readResult(await client.request('agentSession.modelCatalog', fullParams, undefined, 25000));
      models = parseBotModelOptions(raw['models']);
    }
    for (let wait = 0; wait < 2 && raw['listingInProgress'] === true; wait++) {
      const waitParams: Record<string, Object> = { 'agent': cleanAgent, 'waitForListing': true };
      raw = readResult(await client.request('agentSession.modelCatalog', waitParams, undefined, 25000));
      models = parseBotModelOptions(raw['models']);
    }
    return models;
  } catch {
    return [];
  }
}

function normalizeBotHomeWorktree(folderWorkspaceId: string): string {
  const clean = folderWorkspaceId.trim();
  if (!clean) {
    return '';
  }
  if (clean.startsWith('id:')) {
    return clean;
  }
  if (clean.startsWith('folder:')) {
    return 'id:' + clean;
  }
  return 'id:folder:' + clean;
}

export async function readBotHomeFile(
  client: DirectTransport,
  folderWorkspaceId: string,
  relativePath: string
): Promise<BotHomeFileContent> {
  const worktree = normalizeBotHomeWorktree(folderWorkspaceId);
  if (!worktree || !relativePath || !client.isAuthenticated()) {
    return { content: '', diskSignature: '', exists: false };
  }
  try {
    const params: Record<string, Object> = {
      'worktree': worktree,
      'relativePath': relativePath
    };
    const res = readResult(await client.request('files.read', params));
    const content = typeof res['content'] === 'string' ? (res['content'] as string) : '';
    const sig = typeof res['diskSignature'] === 'string'
      ? (res['diskSignature'] as string)
      : (typeof res['signature'] === 'string' ? (res['signature'] as string) : '');
    return { content: content, diskSignature: sig, exists: true };
  } catch (err) {
    const msg = ((err as Error)?.message ?? '').toLowerCase();
    if (msg.includes('enoent') || msg.includes('not found') || msg.includes('no such file')) {
      return { content: '', diskSignature: '', exists: false };
    }
    throw err as Error;
  }
}

export async function writeBotHomeFile(
  client: DirectTransport,
  folderWorkspaceId: string,
  relativePath: string,
  content: string,
  expectedSignature?: string
): Promise<BotFileWriteOutcome> {
  const worktree = normalizeBotHomeWorktree(folderWorkspaceId);
  if (!worktree || !relativePath || !client.isAuthenticated()) {
    return { ok: false, error: 'Host not connected' };
  }
  try {
    if (expectedSignature && expectedSignature.trim().length > 0) {
      const precondition: Record<string, Object> = {
        'expectedSignature': expectedSignature.trim()
      };
      const params: Record<string, Object> = {
        'worktree': worktree,
        'relativePath': relativePath,
        'content': content,
        'diskPrecondition': precondition
      };
      readResult(await client.request('files.writeIfUnchanged', params));
      return { ok: true, error: '' };
    }
    const writeParams: Record<string, Object> = {
      'worktree': worktree,
      'relativePath': relativePath,
      'content': content
    };
    readResult(await client.request('files.write', writeParams));
    return { ok: true, error: '' };
  } catch (err) {
    return { ok: false, error: (err as Error)?.message || 'Failed to save file' };
  }
}

export async function editBotMemoryFact(
  client: DirectTransport,
  botId: string,
  text: string,
  existingFact?: string
): Promise<boolean> {
  const trimmed = text.trim();
  if (!botId || !trimmed || !client.isAuthenticated()) {
    return false;
  }
  const params: Record<string, Object> = {
    'botId': botId,
    'text': trimmed
  };
  if (existingFact && existingFact.trim().length > 0) {
    params['fact'] = existingFact.trim();
  }
  readResult(await client.request('bots.memory.edit', params));
  return true;
}

export async function forgetBotMemoryFact(
  client: DirectTransport,
  botId: string,
  fact: string
): Promise<boolean> {
  const trimmed = fact.trim();
  if (!botId || !trimmed || !client.isAuthenticated()) {
    return false;
  }
  const params: Record<string, Object> = {
    'botId': botId,
    'fact': trimmed
  };
  readResult(await client.request('bots.memory.forget', params));
  return true;
}

export async function loadBotMemoryHistory(
  client: DirectTransport,
  botId: string
): Promise<BotMemoryHistoryEntry[]> {
  if (!botId || !client.isAuthenticated()) {
    return [];
  }
  try {
    const params: Record<string, Object> = { 'botId': botId };
    const res = readResult(await client.request('bots.memory.history', params));
    const rows = res['rows'];
    if (!Array.isArray(rows)) {
      return [];
    }
    const out: BotMemoryHistoryEntry[] = [];
    const list = rows as Object[];
    for (let i = 0; i < list.length; i++) {
      const rec = list[i] as Record<string, Object>;
      if (!rec || typeof rec !== 'object') {
        continue;
      }
      const id = typeof rec['id'] === 'string' ? (rec['id'] as string) : '';
      if (!id) {
        continue;
      }
      const action = typeof rec['kind'] === 'string'
        ? (rec['kind'] as string)
        : (typeof rec['action'] === 'string' ? (rec['action'] as string) : 'edit');
      const fact = typeof rec['after'] === 'string' && (rec['after'] as string).trim()
        ? (rec['after'] as string).trim()
        : (typeof rec['fact'] === 'string' && (rec['fact'] as string).trim()
          ? (rec['fact'] as string).trim()
          : (typeof rec['text'] === 'string' ? (rec['text'] as string).trim() : ''));
      const beforeText = typeof rec['before'] === 'string' ? (rec['before'] as string).trim() : '';
      const atNum = typeof rec['at'] === 'number'
        ? (rec['at'] as number)
        : (typeof rec['createdAt'] === 'number' ? (rec['createdAt'] as number) : 0);
      out.push({
        id: id,
        action: action,
        fact: fact || beforeText,
        beforeText: beforeText,
        atLabel: atNum > 0 ? formatShortDateTime(atNum) : '',
        undone: rec['undone'] === true
      });
    }
    return out;
  } catch {
    return [];
  }
}

export async function undoBotMemoryChange(
  client: DirectTransport,
  botId: string,
  changeId: string
): Promise<boolean> {
  if (!botId || !changeId || !client.isAuthenticated()) {
    return false;
  }
  const params: Record<string, Object> = {
    'botId': botId,
    'id': changeId
  };
  const res = readResult(await client.request('bots.memory.undo', params));
  return res['undone'] !== false;
}

export async function loadBotSkillsSummary(
  client: DirectTransport,
  botId: string
): Promise<BotSkillSummaryItem[]> {
  if (!botId || !client.isAuthenticated()) {
    return [];
  }
  try {
    const params: Record<string, Object> = {
      'repoIds': [],
      'botId': botId
    };
    const res = readResult(await client.request('bots.skillProjects.scan', params));
    const out: BotSkillSummaryItem[] = [];
    const seen = new Set<string>();
    const collectSkills = (rawSkills: Object | undefined, scopeLabel: string): void => {
      if (!Array.isArray(rawSkills)) {
        return;
      }
      const list = rawSkills as Object[];
      for (let i = 0; i < list.length; i++) {
        const entry = list[i];
        if (typeof entry === 'string' && entry.trim()) {
          const name = entry.trim();
          if (!seen.has(`${scopeLabel}:${name}`)) {
            seen.add(`${scopeLabel}:${name}`);
            out.push({ name: name, description: '', scope: scopeLabel });
          }
        } else if (entry && typeof entry === 'object') {
          const rec = entry as Record<string, Object>;
          const name = typeof rec['name'] === 'string'
            ? (rec['name'] as string).trim()
            : (typeof rec['id'] === 'string' ? (rec['id'] as string).trim() : '');
          if (!name || seen.has(`${scopeLabel}:${name}`)) {
            continue;
          }
          seen.add(`${scopeLabel}:${name}`);
          const desc = typeof rec['description'] === 'string' ? (rec['description'] as string).trim() : '';
          out.push({ name: name, description: desc, scope: scopeLabel });
        }
      }
    };
    const own = res['own'] as Record<string, Object> | undefined;
    if (own && typeof own === 'object') {
      collectSkills(own['skills'], 'Bot');
    }
    const projects = res['projects'];
    if (Array.isArray(projects)) {
      const pList = projects as Object[];
      for (let i = 0; i < pList.length; i++) {
        const proj = pList[i] as Record<string, Object>;
        if (!proj || typeof proj !== 'object') {
          continue;
        }
        const pName = typeof proj['name'] === 'string' && (proj['name'] as string).trim()
          ? (proj['name'] as string).trim()
          : 'Project';
        collectSkills(proj['skills'], pName);
      }
    }
    return out;
  } catch {
    return [];
  }
}

export async function loadBotToolsSummary(
  client: DirectTransport,
  botId: string
): Promise<BotToolsSummary | null> {
  if (!botId || !client.isAuthenticated()) {
    return null;
  }
  try {
    const params: Record<string, Object> = { 'botId': botId };
    const res = readResult(await client.request('bots.tools.list', params));
    const parseTools = (raw: Object | undefined, source: 'own' | 'inherited'): BotToolSummaryItem[] => {
      const items: BotToolSummaryItem[] = [];
      if (!Array.isArray(raw)) {
        return items;
      }
      const arr = raw as Object[];
      for (let i = 0; i < arr.length; i++) {
        const rec = arr[i] as Record<string, Object>;
        if (!rec || typeof rec !== 'object') {
          continue;
        }
        const name = typeof rec['name'] === 'string' ? (rec['name'] as string).trim() : '';
        if (!name) {
          continue;
        }
        const status = typeof rec['status'] === 'string'
          ? (rec['status'] as string).trim()
          : (typeof rec['transport'] === 'string' ? (rec['transport'] as string).trim() : '');
        const detail = typeof rec['url'] === 'string'
          ? (rec['url'] as string).trim()
          : (typeof rec['command'] === 'string' ? (rec['command'] as string).trim() : '');
        items.push({ name: name, source: source, status: status, detail: detail });
      }
      return items;
    };
    return {
      own: parseTools(res['own'], 'own'),
      inherited: parseTools(res['inherited'], 'inherited'),
      hostMcpServers: res['hostMcpServers'] === true
    };
  } catch {
    return null;
  }
}

export async function setBotHostMcpServers(
  client: DirectTransport,
  botId: string,
  enabled: boolean
): Promise<boolean> {
  if (!botId || !client.isAuthenticated()) {
    return false;
  }
  const params: Record<string, Object> = {
    'botId': botId,
    'enabled': enabled
  };
  readResult(await client.request('bots.tools.setHostMcpServers', params));
  return true;
}

export async function loadBotWebhooks(
  client: DirectTransport,
  botId: string
): Promise<BotWebhookSummaryItem[]> {
  if (!botId || !client.isAuthenticated()) {
    return [];
  }
  try {
    const params: Record<string, Object> = { 'botId': botId };
    const res = readResult(await client.request('webhooks.list', params));
    const hooks = res['hooks'];
    if (!Array.isArray(hooks)) {
      return [];
    }
    const out: BotWebhookSummaryItem[] = [];
    const arr = hooks as Object[];
    for (let i = 0; i < arr.length; i++) {
      const rec = arr[i] as Record<string, Object>;
      if (!rec || typeof rec !== 'object') {
        continue;
      }
      const hookId = typeof rec['hookId'] === 'string' ? (rec['hookId'] as string).trim() : '';
      if (!hookId) {
        continue;
      }
      const lastCall = rec['lastCall'] as Record<string, Object> | null | undefined;
      const lastAt = lastCall && typeof lastCall['at'] === 'number' ? (lastCall['at'] as number) : 0;
      out.push({
        hookId: hookId,
        automationName: typeof rec['automationName'] === 'string' ? (rec['automationName'] as string) : hookId,
        state: typeof rec['state'] === 'string' ? (rec['state'] as string) : 'live',
        url: typeof rec['url'] === 'string' ? (rec['url'] as string) : '',
        adapter: typeof rec['adapter'] === 'string' ? (rec['adapter'] as string) : '',
        lastCallLabel: lastAt > 0 ? formatShortDateTime(lastAt) : ''
      });
    }
    return out;
  } catch {
    return [];
  }
}

export async function setBotWebhookPaused(
  client: DirectTransport,
  hookId: string,
  paused: boolean
): Promise<boolean> {
  if (!hookId || !client.isAuthenticated()) {
    return false;
  }
  const params: Record<string, Object> = {
    'hookId': hookId,
    'paused': paused
  };
  readResult(await client.request('webhooks.pause', params));
  return true;
}

export async function sendBotWebhookSample(
  client: DirectTransport,
  hookId: string
): Promise<string> {
  if (!hookId || !client.isAuthenticated()) {
    return '';
  }
  const params: Record<string, Object> = {
    'hookId': hookId,
    'operationId': util.generateRandomUUID(true)
  };
  const res = readResult(await client.request('webhooks.sample', params));
  return typeof res['callId'] === 'string' ? (res['callId'] as string) : 'sent';
}

// ---------------------------------------------------------------------------
// Bot Chats Search, Closed Items Pagination, & Item Reassign
// ---------------------------------------------------------------------------

export interface BotChatSearchOutcome {
  chats: BotChatEntry[];
  more: number;
  fromHost: boolean;
  error: string;
}

export function filterBotChatsLocally(
  chats: BotChatEntry[],
  query: string
): BotChatEntry[] {
  const normalized = normalizeBotSearchQuery(query);
  if (!normalized) {
    return chats.slice();
  }
  const out: BotChatEntry[] = [];
  for (let i = 0; i < chats.length; i++) {
    const chat = chats[i];
    if (
      matchesBotSearchText(chat.title, normalized) ||
      matchesBotSearchText(chat.lastAsked, normalized) ||
      matchesBotSearchText(chat.lastSaid, normalized)
    ) {
      out.push(chat);
    }
  }
  return out;
}

function isRpcMethodUnsupported(error: Object): boolean {
  const err = error instanceof RpcRefusal ? error : null;
  const code = (err?.code ?? '').toLowerCase();
  const msg = ((error as Error)?.message ?? '').toLowerCase();
  return code === 'method_not_found' ||
    code === 'method_not_supported' ||
    code === 'unsupported' ||
    msg.includes('method_not_found') ||
    msg.includes('method_not_supported') ||
    msg.includes('unknown method');
}

export async function searchBotChatsOnHost(
  client: DirectTransport | null,
  botId: string,
  query: string,
  fallbackChats: BotChatEntry[],
  limit: number = 40
): Promise<BotChatSearchOutcome> {
  const trimmed = query.trim();
  if (!trimmed) {
    return { chats: fallbackChats.slice(), more: 0, fromHost: false, error: '' };
  }
  const localMatches = filterBotChatsLocally(fallbackChats, trimmed);
  if (!client || !botId || !client.isAuthenticated()) {
    return { chats: localMatches, more: 0, fromHost: false, error: '' };
  }
  try {
    const params: Record<string, Object> = {
      'botId': botId,
      'query': trimmed.slice(0, 200),
      'limit': Math.max(1, Math.min(100, limit))
    };
    const raw = readResult(await client.request('bots.chats.search', params));
    const parsed = botChatsFromReply(raw);
    const more = typeof raw['more'] === 'number' && Number.isFinite(raw['more'] as number)
      ? Math.max(0, Math.trunc(raw['more'] as number))
      : 0;
    return { chats: parsed, more: more, fromHost: true, error: '' };
  } catch (err) {
    if (isRpcMethodUnsupported(err as Object)) {
      return { chats: localMatches, more: 0, fromHost: false, error: '' };
    }
    return {
      chats: localMatches,
      more: 0,
      fromHost: false,
      error: (err as Error)?.message || 'Search failed'
    };
  }
}

export interface BotItemsPageResult {
  items: BotItemEntry[];
  nextClosedCursor: string;
}

export async function loadBotItemsPage(
  client: DirectTransport,
  botId: string,
  closedCursor?: string,
  closedOnly: boolean = false
): Promise<BotItemsPageResult> {
  const params: Record<string, Object> = {
    'botId': botId,
    'summary': true
  };
  const cursor = (closedCursor ?? '').trim();
  if (cursor.length > 0) {
    params['closedCursor'] = cursor;
    if (closedOnly) {
      params['closedOnly'] = true;
    }
  }
  const raw = readResult(await client.request('bots.items.owner.list', params));
  const items = botItemsFromReply(raw);
  const nextClosedCursor = typeof raw['nextClosedCursor'] === 'string'
    ? (raw['nextClosedCursor'] as string).trim()
    : '';
  return {
    items: items,
    nextClosedCursor: nextClosedCursor
  };
}

export interface BotItemReassignAssignee {
  kind: 'owner' | 'bot';
  botId?: string;
}

export async function reassignBotItem(
  client: DirectTransport,
  botId: string,
  itemUid: string,
  assignee: BotItemReassignAssignee,
  note?: string
): Promise<void> {
  const assigneePayload: Record<string, Object> = assignee.kind === 'bot'
    ? { 'kind': 'bot', 'botId': (assignee.botId ?? '').trim() }
    : { 'kind': 'owner' };
  const params: Record<string, Object> = {
    'botId': botId,
    'item': itemUid,
    'assignee': assigneePayload
  };
  const trimmedNote = (note ?? '').trim();
  if (trimmedNote.length > 0) {
    params['note'] = trimmedNote;
  }
  readResult(await client.request('bots.items.owner.reassign', params));
}

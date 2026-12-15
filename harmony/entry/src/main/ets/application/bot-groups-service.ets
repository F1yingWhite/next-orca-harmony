import { BotItemEntry, botItemsFromReply } from '../mobile/orca-mobile';
import { readResult, RpcRefusal } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export const BOTS_GROUPS_RUNTIME_CAPABILITY = 'bots.groups.v1';

export interface BotGroupMemberEntry {
  botId: string;
  sessionId: string;
}

export interface BotGroupThreadEntry {
  id: string;
  createdAt: number;
  title: string;
}

export interface BotGroupLatestPreview {
  authorName: string;
  text: string;
  at: number;
}

export interface BotGroupRecord {
  id: string;
  hostId: string;
  hostName: string;
  name: string;
  revision: number;
  createdAt: number;
  sidebarOrder?: number;
  members: BotGroupMemberEntry[];
  threads: BotGroupThreadEntry[];
  replyModeKind: string;
  replyModeBotId: string;
  latest?: BotGroupLatestPreview;
}

export interface BotGroupTurnEntry {
  operationId: string;
  botId: string;
  botName: string;
  agent: string;
  sessionId: string;
  reply: string;
  answer: string;
  error: string;
  outcome: string;
  inProgress: boolean;
}

export interface BotGroupMessageEntry {
  id: string;
  groupId: string;
  threadId: string;
  sequence: number;
  authorKind: 'owner' | 'bot';
  authorId: string;
  authorName: string;
  text: string;
  createdAt: number;
  turns: BotGroupTurnEntry[];
}

export interface BotGroupReadResult {
  group: BotGroupRecord;
  messages: BotGroupMessageEntry[];
  hasEarlier: boolean;
}

export interface BotGroupOwnedItem {
  botId: string;
  botName: string;
  item: BotItemEntry;
}

function readStr(rec: Record<string, Object>, key: string): string {
  const v = rec[key];
  return typeof v === 'string' ? v : '';
}

function readNum(rec: Record<string, Object>, key: string): number {
  const v = rec[key];
  return typeof v === 'number' && Number.isFinite(v) ? v : 0;
}

function isUnsupportedGroupMethod(error: Error): boolean {
  if (error instanceof RpcRefusal) {
    const code = error.code.toLowerCase();
    if (code === 'method_not_found' || code === 'method_not_supported' || code === 'unsupported') {
      return true;
    }
  }
  const msg = (error.message || '').toLowerCase();
  return msg.includes('method_not_found') || msg.includes('unknown method') || msg.includes('not supported');
}

export function generateGroupMessageUuid(): string {
  const hex = '0123456789abcdef';
  const parts: string[] = [];
  for (let i = 0; i < 36; i++) {
    if (i === 8 || i === 13 || i === 18 || i === 23) {
      parts.push('-');
    } else if (i === 14) {
      parts.push('4');
    } else if (i === 19) {
      parts.push(hex.charAt(8 + Math.floor(Math.random() * 4)));
    } else {
      parts.push(hex.charAt(Math.floor(Math.random() * 16)));
    }
  }
  return parts.join('');
}

function parseGroupRecord(raw: Record<string, Object>, hostId: string, hostName: string): BotGroupRecord {
  const members: BotGroupMemberEntry[] = [];
  const rawMembers = raw['members'];
  if (Array.isArray(rawMembers)) {
    const arr = rawMembers as Object[];
    for (let i = 0; i < arr.length; i++) {
      const m = arr[i];
      if (!m || typeof m !== 'object') {
        continue;
      }
      const mRec = m as Record<string, Object>;
      const botId = readStr(mRec, 'botId');
      if (botId) {
        members.push({ botId, sessionId: readStr(mRec, 'sessionId') });
      }
    }
  }

  const threads: BotGroupThreadEntry[] = [];
  const rawThreads = raw['threads'];
  if (Array.isArray(rawThreads)) {
    const arr = rawThreads as Object[];
    for (let i = 0; i < arr.length; i++) {
      const th = arr[i];
      if (!th || typeof th !== 'object') {
        continue;
      }
      const thRec = th as Record<string, Object>;
      const id = readStr(thRec, 'id');
      if (id) {
        threads.push({
          id,
          createdAt: readNum(thRec, 'createdAt'),
          title: readStr(thRec, 'title')
        });
      }
    }
  }

  let replyModeKind = 'all';
  let replyModeBotId = '';
  const rmRaw = raw['replyMode'];
  if (rmRaw && typeof rmRaw === 'object') {
    const rmRec = rmRaw as Record<string, Object>;
    replyModeKind = readStr(rmRec, 'kind') || 'all';
    replyModeBotId = readStr(rmRec, 'botId');
  }

  let latest: BotGroupLatestPreview | undefined = undefined;
  const latestRaw = raw['latest'];
  if (latestRaw && typeof latestRaw === 'object') {
    const lRec = latestRaw as Record<string, Object>;
    const text = readStr(lRec, 'text');
    const at = readNum(lRec, 'at');
    if (text || at > 0) {
      latest = {
        authorName: readStr(lRec, 'authorName'),
        text,
        at
      };
    }
  }

  const sidebarOrderRaw = raw['sidebarOrder'];
  const sidebarOrder = typeof sidebarOrderRaw === 'number' && Number.isFinite(sidebarOrderRaw)
    ? sidebarOrderRaw
    : undefined;

  return {
    id: readStr(raw, 'id'),
    hostId,
    hostName,
    name: readStr(raw, 'name'),
    revision: Math.max(1, readNum(raw, 'revision')),
    createdAt: readNum(raw, 'createdAt'),
    sidebarOrder,
    members,
    threads,
    replyModeKind,
    replyModeBotId,
    latest
  };
}

function parseGroupTurn(raw: Record<string, Object>): BotGroupTurnEntry {
  const hasReplyKey = raw['reply'] !== undefined;
  const reply = typeof raw['reply'] === 'string' ? raw['reply'] as string : '';
  const answer = readStr(raw, 'answer');
  const error = readStr(raw, 'error');
  const outcome = readStr(raw, 'outcome');
  const inProgress = !hasReplyKey && !error && !outcome;
  return {
    operationId: readStr(raw, 'operationId'),
    botId: readStr(raw, 'botId'),
    botName: readStr(raw, 'botName'),
    agent: readStr(raw, 'agent'),
    sessionId: readStr(raw, 'sessionId'),
    reply,
    answer,
    error,
    outcome,
    inProgress
  };
}

function parseGroupMessage(raw: Record<string, Object>): BotGroupMessageEntry {
  let authorKind: 'owner' | 'bot' = 'owner';
  let authorId = '';
  let authorName = '';
  const authorRaw = raw['author'];
  if (authorRaw && typeof authorRaw === 'object') {
    const aRec = authorRaw as Record<string, Object>;
    if (readStr(aRec, 'kind') === 'bot') {
      authorKind = 'bot';
      authorId = readStr(aRec, 'id');
      authorName = readStr(aRec, 'name');
    }
  }

  const turns: BotGroupTurnEntry[] = [];
  const rawTurns = raw['turns'];
  if (Array.isArray(rawTurns)) {
    const arr = rawTurns as Object[];
    for (let i = 0; i < arr.length; i++) {
      const tObj = arr[i];
      if (tObj && typeof tObj === 'object') {
        turns.push(parseGroupTurn(tObj as Record<string, Object>));
      }
    }
  }

  return {
    id: readStr(raw, 'id'),
    groupId: readStr(raw, 'groupId'),
    threadId: readStr(raw, 'threadId'),
    sequence: readNum(raw, 'sequence'),
    authorKind,
    authorId,
    authorName,
    text: readStr(raw, 'text'),
    createdAt: readNum(raw, 'createdAt'),
    turns
  };
}

export async function listBotGroupsOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string
): Promise<BotGroupRecord[]> {
  try {
    const res = readResult(await client.request('bots.groups.list'));
    const rawGroups = res['groups'];
    if (!Array.isArray(rawGroups)) {
      return [];
    }
    const out: BotGroupRecord[] = [];
    const arr = rawGroups as Object[];
    for (let i = 0; i < arr.length; i++) {
      const item = arr[i];
      if (item && typeof item === 'object') {
        const parsed = parseGroupRecord(item as Record<string, Object>, hostId, hostName);
        if (parsed.id) {
          out.push(parsed);
        }
      }
    }
    return out;
  } catch (error) {
    if (isUnsupportedGroupMethod(error as Error)) {
      return [];
    }
    throw error as Error;
  }
}

export async function createBotGroupOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  name: string,
  botIds: string[]
): Promise<BotGroupRecord> {
  const params: Record<string, Object> = {
    'name': name.trim(),
    'botIds': botIds
  };
  const res = readResult(await client.request('bots.groups.create', params));
  const raw = res['group'];
  if (!raw || typeof raw !== 'object') {
    throw new Error('Invalid bots.groups.create response');
  }
  return parseGroupRecord(raw as Record<string, Object>, hostId, hostName);
}

export async function readBotGroupRoom(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  groupId: string,
  threadId?: string,
  beforeSequence?: number
): Promise<BotGroupReadResult> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'includeReplies': true
  };
  if (threadId && threadId.length > 0) {
    params['threadId'] = threadId;
  }
  if (beforeSequence !== undefined && beforeSequence > 0) {
    params['beforeSequence'] = beforeSequence;
  }
  const res = readResult(await client.request('bots.groups.read', params));
  const rawGroup = res['group'];
  const fallbackGroup: BotGroupRecord = {
    id: groupId,
    hostId,
    hostName,
    name: '',
    revision: 1,
    createdAt: 0,
    members: [],
    threads: [],
    replyModeKind: 'all',
    replyModeBotId: ''
  };
  const group: BotGroupRecord = rawGroup && typeof rawGroup === 'object'
    ? parseGroupRecord(rawGroup as Record<string, Object>, hostId, hostName)
    : fallbackGroup;
  const messages: BotGroupMessageEntry[] = [];
  const rawMessages = res['messages'];
  if (Array.isArray(rawMessages)) {
    const arr = rawMessages as Object[];
    for (let i = 0; i < arr.length; i++) {
      const m = arr[i];
      if (m && typeof m === 'object') {
        messages.push(parseGroupMessage(m as Record<string, Object>));
      }
    }
  }
  return {
    group,
    messages,
    hasEarlier: res['hasEarlier'] === true
  };
}

export async function sendBotGroupMessage(
  client: DirectTransport,
  groupId: string,
  revision: number,
  text: string,
  threadId?: string
): Promise<BotGroupMessageEntry> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'revision': revision,
    'messageId': generateGroupMessageUuid(),
    'text': text.trim()
  };
  if (threadId && threadId.length > 0) {
    params['threadId'] = threadId;
  }
  const res = readResult(await client.request('bots.groups.send', params));
  const raw = res['message'];
  if (!raw || typeof raw !== 'object') {
    throw new Error('Invalid bots.groups.send response');
  }
  return parseGroupMessage(raw as Record<string, Object>);
}

export async function stopBotGroupTurns(
  client: DirectTransport,
  groupId: string,
  threadId?: string,
  botId?: string
): Promise<void> {
  const params: Record<string, Object> = { 'groupId': groupId };
  if (threadId && threadId.length > 0) {
    params['threadId'] = threadId;
  }
  if (botId && botId.length > 0) {
    params['botId'] = botId;
  }
  readResult(await client.request('bots.groups.stop', params));
}

export async function startNewBotGroupThread(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  groupId: string
): Promise<BotGroupRecord> {
  const params: Record<string, Object> = { 'groupId': groupId };
  const res = readResult(await client.request('bots.groups.newThread', params));
  const raw = res['group'];
  if (!raw || typeof raw !== 'object') {
    throw new Error('Invalid bots.groups.newThread response');
  }
  return parseGroupRecord(raw as Record<string, Object>, hostId, hostName);
}

export async function updateBotGroupOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  groupId: string,
  revision: number,
  name?: string,
  botIds?: string[],
  replyModeKind?: 'all' | 'mentions'
): Promise<BotGroupRecord> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'revision': revision
  };
  if (name !== undefined && name.trim().length > 0) {
    params['name'] = name.trim();
  }
  if (botIds !== undefined && botIds.length > 0) {
    params['botIds'] = botIds;
  }
  if (replyModeKind) {
    const mode: Record<string, Object> = { 'kind': replyModeKind };
    params['replyMode'] = mode;
  }
  const res = readResult(await client.request('bots.groups.update', params));
  const raw = res['group'];
  if (!raw || typeof raw !== 'object') {
    throw new Error('Invalid bots.groups.update response');
  }
  return parseGroupRecord(raw as Record<string, Object>, hostId, hostName);
}

export async function deleteBotGroupOnHost(
  client: DirectTransport,
  groupId: string
): Promise<void> {
  const params: Record<string, Object> = { 'groupId': groupId };
  readResult(await client.request('bots.groups.delete', params));
}

export async function listBotGroupMemberItems(
  client: DirectTransport,
  members: BotGroupMemberEntry[],
  botNameMap: Map<string, string>
): Promise<BotGroupOwnedItem[]> {
  const results: BotGroupOwnedItem[] = [];
  for (let i = 0; i < members.length; i++) {
    const member = members[i];
    try {
      const params: Record<string, Object> = { 'botId': member.botId, 'summary': true };
      const res = readResult(await client.request('bots.items.owner.list', params));
      const items = botItemsFromReply(res);
      const botName = botNameMap.get(member.botId) ?? member.botId;
      for (let j = 0; j < items.length; j++) {
        results.push({
          botId: member.botId,
          botName,
          item: items[j]
        });
      }
    } catch {
      // Skip members whose items fail to load so other members still appear.
    }
  }
  results.sort((a: BotGroupOwnedItem, b: BotGroupOwnedItem) => {
    const aNeeds = a.item.needsYou ? 1 : 0;
    const bNeeds = b.item.needsYou ? 1 : 0;
    if (bNeeds !== aNeeds) {
      return bNeeds - aNeeds;
    }
    return b.item.updatedAt - a.item.updatedAt;
  });
  return results;
}

export async function commentOnBotGroupItem(
  client: DirectTransport,
  itemUid: string,
  text: string
): Promise<void> {
  const params: Record<string, Object> = {
    'itemUid': itemUid,
    'text': text.trim()
  };
  readResult(await client.request('bots.items.owner.comment', params));
}

export async function closeBotGroupItem(
  client: DirectTransport,
  itemUid: string
): Promise<void> {
  const params: Record<string, Object> = {
    'itemUid': itemUid,
    'status': 'done'
  };
  readResult(await client.request('bots.items.owner.status', params));
}

export async function reorderBotOnHost(
  client: DirectTransport,
  botId: string,
  sidebarOrder: number
): Promise<void> {
  const updates: Record<string, Object> = {
    'sidebarOrder': sidebarOrder
  };
  const params: Record<string, Object> = {
    'botId': botId,
    'updates': updates
  };
  readResult(await client.request('bots.update', params));
}

export async function reorderBotGroupOnHost(
  client: DirectTransport,
  groupId: string,
  sidebarOrder: number
): Promise<void> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'sidebarOrder': sidebarOrder
  };
  readResult(await client.request('bots.groups.reorder', params));
}

import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export const BOTS_GROUPS_CAPABILITY = 'bots.groups.v1';
export const BOTS_GROUP_ATTACHMENTS_CAPABILITY = 'bots.group-attachments.v1';

export interface BotGroupMessageImageRecord {
  path: string;
  name: string;
  bytes: number;
}

export interface BotGroupUpdatePatch {
  name?: string;
  botIds?: string[];
  replyModeKind?: 'all' | 'mentions' | 'bot';
  replyModeBotId?: string;
}

export interface BotGroupMemberRecord {
  botId: string;
  sessionId: string;
  stoppedThroughSequence?: number;
}

export interface BotGroupRemoteMemberRecord {
  environmentId: string;
  botId: string;
  chatSessionId: string;
  computer: string;
  name: string;
  avatar: string;
  avatarColor: string;
  agent: string;
}

export interface BotGroupThreadRecord {
  id: string;
  createdAt: number;
  title: string;
  members: BotGroupMemberRecord[];
}

export interface BotGroupLatestRecord {
  authorName: string;
  text: string;
  at: number;
}

export interface BotGroupRecord {
  id: string;
  name: string;
  hostId: string;
  executionHostId: string;
  revision: number;
  folder: string;
  folderWorkspaceId: string;
  createdAt: number;
  replyModeKind: 'all' | 'mentions' | 'bot';
  replyModeBotId: string;
  members: BotGroupMemberRecord[];
  remoteMembers: BotGroupRemoteMemberRecord[];
  threads: BotGroupThreadRecord[];
  sidebarOrder: number;
  latest?: BotGroupLatestRecord;
}

export interface BotGroupTurnRecord {
  operationId: string;
  botId: string;
  botName: string;
  avatar: string;
  avatarColor: string;
  agent: string;
  sessionId: string;
  error: string;
  revoked: boolean;
  reply?: string;
  answer: string;
  liveRunning: boolean;
}

export interface BotGroupRemoteAskRecord {
  requestId: string;
  botId: string;
  name: string;
  computer: string;
  state: 'sending' | 'sent' | 'failed' | 'unknown';
  error: string;
  stopped: boolean;
  answerText: string;
}

export interface BotGroupMessageRecord {
  id: string;
  groupId: string;
  threadId: string;
  sequence: number;
  authorKind: 'owner' | 'bot';
  authorId: string;
  authorName: string;
  text: string;
  images: BotGroupMessageImageRecord[];
  createdAt: number;
  turns: BotGroupTurnRecord[];
  remoteAsks: BotGroupRemoteAskRecord[];
}

export interface BotGroupReplyEntry {
  operationId: string;
  sessionId: string;
  reply?: string;
  answer: string;
  error: string;
  revoked: boolean;
}

export interface BotGroupReadResult {
  group: BotGroupRecord | null;
  messages: BotGroupMessageRecord[];
  replies: BotGroupReplyEntry[];
  replyCursor: number;
  hasEarlier: boolean;
}

export interface BotGroupThreadCreateResult {
  group: BotGroupRecord | null;
  threadId: string;
}

function asRecord(value: Object | undefined | null): Record<string, Object> | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return null;
  }
  return value as Record<string, Object>;
}

function readString(rec: Record<string, Object>, key: string, fallback: string = ''): string {
  const value = rec[key];
  return typeof value === 'string' ? value : fallback;
}

function readNumber(rec: Record<string, Object>, key: string, fallback: number = 0): number {
  const value = rec[key];
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function readBool(rec: Record<string, Object>, key: string): boolean {
  return rec[key] === true;
}

function unwrapPayload(raw: Record<string, Object>): Record<string, Object> {
  const nested = asRecord(raw['value']);
  return nested ?? raw;
}

function parseMembers(rawList: Object | undefined): BotGroupMemberRecord[] {
  const out: BotGroupMemberRecord[] = [];
  if (!Array.isArray(rawList)) {
    return out;
  }
  const items = rawList as Object[];
  for (let i = 0; i < items.length; i++) {
    const rec = asRecord(items[i]);
    if (!rec) {
      continue;
    }
    const botId = readString(rec, 'botId');
    const sessionId = readString(rec, 'sessionId');
    if (!botId || !sessionId) {
      continue;
    }
    const stopped = readNumber(rec, 'stoppedThroughSequence', -1);
    const member: BotGroupMemberRecord = {
      botId,
      sessionId,
      stoppedThroughSequence: stopped >= 0 ? stopped : undefined
    };
    out.push(member);
  }
  return out;
}

function parseRemoteMembers(rawList: Object | undefined): BotGroupRemoteMemberRecord[] {
  const out: BotGroupRemoteMemberRecord[] = [];
  if (!Array.isArray(rawList)) {
    return out;
  }
  const items = rawList as Object[];
  for (let i = 0; i < items.length; i++) {
    const rec = asRecord(items[i]);
    if (!rec) {
      continue;
    }
    const botId = readString(rec, 'botId');
    const name = readString(rec, 'name');
    if (!botId || !name) {
      continue;
    }
    out.push({
      environmentId: readString(rec, 'environmentId'),
      botId,
      chatSessionId: readString(rec, 'chatSessionId'),
      computer: readString(rec, 'computer'),
      name,
      avatar: readString(rec, 'avatar'),
      avatarColor: readString(rec, 'avatarColor'),
      agent: readString(rec, 'agent')
    });
  }
  return out;
}

function parseThreads(rawList: Object | undefined): BotGroupThreadRecord[] {
  const out: BotGroupThreadRecord[] = [];
  if (!Array.isArray(rawList)) {
    return out;
  }
  const items = rawList as Object[];
  for (let i = 0; i < items.length; i++) {
    const rec = asRecord(items[i]);
    if (!rec) {
      continue;
    }
    const id = readString(rec, 'id');
    if (!id) {
      continue;
    }
    out.push({
      id,
      createdAt: readNumber(rec, 'createdAt'),
      title: readString(rec, 'title'),
      members: parseMembers(rec['members'])
    });
  }
  return out;
}

export function parseBotGroupRecord(
  raw: Record<string, Object>,
  hostId: string,
  executionHostId: string
): BotGroupRecord | null {
  const id = readString(raw, 'id');
  const name = readString(raw, 'name');
  if (!id || !name) {
    return null;
  }
  const modeRec = asRecord(raw['replyMode']);
  const rawModeKind = modeRec ? readString(modeRec, 'kind', 'all') : 'all';
  const replyModeKind: 'all' | 'mentions' | 'bot' =
    rawModeKind === 'mentions' ? 'mentions' : (rawModeKind === 'bot' ? 'bot' : 'all');
  const replyModeBotId = modeRec ? readString(modeRec, 'botId') : '';

  const latestRec = asRecord(raw['latest']);
  let latest: BotGroupLatestRecord | undefined = undefined;
  if (latestRec) {
    const latestText = readString(latestRec, 'text');
    const latestAt = readNumber(latestRec, 'at');
    if (latestText || latestAt > 0) {
      latest = {
        authorName: readString(latestRec, 'authorName'),
        text: latestText,
        at: latestAt
      };
    }
  }

  return {
    id,
    name,
    hostId,
    executionHostId,
    revision: readNumber(raw, 'revision', 1),
    folder: readString(raw, 'folder'),
    folderWorkspaceId: readString(raw, 'folderWorkspaceId'),
    createdAt: readNumber(raw, 'createdAt'),
    replyModeKind,
    replyModeBotId,
    members: parseMembers(raw['members']),
    remoteMembers: parseRemoteMembers(raw['remoteMembers']),
    threads: parseThreads(raw['threads']),
    sidebarOrder: readNumber(raw, 'sidebarOrder', -1),
    latest
  };
}

export function parseBotGroupsListReply(
  raw: Record<string, Object>,
  hostId: string,
  executionHostId: string
): BotGroupRecord[] {
  const payload = unwrapPayload(raw);
  const rows = payload['groups'];
  if (!Array.isArray(rows)) {
    return [];
  }
  const out: BotGroupRecord[] = [];
  const items = rows as Object[];
  for (let i = 0; i < items.length; i++) {
    const rec = asRecord(items[i]);
    if (!rec) {
      continue;
    }
    const parsed = parseBotGroupRecord(rec, hostId, executionHostId);
    if (parsed) {
      out.push(parsed);
    }
  }
  out.sort((a: BotGroupRecord, b: BotGroupRecord) => {
    const orderA = a.sidebarOrder >= 0 ? a.sidebarOrder : Number.MAX_SAFE_INTEGER;
    const orderB = b.sidebarOrder >= 0 ? b.sidebarOrder : Number.MAX_SAFE_INTEGER;
    if (orderA !== orderB) {
      return orderA - orderB;
    }
    return (b.latest?.at ?? b.createdAt) - (a.latest?.at ?? a.createdAt);
  });
  return out;
}

function parseTurnRecord(raw: Record<string, Object>): BotGroupTurnRecord | null {
  const operationId = readString(raw, 'operationId');
  const botId = readString(raw, 'botId');
  if (!operationId || !botId) {
    return null;
  }
  const replyVal = raw['reply'];
  const reply: string | undefined = typeof replyVal === 'string' ? replyVal : undefined;
  return {
    operationId,
    botId,
    botName: readString(raw, 'botName', botId),
    avatar: readString(raw, 'avatar'),
    avatarColor: readString(raw, 'avatarColor'),
    agent: readString(raw, 'agent'),
    sessionId: readString(raw, 'sessionId'),
    error: readString(raw, 'error'),
    revoked: readBool(raw, 'revoked'),
    reply,
    answer: readString(raw, 'answer'),
    liveRunning: false
  };
}

function parseRemoteAskRecord(raw: Record<string, Object>): BotGroupRemoteAskRecord | null {
  const requestId = readString(raw, 'requestId');
  const botId = readString(raw, 'botId');
  if (!requestId || !botId) {
    return null;
  }
  const rawState = readString(raw, 'state', 'unknown');
  const state: 'sending' | 'sent' | 'failed' | 'unknown' =
    rawState === 'sending' || rawState === 'sent' || rawState === 'failed' ? rawState : 'unknown';
  const replyRec = asRecord(raw['reply']);
  const answerText = replyRec && readString(replyRec, 'kind') === 'answer'
    ? readString(replyRec, 'text')
    : '';
  return {
    requestId,
    botId,
    name: readString(raw, 'name', botId),
    computer: readString(raw, 'computer'),
    state,
    error: readString(raw, 'error'),
    stopped: readBool(raw, 'stopped'),
    answerText
  };
}

export function parseBotGroupMessageRecord(raw: Record<string, Object>): BotGroupMessageRecord | null {
  const id = readString(raw, 'id');
  const groupId = readString(raw, 'groupId');
  if (!id || !groupId) {
    return null;
  }
  const authorRec = asRecord(raw['author']);
  const authorKind: 'owner' | 'bot' =
    authorRec && readString(authorRec, 'kind') === 'bot' ? 'bot' : 'owner';
  const authorId = authorRec ? readString(authorRec, 'id') : '';
  const authorName = authorRec ? readString(authorRec, 'name') : '';

  const turns: BotGroupTurnRecord[] = [];
  if (Array.isArray(raw['turns'])) {
    const turnList = raw['turns'] as Object[];
    for (let i = 0; i < turnList.length; i++) {
      const tRec = asRecord(turnList[i]);
      if (!tRec) {
        continue;
      }
      const parsedTurn = parseTurnRecord(tRec);
      if (parsedTurn) {
        turns.push(parsedTurn);
      }
    }
  }

  const remoteAsks: BotGroupRemoteAskRecord[] = [];
  if (Array.isArray(raw['remoteAsks'])) {
    const askList = raw['remoteAsks'] as Object[];
    for (let i = 0; i < askList.length; i++) {
      const aRec = asRecord(askList[i]);
      if (!aRec) {
        continue;
      }
      const parsedAsk = parseRemoteAskRecord(aRec);
      if (parsedAsk) {
        remoteAsks.push(parsedAsk);
      }
    }
  }

  const images: BotGroupMessageImageRecord[] = [];
  if (Array.isArray(raw['images'])) {
    const imgList = raw['images'] as Object[];
    for (let i = 0; i < imgList.length; i++) {
      const imgRec = asRecord(imgList[i]);
      if (!imgRec) {
        continue;
      }
      const imgPath = readString(imgRec, 'path');
      const imgName = readString(imgRec, 'name');
      if (imgPath && imgName) {
        images.push({
          path: imgPath,
          name: imgName,
          bytes: readNumber(imgRec, 'bytes')
        });
      }
    }
  }

  return {
    id,
    groupId,
    threadId: readString(raw, 'threadId'),
    sequence: readNumber(raw, 'sequence'),
    authorKind,
    authorId,
    authorName,
    text: readString(raw, 'text'),
    images,
    createdAt: readNumber(raw, 'createdAt'),
    turns,
    remoteAsks
  };
}

function parseRepliesList(rawList: Object | undefined): BotGroupReplyEntry[] {
  const out: BotGroupReplyEntry[] = [];
  if (!Array.isArray(rawList)) {
    return out;
  }
  const list = rawList as Object[];
  for (let i = 0; i < list.length; i++) {
    const item = asRecord(list[i]);
    const turnRec = item ? asRecord(item['turn']) : null;
    if (!turnRec) {
      continue;
    }
    const operationId = readString(turnRec, 'operationId');
    if (!operationId) {
      continue;
    }
    const replyVal = turnRec['reply'];
    out.push({
      operationId,
      sessionId: readString(turnRec, 'sessionId'),
      reply: typeof replyVal === 'string' ? replyVal : undefined,
      answer: readString(turnRec, 'answer'),
      error: readString(turnRec, 'error'),
      revoked: readBool(turnRec, 'revoked')
    });
  }
  return out;
}

export function parseBotGroupReadReply(
  raw: Record<string, Object>,
  hostId: string,
  executionHostId: string
): BotGroupReadResult | null {
  const payload = unwrapPayload(raw);
  const groupRec = asRecord(payload['group']);
  const group = groupRec ? parseBotGroupRecord(groupRec, hostId, executionHostId) : null;
  const messages: BotGroupMessageRecord[] = [];
  if (Array.isArray(payload['messages'])) {
    const list = payload['messages'] as Object[];
    for (let i = 0; i < list.length; i++) {
      const mRec = asRecord(list[i]);
      if (!mRec) {
        continue;
      }
      const parsed = parseBotGroupMessageRecord(mRec);
      if (parsed) {
        messages.push(parsed);
      }
    }
  }
  messages.sort((a: BotGroupMessageRecord, b: BotGroupMessageRecord) => a.sequence - b.sequence);
  return {
    group,
    messages,
    replies: parseRepliesList(payload['replies']),
    replyCursor: readNumber(payload, 'replyCursor'),
    hasEarlier: readBool(payload, 'hasEarlier')
  };
}

export function applyGroupRepliesToMessages(
  messages: BotGroupMessageRecord[],
  replies: BotGroupReplyEntry[]
): void {
  if (replies.length === 0) {
    return;
  }
  const byOp: Map<string, BotGroupReplyEntry> = new Map();
  for (let i = 0; i < replies.length; i++) {
    byOp.set(replies[i].operationId, replies[i]);
  }
  for (let i = 0; i < messages.length; i++) {
    const turns = messages[i].turns;
    for (let j = 0; j < turns.length; j++) {
      const turn = turns[j];
      const hit = byOp.get(turn.operationId);
      if (!hit) {
        continue;
      }
      if (hit.reply !== undefined && turn.reply === undefined) {
        turn.reply = hit.reply;
      }
      if (hit.answer && !turn.answer) {
        turn.answer = hit.answer;
      }
      if (hit.error && !turn.error) {
        turn.error = hit.error;
      }
      if (hit.revoked) {
        turn.revoked = true;
      }
    }
  }
}

function extractTextFromBlocks(blocksRaw: Object | undefined): string {
  if (!Array.isArray(blocksRaw)) {
    return '';
  }
  const blocks = blocksRaw as Object[];
  const parts: string[] = [];
  for (let i = 0; i < blocks.length; i++) {
    const block = asRecord(blocks[i]);
    if (!block) {
      continue;
    }
    const kind = readString(block, 'kind');
    if (kind === 'text') {
      const text = readString(block, 'text');
      if (text) {
        parts.push(text);
      }
    }
  }
  return parts.join('\n').trim();
}

export interface SessionTurnLiveReply {
  text: string;
  running: boolean;
  error: string;
}

/**
 * Resolves live/recent assistant reply text and turn state for a list of `operationId`s
 * from an `agentSession.history` page payload (`{ items, submissions }`).
 */
export function extractTurnRepliesFromHistoryPage(
  page: Record<string, Object>,
  operationIds: string[]
): Map<string, SessionTurnLiveReply> {
  const result: Map<string, SessionTurnLiveReply> = new Map();
  const itemsRaw = page['items'];
  if (!Array.isArray(itemsRaw) || operationIds.length === 0) {
    return result;
  }
  const items = itemsRaw as Object[];
  const submissionsRaw = Array.isArray(page['submissions']) ? (page['submissions'] as Object[]) : [];

  const subByOp: Map<string, Record<string, Object>> = new Map();
  for (let i = 0; i < submissionsRaw.length; i++) {
    const sub = asRecord(submissionsRaw[i]);
    if (!sub) {
      continue;
    }
    const clientMsgId = readString(sub, 'clientMessageId');
    const queuedMsgId = readString(sub, 'queuedMessageId');
    if (clientMsgId) {
      subByOp.set(clientMsgId, sub);
    }
    if (queuedMsgId) {
      subByOp.set(queuedMsgId, sub);
    }
  }

  const itemById: Map<string, Record<string, Object>> = new Map();
  const byTurnId: Map<string, Record<string, Object>[]> = new Map();
  const turnRunningById: Map<string, boolean> = new Map();
  const turnIdByPromptId: Map<string, string> = new Map();

  for (let i = 0; i < items.length; i++) {
    const item = asRecord(items[i]);
    if (!item) {
      continue;
    }
    const itemId = readString(item, 'itemId');
    const body = asRecord(item['body']);
    if (!itemId || !body) {
      continue;
    }
    itemById.set(itemId, item);
    const bodyKind = readString(body, 'kind');
    if (bodyKind === 'turn') {
      const state = readString(body, 'state');
      turnRunningById.set(itemId, state === 'running');
      const userItemId = readString(body, 'userItemId');
      if (userItemId) {
        turnIdByPromptId.set(userItemId, itemId);
      }
    }
    const turnScope = asRecord(item['turnScope']);
    const scopeTurnId = turnScope && readString(turnScope, 'kind') === 'turn'
      ? readString(turnScope, 'turnItemId')
      : '';
    const turnId = bodyKind === 'turn' ? itemId : scopeTurnId;
    if (turnId) {
      const bucket = byTurnId.get(turnId) ?? [];
      bucket.push(item);
      byTurnId.set(turnId, bucket);
    }
  }

  for (let i = 0; i < operationIds.length; i++) {
    const opId = operationIds[i];
    const sub = subByOp.get(opId);
    const clientMsgId = sub ? readString(sub, 'clientMessageId', opId) : opId;
    const promptKey = `orca:${encodeURIComponent(clientMsgId)}`;
    const providerItemId = sub ? readString(sub, 'providerItemId') : '';
    const promptItem = itemById.get(promptKey) ?? (providerItemId ? itemById.get(providerItemId) : undefined);
    const promptScope = promptItem ? asRecord(promptItem['turnScope']) : null;
    const answeredInTurn = sub ? asRecord(sub['answeredInTurn']) : null;
    const turnId =
      (promptScope && readString(promptScope, 'kind') === 'turn' ? readString(promptScope, 'turnItemId') : '') ||
      turnIdByPromptId.get(promptKey) ||
      (providerItemId ? (turnIdByPromptId.get(providerItemId) ?? '') : '') ||
      (answeredInTurn ? readString(answeredInTurn, 'turnItemId') : '');

    if (!turnId) {
      continue;
    }
    const turnItems = byTurnId.get(turnId) ?? [];
    const texts: string[] = [];
    let errText = '';
    for (let j = 0; j < turnItems.length; j++) {
      const entry = turnItems[j];
      const body = asRecord(entry['body']);
      if (!body) {
        continue;
      }
      const kind = readString(body, 'kind');
      if (kind === 'message') {
        const msg = asRecord(body['message']);
        if (msg && readString(msg, 'role') === 'assistant') {
          const text = extractTextFromBlocks(msg['blocks']);
          if (text) {
            texts.push(text);
          }
        }
      } else if (kind === 'status') {
        const statusErr = readString(body, 'error');
        if (statusErr) {
          errText = statusErr;
        }
      }
    }
    result.set(opId, {
      text: texts.join('\n\n'),
      running: turnRunningById.get(turnId) === true,
      error: errText
    });
  }
  return result;
}

export function isTurnActive(turn: BotGroupTurnRecord): boolean {
  if (turn.error || turn.revoked || turn.answer) {
    return false;
  }
  if (turn.liveRunning) {
    return true;
  }
  return turn.reply === undefined;
}

export function hasRunningGroupTurn(messages: BotGroupMessageRecord[]): boolean {
  for (let i = 0; i < messages.length; i++) {
    const turns = messages[i].turns;
    for (let j = 0; j < turns.length; j++) {
      if (isTurnActive(turns[j])) {
        return true;
      }
    }
    const asks = messages[i].remoteAsks;
    for (let j = 0; j < asks.length; j++) {
      const ask = asks[j];
      if (!ask.stopped && (ask.state === 'sending' || (ask.state === 'sent' && !ask.answerText && !ask.error))) {
        return true;
      }
    }
  }
  return false;
}

export function collectGroupMemberNames(
  group: BotGroupRecord | null,
  botNamesById?: Map<string, string>
): string[] {
  if (!group) {
    return [];
  }
  const names: string[] = [];
  const pushName = (candidate: string): void => {
    const trimmed = candidate.trim();
    if (trimmed && !names.includes(trimmed)) {
      names.push(trimmed);
    }
  };
  for (let i = 0; i < group.members.length; i++) {
    const m = group.members[i];
    const resolved = botNamesById?.get(m.botId) || '';
    if (resolved) {
      pushName(resolved);
    }
  }
  for (let i = 0; i < group.remoteMembers.length; i++) {
    pushName(group.remoteMembers[i].name);
  }
  return names;
}

export function extractGroupMentionCandidates(
  group: BotGroupRecord | null,
  query: string,
  botNamesById?: Map<string, string>
): string[] {
  const all = collectGroupMemberNames(group, botNamesById);
  if (!all.includes('everyone')) {
    all.push('everyone');
  }
  const needle = query.trim().toLowerCase();
  if (!needle) {
    return all;
  }
  return all.filter((name: string) => name.toLowerCase().includes(needle));
}

export function validateBotGroupDraft(name: string, botIds: string[]): boolean {
  return name.trim().length > 0 && botIds.length > 0;
}

export function buildReplyModePayload(
  kind: 'all' | 'mentions' | 'bot',
  botId: string = ''
): Record<string, Object> {
  if (kind === 'mentions') {
    return { 'kind': 'mentions' };
  }
  if (kind === 'bot' && botId.trim().length > 0) {
    return { 'kind': 'bot', 'botId': botId.trim() };
  }
  return { 'kind': 'all' };
}

export function insertGroupMention(draft: string, memberName: string): string {
  const clean = memberName.trim();
  if (!clean) {
    return draft;
  }
  const mention = `@${clean} `;
  if (!draft) {
    return mention;
  }
  const match = /(?:^|\s)@([^\s@]*)$/.exec(draft);
  if (match) {
    const fullMatch = match[0];
    const atOffset = fullMatch.indexOf('@');
    const prefixEnd = match.index + atOffset;
    return draft.slice(0, prefixEnd) + mention;
  }
  const needsSpace = !/\s$/.test(draft);
  return needsSpace ? `${draft} ${mention}` : `${draft}${mention}`;
}

export function formatGroupLatestPreview(group: BotGroupRecord, youLabel: string): string {
  if (!group.latest) {
    return '';
  }
  const text = group.latest.text.replace(/\s+/g, ' ').trim();
  if (!text) {
    return '';
  }
  const author = group.latest.authorName ? group.latest.authorName : youLabel;
  return author ? `${author}: ${text}` : text;
}

export function mergeBotGroupEarlierMessages(
  earlier: BotGroupMessageRecord[],
  current: BotGroupMessageRecord[]
): BotGroupMessageRecord[] {
  const seen: Set<string> = new Set();
  const merged: BotGroupMessageRecord[] = [];
  for (let i = 0; i < earlier.length; i++) {
    const msg = earlier[i];
    if (!seen.has(msg.id)) {
      seen.add(msg.id);
      merged.push(msg);
    }
  }
  for (let i = 0; i < current.length; i++) {
    const msg = current[i];
    if (!seen.has(msg.id)) {
      seen.add(msg.id);
      merged.push(msg);
    }
  }
  merged.sort((a: BotGroupMessageRecord, b: BotGroupMessageRecord) => a.sequence - b.sequence);
  return merged;
}

export async function loadHostBotGroups(
  client: DirectTransport,
  hostId: string,
  executionHostId: string = ''
): Promise<BotGroupRecord[]> {
  const raw = readResult(await client.request('bots.groups.list'));
  return parseBotGroupsListReply(raw, hostId, executionHostId);
}

export async function readBotGroupRoom(
  client: DirectTransport,
  hostId: string,
  executionHostId: string,
  groupId: string,
  threadId?: string,
  beforeSequence?: number
): Promise<BotGroupReadResult | null> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'includeReplies': true
  };
  if (threadId) {
    params['threadId'] = threadId;
  }
  if (beforeSequence !== undefined && beforeSequence > 0) {
    params['beforeSequence'] = beforeSequence;
  }
  const raw = readResult(await client.request('bots.groups.read', params));
  const parsed = parseBotGroupReadReply(raw, hostId, executionHostId);
  if (!parsed) {
    return null;
  }
  if (parsed.messages.length > 0 && parsed.replyCursor > 0) {
    try {
      const replyRange: Record<string, Object> = {
        'first': parsed.messages[0].sequence,
        'last': parsed.messages[parsed.messages.length - 1].sequence,
        'throughId': parsed.replyCursor
      };
      const replyParams: Record<string, Object> = {
        'groupId': groupId,
        'includeReplies': true,
        'replyRange': replyRange
      };
      if (threadId) {
        replyParams['threadId'] = threadId;
      }
      const replyRaw = readResult(await client.request('bots.groups.read', replyParams));
      const replyResult = parseBotGroupReadReply(replyRaw, hostId, executionHostId);
      if (replyResult && replyResult.replies.length > 0) {
        applyGroupRepliesToMessages(parsed.messages, replyResult.replies);
      }
    } catch {
      // Keep message list even if saved-replies follow-up read fails; live session history fills active turns.
    }
  }

  // Fill any turns whose reply was not yet persisted (e.g. currently streaming) from member session history.
  const opsBySession: Map<string, string[]> = new Map();
  for (let i = 0; i < parsed.messages.length; i++) {
    const turns = parsed.messages[i].turns;
    for (let j = 0; j < turns.length; j++) {
      const turn = turns[j];
      if (turn.reply === undefined && !turn.error && !turn.revoked && !turn.answer && turn.sessionId) {
        const list = opsBySession.get(turn.sessionId) ?? [];
        if (!list.includes(turn.operationId)) {
          list.push(turn.operationId);
        }
        opsBySession.set(turn.sessionId, list);
      }
    }
  }
  const sessionIds = Array.from(opsBySession.keys());
  if (sessionIds.length > 0) {
    await Promise.allSettled(sessionIds.map(async (sessionId: string): Promise<void> => {
      try {
        const opIds = opsBySession.get(sessionId) ?? [];
        const histParams: Record<string, Object> = {
          'sessionId': sessionId,
          'direction': 'tail',
          'limit': 40
        };
        const histRaw = readResult(await client.request('agentSession.history', histParams));
        const page = asRecord(histRaw['page']);
        if (!page) {
          return;
        }
        const liveByOp = extractTurnRepliesFromHistoryPage(page, opIds);
        for (let mIdx = 0; mIdx < parsed.messages.length; mIdx++) {
          const turns = parsed.messages[mIdx].turns;
          for (let tIdx = 0; tIdx < turns.length; tIdx++) {
            const turn = turns[tIdx];
            if (turn.sessionId !== sessionId) {
              continue;
            }
            const live = liveByOp.get(turn.operationId);
            if (!live) {
              continue;
            }
            if (live.text) {
              turn.reply = live.text;
            }
            turn.liveRunning = live.running;
            if (live.error && !turn.error) {
              turn.error = live.error;
            }
          }
        }
      } catch {
        // Ignore individual member session read failure so remaining turns render cleanly.
      }
    }));
  }

  return parsed;
}

export async function sendBotGroupMessage(
  client: DirectTransport,
  groupId: string,
  revision: number,
  text: string,
  messageId: string,
  threadId?: string,
  images?: string[]
): Promise<BotGroupMessageRecord | null> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'revision': revision,
    'messageId': messageId,
    'text': text
  };
  if (threadId) {
    params['threadId'] = threadId;
  }
  if (images && images.length > 0) {
    params['images'] = images;
  }
  const raw = readResult(await client.request('bots.groups.send', params));
  const payload = unwrapPayload(raw);
  const msgRec = asRecord(payload['message']);
  return msgRec ? parseBotGroupMessageRecord(msgRec) : null;
}

export async function createBotGroup(
  client: DirectTransport,
  hostId: string,
  executionHostId: string,
  name: string,
  botIds: string[]
): Promise<BotGroupRecord | null> {
  const params: Record<string, Object> = {
    'name': name.trim(),
    'botIds': botIds
  };
  const raw = readResult(await client.request('bots.groups.create', params));
  const payload = unwrapPayload(raw);
  const groupRec = asRecord(payload['group']);
  return groupRec ? parseBotGroupRecord(groupRec, hostId, executionHostId) : null;
}

export async function updateBotGroup(
  client: DirectTransport,
  hostId: string,
  executionHostId: string,
  groupId: string,
  revision: number,
  patch: BotGroupUpdatePatch
): Promise<BotGroupRecord | null> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'revision': revision
  };
  if (patch.name !== undefined) {
    params['name'] = patch.name.trim();
  }
  if (patch.botIds !== undefined) {
    params['botIds'] = patch.botIds;
  }
  if (patch.replyModeKind !== undefined) {
    params['replyMode'] = buildReplyModePayload(patch.replyModeKind, patch.replyModeBotId ?? '');
  }
  const raw = readResult(await client.request('bots.groups.update', params));
  const payload = unwrapPayload(raw);
  const groupRec = asRecord(payload['group']);
  return groupRec ? parseBotGroupRecord(groupRec, hostId, executionHostId) : null;
}

export async function renameBotGroupThread(
  client: DirectTransport,
  hostId: string,
  executionHostId: string,
  groupId: string,
  threadId: string,
  title: string
): Promise<BotGroupRecord | null> {
  const params: Record<string, Object> = {
    'groupId': groupId,
    'threadId': threadId,
    'title': title.trim()
  };
  const raw = readResult(await client.request('bots.groups.renameThread', params));
  const payload = unwrapPayload(raw);
  const groupRec = asRecord(payload['group']);
  return groupRec ? parseBotGroupRecord(groupRec, hostId, executionHostId) : null;
}

export async function deleteBotGroup(
  client: DirectTransport,
  groupId: string
): Promise<boolean> {
  const params: Record<string, Object> = { 'groupId': groupId };
  const raw = readResult(await client.request('bots.groups.delete', params));
  const payload = unwrapPayload(raw);
  return payload['deleted'] === undefined ? true : readBool(payload, 'deleted');
}

export async function stopBotGroupRoom(
  client: DirectTransport,
  groupId: string,
  threadId?: string,
  botId?: string
): Promise<boolean> {
  const params: Record<string, Object> = { 'groupId': groupId };
  if (threadId) {
    params['threadId'] = threadId;
  }
  if (botId) {
    params['botId'] = botId;
  }
  readResult(await client.request('bots.groups.stop', params));
  return true;
}

export async function createBotGroupThread(
  client: DirectTransport,
  groupId: string
): Promise<BotGroupThreadCreateResult> {
  const params: Record<string, Object> = { 'groupId': groupId };
  const raw = readResult(await client.request('bots.groups.newThread', params));
  const payload = unwrapPayload(raw);
  const groupRec = asRecord(payload['group']);
  return {
    group: groupRec ? parseBotGroupRecord(groupRec, '', '') : null,
    threadId: readString(payload, 'threadId')
  };
}

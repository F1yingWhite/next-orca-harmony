import { ChatTurnIndex } from './chat-turn-index';
import { util } from '@kit.ArkTS';
import {
  AGENT_SESSION_ATTACHMENT_MAX_BYTES,
  ApprovalCard,
  approvalCards,
  attachmentUploadChunks,
  base64DecodedByteLength,
  cancelOutcome,
  cancelRequest,
  createToolInputDisplay,
  isChatTaskListControlFrame,
  MessageAttachmentRef,
  messageRequest,
  messageOutcome,
  nativeChatToolCategory,
  normalizeChatTaskList,
  NormalizedChatTaskList,
  pairNativeChatToolResults,
  projectStructuredItemsToNativeChat,
  QuestionCard,
  questionCards,
  quietBotAnswer,
  stripQuietBotMarker,
  truncateToolDetail
} from '../mobile/orca-mobile';
import { createClockFormatter, formatClock } from '../i18n/harmony-date-format';
import { getHarmonyLocale, I18nParams, t } from '../i18n/harmony-i18n';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { SessionTab } from './agent-catalog-service';
import { SendOutcome } from './session-command-service';

export type RichMarkdownPredicate = (text: string) => boolean;

function defaultNeedsRichMarkdown(text: string): boolean {
  if (!text) {
    return false;
  }
  if (text.includes('```')) {
    return true;
  }
  if (text.includes('$$') || /\$[^\$\n]+\$/.test(text)) {
    return true;
  }
  if (/(^|\n)#{1,6}\s/.test(text)) {
    return true;
  }
  if (/(^|\n)\s*[-*+]\s+/.test(text) || /(^|\n)\s*\d+\.\s+/.test(text)) {
    return true;
  }
  if (/(^|\n)>\s/.test(text)) {
    return true;
  }
  if (text.includes('|') && /(^|\n)\s*\|?[\s:-]+\|/.test(text)) {
    return true;
  }
  if (/`[^`\n]+`/.test(text) || /\*\*[^*\n]+\*\*/.test(text) || /\[[^\]]+\]\([^)\s]+\)/.test(text)) {
    return true;
  }
  return false;
}

let activeRichMarkdownClassifier: RichMarkdownPredicate = defaultNeedsRichMarkdown;

export function configureRichMarkdownClassifier(classifier?: RichMarkdownPredicate): void {
  activeRichMarkdownClassifier = classifier ?? defaultNeedsRichMarkdown;
}

export type ChatToolCategory =
  | 'read'
  | 'search'
  | 'listFiles'
  | 'terminal'
  | 'fileChange'
  | 'webSearch'
  | 'browser'
  | 'mcpToolCall'
  | 'subAgentActivity'
  | 'todoList'
  | 'other';

export type ChatMessageCategory =
  | 'user'
  | 'assistant'
  | 'reasoning'
  | 'approval'
  | 'question'
  | 'error'
  | 'warning'
  | 'item'
  | 'heartbeat'
  | 'handoff'
  | 'automation'
  | 'browser'
  | 'plan'
  | 'compaction'
  | 'agent-mail'
  | 'subagent'
  | 'status';

export interface ChatSubagentEntry {
  id: string;
  label: string;
  state: string;
  agentType: string;
  model: string;
  operation: string;
  lastMessage: string;
  tokens: number;
}

export interface ChatBackgroundTaskItem {
  taskId: string;
  kind: string;
  label: string;
  state: string;
  summary: string;
  error: string;
  outputFile: string;
  startedAt?: number;
  settledAt?: number;
}

export function isBackgroundTaskActive(state: string): boolean {
  const normalized = state.trim().toLowerCase();
  return (
    normalized === 'working' ||
    normalized === 'running' ||
    normalized === 'starting' ||
    normalized === 'pending' ||
    normalized === 'in_progress' ||
    normalized === 'queued'
  );
}

export function isBackgroundTaskFailed(state: string): boolean {
  const normalized = state.trim().toLowerCase();
  return (
    normalized === 'failed' ||
    normalized === 'error' ||
    normalized === 'blocked' ||
    normalized === 'cancelled' ||
    normalized === 'canceled' ||
    normalized === 'terminated' ||
    normalized === 'killed'
  );
}

export interface ChatAgentSenderInfo {
  name: string;
  agent: string;
  relation: string;
  host: string;
  isBot: boolean;
  dispatchId: string;
}

export interface ChatBotItemRef {
  uid: string;
  number: number;
  title: string;
  status: string;
}

export interface ChatBotItemNoteInfo {
  noteId: string;
  byKind: string;
  byName: string;
  isOwnerComment: boolean;
  commentText: string;
  summaryLine: string;
  items: ChatBotItemRef[];
}

export interface ChatToolItem {
  callId: string;
  name: string;
  category: ChatToolCategory;
  summary: string;
  inputDetail: string;
  output: string;
  state: string;
  endedAs: string;
  isError: boolean;
  durationMs: number;
  taskList?: NormalizedChatTaskList;
}

export interface ChatRow {
  id: string;
  role: string;
  text: string;
  timestamp?: string;
  timestampMs?: number;
  hasRichContent?: boolean;
  tools?: ChatToolItem[];
  agentFromName?: string;
  agentSender?: ChatAgentSenderInfo;
  askerLabel?: string;
  subagentOwner?: string;
  subagents?: ChatSubagentEntry[];
  backgroundTasks?: ChatBackgroundTaskItem[];
  botItemNote?: ChatBotItemNoteInfo;
  isQuietNothingToReport?: boolean;
  messageCategory?: ChatMessageCategory;
  categoryDetail?: string;
  automationName?: string;
  automationInstructions?: string;
  automationEventText?: string;
  automationError?: string;
  timestampLabel?: string;
  peerBotId?: string;
  peerBotName?: string;
  peerBotAvatar?: string;
  peerHostLabel?: string;
  turnDurationMs?: number;
  deliveryFailed?: boolean;
  deliveryFailureReason?: string;
  mergedUpdateCount?: number;
  taskHeading?: string;
  pending?: boolean;
  pendingClientId?: string;
  turnKey?: string;
  turnIsRunning?: boolean;
  turnRecordDurationMs?: number;
  turnStartedAtMs?: number;
  turnCompletedAtMs?: number;
  turnHasExplicitDuration?: boolean;
}

export interface ChatPage {
  rows: ChatRow[];
  approvals: ApprovalCard[];
  questions?: QuestionCard[];
  fence: number;
  runningTurnId?: string;
}

const DEFAULT_QUESTIONS_CACHE_CAPACITY = 32;

export class SessionQuestionsCache {
  private readonly entries: Map<string, QuestionCard[]> = new Map();
  private readonly maxEntries: number;

  constructor(maxEntries: number = DEFAULT_QUESTIONS_CACHE_CAPACITY) {
    this.maxEntries = Math.max(1, maxEntries);
  }

  get(sessionId: string): QuestionCard[] {
    if (!sessionId) {
      return [];
    }
    const found = this.entries.get(sessionId);
    if (!found) {
      return [];
    }
    this.entries.delete(sessionId);
    this.entries.set(sessionId, found);
    return found;
  }

  set(sessionId: string, questions: QuestionCard[]): void {
    if (!sessionId) {
      return;
    }
    if (questions.length === 0) {
      this.entries.delete(sessionId);
      return;
    }
    if (this.entries.has(sessionId)) {
      this.entries.delete(sessionId);
    } else if (this.entries.size >= this.maxEntries) {
      const oldestKey = this.entries.keys().next().value as string | undefined;
      if (oldestKey !== undefined) {
        this.entries.delete(oldestKey);
      }
    }
    this.entries.set(sessionId, questions);
  }

  delete(sessionId: string): void {
    if (sessionId) {
      this.entries.delete(sessionId);
    }
  }

  clear(): void {
    this.entries.clear();
  }
}

const defaultSessionQuestionsCache: SessionQuestionsCache = new SessionQuestionsCache();

export function getCachedSessionQuestions(sessionId: string): QuestionCard[] {
  return defaultSessionQuestionsCache.get(sessionId);
}

export function clearCachedSessionQuestions(sessionId: string): void {
  defaultSessionQuestionsCache.delete(sessionId);
}

export function clearAllCachedSessionQuestions(): void {
  defaultSessionQuestionsCache.clear();
}

interface CleanedBotText {
  text: string;
  quietOnly: boolean;
  nothingToReport: boolean;
}

interface ToolInputSummary {
  summary: string;
  detail: string;
}

function cleanBotText(
  raw: string,
  role: string,
  inAutomationTurn: boolean,
  inActingTurn: boolean
): CleanedBotText {
  if (role === 'assistant') {
    const verdict = quietBotAnswer(raw, {
      botAnswer: true,
      streaming: false,
      inAutomationTurn,
      inActingTurn
    });
    return {
      text: verdict.words,
      quietOnly: verdict.quiet,
      nothingToReport: verdict.nothingToReport
    };
  }
  const stripped = stripQuietBotMarker(raw);
  return { text: stripped, quietOnly: false, nothingToReport: false };
}

function summarizeToolInput(input: Object | undefined): ToolInputSummary {
  const display = createToolInputDisplay(input as object | undefined);
  return {
    summary: display.label,
    detail: display.hasDetail ? display.formatDetail() : display.label
  };
}

function parseSubagentEntry(entry: Record<string, Object>): ChatSubagentEntry {
  const id = typeof entry['id'] === 'string' ? (entry['id'] as string) : '';
  const label = typeof entry['label'] === 'string' ? (entry['label'] as string) : t('application.chatTranscript.subagent');
  const state = typeof entry['state'] === 'string' ? (entry['state'] as string) : 'idle';
  const agentType = typeof entry['agentType'] === 'string' ? (entry['agentType'] as string) : '';
  const model = typeof entry['model'] === 'string' ? (entry['model'] as string) : '';
  const op = entry['operation'] as Record<string, Object> | undefined;
  const opTool = typeof op?.['toolName'] === 'string' ? (op['toolName'] as string) : '';
  const opInput = typeof op?.['input'] === 'string' ? (op['input'] as string) : '';
  const operation = opTool ? (opInput ? `${opTool} ${opInput}` : opTool) : '';
  const lastMessage = typeof entry['lastMessage'] === 'string' ? (entry['lastMessage'] as string) : '';
  const tokens = typeof entry['tokens'] === 'number' ? (entry['tokens'] as number) : 0;
  return {
    id: id,
    label: label,
    state: state,
    agentType: agentType,
    model: model,
    operation: operation,
    lastMessage: lastMessage,
    tokens: tokens
  };
}

function parseBackgroundTaskBlock(block: Record<string, Object>): ChatBackgroundTaskItem {
  const rawStartedAt = block['startedAt'];
  const rawSettledAt = block['settledAt'];
  const startedAt = typeof rawStartedAt === 'number' && Number.isFinite(rawStartedAt) && rawStartedAt > 0
    ? rawStartedAt
    : undefined;
  const settledAt = typeof rawSettledAt === 'number' && Number.isFinite(rawSettledAt) && rawSettledAt > 0
    ? rawSettledAt
    : undefined;
  return {
    taskId: typeof block['taskId'] === 'string' ? (block['taskId'] as string) : '',
    kind: typeof block['kind'] === 'string' ? (block['kind'] as string) : 'task',
    label: typeof block['label'] === 'string' ? (block['label'] as string) : t('application.chatTranscript.backgroundTask'),
    state: typeof block['state'] === 'string' ? (block['state'] as string) : 'completed',
    summary: typeof block['summary'] === 'string' ? (block['summary'] as string) : '',
    error: typeof block['error'] === 'string' ? (block['error'] as string) : '',
    outputFile: typeof block['outputFile'] === 'string' ? (block['outputFile'] as string) : '',
    startedAt: startedAt,
    settledAt: settledAt
  };
}

function formatProseBlock(block: Record<string, Object>): string {
  const blockType = typeof block['type'] === 'string' ? (block['type'] as string) : '';
  if (blockType === 'code' && typeof block['text'] === 'string') {
    const lang = typeof block['language'] === 'string' ? (block['language'] as string) : '';
    return '```' + lang + '\n' + (block['text'] as string) + '\n```';
  }
  if (blockType === 'image-ref') {
    const url = typeof block['url'] === 'string' ? (block['url'] as string) : '';
    const path = typeof block['path'] === 'string' ? (block['path'] as string) : '';
    const alt = typeof block['alt'] === 'string' ? (block['alt'] as string) : '';
    if (url) {
      return `[${alt || t('application.chatTranscript.image')}](${url})`;
    }
    if (path) {
      return '`' + (alt ? `${alt}: ${path}` : path) + '`';
    }
    return '';
  }
  if (blockType === 'subagent-group' || blockType === 'subagent' || blockType === 'background-task') {
    return '';
  }
  if (typeof block['text'] === 'string') {
    return block['text'] as string;
  }
  return '';
}

interface NativeChatMcpIdentityShape {
  server?: string;
  tool?: string;
  toolName?: string;
}

function classifyToolCategory(
  toolName: string,
  input: Object | undefined,
  mcpIdentity: Object | undefined
): ChatToolCategory {
  const official = nativeChatToolCategory(
    toolName,
    mcpIdentity as NativeChatMcpIdentityShape | undefined,
    input as object | undefined
  );
  if (official === 'unknown') {
    return 'terminal';
  }
  if (
    official === 'read' ||
    official === 'search' ||
    official === 'listFiles' ||
    official === 'fileChange' ||
    official === 'webSearch' ||
    official === 'browser' ||
    official === 'mcpToolCall' ||
    official === 'subAgentActivity' ||
    official === 'todoList'
  ) {
    return official as ChatToolCategory;
  }
  const word = toolName.trim().toLowerCase();
  if (word === 'browser' || word.startsWith('browser_') || word === 'open_browser' || word === 'navigate') {
    return 'browser';
  }
  return 'other';
}

function hasAnyBlockKey(blocks: Record<string, Object>[], keys: string[]): boolean {
  for (const block of blocks) {
    for (const key of keys) {
      if (block[key] !== undefined && block[key] !== null) {
        return true;
      }
    }
  }
  return false;
}

function readBlockStringField(blocks: Record<string, Object>[], key: string): string {
  for (const block of blocks) {
    const val = block[key];
    if (typeof val === 'string' && (val as string).trim().length > 0) {
      return (val as string).trim();
    }
  }
  return '';
}

interface OrderedChatRow {
  order: number;
  row: ChatRow;
}

function extractAgentSender(
  message: Record<string, Object>,
  rawBody: Record<string, Object> | undefined
): ChatAgentSenderInfo | undefined {
  const from = (message['from'] ?? rawBody?.['from']) as Record<string, Object> | undefined;
  if (!from || typeof from !== 'object') {
    return undefined;
  }
  const senders = from['senders'];
  if (Array.isArray(senders) && (senders as Object[]).length > 0) {
    const names: string[] = [];
    let primaryAgent = '';
    let primaryRelation = '';
    let primaryHost = '';
    let isBot = false;
    for (let i = 0; i < (senders as Object[]).length; i++) {
      const sender = (senders as Record<string, Object>[])[i];
      if (!sender || typeof sender !== 'object') {
        continue;
      }
      const sName = typeof sender['name'] === 'string' ? (sender['name'] as string).trim() : '';
      const sAgent = typeof sender['agent'] === 'string' ? (sender['agent'] as string).trim() : '';
      if (i === 0) {
        primaryAgent = sAgent;
        primaryRelation = typeof sender['relation'] === 'string' ? (sender['relation'] as string) : '';
        primaryHost = typeof sender['host'] === 'string' ? (sender['host'] as string).trim() : '';
        isBot = sender['bot'] === true;
      }
      if (sName && !names.includes(sName)) {
        names.push(sName);
      } else if (sAgent && !names.includes(sAgent)) {
        names.push(sAgent);
      }
    }
    const orch = from['orchestration'] as Record<string, Object> | undefined;
    const dispatchId = typeof orch?.['dispatchId'] === 'string'
      ? (orch['dispatchId'] as string)
      : (typeof message['agentStartDispatchId'] === 'string' ? (message['agentStartDispatchId'] as string) : '');
    const joinedName = names.join(', ') || primaryAgent || t('application.chatTranscript.agent');
    return {
      name: joinedName,
      agent: primaryAgent,
      relation: primaryRelation,
      host: primaryHost,
      isBot: isBot,
      dispatchId: dispatchId
    };
  }
  const fallbackFields: string[] = ['name', 'label', 'botName', 'agent'];
  for (const field of fallbackFields) {
    const val = from[field];
    if (typeof val === 'string' && (val as string).trim().length > 0) {
      return {
        name: (val as string).trim(),
        agent: typeof from['agent'] === 'string' ? (from['agent'] as string) : '',
        relation: '',
        host: '',
        isBot: false,
        dispatchId: ''
      };
    }
  }
  return undefined;
}

function extractAskerLabel(
  message: Record<string, Object>,
  rawBody: Record<string, Object> | undefined
): string {
  const asker = (message['asker'] ?? rawBody?.['asker']) as Record<string, Object> | undefined;
  if (!asker || typeof asker !== 'object') {
    return '';
  }
  const name = typeof asker['name'] === 'string' ? (asker['name'] as string).trim() : '';
  const handle = typeof asker['handle'] === 'string' ? (asker['handle'] as string).trim() : '';
  const source = typeof asker['source'] === 'string' ? (asker['source'] as string).trim() : '';
  const person = name || handle;
  if (person && source) {
    return `${person} · ${source}`;
  }
  return person || source;
}

function classifyMessageCategory(
  role: string,
  rawBody: Record<string, Object> | undefined,
  message: Record<string, Object>,
  blocks: Record<string, Object>[],
  isQuiet: boolean,
  rawText: string,
  agentSender: ChatAgentSenderInfo | undefined,
  subagentCount: number
): ChatMessageCategory {
  if (message['automationRun'] !== undefined || rawBody?.['origin'] === 'automation-run') {
    return 'automation';
  }
  if (message['orcaNotice'] === 'took-over' || rawBody?.['origin'] === 'took-over') {
    return 'handoff';
  }
  if (agentSender && role === 'user') {
    return 'agent-mail';
  }
  if (role === 'user') {
    return 'user';
  }
  if (role === 'reasoning') {
    return 'reasoning';
  }
  const rawKind = typeof rawBody?.['kind'] === 'string' ? String(rawBody['kind']) : '';
  if (rawKind === 'approval') {
    return 'approval';
  }
  if (rawKind === 'question') {
    return 'question';
  }
  if (rawKind === 'bot-item-note') {
    return 'item';
  }
  if (
    rawKind === 'agent-handoff' ||
    rawKind === 'agent-start' ||
    message['agentHandoff'] === true ||
    message['agentStart'] === true ||
    hasAnyBlockKey(blocks, ['forkedFrom', 'harnessSwitch'])
  ) {
    return 'handoff';
  }
  const tone =
    readBlockStringField(blocks, 'tone') ||
    (typeof rawBody?.['tone'] === 'string' ? String(rawBody['tone']) : '');
  if (hasAnyBlockKey(blocks, ['failure']) || rawBody?.['failure'] !== undefined || tone === 'error') {
    return 'error';
  }
  if (
    tone === 'warning' ||
    hasAnyBlockKey(blocks, ['lookAroundOff', 'tidyUpOff', 'orcaStop']) ||
    rawBody?.['orcaStop'] !== undefined
  ) {
    return 'warning';
  }
  if (
    hasAnyBlockKey(blocks, [
      'botItemNote',
      'botMemoryUpdated',
      'botContext',
      'tidyUp',
      'botCreateOffer',
      'botImportPlan',
      'botImportDone',
      'botRequest',
      'sentSessionRequest',
      'botToolAdded'
    ])
  ) {
    return 'item';
  }
  if (hasAnyBlockKey(blocks, ['automationResult'])) {
    return 'automation';
  }
  const presentation =
    readBlockStringField(blocks, 'presentation') ||
    (typeof rawBody?.['presentation'] === 'string' ? String(rawBody['presentation']) : '');
  if (presentation === 'plan') {
    return 'plan';
  }
  if (presentation === 'codex-browser-completion') {
    return 'browser';
  }
  if (
    hasAnyBlockKey(blocks, ['compaction', 'contextClear']) ||
    rawBody?.['compaction'] !== undefined ||
    presentation === 'compaction'
  ) {
    return 'compaction';
  }
  if (
    isQuiet ||
    presentation === 'heartbeat' ||
    presentation === 'bot-heartbeat' ||
    rawText.trim() === 'HEARTBEAT_OK'
  ) {
    return 'heartbeat';
  }
  if (subagentCount > 0 && rawText.trim().length === 0) {
    return 'subagent';
  }
  if (role === 'system') {
    return 'status';
  }
  return 'assistant';
}

function readRawCategoryDetail(
  category: ChatMessageCategory,
  rawBody: Record<string, Object> | undefined
): string {
  if (category === 'approval' && rawBody) {
    const res = rawBody['resolution'] as Record<string, Object> | undefined;
    if (res && typeof res['state'] === 'string') {
      return String(res['state']);
    }
  }
  return '';
}

function extractSenderName(
  message: Record<string, Object>,
  agentSender: ChatAgentSenderInfo | undefined
): string {
  if (agentSender?.name) {
    return agentSender.name;
  }
  const from = message['from'] as Record<string, Object> | undefined;
  if (!from || typeof from !== 'object') {
    return '';
  }
  const fields: string[] = ['name', 'label', 'botName', 'agent'];
  for (const field of fields) {
    const val = from[field];
    if (typeof val === 'string' && (val as string).trim().length > 0) {
      return (val as string).trim();
    }
  }
  return '';
}

function parseBotItemNoteBody(body: Record<string, Object>): ChatBotItemNoteInfo {
  const noteId = typeof body['noteId'] === 'string' ? (body['noteId'] as string) : '';
  const byRaw = body['by'];
  let byKind = 'bot';
  let byName = '';
  if (typeof byRaw === 'string') {
    byKind = byRaw as string;
    if (byKind === 'owner') {
      byName = t('application.chatTranscript.you');
    } else if (byKind === 'other-chat') {
      byName = t('application.chatTranscript.anotherChat');
    } else if (byKind === 'other-agent') {
      byName = t('application.chatTranscript.anotherAgent');
    }
  } else if (byRaw && typeof byRaw === 'object') {
    const byObj = byRaw as Record<string, Object>;
    byKind = typeof byObj['kind'] === 'string' ? (byObj['kind'] as string) : 'chat';
    if (byObj['home'] === true) {
      byName = t('application.chatTranscript.homeChat');
    } else if (typeof byObj['title'] === 'string' && (byObj['title'] as string).trim().length > 0) {
      byName = (byObj['title'] as string).trim();
    }
  }

  const rawEntries = Array.isArray(body['entries']) ? (body['entries'] as Record<string, Object>[]) : [];
  const items: ChatBotItemRef[] = [];
  const seenUids: string[] = [];
  const actionParts: string[] = [];
  let isOwnerComment = false;
  let commentText = '';

  for (const entry of rawEntries) {
    if (!entry || typeof entry !== 'object') {
      continue;
    }
    const uid = typeof entry['uid'] === 'string' ? (entry['uid'] as string) : '';
    const num = typeof entry['number'] === 'number' ? (entry['number'] as number) : 0;
    const title = typeof entry['title'] === 'string' ? (entry['title'] as string) : '';
    const status = typeof entry['status'] === 'string' ? (entry['status'] as string) : '';
    if (uid && !seenUids.includes(uid)) {
      seenUids.push(uid);
      items.push({ uid: uid, number: num, title: title, status: status });
    }
    const itemLabel = title ? (num > 0 ? `#${num} ${title}` : title) : (num > 0 ? `#${num}` : t('application.chatTranscript.item'));
    const event = typeof entry['event'] === 'string' ? (entry['event'] as string) : '';
    if (event === 'made') {
      const p: I18nParams = { 'item': itemLabel };
      actionParts.push(t('application.chatTranscript.addedItem', p));
    } else if (event === 'status') {
      const toStatus = typeof entry['to'] === 'string' ? (entry['to'] as string) : status;
      const note = typeof entry['note'] === 'string' ? (entry['note'] as string).trim() : '';
      let summaryLine: string;
      if (byKind === 'owner') {
        const p: I18nParams = { 'item': itemLabel, 'status': toStatus };
        summaryLine = t('application.chatTranscript.youMovedItem', p);
      } else if (byName) {
        const p: I18nParams = { 'actor': byName, 'item': itemLabel, 'status': toStatus };
        summaryLine = t('application.chatTranscript.actorMovedItem', p);
      } else {
        const p: I18nParams = { 'item': itemLabel, 'status': toStatus };
        summaryLine = t('application.chatTranscript.movedItem', p);
      }
      actionParts.push(note ? `${summaryLine}: ${note}` : summaryLine);
    } else if (event === 'edited') {
      const p: I18nParams = { 'item': itemLabel };
      actionParts.push(t('application.chatTranscript.updatedItem', p));
    } else if (event === 'commented') {
      const text = typeof entry['text'] === 'string' ? (entry['text'] as string).trim() : '';
      if (byKind === 'owner' && text) {
        isOwnerComment = true;
        commentText = commentText ? `${commentText}\n${text}` : text;
      } else {
        const p: I18nParams = { 'item': itemLabel };
        const base = t('application.chatTranscript.commentedItem', p);
        actionParts.push(text ? `${base}: ${text}` : base);
      }
    } else if (event === 'linked') {
      const p: I18nParams = { 'item': itemLabel };
      actionParts.push(t('application.chatTranscript.linkedItem', p));
    }
  }

  return {
    noteId: noteId,
    byKind: byKind,
    byName: byName,
    isOwnerComment: isOwnerComment,
    commentText: commentText,
    summaryLine: actionParts.join(' · ') || t('application.chatTranscript.itemUpdate'),
    items: items
  };
}

function parseTimestampMs(raw: Object | undefined): number | undefined {
  if (raw === undefined || raw === null) {
    return undefined;
  }
  if (typeof raw === 'number' && Number.isFinite(raw) && raw > 0) {
    return raw > 1e12 ? raw : raw * 1000;
  }
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed || /^\d{1,2}:\d{2}$/.test(trimmed)) {
      return undefined;
    }
    const parsed = Date.parse(trimmed);
    if (Number.isFinite(parsed) && parsed > 0) {
      return parsed;
    }
  }
  return undefined;
}

function formatTimestampLabel(raw: Object | undefined, clock?: Intl.DateTimeFormat): string {
  if (raw === undefined || raw === null) {
    return '';
  }
  if (typeof raw === 'number' && Number.isFinite(raw) && raw > 0) {
    const ms = raw > 1e12 ? raw : raw * 1000;
    return formatClock(ms, clock);
  }
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed) {
      return '';
    }
    if (/^\d{1,2}:\d{2}$/.test(trimmed)) {
      return trimmed;
    }
    const parsed = Date.parse(trimmed);
    if (!Number.isNaN(parsed)) {
      return formatClock(parsed, clock);
    }
    return trimmed;
  }
  return '';
}

function readAutomationName(
  message: Record<string, Object> | undefined,
  rawBody: Record<string, Object> | undefined
): string {
  const run = (message?.['automationRun'] ?? rawBody?.['automationRun']) as Record<string, Object> | undefined;
  if (run && typeof run === 'object') {
    if (typeof run['name'] === 'string' && (run['name'] as string).trim()) {
      return (run['name'] as string).trim();
    }
    if (typeof run['title'] === 'string' && (run['title'] as string).trim()) {
      return (run['title'] as string).trim();
    }
  }
  const auto = (message?.['automation'] ?? rawBody?.['automation']) as Record<string, Object> | undefined;
  if (auto && typeof auto === 'object' && typeof auto['name'] === 'string' && (auto['name'] as string).trim()) {
    return (auto['name'] as string).trim();
  }
  if (typeof rawBody?.['automationName'] === 'string' && (rawBody['automationName'] as string).trim()) {
    return (rawBody['automationName'] as string).trim();
  }
  return '';
}

interface AutomationRunDetails {
  name: string;
  instructions: string;
  eventText: string;
  error: string;
}

function readAutomationDetails(
  message: Record<string, Object> | undefined,
  rawBody: Record<string, Object> | undefined,
  fallbackText: string = ''
): AutomationRunDetails {
  const name = readAutomationName(message, rawBody);
  const run = (message?.['automationRun'] ?? rawBody?.['automationRun']) as Record<string, Object> | undefined;
  const auto = (message?.['automation'] ?? rawBody?.['automation']) as Record<string, Object> | undefined;

  let instructions = '';
  if (run && typeof run === 'object') {
    for (const key of ['instructions', 'prompt', 'summary', 'task', 'description']) {
      if (typeof run[key] === 'string' && (run[key] as string).trim()) {
        instructions = (run[key] as string).trim();
        break;
      }
    }
  }
  if (!instructions && auto && typeof auto === 'object') {
    for (const key of ['instructions', 'prompt', 'description']) {
      if (typeof auto[key] === 'string' && (auto[key] as string).trim()) {
        instructions = (auto[key] as string).trim();
        break;
      }
    }
  }
  if (!instructions && fallbackText.trim()) {
    instructions = fallbackText.trim();
  }

  const eventParts: string[] = [];
  if (run && typeof run === 'object') {
    const ev = run['event'] as Record<string, Object> | undefined;
    if (ev && typeof ev === 'object') {
      if (typeof ev['text'] === 'string' && (ev['text'] as string).trim()) {
        eventParts.push((ev['text'] as string).trim());
      } else if (typeof ev['summary'] === 'string' && (ev['summary'] as string).trim()) {
        eventParts.push((ev['summary'] as string).trim());
      }
    }
    for (const key of ['triggerSummary', 'trigger', 'schedule', 'rrule']) {
      if (typeof run[key] === 'string' && (run[key] as string).trim()) {
        const val = (run[key] as string).trim();
        if (!eventParts.includes(val)) {
          eventParts.push(val);
        }
      }
    }
    const facts = run['facts'];
    if (Array.isArray(facts)) {
      for (let i = 0; i < (facts as Object[]).length; i++) {
        const f = (facts as Object[])[i];
        if (typeof f === 'string' && f.trim() && !eventParts.includes(f.trim())) {
          eventParts.push(f.trim());
        } else if (f && typeof f === 'object') {
          const rec = f as Record<string, Object>;
          const label = typeof rec['label'] === 'string' ? (rec['label'] as string).trim() : '';
          const val = typeof rec['value'] === 'string' ? (rec['value'] as string).trim() : '';
          const line = label && val ? `${label}: ${val}` : (val || label);
          if (line && !eventParts.includes(line)) {
            eventParts.push(line);
          }
        }
      }
    }
  }

  let error = '';
  if (run && typeof run === 'object') {
    for (const key of ['error', 'startError', 'notStartedReason', 'failureReason']) {
      if (typeof run[key] === 'string' && (run[key] as string).trim()) {
        error = (run[key] as string).trim();
        break;
      }
    }
  }

  return {
    name: name,
    instructions: instructions,
    eventText: eventParts.join(' · '),
    error: error
  };
}

function readRawTimestampField(
  rawEntry: Record<string, Object> | undefined,
  message: Record<string, Object> | undefined
): Object | undefined {
  if (message?.['timestamp'] !== undefined) {
    return message['timestamp'];
  }
  if (message?.['createdAt'] !== undefined) {
    return message['createdAt'];
  }
  if (rawEntry?.['createdAt'] !== undefined) {
    return rawEntry['createdAt'];
  }
  if (rawEntry?.['timestamp'] !== undefined) {
    return rawEntry['timestamp'];
  }
  return undefined;
}

interface CachedChatRow {
  entry?: Record<string, Object>;
  turnKey: string;
  running?: boolean;
  duration?: number;
  row: ChatRow;
}

// Each subscription replaces changed message objects, including same-id revisions.
export class ChatProjectionCache {
  rows: WeakMap<Object, CachedChatRow> = new WeakMap();
  private locale: string = '';
  private classifier?: RichMarkdownPredicate;

  prepare(locale: string, classifier: RichMarkdownPredicate): void {
    if (locale !== this.locale || classifier !== this.classifier) {
      this.rows = new WeakMap<Object, CachedChatRow>();
      this.locale = locale;
      this.classifier = classifier;
    }
  }
}

export interface ChatProjectionOptions {
  projectionCache?: ChatProjectionCache;
  needsRichMarkdown?: RichMarkdownPredicate;
  questionsCache?: SessionQuestionsCache;
}

function projectUncoveredJournalEntry(
  rawEntry: Record<string, Object>,
  order: number,
  richMarkdownCheck: RichMarkdownPredicate,
  clock?: Intl.DateTimeFormat
): OrderedChatRow | null {
  const itemId = typeof rawEntry['itemId'] === 'string' ? (rawEntry['itemId'] as string) : '';
  const body = rawEntry['body'] as Record<string, Object> | undefined;
  if (!itemId || !body || typeof body !== 'object') {
    return null;
  }
  const kind = typeof body['kind'] === 'string' ? (body['kind'] as string) : '';
  if (kind === 'bot-item-note') {
    const info = parseBotItemNoteBody(body);
    const rawTs = readRawTimestampField(rawEntry, undefined);
    return {
      order: order,
      row: {
        id: itemId,
        role: info.isOwnerComment ? 'user' : 'system',
        text: info.isOwnerComment ? info.commentText : info.summaryLine,
        timestampMs: parseTimestampMs(rawTs),
        hasRichContent: richMarkdownCheck(info.isOwnerComment ? info.commentText : info.summaryLine),
        botItemNote: info,
        messageCategory: 'item'
      }
    };
  }
  if (kind === 'agent-start') {
    const worker = body['worker'] as Record<string, Object> | undefined;
    const workerName = typeof worker?.['name'] === 'string' ? (worker['name'] as string) : '';
    const workerAgent = typeof worker?.['agent'] === 'string'
      ? (worker['agent'] as string)
      : (typeof body['agent'] === 'string' ? (body['agent'] as string) : '');
    const workerBotId = typeof worker?.['botId'] === 'string' ? (worker['botId'] as string) : '';
    const workerAvatar = typeof worker?.['avatar'] === 'string' ? (worker['avatar'] as string) : '';
    const host = typeof worker?.['host'] === 'string' ? (worker['host'] as string) : '';
    const relation = typeof worker?.['relation'] === 'string' ? (worker['relation'] as string) : 'worker';
    const dispatchId = typeof body['dispatchId'] === 'string' ? (body['dispatchId'] as string) : '';
    const task = typeof body['task'] === 'string' ? (body['task'] as string) : '';
    const rawTs = readRawTimestampField(rawEntry, undefined);
    const tsLabel = formatTimestampLabel(rawTs, clock);
    const senderInfo: ChatAgentSenderInfo = {
      name: workerName || workerAgent || t('application.chatTranscript.worker'),
      agent: workerAgent,
      relation: relation,
      host: host,
      isBot: worker?.['bot'] === true || workerBotId.length > 0,
      dispatchId: dispatchId
    };
    return {
      order: order,
      row: {
        id: itemId,
        role: 'assistant',
        text: task,
        timestampMs: parseTimestampMs(rawTs),
        timestampLabel: tsLabel || undefined,
        hasRichContent: richMarkdownCheck(task),
        agentFromName: senderInfo.name,
        agentSender: senderInfo,
        peerBotId: workerBotId || undefined,
        peerBotName: senderInfo.isBot ? senderInfo.name : undefined,
        peerBotAvatar: workerAvatar || undefined,
        peerHostLabel: host || undefined,
        taskHeading: t('application.chatTranscript.startedTask'),
        messageCategory: 'agent-mail'
      }
    };
  }
  if (kind === 'agent-handoff') {
    const agentObj = body['agent'] as Record<string, Object> | undefined;
    const targetName = typeof agentObj?.['name'] === 'string' ? (agentObj['name'] as string) : '';
    const targetAgent = typeof agentObj?.['agent'] === 'string' ? (agentObj['agent'] as string) : '';
    const targetBotId = typeof agentObj?.['botId'] === 'string' ? (agentObj['botId'] as string) : '';
    const targetAvatar = typeof agentObj?.['avatar'] === 'string' ? (agentObj['avatar'] as string) : '';
    const host = typeof agentObj?.['host'] === 'string' ? (agentObj['host'] as string) : '';
    const task = typeof body['task'] === 'string' ? (body['task'] as string) : '';
    const rawTs = readRawTimestampField(rawEntry, undefined);
    const tsLabel = formatTimestampLabel(rawTs, clock);
    const senderInfo: ChatAgentSenderInfo = {
      name: targetName || targetAgent || t('application.chatTranscript.agent'),
      agent: targetAgent,
      relation: 'handoff',
      host: host,
      isBot: agentObj?.['bot'] === true || targetBotId.length > 0,
      dispatchId: typeof body['launchId'] === 'string' ? (body['launchId'] as string) : ''
    };
    return {
      order: order,
      row: {
        id: itemId,
        role: 'assistant',
        text: task,
        timestampMs: parseTimestampMs(rawTs),
        timestampLabel: tsLabel || undefined,
        hasRichContent: richMarkdownCheck(task),
        agentFromName: senderInfo.name,
        agentSender: senderInfo,
        peerBotId: targetBotId || undefined,
        peerBotName: senderInfo.isBot ? senderInfo.name : undefined,
        peerBotAvatar: targetAvatar || undefined,
        peerHostLabel: host || undefined,
        taskHeading: task ? t('application.chatTranscript.task') : undefined,
        messageCategory: 'handoff'
      }
    };
  }
  if (kind === 'automation-saved') {
    const change = typeof body['change'] === 'string' ? (body['change'] as string) : 'updated';
    const auto = body['automation'] as Record<string, Object> | undefined;
    const name = typeof auto?.['name'] === 'string' ? (auto['name'] as string) : 'Automation';
    const prefix = change === 'created'
      ? t('application.chatTranscript.createdAutomation')
      : t('application.chatTranscript.updatedAutomation');
    const text = `${prefix}: ${name}`;
    const rawTs = readRawTimestampField(rawEntry, undefined);
    const tsLabel = formatTimestampLabel(rawTs, clock);
    return {
      order: order,
      row: {
        id: itemId,
        role: 'system',
        text: text,
        timestampMs: parseTimestampMs(rawTs),
        timestampLabel: tsLabel || undefined,
        automationName: name,
        messageCategory: 'automation'
      }
    };
  }
  if (kind === 'tool-added') {
    const toolObj = body['tool'] as Record<string, Object> | undefined;
    const toolName = typeof toolObj?.['name'] === 'string'
      ? (toolObj['name'] as string)
      : (typeof toolObj?.['kind'] === 'string' ? (toolObj['kind'] as string) : 'Tool');
    const toolParams: I18nParams = { 'toolName': toolName };
    return {
      order: order,
      row: {
        id: itemId,
        role: 'system',
        text: t('application.chatTranscript.addedTool', toolParams),
        timestampMs: parseTimestampMs(readRawTimestampField(rawEntry, undefined)),
        messageCategory: 'item'
      }
    };
  }
  if (kind === 'wait-ended') {
    const auto = body['automation'] as Record<string, Object> | undefined;
    const name = typeof auto?.['name'] === 'string' ? (auto['name'] as string) : 'Wait';
    const rawTs = readRawTimestampField(rawEntry, undefined);
    const tsLabel = formatTimestampLabel(rawTs, clock);
    const waitParams: I18nParams = { 'name': name };
    return {
      order: order,
      row: {
        id: itemId,
        role: 'system',
        text: t('application.chatTranscript.waitEnded', waitParams),
        timestampMs: parseTimestampMs(rawTs),
        timestampLabel: tsLabel || undefined,
        automationName: name,
        messageCategory: 'automation'
      }
    };
  }
  if (kind === 'automation-run-not-started') {
    const run = body['run'] as Record<string, Object> | undefined;
    const autoName = typeof run?.['automationName'] === 'string' ? (run['automationName'] as string) : 'Automation';
    const err = typeof body['error'] === 'string' ? (body['error'] as string) : '';
    const runParams: I18nParams = { 'autoName': autoName };
    const text = err ? `${autoName}: ${err}` : t('application.chatTranscript.runFailed', runParams);
    return {
      order: order,
      row: {
        id: itemId,
        role: 'system',
        text: text,
        timestampMs: parseTimestampMs(readRawTimestampField(rawEntry, undefined)),
        messageCategory: 'error'
      }
    };
  }
  return null;
}

export async function readChat(
  client: DirectTransport,
  session: SessionTab,
  options?: ChatProjectionOptions
): Promise<ChatPage> {
  const params: Record<string, Object> = {
    'agent': session.agent,
    'sessionId': session.providerId,
    'limit': 80
  };
  if (session.transcriptPath) {
    params['transcriptPath'] = session.transcriptPath;
  }
  const structured = !session.terminal;
  const history: Record<string, Object> = {
    'sessionId': session.providerId,
    'direction': 'tail',
    'limit': 80
  };
  const result = readResult(
    await client.request(
      structured ? 'agentSession.history' : 'nativeChat.readSession',
      structured ? history : params
    )
  );
  const page = result['page'] as Record<string, Object>;
  if (structured && page?.['sessionId'] !== session.providerId) {
    throw new Error(t('application.chatTranscript.conversationMismatch'));
  }
  const entries = structured ? page['items'] : result['messages'];
  const fence = structured && typeof page['fence'] === 'number' ? (page['fence'] as number) : -1;
  if (!Array.isArray(entries)) {
    throw new Error(t('application.chatTranscript.missingHistory'));
  }
  const approvals = structured ? approvalCards(page) : [];
  const questions = structured ? questionCards(page) : [];
  return projectChatPageFromEntries(structured, entries as Object[], fence, session, approvals, questions, options);
}

export function projectChatPageFromEntries(
  structured: boolean,
  entries: Object[],
  fence: number,
  session: SessionTab,
  approvals: ApprovalCard[] = [],
  questions: QuestionCard[] = [],
  options?: ChatProjectionOptions
): ChatPage {
  const richMarkdownCheck: RichMarkdownPredicate = options?.needsRichMarkdown ?? activeRichMarkdownClassifier;
  const questionsCache: SessionQuestionsCache = options?.questionsCache ?? defaultSessionQuestionsCache;
  const rows: ChatRow[] = [];
  const turns = new ChatTurnIndex();
  const orderedRows: OrderedChatRow[] = [];
  const clock = createClockFormatter();
  const cache = clock ? options?.projectionCache : undefined;
  cache?.prepare(getHarmonyLocale() + '/' + clock?.resolvedOptions().timeZone, richMarkdownCheck);
  if (structured) {
    for (let idx = 0; idx < (entries as Object[]).length; idx++) {
      const rawEntry = (entries as Record<string, Object>[])[idx];
      const itemId = rawEntry['itemId'];
      const body = rawEntry['body'] as Record<string, Object> | undefined;
      if (typeof itemId === 'string' && body) {
        turns.record(itemId, rawEntry, body);
        const seq = typeof rawEntry['sequence'] === 'number' ? (rawEntry['sequence'] as number) : idx;
        const seqIdx = typeof rawEntry['sequenceIndex'] === 'number' ? (rawEntry['sequenceIndex'] as number) : 0;
        const extra = projectUncoveredJournalEntry(rawEntry, seq * 1000 + seqIdx, richMarkdownCheck, clock);
        if (extra) {
          orderedRows.push(extra);
        }
      }
    }
  }
  for (const extra of orderedRows) {
    const id = extra.row.id;
    const baseId = id.endsWith(':reasoning') ? id.slice(0, -':reasoning'.length) : id;
    applyTurn(extra.row, turns, turns.keyFor(id, baseId));
  }
  const messages = structured
    ? projectStructuredItemsToNativeChat(entries)
    : (entries as Record<string, Object>[]);
  for (let mIdx = 0; mIdx < messages.length; mIdx++) {
    const message = messages[mIdx];
    const rawId = message?.['id'];
    if (!message || typeof rawId !== 'string') {
      continue;
    }
    const id: string = rawId as string;
    if (isChatTaskListControlFrame(message as object)) {
      continue;
    }
    const baseId = id.endsWith(':reasoning') ? id.slice(0, -':reasoning'.length) : id;
    const rawEntry = turns.entries.get(id) ?? turns.entries.get(baseId);
    const rawBody = rawEntry?.['body'] as Record<string, Object> | undefined;
    const pos = message['journalPosition'] as Record<string, Object> | undefined;
    const seqNum = typeof pos?.['sequence'] === 'number'
      ? (pos['sequence'] as number)
      : (typeof rawEntry?.['sequence'] === 'number' ? (rawEntry['sequence'] as number) : mIdx);
    const seqIdx = typeof pos?.['index'] === 'number'
      ? (pos['index'] as number)
      : (typeof rawEntry?.['sequenceIndex'] === 'number' ? (rawEntry['sequenceIndex'] as number) : 0);
    const order = seqNum * 1000 + seqIdx + (id.endsWith(':reasoning') ? 0 : 1);
    const turnKey = turns.keyFor(id, baseId);
    const meta = turns.metadata.get(turnKey);
    const hit = cache?.rows.get(message);
    if (hit && hit.entry === rawEntry && hit.turnKey === turnKey &&
      hit.running === meta?.isRunning && hit.duration === meta?.durationMs) {
      orderedRows.push({ order, row: hit.row });
      continue;
    }
    const projected = projectMessage(message, id, rawEntry, rawBody, order, richMarkdownCheck, clock);
    if (projected) {
      applyTurn(projected.row, turns, turnKey);
      orderedRows.push(projected);
      cache?.rows.set(message, {
        entry: rawEntry, turnKey, running: meta?.isRunning, duration: meta?.durationMs, row: projected.row
      });
    }
  }
  orderedRows.sort((a: OrderedChatRow, b: OrderedChatRow) => a.order - b.order);
  for (const item of orderedRows) {
    rows.push(item.row);
  }
  if (session.providerId) {
    questionsCache.set(session.providerId, questions);
  }
  return { rows, fence, approvals, questions, runningTurnId: turns.runningTurnId || undefined };
}

function applyTurn(row: ChatRow, turns: ChatTurnIndex, key: string): void {
  if (!key) {
    return;
  }
  row.turnKey = key;
  const meta = turns.metadata.get(key);
  if (meta?.isRunning) {
    row.turnIsRunning = true;
  }
  if (meta && meta.durationMs > 0) {
    row.turnRecordDurationMs = meta.durationMs;
  }
  if (meta && meta.startedAtMs > 0) {
    row.turnStartedAtMs = meta.startedAtMs;
  }
  if (meta && meta.completedAtMs > 0) {
    row.turnCompletedAtMs = meta.completedAtMs;
  }
  if (meta && meta.hasExplicitDuration) {
    row.turnHasExplicitDuration = true;
  }
}

function projectMessage(
  message: Record<string, Object>,
  id: string,
  rawEntry: Record<string, Object> | undefined,
  rawBody: Record<string, Object> | undefined,
  order: number,
  richMarkdownCheck: RichMarkdownPredicate,
  clock?: Intl.DateTimeFormat
): OrderedChatRow | null {
  const role = typeof message['role'] === 'string' ? (message['role'] as string) : 'assistant';
  const agentSender = extractAgentSender(message, rawBody);
  const agentFromName = extractSenderName(message, agentSender);
  const askerLabel = extractAskerLabel(message, rawBody);
  const subagentOwner = typeof message['agentId'] === 'string'
    ? (message['agentId'] as string)
    : (typeof rawEntry?.['agentId'] === 'string' ? (rawEntry['agentId'] as string) : '');
  const rawTimestamp = readRawTimestampField(rawEntry, message) ?? readRawTimestampField(rawBody, undefined);
  const timestamp =
    typeof message['timestamp'] === 'string'
      ? (message['timestamp'] as string)
      : typeof message['createdAt'] === 'string'
        ? (message['createdAt'] as string)
        : undefined;
  const timestampMs = parseTimestampMs(rawTimestamp);
  if (!Array.isArray(message['blocks'])) {
    const caption =
      message['title'] || message['name'] || message['path'] || message['description'];
    if (typeof caption === 'string') {
      const fallbackCategory = classifyMessageCategory(
        'system',
        rawBody,
        message,
        [],
        false,
        caption,
        agentSender,
        0
      );
      return {
        order: order,
        row: {
          id,
          role: 'system',
          text: caption,
          timestamp,
          timestampMs,
          hasRichContent: richMarkdownCheck(caption),
          messageCategory: fallbackCategory,
          categoryDetail: readRawCategoryDetail(fallbackCategory, rawBody) || undefined
        }
      };
    }
    return null;
  }
  const blocks = message['blocks'] as Record<string, Object>[];
  const pairing = pairNativeChatToolResults(blocks as Record<string, object>[]);
  const parts: string[] = [];
  const tools: ChatToolItem[] = [];
  const subagents: ChatSubagentEntry[] = [];
  const backgroundTasks: ChatBackgroundTaskItem[] = [];
  let botItemNote: ChatBotItemNoteInfo | undefined = undefined;
  for (const block of blocks) {
    const blockType = typeof block['type'] === 'string' ? (block['type'] as string) : '';
    if (blockType === 'tool-call') {
      const toolName = typeof block['name'] === 'string' ? (block['name'] as string) : 'Tool';
      const callId = typeof block['callId'] === 'string' ? (block['callId'] as string) : '';
      const state = typeof block['state'] === 'string' ? (block['state'] as string) : 'completed';
      const endedAs = typeof block['endedAs'] === 'string' ? (block['endedAs'] as string) : '';
      const durationMs = typeof block['durationMs'] === 'number' ? (block['durationMs'] as number) : 0;
      const parsedInput = summarizeToolInput(block['input']);
      const summaryFallback = typeof block['summary'] === 'string' ? (block['summary'] as string) : '';
      const taskList = normalizeChatTaskList(toolName, block['input'] as object | string | undefined);
      const category: ChatToolCategory = taskList
        ? 'todoList'
        : classifyToolCategory(toolName, block['input'], block['mcpIdentity']);
      const pairedResult = pairing.resultByCall.get(block as Record<string, object>);
      const rawPairedOutput = pairedResult && typeof pairedResult['output'] === 'string'
        ? (pairedResult['output'] as string)
        : '';
      const output = rawPairedOutput ? truncateToolDetail(rawPairedOutput) : '';
      const pairedError = pairedResult ? (pairedResult['isError'] as Object | undefined) : undefined;
      const resultIsError = pairedError === true;
      const taskSummary = taskList ? `${taskList.completedCount}/${taskList.tasks.length}` : '';
      tools.push({
        callId: callId,
        name: toolName,
        category: category,
        summary: parsedInput.summary || summaryFallback || taskSummary,
        inputDetail: parsedInput.detail,
        output: output,
        state: state,
        endedAs: endedAs,
        isError: state === 'failed' || resultIsError,
        durationMs: durationMs,
        taskList: taskList ?? undefined
      });
      continue;
    }
    if (blockType === 'tool-result') {
      if (pairing.pairedResults.has(block as Record<string, object>)) {
        continue;
      }
      const rawOutput = typeof block['output'] === 'string' ? (block['output'] as string) : '';
      const output = rawOutput ? truncateToolDetail(rawOutput) : '';
      if (output) {
        parts.push('```\n' + output + '\n```');
      }
      continue;
    }
    if (blockType === 'subagent-group') {
      const groupAgents = block['agents'];
      if (Array.isArray(groupAgents)) {
        for (const agentEntry of groupAgents as Record<string, Object>[]) {
          if (agentEntry && typeof agentEntry === 'object') {
            subagents.push(parseSubagentEntry(agentEntry));
          }
        }
      }
      continue;
    }
    if (blockType === 'subagent') {
      subagents.push(parseSubagentEntry(block));
      continue;
    }
    if (blockType === 'background-task') {
      backgroundTasks.push(parseBackgroundTaskBlock(block));
      continue;
    }
    if (block['botItemNote'] && typeof block['botItemNote'] === 'object') {
      botItemNote = parseBotItemNoteBody(block['botItemNote'] as Record<string, Object>);
    }
    const formatted = formatProseBlock(block);
    if (formatted) {
      parts.push(formatted);
    }
  }
  const rawText = parts.join('\n\n');
  if (
    role === 'system' &&
    tools.length === 0 &&
    subagents.length === 0 &&
    backgroundTasks.length === 0 &&
    botItemNote === undefined &&
    rawText.trim() === 'orca · reply-boundary'
  ) {
    return null;
  }
  const preliminaryCategory = classifyMessageCategory(
    role,
    rawBody,
    message,
    blocks,
    false,
    rawText,
    agentSender,
    subagents.length
  );
  const cleaned: CleanedBotText = cleanBotText(
    rawText,
    role,
    preliminaryCategory === 'automation',
    tools.length > 0 || botItemNote !== undefined || subagents.length > 0 || backgroundTasks.length > 0
  );
  const messageCategory = classifyMessageCategory(
    role,
    rawBody,
    message,
    blocks,
    cleaned.quietOnly,
    cleaned.text,
    agentSender,
    subagents.length
  );
  const categoryDetail = readRawCategoryDetail(messageCategory, rawBody);
  const autoDetails: AutomationRunDetails = messageCategory === 'automation'
    ? readAutomationDetails(message, rawBody, cleaned.text)
    : { name: readAutomationName(message, rawBody), instructions: '', eventText: '', error: '' };
  const timestampLabel = formatTimestampLabel(timestamp ?? readRawTimestampField(rawBody, message), clock);
  const rawFrom = (message['from'] ?? rawBody?.['from'] ?? rawBody?.['sender']) as Record<string, Object> | undefined;
  const peerBotId = rawFrom && typeof rawFrom['botId'] === 'string' ? (rawFrom['botId'] as string) : '';
  const peerBotAvatar = rawFrom && typeof rawFrom['avatar'] === 'string' ? (rawFrom['avatar'] as string) : '';
  const peerBotName = agentSender?.isBot ? agentSender.name : (peerBotId ? (agentFromName || '') : '');
  const peerHostLabel = agentSender?.host ||
    (rawFrom && typeof rawFrom['host'] === 'string' ? (rawFrom['host'] as string) : '') ||
    (rawFrom && typeof rawFrom['hostName'] === 'string' ? (rawFrom['hostName'] as string) : '') ||
    (rawFrom && typeof rawFrom['desktopName'] === 'string' ? (rawFrom['desktopName'] as string) : '');

  let turnDurationMs = 0;
  if (typeof message['durationMs'] === 'number' && (message['durationMs'] as number) > 0) {
    turnDurationMs = message['durationMs'] as number;
  } else if (typeof rawBody?.['durationMs'] === 'number' && (rawBody['durationMs'] as number) > 0) {
    turnDurationMs = rawBody['durationMs'] as number;
  } else if (tools.length > 0) {
    for (let t = 0; t < tools.length; t++) {
      if (tools[t].durationMs > 0) {
        turnDurationMs += tools[t].durationMs;
      }
    }
  }

  const rawDelivery = (message['delivery'] ?? rawBody?.['delivery']) as Record<string, Object> | undefined;
  const deliveryFailed =
    rawBody?.['deliveryFailed'] === true ||
    rawBody?.['delivered'] === false ||
    rawDelivery?.['failed'] === true ||
    rawDelivery?.['status'] === 'failed' ||
    (rawBody?.['kind'] === 'client-ask' && !rawBody?.['messageId']);
  const deliveryFailureReason = deliveryFailed
    ? (
      (typeof rawBody?.['deliveryFailureReason'] === 'string' ? (rawBody['deliveryFailureReason'] as string) : '') ||
      (typeof rawDelivery?.['reason'] === 'string' ? (rawDelivery['reason'] as string) : '') ||
      (typeof rawBody?.['error'] === 'string' ? (rawBody['error'] as string) : '') ||
      t('application.chatTranscript.notConnected')
    )
    : '';

  const rawMerged = (message['mergedEvents'] ?? rawBody?.['mergedEvents']) as Object[] | undefined;
  const mergedUpdateCount = Array.isArray(rawMerged) && rawMerged.length > 1 ? rawMerged.length : 0;
  const taskHeading =
    (typeof rawBody?.['taskHeading'] === 'string' ? (rawBody['taskHeading'] as string) : '') ||
    (rawBody?.['kind'] === 'agent-start'
      ? t('application.chatTranscript.startedTask')
      : (typeof message['taskTitle'] === 'string' ? t('application.chatTranscript.task') : ''));

  const effectiveRole = agentSender && role === 'user' ? 'assistant' : role;
  if (
    cleaned.text.length > 0 ||
    tools.length > 0 ||
    subagents.length > 0 ||
    backgroundTasks.length > 0 ||
    botItemNote !== undefined ||
    cleaned.quietOnly ||
    deliveryFailed ||
    (messageCategory === 'automation' && (autoDetails.name.length > 0 || autoDetails.instructions.length > 0 || autoDetails.eventText.length > 0 || autoDetails.error.length > 0))
  ) {
    return {
      order: order,
      row: {
        id,
        role: effectiveRole,
        text: cleaned.text,
        timestamp,
        timestampMs,
        timestampLabel: timestampLabel || undefined,
        hasRichContent: richMarkdownCheck(cleaned.text),
        tools: tools.length > 0 ? tools : undefined,
        agentFromName: agentFromName || undefined,
        agentSender: agentSender,
        askerLabel: askerLabel || undefined,
        subagentOwner: subagentOwner || undefined,
        subagents: subagents.length > 0 ? subagents : undefined,
        backgroundTasks: backgroundTasks.length > 0 ? backgroundTasks : undefined,
        botItemNote: botItemNote,
        isQuietNothingToReport: cleaned.nothingToReport && tools.length === 0 ? true : undefined,
        messageCategory: messageCategory,
        categoryDetail: categoryDetail || undefined,
        automationName: autoDetails.name || undefined,
        automationInstructions: autoDetails.instructions || undefined,
        automationEventText: autoDetails.eventText || undefined,
        automationError: autoDetails.error || undefined,
        peerBotId: peerBotId || undefined,
        peerBotName: peerBotName || undefined,
        peerBotAvatar: peerBotAvatar || undefined,
        peerHostLabel: peerHostLabel || undefined,
        turnDurationMs: turnDurationMs > 0 ? turnDurationMs : undefined,
        deliveryFailed: deliveryFailed ? true : undefined,
        deliveryFailureReason: deliveryFailureReason || undefined,
        mergedUpdateCount: mergedUpdateCount > 0 ? mergedUpdateCount : undefined,
        taskHeading: taskHeading || undefined,
        turnIsRunning: role === 'reasoning' && rawBody?.['state'] === 'running' ? true : undefined
      }
    };
  }
  return null;
}

export interface UploadedSessionAttachment {
  path: string;
  name: string;
  byteLength: number;
  previewUri: string;
  isImage: boolean;
}

export function formatSessionFileReference(filePath: string): string {
  if (!/[\s@]/.test(filePath) && !/^["']/.test(filePath)) {
    return `@${filePath}`;
  }
  if (!filePath.includes('"')) {
    return `@"${filePath}"`;
  }
  return `@'${filePath}'`;
}

export async function uploadSessionAttachment(
  client: DirectTransport,
  sessionId: string,
  name: string,
  base64: string,
  previewUri: string,
  isImage: boolean
): Promise<UploadedSessionAttachment> {
  const byteLength = base64DecodedByteLength(base64);
  if (byteLength > AGENT_SESSION_ATTACHMENT_MAX_BYTES) {
    throw new Error(`Attachment "${name}" exceeds max size`);
  }
  const startParams: Record<string, Object> = {
    'sessionId': sessionId,
    'name': name,
    'byteLength': byteLength
  };
  const startRes = readResult(await client.request('agentSessionAttachment.uploadStart', startParams));
  const uploadId = typeof startRes['uploadId'] === 'string' ? (startRes['uploadId'] as string) : '';
  if (!uploadId) {
    throw new Error('Missing attachment uploadId');
  }
  try {
    const chunks = attachmentUploadChunks(base64);
    for (let i = 0; i < chunks.length; i++) {
      const appendParams: Record<string, Object> = {
        'uploadId': uploadId,
        'offset': chunks[i].offset,
        'contentBase64': chunks[i].contentBase64
      };
      readResult(await client.request('agentSessionAttachment.uploadAppend', appendParams));
    }
    const commitParams: Record<string, Object> = { 'uploadId': uploadId };
    const commitRes = readResult(await client.request('agentSessionAttachment.uploadCommit', commitParams));
    const committedPath = typeof commitRes['path'] === 'string' ? (commitRes['path'] as string) : '';
    if (!committedPath) {
      throw new Error('Missing committed attachment path');
    }
    return {
      path: committedPath,
      name: typeof commitRes['name'] === 'string' ? (commitRes['name'] as string) : name,
      byteLength: typeof commitRes['byteLength'] === 'number' ? (commitRes['byteLength'] as number) : byteLength,
      previewUri,
      isImage
    };
  } catch (err) {
    const abortParams: Record<string, Object> = { 'uploadId': uploadId };
    await client.request('agentSessionAttachment.uploadAbort', abortParams).catch(() => {});
    if (err instanceof Error) {
      throw err;
    }
    throw new Error(String(err));
  }
}

export async function sendChat(
  client: DirectTransport,
  sessionId: string,
  fence: number,
  text: string,
  attachments: UploadedSessionAttachment[] = []
): Promise<SendOutcome> {
  const imageRefs: MessageAttachmentRef[] = [];
  const fileRefs: string[] = [];
  for (let i = 0; i < attachments.length; i++) {
    const item = attachments[i];
    if (item.isImage) {
      imageRefs.push({ path: item.path, previewUri: item.previewUri });
    } else {
      fileRefs.push(formatSessionFileReference(item.path));
    }
  }
  const effectiveText = fileRefs.length > 0
    ? (text.trim().length > 0 ? `${text.trimEnd()}\n${fileRefs.join(' ')}` : fileRefs.join(' '))
    : text;
  if (fence < 0 || (!effectiveText.trim() && imageRefs.length === 0)) {
    return 'rejected';
  }
  try {
    const params = messageRequest(sessionId, fence, effectiveText, util.generateRandomUUID(), imageRefs);
    return messageOutcome(await client.request('agentSession.send', params));
  } catch {
    return 'unknown';
  }
}

export async function cancelChatTurn(
  client: DirectTransport,
  sessionId: string,
  fence: number,
  turnId?: string
): Promise<SendOutcome> {
  if (fence < 0 || !sessionId) {
    return 'rejected';
  }
  try {
    const params = cancelRequest(sessionId, fence, util.generateRandomUUID(), turnId || undefined);
    return cancelOutcome(await client.request('agentSession.cancel', params));
  } catch {
    return 'unknown';
  }
}

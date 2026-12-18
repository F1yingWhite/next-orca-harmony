import { ChatMessageCategory, ChatRow, ChatToolItem } from '../../application/chat-transcript';

export type ChatTimelineEntryKind = 'row' | 'turnSummary' | 'toolRun';

@ObservedV2
export class ToolRunLiveState {
  @Trace tools: ChatToolItem[] = [];
  @Trace thoughts: string[] = [];
  @Trace live: boolean = false;
  @Trace revision: number = 0;

  constructor(tools: ChatToolItem[] = [], thoughts: string[] = [], live: boolean = false) {
    this.tools = tools;
    this.thoughts = thoughts;
    this.live = live;
  }

  sync(nextTools: ChatToolItem[], nextThoughts: string[], nextLive: boolean): void {
    if (
      this.live === nextLive &&
      stringArraysEqual(this.thoughts, nextThoughts) &&
      toolItemsEqual(this.tools, nextTools)
    ) {
      return;
    }
    this.tools = nextTools;
    this.thoughts = nextThoughts;
    this.live = nextLive;
    this.revision++;
  }
}

export interface ChatTimelineEntry {
  kind: ChatTimelineEntryKind;
  entryKey: string;
  turnKey: string;
  row?: ChatRow;
  tools?: ChatToolItem[];
  thoughts?: string[];
  toolRunLive?: boolean;
  toolRunState?: ToolRunLiveState;
  senderKey?: string;
  agentFromName?: string;
  subagentOwner?: string;
  messageCategory?: ChatMessageCategory;
  hideInlineWorkParts: boolean;
  suppressInlineWorkSummary: boolean;
  expanded: boolean;
  durationMs: number;
  toolCount: number;
  intermediateStepCount: number;
  isFirstUnread: boolean;
  showSenderHeader: boolean;
  isContinuation: boolean;
  timestampMs?: number;
}

export interface TurnCollapseOptions {
  isBotSession: boolean;
  isSessionWorking: boolean;
  expandedTurnKeys: ReadonlySet<string>;
  alwaysShowFullMessages: boolean;
  firstUnreadRowId?: string;
  groupTimeGapMs?: number;
}

const DEFAULT_GROUP_TIME_GAP_MS = 5 * 60 * 1000;

interface TurnSegment {
  turnKey: string;
  isUserOnly: boolean;
  userRow?: ChatRow;
  rows: ChatRow[];
}

const MAX_TRACKED_CHATS = 64;
const MAX_TRACKED_TOOL_RUNS = 128;
const fullMessageChats: Set<string> = new Set();
const expandedTurnsByChat: Map<string, Set<string>> = new Map();
const expandedToolRuns: Set<string> = new Set();
const expandedToolItemsByRun: Map<string, Set<string>> = new Map();
const toolRunLiveStateByKey: Map<string, ToolRunLiveState> = new Map();

function stringArraysEqual(a: string[], b: string[]): boolean {
  if (a === b) {
    return true;
  }
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) {
      return false;
    }
  }
  return true;
}

function toolItemsEqual(a: ChatToolItem[], b: ChatToolItem[]): boolean {
  if (a === b) {
    return true;
  }
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    if (
      a[i].callId !== b[i].callId ||
      a[i].name !== b[i].name ||
      a[i].state !== b[i].state ||
      a[i].summary !== b[i].summary ||
      a[i].isError !== b[i].isError ||
      a[i].durationMs !== b[i].durationMs ||
      a[i].output !== b[i].output ||
      a[i].inputDetail !== b[i].inputDetail
    ) {
      return false;
    }
  }
  return true;
}

function syncToolRunLiveState(
  runKey: string,
  tools: ChatToolItem[],
  thoughts: string[],
  live: boolean
): ToolRunLiveState {
  const existing = toolRunLiveStateByKey.get(runKey);
  if (existing) {
    existing.sync(tools, thoughts, live);
    return existing;
  }
  if (toolRunLiveStateByKey.size >= MAX_TRACKED_TOOL_RUNS) {
    const oldest = toolRunLiveStateByKey.keys().next().value as string | undefined;
    if (oldest !== undefined) {
      toolRunLiveStateByKey.delete(oldest);
    }
  }
  const created = new ToolRunLiveState(tools, thoughts, live);
  toolRunLiveStateByKey.set(runKey, created);
  return created;
}

export function isToolRunExpanded(runKey: string): boolean {
  return runKey.length > 0 && expandedToolRuns.has(runKey);
}

export function setToolRunExpanded(runKey: string, expanded: boolean): void {
  if (!runKey) {
    return;
  }
  if (expanded) {
    if (expandedToolRuns.size >= MAX_TRACKED_TOOL_RUNS && !expandedToolRuns.has(runKey)) {
      const oldest = expandedToolRuns.values().next().value as string | undefined;
      if (oldest !== undefined) {
        expandedToolRuns.delete(oldest);
      }
    }
    expandedToolRuns.add(runKey);
  } else {
    expandedToolRuns.delete(runKey);
  }
}

export function getExpandedToolItemKeys(runKey: string): string[] {
  if (!runKey) {
    return [];
  }
  const set = expandedToolItemsByRun.get(runKey);
  return set ? Array.from(set) : [];
}

export function toggleExpandedToolItemKey(runKey: string, itemKey: string): string[] {
  if (!runKey || !itemKey) {
    return [];
  }
  let set = expandedToolItemsByRun.get(runKey);
  if (!set) {
    if (expandedToolItemsByRun.size >= MAX_TRACKED_TOOL_RUNS) {
      const oldest = expandedToolItemsByRun.keys().next().value as string | undefined;
      if (oldest !== undefined) {
        expandedToolItemsByRun.delete(oldest);
      }
    }
    set = new Set<string>();
    expandedToolItemsByRun.set(runKey, set);
  }
  if (set.has(itemKey)) {
    set.delete(itemKey);
  } else {
    set.add(itemKey);
  }
  return Array.from(set);
}

function touchChatSlot(chatKey: string): Set<string> {
  let existing = expandedTurnsByChat.get(chatKey);
  if (existing) {
    expandedTurnsByChat.delete(chatKey);
    expandedTurnsByChat.set(chatKey, existing);
    return existing;
  }
  if (expandedTurnsByChat.size >= MAX_TRACKED_CHATS) {
    const oldest = expandedTurnsByChat.keys().next().value as string | undefined;
    if (oldest !== undefined) {
      expandedTurnsByChat.delete(oldest);
    }
  }
  existing = new Set<string>();
  expandedTurnsByChat.set(chatKey, existing);
  return existing;
}

export function getAlwaysShowFullMessages(chatKey: string): boolean {
  if (!chatKey) {
    return false;
  }
  return fullMessageChats.has(chatKey);
}

export function setAlwaysShowFullMessages(chatKey: string, enabled: boolean): void {
  if (!chatKey) {
    return;
  }
  if (enabled) {
    if (fullMessageChats.size >= MAX_TRACKED_CHATS && !fullMessageChats.has(chatKey)) {
      const oldest = fullMessageChats.values().next().value as string | undefined;
      if (oldest !== undefined) {
        fullMessageChats.delete(oldest);
      }
    }
    fullMessageChats.add(chatKey);
  } else {
    fullMessageChats.delete(chatKey);
  }
}

export function getExpandedTurnKeys(chatKey: string): string[] {
  if (!chatKey) {
    return [];
  }
  const set = expandedTurnsByChat.get(chatKey);
  return set ? Array.from(set) : [];
}

export function toggleExpandedTurnKey(chatKey: string, turnKey: string): string[] {
  if (!turnKey) {
    return getExpandedTurnKeys(chatKey);
  }
  const set = chatKey ? touchChatSlot(chatKey) : new Set<string>();
  if (set.has(turnKey)) {
    set.delete(turnKey);
  } else {
    set.add(turnKey);
  }
  return Array.from(set);
}

export function isAlwaysVisibleAttentionRow(row: ChatRow): boolean {
  if (row.deliveryFailed === true) {
    return true;
  }
  if (row.automationError && row.automationError.length > 0) {
    return true;
  }
  const cat = row.messageCategory;
  return (
    cat === 'approval' ||
    cat === 'question' ||
    cat === 'error' ||
    cat === 'warning' ||
    cat === 'plan' ||
    cat === 'compaction'
  );
}

function isFinalConclusionCandidate(row: ChatRow): boolean {
  if (row.role !== 'assistant') {
    return false;
  }
  if (row.agentSender && (row.messageCategory === 'agent-mail' || row.messageCategory === 'handoff')) {
    return false;
  }
  if (isAlwaysVisibleAttentionRow(row)) {
    return false;
  }
  return row.text.trim().length > 0 || row.isQuietNothingToReport === true;
}

function rowHasRenderableWork(row: ChatRow, isBotSession: boolean): boolean {
  if (row.tools && row.tools.length > 0) {
    return true;
  }
  if (row.subagents && row.subagents.length > 0) {
    return true;
  }
  if (row.backgroundTasks && row.backgroundTasks.length > 0) {
    return true;
  }
  return !isBotSession && row.role === 'reasoning';
}

function rowHasInlineWorkParts(row: ChatRow): boolean {
  return Boolean(
    (row.tools && row.tools.length > 0) ||
    (row.subagents && row.subagents.length > 0) ||
    (row.backgroundTasks && row.backgroundTasks.length > 0)
  );
}

function isRowRunning(row: ChatRow): boolean {
  if (row.turnIsRunning === true || row.pending === true) {
    return true;
  }
  if (row.tools) {
    for (let i = 0; i < row.tools.length; i++) {
      if (row.tools[i].state === 'running') {
        return true;
      }
    }
  }
  if (row.subagents) {
    for (let i = 0; i < row.subagents.length; i++) {
      if (row.subagents[i].state === 'working') {
        return true;
      }
    }
  }
  return false;
}

function findFinalConclusionIndex(groupRows: ChatRow[], isBotSession: boolean): number {
  let candidateIdx = -1;
  for (let i = groupRows.length - 1; i >= 0; i--) {
    if (isFinalConclusionCandidate(groupRows[i])) {
      candidateIdx = i;
      break;
    }
  }
  if (candidateIdx < 0) {
    return -1;
  }
  for (let j = candidateIdx + 1; j < groupRows.length; j++) {
    const trailing = groupRows[j];
    // Background task lifecycle notices arriving after the final reply don't invalidate the conclusion.
    if (trailing.role === 'system' && trailing.backgroundTasks && trailing.backgroundTasks.length > 0) {
      continue;
    }
    if (rowHasRenderableWork(trailing, isBotSession)) {
      return -1;
    }
  }
  return candidateIdx;
}

function computeTurnDurationMs(groupRows: ChatRow[], nextUserTimestampMs: number): number {
  let recordMax = 0;
  let hasExplicit = false;
  let startedAtMs = 0;
  let completedAtMs = 0;
  let lastAgentRowTs = 0;
  let rowMax = 0;
  let toolSum = 0;
  for (let i = 0; i < groupRows.length; i++) {
    const row = groupRows[i];
    if ((row.turnRecordDurationMs ?? 0) > recordMax) {
      recordMax = row.turnRecordDurationMs ?? 0;
    }
    if (row.turnHasExplicitDuration) {
      hasExplicit = true;
    }
    if ((row.turnStartedAtMs ?? 0) > 0 && (startedAtMs === 0 || (row.turnStartedAtMs ?? 0) < startedAtMs)) {
      startedAtMs = row.turnStartedAtMs ?? 0;
    }
    if ((row.turnCompletedAtMs ?? 0) > completedAtMs) {
      completedAtMs = row.turnCompletedAtMs ?? 0;
    }
    const rowTs = row.timestampMs ?? 0;
    const beforeNextUser = nextUserTimestampMs <= 0 || rowTs < nextUserTimestampMs;
    if (row.role !== 'system' && row.role !== 'user' && beforeNextUser && rowTs > lastAgentRowTs) {
      lastAgentRowTs = rowTs;
    }
    if ((row.turnDurationMs ?? 0) > rowMax) {
      rowMax = row.turnDurationMs ?? 0;
    }
    if (row.tools) {
      for (let tIdx = 0; tIdx < row.tools.length; tIdx++) {
        if (row.tools[tIdx].durationMs > 0) {
          toolSum += row.tools[tIdx].durationMs;
        }
      }
    }
  }
  if (recordMax > 0) {
    // Some ACP/Antigravity turns stay open until the user's next prompt forces them closed;
    // avoid counting idle wait time between turns when completedAt lands right on the next prompt.
    if (
      !hasExplicit &&
      startedAtMs > 0 &&
      completedAtMs > startedAtMs &&
      lastAgentRowTs > startedAtMs &&
      nextUserTimestampMs > 0 &&
      completedAtMs >= nextUserTimestampMs - 5000 &&
      completedAtMs - lastAgentRowTs > 10000
    ) {
      return Math.min(recordMax, Math.max(1000, lastAgentRowTs - startedAtMs, rowMax, toolSum));
    }
    return recordMax;
  }
  if (rowMax > 0) {
    return rowMax;
  }
  return toolSum;
}

function makeRowEntry(
  row: ChatRow,
  fallbackIndex: number,
  turnKey: string,
  hideInlineWorkParts: boolean,
  suppressInlineWorkSummary: boolean,
  firstUnreadRowId: string
): ChatTimelineEntry {
  return {
    kind: 'row',
    entryKey: row.id || `${fallbackIndex}:${row.role}`,
    turnKey: turnKey,
    row: row,
    hideInlineWorkParts: hideInlineWorkParts,
    suppressInlineWorkSummary: suppressInlineWorkSummary,
    expanded: false,
    durationMs: 0,
    toolCount: 0,
    intermediateStepCount: 0,
    isFirstUnread: Boolean(firstUnreadRowId && row.id === firstUnreadRowId),
    showSenderHeader: true,
    isContinuation: false,
    timestampMs: row.timestampMs
  };
}

function isMergeableToolOnlyRow(row: ChatRow): boolean {
  if (row.role !== 'assistant') {
    return false;
  }
  if (row.text.trim().length > 0 || row.isQuietNothingToReport === true) {
    return false;
  }
  if (isAlwaysVisibleAttentionRow(row) || row.agentSender || row.botItemNote) {
    return false;
  }
  if ((row.subagents && row.subagents.length > 0) || (row.backgroundTasks && row.backgroundTasks.length > 0)) {
    return false;
  }
  return Boolean(row.tools && row.tools.length > 0);
}

function isLeadToolRow(row: ChatRow): boolean {
  if (row.role !== 'assistant') {
    return false;
  }
  if (row.text.trim().length === 0 || row.isQuietNothingToReport === true) {
    return false;
  }
  if (isAlwaysVisibleAttentionRow(row) || row.agentSender || row.botItemNote) {
    return false;
  }
  if ((row.subagents && row.subagents.length > 0) || (row.backgroundTasks && row.backgroundTasks.length > 0)) {
    return false;
  }
  return Boolean(row.tools && row.tools.length > 0);
}

function isMergeableThoughtRow(row: ChatRow): boolean {
  return row.role === 'reasoning' && !isAlwaysVisibleAttentionRow(row);
}

interface PendingThoughtRow {
  row: ChatRow;
  idx: number;
}

function appendGroupedRows(
  entries: ChatTimelineEntry[],
  groupRows: ChatRow[],
  baseIndex: number,
  turnKey: string,
  suppressInlineWorkSummary: boolean,
  firstUnreadRowId: string,
  isBotSession: boolean
): void {
  let runTools: ChatToolItem[] = [];
  let runThoughts: string[] = [];
  let pendingThoughts: PendingThoughtRow[] = [];
  let runStartKey = '';
  let runSenderKey = '';
  let runAgentFromName = '';
  let runSubagentOwner = '';
  let runMessageCategory: ChatMessageCategory | undefined = undefined;
  let runLive = false;
  let runDurationMs = 0;
  let runFirstUnread = false;
  let runTimestampMs: number | undefined = undefined;

  const flushPendingThoughtsOnly = (): void => {
    for (let i = 0; i < pendingThoughts.length; i++) {
      const pending = pendingThoughts[i];
      entries.push(
        makeRowEntry(pending.row, baseIndex + pending.idx, turnKey, false, suppressInlineWorkSummary, firstUnreadRowId)
      );
    }
    pendingThoughts = [];
  };

  const absorbPendingThoughts = (): void => {
    for (let i = 0; i < pendingThoughts.length; i++) {
      const pending = pendingThoughts[i];
      if (!runStartKey) {
        runStartKey = pending.row.id || `r${baseIndex + pending.idx}`;
      }
      if (runTimestampMs === undefined && pending.row.timestampMs !== undefined && pending.row.timestampMs > 0) {
        runTimestampMs = pending.row.timestampMs;
      }
      if (firstUnreadRowId && pending.row.id === firstUnreadRowId) {
        runFirstUnread = true;
      }
      if (!isBotSession) {
        const trimmed = pending.row.text.trim();
        if (trimmed.length > 0) {
          runThoughts.push(trimmed);
        }
      }
    }
    pendingThoughts = [];
  };

  const appendRowTools = (row: ChatRow): void => {
    if (row.timestampMs !== undefined && row.timestampMs > 0) {
      runTimestampMs = row.timestampMs;
    }
    if (firstUnreadRowId && row.id === firstUnreadRowId) {
      runFirstUnread = true;
    }
    const tools = row.tools ?? [];
    for (let tIdx = 0; tIdx < tools.length; tIdx++) {
      const tool = tools[tIdx];
      runTools.push(tool);
      if (tool.state === 'running') {
        runLive = true;
      }
      if (tool.durationMs > 0) {
        runDurationMs += tool.durationMs;
      }
    }
  };

  const flushToolRun = (): void => {
    if (runTools.length === 0) {
      flushPendingThoughtsOnly();
      return;
    }
    const entryKey = `toolRun:${turnKey}:${runStartKey}`;
    const runState = syncToolRunLiveState(entryKey, runTools, runThoughts, runLive);
    entries.push({
      kind: 'toolRun',
      entryKey: entryKey,
      turnKey: turnKey,
      tools: runTools,
      thoughts: runThoughts.length > 0 ? runThoughts : undefined,
      toolRunLive: runLive,
      toolRunState: runState,
      senderKey: runSenderKey || 'session-bot',
      agentFromName: runAgentFromName || undefined,
      subagentOwner: runSubagentOwner || undefined,
      messageCategory: runMessageCategory,
      hideInlineWorkParts: false,
      suppressInlineWorkSummary: suppressInlineWorkSummary,
      expanded: false,
      durationMs: runDurationMs,
      toolCount: runTools.length,
      intermediateStepCount: runTools.length + runThoughts.length,
      isFirstUnread: runFirstUnread,
      showSenderHeader: true,
      isContinuation: false,
      timestampMs: runTimestampMs
    });
    runTools = [];
    runThoughts = [];
    runStartKey = '';
    runSenderKey = '';
    runAgentFromName = '';
    runSubagentOwner = '';
    runMessageCategory = undefined;
    runLive = false;
    runDurationMs = 0;
    runFirstUnread = false;
    runTimestampMs = undefined;
  };

  for (let rIdx = 0; rIdx < groupRows.length; rIdx++) {
    const row = groupRows[rIdx];
    if (isMergeableThoughtRow(row)) {
      const rowSenderKey = assistantSenderGroupKey(row);
      if (runTools.length > 0) {
        if (runSenderKey === rowSenderKey) {
          if (firstUnreadRowId && row.id === firstUnreadRowId) {
            runFirstUnread = true;
          }
          if (!isBotSession) {
            const trimmed = row.text.trim();
            if (trimmed.length > 0) {
              runThoughts.push(trimmed);
            }
          }
          continue;
        }
        flushToolRun();
      } else if (
        pendingThoughts.length > 0 &&
        assistantSenderGroupKey(pendingThoughts[0].row) !== rowSenderKey
      ) {
        flushPendingThoughtsOnly();
      }
      pendingThoughts.push({ row: row, idx: rIdx });
      continue;
    }

    if (isMergeableToolOnlyRow(row)) {
      const rowSenderKey = assistantSenderGroupKey(row);
      if (runTools.length > 0 && runSenderKey !== rowSenderKey) {
        flushToolRun();
      }
      if (runTools.length === 0) {
        if (
          pendingThoughts.length > 0 &&
          assistantSenderGroupKey(pendingThoughts[0].row) !== rowSenderKey
        ) {
          flushPendingThoughtsOnly();
        }
        absorbPendingThoughts();
        if (!runStartKey) {
          runStartKey = row.id || `r${baseIndex + rIdx}`;
        }
        runSenderKey = rowSenderKey;
        runAgentFromName = row.agentFromName ?? '';
        runSubagentOwner = row.subagentOwner ?? '';
        runMessageCategory = row.messageCategory;
      }
      appendRowTools(row);
      continue;
    }

    if (isLeadToolRow(row)) {
      flushToolRun();
      entries.push(
        makeRowEntry(row, baseIndex + rIdx, turnKey, true, suppressInlineWorkSummary, firstUnreadRowId)
      );
      runStartKey = `${row.id || `r${baseIndex + rIdx}`}:tools`;
      runSenderKey = assistantSenderGroupKey(row);
      runAgentFromName = row.agentFromName ?? '';
      runSubagentOwner = row.subagentOwner ?? '';
      runMessageCategory = row.messageCategory;
      appendRowTools(row);
      continue;
    }

    flushToolRun();
    entries.push(
      makeRowEntry(row, baseIndex + rIdx, turnKey, false, suppressInlineWorkSummary, firstUnreadRowId)
    );
  }
  flushToolRun();
}

function firstSegmentTimestampMs(groupRows: ChatRow[]): number | undefined {
  for (let i = 0; i < groupRows.length; i++) {
    const ts = groupRows[i].timestampMs;
    if (ts !== undefined && ts > 0) {
      return ts;
    }
  }
  return undefined;
}

function isAgentMailOrHandoffCard(row: ChatRow): boolean {
  return Boolean(
    row.agentSender && (row.messageCategory === 'agent-mail' || row.messageCategory === 'handoff')
  );
}

function assistantSenderGroupKey(row: ChatRow): string {
  if (row.subagentOwner) {
    return `subagent:${row.subagentOwner}:${row.agentFromName ?? ''}`;
  }
  if (row.peerBotId) {
    return `peer:${row.peerBotId}`;
  }
  if (row.agentFromName) {
    return `named:${row.agentFromName}`;
  }
  return 'session-bot';
}

function firstSegmentSenderKey(groupRows: ChatRow[]): string {
  for (let i = 0; i < groupRows.length; i++) {
    const row = groupRows[i];
    if (row.role !== 'system' && row.role !== 'user') {
      return assistantSenderGroupKey(row);
    }
  }
  return 'session-bot';
}

function applySenderGrouping(
  entries: ChatTimelineEntry[],
  isBotSession: boolean,
  groupTimeGapMs: number
): void {
  let activeSenderKey = '';
  let activeTurnKey = '';
  let lastGroupTimestampMs = 0;

  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    if (entry.kind === 'turnSummary' || entry.kind === 'toolRun') {
      const senderKey = entry.senderKey || 'session-bot';
      const ts = entry.timestampMs ?? 0;
      const sameTurn = activeTurnKey.length > 0 && entry.turnKey === activeTurnKey;
      const timeGapExceeded =
        isBotSession &&
        !sameTurn &&
        lastGroupTimestampMs > 0 &&
        ts > 0 &&
        ts - lastGroupTimestampMs > groupTimeGapMs;
      const continues =
        !entry.isFirstUnread &&
        activeSenderKey.length > 0 &&
        activeSenderKey === senderKey &&
        !timeGapExceeded;
      entry.showSenderHeader = !continues;
      entry.isContinuation = continues;
      activeSenderKey = senderKey;
      activeTurnKey = entry.turnKey;
      if (ts > 0) {
        lastGroupTimestampMs = ts;
      }
      continue;
    }

    const row = entry.row;
    if (!row) {
      activeSenderKey = '';
      activeTurnKey = '';
      lastGroupTimestampMs = 0;
      continue;
    }

    if (row.role === 'reasoning') {
      if (isBotSession) {
        if (entry.isFirstUnread) {
          activeSenderKey = '';
          activeTurnKey = '';
          lastGroupTimestampMs = 0;
        }
        entry.showSenderHeader = false;
        entry.isContinuation = true;
        continue;
      }
      const senderKey = assistantSenderGroupKey(row);
      const ts = entry.timestampMs ?? row.timestampMs ?? 0;
      const continues =
        !entry.isFirstUnread &&
        activeSenderKey.length > 0 &&
        activeSenderKey === senderKey;
      entry.showSenderHeader = !continues;
      entry.isContinuation = continues;
      activeSenderKey = senderKey;
      activeTurnKey = entry.turnKey;
      if (ts > 0) {
        lastGroupTimestampMs = ts;
      }
      continue;
    }

    if (row.role === 'system') {
      entry.showSenderHeader = false;
      entry.isContinuation = true;
      if (row.messageCategory === 'automation' || entry.isFirstUnread) {
        activeSenderKey = '';
        activeTurnKey = '';
        lastGroupTimestampMs = 0;
      }
      continue;
    }

    if (
      row.role === 'user' ||
      isAgentMailOrHandoffCard(row) ||
      row.messageCategory === 'handoff'
    ) {
      entry.showSenderHeader = true;
      entry.isContinuation = false;
      activeSenderKey = '';
      activeTurnKey = '';
      lastGroupTimestampMs = 0;
      continue;
    }

    const senderKey = assistantSenderGroupKey(row);
    const ts = entry.timestampMs ?? row.timestampMs ?? 0;
    const sameTurn = activeTurnKey.length > 0 && entry.turnKey === activeTurnKey;
    const timeGapExceeded =
      isBotSession &&
      !sameTurn &&
      lastGroupTimestampMs > 0 &&
      ts > 0 &&
      ts - lastGroupTimestampMs > groupTimeGapMs;
    const continues =
      !entry.isFirstUnread &&
      activeSenderKey.length > 0 &&
      activeSenderKey === senderKey &&
      !timeGapExceeded;
    entry.showSenderHeader = !continues;
    entry.isContinuation = continues;
    activeSenderKey = senderKey;
    activeTurnKey = entry.turnKey;
    if (ts > 0) {
      lastGroupTimestampMs = ts;
    }
  }
}

function segmentRowsIntoTurns(rows: ChatRow[]): TurnSegment[] {
  const segments: TurnSegment[] = [];
  const earlierSegmentsByTurnKey: Map<string, TurnSegment> = new Map();
  let currentTurnKey = '';
  let currentGroup: TurnSegment | null = null;

  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const rowFallbackKey = row.id || `row-${i}-${row.role}`;
    if (row.role === 'user') {
      if (currentGroup !== null) {
        segments.push(currentGroup);
        if (currentGroup.turnKey) {
          earlierSegmentsByTurnKey.set(currentGroup.turnKey, currentGroup);
        }
        currentGroup = null;
      }
      currentTurnKey = row.turnKey || rowFallbackKey;
      segments.push({
        turnKey: currentTurnKey,
        isUserOnly: true,
        userRow: row,
        rows: []
      });
      continue;
    }

    const explicitTurnKey = row.turnKey ?? '';
    if (explicitTurnKey) {
      const earlier = earlierSegmentsByTurnKey.get(explicitTurnKey);
      if (earlier) {
        // Fold late rows (e.g. background-task notices) back into their original earlier turn
        // before its final assistant reply so they never spawn a stale duration bar under a newer prompt.
        let insertIdx = earlier.rows.length;
        const foldBeforeConclusion =
          row.role === 'system' || (!isFinalConclusionCandidate(row) && !isAlwaysVisibleAttentionRow(row));
        if (foldBeforeConclusion && insertIdx > 0 && isFinalConclusionCandidate(earlier.rows[insertIdx - 1])) {
          insertIdx -= 1;
        }
        earlier.rows.splice(insertIdx, 0, row);
        continue;
      }
    }

    let effectiveTurnKey = explicitTurnKey;
    if (!effectiveTurnKey) {
      if (row.messageCategory === 'automation') {
        effectiveTurnKey = `auto:${rowFallbackKey}`;
      } else if (currentTurnKey) {
        effectiveTurnKey = currentTurnKey;
      } else {
        effectiveTurnKey = `leading:${rowFallbackKey}`;
        currentTurnKey = effectiveTurnKey;
      }
    }

    if (currentGroup !== null && currentGroup.turnKey === effectiveTurnKey) {
      currentGroup.rows.push(row);
    } else {
      if (currentGroup !== null) {
        segments.push(currentGroup);
        if (currentGroup.turnKey) {
          earlierSegmentsByTurnKey.set(currentGroup.turnKey, currentGroup);
        }
      }
      currentGroup = {
        turnKey: effectiveTurnKey,
        isUserOnly: false,
        rows: [row]
      };
    }
  }
  if (currentGroup !== null) {
    segments.push(currentGroup);
  }
  return segments;
}

export function buildCollapsedChatTimeline(
  rows: ChatRow[],
  options: TurnCollapseOptions
): ChatTimelineEntry[] {
  const firstUnreadRowId = options.firstUnreadRowId ?? '';
  const segments = segmentRowsIntoTurns(rows);
  const entries: ChatTimelineEntry[] = [];
  let globalRowIndex = 0;

  for (let sIdx = 0; sIdx < segments.length; sIdx++) {
    const segment = segments[sIdx];
    if (segment.isUserOnly && segment.userRow) {
      entries.push(
        makeRowEntry(segment.userRow, globalRowIndex, segment.turnKey, false, false, firstUnreadRowId)
      );
      globalRowIndex++;
      continue;
    }

    const groupRows = segment.rows;
    if (groupRows.length === 0) {
      continue;
    }

    if (options.alwaysShowFullMessages) {
      appendGroupedRows(
        entries,
        groupRows,
        globalRowIndex,
        segment.turnKey,
        true,
        firstUnreadRowId,
        options.isBotSession
      );
      globalRowIndex += groupRows.length;
      continue;
    }

    let hasRunningWork = false;
    for (let rIdx = 0; rIdx < groupRows.length; rIdx++) {
      if (isRowRunning(groupRows[rIdx])) {
        hasRunningWork = true;
        break;
      }
    }
    const isLastSegment = sIdx === segments.length - 1;
    const isTurnActive = hasRunningWork || (isLastSegment && options.isSessionWorking);

    if (isTurnActive) {
      appendGroupedRows(
        entries,
        groupRows,
        globalRowIndex,
        segment.turnKey,
        false,
        firstUnreadRowId,
        options.isBotSession
      );
      globalRowIndex += groupRows.length;
      continue;
    }

    const conclusionIdx = findFinalConclusionIndex(groupRows, options.isBotSession);
    let toolCount = 0;
    let reasoningCount = 0;
    let subagentCount = 0;
    let backgroundTaskCount = 0;
    let collapsedRowCount = 0;
    let nonToolCollapsedRowCount = 0;
    let hasHiddenUnread = false;

    for (let rIdx = 0; rIdx < groupRows.length; rIdx++) {
      const row = groupRows[rIdx];
      const toolsLen = row.tools ? row.tools.length : 0;
      const subLen = row.subagents ? row.subagents.length : 0;
      const taskLen = row.backgroundTasks ? row.backgroundTasks.length : 0;
      toolCount += toolsLen;
      subagentCount += subLen;
      backgroundTaskCount += taskLen;
      if (row.role === 'reasoning' && !options.isBotSession) {
        reasoningCount++;
      }

      const isConclusion = rIdx === conclusionIdx;
      const isAttention = isAlwaysVisibleAttentionRow(row);
      const isHiddenBotReasoning = row.role === 'reasoning' && options.isBotSession;
      if (!isConclusion && !isAttention && !isHiddenBotReasoning) {
        collapsedRowCount++;
        if (row.role !== 'reasoning' && toolsLen === 0 && subLen === 0 && taskLen === 0) {
          nonToolCollapsedRowCount++;
        }
        if (firstUnreadRowId && row.id === firstUnreadRowId) {
          hasHiddenUnread = true;
        }
      }
    }

    const hasIntermediateSteps =
      toolCount > 0 ||
      reasoningCount > 0 ||
      subagentCount > 0 ||
      backgroundTaskCount > 0 ||
      collapsedRowCount > 0;

    if (!hasIntermediateSteps) {
      for (let rIdx = 0; rIdx < groupRows.length; rIdx++) {
        entries.push(
          makeRowEntry(groupRows[rIdx], globalRowIndex + rIdx, segment.turnKey, false, false, firstUnreadRowId)
        );
      }
      globalRowIndex += groupRows.length;
      continue;
    }

    const isExpanded = options.expandedTurnKeys.has(segment.turnKey);
    let nextUserTimestampMs = 0;
    for (let nextIdx = sIdx + 1; nextIdx < segments.length; nextIdx++) {
      const nextSeg = segments[nextIdx];
      if (nextSeg.isUserOnly && nextSeg.userRow && (nextSeg.userRow.timestampMs ?? 0) > 0) {
        nextUserTimestampMs = nextSeg.userRow.timestampMs ?? 0;
        break;
      }
    }
    const durationMs = computeTurnDurationMs(groupRows, nextUserTimestampMs);
    const intermediateStepCount =
      toolCount + reasoningCount + subagentCount + backgroundTaskCount + nonToolCollapsedRowCount;

    entries.push({
      kind: 'turnSummary',
      entryKey: `turnSummary:${segment.turnKey}`,
      turnKey: segment.turnKey,
      senderKey: firstSegmentSenderKey(groupRows),
      hideInlineWorkParts: false,
      suppressInlineWorkSummary: false,
      expanded: isExpanded,
      durationMs: durationMs,
      toolCount: toolCount,
      intermediateStepCount: Math.max(1, intermediateStepCount),
      isFirstUnread: !isExpanded && hasHiddenUnread,
      showSenderHeader: true,
      isContinuation: false,
      timestampMs: firstSegmentTimestampMs(groupRows)
    });

    if (isExpanded) {
      appendGroupedRows(
        entries,
        groupRows,
        globalRowIndex,
        segment.turnKey,
        true,
        firstUnreadRowId,
        options.isBotSession
      );
    } else {
      for (let rIdx = 0; rIdx < groupRows.length; rIdx++) {
        const row = groupRows[rIdx];
        const isConclusion = rIdx === conclusionIdx;
        const isAttention = isAlwaysVisibleAttentionRow(row);
        if (isAttention) {
          entries.push(
            makeRowEntry(row, globalRowIndex + rIdx, segment.turnKey, false, true, firstUnreadRowId)
          );
        } else if (isConclusion) {
          entries.push(
            makeRowEntry(
              row,
              globalRowIndex + rIdx,
              segment.turnKey,
              rowHasInlineWorkParts(row),
              true,
              firstUnreadRowId
            )
          );
        }
      }
    }
    globalRowIndex += groupRows.length;
  }

  const groupTimeGapMs =
    options.groupTimeGapMs !== undefined && options.groupTimeGapMs > 0
      ? options.groupTimeGapMs
      : DEFAULT_GROUP_TIME_GAP_MS;
  applySenderGrouping(entries, options.isBotSession, groupTimeGapMs);
  return entries;
}

export function timelineEntryKey(entry: ChatTimelineEntry, index: number): string {
  return entry.entryKey || `${index}:${entry.kind}`;
}

export function timelineEntryEquals(
  a: ChatTimelineEntry,
  b: ChatTimelineEntry,
  rowEquals: (ra: ChatRow, rb: ChatRow) => boolean
): boolean {
  if (a === b) {
    return true;
  }
  if (
    a.kind !== b.kind ||
    a.entryKey !== b.entryKey ||
    a.turnKey !== b.turnKey ||
    a.hideInlineWorkParts !== b.hideInlineWorkParts ||
    a.suppressInlineWorkSummary !== b.suppressInlineWorkSummary ||
    a.expanded !== b.expanded ||
    a.durationMs !== b.durationMs ||
    a.toolCount !== b.toolCount ||
    a.intermediateStepCount !== b.intermediateStepCount ||
    a.isFirstUnread !== b.isFirstUnread ||
    a.showSenderHeader !== b.showSenderHeader ||
    a.isContinuation !== b.isContinuation
  ) {
    return false;
  }
  if (a.kind === 'turnSummary') {
    return true;
  }
  if (a.kind === 'toolRun') {
    if (
      a.toolRunLive !== b.toolRunLive ||
      a.senderKey !== b.senderKey ||
      a.agentFromName !== b.agentFromName ||
      a.subagentOwner !== b.subagentOwner ||
      a.messageCategory !== b.messageCategory
    ) {
      return false;
    }
    if (!stringArraysEqual(a.thoughts ?? [], b.thoughts ?? [])) {
      return false;
    }
    return toolItemsEqual(a.tools ?? [], b.tools ?? []);
  }
  if (!a.row || !b.row) {
    return a.row === b.row;
  }
  return rowEquals(a.row, b.row);
}

import { folderWorkspaceKey } from '../../src/shared/workspace/identity/workspace-scope'
import {
  agentRowTimeAt,
  formatTimeAgo
} from '../../mobile/src/worktree/agent-lineage/agent-row-display'
import { mobileBotAvatarSource } from '../../mobile/src/bots/host-bot-row-facts'
import { DEFAULT_BOT_AVATAR_COLOR } from '../../src/shared/bots/bot-avatar-color'
import { mobileBotRowLineText } from '../../mobile/src/bots/mobile-bot-row-line'
import { botsListRead, type PhoneBot } from '../../mobile/src/bots/host-bots-operations'
import { chatPaneKey } from '../../src/shared/agent-session/view/chat-pane-address'
import {
  homeAgentEntries,
  type HostWorktreeInfo
} from '../../mobile/src/worktree/catalog/home-worktree-info'
import { DEFAULT_BOT_SIDEBAR_VIEW } from '../../src/shared/bots/bot-sidebar-view'
import { translate } from '../../mobile/src/i18n/mobile-i18n'
import { botItemQuestionShape, type BotItemDecision } from '../../src/shared/bots/bot-item-ask'
import type { ConnectorAccessRequest } from '../../src/shared/connector-bot-access-contract'
import {
  botRow,
  placeKey,
  workersByHome,
  type Place
} from '../../mobile/src/home/bots/home-bot-row-views'
import type { BotOthersWork } from '../../src/shared/bots/bot-others-work'
import type { BotRowLineChat } from '../../src/shared/bots/bot-row-line'

export type BotRowsExtras = {
  accessRequests?: ConnectorAccessRequest[]
  ownByBot?: Record<string, { chats?: BotRowLineChat[]; others?: BotOthersWork }>
}

function botRowSignalPriority(row: {
  offline: boolean
  paused: boolean
  asking: boolean
  needsYou: number
  unread: boolean
  dot: string | null
}): number {
  if (row.offline) {
    return 3
  }
  if (row.asking || row.needsYou > 0 || row.dot === 'permission') {
    return 0
  }
  if (row.unread) {
    return 1
  }
  if (!row.paused && (row.dot === 'working' || row.dot === 'monitoring' || row.dot === 'running')) {
    return 2
  }
  return 3
}

function botRowStateWord(
  offline: boolean,
  paused: boolean,
  asking: boolean,
  needsYou: number,
  dot: string | null
): string {
  return offline
    ? translate('bots.harmony.row.offline', 'Offline')
    : paused
      ? translate('bots.harmony.row.paused', 'Paused')
      : asking || needsYou > 0 || dot === 'permission'
        ? translate('agents.sections.needsYou', 'Needs you')
        : dot === 'working' || dot === 'monitoring' || dot === 'running'
          ? translate('worktree.agentRowDisplay.working', 'Working')
          : ''
}

export function botRows(
  result: unknown,
  workspaces?: Parameters<typeof homeAgentEntries>[0],
  hostMeta?: { id?: string; name?: string; offline?: boolean },
  extras?: BotRowsExtras
) {
  const list = botsListRead.interpret({ id: 'harmony', ok: true, result })
  if (!list.accepted) {
    throw new Error(translate('harmony.bots.unreadableList', 'Unreadable bot list'))
  }
  const now = Date.now()
  const agentsByWorkspace = new Map<string, ReturnType<typeof homeAgentEntries>>()
  if (workspaces && workspaces.length > 0) {
    for (const entry of homeAgentEntries(workspaces)) {
      const existing = agentsByWorkspace.get(entry.worktreeId) ?? []
      existing.push(entry)
      agentsByWorkspace.set(entry.worktreeId, existing)
    }
  }
  const hostId = hostMeta?.id ?? ''
  const desktopName = hostMeta?.name ?? ''
  const offline = hostMeta?.offline === true
  const place: Place = {
    placeKey: hostId || 'local',
    computerKey: hostId || 'local',
    pairedHostId: hostId,
    executionHost: 'local',
    hostLabel: desktopName
  }
  const accessRequests = extras?.accessRequests ?? []
  const workersOf =
    workspaces && workspaces.length > 0
      ? workersByHome({
          hostId,
          totalWorktrees: workspaces.length,
          activeCount: 0,
          rows: workspaces as NonNullable<HostWorktreeInfo['rows']>,
          agents: [],
          workspaceLineage: {}
        })
      : undefined
  const answer = {
    kind: 'bots' as const,
    bots: list.value.bots,
    waits: list.value.waits,
    needsYou: list.value.needsYou,
    hideBotCreated: false,
    view: DEFAULT_BOT_SIDEBAR_VIEW,
    enabled: true,
    takesCreate: false,
    takesTemplates: false
  }
  return list.value.bots
    .map((bot: PhoneBot) => {
      const avatar = mobileBotAvatarSource(bot)
      const workspaceKey = folderWorkspaceKey(bot.folderWorkspaceId)
      const homeAgents = agentsByWorkspace.get(workspaceKey) ?? []
      const workers = workersOf
        ? workersOf(workspaceKey, extras?.ownByBot?.[bot.id]?.others)
        : undefined
      const officialRow = botRow(
        place,
        answer,
        bot,
        homeAgents,
        now,
        {
          workers,
          access: offline ? [] : accessRequests,
          own: extras?.ownByBot?.[bot.id]
        },
        translate
      )
      const officialBot = officialRow.kind === 'bot' ? officialRow : null
      const dot = offline ? 'inactive' : officialRow.dot
      const needsYou = offline ? 0 : officialRow.needsYou
      const unread = !offline && officialRow.unread
      const asking = !offline && (officialBot?.asking ?? false)
      const stateWord = botRowStateWord(offline, bot.paused, asking, needsYou, dot)
      let activityAt = Math.max(officialRow.activityAt, bot.updatedAt ?? 0, bot.createdAt ?? 0)
      for (const { agent } of homeAgents) {
        const at = agentRowTimeAt(agent)
        if (at > activityAt) {
          activityAt = at
        }
      }
      return {
        key: placeKey({
          key: place.computerKey,
          executionHost: place.executionHost
        } as Parameters<typeof placeKey>[0])
          ? hostId
            ? `${hostId}:${bot.id}`
            : bot.id
          : bot.id,
        botId: bot.id,
        hostId,
        desktopName,
        title: bot.name,
        uploadBotId: avatar.kind === 'upload' ? avatar.botId : '',
        avatarVersion: avatar.kind === 'upload' ? avatar.avatar : '',
        mascot: avatar.kind === 'mascot' ? avatar.id : '',
        avatarColor: avatar.kind === 'mascot' ? (avatar.color ?? DEFAULT_BOT_AVATAR_COLOR) : '',
        avatarText: 'text' in avatar ? avatar.text : '',
        paused: bot.paused,
        detail:
          officialRow.preview ||
          (officialBot?.line ? mobileBotRowLineText(officialBot.line, now, translate) : ''),
        workspace: workspaceKey,
        pane: bot.chatSessionId ? chatPaneKey(bot.chatSessionId) : '',
        botSession: bot.chatSessionId ?? '',
        botAgent: bot.agent,
        agentType: bot.agent || '',
        needsYou,
        dot,
        state: dot,
        stateWord,
        age: officialRow.age ?? (activityAt > 0 ? formatTimeAgo(activityAt, now, translate) : ''),
        unread,
        asking,
        offline,
        activityAt,
        ...(typeof bot.sidebarOrder === 'number' ? { sidebarOrder: bot.sidebarOrder } : {})
      }
    })
    .sort(
      (a, b) =>
        botRowSignalPriority(a) - botRowSignalPriority(b) ||
        b.activityAt - a.activityAt ||
        a.title.localeCompare(b.title)
    )
}

function mapBotDecision(decision: BotItemDecision) {
  return {
    question: decision.question,
    multi: decision.multi === true,
    replies: decision.replies.map((reply) => ({
      label: reply.label,
      detail: reply.detail ?? '',
      recommended: reply.recommended === true
    }))
  }
}

const asStr = (v: unknown): string => (typeof v === 'string' ? v : '')

function parseBotItemQuestion(raw: unknown) {
  if (!raw || typeof raw !== 'object') {
    return undefined
  }
  const rec = raw as Record<string, unknown>
  const eventId = asStr(rec.eventId)
  if (!eventId) {
    return undefined
  }
  const shaped = Array.isArray(rec.decisions) ? null : botItemQuestionShape(rec)
  const rawDecisions = shaped
    ? shaped.decisions
    : (rec.decisions as unknown[]).filter((d): d is BotItemDecision => !!d && typeof d === 'object')
  return {
    eventId,
    text: shaped?.body || asStr(rec.text),
    gist: asStr(rec.gist),
    decisions: rawDecisions.map(mapBotDecision)
  }
}

export function botItemsFromReply(raw: unknown) {
  const now = Date.now()
  if (!raw || typeof raw !== 'object') {
    return []
  }
  const obj = raw as Record<string, unknown>
  const open = Array.isArray(obj.open) ? obj.open : []
  const closed = Array.isArray(obj.closed) ? obj.closed : []
  const list = Array.isArray(obj.items) ? obj.items : [...open, ...closed]
  return list
    .filter((item): item is Record<string, unknown> => !!item && typeof item === 'object')
    .map((item) => {
      const status = asStr(item.status) || 'planned'
      const updatedAt = typeof item.updatedAt === 'number' ? item.updatedAt : 0
      const createdAt = typeof item.createdAt === 'number' ? item.createdAt : 0
      const chat =
        item.chat && typeof item.chat === 'object' ? (item.chat as Record<string, unknown>) : null
      const owner =
        item.owner && typeof item.owner === 'object'
          ? (item.owner as Record<string, unknown>)
          : null
      const question = parseBotItemQuestion(item.question)
      return {
        uid: asStr(item.uid) || asStr(item.id),
        number: typeof item.number === 'number' ? item.number : 0,
        title: asStr(item.title),
        description: asStr(item.description),
        status,
        updatedAt,
        createdAt: createdAt > 0 ? createdAt : undefined,
        age: updatedAt > 0 ? formatTimeAgo(updatedAt, now, translate) : '',
        needsYou: status === 'needs_you',
        chatId: asStr(item.chatId) || asStr(chat?.id),
        chatTitle: asStr(chat?.title) || undefined,
        chatKind: asStr(chat?.kind) || undefined,
        assigneeName: asStr(owner?.name) || undefined,
        othersLastEventId: asStr(item.othersLastEventId),
        wait: asStr(item.wait) || asStr(item.waitingOn) || undefined,
        snoozedUntil: typeof item.snoozedUntil === 'number' ? item.snoozedUntil : null,
        doneMeans: asStr(item.doneMeans) || undefined,
        closeNote: asStr(item.closeNote) || undefined,
        ...(question ? { question } : {})
      }
    })
    .filter((item) => !!item.uid)
}

export { botItemOpenAskFromShow, botItemDetailFromShow } from './bot-item-detail'

export { botAccessRequestsFromReply } from './bot-access-requests'
export { botChatsFromReply } from './bot-chats'

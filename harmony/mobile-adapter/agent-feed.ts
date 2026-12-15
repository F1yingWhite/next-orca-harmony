import {
  buildAgentList,
  DEFAULT_AGENT_LIST_VIEW,
  type AgentListGroupBy
} from '../../mobile/src/agents/agent-list-model'
import {
  agentStateLabel,
  formatTimeAgo
} from '../../mobile/src/worktree/agent-lineage/agent-row-display'
import {
  agentStatusGroup,
  asTopLevel,
  everyRow,
  hostAgents,
  type AgentActivityChange,
  type AgentListInput,
  type AgentListRow
} from '../../mobile/src/agents/agent-list-rows'
import {
  homeAgentEntries,
  type HomeAgentEntry,
  type HostWorktreeInfo
} from '../../mobile/src/worktree/catalog/home-worktree-info'
import type { ExecutionHostId } from '../../src/shared/execution-host/execution-host'
import { agentListTitle, agentListPreview } from '../../mobile/src/agents/agent-list-row-text'
import { translate } from '../../mobile/src/i18n/mobile-i18n'

export function agentRows(workspaces: Parameters<typeof homeAgentEntries>[0]) {
  return homeAgentEntries(workspaces)
    .filter(({ agent }) => agent.activity?.listed !== false)
    .map((entry) => {
      const title = agentListTitle(entry.agent)
      return {
        title,
        detail: agentListPreview(entry.agent, null, title) || entry.workspaceName,
        workspace: entry.worktreeId,
        pane: entry.agent.paneKey,
        state: entry.agent.state
      }
    })
}

export type AdapterFeedCatalog = {
  id: string
  name?: string
  connected?: boolean
  offlineSince?: number
  workspaces: Parameters<typeof homeAgentEntries>[0]
}

export type PendingActivityInput = Record<string, { unread?: boolean; cleared?: boolean }>

function convertPendingActivity(
  pending?: PendingActivityInput
): Record<string, AgentActivityChange> | undefined {
  if (!pending) {
    return undefined
  }
  const out: Record<string, AgentActivityChange> = {}
  for (const [key, change] of Object.entries(pending)) {
    if (change.cleared) {
      out[key] = { cleared: true }
    } else if (typeof change.unread === 'boolean') {
      out[key] = { unread: change.unread }
    }
  }
  return Object.keys(out).length > 0 ? out : undefined
}

type RelayedWorkspaceInput = Parameters<typeof homeAgentEntries>[0][number] & {
  executionHost?: unknown
  executionHostId?: unknown
  hostId?: unknown
}

function executionHostOfWorkspace(
  workspace: RelayedWorkspaceInput
): Readonly<{ id: ExecutionHostId; label: string }> | undefined {
  const rawId =
    typeof workspace.executionHostId === 'string' &&
    workspace.executionHostId.startsWith('runtime:')
      ? workspace.executionHostId
      : typeof workspace.hostId === 'string' && workspace.hostId.startsWith('runtime:')
        ? workspace.hostId
        : ''
  if (!rawId) {
    return undefined
  }
  const label =
    typeof workspace.executionHost === 'string' && workspace.executionHost.trim().length > 0
      ? workspace.executionHost.trim()
      : rawId
  return { id: rawId as ExecutionHostId, label }
}

function workspaceAgentEntries(
  workspaces: Parameters<typeof homeAgentEntries>[0]
): HomeAgentEntry[] {
  const out: HomeAgentEntry[] = []
  for (const ws of workspaces) {
    const executionHost = executionHostOfWorkspace(ws as RelayedWorkspaceInput)
    const entries = homeAgentEntries([ws])
    for (const entry of entries) {
      out.push(executionHost ? { ...entry, executionHost } : entry)
    }
  }
  return out
}

function agentListInput(
  catalogs: AdapterFeedCatalog[],
  pendingActivity?: PendingActivityInput
): AgentListInput {
  const worktreeInfo: Record<string, HostWorktreeInfo> = {}
  const hostStates: Record<string, AgentListInput['hostStates'][string]> = {}
  for (const catalog of catalogs) {
    const { id, workspaces } = catalog
    const connected = catalog.connected !== false
    const entries = workspaceAgentEntries(workspaces)
    hostStates[id] = connected ? 'connected' : 'disconnected'
    worktreeInfo[id] = connected
      ? {
          hostId: id,
          totalWorktrees: workspaces.length,
          activeCount: 0,
          agents: entries
        }
      : {
          hostId: id,
          totalWorktrees: workspaces.length,
          activeCount: 0,
          lastSeenAgents: entries,
          countsProvenAt: catalog.offlineSince
        }
  }
  return {
    hosts: catalogs,
    hostStates,
    worktreeInfo,
    now: Date.now(),
    pendingActivity: convertPendingActivity(pendingActivity)
  }
}

function agentRowStateWord(row: AgentListRow): string {
  if (row.stale) {
    return ''
  }
  const group = agentStatusGroup(row.dotState)
  if (group !== 'needs-you' && group !== 'failed') {
    return ''
  }
  return row.dotState === 'permission'
    ? translate('agents.sections.needsYou', 'Needs you')
    : agentStateLabel(row.dotState, translate)
}

function isRowUnread(row: AgentListRow): boolean {
  return (row.unread ?? row.hostUnread) === true
}

function mapAgentRow(
  row: AgentListRow,
  group: string,
  groupTitle: string | undefined,
  hostNames: Map<string, string>,
  now: number,
  parentId?: string
): Record<string, unknown> {
  const statusGroup = row.stale ? null : agentStatusGroup(row.dotState)
  const isNeedsYou = statusGroup === 'needs-you'
  const stateWord = agentRowStateWord(row)
  const workers = row.workers.map((worker) =>
    mapAgentRow(worker, group, groupTitle, hostNames, now, row.key)
  )
  return {
    key: row.key,
    hostId: row.hostId,
    desktopName: hostNames.get(row.hostId) ?? '',
    executionHost: row.entry.executionHost?.label ?? '',
    executionHostId: row.entry.executionHost?.id ?? '',
    title: row.title,
    age: row.timeAt > 0 ? formatTimeAgo(row.timeAt, now, translate) : '',
    state: row.dotState,
    dot: row.dotState,
    stateWord,
    agentType: row.entry.agent.agentType ?? '',
    unread: isRowUnread(row),
    forked: row.forked,
    clearable: row.clearable,
    needsYou: isNeedsYou ? 1 : 0,
    stale: row.stale,
    offline: row.offline,
    depth: row.depth,
    parentId: parentId ?? '',
    workerCount: workers.length,
    workers,
    group,
    groupTitle,
    place: row.entry.workspaceName,
    detail: agentListPreview(row.entry.agent, statusGroup, row.title),
    workspace: row.entry.worktreeId,
    pane: row.entry.agent.paneKey,
    activityAt: row.timeAt
  }
}

export function agentSections(
  catalogs: AdapterFeedCatalog[],
  query: string,
  showWorkers = DEFAULT_AGENT_LIST_VIEW.showWorkers,
  unreadOnly = DEFAULT_AGENT_LIST_VIEW.unreadOnly,
  groupBy: AgentListGroupBy = DEFAULT_AGENT_LIST_VIEW.groupBy,
  hostFilter: string | null = null,
  pendingActivity?: PendingActivityInput
) {
  const now = Date.now()
  const hostNames = new Map<string, string>()
  for (const catalog of catalogs) {
    if (catalog.name) {
      hostNames.set(catalog.id, catalog.name)
    }
  }
  const list = buildAgentList(agentListInput(catalogs, pendingActivity), {
    view: { groupBy, showWorkers, unreadOnly },
    hostFilter: hostFilter || null,
    query
  })
  return list.sections.flatMap((section) => {
    const resolvedTitle =
      section.kind === 'search'
        ? undefined
        : (section.title ??
          (section.kind === 'desktop' && section.hostId
            ? hostNames.get(section.hostId)
            : undefined))
    const group =
      section.kind === 'search'
        ? 'search'
        : section.kind === 'desktop'
          ? section.key
          : section.title
            ? section.key
            : section.kind
    return section.rows.map((row) => mapAgentRow(row, group, resolvedTitle, hostNames, now))
  })
}

function activeFeedRowPriority(row: AgentListRow): number {
  if (row.stale || row.offline) {
    return 3
  }
  const group = agentStatusGroup(row.dotState)
  if (group === 'needs-you') {
    return 0
  }
  if (isRowUnread(row)) {
    return 1
  }
  if (group === 'working') {
    return 2
  }
  return 3
}

export function activeFeedRows(
  catalogs: AdapterFeedCatalog[],
  pendingActivity?: PendingActivityInput
) {
  const now = Date.now()
  const hostNames = new Map<string, string>()
  for (const catalog of catalogs) {
    if (catalog.name) {
      hostNames.set(catalog.id, catalog.name)
    }
  }
  const input = agentListInput(catalogs, pendingActivity)
  const rows = input.hosts
    .flatMap((host) => everyRow(hostAgents(input, host.id).roots))
    .filter((row) => {
      if (row.stale) {
        return false
      }
      const group = agentStatusGroup(row.dotState)
      return group === 'needs-you' || group === 'working' || isRowUnread(row)
    })
    .map(asTopLevel)
    .sort((a, b) => activeFeedRowPriority(a) - activeFeedRowPriority(b) || b.timeAt - a.timeAt)
  return rows.map((row) =>
    mapAgentRow(row, agentStatusGroup(row.dotState), undefined, hostNames, now)
  )
}

import { ComputerCard, ComputerSection, computerSections, HomeRow, isWorktreeActive } from '../mobile/orca-mobile';
import { WorkspacesFilterState } from '../platform/contracts';
import { Workspace } from './agent-catalog-service';

export interface WorkspaceHostInput {
  groupKey?: string;
  isRemoteGroup?: boolean;
  hostId: string;
  hostName: string;
  connected: boolean;
  offlineSince: number;
  workspaces: Workspace[];
  workspaceCarrierHostIds?: Map<string, string>;
  bots: HomeRow[];
  ui: Record<string, Object>;
  settings: Record<string, Object>;
  platform: Record<string, Object>;
}

export interface WorkspaceHostGroup {
  groupKey: string;
  isRemoteGroup: boolean;
  hostId: string;
  hostName: string;
  connected: boolean;
  offlineSince: number;
  sections: ComputerSection[];
  flatCards: ComputerCard[];
  cardCarrierHostIds: Map<string, string>;
}

export interface WorkspaceCardItem {
  hostId: string;
  hostName: string;
  sectionKey: string;
  sectionTitle: string;
  card: ComputerCard;
}

function matchesWorkspaceFilter(
  card: ComputerCard,
  filter: WorkspacesFilterState,
  activeByWorktreeId: Map<string, boolean>
): boolean {
  if (filter.hideFolders && card.isFolder === true) {
    return false;
  }
  if (filter.onlyActive) {
    const active = activeByWorktreeId.get(card.id);
    if (active !== undefined) {
      return active;
    }
    const hasActivity = card.active || card.unread || card.agents.length > 0 || card.count > 0 || !!card.state;
    if (!hasActivity) {
      return false;
    }
  }
  return true;
}

function buildWorkspaceGroups(
  hostInputs: WorkspaceHostInput[],
  filter: WorkspacesFilterState
): WorkspaceHostGroup[] {
  const groups: WorkspaceHostGroup[] = [];
  for (const input of hostInputs) {
    const activeByWorktreeId: Map<string, boolean> = new Map();
    if (filter.onlyActive) {
      for (const ws of input.workspaces) {
        activeByWorktreeId.set(ws.id, isWorktreeActive(ws.raw));
      }
    }
    const botHomes = input.bots.map((row: HomeRow) => row.workspace);
    const rawRows = input.workspaces.map((ws: Workspace) => ws.raw);
    const rawSections = computerSections(
      rawRows,
      filter.searchQuery,
      input.ui,
      input.settings,
      botHomes,
      input.platform
    );
    const filteredSections: ComputerSection[] = [];
    const flatCards: ComputerCard[] = [];
    for (const sec of rawSections) {
      const keptCards = sec.cards.filter((card: ComputerCard) =>
        matchesWorkspaceFilter(card, filter, activeByWorktreeId)
      );
      if (keptCards.length > 0) {
        filteredSections.push({
          key: sec.key,
          title: sec.title,
          cards: keptCards
        });
        for (const c of keptCards) {
          flatCards.push(c);
        }
      }
    }
    if (flatCards.length > 0 || !filter.onlyActive) {
      groups.push({
        groupKey: input.groupKey || `host:${input.hostId}`,
        isRemoteGroup: input.isRemoteGroup === true,
        hostId: input.hostId,
        hostName: input.hostName,
        connected: input.connected,
        offlineSince: input.offlineSince,
        sections: filteredSections,
        flatCards: flatCards,
        cardCarrierHostIds: input.workspaceCarrierHostIds ?? new Map<string, string>()
      });
    }
  }
  return groups;
}

export function resolveCardCarrierHostId(group: WorkspaceHostGroup, card: ComputerCard): string {
  const keyed = group.cardCarrierHostIds.get(`${card.executionHostId ?? ''}:${card.id}`);
  if (keyed) {
    return keyed;
  }
  return group.cardCarrierHostIds.get(card.id) ?? group.hostId;
}

function recentItems(groups: WorkspaceHostGroup[]): WorkspaceCardItem[] {
  const items: WorkspaceCardItem[] = [];
  for (const grp of groups) {
    for (const sec of grp.sections) {
      for (const card of sec.cards) {
        items.push({
          hostId: resolveCardCarrierHostId(grp, card),
          hostName: grp.hostName,
          sectionKey: sec.key,
          sectionTitle: sec.title,
          card: card
        });
      }
    }
  }
  items.sort((a: WorkspaceCardItem, b: WorkspaceCardItem) => {
    const aPinned = a.card.pinned ? 1 : 0;
    const bPinned = b.card.pinned ? 1 : 0;
    if (bPinned !== aPinned) {
      return bPinned - aPinned;
    }
    const aAt = a.card.activityAt ?? 0;
    const bAt = b.card.activityAt ?? 0;
    if (bAt !== aAt) {
      return bAt - aAt;
    }
    return a.card.title.localeCompare(b.card.title);
  });
  return items;
}

// A refresh replaces the projection. Hidden tabs do no card work until read.
export class WorkspaceProjection {
  private readonly inputs: () => WorkspaceHostInput[];
  private readonly filter: WorkspacesFilterState;
  private grouped?: WorkspaceHostGroup[];
  private recent?: WorkspaceCardItem[];

  constructor(inputs: () => WorkspaceHostInput[], filter: WorkspacesFilterState) {
    this.inputs = inputs;
    this.filter = filter;
  }

  get groups(): WorkspaceHostGroup[] {
    if (!this.grouped) {
      this.grouped = buildWorkspaceGroups(this.inputs(), this.filter);
    }
    return this.grouped;
  }

  get recentWorkspaces(): WorkspaceCardItem[] {
    if (!this.recent) {
      this.recent = recentItems(this.groups);
    }
    return this.recent;
  }
}

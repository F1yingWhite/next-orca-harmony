import { FeedCatalog, HomeRow } from '../mobile/orca-mobile';
import { Workspace } from './agent-catalog-service';
import { RelayedServerInfo } from './host-relay-servers-service';
import { WorkspaceHostInput } from './workspace-projection';

export interface RemoteServerIdentity {
  serverKey: string;
  serverLabel: string;
  installationId: string;
  isWsl: boolean;
  isRemote: boolean;
  executionHostId: string;
}

export interface HostDedupSource {
  hostId: string;
  hostName: string;
  hostOrder: number;
  connected: boolean;
  offlineSince: number;
  directInstallationId: string;
  localWorkspaces: Workspace[];
  relayedWorkspaces: Workspace[];
  relayedHosts: RelayedServerInfo[];
  sshTargetLabels: Map<string, string>;
  bots: HomeRow[];
  ui: Record<string, Object>;
  settings: Record<string, Object>;
  platform: Record<string, Object>;
}

interface RankedRemoteWorkspaceCandidate {
  source: HostDedupSource;
  workspace: Workspace;
  identity: RemoteServerIdentity;
  dedupKeys: string[];
  carrierRank: number;
  activityScore: number;
  activityTimestamp: number;
}

interface RemoteServerBucket {
  serverKey: string;
  serverLabel: string;
  primarySource: HostDedupSource;
  primaryRank: number;
  connected: boolean;
  offlineSince: number;
  workspaces: Workspace[];
  carrierHostIds: Map<string, string>;
  bots: HomeRow[];
}

function readRawString(raw: Record<string, Object>, key: string): string {
  const val = raw[key];
  return typeof val === 'string' ? val.trim() : '';
}

function readRawNumber(raw: Record<string, Object>, key: string): number {
  const val = raw[key];
  return typeof val === 'number' && Number.isFinite(val) ? val : 0;
}

function normalizeServerLabel(label: string): string {
  return label.trim().toLowerCase().replace(/\s+/g, ' ');
}

export function normalizeRemotePath(rawPath: string): string {
  const trimmed = rawPath.trim();
  if (!trimmed) {
    return '';
  }
  const normalized = trimmed.replace(/\\/g, '/');
  if (normalized.length > 1 && normalized.endsWith('/')) {
    return normalized.replace(/\/+$/, '');
  }
  return normalized;
}

export function readWorkspaceExecutionHostId(ws: Workspace): string {
  const execId = readRawString(ws.raw, 'executionHostId');
  if (execId) {
    return execId;
  }
  const hostId = readRawString(ws.raw, 'hostId');
  if (hostId.startsWith('runtime:') || hostId.startsWith('ssh:')) {
    return hostId;
  }
  return '';
}

function findRelayedServerInfo(
  relayedHosts: RelayedServerInfo[],
  executionHostId: string
): RelayedServerInfo | undefined {
  if (!executionHostId) {
    return undefined;
  }
  for (let i = 0; i < relayedHosts.length; i++) {
    if (relayedHosts[i].hostId === executionHostId) {
      return relayedHosts[i];
    }
  }
  return undefined;
}

export function resolveRelayedServerIdentity(
  hostId: string,
  executionHostId: string,
  relayedHosts: RelayedServerInfo[],
  sshTargetLabels?: Map<string, string>,
  fallbackLabel: string = '',
  fallbackInstallationId: string = '',
  fallbackIsWsl: boolean = false
): RemoteServerIdentity {
  if (executionHostId.startsWith('runtime:')) {
    const info = findRelayedServerInfo(relayedHosts, executionHostId);
    const installationId = fallbackInstallationId || (info ? info.installationId : '');
    const isWsl = fallbackIsWsl || (info ? info.isWsl : false);
    const label = fallbackLabel || (info ? info.label : '') || executionHostId;
    let serverKey: string;
    if (installationId) {
      serverKey = `install:${installationId}`;
    } else if (!isWsl) {
      const normLabel = normalizeServerLabel(label);
      serverKey = normLabel ? `relay:${normLabel}` : `relay-id:${hostId}:${executionHostId}`;
    } else {
      serverKey = `wsl:${hostId}:${executionHostId}`;
    }
    return {
      serverKey,
      serverLabel: label,
      installationId,
      isWsl,
      isRemote: true,
      executionHostId
    };
  }

  if (executionHostId.startsWith('ssh:')) {
    const targetId = executionHostId.slice('ssh:'.length).trim();
    const mappedLabel = sshTargetLabels ? (sshTargetLabels.get(targetId) ?? '') : '';
    const label = mappedLabel || fallbackLabel || targetId || executionHostId;
    const normLabel = normalizeServerLabel(label || targetId);
    return {
      serverKey: `ssh:${normLabel}`,
      serverLabel: label,
      installationId: '',
      isWsl: false,
      isRemote: true,
      executionHostId
    };
  }

  return {
    serverKey: '',
    serverLabel: '',
    installationId: '',
    isWsl: false,
    isRemote: false,
    executionHostId: ''
  };
}

export function resolveWorkspaceRemoteIdentity(
  hostId: string,
  ws: Workspace,
  relayedHosts: RelayedServerInfo[],
  sshTargetLabels?: Map<string, string>
): RemoteServerIdentity {
  const execHostId = readWorkspaceExecutionHostId(ws);
  const isRelayed = ws.raw['relayedServer'] === true;
  const isWsl = ws.raw['relayedWsl'] === true;
  const rawLabel = readRawString(ws.raw, 'executionHost');
  const rawInstallId = readRawString(ws.raw, 'executionHostInstallationId');
  if (execHostId.startsWith('runtime:') || execHostId.startsWith('ssh:')) {
    return resolveRelayedServerIdentity(
      hostId,
      execHostId,
      relayedHosts,
      sshTargetLabels,
      rawLabel,
      rawInstallId,
      isWsl
    );
  }
  if (isRelayed) {
    const label = rawLabel || ws.repo || hostId;
    const serverKey = rawInstallId
      ? `install:${rawInstallId}`
      : (!isWsl ? `relay:${normalizeServerLabel(label)}` : `wsl:${hostId}:${label}`);
    return {
      serverKey,
      serverLabel: label,
      installationId: rawInstallId,
      isWsl,
      isRemote: true,
      executionHostId: execHostId
    };
  }
  return {
    serverKey: '',
    serverLabel: '',
    installationId: '',
    isWsl: false,
    isRemote: false,
    executionHostId: ''
  };
}

export function remoteWorkspaceDedupKeys(serverKey: string, ws: Workspace): string[] {
  const keys: string[] = [];
  const normPath = normalizeRemotePath(ws.path);
  if (serverKey.startsWith('ssh:')) {
    if (normPath) {
      keys.push(`${serverKey}|path:${normPath}`);
    } else if (ws.id) {
      keys.push(`${serverKey}|id:${ws.id}`);
    }
    return keys;
  }
  if (ws.id) {
    keys.push(`${serverKey}|id:${ws.id}`);
  }
  if (normPath) {
    keys.push(`${serverKey}|path:${normPath}`);
  }
  return keys;
}

function relayCarrierRank(source: HostDedupSource, identity: RemoteServerIdentity): number {
  if (!source.connected) {
    return 0;
  }
  if (identity.executionHostId.startsWith('runtime:')) {
    const info = findRelayedServerInfo(source.relayedHosts, identity.executionHostId);
    if (info && info.relay === 'ready' && !info.stoppedOnDesktop && !info.unavailableOnDesktop) {
      return 3;
    }
    return 2;
  }
  return 2;
}

function workspaceActivityScore(ws: Workspace): number {
  let score = 0;
  if (ws.raw['unread'] === true) {
    score += 40;
  }
  if (ws.raw['isActive'] === true) {
    score += 10;
  }
  for (let i = 0; i < ws.agents.length; i++) {
    const agent = ws.agents[i];
    if ((agent.needsYou ?? 0) > 0 || agent.state === 'waiting' || agent.state === 'blocked' || agent.state === 'permission') {
      score += 100;
    } else if (agent.state === 'working' || agent.state === 'monitoring') {
      score += 60;
    } else {
      score += 20;
    }
  }
  const terminals = readRawNumber(ws.raw, 'liveTerminalCount');
  if (terminals > 0) {
    score += Math.min(terminals, 10) * 5;
  }
  return score;
}

function workspaceActivityTimestamp(ws: Workspace): number {
  const lastActivity = readRawNumber(ws.raw, 'lastActivityAt');
  const lastOutput = readRawNumber(ws.raw, 'lastOutputAt');
  let best = Math.max(lastActivity, lastOutput);
  const rawAgents = ws.raw['agents'];
  if (Array.isArray(rawAgents)) {
    const items = rawAgents as Object[];
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      if (item && typeof item === 'object' && !Array.isArray(item)) {
        const rec = item as Record<string, Object>;
        const updatedAt = readRawNumber(rec, 'updatedAt');
        const stateStartedAt = readRawNumber(rec, 'stateStartedAt');
        const at = Math.max(updatedAt, stateStartedAt);
        if (at > best) {
          best = at;
        }
      }
    }
  }
  return best;
}

function compareRemoteCandidates(
  a: RankedRemoteWorkspaceCandidate,
  b: RankedRemoteWorkspaceCandidate
): number {
  if (b.carrierRank !== a.carrierRank) {
    return b.carrierRank - a.carrierRank;
  }
  if (b.activityScore !== a.activityScore) {
    return b.activityScore - a.activityScore;
  }
  if (b.activityTimestamp !== a.activityTimestamp) {
    return b.activityTimestamp - a.activityTimestamp;
  }
  return a.source.hostOrder - b.source.hostOrder;
}

function collectDirectInstallationIds(sources: HostDedupSource[]): Set<string> {
  const directIds = new Set<string>();
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    if (src.directInstallationId && (src.connected || src.localWorkspaces.length > 0)) {
      directIds.add(src.directInstallationId);
    }
  }
  return directIds;
}

function selectWinningRemoteCandidates(
  sources: HostDedupSource[],
  directInstallationIds: Set<string>
): RankedRemoteWorkspaceCandidate[] {
  const allCandidates: RankedRemoteWorkspaceCandidate[] = [];
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    const combined: Workspace[] = src.localWorkspaces.slice();
    const seenIds = new Set<string>(combined.map((w: Workspace) => w.id));
    if (src.connected) {
      for (let j = 0; j < src.relayedWorkspaces.length; j++) {
        const relayed = src.relayedWorkspaces[j];
        if (!seenIds.has(relayed.id)) {
          seenIds.add(relayed.id);
          combined.push(relayed);
        }
      }
    }
    for (let j = 0; j < combined.length; j++) {
      const ws = combined[j];
      const identity = resolveWorkspaceRemoteIdentity(src.hostId, ws, src.relayedHosts, src.sshTargetLabels);
      if (!identity.isRemote || identity.isWsl) {
        continue;
      }
      if (identity.installationId && directInstallationIds.has(identity.installationId)) {
        continue;
      }
      const dedupKeys = remoteWorkspaceDedupKeys(identity.serverKey, ws);
      if (dedupKeys.length === 0) {
        continue;
      }
      allCandidates.push({
        source: src,
        workspace: ws,
        identity,
        dedupKeys,
        carrierRank: relayCarrierRank(src, identity),
        activityScore: workspaceActivityScore(ws),
        activityTimestamp: workspaceActivityTimestamp(ws)
      });
    }
  }

  allCandidates.sort(compareRemoteCandidates);

  const claimedKeys = new Set<string>();
  const winners: RankedRemoteWorkspaceCandidate[] = [];
  for (let i = 0; i < allCandidates.length; i++) {
    const cand = allCandidates[i];
    let duplicate = false;
    for (let k = 0; k < cand.dedupKeys.length; k++) {
      if (claimedKeys.has(cand.dedupKeys[k])) {
        duplicate = true;
        break;
      }
    }
    if (duplicate) {
      continue;
    }
    for (let k = 0; k < cand.dedupKeys.length; k++) {
      claimedKeys.add(cand.dedupKeys[k]);
    }
    winners.push(cand);
  }
  return winners;
}

/**
 * Builds cross-host deduplicated `FeedCatalog[]` for Home Feed, Agents tab, and badge counts.
 * Local & WSL workspaces stay on their desktop; shared SSH/relayed workspaces appear only once
 * under the best live carrier desktop (or directly paired host).
 */
export function buildDeduplicatedFeedCatalogs(sources: HostDedupSource[]): FeedCatalog[] {
  const directInstallationIds = collectDirectInstallationIds(sources);
  const winningRemote = selectWinningRemoteCandidates(sources, directInstallationIds);
  const remoteByHost = new Map<string, Workspace[]>();
  for (let i = 0; i < winningRemote.length; i++) {
    const win = winningRemote[i];
    let list = remoteByHost.get(win.source.hostId);
    if (!list) {
      list = [];
      remoteByHost.set(win.source.hostId, list);
    }
    list.push(win.workspace);
  }

  const catalogs: FeedCatalog[] = [];
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    const rows: object[] = [];
    const seenIds = new Set<string>();

    for (let j = 0; j < src.localWorkspaces.length; j++) {
      const ws = src.localWorkspaces[j];
      const identity = resolveWorkspaceRemoteIdentity(src.hostId, ws, src.relayedHosts, src.sshTargetLabels);
      if (identity.isRemote && !identity.isWsl) {
        continue;
      }
      if (!seenIds.has(ws.id)) {
        seenIds.add(ws.id);
        rows.push(ws.raw);
      }
    }

    if (src.connected) {
      for (let j = 0; j < src.relayedWorkspaces.length; j++) {
        const ws = src.relayedWorkspaces[j];
        const identity = resolveWorkspaceRemoteIdentity(src.hostId, ws, src.relayedHosts, src.sshTargetLabels);
        if (!identity.isWsl) {
          continue;
        }
        if (identity.installationId && directInstallationIds.has(identity.installationId)) {
          continue;
        }
        if (!seenIds.has(ws.id)) {
          seenIds.add(ws.id);
          rows.push(ws.raw);
        }
      }
    }

    const wonRemote = remoteByHost.get(src.hostId);
    if (wonRemote) {
      for (let j = 0; j < wonRemote.length; j++) {
        const ws = wonRemote[j];
        if (!seenIds.has(ws.id)) {
          seenIds.add(ws.id);
          rows.push(ws.raw);
        }
      }
    }

    if (rows.length > 0 || src.localWorkspaces.length > 0) {
      catalogs.push({
        id: src.hostId,
        name: src.hostName,
        connected: src.connected,
        offlineSince: src.offlineSince > 0 ? src.offlineSince : undefined,
        workspaces: rows
      });
    }
  }
  return catalogs;
}

/**
 * Builds merged `WorkspaceHostInput[]` for the unified Workspaces tab:
 * - Each paired desktop keeps its own local + WSL workspaces.
 * - Remote non-WSL SSH/relayed servers are merged across desktops into one group per remote server
 *   (and omitted if already directly paired as a standalone host), with per-workspace carrier routing.
 */
export function buildMergedWorkspaceHostInputs(sources: HostDedupSource[]): WorkspaceHostInput[] {
  const directInstallationIds = collectDirectInstallationIds(sources);
  const winningRemote = selectWinningRemoteCandidates(sources, directInstallationIds);
  const inputs: WorkspaceHostInput[] = [];

  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    const kept: Workspace[] = [];
    const seenIds = new Set<string>();
    for (let j = 0; j < src.localWorkspaces.length; j++) {
      const ws = src.localWorkspaces[j];
      const identity = resolveWorkspaceRemoteIdentity(src.hostId, ws, src.relayedHosts, src.sshTargetLabels);
      if (identity.isRemote && !identity.isWsl) {
        continue;
      }
      if (!seenIds.has(ws.id)) {
        seenIds.add(ws.id);
        kept.push(ws);
      }
    }
    if (src.connected) {
      for (let j = 0; j < src.relayedWorkspaces.length; j++) {
        const ws = src.relayedWorkspaces[j];
        const identity = resolveWorkspaceRemoteIdentity(src.hostId, ws, src.relayedHosts, src.sshTargetLabels);
        if (!identity.isWsl) {
          continue;
        }
        if (identity.installationId && directInstallationIds.has(identity.installationId)) {
          continue;
        }
        if (!seenIds.has(ws.id)) {
          seenIds.add(ws.id);
          kept.push(ws);
        }
      }
    }
    if (kept.length === 0 && src.localWorkspaces.length === 0 && src.relayedWorkspaces.length === 0) {
      continue;
    }
    inputs.push({
      groupKey: `host:${src.hostId}`,
      isRemoteGroup: false,
      hostId: src.hostId,
      hostName: src.hostName,
      connected: src.connected,
      offlineSince: src.offlineSince,
      workspaces: kept,
      bots: src.bots,
      ui: src.ui,
      settings: src.settings,
      platform: src.platform
    });
  }

  const buckets = new Map<string, RemoteServerBucket>();
  const bucketOrder: string[] = [];
  for (let i = 0; i < winningRemote.length; i++) {
    const win = winningRemote[i];
    const key = win.identity.serverKey;
    let bucket = buckets.get(key);
    if (!bucket) {
      bucket = {
        serverKey: key,
        serverLabel: win.identity.serverLabel || key,
        primarySource: win.source,
        primaryRank: win.carrierRank,
        connected: win.source.connected,
        offlineSince: win.source.connected ? 0 : win.source.offlineSince,
        workspaces: [],
        carrierHostIds: new Map<string, string>(),
        bots: []
      };
      buckets.set(key, bucket);
      bucketOrder.push(key);
    } else {
      if (win.source.connected) {
        bucket.connected = true;
        bucket.offlineSince = 0;
      }
      if (win.carrierRank > bucket.primaryRank) {
        bucket.primarySource = win.source;
        bucket.primaryRank = win.carrierRank;
      }
    }
    bucket.workspaces.push(win.workspace);
    const execId = win.identity.executionHostId;
    bucket.carrierHostIds.set(`${execId}:${win.workspace.id}`, win.source.hostId);
    if (!bucket.carrierHostIds.has(win.workspace.id)) {
      bucket.carrierHostIds.set(win.workspace.id, win.source.hostId);
    }
    for (let b = 0; b < win.source.bots.length; b++) {
      const botRow = win.source.bots[b];
      if (botRow.executionHostId === execId && botRow.workspace === win.workspace.id) {
        bucket.bots.push(botRow);
      }
    }
  }

  for (let i = 0; i < bucketOrder.length; i++) {
    const bucket = buckets.get(bucketOrder[i]);
    if (!bucket || bucket.workspaces.length === 0) {
      continue;
    }
    inputs.push({
      groupKey: `remote:${bucket.serverKey}`,
      isRemoteGroup: true,
      hostId: bucket.primarySource.hostId,
      hostName: bucket.serverLabel,
      connected: bucket.connected,
      offlineSince: bucket.offlineSince,
      workspaces: bucket.workspaces,
      workspaceCarrierHostIds: bucket.carrierHostIds,
      bots: bucket.bots,
      ui: bucket.primarySource.ui,
      settings: bucket.primarySource.settings,
      platform: bucket.primarySource.platform
    });
  }

  return inputs;
}

export interface BotDedupHostContext {
  directInstallationIdByHost: Map<string, string>;
  relayedHostsByHost: Map<string, RelayedServerInfo[]>;
  sshTargetLabelsByHost?: Map<string, Map<string, string>>;
  connectedHostIds: Set<string>;
}

export interface MergedBotGroup {
  groupKey: string;
  isRemoteGroup: boolean;
  hostId: string;
  hostName: string;
  connected: boolean;
  offlineSince: number;
  bots: HomeRow[];
}

interface RankedRemoteBotCandidate {
  source: HostDedupSource;
  row: HomeRow;
  identity: RemoteServerIdentity;
  dedupKeys: string[];
  carrierRank: number;
  activityScore: number;
  activityTimestamp: number;
}

interface RemoteBotServerBucket {
  serverKey: string;
  serverLabel: string;
  primarySource: HostDedupSource;
  primaryRank: number;
  connected: boolean;
  offlineSince: number;
  bots: HomeRow[];
}

function botRowActivityScore(row: HomeRow): number {
  let score = 0;
  if ((row.needsYou ?? 0) > 0) {
    score += 100;
  }
  if (
    row.state === 'working' ||
    row.state === 'monitoring' ||
    row.dot === 'working' ||
    row.dot === 'monitoring'
  ) {
    score += 60;
  }
  if (row.unread) {
    score += 40;
  }
  if (!row.paused) {
    score += 10;
  }
  return score;
}

function botRelayCarrierRank(
  connected: boolean,
  executionHostId: string,
  relayedHosts: RelayedServerInfo[]
): number {
  if (!connected) {
    return 0;
  }
  if (executionHostId.startsWith('runtime:')) {
    const info = findRelayedServerInfo(relayedHosts, executionHostId);
    if (info && info.relay === 'ready' && !info.stoppedOnDesktop && !info.unavailableOnDesktop) {
      return 3;
    }
    return 2;
  }
  return 2;
}

function botRemoteDedupKeys(identity: RemoteServerIdentity, botIdentity: string): string[] {
  const keys: string[] = [];
  if (!botIdentity) {
    return keys;
  }
  if (identity.serverKey) {
    keys.push(`${identity.serverKey}|bot:${botIdentity}`);
  }
  if (identity.installationId && !identity.isWsl && identity.serverLabel) {
    const normLabel = normalizeServerLabel(identity.serverLabel);
    if (normLabel) {
      keys.push(`relay:${normLabel}|bot:${botIdentity}`);
    }
  }
  return keys;
}

function compareRemoteBotCandidates(a: RankedRemoteBotCandidate, b: RankedRemoteBotCandidate): number {
  if (a.carrierRank !== b.carrierRank) {
    return a.carrierRank - b.carrierRank;
  }
  if (a.activityScore !== b.activityScore) {
    return a.activityScore - b.activityScore;
  }
  if (a.activityTimestamp !== b.activityTimestamp) {
    return a.activityTimestamp - b.activityTimestamp;
  }
  return b.source.hostOrder - a.source.hostOrder;
}

function selectWinningRemoteBotCandidates(
  sources: HostDedupSource[],
  directInstallationIds: Set<string>,
  liveDirectBotIds: Set<string>
): RankedRemoteBotCandidate[] {
  const candidates: RankedRemoteBotCandidate[] = [];
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    for (let j = 0; j < src.bots.length; j++) {
      const row = src.bots[j];
      const execId = row.executionHostId ?? '';
      if (!execId.startsWith('runtime:') && !execId.startsWith('ssh:')) {
        continue;
      }
      const identity = resolveRelayedServerIdentity(
        src.hostId,
        execId,
        src.relayedHosts,
        src.sshTargetLabels,
        row.executionHost ?? ''
      );
      if (!identity.isRemote || identity.isWsl) {
        continue;
      }
      if (identity.installationId && directInstallationIds.has(identity.installationId)) {
        continue;
      }
      if (row.botId && liveDirectBotIds.has(row.botId)) {
        continue;
      }
      const botIdentity = row.botId || row.workspace || row.key || '';
      const dedupKeys = botRemoteDedupKeys(identity, botIdentity);
      const effectiveConnected = src.connected && !row.offline;
      candidates.push({
        source: src,
        row,
        identity,
        dedupKeys,
        carrierRank: botRelayCarrierRank(effectiveConnected, execId, src.relayedHosts),
        activityScore: botRowActivityScore(row),
        activityTimestamp: row.activityAt ?? 0
      });
    }
  }

  const winners: RankedRemoteBotCandidate[] = [];
  const keyToWinnerIndex = new Map<string, number>();

  for (let i = 0; i < candidates.length; i++) {
    const cand = candidates[i];
    let existingIdx = -1;
    for (let k = 0; k < cand.dedupKeys.length; k++) {
      const found = keyToWinnerIndex.get(cand.dedupKeys[k]);
      if (found !== undefined) {
        existingIdx = found;
        break;
      }
    }
    if (existingIdx < 0) {
      const idx = winners.length;
      winners.push(cand);
      for (let k = 0; k < cand.dedupKeys.length; k++) {
        keyToWinnerIndex.set(cand.dedupKeys[k], idx);
      }
    } else if (compareRemoteBotCandidates(cand, winners[existingIdx]) > 0) {
      winners[existingIdx] = cand;
      for (let k = 0; k < cand.dedupKeys.length; k++) {
        keyToWinnerIndex.set(cand.dedupKeys[k], existingIdx);
      }
    } else {
      for (let k = 0; k < cand.dedupKeys.length; k++) {
        if (!keyToWinnerIndex.has(cand.dedupKeys[k])) {
          keyToWinnerIndex.set(cand.dedupKeys[k], existingIdx);
        }
      }
    }
  }

  return winners;
}

/**
 * Builds merged `MergedBotGroup[]` for the Bots tab (1:1 mirror of `buildMergedWorkspaceHostInputs`):
 * - Each paired desktop keeps its own local + WSL bots.
 * - Non-WSL remote (`runtime:` / `ssh:`) bots are deduplicated across carrier desktops
 *   (and omitted when that server is directly paired & connected), then grouped into one group per remote server.
 */
export function buildMergedBotGroups(sources: HostDedupSource[]): MergedBotGroup[] {
  const directInstallationIds = collectDirectInstallationIds(sources);
  const liveDirectBotIds = new Set<string>();
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    if (!src.connected) {
      continue;
    }
    for (let j = 0; j < src.bots.length; j++) {
      const row = src.bots[j];
      if (!row.executionHostId && !row.offline && row.botId) {
        liveDirectBotIds.add(row.botId);
      }
    }
  }
  const winningRemote = selectWinningRemoteBotCandidates(sources, directInstallationIds, liveDirectBotIds);
  const liveRelayedInstallIds = new Set<string>();
  const liveConnectedBotIds = new Set<string>(liveDirectBotIds);
  for (let i = 0; i < winningRemote.length; i++) {
    const win = winningRemote[i];
    if (win.carrierRank > 0) {
      if (win.identity.installationId) {
        liveRelayedInstallIds.add(win.identity.installationId);
      }
      if (win.row.botId) {
        liveConnectedBotIds.add(win.row.botId);
      }
    }
  }

  const groups: MergedBotGroup[] = [];
  for (let i = 0; i < sources.length; i++) {
    const src = sources[i];
    const kept: HomeRow[] = [];
    const seenBotKeys = new Set<string>();
    for (let j = 0; j < src.bots.length; j++) {
      const row = src.bots[j];
      const execId = row.executionHostId ?? '';
      if (execId.startsWith('runtime:') || execId.startsWith('ssh:')) {
        const identity = resolveRelayedServerIdentity(
          src.hostId,
          execId,
          src.relayedHosts,
          src.sshTargetLabels,
          row.executionHost ?? ''
        );
        if (!identity.isWsl) {
          continue;
        }
        if (identity.installationId && directInstallationIds.has(identity.installationId)) {
          continue;
        }
        if (row.botId && liveDirectBotIds.has(row.botId)) {
          continue;
        }
      } else if (
        !src.connected &&
        ((src.directInstallationId && liveRelayedInstallIds.has(src.directInstallationId)) ||
          (row.botId && liveConnectedBotIds.has(row.botId)))
      ) {
        continue;
      }
      const botKey = `${execId}|${row.botId || row.workspace || row.key}`;
      if (!seenBotKeys.has(botKey)) {
        seenBotKeys.add(botKey);
        kept.push(row);
      }
    }
    if (kept.length > 0) {
      groups.push({
        groupKey: `host:${src.hostId}`,
        isRemoteGroup: false,
        hostId: src.hostId,
        hostName: src.hostName,
        connected: src.connected,
        offlineSince: src.offlineSince,
        bots: kept
      });
    }
  }

  const buckets = new Map<string, RemoteBotServerBucket>();
  const bucketOrder: string[] = [];
  for (let i = 0; i < winningRemote.length; i++) {
    const win = winningRemote[i];
    const key = win.identity.serverKey;
    let bucket = buckets.get(key);
    if (!bucket) {
      bucket = {
        serverKey: key,
        serverLabel: win.identity.serverLabel || key,
        primarySource: win.source,
        primaryRank: win.carrierRank,
        connected: win.source.connected && !win.row.offline,
        offlineSince: win.source.connected ? 0 : win.source.offlineSince,
        bots: []
      };
      buckets.set(key, bucket);
      bucketOrder.push(key);
    } else {
      if (win.source.connected && !win.row.offline) {
        bucket.connected = true;
        bucket.offlineSince = 0;
      }
      if (win.carrierRank > bucket.primaryRank) {
        bucket.primarySource = win.source;
        bucket.primaryRank = win.carrierRank;
      }
    }
    bucket.bots.push(win.row);
  }

  for (let i = 0; i < bucketOrder.length; i++) {
    const bucket = buckets.get(bucketOrder[i]);
    if (!bucket || bucket.bots.length === 0) {
      continue;
    }
    groups.push({
      groupKey: `remote:${bucket.serverKey}`,
      isRemoteGroup: true,
      hostId: bucket.primarySource.hostId,
      hostName: bucket.serverLabel,
      connected: bucket.connected,
      offlineSince: bucket.offlineSince,
      bots: bucket.bots
    });
  }

  return groups;
}

/**
 * Deduplicates Bot rows when multiple connected desktops relay the same remote server
 * (or when that server is also paired directly).
 */
export function deduplicateBotRowsAcrossHosts(
  rows: HomeRow[],
  ctx: BotDedupHostContext
): HomeRow[] {
  const directConnectedInstallIds = new Set<string>();
  ctx.directInstallationIdByHost.forEach((installId: string, hostId: string) => {
    if (installId && ctx.connectedHostIds.has(hostId)) {
      directConnectedInstallIds.add(installId);
    }
  });
  const liveDirectBotIds = new Set<string>();
  const liveConnectedBotIds = new Set<string>();
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const hostId = row.hostId ?? '';
    const execId = row.executionHostId ?? '';
    if (row.botId && ctx.connectedHostIds.has(hostId) && !row.offline) {
      liveConnectedBotIds.add(row.botId);
      if (!execId) {
        liveDirectBotIds.add(row.botId);
      }
    }
  }

  const keyToWinnerRowIdx = new Map<string, number>();
  const rowScoreByIdx: number[] = [];
  const rowTimestampByIdx: number[] = [];
  const rowDedupKeys: string[][] = [];
  const skippedIndices = new Set<number>();

  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const hostId = row.hostId ?? '';
    const execId = row.executionHostId ?? '';
    const botIdentity = row.botId || row.workspace || row.key || '';
    const connected = ctx.connectedHostIds.has(hostId) && !row.offline;
    const activityScore = botRowActivityScore(row);
    const activityTimestamp = row.activityAt ?? 0;

    let dedupKeys: string[] = [];
    let carrierRank = connected ? 2 : 0;

    if (!execId) {
      if (!connected && row.botId && liveConnectedBotIds.has(row.botId)) {
        skippedIndices.add(i);
        rowDedupKeys.push([]);
        rowScoreByIdx.push(0);
        rowTimestampByIdx.push(0);
        continue;
      }
      const directInstall = ctx.directInstallationIdByHost.get(hostId) ?? '';
      if (directInstall && botIdentity) {
        dedupKeys = [`install:${directInstall}|bot:${botIdentity}`];
        carrierRank = connected ? 4 : 1;
      }
    } else if (execId.startsWith('runtime:') || execId.startsWith('ssh:')) {
      const relayedHosts = ctx.relayedHostsByHost.get(hostId) ?? [];
      const sshLabels = ctx.sshTargetLabelsByHost ? ctx.sshTargetLabelsByHost.get(hostId) : undefined;
      const identity = resolveRelayedServerIdentity(
        hostId,
        execId,
        relayedHosts,
        sshLabels,
        row.executionHost ?? ''
      );
      if (!identity.isWsl && botIdentity) {
        if (
          (identity.installationId && directConnectedInstallIds.has(identity.installationId)) ||
          (row.botId && liveDirectBotIds.has(row.botId))
        ) {
          skippedIndices.add(i);
          rowDedupKeys.push([]);
          rowScoreByIdx.push(0);
          rowTimestampByIdx.push(0);
          continue;
        }
        dedupKeys = botRemoteDedupKeys(identity, botIdentity);
        carrierRank = botRelayCarrierRank(connected, execId, relayedHosts);
      }
    }

    const totalScore = carrierRank * 1000 + activityScore;
    rowDedupKeys.push(dedupKeys);
    rowScoreByIdx.push(totalScore);
    rowTimestampByIdx.push(activityTimestamp);

    if (dedupKeys.length === 0) {
      continue;
    }

    let existingIdx = -1;
    for (let k = 0; k < dedupKeys.length; k++) {
      const found = keyToWinnerRowIdx.get(dedupKeys[k]);
      if (found !== undefined) {
        existingIdx = found;
        break;
      }
    }

    if (existingIdx < 0) {
      for (let k = 0; k < dedupKeys.length; k++) {
        keyToWinnerRowIdx.set(dedupKeys[k], i);
      }
    } else {
      const prevScore = rowScoreByIdx[existingIdx];
      const prevTs = rowTimestampByIdx[existingIdx];
      const beatsExisting = totalScore > prevScore || (totalScore === prevScore && activityTimestamp > prevTs);
      if (beatsExisting) {
        skippedIndices.add(existingIdx);
        const oldKeys = rowDedupKeys[existingIdx];
        for (let k = 0; k < oldKeys.length; k++) {
          keyToWinnerRowIdx.set(oldKeys[k], i);
        }
        for (let k = 0; k < dedupKeys.length; k++) {
          keyToWinnerRowIdx.set(dedupKeys[k], i);
        }
      } else {
        skippedIndices.add(i);
        for (let k = 0; k < dedupKeys.length; k++) {
          if (!keyToWinnerRowIdx.has(dedupKeys[k])) {
            keyToWinnerRowIdx.set(dedupKeys[k], existingIdx);
          }
        }
      }
    }
  }

  const out: HomeRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    if (!skippedIndices.has(i)) {
      out.push(rows[i]);
    }
  }
  return out;
}

import { appLog } from '../platform/diagnostic-log-service';
import { agentRows, HomeRow } from '../mobile/orca-mobile';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import {
  ExecutionHostTargetInfo,
  RelayedWorkspaceRouteEntry
} from '../transport/execution-host-router';
import { isRuntimeExecutionHostId } from '../transport/transport-types';
import { Workspace } from './agent-catalog-service';

export const MOBILE_RELAY_HOSTS_LIST_METHOD = 'mobileRelay.hosts.list';
export const MOBILE_RELAY_HOST_WORKTREES_METHOD = 'mobileRelay.hosts.worktrees';
export const MOBILE_RELAY_HOSTS_UNWATCH_ROWS_METHOD = 'mobileRelay.hosts.unwatchRows';
export const MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY = 'mobile.desktop-relay.v1';
export const MOBILE_RELAY_HOST_WORKTREE_DELTAS_RUNTIME_CAPABILITY = 'mobile.relay-host-worktree-deltas.v1';
export const MOBILE_RELAY_HOSTS_CHANGED_EVENT_RUNTIME_CAPABILITY = 'mobile.relay-hosts-changed-event.v1';
export const MOBILE_RELAY_HOST_ROWS_CHANGED_EVENT_RUNTIME_CAPABILITY = 'mobile.relay-host-rows-changed-event.v1';
export const MOBILE_RELAY_HOST_ROWS_TOO_LARGE_CAPABILITY = 'mobile.relay-host-rows-too-large.v1';
export const MOBILE_RELAY_HOST_ROWS_SERVER_DELTA_CAPABILITY = 'mobile.relay-host-rows-server-delta.v1';

export interface RelayedServerInfo extends ExecutionHostTargetInfo {
  hostId: string;
  label: string;
  health: string;
  relay: string;
  installationId: string;
  isWsl: boolean;
  wslDistro: string;
  rowChanges: boolean;
  managedOverSsh: boolean;
  stoppedOnDesktop: boolean;
  unavailableOnDesktop: boolean;
}

export interface RelayedServerTooLargeEntry {
  desktopHostId: string;
  hostId: string;
  label: string;
}

export interface RelayedServerWorktreesSnapshot {
  workspaces: Workspace[];
  tooLargeServers: RelayedServerTooLargeEntry[];
  hosts: RelayedServerInfo[];
}

function stringField(record: Record<string, Object>, key: string, fallback: string = ''): string {
  const val = record[key];
  return typeof val === 'string' ? val : fallback;
}

function parseRelayedServerInfo(raw: Object): RelayedServerInfo | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    return null;
  }
  const rec = raw as Record<string, Object>;
  const hostId = stringField(rec, 'hostId');
  const label = stringField(rec, 'label');
  if (!isRuntimeExecutionHostId(hostId)) {
    return null;
  }
  const wsl = rec['wsl'];
  const isWsl = wsl !== undefined && wsl !== null && typeof wsl === 'object' && !Array.isArray(wsl);
  const wslDistro = isWsl ? stringField(wsl as Record<string, Object>, 'distro') : '';
  return {
    hostId,
    label: label || hostId,
    health: stringField(rec, 'health', 'error'),
    relay: stringField(rec, 'relay', 'unavailable'),
    installationId: stringField(rec, 'installationId'),
    isWsl,
    wslDistro,
    rowChanges: rec['rowChanges'] === true,
    managedOverSsh: rec['managedOverSsh'] === true,
    stoppedOnDesktop: rec['stoppedOnDesktop'] === true,
    unavailableOnDesktop: rec['unavailableOnDesktop'] === true
  };
}

function cloneRowWithExecutionHost(
  rawRow: Record<string, Object>,
  server: RelayedServerInfo
): Record<string, Object> {
  const copy: Record<string, Object> = {};
  const keys = Object.keys(rawRow);
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    copy[key] = rawRow[key];
  }
  copy['hostId'] = server.hostId;
  copy['executionHost'] = server.label;
  copy['executionHostId'] = server.hostId;
  copy['relayedServer'] = true;
  if (server.installationId) {
    copy['executionHostInstallationId'] = server.installationId;
  }
  if (server.managedOverSsh) {
    copy['managedOverSsh'] = true;
  }
  if (server.isWsl) {
    copy['relayedWsl'] = true;
  }
  if (server.managedOverSsh) {
    copy['relayedSsh'] = true;
  }
  return copy;
}

function toRelayedWorkspace(rawRow: Record<string, Object>, server: RelayedServerInfo): Workspace | null {
  const id = stringField(rawRow, 'worktreeId') || stringField(rawRow, 'id');
  if (!id) {
    return null;
  }
  const enriched = cloneRowWithExecutionHost(rawRow, server);
  const name =
    stringField(rawRow, 'displayName') ||
    stringField(rawRow, 'name') ||
    stringField(rawRow, 'branch') ||
    id;
  const repo = stringField(rawRow, 'repo') || stringField(rawRow, 'repoName') || server.label;
  const path = stringField(rawRow, 'path');
  const status = stringField(rawRow, 'status') || stringField(rawRow, 'agentStatus') || 'idle';
  const agents = rawRow['isArchived'] === true ? [] : agentRows([enriched]);
  return new Workspace(id, name, repo, path, status, agents, enriched);
}

function pushUnique(list: string[], value: string): void {
  if (value && !list.includes(value)) {
    list.push(value);
  }
}

function collectResourcesFromRecord(
  rec: Record<string, Object>,
  terminals: string[],
  sessions: string[],
  panes: string[]
): void {
  pushUnique(terminals, stringField(rec, 'terminal'));
  pushUnique(terminals, stringField(rec, 'handle'));
  pushUnique(sessions, stringField(rec, 'sessionId'));
  pushUnique(sessions, stringField(rec, 'providerSessionId'));
  pushUnique(panes, stringField(rec, 'paneKey'));
  const pane = stringField(rec, 'pane');
  if (pane) {
    pushUnique(panes, pane);
    if (pane.startsWith('chat:')) {
      pushUnique(sessions, pane.slice('chat:'.length));
    }
  }
}

export function extractRelayedRouteEntries(workspaces: Workspace[]): RelayedWorkspaceRouteEntry[] {
  const entries: RelayedWorkspaceRouteEntry[] = [];
  for (let i = 0; i < workspaces.length; i++) {
    const ws = workspaces[i];
    const execHostId = stringField(ws.raw, 'executionHostId') || stringField(ws.raw, 'hostId');
    if (!ws.id || !isRuntimeExecutionHostId(execHostId)) {
      continue;
    }
    const terminals: string[] = [];
    const sessions: string[] = [];
    const panes: string[] = [];
    collectResourcesFromRecord(ws.raw, terminals, sessions, panes);
    for (let j = 0; j < ws.agents.length; j++) {
      const agent: HomeRow = ws.agents[j];
      if (agent.pane) {
        pushUnique(panes, agent.pane);
        if (agent.pane.startsWith('chat:')) {
          pushUnique(sessions, agent.pane.slice('chat:'.length));
        }
      }
      if (agent.botSession) {
        pushUnique(sessions, agent.botSession);
      }
    }
    const listKeys: string[] = ['tabs', 'sessions', 'terminals', 'agents'];
    for (let k = 0; k < listKeys.length; k++) {
      const rawList = ws.raw[listKeys[k]];
      if (!Array.isArray(rawList)) {
        continue;
      }
      const items = rawList as Object[];
      for (let m = 0; m < items.length; m++) {
        const item = items[m];
        if (item && typeof item === 'object' && !Array.isArray(item)) {
          collectResourcesFromRecord(item as Record<string, Object>, terminals, sessions, panes);
        }
      }
    }
    entries.push({
      worktreeId: ws.id,
      executionHostId: execHostId,
      path: ws.path,
      terminalHandles: terminals,
      sessionIds: sessions,
      paneKeys: panes
    });
  }
  return entries;
}

/**
 * Discovers relayed execution hosts (SSH / WSL / orcad) through a paired desktop
 * (`mobileRelay.hosts.*`), keeps per-server cached rows across transient failures and
 * targeted `relayHostRowsChanged` updates, and tracks `tooLarge` servers.
 */
export class HostRelayServersService {
  private readonly hostsByDesktop: Map<string, RelayedServerInfo[]> = new Map();
  private readonly tooLargeByDesktop: Map<string, Set<string>> = new Map();
  private readonly retryTooLargePending: Set<string> = new Set();
  private readonly rowsByDesktop: Map<string, Map<string, Workspace[]>> = new Map();

  getRelayedHosts(desktopHostId: string): RelayedServerInfo[] {
    return this.hostsByDesktop.get(desktopHostId) ?? [];
  }

  getReadyRelayedHosts(desktopHostId: string): RelayedServerInfo[] {
    return this.getRelayedHosts(desktopHostId).filter((server: RelayedServerInfo) =>
      server.relay === 'ready' && !server.stoppedOnDesktop && !server.unavailableOnDesktop
    );
  }

  requestRetryTooLarge(desktopHostId: string): void {
    if (desktopHostId) {
      this.retryTooLargePending.add(desktopHostId);
    }
  }

  isTooLarge(desktopHostId: string, serverHostId: string): boolean {
    const marked = this.tooLargeByDesktop.get(desktopHostId);
    return marked !== undefined && marked.has(serverHostId);
  }

  getCachedHosts(desktopHostId: string): RelayedServerInfo[] {
    return (this.hostsByDesktop.get(desktopHostId) ?? []).slice();
  }

  getCachedWorkspaces(desktopHostId: string): Workspace[] {
    const hosts = this.hostsByDesktop.get(desktopHostId) ?? [];
    const byServer = this.rowsByDesktop.get(desktopHostId);
    if (!byServer || hosts.length === 0) {
      return [];
    }
    const out: Workspace[] = [];
    for (let i = 0; i < hosts.length; i++) {
      const rows = byServer.get(hosts[i].hostId);
      if (rows) {
        for (let j = 0; j < rows.length; j++) {
          out.push(rows[j]);
        }
      }
    }
    return out;
  }

  clearHost(desktopHostId: string): void {
    this.hostsByDesktop.delete(desktopHostId);
    this.tooLargeByDesktop.delete(desktopHostId);
    this.retryTooLargePending.delete(desktopHostId);
    this.rowsByDesktop.delete(desktopHostId);
  }

  clearAll(): void {
    this.hostsByDesktop.clear();
    this.tooLargeByDesktop.clear();
    this.retryTooLargePending.clear();
    this.rowsByDesktop.clear();
  }

  private markTooLarge(desktopHostId: string, serverHostId: string, tooLarge: boolean): void {
    let set = this.tooLargeByDesktop.get(desktopHostId);
    if (tooLarge) {
      if (!set) {
        set = new Set<string>();
        this.tooLargeByDesktop.set(desktopHostId, set);
      }
      set.add(serverHostId);
    } else if (set) {
      set.delete(serverHostId);
    }
  }

  private buildSnapshot(desktopHostId: string): RelayedServerWorktreesSnapshot {
    const hosts = this.hostsByDesktop.get(desktopHostId) ?? [];
    const byServer = this.rowsByDesktop.get(desktopHostId);
    const workspaces: Workspace[] = [];
    const tooLargeServers: RelayedServerTooLargeEntry[] = [];
    for (let i = 0; i < hosts.length; i++) {
      const server = hosts[i];
      if (this.isTooLarge(desktopHostId, server.hostId)) {
        tooLargeServers.push({
          desktopHostId,
          hostId: server.hostId,
          label: server.label
        });
      }
      const rows = byServer?.get(server.hostId);
      if (rows) {
        for (let j = 0; j < rows.length; j++) {
          workspaces.push(rows[j]);
        }
      }
    }
    return {
      workspaces,
      tooLargeServers,
      hosts: hosts.slice()
    };
  }

  private async fetchServerRows(
    desktopHostId: string,
    server: RelayedServerInfo,
    client: DirectTransport,
    retryTooLarge: boolean,
    supportsTooLarge: boolean
  ): Promise<void> {
    let byServer = this.rowsByDesktop.get(desktopHostId);
    if (!byServer) {
      byServer = new Map<string, Workspace[]>();
      this.rowsByDesktop.set(desktopHostId, byServer);
    }
    if (server.relay !== 'ready' || server.stoppedOnDesktop || server.unavailableOnDesktop) {
      return;
    }
    if (!retryTooLarge && this.isTooLarge(desktopHostId, server.hostId)) {
      return;
    }

    const params: Record<string, Object> = { 'hostId': server.hostId };
    if (retryTooLarge && supportsTooLarge) {
      params['retryTooLarge'] = true;
    }
    try {
      const res = readResult(await client.request(MOBILE_RELAY_HOST_WORKTREES_METHOD, params));
      const isTooLarge = res['tooLarge'] === true;
      this.markTooLarge(desktopHostId, server.hostId, isTooLarge);
      if (isTooLarge) {
        byServer.delete(server.hostId);
        return;
      }
      const rows = res['worktrees'];
      if (!Array.isArray(rows)) {
        // worktrees: null means desktop has not fetched the server's rows yet; preserve last-known rows.
        return;
      }
      const parsedRows: Workspace[] = [];
      const rowList = rows as Object[];
      for (let j = 0; j < rowList.length; j++) {
        const item = rowList[j];
        if (!item || typeof item !== 'object' || Array.isArray(item)) {
          continue;
        }
        const ws = toRelayedWorkspace(item as Record<string, Object>, server);
        if (ws) {
          parsedRows.push(ws);
        }
      }
      byServer.set(server.hostId, parsedRows);
    } catch (err) {
      appLog.warn(
        'OrcaRelayServers',
        `failed reading relayed server worktrees host=${desktopHostId} server=${server.hostId} err=${(err as Error).message}`
      );
    }
  }

  async refreshSingleServerWorktrees(
    desktopHostId: string,
    serverHostId: string,
    client: DirectTransport,
    capabilities: string[]
  ): Promise<RelayedServerWorktreesSnapshot | null> {
    if (!client.isAuthenticated() || !isRuntimeExecutionHostId(serverHostId)) {
      return null;
    }
    const hosts = this.hostsByDesktop.get(desktopHostId) ?? [];
    const target = hosts.find((h: RelayedServerInfo) => h.hostId === serverHostId);
    if (!target) {
      return await this.loadRelayedServerWorktrees(desktopHostId, client, capabilities);
    }
    const supportsTooLarge = capabilities.includes(MOBILE_RELAY_HOST_ROWS_TOO_LARGE_CAPABILITY);
    await this.fetchServerRows(desktopHostId, target, client, false, supportsTooLarge);
    return this.buildSnapshot(desktopHostId);
  }

  async loadRelayedServerWorktrees(
    desktopHostId: string,
    client: DirectTransport,
    capabilities: string[]
  ): Promise<RelayedServerWorktreesSnapshot> {
    const empty: RelayedServerWorktreesSnapshot = {
      workspaces: [],
      tooLargeServers: [],
      hosts: []
    };
    if (!client.isAuthenticated()) {
      return empty;
    }

    const supportsDesktopRelay = capabilities.includes(MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY);
    const supportsWorktreeDeltas = capabilities.includes(MOBILE_RELAY_HOST_WORKTREE_DELTAS_RUNTIME_CAPABILITY);
    const supportsTooLarge = capabilities.includes(MOBILE_RELAY_HOST_ROWS_TOO_LARGE_CAPABILITY);
    const supportsServerDelta = capabilities.includes(MOBILE_RELAY_HOST_ROWS_SERVER_DELTA_CAPABILITY);
    const listPairedServers =
      supportsDesktopRelay || supportsWorktreeDeltas || supportsTooLarge || supportsServerDelta;

    let rawHosts: Object[];
    try {
      const listResult = readResult(await client.request(MOBILE_RELAY_HOSTS_LIST_METHOD));
      const hostsField = listResult['hosts'];
      if (!Array.isArray(hostsField)) {
        this.hostsByDesktop.delete(desktopHostId);
        return empty;
      }
      rawHosts = hostsField as Object[];
    } catch {
      // Desktop predates mobileRelay.hosts.list or has no relayed hosts.
      return empty;
    }

    const parsedHosts: RelayedServerInfo[] = [];
    for (let i = 0; i < rawHosts.length; i++) {
      const info = parseRelayedServerInfo(rawHosts[i]);
      if (!info) {
        continue;
      }
      // Older desktops without desktop-relay / delta / too-large capability only list their WSL hosts.
      if (!info.isWsl && !listPairedServers) {
        continue;
      }
      parsedHosts.push(info);
    }

    if (parsedHosts.length === 0) {
      this.tooLargeByDesktop.delete(desktopHostId);
      this.hostsByDesktop.delete(desktopHostId);
      this.rowsByDesktop.delete(desktopHostId);
      return empty;
    }

    this.hostsByDesktop.set(desktopHostId, parsedHosts);
    const activeServerIds = new Set<string>(parsedHosts.map((h: RelayedServerInfo) => h.hostId));
    const existingRows = this.rowsByDesktop.get(desktopHostId);
    if (existingRows) {
      const staleIds: string[] = [];
      existingRows.forEach((_rows: Workspace[], serverId: string) => {
        if (!activeServerIds.has(serverId)) {
          staleIds.push(serverId);
        }
      });
      for (let i = 0; i < staleIds.length; i++) {
        existingRows.delete(staleIds[i]);
      }
    }

    const retryTooLarge = supportsTooLarge && this.retryTooLargePending.delete(desktopHostId);
    for (let i = 0; i < parsedHosts.length; i++) {
      await this.fetchServerRows(desktopHostId, parsedHosts[i], client, retryTooLarge, supportsTooLarge);
    }

    return this.buildSnapshot(desktopHostId);
  }
}

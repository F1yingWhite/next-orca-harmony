import { appLog } from '../platform/diagnostic-log-service';
import { agentRows } from '../mobile/orca-mobile';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { Workspace } from './agent-catalog-service';

export const MOBILE_RELAY_HOSTS_LIST_METHOD = 'mobileRelay.hosts.list';
export const MOBILE_RELAY_HOST_WORKTREES_METHOD = 'mobileRelay.hosts.worktrees';
export const MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY = 'mobile.desktop-relay.v1';
export const MOBILE_RELAY_HOST_WORKTREE_DELTAS_RUNTIME_CAPABILITY = 'mobile.relay-host-worktree-deltas.v1';

export interface RelayedServerInfo {
  hostId: string;
  label: string;
  health: string;
  relay: string;
  installationId: string;
  managedOverSsh: boolean;
  isWsl: boolean;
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
  if (!hostId || !hostId.startsWith('runtime:')) {
    return null;
  }
  const wsl = rec['wsl'];
  const isWsl = wsl !== undefined && wsl !== null && typeof wsl === 'object';
  return {
    hostId,
    label: label || hostId,
    health: stringField(rec, 'health', 'disconnected'),
    relay: stringField(rec, 'relay', 'unavailable'),
    installationId: stringField(rec, 'installationId'),
    managedOverSsh: rec['managedOverSsh'] === true,
    isWsl,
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
  if (server.managedOverSsh) {
    copy['managedOverSsh'] = true;
  }
  if (server.isWsl) {
    copy['relayedWsl'] = true;
  }
  return copy;
}

function toRelayedWorkspace(rawRow: Record<string, Object>, server: RelayedServerInfo): Workspace | null {
  const id = stringField(rawRow, 'worktreeId') || stringField(rawRow, 'id');
  if (!id) {
    return null;
  }
  const enriched = cloneRowWithExecutionHost(rawRow, server);
  const name = stringField(rawRow, 'displayName') || stringField(rawRow, 'name') || stringField(rawRow, 'branch') || id;
  const repo = stringField(rawRow, 'repo') || stringField(rawRow, 'repoName') || server.label;
  const path = stringField(rawRow, 'path');
  const status = stringField(rawRow, 'status') || stringField(rawRow, 'agentStatus') || 'idle';
  return new Workspace(id, name, repo, path, status, agentRows([enriched]), enriched);
}

/**
 * Discovers relayed paired servers (SSH-managed Orca servers, remote Orca servers, and WSL hosts)
 * through a paired desktop (`mobileRelay.hosts.*`).
 */
export class HostRelayServersService {
  private readonly hostsByDesktop: Map<string, RelayedServerInfo[]> = new Map();
  private readonly tooLargeByDesktop: Map<string, Set<string>> = new Map();
  private readonly retryTooLargePending: Set<string> = new Set();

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

  clearHost(desktopHostId: string): void {
    this.hostsByDesktop.delete(desktopHostId);
    this.tooLargeByDesktop.delete(desktopHostId);
    this.retryTooLargePending.delete(desktopHostId);
  }

  clearAll(): void {
    this.hostsByDesktop.clear();
    this.tooLargeByDesktop.clear();
    this.retryTooLargePending.clear();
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

    // Desktop advertises `mobile.desktop-relay.v1` when it can relay phone requests to servers.
    const relaysToServers = capabilities.length === 0 ||
      capabilities.includes(MOBILE_DESKTOP_RELAY_RUNTIME_CAPABILITY);
    if (!relaysToServers) {
      this.hostsByDesktop.delete(desktopHostId);
      this.tooLargeByDesktop.delete(desktopHostId);
      return empty;
    }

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
      if (info) {
        parsedHosts.push(info);
      }
    }
    this.hostsByDesktop.set(desktopHostId, parsedHosts);

    if (parsedHosts.length === 0) {
      this.tooLargeByDesktop.delete(desktopHostId);
      return empty;
    }

    const retryTooLarge = this.retryTooLargePending.delete(desktopHostId);
    const workspaces: Workspace[] = [];
    const tooLargeServers: RelayedServerTooLargeEntry[] = [];

    for (let i = 0; i < parsedHosts.length; i++) {
      const server = parsedHosts[i];
      if (server.relay !== 'ready' || server.stoppedOnDesktop || server.unavailableOnDesktop) {
        continue;
      }
      // Skip servers already known tooLarge unless the user opened the host screen to retry.
      if (!retryTooLarge && this.isTooLarge(desktopHostId, server.hostId)) {
        tooLargeServers.push({
          desktopHostId,
          hostId: server.hostId,
          label: server.label
        });
        continue;
      }

      const params: Record<string, Object> = { 'hostId': server.hostId };
      try {
        const res = readResult(await client.request(MOBILE_RELAY_HOST_WORKTREES_METHOD, params));
        const isTooLarge = res['tooLarge'] === true;
        this.markTooLarge(desktopHostId, server.hostId, isTooLarge);
        if (isTooLarge) {
          tooLargeServers.push({
            desktopHostId,
            hostId: server.hostId,
            label: server.label
          });
          continue;
        }
        const rows = res['worktrees'];
        if (!Array.isArray(rows)) {
          continue;
        }
        const rowList = rows as Object[];
        for (let j = 0; j < rowList.length; j++) {
          const item = rowList[j];
          if (!item || typeof item !== 'object' || Array.isArray(item)) {
            continue;
          }
          const ws = toRelayedWorkspace(item as Record<string, Object>, server);
          if (ws) {
            workspaces.push(ws);
          }
        }
      } catch (err) {
        appLog.warn(
          'OrcaRelayServers',
          `failed reading relayed server worktrees host=${desktopHostId} server=${server.hostId} err=${(err as Error).message}`
        );
      }
    }

    return {
      workspaces,
      tooLargeServers,
      hosts: parsedHosts
    };
  }
}

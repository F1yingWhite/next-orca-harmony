import { Workspace } from './agent-catalog-service';
import { RelayedServerInfo } from './host-relay-servers-service';

// Resolve ownership across the entire catalog before applying a device filter.
// Keep the transport's relay cache and routes intact for already-open sessions.
export function workspaceCatalogs(
  hostIds: string[],
  connected: string[],
  installations: Map<string, string>,
  local: Map<string, Workspace[]>,
  servers: Map<string, RelayedServerInfo[]>,
  relayed: Map<string, Workspace[]>
): Map<string, Workspace[]> {
  const result = new Map<string, Workspace[]>();
  const direct = new Set<string>();
  const fallback = new Map<string, Set<string>>();
  for (const id of connected) {
    const installation = installations.get(id);
    if (installation && local.has(id)) {
      direct.add(installation);
    }
  }
  for (const id of hostIds) {
    if (!connected.includes(id)) {
      continue;
    }
    const rows = relayed.get(id);
    if (!rows || rows.length === 0) {
      continue;
    }
    const routes = new Map<string, string>();
    for (const server of servers.get(id) ?? []) {
      const key = server.installationId;
      if (server.relay === 'ready' && !server.stoppedOnDesktop && !server.unavailableOnDesktop &&
        (!key || !direct.has(key))) {
        routes.set(server.hostId, key);
      }
    }
    const own = local.get(id) ?? [];
    const seen = new Set<string>(own.map((row: Workspace) => row.id));
    const merged = own.slice();
    for (const row of rows) {
      const key = routes.get(row.raw['executionHostId'] as string);
      if (key === undefined || seen.has(row.id)) {
        continue;
      }
      if (key) {
        const claimed = fallback.get(key) ?? new Set<string>();
        if (claimed.has(row.id)) {
          continue;
        }
        claimed.add(row.id);
        fallback.set(key, claimed);
      }
      merged.push(row);
      seen.add(row.id);
    }
    result.set(id, merged);
  }
  for (const id of hostIds) {
    if (!result.has(id)) {
      const cached = local.get(id) ?? [];
      const claimed = fallback.get(installations.get(id) ?? '');
      result.set(id, claimed ? cached.filter((row: Workspace) => !claimed.has(row.id)) : cached);
    }
  }
  return result;
}

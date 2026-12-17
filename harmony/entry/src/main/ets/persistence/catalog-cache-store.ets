import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { HomeRow } from '../mobile/orca-mobile';
import {
  CachedHostSummary,
  CachedWorkspaceRecord,
  CatalogCacheSnapshot,
  CatalogWorkspaceShape
} from './catalog-cache-models';

export { CachedHostSummary, CachedWorkspaceRecord, CatalogCacheSnapshot, CatalogWorkspaceShape };

const STORE_NAME = 'orca-harmony-catalog-cache';
const SNAPSHOT_KEY = 'catalog_snapshot_v1';
const SNAPSHOT_VERSION = 1;
const SAVE_DEBOUNCE_MS = 2000;
const MAX_SNAPSHOT_BYTES = 262144;
const MAX_HOSTS = 12;
const MAX_BOTS_PER_HOST = 40;
const MAX_WORKSPACES_PER_HOST = 40;
const MAX_AGENTS_PER_WORKSPACE = 16;
const MAX_FEED_AGENTS = 80;
const MAX_AVATAR_URI_LEN = 2048;

function compactHomeRow(row: HomeRow): HomeRow {
  const uri = row.avatarUri && row.avatarUri.length <= MAX_AVATAR_URI_LEN ? row.avatarUri : undefined;
  return {
    key: row.key,
    botId: row.botId,
    hostId: row.hostId,
    desktopName: row.desktopName,
    executionHost: row.executionHost,
    executionHostId: row.executionHostId,
    title: row.title,
    detail: row.detail,
    workspace: row.workspace,
    pane: row.pane,
    age: row.age,
    state: row.state,
    dot: row.dot,
    botSession: row.botSession,
    uploadBotId: row.uploadBotId,
    avatarVersion: row.avatarVersion,
    avatarUri: uri,
    mascot: row.mascot,
    avatarColor: row.avatarColor,
    avatarText: row.avatarText,
    paused: row.paused,
    botAgent: row.botAgent,
    agentType: row.agentType,
    needsYou: row.needsYou,
    unread: row.unread,
    asking: row.asking,
    offline: false,
    stale: row.stale,
    activityAt: row.activityAt
  };
}

function compactWorkspace(ws: CatalogWorkspaceShape): CachedWorkspaceRecord {
  const raw = ws.raw;
  const isArchived = raw['isArchived'] === true;
  const branch = typeof raw['branch'] === 'string' ? (raw['branch'] as string) : '';
  const isFolder = raw['isFolder'] === true || raw['kind'] === 'folder';
  const agents = ws.agents.slice(0, MAX_AGENTS_PER_WORKSPACE).map((row: HomeRow) => compactHomeRow(row));
  return {
    id: ws.id,
    name: ws.name,
    repo: ws.repo,
    path: ws.path,
    status: ws.status,
    isArchived: isArchived,
    branch: branch,
    isFolder: isFolder,
    agents: agents
  };
}

export function hydrateCachedWorkspace(record: CachedWorkspaceRecord): CatalogWorkspaceShape {
  const raw: Record<string, Object> = {
    'worktreeId': record.id,
    'displayName': record.name,
    'repo': record.repo,
    'path': record.path,
    'status': record.status,
    'isArchived': record.isArchived,
    'branch': record.branch,
    'isFolder': record.isFolder
  };
  return {
    id: record.id,
    name: record.name,
    repo: record.repo,
    path: record.path,
    status: record.status,
    agents: Array.isArray(record.agents) ? record.agents : [],
    raw
  };
}

export class CatalogCacheStore {
  private prefs: preferences.Preferences | null = null;
  private saveTimer: number = -1;
  private pendingSnapshot: CatalogCacheSnapshot | null = null;

  constructor(context: common.Context) {
    try {
      this.prefs = preferences.getPreferencesSync(context, { name: STORE_NAME });
    } catch {
      this.prefs = null;
    }
  }

  loadSnapshot(): CatalogCacheSnapshot | null {
    if (!this.prefs) {
      return null;
    }
    try {
      const raw = this.prefs.getSync(SNAPSHOT_KEY, '') as string;
      if (!raw || raw.length === 0) {
        return null;
      }
      const parsed = JSON.parse(raw) as CatalogCacheSnapshot;
      if (!parsed || typeof parsed !== 'object' || parsed.version !== SNAPSHOT_VERSION) {
        return null;
      }
      return {
        version: SNAPSHOT_VERSION,
        savedAt: typeof parsed.savedAt === 'number' ? parsed.savedAt : 0,
        hosts: Array.isArray(parsed.hosts) ? parsed.hosts : [],
        botsByHost: parsed.botsByHost && typeof parsed.botsByHost === 'object' ? parsed.botsByHost : {},
        workspacesByHost: parsed.workspacesByHost && typeof parsed.workspacesByHost === 'object' ? parsed.workspacesByHost : {},
        feedAgents: Array.isArray(parsed.feedAgents) ? parsed.feedAgents : []
      };
    } catch {
      return null;
    }
  }

  scheduleSave<T extends CatalogWorkspaceShape>(
    hosts: CachedHostSummary[],
    botsByHost: Map<string, HomeRow[]>,
    workspacesByHost: Map<string, T[]>,
    feedAgents: HomeRow[]
  ): void {
    if (!this.prefs) {
      return;
    }
    const compactHosts = hosts.slice(0, MAX_HOSTS);
    const botsRecord: Record<string, HomeRow[]> = {};
    botsByHost.forEach((rows: HomeRow[], hostId: string) => {
      if (rows.length > 0) {
        botsRecord[hostId] = rows.slice(0, MAX_BOTS_PER_HOST).map((row: HomeRow) => compactHomeRow(row));
      }
    });
    const wsRecord: Record<string, CachedWorkspaceRecord[]> = {};
    workspacesByHost.forEach((workspaces: T[], hostId: string) => {
      if (workspaces.length > 0) {
        wsRecord[hostId] = workspaces
          .filter((ws: T) => ws.raw['isArchived'] !== true)
          .slice(0, MAX_WORKSPACES_PER_HOST)
          .map((ws: T) => compactWorkspace(ws));
      }
    });
    const compactAgents = feedAgents.slice(0, MAX_FEED_AGENTS).map((row: HomeRow) => compactHomeRow(row));

    this.pendingSnapshot = {
      version: SNAPSHOT_VERSION,
      savedAt: Date.now(),
      hosts: compactHosts,
      botsByHost: botsRecord,
      workspacesByHost: wsRecord,
      feedAgents: compactAgents
    };

    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.flushNow();
    }, SAVE_DEBOUNCE_MS);
  }

  flushNow(): void {
    if (!this.prefs || !this.pendingSnapshot) {
      return;
    }
    const snapshot = this.pendingSnapshot;
    this.pendingSnapshot = null;
    try {
      let serialized = JSON.stringify(snapshot);
      if (serialized.length > MAX_SNAPSHOT_BYTES) {
        // Trim workspaces agents first if snapshot exceeds cap
        const trimmed: CatalogCacheSnapshot = {
          version: snapshot.version,
          savedAt: snapshot.savedAt,
          hosts: snapshot.hosts,
          botsByHost: snapshot.botsByHost,
          workspacesByHost: {},
          feedAgents: snapshot.feedAgents.slice(0, 30)
        };
        serialized = JSON.stringify(trimmed);
        if (serialized.length > MAX_SNAPSHOT_BYTES) {
          return;
        }
      }
      this.prefs.putSync(SNAPSHOT_KEY, serialized);
      void this.prefs.flush().catch(() => {});
    } catch {
      // Ignore best-effort snapshot cache write failures
    }
  }

  clear(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    this.pendingSnapshot = null;
    if (!this.prefs) {
      return;
    }
    try {
      this.prefs.deleteSync(SNAPSHOT_KEY);
      void this.prefs.flush().catch(() => {});
    } catch {
      // Ignore cleanup errors
    }
  }

  dispose(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    this.flushNow();
  }
}

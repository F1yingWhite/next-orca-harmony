import { HomeRow } from '../mobile/orca-mobile';

export interface CachedHostSummary {
  id: string;
  name: string;
  endpoint: string;
  installationId?: string;
}

export interface CatalogWorkspaceShape {
  readonly id: string;
  readonly name: string;
  readonly repo: string;
  readonly path: string;
  readonly status: string;
  readonly raw: Record<string, Object>;
  readonly agents: HomeRow[];
}

export interface CachedWorkspaceRecord {
  id: string;
  name: string;
  repo: string;
  path: string;
  status: string;
  isArchived: boolean;
  branch: string;
  isFolder: boolean;
  agents: HomeRow[];
}

export interface CatalogCacheSnapshot {
  version: number;
  savedAt: number;
  hosts: CachedHostSummary[];
  botsByHost: Record<string, HomeRow[]>;
  workspacesByHost: Record<string, CachedWorkspaceRecord[]>;
  feedAgents: HomeRow[];
}

import { HomeRow } from '../mobile/orca-mobile';

import { isWorkingActivityRow } from './activity-ranking';

export class AgentHostCounts {
  active: number = 0;
  needsYou: number = 0;
}

export class AgentFeedSnapshot {
  readonly rows: HomeRow[];
  readonly byHost: Map<string, AgentHostCounts> = new Map();
  needsYou: number = 0;
  running: number = 0;
  unread: number = 0;

  constructor(rows: HomeRow[]) {
    this.rows = rows;
    for (const row of rows) {
      if (row.stale || row.offline) {
        continue;
      }
      const needs = row.needsYou ?? 0;
      const running = isWorkingActivityRow(row, false);
      if (running) {
        this.running++;
      }
      if (needs > 0) {
        this.needsYou += needs;
      } else if (needs === 0 && row.unread) {
        this.unread++;
      }
      if (!row.hostId) {
        continue;
      }
      let host = this.byHost.get(row.hostId);
      if (!host) {
        host = new AgentHostCounts();
        this.byHost.set(row.hostId, host);
      }
      if (needs > 0) {
        host.needsYou += needs;
      }
      if (running || needs > 0 || row.state === 'waiting' || row.state === 'blocked' || row.state === 'permission') {
        host.active++;
      }
    }
  }
}

export interface AgentActivityHostBatch {
  hostId: string;
  executionHost: string;
  panes: string[];
}

export class AgentActivityBatch {
  readonly byHost: Map<string, string[]> = new Map();
  readonly byTarget: Map<string, AgentActivityHostBatch> = new Map();
  readonly keys: string[] = [];

  collect(rows: HomeRow[], clear: boolean, demo: boolean): void {
    for (const row of rows) {
      if (clear ? row.clearable : row.unread) {
        if (demo) {
          if (row.key) {
            this.keys.push(row.key);
          }
        } else if (row.hostId && !row.offline && row.pane) {
          const panes = this.byHost.get(row.hostId) ?? [];
          panes.push(row.pane);
          this.byHost.set(row.hostId, panes);
          const execHost = row.executionHostId ?? '';
          const targetKey = `${row.hostId}\0${execHost}`;
          let entry = this.byTarget.get(targetKey);
          if (!entry) {
            entry = { hostId: row.hostId, executionHost: execHost, panes: [] };
            this.byTarget.set(targetKey, entry);
          }
          entry.panes.push(row.pane);
          if (row.key) {
            this.keys.push(row.key);
          }
        }
      }
      if (!demo && row.workers && row.workers.length > 0) {
        this.collect(row.workers, clear, demo);
      }
    }
  }
}

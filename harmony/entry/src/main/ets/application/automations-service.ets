import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export interface AutomationItem {
  id: string;
  hostId: string;
  hostName: string;
  name: string;
  prompt: string;
  agentId: string;
  projectId: string;
  workspaceMode: 'existing' | 'new_per_run';
  workspaceId: string;
  enabled: boolean;
  timezone: string;
  rrule: string;
  dtstart: number;
  nextRunAt: number;
  baseBranch: string;
  reuseSession: boolean;
  missedRunGraceMinutes: number;
  lastRunStatus: string;
  lastRunAt: number;
  runContextHostId: string;
  runContextRepoId: string;
  runContextPath: string;
  runContextSetupId: string;
  isBotOwned: boolean;
}

export interface AutomationRunItem {
  id: string;
  automationId: string;
  title: string;
  status: string;
  trigger: string;
  scheduledFor: number;
  createdAt: number;
  startedAt: number;
  dispatchedAt: number;
  workspaceId: string;
  workspaceDisplayName: string;
  error: string;
  outputContent: string;
  outputTruncated: boolean;
  precheckCommand: string;
  precheckStdout: string;
  precheckStderr: string;
}

export interface AutomationSetupOption {
  id: string;
  projectId: string;
  hostId: string;
  repoId: string;
  path: string;
  displayName: string;
  kind: string;
}

export interface AutomationWorkspaceOption {
  worktreeId: string;
  repoId: string;
  displayName: string;
  path: string;
  hostId: string;
  workspaceKind: string;
}

export interface AutomationSshTargetOption {
  id: string;
  label: string;
  generation: number;
  managedServer: boolean;
}

export interface AutomationTargetsBundle {
  setups: AutomationSetupOption[];
  workspaces: AutomationWorkspaceOption[];
  sshTargets: AutomationSshTargetOption[];
}

export interface AutomationCreateDraft {
  name: string;
  prompt: string;
  agentId: string;
  setup: AutomationSetupOption;
  workspaceMode: 'existing' | 'new_per_run';
  workspaceId: string;
  rrule: string;
  timezone: string;
  baseBranch: string;
  reuseSession: boolean;
  missedRunGraceMinutes: number;
}

export interface AutomationUpdateDraft {
  name: string;
  prompt: string;
  agentId: string;
  rrule: string;
  timezone: string;
  baseBranch: string;
  reuseSession: boolean;
  missedRunGraceMinutes: number;
  enabled?: boolean;
}

interface OwnerUsageMeta {
  lastRunStatus: string;
  lastRunAt: number;
}

function readStr(rec: Record<string, Object>, key: string): string {
  const val = rec[key];
  return typeof val === 'string' ? val : '';
}

function readNum(rec: Record<string, Object>, key: string): number {
  const val = rec[key];
  return typeof val === 'number' && Number.isFinite(val) ? val : 0;
}

function parseAutomationRecord(
  rec: Record<string, Object>,
  hostId: string,
  hostName: string,
  meta?: OwnerUsageMeta
): AutomationItem | null {
  const id = readStr(rec, 'id');
  if (!id) {
    return null;
  }
  const modeRaw = readStr(rec, 'workspaceMode');
  const workspaceMode: 'existing' | 'new_per_run' = modeRaw === 'existing' ? 'existing' : 'new_per_run';
  const rcRaw = rec['runContext'];
  const rc = rcRaw && typeof rcRaw === 'object' ? (rcRaw as Record<string, Object>) : null;
  const botRaw = rec['bot'];
  const isBotOwned = !!(botRaw && typeof botRaw === 'object');
  return {
    id: id,
    hostId: hostId,
    hostName: hostName,
    name: readStr(rec, 'name') || id,
    prompt: readStr(rec, 'prompt'),
    agentId: readStr(rec, 'agentId') || 'claude',
    projectId: readStr(rec, 'projectId'),
    workspaceMode: workspaceMode,
    workspaceId: readStr(rec, 'workspaceId'),
    enabled: rec['enabled'] === true,
    timezone: readStr(rec, 'timezone'),
    rrule: readStr(rec, 'rrule'),
    dtstart: readNum(rec, 'dtstart'),
    nextRunAt: readNum(rec, 'nextRunAt'),
    baseBranch: readStr(rec, 'baseBranch'),
    reuseSession: rec['reuseSession'] === true,
    missedRunGraceMinutes: readNum(rec, 'missedRunGraceMinutes') || 720,
    lastRunStatus: meta?.lastRunStatus ?? '',
    lastRunAt: meta?.lastRunAt ?? 0,
    runContextHostId: rc ? readStr(rc, 'hostId') : '',
    runContextRepoId: rc ? readStr(rc, 'repoId') : '',
    runContextPath: rc ? readStr(rc, 'path') : '',
    runContextSetupId: rc ? readStr(rc, 'projectHostSetupId') : '',
    isBotOwned: isBotOwned
  };
}

function parseRunRecord(rec: Record<string, Object>): AutomationRunItem | null {
  const id = readStr(rec, 'id');
  if (!id) {
    return null;
  }
  const outputRaw = rec['outputSnapshot'];
  const output = outputRaw && typeof outputRaw === 'object' ? (outputRaw as Record<string, Object>) : null;
  const precheckRaw = rec['precheckResult'];
  const precheck = precheckRaw && typeof precheckRaw === 'object' ? (precheckRaw as Record<string, Object>) : null;
  return {
    id: id,
    automationId: readStr(rec, 'automationId'),
    title: readStr(rec, 'title') || id,
    status: readStr(rec, 'status') || 'unknown',
    trigger: readStr(rec, 'trigger'),
    scheduledFor: readNum(rec, 'scheduledFor'),
    createdAt: readNum(rec, 'createdAt'),
    startedAt: readNum(rec, 'startedAt'),
    dispatchedAt: readNum(rec, 'dispatchedAt'),
    workspaceId: readStr(rec, 'workspaceId'),
    workspaceDisplayName: readStr(rec, 'workspaceDisplayName'),
    error: readStr(rec, 'error'),
    outputContent: output ? readStr(output, 'content') : '',
    outputTruncated: output ? output['truncated'] === true : false,
    precheckCommand: precheck ? readStr(precheck, 'command') : '',
    precheckStdout: precheck ? readStr(precheck, 'stdout') : '',
    precheckStderr: precheck ? readStr(precheck, 'stderr') : ''
  };
}

export async function listHostAutomations(
  client: DirectTransport,
  hostId: string,
  hostName: string
): Promise<AutomationItem[]> {
  const emptyParams: Record<string, Object> = {};
  const res = readResult(await client.request('automation.list', emptyParams));
  const metaById = new Map<string, OwnerUsageMeta>();
  const rawItems = res['items'];
  if (Array.isArray(rawItems)) {
    for (const rawItem of rawItems as Object[]) {
      if (!rawItem || typeof rawItem !== 'object') {
        continue;
      }
      const itemRec = rawItem as Record<string, Object>;
      const autoId = readStr(itemRec, 'automationId');
      if (!autoId) {
        continue;
      }
      const summaryRaw = itemRec['usageSummary'];
      const summary = summaryRaw && typeof summaryRaw === 'object' ? (summaryRaw as Record<string, Object>) : null;
      metaById.set(autoId, {
        lastRunStatus: summary ? readStr(summary, 'lastRunStatus') : '',
        lastRunAt: summary ? readNum(summary, 'lastRunAt') : 0
      });
    }
  }
  const rawAutomations = res['automations'];
  const list: AutomationItem[] = [];
  if (Array.isArray(rawAutomations)) {
    for (const rawAuto of rawAutomations as Object[]) {
      if (!rawAuto || typeof rawAuto !== 'object') {
        continue;
      }
      const rec = rawAuto as Record<string, Object>;
      const id = readStr(rec, 'id');
      const parsed = parseAutomationRecord(rec, hostId, hostName, id ? metaById.get(id) : undefined);
      if (parsed) {
        list.push(parsed);
      }
    }
  }
  return list;
}

export async function showHostAutomation(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  id: string
): Promise<AutomationItem> {
  const params: Record<string, Object> = { 'id': id };
  const res = readResult(await client.request('automation.show', params));
  const rawAuto = res['automation'];
  if (!rawAuto || typeof rawAuto !== 'object') {
    throw new Error('Automation not found');
  }
  const parsed = parseAutomationRecord(rawAuto as Record<string, Object>, hostId, hostName);
  if (!parsed) {
    throw new Error('Invalid automation payload');
  }
  return parsed;
}

export async function listAutomationRuns(
  client: DirectTransport,
  automationId: string,
  limit: number = 20
): Promise<AutomationRunItem[]> {
  const params: Record<string, Object> = {
    'automationId': automationId,
    'limit': limit
  };
  const res = readResult(await client.request('automation.runs', params));
  const rawRuns = res['runs'];
  const runs: AutomationRunItem[] = [];
  if (Array.isArray(rawRuns)) {
    for (const rawRun of rawRuns as Object[]) {
      if (!rawRun || typeof rawRun !== 'object') {
        continue;
      }
      const parsed = parseRunRecord(rawRun as Record<string, Object>);
      if (parsed) {
        runs.push(parsed);
      }
    }
  }
  return runs;
}

export async function loadAutomationTargets(client: DirectTransport): Promise<AutomationTargetsBundle> {
  const emptyParams: Record<string, Object> = {};
  const wsParams: Record<string, Object> = { 'limit': 200 };
  const setups: AutomationSetupOption[] = [];
  const workspaces: AutomationWorkspaceOption[] = [];
  const sshTargets: AutomationSshTargetOption[] = [];
  const projectNames = new Map<string, string>();

  const projectTask = client.request('project.list', emptyParams).then((resp) => {
    const res = readResult(resp);
    const list = res['projects'];
    if (Array.isArray(list)) {
      for (const item of list as Object[]) {
        if (item && typeof item === 'object') {
          const rec = item as Record<string, Object>;
          const id = readStr(rec, 'id');
          const name = readStr(rec, 'displayName');
          if (id && name) {
            projectNames.set(id, name);
          }
        }
      }
    }
  }).catch(() => {});

  const sshTask = client.request('ssh.listTargetSummaries', emptyParams).then((resp) => {
    const res = readResult(resp);
    const list = res['targets'];
    if (Array.isArray(list)) {
      for (const item of list as Object[]) {
        if (item && typeof item === 'object') {
          const rec = item as Record<string, Object>;
          const id = readStr(rec, 'id');
          if (id) {
            sshTargets.push({
              id: id,
              label: readStr(rec, 'label') || id,
              generation: readNum(rec, 'generation'),
              managedServer: rec['managedServer'] === true
            });
          }
        }
      }
    }
  }).catch(() => {});

  const wsTask = client.request('worktree.list', wsParams).then((resp) => {
    const res = readResult(resp);
    const list = res['worktrees'];
    if (Array.isArray(list)) {
      for (const item of list as Object[]) {
        if (item && typeof item === 'object') {
          const rec = item as Record<string, Object>;
          if (rec['isArchived'] === true) {
            continue;
          }
          const id = readStr(rec, 'id') || readStr(rec, 'worktreeId');
          const repoId = readStr(rec, 'repoId');
          if (id && repoId) {
            workspaces.push({
              worktreeId: id,
              repoId: repoId,
              displayName: readStr(rec, 'displayName') || id,
              path: readStr(rec, 'path'),
              hostId: readStr(rec, 'hostId') || 'local',
              workspaceKind: readStr(rec, 'workspaceKind')
            });
          }
        }
      }
    }
  }).catch(() => {});

  await Promise.all([projectTask, sshTask, wsTask]);

  try {
    const setupRes = readResult(await client.request('projectHostSetup.list', emptyParams));
    const list = setupRes['setups'];
    if (Array.isArray(list)) {
      for (const item of list as Object[]) {
        if (!item || typeof item !== 'object') {
          continue;
        }
        const rec = item as Record<string, Object>;
        const state = readStr(rec, 'setupState');
        if (state && state !== 'ready') {
          continue;
        }
        const id = readStr(rec, 'id');
        const projectId = readStr(rec, 'projectId');
        const hostId = readStr(rec, 'hostId') || 'local';
        const repoId = readStr(rec, 'repoId');
        const path = readStr(rec, 'path');
        if (!id || !repoId) {
          continue;
        }
        if (hostId.startsWith('ssh:')) {
          const targetId = hostId.slice('ssh:'.length);
          const managed = sshTargets.some((tItem: AutomationSshTargetOption) => tItem.id === targetId && tItem.managedServer);
          if (managed) {
            continue;
          }
        }
        setups.push({
          id: id,
          projectId: projectId,
          hostId: hostId,
          repoId: repoId,
          path: path,
          displayName: projectNames.get(projectId) || readStr(rec, 'displayName') || repoId,
          kind: readStr(rec, 'kind') || 'git'
        });
      }
    }
  } catch {
    // Fallback to repo.list on older hosts that predate projectHostSetup.list
    try {
      const repoRes = readResult(await client.request('repo.list', emptyParams));
      const repos = repoRes['repos'];
      if (Array.isArray(repos)) {
        for (const item of repos as Object[]) {
          if (!item || typeof item !== 'object') {
            continue;
          }
          const rec = item as Record<string, Object>;
          const id = readStr(rec, 'id');
          if (!id) {
            continue;
          }
          setups.push({
            id: id,
            projectId: id,
            hostId: readStr(rec, 'executionHostId') || 'local',
            repoId: id,
            path: readStr(rec, 'path'),
            displayName: readStr(rec, 'displayName') || id,
            kind: readStr(rec, 'kind') || 'git'
          });
        }
      }
    } catch {
      // No setup targets available
    }
  }

  return { setups: setups, workspaces: workspaces, sshTargets: sshTargets };
}

function buildDestinationForSetup(
  setup: AutomationSetupOption,
  sshTargets: AutomationSshTargetOption[]
): Record<string, Object> {
  if (setup.hostId.startsWith('ssh:')) {
    const targetId = setup.hostId.slice('ssh:'.length);
    const found = sshTargets.find((entry: AutomationSshTargetOption) => entry.id === targetId);
    if (found && found.generation > 0) {
      const selector: Record<string, Object> = {
        'kind': 'ssh',
        'targetId': found.id,
        'targetGeneration': found.generation
      };
      const dest: Record<string, Object> = { 'selector': selector };
      return dest;
    }
  }
  const selfSelector: Record<string, Object> = { 'kind': 'self' };
  const selfDest: Record<string, Object> = { 'selector': selfSelector };
  return selfDest;
}

export async function createAutomationOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  draft: AutomationCreateDraft,
  sshTargets: AutomationSshTargetOption[]
): Promise<AutomationItem> {
  const runContext: Record<string, Object> = {
    'kind': 'workspace-run',
    'projectId': draft.setup.projectId,
    'hostId': draft.setup.hostId || 'local',
    'projectHostSetupId': draft.setup.id,
    'repoId': draft.setup.repoId,
    'path': draft.setup.path
  };
  const params: Record<string, Object> = {
    'name': draft.name.trim(),
    'prompt': draft.prompt.trim(),
    'agentId': draft.agentId,
    'repo': `id:${draft.setup.repoId}`,
    'workspaceMode': draft.workspaceMode,
    'runContext': runContext,
    'destination': buildDestinationForSetup(draft.setup, sshTargets),
    'rrule': draft.rrule.trim(),
    'timezone': draft.timezone || 'UTC',
    'dtstart': Date.now(),
    'enabled': true,
    'reuseSession': draft.workspaceMode === 'existing' && draft.reuseSession,
    'missedRunGraceMinutes': draft.missedRunGraceMinutes
  };
  if (draft.workspaceMode === 'existing' && draft.workspaceId) {
    params['workspace'] = `id:${draft.workspaceId}`;
  }
  if (draft.baseBranch.trim().length > 0) {
    params['baseBranch'] = draft.baseBranch.trim();
  }
  const res = readResult(await client.request('automation.create', params));
  const rawAuto = res['automation'];
  if (!rawAuto || typeof rawAuto !== 'object') {
    throw new Error('Failed to create automation');
  }
  const parsed = parseAutomationRecord(rawAuto as Record<string, Object>, hostId, hostName);
  if (!parsed) {
    throw new Error('Invalid created automation payload');
  }
  return parsed;
}

export async function updateAutomationOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  id: string,
  draft: AutomationUpdateDraft
): Promise<AutomationItem> {
  const nullVal: Object = JSON.parse('null') as Object;
  const updates: Record<string, Object> = {
    'name': draft.name.trim(),
    'prompt': draft.prompt.trim(),
    'agentId': draft.agentId,
    'rrule': draft.rrule.trim(),
    'timezone': draft.timezone || 'UTC',
    'timezoneExplicit': true,
    'baseBranch': draft.baseBranch.trim().length > 0 ? draft.baseBranch.trim() : nullVal,
    'reuseSession': draft.reuseSession,
    'missedRunGraceMinutes': draft.missedRunGraceMinutes
  };
  if (draft.enabled !== undefined) {
    updates['enabled'] = draft.enabled;
  }
  const params: Record<string, Object> = {
    'id': id,
    'updates': updates
  };
  const res = readResult(await client.request('automation.update', params));
  const rawAuto = res['automation'];
  if (!rawAuto || typeof rawAuto !== 'object') {
    throw new Error('Failed to update automation');
  }
  const parsed = parseAutomationRecord(rawAuto as Record<string, Object>, hostId, hostName);
  if (!parsed) {
    throw new Error('Invalid updated automation payload');
  }
  return parsed;
}

export async function toggleAutomationEnabledOnHost(
  client: DirectTransport,
  hostId: string,
  hostName: string,
  id: string,
  enabled: boolean
): Promise<AutomationItem> {
  const updates: Record<string, Object> = { 'enabled': enabled };
  const params: Record<string, Object> = {
    'id': id,
    'updates': updates
  };
  const res = readResult(await client.request('automation.update', params));
  const rawAuto = res['automation'];
  if (!rawAuto || typeof rawAuto !== 'object') {
    throw new Error('Failed to toggle automation');
  }
  const parsed = parseAutomationRecord(rawAuto as Record<string, Object>, hostId, hostName);
  if (!parsed) {
    throw new Error('Invalid automation payload');
  }
  return parsed;
}

export async function deleteAutomationOnHost(
  client: DirectTransport,
  id: string
): Promise<boolean> {
  const params: Record<string, Object> = { 'id': id };
  const res = readResult(await client.request('automation.delete', params));
  return res['removed'] !== false;
}

export async function runAutomationNowOnHost(
  client: DirectTransport,
  id: string
): Promise<AutomationRunItem> {
  const params: Record<string, Object> = { 'id': id };
  const res = readResult(await client.request('automation.runNow', params));
  const rawRun = res['run'];
  if (!rawRun || typeof rawRun !== 'object') {
    throw new Error('Run started with empty response');
  }
  const parsed = parseRunRecord(rawRun as Record<string, Object>);
  if (!parsed) {
    throw new Error('Invalid run payload');
  }
  return parsed;
}

export function formatAutomationScheduleSummary(rrule: string): string {
  const clean = rrule.trim();
  if (!clean) {
    return 'No schedule';
  }
  if (clean === '0 9 * * 1-5') {
    return 'Weekdays 09:00';
  }
  if (clean === '0 9 * * *') {
    return 'Daily 09:00';
  }
  if (clean === '0 * * * *') {
    return 'Hourly';
  }
  if (clean === '0 9 * * 1') {
    return 'Mondays 09:00';
  }
  if (clean.startsWith('FREQ=DAILY')) {
    return 'Daily';
  }
  if (clean.startsWith('FREQ=HOURLY')) {
    return 'Hourly';
  }
  if (clean.startsWith('FREQ=WEEKLY')) {
    return 'Weekly';
  }
  return clean;
}

import { readResult, readStatus } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';

export const REMOTE_SERVER_UPDATE_MOBILE_CAPABILITY = 'updater.mobile.v1';
export const AGENT_CLI_UPDATE_MOBILE_RUNTIME_CAPABILITY = 'agent-cli-update.mobile.v1';

const AGENT_CLI_UPDATE_RUN_TIMEOUT_MS = 120000;
const UPDATER_ACTION_TIMEOUT_MS = 45000;

export interface HostDesktopIdentity {
  appVersion: string;
  hostPlatform: string;
  machineName: string;
  installationId: string;
}

export interface RemoteOrcaUpdateSupport {
  installMode: string;
  automatic: boolean;
  reason: string;
}

export interface RemoteOrcaUpdateStatus {
  state: string;
  version: string;
  percent: number;
  message: string;
  installing: boolean;
}

export interface RemoteOrcaUpdateSnapshot {
  appVersion: string;
  runtimeId: string;
  support: RemoteOrcaUpdateSupport;
  status: RemoteOrcaUpdateStatus;
}

export interface RemoteOrcaRestartImpact {
  chatCount: number;
  terminalCount: number;
  sshTerminalCount: number;
}

export interface AgentCliUpdateItem {
  agent: string;
  installedVersion: string;
  latestVersion: string;
  command: string;
  runnable: boolean;
}

export interface AgentCliUpdateRunOutcome {
  ok: boolean;
  output: string;
  command: string;
}

export interface ManagedServerUpdateStatus {
  activeVersion: string;
  activeAppVersion: string;
  availableUpdate: string;
  held: boolean;
}

function readString(rec: Record<string, Object>, key: string): string {
  const val = rec[key];
  return typeof val === 'string' ? val.trim() : '';
}

function readNumber(rec: Record<string, Object>, key: string): number {
  const val = rec[key];
  return typeof val === 'number' && Number.isFinite(val) ? val : 0;
}

function readBoolean(rec: Record<string, Object>, key: string): boolean {
  return rec[key] === true;
}

export function extractHostDesktopIdentity(status: Record<string, Object>): HostDesktopIdentity {
  let installationId = readString(status, 'installationId');
  const descriptor = status['hostDescriptor'];
  if (!installationId && descriptor && typeof descriptor === 'object' && !Array.isArray(descriptor)) {
    installationId = readString(descriptor as Record<string, Object>, 'installationId');
  }
  return {
    appVersion: readString(status, 'appVersion'),
    hostPlatform: readString(status, 'hostPlatform'),
    machineName: readString(status, 'machineName'),
    installationId
  };
}

export function formatHostPlatformLabel(platform: string): string {
  switch (platform.trim().toLowerCase()) {
    case 'darwin':
      return 'macOS';
    case 'win32':
      return 'Windows';
    case 'linux':
      return 'Linux';
    default:
      return platform.trim();
  }
}

export function parseRemoteOrcaUpdateSnapshot(raw: Record<string, Object>): RemoteOrcaUpdateSnapshot {
  const supportRaw = raw['support'];
  const supportRec: Record<string, Object> = supportRaw && typeof supportRaw === 'object'
    ? supportRaw as Record<string, Object>
    : {};
  const statusRaw = raw['status'];
  const statusRec: Record<string, Object> = statusRaw && typeof statusRaw === 'object'
    ? statusRaw as Record<string, Object>
    : {};
  return {
    appVersion: readString(raw, 'appVersion'),
    runtimeId: readString(raw, 'runtimeId'),
    support: {
      installMode: readString(supportRec, 'installMode') || 'unsupported-headless-serve',
      automatic: readBoolean(supportRec, 'automatic'),
      reason: readString(supportRec, 'reason') || 'updater-unavailable'
    },
    status: {
      state: readString(statusRec, 'state') || 'idle',
      version: readString(statusRec, 'version'),
      percent: readNumber(statusRec, 'percent'),
      message: readString(statusRec, 'message'),
      installing: readBoolean(statusRec, 'installing')
    }
  };
}

export async function readHostDesktopIdentity(client: DirectTransport): Promise<HostDesktopIdentity> {
  const status = readStatus(await client.request('status.get'));
  return extractHostDesktopIdentity(status);
}

export async function readRemoteOrcaUpdateStatus(client: DirectTransport): Promise<RemoteOrcaUpdateSnapshot> {
  const res = readResult(await client.request('updater.getStatus', undefined, undefined, UPDATER_ACTION_TIMEOUT_MS));
  return parseRemoteOrcaUpdateSnapshot(res);
}

export async function checkRemoteOrcaUpdate(client: DirectTransport): Promise<RemoteOrcaUpdateSnapshot> {
  const params: Record<string, Object> = {};
  const res = readResult(await client.request('updater.check', params, undefined, UPDATER_ACTION_TIMEOUT_MS));
  return parseRemoteOrcaUpdateSnapshot(res);
}

export async function downloadRemoteOrcaUpdate(client: DirectTransport): Promise<RemoteOrcaUpdateSnapshot> {
  const res = readResult(await client.request('updater.download', undefined, undefined, UPDATER_ACTION_TIMEOUT_MS));
  return parseRemoteOrcaUpdateSnapshot(res);
}

export async function readRemoteOrcaRestartImpact(client: DirectTransport): Promise<RemoteOrcaRestartImpact> {
  const res = readResult(await client.request('updater.restartImpact'));
  const chats = Array.isArray(res['chats']) ? (res['chats'] as Object[]).length : 0;
  const ptys = Array.isArray(res['terminalPtyIds']) ? (res['terminalPtyIds'] as Object[]).length : 0;
  const ssh = Array.isArray(res['plainSshTerminals']) ? (res['plainSshTerminals'] as Object[]).length : 0;
  return {
    chatCount: chats,
    terminalCount: ptys,
    sshTerminalCount: ssh
  };
}

export async function installRemoteOrcaUpdate(
  client: DirectTransport,
  expectedVersion?: string
): Promise<boolean> {
  const params: Record<string, Object> = {};
  if (expectedVersion && expectedVersion.trim().length > 0) {
    params['expectedVersion'] = expectedVersion.trim();
  }
  const res = readResult(await client.request('updater.install', params, undefined, UPDATER_ACTION_TIMEOUT_MS));
  return res['accepted'] === true;
}

export async function checkAgentCliUpdates(client: DirectTransport): Promise<AgentCliUpdateItem[]> {
  const params: Record<string, Object> = {};
  const res = readResult(await client.request('agentCliUpdate.check', params, undefined, UPDATER_ACTION_TIMEOUT_MS));
  const rawUpdates = res['updates'];
  if (!Array.isArray(rawUpdates)) {
    return [];
  }
  const items: AgentCliUpdateItem[] = [];
  const arr = rawUpdates as Object[];
  for (let i = 0; i < arr.length; i++) {
    const entry = arr[i];
    if (!entry || typeof entry !== 'object') {
      continue;
    }
    const rec = entry as Record<string, Object>;
    const agent = readString(rec, 'agent');
    const latestVersion = readString(rec, 'latestVersion');
    if (!agent || !latestVersion) {
      continue;
    }
    items.push({
      agent,
      installedVersion: readString(rec, 'installedVersion'),
      latestVersion,
      command: readString(rec, 'command'),
      runnable: readBoolean(rec, 'runnable')
    });
  }
  return items;
}

export async function runAgentCliUpdate(
  client: DirectTransport,
  agent: string
): Promise<AgentCliUpdateRunOutcome> {
  const params: Record<string, Object> = { 'agent': agent };
  const res = readResult(await client.request('agentCliUpdate.run', params, undefined, AGENT_CLI_UPDATE_RUN_TIMEOUT_MS));
  return {
    ok: res['ok'] === true,
    output: readString(res, 'output'),
    command: readString(res, 'command')
  };
}

export async function readManagedServerUpdateStatus(
  client: DirectTransport,
  selector: string
): Promise<ManagedServerUpdateStatus> {
  const params: Record<string, Object> = { 'selector': selector };
  const res = readResult(await client.request('managedServer.status', params, undefined, UPDATER_ACTION_TIMEOUT_MS));
  return {
    activeVersion: readString(res, 'activeVersion'),
    activeAppVersion: readString(res, 'activeAppVersion'),
    availableUpdate: readString(res, 'availableUpdate'),
    held: Boolean(res['recovery']) || Boolean(res['migration'])
  };
}

export async function triggerManagedServerUpdate(
  client: DirectTransport,
  selector: string
): Promise<string> {
  const params: Record<string, Object> = { 'selector': selector };
  const res = readResult(await client.request('managedServer.update', params, undefined, AGENT_CLI_UPDATE_RUN_TIMEOUT_MS));
  return readString(res, 'outcome');
}

import {
  createInitialTailscaleSnapshot,
  TailscaleErrorCode,
  TailscalePeer,
  TailscaleStateSnapshot,
  TailscaleStatus
} from './tailscale-types';

export interface NativeStatusSnapshotInput {
  log?: string;
  state?: string;
  backendState?: string;
  authUrl?: string;
  selfIp?: string;
  selfDnsName?: string;
  tailnetName?: string;
  hostname?: string;
  peers?: TailscalePeer[];
  error?: string;
}

export function normalizeTailscaleStatus(raw: string | undefined): TailscaleStatus {
  switch (raw) {
    case 'running':
      return 'running';
    case 'needs-login':
      return 'needs-login';
    case 'starting':
      return 'starting';
    case 'stopped':
      return 'stopped';
    case 'error':
      return 'error';
    case 'unavailable':
      return 'unavailable';
    default:
      return 'stopped';
  }
}

export function categorizeTailscaleError(
  message: string,
  fallback: TailscaleErrorCode = 'unknown'
): TailscaleErrorCode {
  const lower = message.trim().toLowerCase();
  if (lower.length === 0) {
    return '';
  }
  if (
    lower.indexOf('authkey') >= 0 ||
    lower.indexOf('auth key') >= 0 ||
    lower.indexOf('preauth') >= 0 ||
    lower.indexOf('unauthorized') >= 0 ||
    lower.indexOf('forbidden') >= 0 ||
    lower.indexOf('invalid key') >= 0 ||
    lower.indexOf('expired') >= 0 ||
    lower.indexOf('401') >= 0 ||
    lower.indexOf('403') >= 0
  ) {
    return 'auth-failed';
  }
  if (
    lower.indexOf('timeout') >= 0 ||
    lower.indexOf('timed out') >= 0 ||
    lower.indexOf('deadline exceeded') >= 0 ||
    lower.indexOf('connection refused') >= 0 ||
    lower.indexOf('no such host') >= 0 ||
    lower.indexOf('dial tcp') >= 0 ||
    lower.indexOf('x509') >= 0 ||
    lower.indexOf('tls') >= 0 ||
    lower.indexOf('network is unreachable') >= 0 ||
    lower.indexOf('eof') >= 0
  ) {
    return 'network-error';
  }
  return fallback;
}

export function isTailscaleActiveState(state: TailscaleStatus): boolean {
  return state === 'running' || state === 'starting' || state === 'needs-login';
}

export function shouldStopNativeBeforeStart(
  activeState: TailscaleStatus,
  activeControlUrl: string,
  activeHostname: string,
  nextControlUrl: string,
  nextHostname: string,
  hasAuthKey: boolean
): boolean {
  if (activeState === 'stopped' || activeState === 'unavailable') {
    return false;
  }
  if (activeState === 'error') {
    return true;
  }
  if (activeControlUrl !== nextControlUrl) {
    return true;
  }
  if (activeHostname !== nextHostname) {
    return true;
  }
  if (hasAuthKey) {
    return true;
  }
  return false;
}

export function mergeNativeStatusSnapshot(
  raw: NativeStatusSnapshotInput | undefined,
  fallback: TailscaleStateSnapshot,
  controlUrl: string
): TailscaleStateSnapshot {
  if (!raw) {
    return {
      state: fallback.state,
      backendState: fallback.backendState,
      authUrl: fallback.authUrl,
      selfIp: fallback.selfIp,
      selfDnsName: fallback.selfDnsName,
      tailnetName: fallback.tailnetName,
      hostname: fallback.hostname,
      peers: fallback.peers.slice(),
      error: fallback.error,
      errorCode: fallback.errorCode,
      controlUrl,
      isCustomControlServer: controlUrl.length > 0
    };
  }

  const state = normalizeTailscaleStatus(raw.state);
  const hostname = raw.hostname || fallback.hostname;

  if (state === 'stopped') {
    return createInitialTailscaleSnapshot('stopped', controlUrl, hostname);
  }

  if (state === 'unavailable') {
    return createInitialTailscaleSnapshot('unavailable', controlUrl, hostname);
  }

  const rawError = raw.error ?? '';
  const clearPeers = state === 'needs-login' || state === 'starting';
  const peers = Array.isArray(raw.peers)
    ? raw.peers.slice()
    : (clearPeers ? [] : fallback.peers.slice());

  if (state === 'running') {
    return {
      state: 'running',
      backendState: raw.backendState ?? 'Running',
      authUrl: '',
      selfIp: raw.selfIp ?? fallback.selfIp,
      selfDnsName: raw.selfDnsName ?? fallback.selfDnsName,
      tailnetName: raw.tailnetName ?? fallback.tailnetName,
      hostname,
      peers,
      error: '',
      errorCode: '',
      controlUrl,
      isCustomControlServer: controlUrl.length > 0
    };
  }

  if (state === 'needs-login') {
    return {
      state: 'needs-login',
      backendState: raw.backendState ?? 'NeedsLogin',
      authUrl: raw.authUrl ?? '',
      selfIp: '',
      selfDnsName: '',
      tailnetName: '',
      hostname,
      peers: [],
      error: rawError,
      errorCode: rawError.length > 0 ? categorizeTailscaleError(rawError, 'auth-failed') : '',
      controlUrl,
      isCustomControlServer: controlUrl.length > 0
    };
  }

  if (state === 'starting') {
    return {
      state: 'starting',
      backendState: raw.backendState ?? 'Starting',
      authUrl: raw.authUrl ?? '',
      selfIp: '',
      selfDnsName: '',
      tailnetName: '',
      hostname,
      peers: [],
      error: rawError,
      errorCode: rawError.length > 0 ? categorizeTailscaleError(rawError, 'start-failed') : '',
      controlUrl,
      isCustomControlServer: controlUrl.length > 0
    };
  }

  // state === 'error'
  return {
    state: 'error',
    backendState: raw.backendState ?? fallback.backendState,
    authUrl: raw.authUrl ?? '',
    selfIp: '',
    selfDnsName: '',
    tailnetName: '',
    hostname,
    peers: [],
    error: rawError,
    errorCode: rawError.length > 0 ? categorizeTailscaleError(rawError, 'unknown') : 'unknown',
    controlUrl,
    isCustomControlServer: controlUrl.length > 0
  };
}

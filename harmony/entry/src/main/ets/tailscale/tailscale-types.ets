import { t } from '../i18n/harmony-i18n';
import { TailscaleControlUrlErrorCode } from './tailscale-control-server';

export type TailscaleStatus = 'unavailable' | 'stopped' | 'starting' | 'needs-login' | 'running' | 'error';

export type TailscaleErrorCode =
  | TailscaleControlUrlErrorCode
  | 'start-failed'
  | 'logout-failed'
  | 'auth-failed'
  | 'network-error'
  | 'unknown'
  | '';

export interface TailscaleResolvedEndpoint {
  dialUrl: string;
  viaEmbedded: boolean;
  release?: () => void;
}

export interface TailscaleNetworkSnapshot {
  online: boolean;
  bearer: string;
  fingerprint: string | null;
  updatedAt: number;
  dnsServers?: string[];
}

// Structurally identical to transport/tailscale-bridge.ets TailscaleBridge so post-merge
// wiring into registerTailscaleBridge() is a 1-line import with zero adapter boilerplate.
export interface TailscaleBridgeContract {
  getStatus(): TailscaleStatus;
  isReady(): boolean;
  isEnabled(): boolean;
  waitUntilReady(timeoutMs?: number): Promise<boolean>;
  onStatusChange(listener: (status: TailscaleStatus) => void): () => void;
  resolveDialEndpoint(targetEndpoint: string): Promise<TailscaleResolvedEndpoint | null>;
  notifyNetworkChanged(snapshot: TailscaleNetworkSnapshot): void;
  setForeground(foreground: boolean): void;
}

export interface TailscalePeer {
  id: string;
  hostName: string;
  dnsName: string;
  tailscaleIps: string[];
  online: boolean;
  os: string;
}

export interface TailscaleStateSnapshot {
  state: TailscaleStatus;
  backendState: string;
  authUrl: string;
  selfIp: string;
  selfDnsName: string;
  tailnetName: string;
  hostname: string;
  peers: TailscalePeer[];
  error: string;
  errorCode: TailscaleErrorCode;
  controlUrl: string;
  isCustomControlServer: boolean;
}

export interface EmbeddedTailscaleConfig {
  enabled: boolean;
  hostname: string;
  controlUrl: string;
}

export interface EmbeddedTailscaleStartOptions {
  hostname?: string;
  authKey?: string;
  controlUrl?: string;
  ephemeral?: boolean;
}

export interface EmbeddedTailscaleSignInOptions extends EmbeddedTailscaleStartOptions {
  openBrowser?: boolean;
}

export interface ControlServerSwitchOptions {
  autoRestart?: boolean;
  authKey?: string;
}

export interface ControlServerSwitchResult {
  ok: boolean;
  changed: boolean;
  wasRunning: boolean;
  controlUrl: string;
  isCustomControlServer: boolean;
  errorCode: TailscaleControlUrlErrorCode | null;
  snapshot: TailscaleStateSnapshot;
}

export interface OpenedTunnel {
  tunnelId: string;
  localPort: number;
  localAddr: string;
}

export function createInitialTailscaleSnapshot(
  state: TailscaleStatus = 'stopped',
  controlUrl: string = '',
  hostname: string = 'orca-harmony'
): TailscaleStateSnapshot {
  return {
    state,
    backendState: state === 'running' ? 'Running' : 'Stopped',
    authUrl: '',
    selfIp: '',
    selfDnsName: '',
    tailnetName: '',
    hostname,
    peers: [],
    error: '',
    errorCode: '',
    controlUrl,
    isCustomControlServer: controlUrl.length > 0
  };
}

export function tailscaleStatusLabel(status: TailscaleStatus, _language?: string): string {
  switch (status) {
    case 'running':
      return t('transport.tailscale.connected');
    case 'needs-login':
      return t('transport.tailscale.needsLogin');
    case 'starting':
      return t('transport.tailscale.starting');
    case 'error':
      return t('transport.tailscale.error');
    case 'unavailable':
      return t('transport.tailscale.unavailable');
    default:
      return t('transport.tailscale.stopped');
  }
}

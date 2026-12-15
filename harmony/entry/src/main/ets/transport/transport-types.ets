import { isTailscaleEndpoint, mobileConnectionPathLabel, translate } from '../mobile/orca-mobile';
import { RpcResponse } from '../protocol/reply-readers';
import { t } from '../i18n/harmony-i18n';
import {
  CircuitState,
  ConnectionPath,
  ConnectionPreference,
  ConnectionState,
  MobileRelayEndpoint,
  NetworkBearer,
  NetworkSnapshot,
  PathHealthSnapshot
} from '../protocol/connection-types';

export {
  CircuitState,
  ConnectionPath,
  ConnectionPreference,
  ConnectionState,
  MobileRelayEndpoint,
  NetworkBearer,
  NetworkSnapshot,
  PathHealthSnapshot
};

export type StreamListener = (result: Record<string, Object>) => void;

export interface RpcEnvelopeFields {
  executionHost?: string;
}

export function isRuntimeExecutionHostId(hostId: string | undefined): boolean {
  return typeof hostId === 'string' && hostId.startsWith('runtime:') && hostId.length > 'runtime:'.length;
}

export interface RpcTransport {
  onStateChange: (state: ConnectionState) => void;
  subscribe(method: string, params: Object, listener: StreamListener, envelope?: RpcEnvelopeFields): string;
  request(
    method: string,
    params?: Object,
    listener?: StreamListener,
    timeoutMs?: number,
    envelope?: RpcEnvelopeFields
  ): Promise<RpcResponse>;
  unsubscribe(requestId: string): Promise<void>;
  close(): void;
}

export interface PhysicalTransport extends RpcTransport {
  readonly lastInboundAt: number;
  readonly ewmaRttMs: number | null;
  probeLivenessNow(decisiveTimeoutMs?: number, missedLimit?: number): void;
  probeAfterBackground(decisiveTimeoutMs?: number, missedLimit?: number): void;
  isAuthenticated(): boolean;
}

export function classifyDirectPath(endpoint: string): ConnectionPath {
  return isTailscaleEndpoint(endpoint) ? 'tailscale' : 'lan';
}

function extractEndpointHost(endpoint: string): string {
  const trimmed = endpoint.trim().toLowerCase();
  const schemeSep = trimmed.indexOf('://');
  const afterScheme = schemeSep >= 0 ? trimmed.slice(schemeSep + 3) : trimmed;
  let authorityEnd = afterScheme.length;
  for (let i = 0; i < afterScheme.length; i++) {
    const ch = afterScheme.charAt(i);
    if (ch === '/' || ch === '?' || ch === '#') {
      authorityEnd = i;
      break;
    }
  }
  let authority = afterScheme.slice(0, authorityEnd);
  const atIdx = authority.lastIndexOf('@');
  if (atIdx >= 0) {
    authority = authority.slice(atIdx + 1);
  }
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    if (closeIdx > 1) {
      return authority.slice(1, closeIdx);
    }
  }
  const colonIdx = authority.lastIndexOf(':');
  if (colonIdx > 0 && authority.indexOf(':') === colonIdx) {
    return authority.slice(0, colonIdx);
  }
  return authority;
}

export function isLoopbackEndpoint(endpoint: string): boolean {
  const host = extractEndpointHost(endpoint);
  if (!host) {
    return false;
  }
  if (host === 'localhost' || host === '::1' || host === '0:0:0:0:0:0:0:1' || host === '0.0.0.0' || host === '::') {
    return true;
  }
  return host.startsWith('127.');
}

export function isLinkLocalEndpoint(endpoint: string): boolean {
  const host = extractEndpointHost(endpoint);
  if (!host) {
    return false;
  }
  if (host.startsWith('169.254.')) {
    return true;
  }
  // IPv6 link-local fe80::/10 (fe80..febf)
  if (host.startsWith('fe8') || host.startsWith('fe9') || host.startsWith('fea') || host.startsWith('feb')) {
    return host.includes(':');
  }
  return false;
}

export function isUnreachableFromPhone(endpoint: string): boolean {
  return isLoopbackEndpoint(endpoint) || isLinkLocalEndpoint(endpoint);
}

const MIN_DIRECT_ADVANTAGE_MS = 15;
const MIN_DIRECT_ADVANTAGE_RATIO = 0.25;

// A Relay that cannot answer is no reason to stay on it; otherwise direct must be clearly faster.
export function isDirectMeaningfullyFaster(directMs: number | null, relayMs: number | null): boolean {
  if (directMs === null || directMs < 0) {
    return false;
  }
  if (relayMs === null || relayMs < 0) {
    return true;
  }
  return relayMs - directMs >= Math.max(MIN_DIRECT_ADVANTAGE_MS, relayMs * MIN_DIRECT_ADVANTAGE_RATIO);
}

export function connectionPathLabel(path: ConnectionPath | null, _language?: string): string {
  if (path === 'lan' || path === 'tailscale' || path === 'relay') {
    return mobileConnectionPathLabel(path, (key: string, fallback: string): string => translate(key, fallback));
  }
  return t('transport.mode.offline');
}

export function connectionPreferenceLabel(pref: ConnectionPreference, _language?: string): string {
  if (pref === 'direct') {
    return t('transport.mode.lanOnly');
  }
  if (pref === 'tailscale') {
    return t('transport.mode.tailscaleOnly');
  }
  if (pref === 'relay') {
    return t('transport.mode.relayOnly');
  }
  return t('transport.mode.auto');
}

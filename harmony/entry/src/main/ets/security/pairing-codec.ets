import { PairingOfferSchema, parseOfficialPairingCode } from '../mobile/orca-mobile';
import { fromUtf8, fromBase64 } from './byte-codec';
import { t } from '../i18n/harmony-i18n';

const MAX_INPUT = 132096;
const MAX_CODE = 131072;
const MAX_RELAY_URL = 2048;

export interface PairingRelay {
  v: number;
  directorUrl: string;
  cellUrl: string;
  assignmentEpoch: number;
  relayHostId: string;
  inviteToken: string;
  inviteExpiresAt: number;
  e2eeFraming: number;
}

export interface PairingOffer {
  endpoint: string;
  deviceToken: string;
  publicKeyB64: string;
  hostName: string;
  scope?: 'mobile' | 'runtime';
  relay?: PairingRelay;
  pathHint?: 'lan' | 'tailscale' | 'relay';
}

export class RuntimeAccessLinkError extends Error {
  constructor() {
    super(t('home.pairing.runtimeAccessLinkError'));
  }
}

export function assertMobilePairingOffer(offer: PairingOffer): void {
  if (offer.scope === 'runtime') {
    throw new RuntimeAccessLinkError();
  }
}

export function isCanonicalHttpsOrigin(value: string): boolean {
  if (value.length === 0 || value.length > MAX_RELAY_URL) {
    return false;
  }
  if (!value.startsWith('https://')) {
    return false;
  }
  // Reject trailing slash, path, query, fragment, whitespace, or userinfo.
  const rest = value.slice('https://'.length);
  if (rest.length === 0 || /[\s/?#@]/.test(rest)) {
    return false;
  }
  // Must have valid host[:port]
  if (!/^(?:\[[0-9a-fA-F:]+\]|[A-Za-z0-9.-]+)(?::[0-9]{1,5})?$/.test(rest)) {
    return false;
  }
  return true;
}

function extractCode(input: string): string | null {
  const trimmed = input.trim();
  if (!trimmed.toLowerCase().startsWith('orca://')) {
    return trimmed;
  }
  const match = /^orca:\/\/([^/?#]*)([^?#]*)?/i.exec(trimmed);
  if (!match || match[1].toLowerCase() !== 'pair' || (match[2].length > 0 && match[2] !== '/')) {
    return null;
  }
  const rest = trimmed.slice(match[0].length);
  const queryIndex = rest.indexOf('?');
  if (queryIndex >= 0) {
    const query = rest.slice(queryIndex + 1).split('#')[0];
    const parts = query.split('&');
    for (let i = 0; i < parts.length; i++) {
      const pair = parts[i].split('=');
      if (decodeURIComponent(pair[0]) === 'code' && pair.length > 1) {
        return decodeURIComponent(pair.slice(1).join('='));
      }
    }
  }
  const hashIndex = rest.indexOf('#');
  return hashIndex >= 0 ? rest.slice(hashIndex + 1) : null;
}

export function parsePairingCode(input: string, _nowMs: number = Date.now()): PairingOffer | null {
  if (input.length === 0 || input.length > MAX_INPUT) {
    return null;
  }
  const official = parseOfficialPairingCode(input);
  if (official) {
    return mapValidatedOffer(official);
  }
  try {
    const code = extractCode(input);
    if (!code || code.length > MAX_CODE || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(code)) {
      return null;
    }
    const normalized = code.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '');
    if (normalized.length % 4 === 1) {
      return null;
    }
    const padded = normalized.padEnd(Math.ceil(normalized.length / 4) * 4, '=');
    const parsedJson = JSON.parse(fromUtf8(fromBase64(padded))) as Object;
    const validated = PairingOfferSchema.parse(parsedJson);
    return mapValidatedOffer(validated);
  } catch {
    return null;
  }
}

function mapValidatedOffer(validated: Record<string, object>): PairingOffer | null {
  const endpoint = validated['endpoint'];
  const deviceToken = validated['deviceToken'];
  const publicKeyB64 = validated['publicKeyB64'];
  if (typeof endpoint !== 'string' || typeof deviceToken !== 'string' || typeof publicKeyB64 !== 'string') {
    return null;
  }
  let hostName = t('transport.pairing.defaultComputerName');
  const descriptor = validated['hostDescriptor'] as Record<string, object> | undefined;
  const machineName = descriptor ? (descriptor['machineName'] as Object | undefined) : undefined;
  if (typeof machineName === 'string' && machineName.length > 0) {
    hostName = machineName;
  }
  const offer: PairingOffer = {
    endpoint,
    deviceToken,
    publicKeyB64,
    hostName
  };
  const rawScope = validated['scope'] as Object | undefined;
  if (typeof rawScope === 'string' && (rawScope === 'mobile' || rawScope === 'runtime')) {
    offer.scope = rawScope;
  }
  const rawRelay = validated['relay'] as Record<string, object> | undefined;
  if (rawRelay && typeof rawRelay === 'object') {
    offer.relay = {
      v: Number(rawRelay['v'] ?? 1),
      directorUrl: String(rawRelay['directorUrl'] ?? ''),
      cellUrl: String(rawRelay['cellUrl'] ?? ''),
      assignmentEpoch: Number(rawRelay['assignmentEpoch'] ?? 0),
      relayHostId: String(rawRelay['relayHostId'] ?? ''),
      inviteToken: String(rawRelay['inviteToken'] ?? ''),
      inviteExpiresAt: Number(rawRelay['inviteExpiresAt'] ?? 0),
      e2eeFraming: Number(rawRelay['e2eeFraming'] ?? 2)
    };
  }
  return offer;
}

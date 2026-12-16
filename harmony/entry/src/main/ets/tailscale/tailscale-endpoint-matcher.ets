import { TailscalePeer, TailscaleStateSnapshot } from './tailscale-types';

function stripTrailingDots(value: string): string {
  let end = value.length;
  while (end > 0 && value.charAt(end - 1) === '.') {
    end--;
  }
  return value.slice(0, end);
}

function normalizeHostToken(raw: string): string {
  let host = raw.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']') && host.length > 2) {
    host = host.slice(1, host.length - 1);
  }
  return stripTrailingDots(host);
}

export function extractEndpointHost(endpoint: string): string | null {
  const trimmed = endpoint.trim();
  if (trimmed.length === 0) {
    return null;
  }
  const schemeSep = trimmed.indexOf('://');
  if (schemeSep <= 0) {
    return null;
  }
  const afterScheme = trimmed.slice(schemeSep + 3);
  let authorityEnd = afterScheme.length;
  for (let i = 0; i < afterScheme.length; i++) {
    const ch = afterScheme.charAt(i);
    if (ch === '/' || ch === '?' || ch === '#') {
      authorityEnd = i;
      break;
    }
  }
  let authority = afterScheme.slice(0, authorityEnd);
  if (authority.length === 0) {
    return null;
  }
  const atIdx = authority.lastIndexOf('@');
  if (atIdx >= 0) {
    authority = authority.slice(atIdx + 1);
  }
  if (authority.length === 0) {
    return null;
  }

  let host = '';
  if (authority.startsWith('[')) {
    const closeBracket = authority.indexOf(']');
    if (closeBracket <= 1) {
      return null;
    }
    host = authority.slice(1, closeBracket);
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx > 0 && authority.indexOf(':') === colonIdx) {
      host = authority.slice(0, colonIdx);
    } else {
      host = authority;
    }
  }

  const normalized = normalizeHostToken(host);
  return normalized.length > 0 ? normalized : null;
}

function isTailscaleCgnatIpv4(host: string): boolean {
  const parts = host.split('.');
  if (parts.length !== 4) {
    return false;
  }
  const octets: number[] = [];
  for (let i = 0; i < 4; i++) {
    const part = parts[i];
    if (part.length === 0 || part.length > 3) {
      return false;
    }
    for (let j = 0; j < part.length; j++) {
      const code = part.charCodeAt(j);
      if (code < 0x30 || code > 0x39) {
        return false;
      }
    }
    const n = Number(part);
    if (n < 0 || n > 255) {
      return false;
    }
    octets.push(n);
  }
  return octets[0] === 100 && octets[1] >= 64 && octets[1] <= 127;
}

function isTailscaleIpv6(host: string): boolean {
  return host.startsWith('fd7a:115c:a1e0:');
}

export function isBuiltinTailscaleHost(rawHost: string): boolean {
  const host = normalizeHostToken(rawHost);
  if (host.length === 0) {
    return false;
  }
  if (host.endsWith('.ts.net') && host.length > '.ts.net'.length) {
    return true;
  }
  if (isTailscaleCgnatIpv4(host)) {
    return true;
  }
  return isTailscaleIpv6(host);
}

function isUsableMagicDnsDomain(domain: string): boolean {
  if (domain.length < 3 || domain.indexOf('.') <= 0) {
    return false;
  }
  if (domain.indexOf('@') >= 0 || domain.indexOf('/') >= 0 || domain.indexOf(' ') >= 0) {
    return false;
  }
  return true;
}

function extractParentDomainIfMultiLabel(dnsName: string): string {
  const normalized = normalizeHostToken(dnsName);
  const firstDot = normalized.indexOf('.');
  if (firstDot <= 0 || firstDot >= normalized.length - 1) {
    return '';
  }
  const parent = normalized.slice(firstDot + 1);
  return isUsableMagicDnsDomain(parent) ? parent : '';
}

export function matchesTailscaleSnapshotHost(rawHost: string, snapshot: TailscaleStateSnapshot | null | undefined): boolean {
  if (!snapshot) {
    return false;
  }
  const host = normalizeHostToken(rawHost);
  if (host.length === 0) {
    return false;
  }

  const tailnet = normalizeHostToken(snapshot.tailnetName);
  if (isUsableMagicDnsDomain(tailnet)) {
    if (host === tailnet || host.endsWith(`.${tailnet}`)) {
      return true;
    }
  }

  const selfDns = normalizeHostToken(snapshot.selfDnsName);
  if (selfDns.length > 0 && host === selfDns) {
    return true;
  }
  const selfParent = extractParentDomainIfMultiLabel(selfDns);
  if (selfParent.length > 0 && host.endsWith(`.${selfParent}`)) {
    return true;
  }

  const selfIp = normalizeHostToken(snapshot.selfIp);
  if (selfIp.length > 0 && host === selfIp) {
    return true;
  }

  for (let i = 0; i < snapshot.peers.length; i++) {
    const peer: TailscalePeer = snapshot.peers[i];
    const peerDns = normalizeHostToken(peer.dnsName);
    if (peerDns.length > 0 && host === peerDns) {
      return true;
    }
    for (let j = 0; j < peer.tailscaleIps.length; j++) {
      if (host === normalizeHostToken(peer.tailscaleIps[j])) {
        return true;
      }
    }
  }

  return false;
}

export function isTailscaleEndpointForSnapshot(
  targetEndpoint: string,
  snapshot?: TailscaleStateSnapshot | null
): boolean {
  const host = extractEndpointHost(targetEndpoint);
  if (!host) {
    return false;
  }
  if (isBuiltinTailscaleHost(host)) {
    return true;
  }
  return matchesTailscaleSnapshotHost(host, snapshot);
}

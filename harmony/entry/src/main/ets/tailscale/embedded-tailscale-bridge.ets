import { isTailscaleEndpoint } from '../mobile/orca-mobile';
import {
  TailscaleBridge,
  TailscaleResolvedEndpoint,
  TailscaleStatus
} from '../transport/tailscale-bridge';
import { NetworkSnapshot } from '../transport/transport-types';
import { embeddedTailscaleService, EmbeddedTailscaleService } from './embedded-tailscale-service';
import { isTailscaleEndpointForSnapshot } from './tailscale-endpoint-matcher';
import { tailscaleStatusLabel } from './tailscale-types';

const TAILSCALE_READY_WAIT_MS = 6000;

export class TailscaleNotReadyError extends Error {
  readonly status: TailscaleStatus;

  constructor(status: TailscaleStatus, detail?: string) {
    super(detail ? `Tailscale: ${detail}` : `Tailscale: ${tailscaleStatusLabel(status)}`);
    this.status = status;
  }
}

interface ParsedEndpoint {
  scheme: string;
  host: string;
  port: number;
  hostPort: string;
  rest: string;
}

function parseTargetEndpoint(endpoint: string): ParsedEndpoint | null {
  const trimmed = endpoint.trim();
  const schemeSep = trimmed.indexOf('://');
  if (schemeSep <= 0) {
    return null;
  }
  const scheme = trimmed.slice(0, schemeSep).toLowerCase();
  const afterScheme = trimmed.slice(schemeSep + 3);

  let authorityEnd = afterScheme.length;
  for (let i = 0; i < afterScheme.length; i++) {
    const ch = afterScheme.charAt(i);
    if (ch === '/' || ch === '?' || ch === '#') {
      authorityEnd = i;
      break;
    }
  }

  const authority = afterScheme.slice(0, authorityEnd);
  const rest = afterScheme.slice(authorityEnd);
  if (!authority) {
    return null;
  }

  let host = '';
  let portStr = '';
  if (authority.startsWith('[')) {
    const closeBracket = authority.indexOf(']');
    if (closeBracket <= 1) {
      return null;
    }
    host = authority.slice(0, closeBracket + 1);
    const tail = authority.slice(closeBracket + 1);
    if (tail.startsWith(':')) {
      portStr = tail.slice(1);
    }
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx > 0) {
      host = authority.slice(0, colonIdx);
      portStr = authority.slice(colonIdx + 1);
    } else {
      host = authority;
    }
  }

  while (host.length > 0 && host.endsWith('.')) {
    host = host.slice(0, host.length - 1);
  }
  if (!host) {
    return null;
  }

  let port = Number(portStr);
  if (!portStr || Number.isNaN(port) || port <= 0 || port > 65535) {
    port = (scheme === 'wss' || scheme === 'https') ? 443 : 80;
  }

  return {
    scheme,
    host,
    port,
    hostPort: `${host}:${port}`,
    rest
  };
}

export class EmbeddedTailscaleBridge implements TailscaleBridge {
  private readonly service: EmbeddedTailscaleService;

  constructor(service: EmbeddedTailscaleService = embeddedTailscaleService) {
    this.service = service;
  }

  getStatus(): TailscaleStatus {
    return this.service.getStatus();
  }

  isReady(): boolean {
    return this.service.isReady();
  }

  isEnabled(): boolean {
    return this.service.isEnabled();
  }

  waitUntilReady(timeoutMs: number = TAILSCALE_READY_WAIT_MS): Promise<boolean> {
    return this.service.waitUntilReady(timeoutMs);
  }

  onStatusChange(listener: (status: TailscaleStatus) => void): () => void {
    return this.service.onStatusChange(listener);
  }

  isTailscaleTarget(targetEndpoint: string): boolean {
    if (isTailscaleEndpoint(targetEndpoint)) {
      return true;
    }
    return isTailscaleEndpointForSnapshot(targetEndpoint, this.service.getSnapshot());
  }

  async resolveDialEndpoint(targetEndpoint: string): Promise<TailscaleResolvedEndpoint | null> {
    if (!this.isTailscaleTarget(targetEndpoint)) {
      return null;
    }

    if (!this.service.isReady()) {
      if (this.service.shouldUseEmbeddedTunnel()) {
        await this.service.waitUntilReady(TAILSCALE_READY_WAIT_MS);
      }
      if (!this.service.isReady()) {
        const status = this.service.getStatus();
        // Do not silently fall back to raw 100.x.y.z when embedded Tailscale is enabled or in a non-ready state.
        if (this.service.isEnabled() || status === 'starting' || status === 'needs-login' || status === 'error') {
          throw new TailscaleNotReadyError(status);
        }
        return null;
      }
    }

    const parsed = parseTargetEndpoint(targetEndpoint);
    if (!parsed) {
      return null;
    }

    const tunnel = await this.service.openTunnel(parsed.hostPort);
    if (!tunnel) {
      throw new TailscaleNotReadyError(this.service.getStatus());
    }

    const tunnelId = tunnel.tunnelId;
    let released = false;
    const dialUrl = `${parsed.scheme}://127.0.0.1:${tunnel.localPort}${parsed.rest}`;

    return {
      dialUrl,
      viaEmbedded: true,
      originalEndpoint: targetEndpoint,
      release: (): void => {
        if (released) {
          return;
        }
        released = true;
        void this.service.closeTunnel(tunnelId);
      }
    };
  }

  notifyNetworkChanged(snapshot: NetworkSnapshot): void {
    const dnsServers = this.service.readSystemDnsServers();
    void this.service.updateNetwork(dnsServers, snapshot.online, snapshot.bearer);
  }

  setForeground(foreground: boolean): void {
    void this.service.setForeground(foreground);
  }
}

export const embeddedTailscaleBridge: EmbeddedTailscaleBridge = new EmbeddedTailscaleBridge();

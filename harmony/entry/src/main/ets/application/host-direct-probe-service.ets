import { t } from '../i18n/harmony-i18n';
import { appLog } from '../platform/diagnostic-log-service';
import {
  directProbeTimeoutMsForEndpoint,
  DirectReturnProbe,
  isTailscaleEndpoint,
  ProbeRpcClient,
  vpnCandidates
} from '../mobile/orca-mobile';
import { HostStore, PairedHost } from '../persistence/host-store';
import { readResult, readStatus, RpcRefusal } from '../protocol/reply-readers';
import { PairingOffer } from '../security/pairing-codec';
import { embeddedTailscaleService } from '../tailscale/embedded-tailscale-service';
import { TailscalePeer } from '../tailscale/tailscale-types';
import { DirectTransport } from '../transport/direct-transport';
import { LogicalRpcTransport } from '../transport/logical-transport';
import { networkMonitor } from '../transport/network-monitor';
import { PathHealthStore } from '../transport/path-health';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { getTailscaleBridge, TailscaleResolvedEndpoint } from '../transport/tailscale-bridge';
import {
  classifyDirectPath,
  ConnectionPath,
  isUnreachableFromPhone
} from '../transport/transport-types';

export const TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS = 12000;
const TAILSCALE_DISCOVERY_COOLDOWN_MS = 60000;
const TAILSCALE_DISCOVERY_PROBE_TIMEOUT_MS = 6000;
const MAX_TAILSCALE_PEER_PROBES = 5;
const LATENCY_SAMPLE_TIMEOUT_MS = 2000;
const FAILED_REPLACEMENT_RETRY_MS = 60000;
const MAX_REPLACEMENT_DIALS_PER_READ = 3;

interface EndpointFollowState {
  generation: number;
  nextReplacement: number;
  missedAt: number;
}

function extractHostSegments(endpoint: string): string[] {
  const trimmed = endpoint.trim().toLowerCase();
  const schemeSep = trimmed.indexOf('://');
  const afterScheme = schemeSep >= 0 ? trimmed.slice(schemeSep + 3) : trimmed;
  let end = afterScheme.length;
  for (let i = 0; i < afterScheme.length; i++) {
    const ch = afterScheme.charAt(i);
    if (ch === '/' || ch === '?' || ch === '#') {
      end = i;
      break;
    }
  }
  const authority = afterScheme.slice(0, end);
  const colonIdx = authority.lastIndexOf(':');
  const host = colonIdx > 0 && authority.indexOf(':') === colonIdx ? authority.slice(0, colonIdx) : authority;
  return host.split('.');
}

function sharedAddressSegments(a: string, b: string): number {
  const segA = extractHostSegments(a);
  const segB = extractHostSegments(b);
  const len = Math.min(segA.length, segB.length);
  let shared = 0;
  for (let i = 0; i < len; i++) {
    if (segA[i] === segB[i]) {
      shared++;
    } else {
      break;
    }
  }
  return shared;
}

function nearestFirst(saved: string, candidates: string[]): string[] {
  interface ScoredCandidate {
    candidate: string;
    shared: number;
    index: number;
  }
  const scored: ScoredCandidate[] = [];
  for (let i = 0; i < candidates.length; i++) {
    scored.push({
      candidate: candidates[i],
      shared: sharedAddressSegments(saved, candidates[i]),
      index: i
    });
  }
  scored.sort((a: ScoredCandidate, b: ScoredCandidate) => {
    if (b.shared !== a.shared) {
      return b.shared - a.shared;
    }
    return a.index - b.index;
  });
  const out: string[] = [];
  for (let i = 0; i < scored.length; i++) {
    out.push(scored[i].candidate);
  }
  return out;
}

/**
 * Selects direct endpoint candidates to probe from the desktop's advertised list.
 * When `crossPaths` is true (phone is on Relay), tries both the saved path kind and the desktop's
 * other path (LAN <-> Tailscale). A still-listed saved endpoint is dialed first so it is kept if live.
 */
export function directEndpointCandidates(
  savedEndpoint: string,
  endpoints: string[],
  crossPaths: boolean
): string[] {
  if (endpoints.length === 0) {
    return [];
  }
  const unique: string[] = [];
  for (let i = 0; i < endpoints.length; i++) {
    const ep = endpoints[i];
    if (ep && !unique.includes(ep) && !isUnreachableFromPhone(ep)) {
      unique.push(ep);
    }
  }
  if (unique.length === 0) {
    return [];
  }
  const listed = unique.includes(savedEndpoint);
  if (listed && !crossPaths) {
    return [];
  }
  const savedIsTailscale = isTailscaleEndpoint(savedEndpoint);
  const sameKindRaw: string[] = [];
  const otherKind: string[] = [];
  for (let i = 0; i < unique.length; i++) {
    const candidate = unique[i];
    if (isTailscaleEndpoint(candidate) === savedIsTailscale) {
      sameKindRaw.push(candidate);
    } else {
      otherKind.push(candidate);
    }
  }
  const sameKind = listed ? [savedEndpoint] : nearestFirst(savedEndpoint, sameKindRaw);
  if (!crossPaths) {
    return sameKind;
  }
  // An unlisted Tailscale row's replacements trail LAN: the phone's Tailscale may be off too.
  return listed || !savedIsTailscale ? sameKind.concat(otherKind) : otherKind.concat(sameKind);
}

async function sampleStatusRoundTripMs(
  client: DirectTransport,
  signal?: object
): Promise<number | null> {
  if (!client.isAuthenticated()) {
    return null;
  }
  const startedAt = Date.now();
  try {
    const probeParams: StatusProbeParams = { probe: true };
    const reqOptions: Record<string, Object> = {
      'timeoutMs': LATENCY_SAMPLE_TIMEOUT_MS,
      'failWhenDisconnected': true
    };
    if (signal) {
      reqOptions['signal'] = signal as Object;
    }
    const resp = await toRpcClientPort(client).sendRequest('status.get', probeParams, reqOptions) as Record<string, Object>;
    if (resp['ok'] !== true) {
      return null;
    }
    return Math.max(0, Date.now() - startedAt);
  } catch {
    return null;
  }
}

function extractSchemeAndPort(endpoint: string): [string, number] {
  const trimmed = endpoint.trim();
  const schemeSep = trimmed.indexOf('://');
  const scheme = schemeSep > 0 ? trimmed.slice(0, schemeSep).toLowerCase() : 'ws';
  const afterScheme = schemeSep > 0 ? trimmed.slice(schemeSep + 3) : trimmed;
  let authorityEnd = afterScheme.length;
  for (let i = 0; i < afterScheme.length; i++) {
    const ch = afterScheme.charAt(i);
    if (ch === '/' || ch === '?' || ch === '#') {
      authorityEnd = i;
      break;
    }
  }
  const authority = afterScheme.slice(0, authorityEnd);
  let portStr = '';
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    if (closeIdx > 0 && authority.charAt(closeIdx + 1) === ':') {
      portStr = authority.slice(closeIdx + 2);
    }
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx > 0) {
      portStr = authority.slice(colonIdx + 1);
    }
  }
  const parsed = Number(portStr);
  if (portStr && !Number.isNaN(parsed) && parsed > 0 && parsed <= 65535) {
    return [scheme === 'wss' ? 'wss' : 'ws', parsed];
  }
  return [scheme === 'wss' ? 'wss' : 'ws', scheme === 'wss' ? 443 : 6768];
}

function normalizeMatchName(raw: string): string {
  return raw.trim().toLowerCase().replace(/[^a-z0-9]/g, '');
}

function isDesktopTailscalePeer(peer: TailscalePeer): boolean {
  if (!peer.online) {
    return false;
  }
  const os = (peer.os || '').trim().toLowerCase();
  if (os === 'ios' || os === 'android' || os === 'harmony' || os === 'harmonyos') {
    return false;
  }
  return true;
}

function pickPeerIpv4(peer: TailscalePeer): string {
  if (!Array.isArray(peer.tailscaleIps)) {
    return '';
  }
  for (let i = 0; i < peer.tailscaleIps.length; i++) {
    const ip = (peer.tailscaleIps[i] || '').trim();
    if (ip.startsWith('100.') && ip.includes('.') && !ip.includes(':')) {
      return ip;
    }
  }
  return '';
}

interface StatusProbeParams {
  probe: boolean;
}

class DirectProbeClientAdapter implements ProbeRpcClient {
  private state: string = 'connecting';
  private closed: boolean = false;
  private activeClient: DirectTransport | null = null;
  private wonTransport: DirectTransport | null = null;
  private readonly listeners: Set<(state: string) => void> = new Set();

  constructor(
    host: PairedHost,
    baseOffer: PairingOffer,
    onWinner: (client: DirectTransport, path: ConnectionPath, rttMs: number) => void
  ) {
    void this.run(host, baseOffer, onWinner);
  }

  async sendRequest(method: string, params?: object, options?: object): Promise<object> {
    const target = this.wonTransport ?? this.activeClient;
    if (this.closed || !target || !target.isAuthenticated()) {
      throw new RpcRefusal(t('transport.rpc.hostDisconnected'), 'disconnected', false);
    }
    return await toRpcClientPort(target).sendRequest(method, params, options);
  }

  detachWinner(): void {
    this.wonTransport = null;
  }

  getState(): string {
    return this.state;
  }

  onStateChange(listener: (state: string) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    const active = this.activeClient;
    this.activeClient = null;
    if (active) {
      active.onStateChange = () => {};
      active.close();
    }
    const won = this.wonTransport;
    this.wonTransport = null;
    if (won && won !== active) {
      won.onStateChange = () => {};
      won.close();
    }
    this.emit('disconnected');
  }

  private emit(nextState: string): void {
    if (this.state === nextState) {
      return;
    }
    this.state = nextState;
    this.listeners.forEach((listener: (s: string) => void) => {
      try {
        listener(nextState);
      } catch {
        // Ignore listener errors
      }
    });
  }

  private async run(
    host: PairedHost,
    baseOffer: PairingOffer,
    onWinner: (client: DirectTransport, path: ConnectionPath, rttMs: number) => void
  ): Promise<void> {
    const endpoints: string[] = [host.endpoint];
    if (host.vpnEndpoint && host.vpnEndpoint !== host.endpoint) {
      endpoints.push(host.vpnEndpoint);
    }

    for (let i = 0; i < endpoints.length; i++) {
      if (this.closed) {
        return;
      }
      const ep = endpoints[i];
      const path = classifyDirectPath(ep);
      let dialUrl = ep;
      let releaseHook: (() => void) | null = null;
      if (path === 'tailscale') {
        try {
          const resolved: TailscaleResolvedEndpoint | null =
            await getTailscaleBridge().resolveDialEndpoint(ep);
          if (this.closed) {
            resolved?.release?.();
            return;
          }
          if (resolved && resolved.dialUrl) {
            dialUrl = resolved.dialUrl;
            releaseHook = resolved.release ?? null;
          }
        } catch {
          continue;
        }
      }

      const probe = new DirectTransport();
      probe.setReleaseHook(releaseHook);
      this.activeClient = probe;
      const startedAt = Date.now();
      const timeoutMs = directProbeTimeoutMsForEndpoint(ep);
      try {
        await probe.connect({
          endpoint: dialUrl,
          deviceToken: baseOffer.deviceToken,
          publicKeyB64: baseOffer.publicKeyB64,
          hostName: baseOffer.hostName,
          pathHint: path
        }, timeoutMs);
        const probeParams: StatusProbeParams = { probe: true };
        readStatus(await probe.request('status.get', probeParams));
        if (this.closed) {
          probe.close();
          return;
        }
        this.activeClient = null;
        this.wonTransport = probe;
        onWinner(probe, path, Math.max(1, Date.now() - startedAt));
        this.emit('connected');
        return;
      } catch {
        if (this.activeClient === probe) {
          this.activeClient = null;
        }
        probe.onStateChange = () => {};
        probe.close();
      }
    }

    if (!this.closed) {
      this.emit('disconnected');
    }
  }
}

class DeferredProbeClientAdapter implements ProbeRpcClient {
  private readonly listeners: Set<(s: string) => void> = new Set();
  private aborted: boolean = false;
  private inner: DirectProbeClientAdapter | null = null;

  constructor(
    hostsStore: HostStore,
    targetHost: PairedHost,
    onLoaded: (o: PairingOffer) => void,
    onWin: (c: DirectTransport, p: ConnectionPath, rtt: number) => void
  ) {
    void hostsStore.offerForHost(targetHost).then((offer: PairingOffer) => {
      onLoaded(offer);
      if (this.aborted) {
        return;
      }
      const adapter = new DirectProbeClientAdapter(targetHost, offer, onWin);
      this.inner = adapter;
      adapter.onStateChange((s: string) => {
        this.listeners.forEach((fn: (st: string) => void) => fn(s));
      });
    }).catch(() => {
      if (!this.aborted) {
        this.listeners.forEach((fn: (st: string) => void) => fn('disconnected'));
      }
    });
  }

  async sendRequest(method: string, params?: object, options?: object): Promise<object> {
    if (this.aborted || !this.inner) {
      throw new RpcRefusal(t('transport.rpc.hostDisconnected'), 'disconnected', false);
    }
    return await this.inner.sendRequest(method, params, options);
  }

  detachWinner(): void {
    this.inner?.detachWinner();
  }

  getState(): string {
    return this.inner ? this.inner.getState() : 'connecting';
  }

  onStateChange(listener: (state: string) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  close(): void {
    this.aborted = true;
    this.inner?.close();
  }
}

export interface DirectReturnProbeDeps {
  hosts: HostStore;
  pathHealth: PathHealthStore;
  activePaths: Map<string, ConnectionPath>;
  getClient: (hostId: string) => LogicalRpcTransport | undefined;
  listHosts: () => PairedHost[];
  isAlive: (hostId: string) => boolean;
  isOpening: (hostId: string) => boolean;
  onAdoptDirect: (host: PairedHost, client: DirectTransport, path: ConnectionPath) => void;
  onHostsChanged: () => void;
}

/**
 * Probes LAN and Tailscale direct paths to promote active Relay sessions back to direct links.
 */
export class HostDirectProbeService {
  private readonly deps: DirectReturnProbeDeps;
  private readonly directReturnProbes: Map<string, DirectReturnProbe> = new Map();
  private readonly directProbing: Set<string> = new Set();
  private readonly tailscaleDiscoveryInFlight: Set<string> = new Set();
  private readonly lastTailscaleDiscoveryAt: Map<string, number> = new Map();
  private readonly endpointFollowState: Map<string, EndpointFollowState> = new Map();

  constructor(deps: DirectReturnProbeDeps) {
    this.deps = deps;
  }

  async suggestedVpn(client: LogicalRpcTransport | undefined): Promise<string[]> {
    if (!client || !client.isAuthenticated()) {
      return [];
    }
    try {
      const result = readResult(await client.request('pairing.getDirectEndpoints'));
      return vpnCandidates(result);
    } catch {
      return [];
    }
  }

  async verifyVpn(host: PairedHost, endpoint: string): Promise<boolean> {
    const normalized = endpoint.trim();
    if (!normalized.startsWith('ws://') && !normalized.startsWith('wss://')) {
      throw new Error(t('application.hostConnection.invalidWsUrl'));
    }
    const baseOffer = await this.deps.hosts.offerForHost(host);
    let dialUrl = normalized;
    let releaseHook: (() => void) | null = null;
    if (classifyDirectPath(normalized) === 'tailscale') {
      const resolved: TailscaleResolvedEndpoint | null =
        await getTailscaleBridge().resolveDialEndpoint(normalized);
      if (resolved && resolved.dialUrl) {
        dialUrl = resolved.dialUrl;
        releaseHook = resolved.release ?? null;
      }
    }
    const probeOffer: PairingOffer = {
      endpoint: dialUrl,
      deviceToken: baseOffer.deviceToken,
      publicKeyB64: baseOffer.publicKeyB64,
      hostName: baseOffer.hostName,
      pathHint: classifyDirectPath(normalized)
    };
    const probe = new DirectTransport();
    probe.setReleaseHook(releaseHook);
    const probeTimeoutMs = classifyDirectPath(normalized) === 'tailscale'
      ? TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS
      : 8000;
    try {
      await probe.connect(probeOffer, probeTimeoutMs);
      readStatus(await probe.request('status.get'));
      await this.deps.hosts.setVpnEndpoint(host.id, normalized);
      this.deps.onHostsChanged();
      return true;
    } finally {
      probe.close();
    }
  }

  arriveOrStartDirectReturnProbe(hostId: string): void {
    const existing = this.directReturnProbes.get(hostId);
    if (existing) {
      existing.arrive();
      return;
    }
    this.deps.pathHealth.noteNetworkArrival(hostId);
    this.startDirectReturnProbe(hostId);
    this.directReturnProbes.get(hostId)?.arrive();
  }

  resumeOrStartDirectReturnProbe(hostId: string): void {
    const existing = this.directReturnProbes.get(hostId);
    if (existing) {
      existing.schedule();
      return;
    }
    this.startDirectReturnProbe(hostId);
  }

  pauseDirectReturnProbes(): void {
    this.directReturnProbes.forEach((probe: DirectReturnProbe) => {
      probe.pause();
    });
  }

  startDirectReturnProbe(hostId: string): void {
    this.stopDirectReturnProbe(hostId);
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    const hostSnapshot = this.deps.listHosts().find((item: PairedHost) => item.id === hostId);
    if (!hostSnapshot || (hostSnapshot.connectionPreference ?? 'auto') !== 'auto') {
      return;
    }
    let wonClient: DirectTransport | null = null;
    let wonPath: ConnectionPath = classifyDirectPath(hostSnapshot.endpoint);
    let wonRttMs: number | null = null;
    let cachedOffer: PairingOffer | null = null;

    const directTimeoutMs = hostSnapshot.vpnEndpoint || classifyDirectPath(hostSnapshot.endpoint) === 'tailscale'
      ? TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS
      : directProbeTimeoutMsForEndpoint(hostSnapshot.endpoint);

    const probe = new DirectReturnProbe(
      {
        now: (): number => Date.now(),
        setTimer: (callback: () => void, ms: number): number => setTimeout(callback, ms),
        clearTimer: (id: number): void => {
          clearTimeout(id);
        },
        openDirect: (): ProbeRpcClient => {
          const latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === hostId) ?? hostSnapshot;
          if (!cachedOffer) {
            return new DeferredProbeClientAdapter(
              this.deps.hosts,
              latestHost,
              (o: PairingOffer) => {
                cachedOffer = o;
              },
              (c: DirectTransport, p: ConnectionPath, rtt: number) => {
                wonClient = c;
                wonPath = p;
                wonRttMs = rtt;
              }
            );
          }
          return new DirectProbeClientAdapter(latestHost, cachedOffer, (c: DirectTransport, p: ConnectionPath, rtt: number) => {
            wonClient = c;
            wonPath = p;
            wonRttMs = rtt;
          });
        },
        directPath: wonPath === 'tailscale' ? 'tailscale' : 'lan',
        directProbeTimeoutMs: directTimeoutMs
      },
      {
        hysteresis: this.deps.pathHealth.getOrCreateHysteresis(hostId),
        canSchedule: (): boolean => this.deps.isAlive(hostId) &&
          this.deps.activePaths.get(hostId) === 'relay' &&
          (this.deps.listHosts().find((item: PairedHost) => item.id === hostId)?.connectionPreference ?? 'auto') === 'auto',
        canAttempt: (): boolean => !this.deps.isOpening(hostId) && !this.directProbing.has(hostId),
        adoptsAtOnce: (): boolean => {
          const live = this.deps.getClient(hostId);
          return !(live && live.isAuthenticated());
        },
        sampleRelayRoundTripMs: async (signal: object): Promise<number | null> => {
          const liveRelay = this.deps.getClient(hostId);
          return liveRelay ? sampleStatusRoundTripMs(liveRelay, signal) : null;
        },
        onProbeResult: (reachable: boolean): void => {
          if (reachable) {
            this.deps.pathHealth.recordSuccess(hostId, wonPath, wonRttMs, networkMonitor.getSnapshot().fingerprint);
          }
        },
        beginOperation: (): void => {
          this.directProbing.add(hostId);
        },
        migrate: async (client: ProbeRpcClient, _path: ConnectionPath, shouldAbort: () => boolean): Promise<void> => {
          const migrated = wonClient;
          const migratedPath = wonPath;
          wonClient = null;
          wonRttMs = null;
          if (!migrated) {
            return;
          }
          if (client instanceof DirectProbeClientAdapter) {
            client.detachWinner();
          } else if (client instanceof DeferredProbeClientAdapter) {
            client.detachWinner();
          }
          if (shouldAbort() || !this.deps.isAlive(hostId) || this.deps.activePaths.get(hostId) !== 'relay') {
            migrated.close();
            return;
          }
          const latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === hostId) ?? hostSnapshot;
          this.deps.onAdoptDirect(latestHost, migrated, migratedPath);
        },
        onDirectMigrated: async (): Promise<void> => {
          this.deps.pathHealth.notePromotedPathSuccess(hostId);
        },
        afterProbe: (): void => {
          this.directProbing.delete(hostId);
          if (wonClient) {
            wonClient.close();
            wonClient = null;
          }
        }
      }
    );
    this.directReturnProbes.set(hostId, probe);
    probe.schedule();
  }

  stopDirectReturnProbe(hostId: string): void {
    const probe = this.directReturnProbes.get(hostId);
    if (probe) {
      this.directReturnProbes.delete(hostId);
      probe.stop();
    }
  }

  clearHostDiscovery(hostId: string): void {
    this.tailscaleDiscoveryInFlight.delete(hostId);
    this.lastTailscaleDiscoveryAt.delete(hostId);
    this.endpointFollowState.delete(hostId);
  }

  stopAllProbes(clearProbingFlags: boolean = false): void {
    this.directReturnProbes.forEach((probe: DirectReturnProbe) => {
      probe.stop();
    });
    this.directReturnProbes.clear();
    if (clearProbingFlags) {
      this.directProbing.clear();
      this.tailscaleDiscoveryInFlight.clear();
      this.lastTailscaleDiscoveryAt.clear();
      this.endpointFollowState.clear();
    }
  }

  async discoverAndAdoptTailscalePeer(host: PairedHost): Promise<boolean> {
    if (!this.deps.isAlive(host.id) || this.tailscaleDiscoveryInFlight.has(host.id)) {
      return false;
    }
    const pref = host.connectionPreference ?? 'auto';
    if (pref === 'direct' || pref === 'relay') {
      return false;
    }
    if ((host.vpnEndpoint && host.vpnEndpoint.trim().length > 0) || isTailscaleEndpoint(host.endpoint)) {
      return false;
    }
    if (!embeddedTailscaleService.isReady()) {
      return false;
    }
    const now = Date.now();
    const lastAttempt = this.lastTailscaleDiscoveryAt.get(host.id) ?? 0;
    if (now - lastAttempt < TAILSCALE_DISCOVERY_COOLDOWN_MS) {
      return false;
    }

    this.tailscaleDiscoveryInFlight.add(host.id);
    this.lastTailscaleDiscoveryAt.set(host.id, now);
    try {
      let snapshot = embeddedTailscaleService.getSnapshot();
      if (snapshot.peers.length === 0) {
        snapshot = await embeddedTailscaleService.refreshStatus();
      }
      if (!this.deps.isAlive(host.id) || snapshot.peers.length === 0) {
        return false;
      }

      const targetKey = normalizeMatchName(host.name);
      const preferredIps: string[] = [];
      const otherIps: string[] = [];
      for (let i = 0; i < snapshot.peers.length; i++) {
        const peer = snapshot.peers[i];
        if (!isDesktopTailscalePeer(peer)) {
          continue;
        }
        const ip = pickPeerIpv4(peer);
        if (!ip) {
          continue;
        }
        const peerHostNorm = normalizeMatchName(peer.hostName || '');
        const peerDnsNorm = normalizeMatchName((peer.dnsName || '').split('.')[0] ?? '');
        const nameMatches = targetKey.length > 0 && (
          (peerHostNorm.length > 0 && (peerHostNorm.includes(targetKey) || targetKey.includes(peerHostNorm))) ||
          (peerDnsNorm.length > 0 && (peerDnsNorm.includes(targetKey) || targetKey.includes(peerDnsNorm)))
        );
        if (nameMatches) {
          preferredIps.push(ip);
        } else {
          otherIps.push(ip);
        }
      }

      const orderedIps = preferredIps.concat(otherIps);
      if (orderedIps.length === 0) {
        appLog.info('OrcaConn', `tailscale peer discovery: no online desktop peers host=${host.id}`);
        return false;
      }

      const schemeAndPort = extractSchemeAndPort(host.endpoint);
      const scheme = schemeAndPort[0];
      const port = schemeAndPort[1];
      const baseOffer = await this.deps.hosts.offerForHost(host);
      const maxChecks = Math.min(MAX_TAILSCALE_PEER_PROBES, orderedIps.length);

      for (let i = 0; i < maxChecks; i++) {
        if (!this.deps.isAlive(host.id)) {
          return false;
        }
        const candidate = `${scheme}://${orderedIps[i]}:${port}`;
        let resolved: TailscaleResolvedEndpoint | null = null;
        try {
          resolved = await getTailscaleBridge().resolveDialEndpoint(candidate);
        } catch {
          continue;
        }
        if (!resolved || !resolved.dialUrl) {
          resolved?.release?.();
          continue;
        }
        const probe = new DirectTransport();
        probe.setReleaseHook(resolved.release ?? null);
        try {
          await probe.connect({
            endpoint: resolved.dialUrl,
            deviceToken: baseOffer.deviceToken,
            publicKeyB64: baseOffer.publicKeyB64,
            hostName: baseOffer.hostName,
            pathHint: 'tailscale'
          }, TAILSCALE_DISCOVERY_PROBE_TIMEOUT_MS);
          const probeParams: StatusProbeParams = { probe: true };
          readStatus(await probe.request('status.get', probeParams));
          await this.deps.hosts.setVpnEndpoint(host.id, candidate);
          this.deps.onHostsChanged();
          appLog.info('OrcaConn', `discovered & saved Tailscale endpoint host=${host.id} ep=${candidate}`);
          return true;
        } catch {
          // Not the matching host or port unreachable; try next peer
        } finally {
          probe.close();
        }
      }
      return false;
    } catch (err) {
      appLog.warn('OrcaConn', `tailscale peer discovery failed host=${host.id} err=${(err as Error).message}`);
      return false;
    } finally {
      this.tailscaleDiscoveryInFlight.delete(host.id);
    }
  }

  private getOrCreateFollowState(hostId: string): EndpointFollowState {
    let state = this.endpointFollowState.get(hostId);
    if (!state) {
      state = { generation: 0, nextReplacement: 0, missedAt: 0 };
      this.endpointFollowState.set(hostId, state);
    }
    return state;
  }

  /**
   * Called on a real network move (deduped by fingerprint): cancels any in-flight verification on the
   * old network, clears the miss throttle, and immediately retries the desktop's other path when on Relay.
   */
  onNetworkMoved(host: PairedHost, client: DirectTransport, onRelay: boolean): void {
    const state = this.getOrCreateFollowState(host.id);
    state.generation++;
    state.nextReplacement = 0;
    state.missedAt = 0;
    if (onRelay && client.isAuthenticated()) {
      void this.followDirectEndpoints(host, client, true);
    }
  }

  async followDirectEndpoints(host: PairedHost, client: DirectTransport, onRelay: boolean = false): Promise<void> {
    if (!this.deps.isAlive(host.id) || !client.isAuthenticated()) {
      return;
    }
    const followState = this.getOrCreateFollowState(host.id);
    if (followState.missedAt > 0 && Date.now() - followState.missedAt < FAILED_REPLACEMENT_RETRY_MS) {
      return;
    }
    const runGeneration = followState.generation;
    try {
      const result = readResult(await client.request('pairing.getDirectEndpoints'));
      if (followState.generation !== runGeneration || !this.deps.isAlive(host.id)) {
        return;
      }
      const vpns = vpnCandidates(result);
      if (vpns.length > 0 && (!host.vpnEndpoint || !vpns.includes(host.vpnEndpoint))) {
        await this.deps.hosts.setVpnEndpoint(host.id, vpns[0]);
        this.deps.onHostsChanged();
        appLog.info('OrcaConn', `synced Tailscale/VPN endpoint from host=${host.id} ep=${vpns[0]}`);
      }
      const rawEndpoints = result['endpoints'];
      if (!Array.isArray(rawEndpoints)) {
        return;
      }
      const rawList = rawEndpoints as Object[];
      const endpoints: string[] = [];
      for (let i = 0; i < rawList.length; i++) {
        const ep = rawList[i];
        if (typeof ep === 'string' && ep.trim().length > 0) {
          endpoints.push(ep.trim());
        }
      }
      const candidates = directEndpointCandidates(host.endpoint, endpoints, onRelay);
      if (candidates.length === 0) {
        return;
      }
      const baseOffer = await this.deps.hosts.offerForHost(host);
      if (followState.generation !== runGeneration || !this.deps.isAlive(host.id)) {
        return;
      }
      const startIndex = followState.nextReplacement % candidates.length;
      const maxChecks = Math.min(MAX_REPLACEMENT_DIALS_PER_READ, candidates.length);
      for (let checked = 0; checked < maxChecks; checked++) {
        if (followState.generation !== runGeneration || !this.deps.isAlive(host.id)) {
          return;
        }
        const idx = (startIndex + checked) % candidates.length;
        const candidate = candidates[idx];
        const path = classifyDirectPath(candidate);
        let dialUrl = candidate;
        let releaseHook: (() => void) | null = null;
        if (path === 'tailscale') {
          try {
            const resolved: TailscaleResolvedEndpoint | null =
              await getTailscaleBridge().resolveDialEndpoint(candidate);
            if (followState.generation !== runGeneration || !this.deps.isAlive(host.id)) {
              resolved?.release?.();
              return;
            }
            if (resolved && resolved.dialUrl) {
              dialUrl = resolved.dialUrl;
              releaseHook = resolved.release ?? null;
            }
          } catch {
            followState.nextReplacement = idx + 1;
            continue;
          }
        }
        const probe = new DirectTransport();
        probe.setReleaseHook(releaseHook);
        const timeoutMs = path === 'tailscale' ? TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS : 4000;
        try {
          await probe.connect({
            endpoint: dialUrl,
            deviceToken: baseOffer.deviceToken,
            publicKeyB64: baseOffer.publicKeyB64,
            hostName: baseOffer.hostName,
            pathHint: path
          }, timeoutMs);
          const probeParams: StatusProbeParams = { probe: true };
          readStatus(await probe.request('status.get', probeParams));
          probe.close();
          if (followState.generation !== runGeneration || !this.deps.isAlive(host.id)) {
            return;
          }
          followState.nextReplacement = 0;
          if (candidate === host.endpoint) {
            // Saved endpoint still answers; keep it and throttle redundant checks on focus.
            followState.missedAt = Date.now();
            return;
          }
          followState.missedAt = 0;
          if (path === 'tailscale') {
            await this.deps.hosts.setVpnEndpoint(host.id, candidate);
          } else {
            await this.deps.hosts.setDirectEndpoint(host.id, candidate);
          }
          this.deps.onHostsChanged();
          appLog.info('OrcaConn', `adopted ${path} direct endpoint host=${host.id}`);
          if (onRelay) {
            this.arriveOrStartDirectReturnProbe(host.id);
          }
          return;
        } catch {
          probe.close();
          followState.nextReplacement = idx + 1;
        }
      }
      if (followState.generation === runGeneration) {
        followState.missedAt = Date.now();
      }
    } catch {
      // Best-effort direct endpoint refresh
    }
  }
}

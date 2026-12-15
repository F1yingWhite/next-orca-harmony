import { BusinessError } from '@kit.BasicServicesKit';
import { I18nParams, t } from '../i18n/harmony-i18n';
import { appLog } from '../platform/diagnostic-log-service';
import {
  ConnectivityHandoffs,
  isTailscaleEndpoint,
  NetworkStateReport,
  RelayDirectorHttpError,
  RelayRetryDelays
} from '../mobile/orca-mobile';
import { HostStore, PairedHost } from '../persistence/host-store';
import { evaluateCompat } from '../protocol/protocol-version';
import { readResult, readStatus } from '../protocol/reply-readers';
import { hostFingerprint, randomBytes } from '../security/byte-codec';
import { assertMobilePairingOffer, PairingOffer, PairingRelay } from '../security/pairing-codec';
import { ConnectionState, DirectTransport } from '../transport/direct-transport';
import { LogicalRpcTransport } from '../transport/logical-transport';
import {
  DialAuthFailedError,
  DialCancelledError,
  DialCancelToken,
  MultipathDialer,
  MultipathDialResult,
  RelayAuthFailedError,
  RelayDirectorBackoffError
} from '../transport/multipath-dialer';
import { networkMonitor } from '../transport/network-monitor';
import { PathHealthStore } from '../transport/path-health';
import { RelayOuterError, RelayTransport, resolveInviteMovedFromDirector } from '../transport/relay-transport';
import { getTailscaleBridge, TailscaleResolvedEndpoint } from '../transport/tailscale-bridge';
import {
  classifyDirectPath,
  ConnectionPath,
  isLoopbackEndpoint,
  isUnreachableFromPhone,
  MobileRelayEndpoint,
  NetworkSnapshot
} from '../transport/transport-types';
import { TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS } from './host-direct-probe-service';
import { HostRelayLeaseService, ProvisionedRelayInfo } from './host-relay-lease-service';

export const AUTH_REJECTION_BUDGET = 3;
// First drop right after foreground return is usually an OS-killed background socket; redial without backoff.
const DIRECT_RESUME_IMMEDIATE_REDIAL_WINDOW_MS = 5000;
const POST_CONNECT_REFRESH_RETRY_MS = 1500;
// 03361338a: hedge silent resumed relay sooner (500ms vs legacy 750ms).
const FOREGROUND_HEDGE_DELAY_MS = 500;
// 03361338a: 1001 ("going away") gets one jittered 1-2s quick redial per streak.
const GOING_AWAY_REDIAL_MIN_MS = 1000;
const GOING_AWAY_REDIAL_SPAN_MS = 1000;
// 03361338a: failed spare dials (foreground hedge, lease rotation) back off on their own streak.
const SPARE_DIAL_BASE_MS = 5000;
const SPARE_DIAL_OFFLINE_BASE_MS = 15000;
const SPARE_DIAL_MAX_MS = 60000;

interface TicketExchangeParams {
  deviceToken: string;
}

interface RaceWinner {
  client: DirectTransport;
  path: ConnectionPath;
  status: Record<string, Object>;
}

interface OpeningSlot {
  generation: number;
  cancel: DialCancelToken;
  promise: Promise<void>;
}

export interface HostDialServiceDeps {
  hosts: HostStore;
  pathHealth: PathHealthStore;
  relayLease: HostRelayLeaseService;
  clients: Map<string, LogicalRpcTransport>;
  activePaths: Map<string, ConnectionPath>;
  listHosts: () => PairedHost[];
  isAlive: (hostId: string) => boolean;
  isShuttingDownOrRemoved: (hostId: string) => boolean;
  isForeground: () => boolean;
  attachPhysical: (host: PairedHost, physical: DirectTransport, path: ConnectionPath, seamless: boolean) => void;
  stopDirectReturnProbe: (hostId: string) => void;
  followDirectEndpoints: (host: PairedHost, client: DirectTransport, onRelay?: boolean) => Promise<void>;
  discoverTailscalePeer: (host: PairedHost) => Promise<boolean>;
  subscribeNotifications: (host: PairedHost) => void;
  refreshHost: (hostId: string) => Promise<void>;
  onHostsChanged: () => void;
  onCapabilities: (hostId: string, capabilities: string[]) => void;
  onStateChange: (hostId: string, state: ConnectionState) => void;
  onError: (hostId: string, message: string) => void;
  onReconnected: (hostId: string) => void;
}

export function numberField(record: Record<string, Object>, key: string): number {
  return typeof record[key] === 'number' ? record[key] as number : 0;
}

export function stringArrayField(record: Record<string, Object>, key: string): string[] {
  const value = record[key];
  return Array.isArray(value) ? value as string[] : [];
}

export function hostIdForPublicKey(publicKey: string): string {
  return `direct:${hostFingerprint(publicKey).replace(/ /g, '')}`;
}

function randomHex(length: number): string {
  const bytes = randomBytes(length);
  let result = '';
  for (let i = 0; i < bytes.length; i++) {
    result += bytes[i].toString(16).padStart(2, '0');
  }
  return result;
}

function toNetworkStateReport(snapshot: NetworkSnapshot): NetworkStateReport {
  return {
    isConnected: snapshot.online,
    isInternetReachable: snapshot.hasInternet !== undefined ? snapshot.hasInternet : snapshot.online,
    type: snapshot.bearer
  };
}

/**
 * Handles host pairing, multipath connection opening, foreground hedging, and reconnect backoff.
 */
export class HostDialService {
  readonly dialer: MultipathDialer = new MultipathDialer();
  private readonly deps: HostDialServiceDeps;
  private readonly opening: Map<string, OpeningSlot> = new Map();
  private openingGenCounter: number = 0;
  private readonly reconnectTimers: Map<string, number> = new Map();
  private readonly reconnectAttempts: Map<string, number> = new Map();
  private readonly reconnectHostOffline: Map<string, boolean> = new Map();
  private readonly reconnectRetryAfterMs: Map<string, number> = new Map();
  private readonly reconnectRetryAfterNotBeforeMs: Map<string, number> = new Map();
  private readonly reconnectGoingAway: Map<string, boolean> = new Map();
  private readonly goingAwayRedialSpent: Set<string> = new Set();
  private readonly spareDialFailures: Map<string, number> = new Map();
  private readonly spareDialNotBeforeMs: Map<string, number> = new Map();
  private readonly foregroundHedgeTimers: Map<string, number> = new Map();
  private readonly postConnectRefreshTimers: Map<string, number> = new Map();
  private readonly authRejectionCounts: Map<string, number> = new Map();
  private readonly lastConnectedAppResumeAt: Map<string, number> = new Map();
  private readonly retryDelays: RelayRetryDelays = new RelayRetryDelays(randomBytes);
  private readonly connectivityHandoffs: ConnectivityHandoffs = new ConnectivityHandoffs();
  private readonly handoffConsumedByHost: Map<string, number> = new Map();

  constructor(deps: HostDialServiceDeps) {
    this.deps = deps;
    this.connectivityHandoffs.note(toNetworkStateReport(networkMonitor.getSnapshot()));
    networkMonitor.subscribe((snapshot: NetworkSnapshot) => {
      this.handleNetworkSnapshot(snapshot);
    });
  }

  private handleNetworkSnapshot(snapshot: NetworkSnapshot): void {
    const prevHandoff = this.connectivityHandoffs.current();
    this.connectivityHandoffs.note(toNetworkStateReport(snapshot));
    const nextHandoff = this.connectivityHandoffs.current();
    if (nextHandoff <= prevHandoff || !this.connectivityHandoffs.isConnected()) {
      return;
    }
    const now = Date.now();
    const hosts = this.deps.listHosts();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      if (
        !this.deps.isAlive(host.id) ||
        this.deps.pathHealth.isAuthBlocked(host.id) ||
        this.opening.has(host.id) ||
        !this.reconnectTimers.has(host.id) ||
        this.handoffConsumedByHost.get(host.id) === nextHandoff
      ) {
        continue;
      }
      // Genuine connectivity handoff grants one immediate dial without bypassing Retry-After.
      const retryAfterUntil = this.reconnectRetryAfterNotBeforeMs.get(host.id) ?? 0;
      if (retryAfterUntil > now) {
        continue;
      }
      this.handoffConsumedByHost.set(host.id, nextHandoff);
      this.clearReconnectTimer(host.id);
      this.resetReconnectAttempt(host.id);
      appLog.info('OrcaConn', `connectivity handoff #${nextHandoff} immediate redial host=${host.id}`);
      void this.openHost(host, false, true).catch(() => {});
    }
  }

  isOpening(hostId: string): boolean {
    return this.opening.has(hostId);
  }

  registerOpeningSlot(hostId: string, cancel: DialCancelToken, promise: Promise<void>): number {
    const generation = ++this.openingGenCounter;
    const slot: OpeningSlot = { generation, cancel, promise };
    this.opening.set(hostId, slot);
    return generation;
  }

  isCurrentOpeningSlot(hostId: string, generation: number): boolean {
    return this.opening.get(hostId)?.generation === generation;
  }

  clearOpeningSlot(hostId: string, generation: number): void {
    if (this.opening.get(hostId)?.generation === generation) {
      this.opening.delete(hostId);
    }
  }

  cancelOpening(hostId: string): void {
    const slot = this.opening.get(hostId);
    if (slot) {
      slot.cancel.cancel();
      this.opening.delete(hostId);
    }
  }

  resetReconnectAttempt(hostId: string): void {
    this.reconnectAttempts.set(hostId, 0);
    this.goingAwayRedialSpent.delete(hostId);
    this.reconnectGoingAway.delete(hostId);
  }

  noteRelayGoingAway(hostId: string): void {
    this.reconnectGoingAway.set(hostId, true);
  }

  noteSpareDialFailure(hostId: string, error: Object): void {
    const streak = (this.spareDialFailures.get(hostId) ?? 0) + 1;
    this.spareDialFailures.set(hostId, streak);
    const isOfflineOrDraining = error instanceof RelayOuterError &&
      (error.isHostOffline() || error.isDirectorRecoverable());
    const base = isOfflineOrDraining ? SPARE_DIAL_OFFLINE_BASE_MS : SPARE_DIAL_BASE_MS;
    const rawDelay = Math.min(SPARE_DIAL_MAX_MS, base * Math.pow(2, Math.max(0, streak - 1)));
    const retryAfter = error instanceof RelayDirectorBackoffError ? error.retryAfterMs : 0;
    const jitterBytes = randomBytes(1);
    const jitterFactor = 0.75 + (jitterBytes[0] / 255) * 0.5;
    const delay = Math.max(retryAfter, Math.round(rawDelay * jitterFactor));
    this.spareDialNotBeforeMs.set(hostId, Date.now() + delay);
  }

  resetSpareDialFailures(hostId: string): void {
    this.spareDialFailures.delete(hostId);
    this.spareDialNotBeforeMs.delete(hostId);
  }

  noteConnectedAppResume(hostId: string): void {
    this.lastConnectedAppResumeAt.set(hostId, Date.now());
  }

  clearConnectedAppResume(hostId: string): void {
    this.lastConnectedAppResumeAt.delete(hostId);
  }

  consumeImmediateResumeRedial(hostId: string): boolean {
    const resumedAt = this.lastConnectedAppResumeAt.get(hostId);
    if (
      !this.deps.isForeground() ||
      resumedAt === undefined ||
      (this.reconnectAttempts.get(hostId) ?? 0) > 0 ||
      Date.now() - resumedAt > DIRECT_RESUME_IMMEDIATE_REDIAL_WINDOW_MS
    ) {
      return false;
    }
    this.lastConnectedAppResumeAt.delete(hostId);
    return true;
  }

  resetAuthRejectionCount(hostId: string): void {
    this.authRejectionCounts.set(hostId, 0);
  }

  incrementAuthRejection(hostId: string): number {
    const next = (this.authRejectionCounts.get(hostId) ?? 0) + 1;
    this.authRejectionCounts.set(hostId, next);
    return next;
  }

  async pair(offer: PairingOffer): Promise<PairedHost> {
    assertMobilePairingOffer(offer);
    const hostId = hostIdForPublicKey(offer.publicKeyB64);
    this.deps.pathHealth.clearAuthBlocked(hostId);
    this.authRejectionCounts.delete(hostId);

    let winner: RaceWinner;
    if (offer.relay) {
      winner = await this.racePairDirectAndRelay(offer, offer.relay);
    } else {
      const client = new DirectTransport();
      try {
        const directPath = classifyDirectPath(offer.endpoint);
        let dialOffer: PairingOffer = offer;
        if (directPath === 'tailscale') {
          const resolved: TailscaleResolvedEndpoint | null =
            await getTailscaleBridge().resolveDialEndpoint(offer.endpoint);
          if (resolved && resolved.dialUrl) {
            client.setReleaseHook(resolved.release ?? null);
            dialOffer = {
              endpoint: resolved.dialUrl,
              deviceToken: offer.deviceToken,
              publicKeyB64: offer.publicKeyB64,
              hostName: offer.hostName,
              pathHint: directPath
            };
          }
        }
        await client.connect(dialOffer);
        const status = readStatus(await client.request('status.get'));
        winner = { client, path: directPath, status };
      } catch (error) {
        client.close();
        throw error as Error;
      }
    }

    const client = winner.client;
    try {
      const status = winner.status;
      const compat = evaluateCompat(numberField(status, 'protocolVersion'),
        numberField(status, 'minCompatibleMobileVersion'));
      if (!compat.compatible) {
        throw new Error(compat.reason === 'mobile-too-old'
          ? t('application.hostConnection.upgradeHarmony')
          : t('application.hostConnection.upgradeDesktop'));
      }
      let token = offer.deviceToken;
      if (stringArrayField(status, 'capabilities').includes('pairing.ticket-exchange.v1')) {
        const candidateToken = randomHex(24);
        try {
          const params: TicketExchangeParams = { deviceToken: candidateToken };
          const exchanged = readResult(await client.request('pairing.exchangeTicket', params));
          if (typeof exchanged['deviceId'] === 'string') {
            token = candidateToken;
          }
        } catch (exchangeError) {
          appLog.warn('OrcaConn', `ticket exchange failed, falling back to scanned token: ${(exchangeError as Error).message}`);
        }
      }

      let provisionedRelay: ProvisionedRelayInfo | null = null;
      if (offer.relay) {
        try {
          provisionedRelay = await this.deps.relayLease.provisionRelayResumeCredential(client);
        } catch (error) {
          if (winner.path === 'relay') {
            throw error as Error;
          }
        }
      }

      let saved: PairedHost;
      try {
        saved = await this.deps.hosts.saveHost({
          endpoint: offer.endpoint,
          publicKeyB64: offer.publicKeyB64,
          deviceToken: token,
          hostName: typeof status['machineName'] === 'string' ? status['machineName'] as string : offer.hostName
        }, provisionedRelay?.relay);
        if (provisionedRelay) {
          await this.deps.hosts.saveRelayCredential(
            saved.id,
            provisionedRelay.resumeToken,
            provisionedRelay.version,
            provisionedRelay.expiresAt
          );
        }
      } catch (error) {
        const failure = error as BusinessError;
        const errParams: I18nParams = {
          'code': String(failure.code ?? ''),
          'message': failure.message ?? ''
        };
        throw new Error(t('application.hostConnection.saveCredentialsFailed', errParams));
      }

      const pairCaps = stringArrayField(status, 'capabilities');
      this.deps.onCapabilities(saved.id, pairCaps);
      this.authRejectionCounts.set(saved.id, 0);
      this.dialer.noteHostConnected(saved.id);
      this.deps.attachPhysical(saved, client, winner.path, false);
      this.reconnectAttempts.set(hostId, 0);
      this.deps.subscribeNotifications(saved);
      this.deps.onHostsChanged();
      void this.deps.followDirectEndpoints(saved, client, winner.path === 'relay');
      return saved;
    } catch (error) {
      client.close();
      this.deps.clients.delete(hostId);
      throw error as Error;
    }
  }

  async openHost(host: PairedHost, forceFresh: boolean = false, silent: boolean = false): Promise<void> {
    if (!forceFresh) {
      const existingLogical = this.deps.clients.get(host.id);
      if (existingLogical && existingLogical.isAuthenticated()) {
        return;
      }
      const existingSlot = this.opening.get(host.id);
      if (existingSlot) {
        return existingSlot.promise;
      }
    } else {
      this.cancelOpening(host.id);
    }

    const generation = ++this.openingGenCounter;
    const cancel = new DialCancelToken();
    const promise = this.connectHostWithSlot(host, generation, cancel, forceFresh, silent);
    const slot: OpeningSlot = { generation, cancel, promise };
    this.opening.set(host.id, slot);
    try {
      await promise;
    } finally {
      if (this.opening.get(host.id)?.generation === generation) {
        this.opening.delete(host.id);
      }
    }
  }

  armForegroundHedge(host: PairedHost, logical: LogicalRpcTransport): void {
    const inboundBefore = logical.lastInboundAt;
    const resumeGeneration = logical.getGeneration();
    this.clearForegroundHedgeTimer(host.id);
    const notBefore = this.spareDialNotBeforeMs.get(host.id) ?? 0;
    const spareWaitMs = Math.max(0, notBefore - Date.now());
    const hedgeDelayMs = Math.max(FOREGROUND_HEDGE_DELAY_MS, spareWaitMs);
    const timer = setTimeout(() => {
      this.foregroundHedgeTimers.delete(host.id);
      if (!this.deps.isAlive(host.id)) {
        return;
      }
      const current = this.deps.clients.get(host.id);
      if (current && current.isAuthenticated() &&
        current.getGeneration() === resumeGeneration &&
        current.lastInboundAt === inboundBefore) {
        void this.hedgeForegroundReplacement(host, inboundBefore, resumeGeneration);
      }
    }, hedgeDelayMs);
    this.foregroundHedgeTimers.set(host.id, timer);
  }

  scheduleReconnect(hostId: string): void {
    if (!this.deps.isAlive(hostId) ||
      this.deps.pathHealth.isAuthBlocked(hostId) || this.reconnectTimers.has(hostId) ||
      this.opening.has(hostId)) {
      return;
    }
    const host = this.deps.listHosts().find((item: PairedHost) => item.id === hostId);
    if (!host) {
      return;
    }
    const attempt = (this.reconnectAttempts.get(hostId) ?? 0) + 1;
    this.reconnectAttempts.set(hostId, attempt);
    const hostOffline = this.reconnectHostOffline.get(hostId) === true;
    const retryAfterFloor = this.reconnectRetryAfterMs.get(hostId) ?? 0;
    const goingAway = this.reconnectGoingAway.get(hostId) === true;
    this.reconnectGoingAway.delete(hostId);
    const directorSlowDelay = this.dialer.slowDirectorRefusalDelayMs(hostId, this.retryDelays, attempt, retryAfterFloor);
    let delay: number;
    if (directorSlowDelay !== null) {
      this.deps.pathHealth.markRelayAuthRejected(hostId);
      delay = directorSlowDelay;
      appLog.warn('OrcaConn', `sustained director 401 slow reprobe host=${hostId} delay=${delay}ms`);
    } else if (goingAway && !this.goingAwayRedialSpent.has(hostId)) {
      this.goingAwayRedialSpent.add(hostId);
      const jitterByte = randomBytes(1)[0];
      const quickDelay = GOING_AWAY_REDIAL_MIN_MS + Math.round((jitterByte / 255) * GOING_AWAY_REDIAL_SPAN_MS);
      delay = Math.max(retryAfterFloor, quickDelay);
      appLog.info('OrcaConn', `relay 1001 going-away quick redial host=${hostId} delay=${delay}ms`);
    } else {
      delay = this.retryDelays.failureDelayMs(hostOffline, attempt, false, retryAfterFloor);
    }
    const timer = setTimeout(() => {
      this.reconnectTimers.delete(hostId);
      const latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === hostId);
      if (!latestHost || !this.deps.isAlive(hostId) || this.deps.pathHealth.isAuthBlocked(hostId)) {
        return;
      }
      void this.openHost(latestHost, false, true).catch(() => {});
    }, delay);
    this.reconnectTimers.set(hostId, timer);
  }

  clearReconnectTimer(hostId: string): void {
    const timer = this.reconnectTimers.get(hostId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.reconnectTimers.delete(hostId);
    }
  }

  clearForegroundHedgeTimer(hostId: string): void {
    const timer = this.foregroundHedgeTimers.get(hostId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.foregroundHedgeTimers.delete(hostId);
    }
  }

  private clearPostConnectRefreshTimer(hostId: string): void {
    const timer = this.postConnectRefreshTimers.get(hostId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.postConnectRefreshTimers.delete(hostId);
    }
  }

  private schedulePostConnectRefreshRetry(hostId: string): void {
    this.clearPostConnectRefreshTimer(hostId);
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    const timer = setTimeout(() => {
      this.postConnectRefreshTimers.delete(hostId);
      if (!this.deps.isAlive(hostId)) {
        return;
      }
      const logical = this.deps.clients.get(hostId);
      if (!logical || !logical.isAuthenticated()) {
        return;
      }
      void this.deps.refreshHost(hostId).catch((retryErr: Error) => {
        appLog.warn('OrcaConn', `post-connect refresh retry failed host=${hostId} err=${retryErr.message}`);
      });
    }, POST_CONNECT_REFRESH_RETRY_MS);
    this.postConnectRefreshTimers.set(hostId, timer);
  }

  clearBackgroundTimers(): void {
    this.reconnectTimers.forEach((timer: number) => clearTimeout(timer));
    this.reconnectTimers.clear();
    this.foregroundHedgeTimers.forEach((timer: number) => clearTimeout(timer));
    this.foregroundHedgeTimers.clear();
    this.postConnectRefreshTimers.forEach((timer: number) => clearTimeout(timer));
    this.postConnectRefreshTimers.clear();
  }

  clearHost(hostId: string): void {
    this.cancelOpening(hostId);
    this.clearReconnectTimer(hostId);
    this.clearForegroundHedgeTimer(hostId);
    this.clearPostConnectRefreshTimer(hostId);
    this.lastConnectedAppResumeAt.delete(hostId);
    this.reconnectRetryAfterNotBeforeMs.delete(hostId);
    this.handoffConsumedByHost.delete(hostId);
    this.dialer.clearDirectorRefusal(hostId);
  }

  clearAll(): void {
    this.opening.forEach((slot: OpeningSlot) => slot.cancel.cancel());
    this.opening.clear();
    this.clearBackgroundTimers();
    this.lastConnectedAppResumeAt.clear();
    this.reconnectRetryAfterNotBeforeMs.clear();
    this.handoffConsumedByHost.clear();
  }

  private async connectHostWithSlot(
    host: PairedHost,
    generation: number,
    cancel: DialCancelToken,
    forceFresh: boolean,
    silent: boolean
  ): Promise<void> {
    this.deps.pathHealth.clearAuthBlocked(host.id);
    this.clearReconnectTimer(host.id);

    const existingLogical = this.deps.clients.get(host.id);
    const wasAuthenticatedBefore = existingLogical !== undefined && existingLogical.isAuthenticated();
    if (!forceFresh && wasAuthenticatedBefore) {
      return;
    }

    if (existingLogical) {
      existingLogical.setCutoverPending(true);
    }
    this.deps.onStateChange(host.id, 'connecting');
    appLog.info('OrcaConn', `connectHostWithSlot start host=${host.id} pref=${host.connectionPreference ?? 'auto'} forceFresh=${String(forceFresh)}`);

    let latestHost: PairedHost = host;
    try {
      latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === host.id) ?? host;
      const baseOffer = await this.deps.hosts.offerForHost(latestHost);
      const relayCred = await this.deps.hosts.relayCredentialForHost(latestHost);
      if (cancel.cancelled || this.deps.isShuttingDownOrRemoved(host.id)) {
        throw new DialCancelledError();
      }

      const result: MultipathDialResult = await this.dialer.dial({
        host: latestHost,
        baseOffer,
        relayToken: relayCred ? relayCred.token : null,
        relayVersion: relayCred ? relayCred.version : 1,
        network: networkMonitor.getSnapshot(),
        health: this.deps.pathHealth,
        cancel,
        onRelayEndpointUpdated: async (resolved: MobileRelayEndpoint): Promise<void> => {
          await this.deps.hosts.setRelayEndpoint(latestHost.id, resolved);
          this.deps.onHostsChanged();
        }
      });

      if (cancel.cancelled || this.opening.get(host.id)?.generation !== generation ||
        this.deps.isShuttingDownOrRemoved(host.id)) {
        result.client.onStateChange = () => {};
        result.client.close();
        return;
      }

      appLog.info('OrcaConn', `dial winner host=${latestHost.id} path=${result.path} rtt=${result.rttMs}ms`);
      const isHardReconnect = existingLogical !== undefined && (forceFresh || !wasAuthenticatedBefore);
      this.deps.attachPhysical(latestHost, result.client, result.path, false);
      if (result.path === 'relay' && relayCred && result.client instanceof RelayTransport) {
        void this.deps.relayLease.confirmRelayResumeInBackground(latestHost, result.client, relayCred.token);
        this.deps.relayLease.scheduleRelayLeaseRefresh(latestHost.id, result.client, relayCred.token);
      } else if (result.path !== 'relay' && latestHost.relay) {
        void this.deps.relayLease.maybeRotateRelayCredential(
          latestHost,
          result.client,
          this.deps.pathHealth.isRelayAuthRejected(latestHost.id)
        );
      }

      this.authRejectionCounts.set(latestHost.id, 0);
      this.reconnectAttempts.set(latestHost.id, 0);
      this.goingAwayRedialSpent.delete(latestHost.id);
      this.reconnectGoingAway.delete(latestHost.id);
      this.resetSpareDialFailures(latestHost.id);
      this.lastConnectedAppResumeAt.delete(latestHost.id);
      this.reconnectHostOffline.delete(latestHost.id);
      this.reconnectRetryAfterMs.delete(latestHost.id);
      this.reconnectRetryAfterNotBeforeMs.delete(latestHost.id);
      this.dialer.noteHostConnected(latestHost.id);
      this.deps.subscribeNotifications(latestHost);
      if (isHardReconnect) {
        this.deps.onReconnected(latestHost.id);
      }
      void this.deps.followDirectEndpoints(latestHost, result.client, result.path === 'relay');

      // Decouple catalog/workspace refresh from transport liveness: run best-effort without detaching physical socket.
      this.clearPostConnectRefreshTimer(latestHost.id);
      try {
        await this.deps.refreshHost(latestHost.id);
      } catch (refreshError) {
        appLog.warn('OrcaConn', `post-connect refresh failed host=${latestHost.id} err=${(refreshError as Error).message}`);
        this.schedulePostConnectRefreshRetry(latestHost.id);
      }
    } catch (error) {
      if (existingLogical) {
        existingLogical.setCutoverPending(false);
      }
      if (error instanceof DialCancelledError) {
        return;
      }
      if (error instanceof DialAuthFailedError) {
        const nextAuthCount = this.incrementAuthRejection(host.id);
        if (this.opening.get(host.id)?.generation === generation) {
          this.opening.delete(host.id);
        }
        if (nextAuthCount >= AUTH_REJECTION_BUDGET) {
          appLog.error('OrcaConn', `connectHostWithSlot auth-failed host=${host.id} count=${nextAuthCount} err=${error.message}`);
          this.deps.pathHealth.markAuthBlocked(host.id);
          this.deps.stopDirectReturnProbe(host.id);
          this.clearReconnectTimer(host.id);
          this.deps.onStateChange(host.id, 'auth-failed');
          this.deps.onError(host.id, error.message);
          throw error;
        }
        appLog.warn('OrcaConn', `connectHostWithSlot auth rejection ${nextAuthCount}/${AUTH_REJECTION_BUDGET} host=${host.id}`);
        this.deps.onStateChange(host.id, 'disconnected');
        this.scheduleReconnect(host.id);
        throw error;
      }
      if (error instanceof RelayAuthFailedError) {
        appLog.warn('OrcaConn', `connectHostWithSlot relay-auth-failed host=${host.id} err=${error.message}`);
        this.deps.pathHealth.markRelayAuthRejected(host.id);
        this.dialer.noteDirectorRefusal(host.id, null);
      } else if (error instanceof RelayDirectorHttpError && error.status === 401) {
        appLog.warn('OrcaConn', `connectHostWithSlot director-401 host=${host.id} err=${error.message}`);
      } else {
        appLog.error('OrcaConn', `connectHostWithSlot failed host=${host.id} err=${(error as Error).message}`);
        this.dialer.noteDirectorRefusal(host.id, null);
      }
      if (error instanceof RelayOuterError && error.isHostOffline()) {
        this.reconnectHostOffline.set(host.id, true);
      } else {
        this.reconnectHostOffline.delete(host.id);
      }
      if (error instanceof RelayOuterError && error.isGoingAway()) {
        this.reconnectGoingAway.set(host.id, true);
      } else {
        this.reconnectGoingAway.delete(host.id);
      }
      const retryAfterMs = error instanceof RelayDirectorBackoffError
        ? error.retryAfterMs
        : (error instanceof RelayDirectorHttpError && error.retryAfterMs !== null ? error.retryAfterMs : 0);
      if (retryAfterMs > 0) {
        this.reconnectRetryAfterMs.set(host.id, retryAfterMs);
        this.reconnectRetryAfterNotBeforeMs.set(host.id, Date.now() + retryAfterMs);
      } else {
        this.reconnectRetryAfterMs.delete(host.id);
        this.reconnectRetryAfterNotBeforeMs.delete(host.id);
      }
      if (this.opening.get(host.id)?.generation === generation) {
        this.opening.delete(host.id);
      }
      this.deps.onStateChange(host.id, 'disconnected');
      if (!silent) {
        this.deps.onError(host.id, (error as Error).message);
      }
      this.scheduleReconnect(host.id);
      const pref = latestHost.connectionPreference ?? 'auto';
      if (
        !latestHost.vpnEndpoint &&
        !isTailscaleEndpoint(latestHost.endpoint) &&
        pref !== 'direct' &&
        pref !== 'relay'
      ) {
        void this.deps.discoverTailscalePeer(latestHost).then((adopted: boolean) => {
          if (adopted && this.deps.isAlive(latestHost.id) && !this.deps.pathHealth.isAuthBlocked(latestHost.id)) {
            const refreshed = this.deps.listHosts().find((item: PairedHost) => item.id === latestHost.id) ?? latestHost;
            this.clearReconnectTimer(refreshed.id);
            this.resetReconnectAttempt(refreshed.id);
            void this.openHost(refreshed, false, true).catch(() => {});
          }
        }).catch(() => {});
      }
      throw error as Error;
    }
  }

  private async hedgeForegroundReplacement(
    host: PairedHost,
    inboundBefore: number,
    resumeGeneration: number
  ): Promise<void> {
    if (this.opening.has(host.id) || !this.deps.isAlive(host.id)) {
      return;
    }
    const generation = ++this.openingGenCounter;
    const cancel = new DialCancelToken();
    const shouldAbort = (): boolean => {
      if (cancel.cancelled || !this.deps.isAlive(host.id)) {
        return true;
      }
      if (this.opening.get(host.id)?.generation !== generation) {
        return true;
      }
      const current = this.deps.clients.get(host.id);
      if (current) {
        if (current.getGeneration() !== resumeGeneration) {
          return true;
        }
        if (this.deps.activePaths.get(host.id) === 'relay' && current.isAuthenticated() &&
          current.lastInboundAt !== inboundBefore) {
          return true;
        }
      }
      return false;
    };

    let hedgeFired = false;
    const run = async (): Promise<void> => {
      try {
        const latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === host.id) ?? host;
        const baseOffer = await this.deps.hosts.offerForHost(latestHost);
        const relayCred = await this.deps.hosts.relayCredentialForHost(latestHost);
        if (shouldAbort()) {
          return;
        }
        hedgeFired = true;
        appLog.info('OrcaConn', `relay foreground hedge fired host=${host.id}`);
        const result = await this.dialer.dial({
          host: latestHost,
          baseOffer,
          relayToken: relayCred ? relayCred.token : null,
          relayVersion: relayCred ? relayCred.version : 1,
          network: networkMonitor.getSnapshot(),
          health: this.deps.pathHealth,
          cancel,
          onRelayEndpointUpdated: async (resolved: MobileRelayEndpoint): Promise<void> => {
            await this.deps.hosts.setRelayEndpoint(latestHost.id, resolved);
            this.deps.onHostsChanged();
          }
        });
        if (shouldAbort()) {
          result.client.onStateChange = () => {};
          result.client.close();
          const reason = this.deps.activePaths.get(host.id) !== 'relay' ? 'direct-won' : 'relay-answered';
          appLog.info('OrcaConn', `relay foreground hedge aborted host=${host.id} reason=${reason}`);
          return;
        }
        this.resetSpareDialFailures(latestHost.id);
        this.deps.attachPhysical(latestHost, result.client, result.path, true);
        if (result.path === 'relay' && relayCred && result.client instanceof RelayTransport) {
          void this.deps.relayLease.confirmRelayResumeInBackground(latestHost, result.client, relayCred.token);
          this.deps.relayLease.scheduleRelayLeaseRefresh(latestHost.id, result.client, relayCred.token);
        } else if (result.path !== 'relay' && latestHost.relay) {
          void this.deps.relayLease.maybeRotateRelayCredential(
            latestHost,
            result.client,
            this.deps.pathHealth.isRelayAuthRejected(latestHost.id)
          );
        }
      } catch (err) {
        if (hedgeFired && !shouldAbort()) {
          this.noteSpareDialFailure(host.id, err as Object);
        }
        // Hedge failed; existing socket liveness watchdog will handle normal reconnect if dead.
      }
    };

    const promise = run();
    const slot: OpeningSlot = { generation, cancel, promise };
    this.opening.set(host.id, slot);
    try {
      await promise;
    } finally {
      if (this.opening.get(host.id)?.generation === generation) {
        this.opening.delete(host.id);
      }
    }
  }

  private async racePairDirectAndRelay(offer: PairingOffer, relay: PairingRelay): Promise<RaceWinner> {
    // 8528fb1e6: never race a Relay offer's loopback or link-local direct endpoint;
    // pair over Relay alone, trying loopback once as last resort (simulator on desktop) if Relay fails.
    if (isUnreachableFromPhone(offer.endpoint)) {
      const relayClient = new RelayTransport();
      try {
        await this.connectRelayInvite(relayClient, offer, relay);
        const status = readStatus(await relayClient.request('status.get'));
        return { client: relayClient, path: 'relay', status };
      } catch (relayErr) {
        relayClient.close();
        if (!isLoopbackEndpoint(offer.endpoint) ||
          (relayErr instanceof RelayOuterError && relayErr.isAuthFailure())) {
          throw relayErr as Error;
        }
        const loopbackClient = new DirectTransport();
        try {
          await loopbackClient.connect(offer, 8000);
          const status = readStatus(await loopbackClient.request('status.get'));
          return { client: loopbackClient, path: classifyDirectPath(offer.endpoint), status };
        } catch {
          loopbackClient.close();
          throw relayErr as Error;
        }
      }
    }

    return new Promise<RaceWinner>((resolve, reject) => {
      let settled = false;
      let failures = 0;
      let lastError: Error = new Error(t('application.hostConnection.connectFailed'));

      const directClient = new DirectTransport();
      const relayClient = new RelayTransport();

      const onWin = (winner: RaceWinner, loser: DirectTransport): void => {
        if (settled) {
          winner.client.close();
          return;
        }
        settled = true;
        loser.onStateChange = () => {};
        loser.close();
        resolve(winner);
      };

      const onFail = (error: Error): void => {
        failures++;
        lastError = error;
        if (!settled && failures >= 2) {
          settled = true;
          reject(lastError);
        }
      };

      const directPath = classifyDirectPath(offer.endpoint);
      const startDirectPair = async (): Promise<Record<string, Object>> => {
        let dialOffer: PairingOffer = offer;
        if (directPath === 'tailscale') {
          const resolved: TailscaleResolvedEndpoint | null =
            await getTailscaleBridge().resolveDialEndpoint(offer.endpoint);
          if (settled) {
            resolved?.release?.();
            throw new Error(t('application.hostConnection.pairedElsewhere'));
          }
          if (resolved && resolved.dialUrl) {
            directClient.setReleaseHook(resolved.release ?? null);
            dialOffer = {
              endpoint: resolved.dialUrl,
              deviceToken: offer.deviceToken,
              publicKeyB64: offer.publicKeyB64,
              hostName: offer.hostName,
              pathHint: directPath
            };
          }
        }
        const directTimeoutMs = directPath === 'tailscale'
          ? TAILSCALE_DIRECT_RETURN_PROBE_TIMEOUT_MS
          : 8000;
        await directClient.connect(dialOffer, directTimeoutMs);
        return readStatus(await directClient.request('status.get'));
      };

      startDirectPair()
        .then((status) => {
          onWin({ client: directClient, path: directPath, status }, relayClient);
        })
        .catch((err: Error) => {
          directClient.close();
          onFail(err);
        });

      this.connectRelayInvite(relayClient, offer, relay)
        .then(() => relayClient.request('status.get'))
        .then((resp) => {
          const status = readStatus(resp);
          onWin({ client: relayClient, path: 'relay', status }, directClient);
        })
        .catch((err: Error) => {
          relayClient.close();
          onFail(err);
        });
    });
  }

  private async connectRelayInvite(
    client: RelayTransport,
    offer: PairingOffer,
    relay: PairingRelay
  ): Promise<void> {
    try {
      await client.connectRelay({
        cellUrl: relay.cellUrl,
        directorUrl: relay.directorUrl,
        relayHostId: relay.relayHostId,
        credential: relay.inviteToken,
        expectedCredentialKind: 'invite',
        publicKeyB64: offer.publicKeyB64,
        deviceToken: offer.deviceToken,
        hostName: offer.hostName,
        timeoutMs: 12000
      });
    } catch (error) {
      if (error instanceof RelayOuterError && error.isDirectorRecoverable()) {
        const moved = await resolveInviteMovedFromDirector(
          relay.directorUrl,
          relay.relayHostId,
          relay.inviteToken,
          6000
        );
        await client.connectRelay({
          cellUrl: moved.cellUrl,
          directorUrl: relay.directorUrl,
          relayHostId: relay.relayHostId,
          credential: relay.inviteToken,
          expectedCredentialKind: 'invite',
          publicKeyB64: offer.publicKeyB64,
          deviceToken: offer.deviceToken,
          hostName: offer.hostName,
          timeoutMs: 12000
        });
        return;
      }
      throw error as Error;
    }
  }
}

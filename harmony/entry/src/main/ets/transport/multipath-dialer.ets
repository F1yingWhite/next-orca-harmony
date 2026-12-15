import { appLog } from '../platform/diagnostic-log-service';
import { PairedHost } from '../persistence/host-store';
import { PairingOffer } from '../security/pairing-codec';
import {
  isHostAttachTimeout,
  isTailscaleEndpoint,
  MOBILE_RELAY_CLOSE_CODE,
  RelayDirectorHttpError,
  RelayDirectorRefusalStreak,
  relayDirectorRetryAfterMs,
  RelayHostOfflineStreak,
  RelayResolveTimeoutBudget,
  RelayRetryDelays
} from '../mobile/orca-mobile';
import { DirectAuthRejectedError, DirectTransport, WebSocketCreateError } from './direct-transport';
import { RelayOuterError, RelayTransport, resolveRelayEndpoint } from './relay-transport';
import { t } from '../i18n/harmony-i18n';
import {
  classifyDirectPath,
  ConnectionPath,
  ConnectionPreference,
  isUnreachableFromPhone,
  MobileRelayEndpoint,
  NetworkSnapshot
} from './transport-types';
import { PathHealthStore } from './path-health';
import { getTailscaleBridge, TailscaleResolvedEndpoint } from './tailscale-bridge';

const LAN_DIAL_TIMEOUT_MS = 3500;
const TAILSCALE_DIAL_TIMEOUT_MS = 12000;
const RELAY_DIAL_TIMEOUT_MS = 10000;
const RELAY_ATTACH_FAST_RETRY_DELAY_MS = 200;
const STAGGER_STEP_MS = 350;
const DIRECT_TIEBREAK_GRACE_MS = 150;
const DEGRADED_RTT_THRESHOLD_MS = 1500;

interface StatusProbeParams {
  probe: boolean;
}

export class DialAuthFailedError extends Error {
  readonly isDialAuthFailed: boolean = true;

  constructor(message: string) {
    super(message);
  }
}

export class RelayAuthFailedError extends Error {
  readonly isRelayAuthFailed: boolean = true;

  constructor(message: string) {
    super(message);
  }
}

export class DialCancelledError extends Error {
  readonly isDialCancelled: boolean = true;

  constructor() {
    super(t('transport.connection.cancelled'));
  }
}

export class DialCancelToken {
  private _cancelled: boolean = false;
  private readonly callbacks: Set<() => void> = new Set();

  get cancelled(): boolean {
    return this._cancelled;
  }

  cancel(): void {
    if (this._cancelled) {
      return;
    }
    this._cancelled = true;
    this.callbacks.forEach((cb: () => void) => {
      try {
        cb();
      } catch {
        // Ignore cancel callback errors
      }
    });
    this.callbacks.clear();
  }

  onCancel(cb: () => void): () => void {
    if (this._cancelled) {
      try {
        cb();
      } catch {
        // Ignore
      }
      return () => {};
    }
    this.callbacks.add(cb);
    return () => {
      this.callbacks.delete(cb);
    };
  }
}

export interface DialCandidate {
  kind: 'direct' | 'relay';
  endpoint: string;
  path: ConnectionPath;
}

export interface MultipathDialResult {
  client: DirectTransport;
  path: ConnectionPath;
  rttMs: number;
}

export interface MultipathDialOptions {
  host: PairedHost;
  baseOffer: PairingOffer;
  relayToken: string | null;
  relayVersion?: number;
  network: NetworkSnapshot;
  health: PathHealthStore;
  cancel: DialCancelToken;
  onRelayEndpointUpdated?: (resolved: MobileRelayEndpoint) => Promise<void>;
}

export class MultipathDialer {
  private readonly hostOfflineStreaks: Map<string, RelayHostOfflineStreak> = new Map();
  private readonly lastConnectedAtByHost: Map<string, number> = new Map();
  private readonly resolveTimeoutBudgetByHost: Map<string, RelayResolveTimeoutBudget> = new Map();
  private readonly directorRefusalStreaks: Map<string, RelayDirectorRefusalStreak> = new Map();

  noteHostConnected(hostId: string, now: number = Date.now()): void {
    this.lastConnectedAtByHost.set(hostId, now);
    this.hostOfflineStreaks.get(hostId)?.shouldResolve(null);
    this.directorRefusalStreaks.get(hostId)?.clear();
  }

  noteDirectorRefusal(hostId: string, error: Error | null): void {
    this.directorRefusalStreakForHost(hostId).note(error);
  }

  clearDirectorRefusal(hostId: string): void {
    this.directorRefusalStreaks.get(hostId)?.clear();
  }

  slowDirectorRefusalDelayMs(
    hostId: string,
    delays: RelayRetryDelays,
    failureCount: number,
    floorMs: number
  ): number | null {
    const streak = this.directorRefusalStreaks.get(hostId);
    return streak ? streak.slowDelayMs(delays, failureCount, floorMs) : null;
  }

  private directorRefusalStreakForHost(hostId: string): RelayDirectorRefusalStreak {
    let streak = this.directorRefusalStreaks.get(hostId);
    if (!streak) {
      streak = new RelayDirectorRefusalStreak(() => Date.now());
      this.directorRefusalStreaks.set(hostId, streak);
    }
    return streak;
  }

  private streakForHost(hostId: string): RelayHostOfflineStreak {
    let streak = this.hostOfflineStreaks.get(hostId);
    if (!streak) {
      streak = new RelayHostOfflineStreak(() => this.lastConnectedAtByHost.get(hostId) ?? null);
      this.hostOfflineStreaks.set(hostId, streak);
    }
    return streak;
  }

  private budgetForHost(hostId: string): RelayResolveTimeoutBudget {
    let budget = this.resolveTimeoutBudgetByHost.get(hostId);
    if (!budget) {
      budget = new RelayResolveTimeoutBudget();
      this.resolveTimeoutBudgetByHost.set(hostId, budget);
    }
    return budget;
  }

  buildOrderedCandidates(
    host: PairedHost,
    hasRelayCred: boolean,
    network: NetworkSnapshot,
    health: PathHealthStore
  ): DialCandidate[] {
    const pref: ConnectionPreference = host.connectionPreference ?? 'auto';
    const primaryPath = classifyDirectPath(host.endpoint);
    const canRelay = !!host.relay && hasRelayCred;

    if (pref === 'direct') {
      return [{ kind: 'direct', endpoint: host.endpoint, path: primaryPath }];
    }
    if (pref === 'tailscale') {
      const list: DialCandidate[] = [];
      if (host.vpnEndpoint) {
        list.push({ kind: 'direct', endpoint: host.vpnEndpoint, path: classifyDirectPath(host.vpnEndpoint) });
      }
      if (isTailscaleEndpoint(host.endpoint) && host.endpoint !== host.vpnEndpoint) {
        list.push({ kind: 'direct', endpoint: host.endpoint, path: 'tailscale' });
      }
      return list;
    }
    if (pref === 'relay') {
      return canRelay ? [{ kind: 'relay', endpoint: host.relay!.cellUrl, path: 'relay' }] : [];
    }

    // 'auto' mode: collect LAN, Tailscale, Relay candidates
    let lanCandidate: DialCandidate | null = null;
    let tailscaleCandidate: DialCandidate | null = null;
    const relayCandidate: DialCandidate | null = canRelay
      ? { kind: 'relay', endpoint: host.relay!.cellUrl, path: 'relay' }
      : null;

    if (primaryPath === 'lan') {
      if (!canRelay || !isUnreachableFromPhone(host.endpoint)) {
        lanCandidate = { kind: 'direct', endpoint: host.endpoint, path: 'lan' };
      }
    } else {
      tailscaleCandidate = { kind: 'direct', endpoint: host.endpoint, path: 'tailscale' };
    }
    if (host.vpnEndpoint && host.vpnEndpoint !== host.endpoint) {
      const vpnPath = classifyDirectPath(host.vpnEndpoint);
      if (vpnPath === 'tailscale' && !tailscaleCandidate) {
        tailscaleCandidate = { kind: 'direct', endpoint: host.vpnEndpoint, path: 'tailscale' };
      } else if (vpnPath === 'lan' && !lanCandidate) {
        lanCandidate = { kind: 'direct', endpoint: host.vpnEndpoint, path: 'lan' };
      }
    }

    const now = Date.now();
    const lastGood = health.getLastGoodPath(host.id, network.fingerprint);
    const lanCircuit = health.getCircuitState(host.id, 'lan', now);
    const preferOffLan = network.bearer === 'cellular' ||
      lanCircuit === 'open' ||
      lastGood === 'tailscale' ||
      lastGood === 'relay';

    const ordered: DialCandidate[] = [];
    if (preferOffLan) {
      const tsBridge = getTailscaleBridge();
      const tsReadyOrStarting = tsBridge.isReady() || tsBridge.getStatus() === 'starting' || tsBridge.isEnabled();
      if (tailscaleCandidate && (tsReadyOrStarting || lastGood === 'tailscale' || !relayCandidate)) {
        ordered.push(tailscaleCandidate);
        if (relayCandidate) {
          ordered.push(relayCandidate);
        }
      } else {
        if (relayCandidate) {
          ordered.push(relayCandidate);
        }
        if (tailscaleCandidate) {
          ordered.push(tailscaleCandidate);
        }
      }
      if (lanCandidate) {
        ordered.push(lanCandidate);
      }
    } else {
      if (lanCandidate) {
        ordered.push(lanCandidate);
      }
      if (tailscaleCandidate) {
        ordered.push(tailscaleCandidate);
      }
      if (relayCandidate) {
        ordered.push(relayCandidate);
      }
    }

    // Filter out circuit-open candidates unless ALL candidates are circuit-open.
    const eligible: DialCandidate[] = [];
    for (let i = 0; i < ordered.length; i++) {
      if (health.canDial(host.id, ordered[i].path, now)) {
        eligible.push(ordered[i]);
      }
    }
    return eligible.length > 0 ? eligible : ordered;
  }

  async dial(options: MultipathDialOptions): Promise<MultipathDialResult> {
    const candidates = this.buildOrderedCandidates(
      options.host,
      options.relayToken !== null,
      options.network,
      options.health
    );
    if (candidates.length === 0) {
      const pref = options.host.connectionPreference ?? 'auto';
      if (pref === 'tailscale') {
        throw new Error(t('transport.dialer.missingTailscale'));
      }
      if (pref === 'relay') {
        throw new Error(t('transport.dialer.missingRelay'));
      }
      throw new Error(t('transport.dialer.noAvailablePath'));
    }
    if (options.cancel.cancelled) {
      throw new DialCancelledError();
    }
    const pathNames = candidates.map((c: DialCandidate) => c.path).join(',');
    appLog.info('OrcaConn', `multipath dial start host=${options.host.id} bearer=${options.network.bearer} candidates=[${pathNames}]`);

    return new Promise<MultipathDialResult>((resolve, reject) => {
      let settled = false;
      let nextIndex = 0;
      let completedCount = 0;
      let lastError: Object = new Error(t('transport.dialer.cannotConnectDesktop'));
      let pendingRelayWin: MultipathDialResult | null = null;
      let relayGraceTimer: number = -1;
      const staggerTimers: number[] = [];
      const activeClients: Set<DirectTransport> = new Set();
      const activeDirectPaths: Set<number> = new Set();
      const attemptCancelTokens: DialCancelToken[] = [];

      const cleanupTimers = (): void => {
        if (relayGraceTimer >= 0) {
          clearTimeout(relayGraceTimer);
          relayGraceTimer = -1;
        }
        for (let i = 0; i < staggerTimers.length; i++) {
          clearTimeout(staggerTimers[i]);
        }
        staggerTimers.length = 0;
      };

      const cancelAllAttempts = (exceptClient?: DirectTransport): void => {
        for (let i = 0; i < attemptCancelTokens.length; i++) {
          attemptCancelTokens[i].cancel();
        }
        activeClients.forEach((client: DirectTransport) => {
          if (client !== exceptClient) {
            client.onStateChange = () => {};
            client.close();
          }
        });
        activeClients.clear();
      };

      const finishWin = (winner: MultipathDialResult): void => {
        if (settled) {
          winner.client.onStateChange = () => {};
          winner.client.close();
          return;
        }
        settled = true;
        cleanupTimers();
        if (pendingRelayWin && pendingRelayWin.client !== winner.client) {
          pendingRelayWin.client.onStateChange = () => {};
          pendingRelayWin.client.close();
        }
        pendingRelayWin = null;
        cancelAllAttempts(winner.client);
        options.health.recordSuccess(
          options.host.id,
          winner.path,
          winner.rttMs,
          options.network.fingerprint
        );
        resolve(winner);
      };

      const finishFail = (error: Object): void => {
        if (settled) {
          return;
        }
        settled = true;
        cleanupTimers();
        if (pendingRelayWin) {
          pendingRelayWin.client.onStateChange = () => {};
          pendingRelayWin.client.close();
          pendingRelayWin = null;
        }
        cancelAllAttempts();
        reject(error);
      };

      const unsubCancel = options.cancel.onCancel(() => {
        finishFail(new DialCancelledError());
      });

      const launchNext = (): void => {
        if (settled || nextIndex >= candidates.length) {
          return;
        }
        const idx = nextIndex++;
        const candidate = candidates[idx];
        const attemptCancel = new DialCancelToken();
        attemptCancelTokens.push(attemptCancel);
        if (candidate.path !== 'relay') {
          activeDirectPaths.add(idx);
        }

        // Schedule next candidate with Happy Eyeballs stagger.
        if (nextIndex < candidates.length) {
          const snap = options.health.getSnapshot(options.host.id, candidate.path);
          const degraded = snap.circuit === 'half-open' ||
            (snap.ewmaRttMs !== null && snap.ewmaRttMs >= DEGRADED_RTT_THRESHOLD_MS);
          const delayMs = degraded ? 0 : STAGGER_STEP_MS;
          const timer = setTimeout(() => {
            launchNext();
          }, delayMs);
          staggerTimers.push(timer);
        }

        options.health.markDialStarted(options.host.id, candidate.path);
        this.dialSingleCandidate(candidate, options, attemptCancel, activeClients)
          .then((result: MultipathDialResult) => {
            activeDirectPaths.delete(idx);
            if (settled) {
              result.client.onStateChange = () => {};
              result.client.close();
              return;
            }
            // Direct-preference tie-break: if relay finishes while a direct candidate is still dialing, hold 150ms.
            if (result.path === 'relay' && activeDirectPaths.size > 0) {
              pendingRelayWin = result;
              relayGraceTimer = setTimeout(() => {
                relayGraceTimer = -1;
                if (!settled && pendingRelayWin) {
                  unsubCancel();
                  finishWin(pendingRelayWin);
                }
              }, DIRECT_TIEBREAK_GRACE_MS);
              return;
            }
            unsubCancel();
            finishWin(result);
          })
          .catch((error: Error) => {
            activeDirectPaths.delete(idx);
            completedCount++;
            if (settled) {
              options.health.markDialCancelled(options.host.id, candidate.path);
              return;
            }
            if (error instanceof DialAuthFailedError) {
              options.health.markAuthBlocked(options.host.id);
              unsubCancel();
              finishFail(error);
              return;
            }
            if (error instanceof RelayAuthFailedError) {
              options.health.markRelayAuthRejected(options.host.id);
              options.health.recordFailure(options.host.id, candidate.path, true);
              lastError = error;
            } else if (error instanceof RelayDirectorHttpError && error.status === 401) {
              // Transient director 401s keep normal backoff until RelayDirectorRefusalStreak matures (90s).
              options.health.recordFailure(options.host.id, candidate.path, false);
              lastError = error;
            } else if (!(error instanceof DialCancelledError)) {
              const hardUnreachable = isHardUnreachableError(error);
              options.health.recordFailure(options.host.id, candidate.path, hardUnreachable);
              lastError = error;
            } else {
              options.health.markDialCancelled(options.host.id, candidate.path);
            }

            // If relay already won and was waiting for this direct attempt, promote relay now.
            if (pendingRelayWin && activeDirectPaths.size === 0) {
              unsubCancel();
              finishWin(pendingRelayWin);
              return;
            }

            // Kick off next pending candidate immediately on fast failure.
            if (nextIndex < candidates.length) {
              launchNext();
              return;
            }

            if (completedCount >= candidates.length) {
              if (pendingRelayWin) {
                unsubCancel();
                finishWin(pendingRelayWin);
              } else {
                unsubCancel();
                finishFail(lastError);
              }
            }
          });
      };

      launchNext();
    });
  }

  async dialRelayOnly(
    host: PairedHost,
    baseOffer: PairingOffer,
    relayToken: string,
    cancel: DialCancelToken,
    onRelayEndpointUpdated?: (resolved: MobileRelayEndpoint) => Promise<void>,
    relayVersion: number = 1
  ): Promise<RelayTransport> {
    if (!host.relay || !relayToken) {
      throw new Error(t('transport.dialer.missingRelayCredential'));
    }
    if (cancel.cancelled) {
      throw new DialCancelledError();
    }
    const relayClient = new RelayTransport();
    const unsub = cancel.onCancel(() => {
      relayClient.onStateChange = () => {};
      relayClient.close();
    });
    try {
      await this.dialRelayWithRecovery(
        host.id,
        host.relay,
        relayToken,
        relayVersion,
        baseOffer,
        relayClient,
        cancel,
        onRelayEndpointUpdated
      );
      if (cancel.cancelled) {
        relayClient.close();
        throw new DialCancelledError();
      }
      const probeParams: StatusProbeParams = { probe: true };
      await relayClient.request('status.get', probeParams);
      if (cancel.cancelled) {
        relayClient.close();
        throw new DialCancelledError();
      }
      unsub();
      return relayClient;
    } catch (error) {
      unsub();
      relayClient.onStateChange = () => {};
      relayClient.close();
      if (error instanceof RelayOuterError && error.code === MOBILE_RELAY_CLOSE_CODE.BAD_OUTER_CREDENTIAL) {
        throw new RelayAuthFailedError(error.message);
      }
      if (error instanceof RelayOuterError && error.isAuthFailure()) {
        throw new DialAuthFailedError(error.message);
      }
      if (isRelayAuthErrorMessage((error as Error).message)) {
        throw new RelayAuthFailedError((error as Error).message);
      }
      if (error instanceof DirectAuthRejectedError || isDirectAuthErrorMessage((error as Error).message)) {
        throw new DialAuthFailedError((error as Error).message);
      }
      throw error as Error;
    }
  }

  private async dialSingleCandidate(
    candidate: DialCandidate,
    options: MultipathDialOptions,
    cancel: DialCancelToken,
    activeClients: Set<DirectTransport>
  ): Promise<MultipathDialResult> {
    const startedAt = Date.now();
    appLog.info('OrcaConn', `dial candidate start host=${options.host.id} path=${candidate.path}`);
    if (candidate.kind === 'direct') {
      let dialEndpoint = candidate.endpoint;
      let releaseHook: (() => void) | null = null;
      if (candidate.path === 'tailscale') {
        const resolved: TailscaleResolvedEndpoint | null =
          await getTailscaleBridge().resolveDialEndpoint(candidate.endpoint);
        if (cancel.cancelled) {
          resolved?.release?.();
          throw new DialCancelledError();
        }
        if (resolved && resolved.dialUrl) {
          dialEndpoint = resolved.dialUrl;
          releaseHook = resolved.release ?? null;
        }
      }

      const client = new DirectTransport();
      client.setReleaseHook(releaseHook);
      activeClients.add(client);
      const unsub = cancel.onCancel(() => {
        client.onStateChange = () => {};
        client.close();
      });
      const offer: PairingOffer = {
        endpoint: dialEndpoint,
        deviceToken: options.baseOffer.deviceToken,
        publicKeyB64: options.baseOffer.publicKeyB64,
        hostName: options.baseOffer.hostName,
        pathHint: candidate.path
      };
      const timeoutMs = candidate.path === 'tailscale' ? TAILSCALE_DIAL_TIMEOUT_MS : LAN_DIAL_TIMEOUT_MS;
      try {
        await client.connect(offer, timeoutMs);
        if (cancel.cancelled) {
          client.close();
          throw new DialCancelledError();
        }
        const probeParams: StatusProbeParams = { probe: true };
        await client.request('status.get', probeParams);
        if (cancel.cancelled) {
          client.close();
          throw new DialCancelledError();
        }
        unsub();
        return {
          client,
          path: candidate.path,
          rttMs: Math.max(1, Date.now() - startedAt)
        };
      } catch (error) {
        unsub();
        activeClients.delete(client);
        client.onStateChange = () => {};
        client.close();
        appLog.warn('OrcaConn', `dial ${candidate.path} failed host=${options.host.id}: ${(error as Error).message}`);
        if (error instanceof DirectAuthRejectedError || isDirectAuthErrorMessage((error as Error).message)) {
          throw new DialAuthFailedError((error as Error).message);
        }
        throw error as Error;
      }
    }

    // Relay candidate
    if (!options.host.relay || !options.relayToken) {
      throw new Error(t('transport.dialer.missingRelayCredential'));
    }
    const relayClient = new RelayTransport();
    activeClients.add(relayClient);
    const unsub = cancel.onCancel(() => {
      relayClient.onStateChange = () => {};
      relayClient.close();
    });
    try {
      await this.dialRelayWithRecovery(
        options.host.id,
        options.host.relay,
        options.relayToken,
        options.relayVersion ?? 1,
        options.baseOffer,
        relayClient,
        cancel,
        options.onRelayEndpointUpdated
      );
      if (cancel.cancelled) {
        relayClient.close();
        throw new DialCancelledError();
      }
      const probeParams: StatusProbeParams = { probe: true };
      await relayClient.request('status.get', probeParams);
      if (cancel.cancelled) {
        relayClient.close();
        throw new DialCancelledError();
      }
      unsub();
      return {
        client: relayClient,
        path: 'relay',
        rttMs: Math.max(1, Date.now() - startedAt)
      };
    } catch (error) {
      unsub();
      activeClients.delete(relayClient);
      relayClient.onStateChange = () => {};
      relayClient.close();
      appLog.warn('OrcaConn', `dial relay failed host=${options.host.id}: ${(error as Error).message}`);
      if (error instanceof RelayOuterError && error.code === MOBILE_RELAY_CLOSE_CODE.BAD_OUTER_CREDENTIAL) {
        throw new RelayAuthFailedError(error.message);
      }
      if (error instanceof RelayOuterError && error.isAuthFailure()) {
        throw new DialAuthFailedError(error.message);
      }
      if (isRelayAuthErrorMessage((error as Error).message)) {
        throw new RelayAuthFailedError((error as Error).message);
      }
      if (error instanceof DirectAuthRejectedError || isDirectAuthErrorMessage((error as Error).message)) {
        throw new DialAuthFailedError((error as Error).message);
      }
      throw error as Error;
    }
  }

  private async dialRelayWithRecovery(
    hostId: string,
    relay: MobileRelayEndpoint,
    resumeToken: string,
    resumeVersion: number,
    baseOffer: PairingOffer,
    client: RelayTransport,
    cancel: DialCancelToken,
    onRelayEndpointUpdated?: (resolved: MobileRelayEndpoint) => Promise<void>
  ): Promise<void> {
    const streak = this.streakForHost(hostId);
    const budget = this.budgetForHost(hostId);
    try {
      await client.connectRelay({
        cellUrl: relay.cellUrl,
        directorUrl: relay.directorUrl,
        relayHostId: relay.relayHostId,
        credential: resumeToken,
        credentialVersion: resumeVersion,
        expectedCredentialKind: 'resume',
        publicKeyB64: baseOffer.publicKeyB64,
        deviceToken: baseOffer.deviceToken,
        hostName: baseOffer.hostName,
        timeoutMs: RELAY_DIAL_TIMEOUT_MS
      });
      streak.shouldResolve(null);
      this.clearDirectorRefusal(hostId);
    } catch (error) {
      if (cancel.cancelled) {
        throw new DialCancelledError();
      }
      const err = error as Error;
      if (isHostAttachTimeout(err)) {
        // Fast retry same cell once on attach-timeout
        await sleepMs(RELAY_ATTACH_FAST_RETRY_DELAY_MS);
        if (cancel.cancelled) {
          throw new DialCancelledError();
        }
        await client.connectRelay({
          cellUrl: relay.cellUrl,
          directorUrl: relay.directorUrl,
          relayHostId: relay.relayHostId,
          credential: resumeToken,
          credentialVersion: resumeVersion,
          expectedCredentialKind: 'resume',
          publicKeyB64: baseOffer.publicKeyB64,
          deviceToken: baseOffer.deviceToken,
          hostName: baseOffer.hostName,
          timeoutMs: RELAY_DIAL_TIMEOUT_MS
        });
        streak.shouldResolve(null);
        this.clearDirectorRefusal(hostId);
        return;
      }
      const persistentOffline = streak.shouldResolve(err);
      const directorRecoverable = (error instanceof RelayOuterError && error.isDirectorRecoverable()) || persistentOffline;
      if (directorRecoverable) {
        let resolved: MobileRelayEndpoint;
        try {
          resolved = await resolveRelayEndpoint(relay, resumeToken, budget.timeoutMs);
          budget.succeeded();
          this.clearDirectorRefusal(hostId);
        } catch (resolveError) {
          budget.failed(resolveError as Object);
          if (resolveError instanceof RelayDirectorHttpError && resolveError.status === 401) {
            const directorErr = resolveError as Error;
            this.noteDirectorRefusal(hostId, directorErr);
            throw directorErr;
          }
          this.noteDirectorRefusal(hostId, null);
          const retryAfter = relayDirectorRetryAfterMs(resolveError as Error);
          if (retryAfter > 0) {
            throw new RelayDirectorBackoffError((resolveError as Error).message, retryAfter);
          }
          throw resolveError as Error;
        }
        if (cancel.cancelled) {
          throw new DialCancelledError();
        }
        const unchanged = resolved.cellUrl === relay.cellUrl && resolved.assignmentEpoch === relay.assignmentEpoch;
        if (unchanged && persistentOffline) {
          throw err;
        }
        if (!unchanged && onRelayEndpointUpdated) {
          await onRelayEndpointUpdated(resolved);
        }
        await client.connectRelay({
          cellUrl: resolved.cellUrl,
          directorUrl: resolved.directorUrl,
          relayHostId: resolved.relayHostId,
          credential: resumeToken,
          credentialVersion: resumeVersion,
          expectedCredentialKind: 'resume',
          publicKeyB64: baseOffer.publicKeyB64,
          deviceToken: baseOffer.deviceToken,
          hostName: baseOffer.hostName,
          timeoutMs: RELAY_DIAL_TIMEOUT_MS
        });
        streak.shouldResolve(null);
        this.clearDirectorRefusal(hostId);
        return;
      }
      throw err;
    }
  }
}

export class RelayDirectorBackoffError extends Error {
  readonly retryAfterMs: number;

  constructor(message: string, retryAfterMs: number) {
    super(message);
    this.retryAfterMs = retryAfterMs;
  }
}

function sleepMs(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(() => resolve(), ms);
  });
}

function isDirectAuthErrorMessage(message: string): boolean {
  return message.includes('4001') ||
    message.includes(t('transport.connection.pairingRevoked')) ||
    message.includes('device authorization was revoked');
}

function isRelayAuthErrorMessage(message: string): boolean {
  return message.includes('4401');
}

function isHardUnreachableError(error: Error): boolean {
  if (error instanceof WebSocketCreateError) {
    return true;
  }
  const msg = error.message || '';
  return msg.includes('ECONNREFUSED') || msg.includes('ENETUNREACH') ||
    msg.includes('EHOSTUNREACH') || msg.includes('ECONNRESET') ||
    msg.includes('connect-rejected') || msg.includes('2300007') ||
    msg.includes('(200)') ||
    msg.includes(t('transport.connection.wsConnectFailed', { 'code': 200 })) ||
    msg.includes(t('transport.connection.wsCreateFailed')) ||
    msg.includes('Unable to create WebSocket connection');
}

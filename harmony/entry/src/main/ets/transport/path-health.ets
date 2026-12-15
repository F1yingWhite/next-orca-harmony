import { MobileEndpointHysteresis } from '../mobile/orca-mobile';
import { CircuitState, ConnectionPath, NetworkSnapshot, PathHealthSnapshot } from './transport-types';

const BACKOFF_SCHEDULE_MS: number[] = [5000, 15000, 45000, 120000];
const EWMA_ALPHA = 0.25;
const PROMOTED_QUICK_DROP_WINDOW_MS = 30000;

interface PathRecord {
  circuit: CircuitState;
  consecutiveFailures: number;
  backoffIndex: number;
  openUntil: number;
  probeInFlight: boolean;
  ewmaRttMs: number | null;
  lastSuccessAt: number;
}

export class PathHealthStore {
  private readonly records: Map<string, PathRecord> = new Map();
  private readonly lastGoodByNet: Map<string, ConnectionPath> = new Map();
  private readonly authBlockedHosts: Set<string> = new Set();
  private readonly relayAuthRejectedHosts: Set<string> = new Set();
  private readonly hysteresisByHost: Map<string, MobileEndpointHysteresis> = new Map();
  private readonly promotedAtByHost: Map<string, number> = new Map();

  private key(hostId: string, path: ConnectionPath): string {
    return `${hostId}::${path}`;
  }

  private netKey(hostId: string, fingerprint: string): string {
    return `${hostId}::net::${fingerprint}`;
  }

  private getOrCreate(hostId: string, path: ConnectionPath): PathRecord {
    const k = this.key(hostId, path);
    let rec = this.records.get(k);
    if (!rec) {
      rec = {
        circuit: 'closed',
        consecutiveFailures: 0,
        backoffIndex: 0,
        openUntil: 0,
        probeInFlight: false,
        ewmaRttMs: null,
        lastSuccessAt: 0
      };
      this.records.set(k, rec);
    }
    return rec;
  }

  getOrCreateHysteresis(hostId: string, _now: number = Date.now()): MobileEndpointHysteresis {
    let hysteresis = this.hysteresisByHost.get(hostId);
    if (!hysteresis) {
      hysteresis = new MobileEndpointHysteresis();
      this.hysteresisByHost.set(hostId, hysteresis);
    }
    return hysteresis;
  }

  markAuthBlocked(hostId: string): void {
    this.authBlockedHosts.add(hostId);
  }

  clearAuthBlocked(hostId: string): void {
    this.authBlockedHosts.delete(hostId);
  }

  isAuthBlocked(hostId: string): boolean {
    return this.authBlockedHosts.has(hostId);
  }

  markRelayAuthRejected(hostId: string): void {
    this.relayAuthRejectedHosts.add(hostId);
  }

  clearRelayAuthRejected(hostId: string): void {
    this.relayAuthRejectedHosts.delete(hostId);
  }

  isRelayAuthRejected(hostId: string): boolean {
    return this.relayAuthRejectedHosts.has(hostId);
  }

  getCircuitState(hostId: string, path: ConnectionPath, now: number = Date.now()): CircuitState {
    const rec = this.getOrCreate(hostId, path);
    if (rec.circuit === 'open' && now >= rec.openUntil) {
      rec.circuit = 'half-open';
      rec.probeInFlight = false;
    }
    return rec.circuit;
  }

  canDial(hostId: string, path: ConnectionPath, now: number = Date.now()): boolean {
    if (path === 'relay' && this.relayAuthRejectedHosts.has(hostId)) {
      return false;
    }
    const rec = this.getOrCreate(hostId, path);
    const state = this.getCircuitState(hostId, path, now);
    if (state === 'open') {
      return false;
    }
    if (state === 'half-open' && rec.probeInFlight) {
      return false;
    }
    return true;
  }

  markDialStarted(hostId: string, path: ConnectionPath, now: number = Date.now()): void {
    const rec = this.getOrCreate(hostId, path);
    const state = this.getCircuitState(hostId, path, now);
    if (state === 'half-open') {
      rec.probeInFlight = true;
    }
  }

  markDialCancelled(hostId: string, path: ConnectionPath): void {
    const rec = this.records.get(this.key(hostId, path));
    if (rec) {
      rec.probeInFlight = false;
    }
  }

  recordSuccess(
    hostId: string,
    path: ConnectionPath,
    rttMs: number | null = null,
    netFingerprint: string | null = null,
    now: number = Date.now()
  ): void {
    const rec = this.getOrCreate(hostId, path);
    rec.circuit = 'closed';
    rec.consecutiveFailures = 0;
    rec.backoffIndex = 0;
    rec.openUntil = 0;
    rec.probeInFlight = false;
    rec.lastSuccessAt = now;
    if (path === 'relay') {
      this.relayAuthRejectedHosts.delete(hostId);
    }
    if (rttMs !== null && rttMs >= 0) {
      rec.ewmaRttMs = rec.ewmaRttMs === null
        ? Math.round(rttMs)
        : Math.round(EWMA_ALPHA * rttMs + (1 - EWMA_ALPHA) * rec.ewmaRttMs);
    }
    if (netFingerprint) {
      this.lastGoodByNet.set(this.netKey(hostId, netFingerprint), path);
    }
  }

  recordRttSample(hostId: string, path: ConnectionPath, rttMs: number): void {
    if (rttMs < 0) {
      return;
    }
    const rec = this.getOrCreate(hostId, path);
    rec.ewmaRttMs = rec.ewmaRttMs === null
      ? Math.round(rttMs)
      : Math.round(EWMA_ALPHA * rttMs + (1 - EWMA_ALPHA) * rec.ewmaRttMs);
  }

  recordFailure(
    hostId: string,
    path: ConnectionPath,
    hardUnreachable: boolean = false,
    now: number = Date.now()
  ): void {
    const rec = this.getOrCreate(hostId, path);
    rec.probeInFlight = false;
    rec.consecutiveFailures++;

    const shouldOpen = rec.circuit === 'half-open' || hardUnreachable || rec.consecutiveFailures >= 2;
    if (shouldOpen) {
      const idx = Math.min(rec.backoffIndex, BACKOFF_SCHEDULE_MS.length - 1);
      const backoffMs = BACKOFF_SCHEDULE_MS[idx];
      rec.circuit = 'open';
      rec.openUntil = now + backoffMs;
      rec.backoffIndex = Math.min(rec.backoffIndex + 1, BACKOFF_SCHEDULE_MS.length - 1);
    }
  }

  onNetworkChanged(_snapshot: NetworkSnapshot): void {
    this.records.forEach((rec: PathRecord) => {
      if (rec.circuit === 'open') {
        rec.circuit = 'half-open';
        rec.openUntil = 0;
        rec.probeInFlight = false;
      }
    });
  }

  resetHost(hostId: string): void {
    const paths: ConnectionPath[] = ['lan', 'tailscale', 'relay'];
    for (let i = 0; i < paths.length; i++) {
      this.records.delete(this.key(hostId, paths[i]));
    }
    this.authBlockedHosts.delete(hostId);
    this.relayAuthRejectedHosts.delete(hostId);
    this.hysteresisByHost.delete(hostId);
    this.promotedAtByHost.delete(hostId);
  }

  getLastGoodPath(hostId: string, netFingerprint: string | null): ConnectionPath | null {
    if (!netFingerprint) {
      return null;
    }
    return this.lastGoodByNet.get(this.netKey(hostId, netFingerprint)) ?? null;
  }

  getSnapshot(hostId: string, path: ConnectionPath, now: number = Date.now()): PathHealthSnapshot {
    const rec = this.getOrCreate(hostId, path);
    const circuit = this.getCircuitState(hostId, path, now);
    return {
      path,
      circuit,
      ewmaRttMs: rec.ewmaRttMs,
      consecutiveFailures: rec.consecutiveFailures,
      openUntil: rec.openUntil,
      lastSuccessAt: rec.lastSuccessAt
    };
  }

  getAllSnapshots(hostId: string, now: number = Date.now()): PathHealthSnapshot[] {
    return [
      this.getSnapshot(hostId, 'lan', now),
      this.getSnapshot(hostId, 'tailscale', now),
      this.getSnapshot(hostId, 'relay', now)
    ];
  }

  // --- Direct-Return Hysteresis (delegated solely to MobileEndpointHysteresis) ---

  noteEnteredRelay(hostId: string, fromLiveDirect: boolean = false, now: number = Date.now()): void {
    this.getOrCreateHysteresis(hostId, now).recordRelayTakeover(now, fromLiveDirect);
  }

  noteNetworkArrival(hostId: string, now: number = Date.now()): void {
    this.getOrCreateHysteresis(hostId, now).recordNetworkArrival();
  }

  recordDirectProbeSuccess(hostId: string, now: number = Date.now()): boolean {
    const promoted = this.getOrCreateHysteresis(hostId, now).recordDirectSuccess(now);
    if (promoted) {
      this.promotedAtByHost.set(hostId, now);
    }
    return promoted;
  }

  recordDirectProbeFailure(hostId: string, now: number = Date.now()): void {
    this.getOrCreateHysteresis(hostId, now).recordDirectFailure(now);
  }

  notePromotedPathSuccess(hostId: string, now: number = Date.now()): void {
    this.promotedAtByHost.set(hostId, now);
  }

  notePromotedPathDisconnected(hostId: string, now: number = Date.now()): void {
    const promotedAt = this.promotedAtByHost.get(hostId) ?? 0;
    if (promotedAt > 0 && now - promotedAt <= PROMOTED_QUICK_DROP_WINDOW_MS) {
      this.getOrCreateHysteresis(hostId, now).recordDirectFailure(now);
    }
    this.promotedAtByHost.delete(hostId);
  }

  resetDirectReturn(hostId: string): void {
    this.hysteresisByHost.delete(hostId);
    this.promotedAtByHost.delete(hostId);
  }
}

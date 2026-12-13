import { appLog } from '../platform/diagnostic-log-service';
import {
  applyResumeConfirmation,
  confirmRelayResume,
  installRelayResumeCredential,
  mintRelayCredential,
  MobileRelayBackgroundGraceTimer,
  MobileRelayCredentialBundle,
  mobileRelayCredentialNeedsRotation,
  RelayLeaseRotationTimer,
  rotateMobileRelayCredential
} from '../mobile/orca-mobile';
import { HostStore, PairedHost } from '../persistence/host-store';
import { randomBytes } from '../security/byte-codec';
import { DirectTransport, ConnectionState } from '../transport/direct-transport';
import { LogicalRpcTransport } from '../transport/logical-transport';
import {
  DialCancelledError,
  DialCancelToken,
  MultipathDialer,
  RelayAuthFailedError,
  RelayDirectorBackoffError
} from '../transport/multipath-dialer';
import { PathHealthStore } from '../transport/path-health';
import { RelayOuterError, RelayTransport } from '../transport/relay-transport';
import { toRpcClientPort } from '../transport/rpc-client-port-adapter';
import { ConnectionPath, MobileRelayEndpoint } from '../transport/transport-types';

const RELAY_LEASE_SPARE_BASE_MS = 5000;
const RELAY_LEASE_SPARE_OFFLINE_BASE_MS = 15000;
const RELAY_LEASE_SPARE_MAX_MS = 60000;

export interface ProvisionedRelayInfo {
  relay: MobileRelayEndpoint;
  resumeToken: string;
  version: number;
  expiresAt: number;
}

export interface HostRelayLeaseDeps {
  hosts: HostStore;
  pathHealth: PathHealthStore;
  getDialer: () => MultipathDialer;
  clients: Map<string, LogicalRpcTransport>;
  activePaths: Map<string, ConnectionPath>;
  listHosts: () => PairedHost[];
  isAlive: (hostId: string) => boolean;
  isOpening: (hostId: string) => boolean;
  registerOpeningSlot: (hostId: string, cancel: DialCancelToken, promise: Promise<void>) => number;
  isCurrentOpeningSlot: (hostId: string, generation: number) => boolean;
  clearOpeningSlot: (hostId: string, generation: number) => void;
  attachPhysical: (host: PairedHost, physical: DirectTransport, path: ConnectionPath, seamless: boolean) => void;
  onHostsChanged: () => void;
  onStateChange: (hostId: string, state: ConnectionState) => void;
}

function randomHex(length: number): string {
  const bytes = randomBytes(length);
  let result = '';
  for (let i = 0; i < bytes.length; i++) {
    result += bytes[i].toString(16).padStart(2, '0');
  }
  return result;
}

/**
 * Manages Relay resume credential provisioning, rotation, lease renewal, and background grace timers.
 */
export class HostRelayLeaseService {
  private readonly deps: HostRelayLeaseDeps;
  private readonly relayBgGraceTimers: Map<string, MobileRelayBackgroundGraceTimer> = new Map();
  private readonly relayLeaseTimers: Map<string, RelayLeaseRotationTimer> = new Map();
  private readonly leaseRetryStreaks: Map<string, number> = new Map();
  private readonly rotatingRelayCred: Set<string> = new Set();

  constructor(deps: HostRelayLeaseDeps) {
    this.deps = deps;
  }

  async provisionRelayResumeCredential(client: DirectTransport): Promise<ProvisionedRelayInfo> {
    const minted = mintRelayCredential(randomBytes);
    const reqId = `harmony-${Date.now()}-${randomHex(8)}`;
    const port = toRpcClientPort(client);
    const installedResult = await installRelayResumeCredential(port, {
      token: minted.token,
      hash: minted.hash,
      reqId
    });
    return {
      relay: installedResult.relay,
      resumeToken: minted.token,
      version: installedResult.installed.currentVersion,
      expiresAt: installedResult.installed.resumeExpiresAt
    };
  }

  scheduleRelayLeaseRefresh(hostId: string, client: RelayTransport, resumeToken: string): void {
    const resumeExpiresAt = client.getResumeExpiresAt();
    this.scheduleRelayLeaseExpiry(hostId, client, resumeToken, resumeExpiresAt > 0 ? resumeExpiresAt : null);
  }

  scheduleRelayLeaseExpiry(
    hostId: string,
    client: RelayTransport,
    resumeToken: string,
    leaseExpiresAt: number | null
  ): void {
    this.clearRelayLeaseTimer(hostId);
    const timer = new RelayLeaseRotationTimer(
      {
        now: (): number => Date.now(),
        setTimer: (callback: () => void, ms: number): number => setTimeout(callback, ms),
        clearTimer: (id: number): void => {
          clearTimeout(id);
        }
      },
      (): void => {
        if (!this.deps.isAlive(hostId)) {
          return;
        }
        const logical = this.deps.clients.get(hostId);
        if (!logical || logical.getPhysical() !== client || !client.isAuthenticated()) {
          return;
        }
        void this.rotateRelayLease(hostId, client, resumeToken);
      }
    );
    this.relayLeaseTimers.set(hostId, timer);
    timer.scheduleFromLease(leaseExpiresAt);
  }

  scheduleRelayLeaseRetry(
    hostId: string,
    client: RelayTransport,
    resumeToken: string,
    error?: Object
  ): void {
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    const streak = (this.leaseRetryStreaks.get(hostId) ?? 0) + 1;
    this.leaseRetryStreaks.set(hostId, streak);
    const isOfflineOrDraining = error instanceof RelayOuterError &&
      (error.isHostOffline() || error.isDirectorRecoverable());
    const base = isOfflineOrDraining ? RELAY_LEASE_SPARE_OFFLINE_BASE_MS : RELAY_LEASE_SPARE_BASE_MS;
    const rawDelay = Math.min(RELAY_LEASE_SPARE_MAX_MS, base * Math.pow(2, Math.max(0, streak - 1)));
    const retryAfter = error instanceof RelayDirectorBackoffError ? error.retryAfterMs : 0;
    const jitterFactor = 0.75 + (randomBytes(1)[0] / 255) * 0.5;
    const delayMs = Math.max(retryAfter, Math.round(rawDelay * jitterFactor));

    let timer = this.relayLeaseTimers.get(hostId);
    if (!timer) {
      timer = new RelayLeaseRotationTimer(
        {
          now: (): number => Date.now(),
          setTimer: (callback: () => void, ms: number): number => setTimeout(callback, ms),
          clearTimer: (id: number): void => {
            clearTimeout(id);
          }
        },
        (): void => {
          if (!this.deps.isAlive(hostId)) {
            return;
          }
          const logical = this.deps.clients.get(hostId);
          if (!logical || logical.getPhysical() !== client || !client.isAuthenticated()) {
            return;
          }
          void this.rotateRelayLease(hostId, client, resumeToken);
        }
      );
      this.relayLeaseTimers.set(hostId, timer);
    }
    timer.armRetry(delayMs);
  }

  async confirmRelayResumeInBackground(
    host: PairedHost,
    client: RelayTransport,
    resumeToken: string
  ): Promise<void> {
    if (!host.relay) {
      return;
    }
    try {
      const reqId = `resume-${Date.now()}-${randomHex(6)}`;
      const port = toRpcClientPort(client);
      const confirmation = await confirmRelayResume(port, reqId, host.relay.relayHostId);
      const bundle = await this.deps.hosts.getRelayCredentialBundle(host);
      if (bundle) {
        const updatedBundle = applyResumeConfirmation(bundle, client.usedCredentialVersion, confirmation);
        if (updatedBundle !== bundle) {
          await this.deps.hosts.saveRelayCredentialBundle(host.id, updatedBundle).catch(() => {});
        }
        if (mobileRelayCredentialNeedsRotation(updatedBundle, Date.now())) {
          const latestHost = this.deps.listHosts().find((item: PairedHost) => item.id === host.id) ?? host;
          await this.maybeRotateRelayCredential(latestHost, client, true);
        }
      }
      const leaseExpiry = confirmation.renewed === false ? null : confirmation.resumeExpiresAt;
      if (leaseExpiry !== null) {
        this.scheduleRelayLeaseExpiry(host.id, client, resumeToken, leaseExpiry);
      }
    } catch {
      // Best-effort lease renewal; do not tear down an active session.
    }
  }

  async maybeRotateRelayCredential(
    host: PairedHost,
    client: DirectTransport,
    force: boolean = false
  ): Promise<void> {
    if (!host.relay || !this.deps.isAlive(host.id) ||
      this.rotatingRelayCred.has(host.id) || !client.isAuthenticated()) {
      return;
    }
    let bundle: MobileRelayCredentialBundle | null = null;
    try {
      bundle = await this.deps.hosts.getRelayCredentialBundle(host);
      if (bundle !== null && !force && !mobileRelayCredentialNeedsRotation(bundle, Date.now())) {
        return;
      }
    } catch {
      if (!force) {
        return;
      }
    }

    this.rotatingRelayCred.add(host.id);
    try {
      if (bundle) {
        const rotated = await rotateMobileRelayCredential({
          client: toRpcClientPort(client),
          bundle,
          writeBundle: async (nextBundle: MobileRelayCredentialBundle): Promise<void> => {
            await this.deps.hosts.saveRelayCredentialBundle(host.id, nextBundle);
          }
        });
        await this.deps.hosts.setRelayEndpoint(host.id, rotated.relay);
        this.deps.pathHealth.clearRelayAuthRejected(host.id);
        this.deps.onHostsChanged();
        appLog.info('OrcaConn', `relay resume credential rotated host=${host.id} version=${rotated.bundle.current.version}`);
      } else {
        const provisioned = await this.provisionRelayResumeCredential(client);
        await this.deps.hosts.saveRelayCredential(
          host.id,
          provisioned.resumeToken,
          provisioned.version,
          provisioned.expiresAt
        );
        await this.deps.hosts.setRelayEndpoint(host.id, provisioned.relay);
        this.deps.pathHealth.clearRelayAuthRejected(host.id);
        this.deps.onHostsChanged();
        appLog.info('OrcaConn', `relay resume credential provisioned host=${host.id} version=${provisioned.version}`);
      }
    } catch (error) {
      appLog.warn('OrcaConn', `relay resume credential rotation failed host=${host.id} err=${(error as Error).message}`);
    } finally {
      this.rotatingRelayCred.delete(host.id);
    }
  }

  armBackgroundGraceTimers(isBackgroundValid: () => boolean): void {
    this.deps.clients.forEach((logical: LogicalRpcTransport, hostId: string) => {
      if (this.deps.activePaths.get(hostId) === 'relay' && logical.isAuthenticated()) {
        this.clearRelayBgSuspendTimer(hostId);
        const graceTimer = new MobileRelayBackgroundGraceTimer(
          {
            now: (): number => Date.now(),
            setTimer: (callback: () => void, ms: number): number => setTimeout(callback, ms),
            clearTimer: (id: number): void => {
              clearTimeout(id);
            }
          },
          (): void => {
            this.relayBgGraceTimers.delete(hostId);
            if (isBackgroundValid()) {
              const current = this.deps.clients.get(hostId);
              if (current && this.deps.activePaths.get(hostId) === 'relay') {
                this.clearRelayLeaseTimer(hostId);
                current.detachPhysical();
                this.deps.onStateChange(hostId, 'disconnected');
              }
            }
          }
        );
        this.relayBgGraceTimers.set(hostId, graceTimer);
        graceTimer.arm();
      }
    });
  }

  consumeBackgroundGraceOnForeground(hostId: string, skipSuspend: boolean): boolean {
    const graceTimer = this.relayBgGraceTimers.get(hostId);
    this.relayBgGraceTimers.delete(hostId);
    if (!graceTimer) {
      return false;
    }
    if (skipSuspend) {
      graceTimer.clear();
      return false;
    }
    // Do not tear down a retained Relay on return when OS suspension delayed the grace timer:
    // probe + foreground hedge verify a live socket without disconnecting or seamlessly replace a dead one.
    return graceTimer.consumeExpired();
  }

  clearRelayBgSuspendTimer(hostId: string): void {
    const timer = this.relayBgGraceTimers.get(hostId);
    if (timer) {
      timer.clear();
      this.relayBgGraceTimers.delete(hostId);
    }
  }

  clearRelayLeaseTimer(hostId: string): void {
    const timer = this.relayLeaseTimers.get(hostId);
    if (timer) {
      timer.clear();
      this.relayLeaseTimers.delete(hostId);
    }
  }

  clearHost(hostId: string): void {
    this.clearRelayBgSuspendTimer(hostId);
    this.clearRelayLeaseTimer(hostId);
    this.rotatingRelayCred.delete(hostId);
  }

  clearAll(): void {
    this.relayBgGraceTimers.forEach((timer: MobileRelayBackgroundGraceTimer) => timer.clear());
    this.relayBgGraceTimers.clear();
    this.relayLeaseTimers.forEach((timer: RelayLeaseRotationTimer) => timer.clear());
    this.relayLeaseTimers.clear();
    this.rotatingRelayCred.clear();
  }

  private async rotateRelayLease(
    hostId: string,
    oldClient: RelayTransport,
    fallbackResumeToken: string
  ): Promise<void> {
    if (this.deps.isOpening(hostId) || !this.deps.isAlive(hostId)) {
      return;
    }
    const host = this.deps.listHosts().find((item: PairedHost) => item.id === hostId);
    if (!host || !host.relay) {
      return;
    }

    const cancel = new DialCancelToken();
    let generation = 0;
    const run = async (): Promise<void> => {
      try {
        const baseOffer = await this.deps.hosts.offerForHost(host);
        const relayCred = await this.deps.hosts.relayCredentialForHost(host);
        const token = relayCred ? relayCred.token : fallbackResumeToken;
        const version = relayCred ? relayCred.version : 1;
        if (!token || cancel.cancelled || !this.deps.isAlive(hostId)) {
          return;
        }
        const replacement = await this.deps.getDialer().dialRelayOnly(
          host,
          baseOffer,
          token,
          cancel,
          async (resolved: MobileRelayEndpoint): Promise<void> => {
            await this.deps.hosts.setRelayEndpoint(hostId, resolved);
            this.deps.onHostsChanged();
          },
          version
        );
        const logical = this.deps.clients.get(hostId);
        if (cancel.cancelled || !this.deps.isAlive(hostId) ||
          !this.deps.isCurrentOpeningSlot(hostId, generation) ||
          !logical || logical.getPhysical() !== oldClient) {
          replacement.onStateChange = () => {};
          replacement.close();
          return;
        }
        appLog.info('OrcaConn', `relay lease rotated seamlessly host=${hostId}`);
        this.leaseRetryStreaks.delete(hostId);
        await this.confirmRelayResumeInBackground(host, replacement, token);
        if (cancel.cancelled || !this.deps.isAlive(hostId) ||
          !this.deps.isCurrentOpeningSlot(hostId, generation) ||
          !logical || logical.getPhysical() !== oldClient) {
          replacement.onStateChange = () => {};
          replacement.close();
          return;
        }
        this.deps.attachPhysical(host, replacement, 'relay', true);
        this.scheduleRelayLeaseRefresh(hostId, replacement, token);
      } catch (error) {
        if (error instanceof DialCancelledError) {
          return;
        }
        if (error instanceof RelayAuthFailedError) {
          this.deps.pathHealth.markRelayAuthRejected(hostId);
        }
        appLog.warn('OrcaConn', `relay lease rotation failed host=${hostId} err=${(error as Error).message}`);
        const logical = this.deps.clients.get(hostId);
        if (logical && logical.getPhysical() === oldClient && oldClient.isAuthenticated()) {
          this.scheduleRelayLeaseRetry(hostId, oldClient, fallbackResumeToken, error as Object);
        }
      }
    };

    const promise = run();
    generation = this.deps.registerOpeningSlot(hostId, cancel, promise);
    try {
      await promise;
    } finally {
      this.deps.clearOpeningSlot(hostId, generation);
    }
  }
}

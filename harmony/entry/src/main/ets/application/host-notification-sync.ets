import { appLog } from '../platform/diagnostic-log-service';
import { PushKitService } from '../platform/contracts';
import { LocalNotificationController } from '../notifications/local-notification-controller';
import { PairedHost } from '../persistence/host-store';
import { readResult } from '../protocol/reply-readers';
import { DirectTransport } from '../transport/direct-transport';
import { LogicalRpcTransport } from '../transport/logical-transport';

const CATCHUP_CHUNK_SIZE = 256;

interface NotificationSubscribeParams {
  includeDesktopSuppressed: boolean;
}

interface NotificationCatchupParams {
  lastSeenSeq: number;
  deliveredPushes: Object[];
}

interface NotificationPushFilterPayload {
  onlyWhenDesktopAway: boolean;
  onlyWhenAgentNeedsInput: boolean;
  sound: boolean;
  badge: boolean;
}

interface NotificationRegisterPushParams {
  platform: 'harmony';
  token: string;
  filter: NotificationPushFilterPayload;
}

export interface HostNotificationSyncDeps {
  notifications: LocalNotificationController;
  getPushController: () => PushKitService | null;
  getClient: (hostId: string) => LogicalRpcTransport | undefined;
  requireClient: (hostId: string) => DirectTransport;
  isAlive: (hostId: string) => boolean;
  onAgentTaskCompleted: (hostId: string, workspace: string, pane: string) => void;
  onActivitySignal: (hostId: string) => void;
}

/**
 * Manages per-host notification subscriptions, missed-push catchup, remote push registration,
 * and debounced activity signals.
 */
export class HostNotificationSync {
  private readonly deps: HostNotificationSyncDeps;
  private readonly notificationSubIds: Map<string, string> = new Map();
  private readonly activitySignalTimers: Map<string, number> = new Map();
  private readonly registerPushInFlight: Set<string> = new Set();
  private readonly registeredPushSignature: Map<string, string> = new Map();
  private readonly pushUnsupportedHosts: Set<string> = new Set();

  constructor(deps: HostNotificationSyncDeps) {
    this.deps = deps;
  }

  subscribeNotifications(host: PairedHost): void {
    const logical = this.deps.getClient(host.id);
    if (!logical) {
      return;
    }
    this.pushUnsupportedHosts.delete(host.id);
    const prevSubId = this.notificationSubIds.get(host.id);
    if (prevSubId) {
      this.notificationSubIds.delete(host.id);
      void logical.unsubscribe(prevSubId).catch(() => {});
    }
    try {
      const params: NotificationSubscribeParams = { includeDesktopSuppressed: true };
      let subId = '';
      subId = logical.subscribe('notifications.subscribe', params,
        (event: Record<string, Object>) => {
          if (event['type'] === 'ready') {
            void this.catchupNotifications(host);
          } else if (event['type'] === 'notification') {
            this.deps.notifications.present(host, event).catch((error: Error) => {
              appLog.warn('OrcaNotif', `present notification failed host=${host.id} err=${error.message}`);
            });
            if (event['source'] === 'agent-task-complete' && typeof event['worktreeId'] === 'string' &&
              typeof event['paneKey'] === 'string') {
              this.deps.onAgentTaskCompleted(host.id, event['worktreeId'] as string, event['paneKey'] as string);
            }
            this.scheduleActivitySignal(host.id);
          } else if (event['type'] === 'dismiss') {
            this.deps.notifications.dismiss(host, event).catch((error: Error) => {
              appLog.warn('OrcaNotif', `dismiss notification failed host=${host.id} err=${error.message}`);
            });
            this.scheduleActivitySignal(host.id);
          } else if (event['type'] === 'end' || event['type'] === 'error') {
            if (this.notificationSubIds.get(host.id) === subId) {
              this.notificationSubIds.delete(host.id);
              void logical.unsubscribe(subId).catch(() => {});
            }
          }
        });
      this.notificationSubIds.set(host.id, subId);
    } catch (error) {
      appLog.warn('OrcaNotif', `subscribeNotifications failed host=${host.id} err=${(error as Error).message}`);
    }
    void this.registerPushForHost(host.id);
  }

  async registerPushForHost(hostId: string, force: boolean = false): Promise<void> {
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    const push = this.deps.getPushController();
    if (!push) {
      return;
    }
    const token = push.getCachedToken().trim();
    if (!token) {
      return;
    }
    if (!force && this.pushUnsupportedHosts.has(hostId)) {
      return;
    }
    const logical = this.deps.getClient(hostId);
    if (!logical || !logical.isAuthenticated()) {
      return;
    }
    const prefs = this.deps.notifications.getDeliveryPreferences();
    const filter: NotificationPushFilterPayload = {
      onlyWhenDesktopAway: prefs.onlyWhenDesktopAway,
      onlyWhenAgentNeedsInput: prefs.onlyWhenAgentNeedsInput,
      sound: prefs.sound,
      badge: true
    };
    const signature = `${token}|${filter.onlyWhenDesktopAway ? 1 : 0}|${filter.onlyWhenAgentNeedsInput ? 1 : 0}|${filter.sound ? 1 : 0}`;
    if (!force && push.isRegisteredForHost(hostId) && this.registeredPushSignature.get(hostId) === signature) {
      return;
    }
    if (this.registerPushInFlight.has(hostId)) {
      return;
    }
    this.registerPushInFlight.add(hostId);
    try {
      const params: NotificationRegisterPushParams = {
        platform: 'harmony',
        token,
        filter
      };
      const result = readResult(await logical.request('notifications.registerPush', params));
      if (result['registered'] === true) {
        this.pushUnsupportedHosts.delete(hostId);
        this.registeredPushSignature.set(hostId, signature);
        push.markRegistered(hostId);
        appLog.info('OrcaPush', `registerPush succeeded host=${hostId}`);
      } else {
        this.registeredPushSignature.delete(hostId);
        push.markUnregistered(hostId);
        const reason = typeof result['reason'] === 'string' ? result['reason'] as string : 'unknown';
        appLog.info('OrcaPush', `registerPush declined host=${hostId} reason=${reason}`);
      }
    } catch (error) {
      // Silently fall back to LocalNotificationController over WebSocket for older desktops
      // that do not support notifications.registerPush or reject platform='harmony'.
      this.registeredPushSignature.delete(hostId);
      push.markUnregistered(hostId);
      const message = (error as Error).message ?? '';
      if (this.isUnsupportedPushError(message)) {
        this.pushUnsupportedHosts.add(hostId);
      }
      appLog.info('OrcaPush', `registerPush fallback host=${hostId} err=${message}`);
    } finally {
      this.registerPushInFlight.delete(hostId);
    }
  }

  clearActivitySignalTimer(hostId: string): void {
    const timer = this.activitySignalTimers.get(hostId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.activitySignalTimers.delete(hostId);
    }
  }

  clearBackgroundTimers(): void {
    this.activitySignalTimers.forEach((timer: number) => clearTimeout(timer));
    this.activitySignalTimers.clear();
  }

  clearHost(hostId: string): void {
    this.clearActivitySignalTimer(hostId);
    this.notificationSubIds.delete(hostId);
    this.registerPushInFlight.delete(hostId);
    this.registeredPushSignature.delete(hostId);
    this.pushUnsupportedHosts.delete(hostId);
    this.deps.getPushController()?.markUnregistered(hostId);
  }

  clearAll(): void {
    this.clearBackgroundTimers();
    this.notificationSubIds.clear();
    this.registerPushInFlight.clear();
    this.registeredPushSignature.clear();
    this.pushUnsupportedHosts.clear();
  }

  private isUnsupportedPushError(message: string): boolean {
    const lower = message.toLowerCase();
    return lower.includes('invalid') ||
      lower.includes('unknown method') ||
      lower.includes('not found') ||
      lower.includes('unsupported') ||
      lower.includes('platform');
  }

  private async catchupNotifications(host: PairedHost): Promise<void> {
    const delivered = await this.deps.notifications.deliveredPushesAsync(host);
    if (delivered.length === 0) {
      return;
    }
    try {
      for (let offset = 0; offset < delivered.length && this.deps.isAlive(host.id); offset += CATCHUP_CHUNK_SIZE) {
        const chunk = delivered.slice(offset, offset + CATCHUP_CHUNK_SIZE);
        const params: NotificationCatchupParams = {
          lastSeenSeq: Number.MAX_SAFE_INTEGER,
          deliveredPushes: chunk
        };
        const result = readResult(
          await this.deps.requireClient(host.id).request('notifications.getMissedSince', params)
        );
        if (!this.deps.isAlive(host.id)) {
          return;
        }
        await this.deps.notifications.reconcile(host, result);
      }
    } catch {
      // Best-effort missed notification catchup
    }
  }

  private scheduleActivitySignal(hostId: string): void {
    if (!this.deps.isAlive(hostId)) {
      return;
    }
    this.clearActivitySignalTimer(hostId);
    const timer = setTimeout(() => {
      this.activitySignalTimers.delete(hostId);
      if (this.deps.isAlive(hostId)) {
        this.deps.onActivitySignal(hostId);
      }
    }, 300);
    this.activitySignalTimers.set(hostId, timer);
  }
}

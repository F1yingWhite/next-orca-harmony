import { appLog } from '../platform/diagnostic-log-service';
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

export interface HostNotificationSyncDeps {
  notifications: LocalNotificationController;
  getClient: (hostId: string) => LogicalRpcTransport | undefined;
  requireClient: (hostId: string) => DirectTransport;
  isAlive: (hostId: string) => boolean;
  onAgentTaskCompleted: (hostId: string, workspace: string, pane: string) => void;
  onActivitySignal: (hostId: string) => void;
}

/**
 * Manages per-host notification subscriptions, missed-push catchup, and debounced activity signals.
 */
export class HostNotificationSync {
  private readonly deps: HostNotificationSyncDeps;
  private readonly notificationSubIds: Map<string, string> = new Map();
  private readonly activitySignalTimers: Map<string, number> = new Map();

  constructor(deps: HostNotificationSyncDeps) {
    this.deps = deps;
  }

  subscribeNotifications(host: PairedHost): void {
    const logical = this.deps.getClient(host.id);
    if (!logical) {
      return;
    }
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
  }

  clearAll(): void {
    this.clearBackgroundTimers();
    this.notificationSubIds.clear();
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

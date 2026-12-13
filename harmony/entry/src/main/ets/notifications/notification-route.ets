const STRUCTURED_SESSION_PANE_PREFIX = 'structured-agent-session-';

export interface NotificationRoute {
  hostId: string;
  worktreeId: string;
  paneKey: string;
  botId?: string;
  replyText?: string;
  /** Unique per-tap intent so repeat notification taps for the same chat are never dropped (1cfe008a2). */
  tapIntent?: string;
}

export interface NotificationPaneTabCandidate {
  id: string;
  paneKey: string;
  providerId: string;
  terminal: string;
}

let tapIntentSeq: number = 0;

export function nextNotificationTapIntent(): string {
  tapIntentSeq++;
  return `tap-${tapIntentSeq}-${Date.now()}`;
}

/**
 * Extracts the canonical sessionId from a structured chat notification pane key
 * (`structured-agent-session-<sessionId>:<leaf>` or `structured-agent-session-<sessionId>`).
 */
export function structuredSessionIdFromNotificationPane(paneKey: string): string {
  const trimmed = paneKey.trim();
  if (!trimmed.startsWith(STRUCTURED_SESSION_PANE_PREFIX)) {
    return '';
  }
  const rest = trimmed.slice(STRUCTURED_SESSION_PANE_PREFIX.length);
  const colonIdx = rest.indexOf(':');
  return colonIdx >= 0 ? rest.slice(0, colonIdx) : rest;
}

/**
 * Resolves the tab named by a notification tap (d145b5da0):
 * Canonical structured chat pane keys match strictly by the tab's `providerId` (sessionId),
 * never falling back to a reused tab's stale legacy `id` after `/clear`.
 * Terminal and other pane keys keep exact `paneKey` / `id` / `chat:<sessionId>` matching.
 */
export function findNotificationPaneTab<T extends NotificationPaneTabCandidate>(
  tabs: T[],
  paneKey: string
): T | undefined {
  if (!paneKey) {
    return undefined;
  }
  const sessionId = structuredSessionIdFromNotificationPane(paneKey);
  if (sessionId.length > 0) {
    for (let i = 0; i < tabs.length; i++) {
      const tab = tabs[i];
      if (!tab.terminal && tab.providerId === sessionId) {
        return tab;
      }
    }
    return undefined;
  }
  for (let i = 0; i < tabs.length; i++) {
    const tab = tabs[i];
    if (tab.paneKey === paneKey || tab.id === paneKey ||
      tab.providerId === paneKey || (tab.providerId.length > 0 && (`chat:${tab.providerId}`) === paneKey)) {
      return tab;
    }
  }
  return undefined;
}

/**
 * Checks whether an incoming notification targets the pane currently being viewed.
 */
export function isSameNotificationPaneTarget(viewingPaneKey: string, incomingPaneKey: string): boolean {
  if (!viewingPaneKey || !incomingPaneKey) {
    return false;
  }
  const viewingSession = structuredSessionIdFromNotificationPane(viewingPaneKey);
  const incomingSession = structuredSessionIdFromNotificationPane(incomingPaneKey);
  if (viewingSession.length > 0 || incomingSession.length > 0) {
    return viewingSession.length > 0 && viewingSession === incomingSession;
  }
  return viewingPaneKey === incomingPaneKey;
}

class NotificationRouteStore {
  private pending: NotificationRoute | null = null;
  private lastClaimedIntent: string = '';
  listener: ((route: NotificationRoute) => void) | null = null;

  publish(route: NotificationRoute): void {
    const withIntent: NotificationRoute = {
      hostId: route.hostId,
      worktreeId: route.worktreeId,
      paneKey: route.paneKey,
      botId: route.botId,
      replyText: route.replyText,
      tapIntent: route.tapIntent && route.tapIntent.length > 0 ? route.tapIntent : nextNotificationTapIntent()
    };
    if (this.listener) {
      this.pending = null;
      this.lastClaimedIntent = withIntent.tapIntent ?? '';
      this.listener(withIntent);
    } else {
      this.pending = withIntent;
    }
  }

  consume(): NotificationRoute | null {
    const route = this.pending;
    this.pending = null;
    if (route && route.tapIntent) {
      this.lastClaimedIntent = route.tapIntent;
    }
    return route;
  }

  getLastClaimedIntent(): string {
    return this.lastClaimedIntent;
  }
}

export const notificationRoutes = new NotificationRouteStore();

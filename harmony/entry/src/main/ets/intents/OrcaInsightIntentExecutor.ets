import { insightIntent, InsightIntentExecutor } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo } from '@kit.CoreFileKit';
import { I18nParams, t } from '../i18n/harmony-i18n';
import { nextNotificationTapIntent, notificationRoutes } from '../notifications/notification-route';
import { OrcaWidgetFocusItem, OrcaWidgetItemTone } from '../platform/contracts';
import { diagnosticLogService } from '../platform/diagnostic-log-service';
import { systemKits } from '../platform/system-kits-facade';
import { fromUtf8 } from '../security/byte-codec';
import { setWindowStorageString, WINDOW_STORAGE_KEYS } from '../state/WindowStorageKeys';

const INTENT_CHECK_AGENT_STATUS = 'CheckAgentStatus';
const INTENT_OPEN_AGENT_TASK = 'OpenAgentTask';
const WIDGET_STATE_FILENAME = 'orca_form_widget_state.json';
const MAX_STATE_FILE_BYTES = 512 * 1024;

interface AgentStatusSnapshot {
  hostCount: number;
  onlineHostCount: number;
  activeAgents: number;
  pendingApprovals: number;
  updatedAt: string;
  items: OrcaWidgetFocusItem[];
}

function emptyStatusSnapshot(): AgentStatusSnapshot {
  return {
    hostCount: 0,
    onlineHostCount: 0,
    activeAgents: 0,
    pendingApprovals: 0,
    updatedAt: '',
    items: []
  };
}

function readStringParam(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value.trim() : '';
}

function readNonNegativeInt(record: Record<string, Object>, key: string, fallback: number = 0): number {
  const value = record[key];
  return typeof value === 'number' && Number.isFinite(value)
    ? Math.max(0, Math.floor(value))
    : fallback;
}

function normalizeTone(raw: Object | undefined): OrcaWidgetItemTone {
  if (raw === 'attention') {
    return 'attention';
  }
  if (raw === 'running') {
    return 'running';
  }
  if (raw === 'done') {
    return 'done';
  }
  return 'idle';
}

function normalizeTab(raw: string): string {
  const lower = raw.trim().toLowerCase();
  if (lower === 'feed' || lower === 'bots' || lower === 'agents') {
    return lower;
  }
  return '';
}

function sanitizeFocusItem(raw: Record<string, Object>): OrcaWidgetFocusItem | null {
  const title = readStringParam(raw, 'title');
  if (!title) {
    return null;
  }
  return {
    title,
    subtitle: readStringParam(raw, 'subtitle'),
    tone: normalizeTone(raw['tone']),
    badge: readStringParam(raw, 'badge'),
    hostId: readStringParam(raw, 'hostId'),
    worktreeId: readStringParam(raw, 'worktreeId'),
    paneKey: readStringParam(raw, 'paneKey'),
    targetTab: normalizeTab(readStringParam(raw, 'targetTab')) || 'agents'
  };
}

function readTextFileSync(path: string): string {
  let file: fileIo.File | null = null;
  try {
    if (!fileIo.accessSync(path)) {
      return '';
    }
    const stat = fileIo.statSync(path);
    if (!stat || stat.size <= 0 || stat.size > MAX_STATE_FILE_BYTES) {
      return '';
    }
    file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    const buf = new ArrayBuffer(stat.size);
    const readLen = fileIo.readSync(file.fd, buf);
    if (readLen <= 0) {
      return '';
    }
    return fromUtf8(new Uint8Array(buf, 0, readLen));
  } catch {
    return '';
  } finally {
    if (file) {
      try {
        fileIo.closeSync(file);
      } catch {
        // Ignore close failure
      }
    }
  }
}

function loadAgentStatusSnapshot(): AgentStatusSnapshot {
  const abilityContext = systemKits.dictation.getContext();
  if (!abilityContext || !abilityContext.filesDir) {
    return emptyStatusSnapshot();
  }
  const rawJson = readTextFileSync(`${abilityContext.filesDir}/${WIDGET_STATE_FILENAME}`);
  if (!rawJson) {
    return emptyStatusSnapshot();
  }
  try {
    const parsed = JSON.parse(rawJson) as Record<string, Object>;
    const summaryRaw = parsed && typeof parsed['summary'] === 'object' && parsed['summary'] !== null
      ? parsed['summary'] as Record<string, Object>
      : parsed;
    if (!summaryRaw || typeof summaryRaw !== 'object') {
      return emptyStatusSnapshot();
    }
    const hostCount = readNonNegativeInt(summaryRaw, 'hostCount', 0);
    const onlineHostCount = readNonNegativeInt(summaryRaw, 'onlineHostCount', hostCount);
    const activeAgents = readNonNegativeInt(summaryRaw, 'activeAgents', 0);
    const pendingApprovals = readNonNegativeInt(summaryRaw, 'pendingApprovals', 0);
    const updatedAt = readStringParam(summaryRaw, 'updatedAt');
    const items: OrcaWidgetFocusItem[] = [];
    const rawItems = summaryRaw['items'];
    if (Array.isArray(rawItems)) {
      for (let i = 0; i < rawItems.length; i++) {
        const candidate = rawItems[i] as Object;
        if (candidate && typeof candidate === 'object' && !Array.isArray(candidate)) {
          const item = sanitizeFocusItem(candidate as Record<string, Object>);
          if (item) {
            items.push(item);
          }
        }
      }
    }
    return {
      hostCount,
      onlineHostCount,
      activeAgents,
      pendingApprovals,
      updatedAt,
      items
    };
  } catch {
    return emptyStatusSnapshot();
  }
}

function pickPriorityFocusItem(items: OrcaWidgetFocusItem[]): OrcaWidgetFocusItem | null {
  for (let i = 0; i < items.length; i++) {
    if (items[i].tone === 'attention' && items[i].hostId) {
      return items[i];
    }
  }
  for (let i = 0; i < items.length; i++) {
    if (items[i].tone === 'running' && items[i].hostId) {
      return items[i];
    }
  }
  for (let i = 0; i < items.length; i++) {
    if (items[i].hostId) {
      return items[i];
    }
  }
  return items.length > 0 ? items[0] : null;
}

function formatStatusSummary(snapshot: AgentStatusSnapshot): string {
  const params: I18nParams = {};
  params['approvals'] = snapshot.pendingApprovals;
  params['agents'] = snapshot.activeAgents;
  params['devices'] = snapshot.onlineHostCount;
  return t('session.intents.statusSummary', params);
}

function buildErrorResult(code: number, message: string): insightIntent.ExecuteResult {
  const result: Record<string, Object> = {};
  result['message'] = message;
  return {
    code,
    result
  };
}

export default class OrcaInsightIntentExecutor extends InsightIntentExecutor {
  onExecuteInUIAbilityForegroundMode(
    name: string,
    param: Record<string, Object>,
    pageLoader: window.WindowStage
  ): insightIntent.ExecuteResult {
    diagnosticLogService.info('OrcaIntent', `foreground intent=${name}`);
    if (name === INTENT_CHECK_AGENT_STATUS) {
      return this.executeCheckAgentStatus(true);
    }
    if (name === INTENT_OPEN_AGENT_TASK) {
      return this.executeOpenAgentTask(param, pageLoader);
    }
    return buildErrorResult(404, `Unsupported intent: ${name}`);
  }

  onExecuteInUIAbilityBackgroundMode(
    name: string,
    _param: Record<string, Object>
  ): insightIntent.ExecuteResult {
    diagnosticLogService.info('OrcaIntent', `background intent=${name}`);
    if (name === INTENT_CHECK_AGENT_STATUS) {
      return this.executeCheckAgentStatus(false);
    }
    return buildErrorResult(404, `Unsupported background intent: ${name}`);
  }

  private executeCheckAgentStatus(foreground: boolean): insightIntent.ExecuteResult {
    const snapshot = loadAgentStatusSnapshot();
    const topItem = pickPriorityFocusItem(snapshot.items);
    const summaryText = formatStatusSummary(snapshot);

    if (foreground) {
      const targetTab = snapshot.pendingApprovals > 0 ? 'feed' : 'agents';
      setWindowStorageString(WINDOW_STORAGE_KEYS.PENDING_TAB, targetTab);
    }

    const result: Record<string, Object> = {};
    result['pendingApprovals'] = snapshot.pendingApprovals;
    result['runningAgents'] = snapshot.activeAgents;
    result['onlineDevices'] = snapshot.onlineHostCount;
    result['totalDevices'] = snapshot.hostCount;
    result['updatedAt'] = snapshot.updatedAt;
    result['topTaskTitle'] = topItem ? topItem.title : '';
    result['topTaskTone'] = topItem ? topItem.tone : 'idle';
    result['summary'] = summaryText;
    return {
      code: 0,
      result
    };
  }

  private executeOpenAgentTask(
    param: Record<string, Object>,
    _pageLoader: window.WindowStage
  ): insightIntent.ExecuteResult {
    const explicitHostId = readStringParam(param, 'hostId');
    const explicitWorktreeId = readStringParam(param, 'worktreeId');
    const explicitPaneKey = readStringParam(param, 'paneKey');
    const explicitTab = normalizeTab(readStringParam(param, 'targetTab'));

    if (explicitHostId) {
      systemKits.updateContinuationState({
        hostId: explicitHostId,
        worktreeId: explicitWorktreeId,
        paneKey: explicitPaneKey
      });
      notificationRoutes.publish({
        hostId: explicitHostId,
        worktreeId: explicitWorktreeId,
        paneKey: explicitPaneKey,
        tapIntent: nextNotificationTapIntent()
      });
      const result: Record<string, Object> = {};
      result['opened'] = true;
      result['routeType'] = 'session';
      result['hostId'] = explicitHostId;
      result['worktreeId'] = explicitWorktreeId;
      result['paneKey'] = explicitPaneKey;
      result['message'] = t('session.intents.openedTask');
      return {
        code: 0,
        result
      };
    }

    const snapshot = loadAgentStatusSnapshot();
    const topItem = pickPriorityFocusItem(snapshot.items);
    if (topItem && topItem.hostId) {
      systemKits.updateContinuationState({
        hostId: topItem.hostId,
        worktreeId: topItem.worktreeId,
        paneKey: topItem.paneKey
      });
      notificationRoutes.publish({
        hostId: topItem.hostId,
        worktreeId: topItem.worktreeId,
        paneKey: topItem.paneKey,
        tapIntent: nextNotificationTapIntent()
      });
      const result: Record<string, Object> = {};
      result['opened'] = true;
      result['routeType'] = 'session';
      result['hostId'] = topItem.hostId;
      result['worktreeId'] = topItem.worktreeId;
      result['paneKey'] = topItem.paneKey;
      result['title'] = topItem.title;
      result['tone'] = topItem.tone;
      result['message'] = t('session.intents.openedTask');
      return {
        code: 0,
        result
      };
    }

    const fallbackTab = explicitTab || (topItem?.targetTab ? normalizeTab(topItem.targetTab) : '') || 'agents';
    setWindowStorageString(WINDOW_STORAGE_KEYS.PENDING_TAB, fallbackTab);
    const result: Record<string, Object> = {};
    result['opened'] = true;
    result['routeType'] = 'tab';
    result['targetTab'] = fallbackTab;
    result['message'] = t('session.intents.openedAgentsTab');
    return {
      code: 0,
      result
    };
  }
}

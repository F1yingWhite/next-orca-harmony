import { common, Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { formBindingData, FormExtensionAbility, formInfo, formProvider } from '@kit.FormKit';
import { setHarmonyLocaleSync, t } from '../i18n/harmony-i18n';
import { SettingsStore } from '../persistence/settings-store';
import {
  OrcaCardSummaryInput,
  OrcaWidgetFocusItem,
  OrcaWidgetItemTone
} from '../platform/contracts';
import { fromUtf8, utf8 } from '../security/byte-codec';
import { buildI18nParams } from '../state/SettingsState';

export type { OrcaCardSummaryInput, OrcaWidgetFocusItem, OrcaWidgetItemTone };

const LEGACY_FORM_PREFS_NAME = 'orca_form_widget_store';
const LEGACY_KEY_FORM_IDS = 'pinned_form_ids';
const LEGACY_KEY_FORM_DIMENSIONS = 'pinned_form_dimensions';
const LEGACY_KEY_SUMMARY_JSON = 'widget_summary_json';

const WIDGET_STATE_FILENAME = 'orca_form_widget_state.json';
const FORM_NOT_EXIST_ERROR = 16501001;
const MAX_FOCUS_ITEMS = 4;

export interface OrcaCardFormData {
  title: string;
  hostCount: number;
  onlineHostCount: number;
  activeAgents: number;
  pendingApprovals: number;
  heroNumber: string;
  heroLabel: string;
  heroTone: string;
  headerBadge: string;
  onlineBadge: string;
  summaryDevicesText: string;
  summaryRunningText: string;
  summaryApprovalsText: string;
  statusText: string;
  updatedAt: string;
  dimension: number;
  itemCount: number;
  item0Title: string;
  item0Subtitle: string;
  item0Tone: string;
  item0Badge: string;
  item0HostId: string;
  item0WorktreeId: string;
  item0PaneKey: string;
  item0TargetTab: string;
  item0CanCancel: boolean;
  item1Title: string;
  item1Subtitle: string;
  item1Tone: string;
  item1Badge: string;
  item1HostId: string;
  item1WorktreeId: string;
  item1PaneKey: string;
  item1TargetTab: string;
  item1CanCancel: boolean;
  item2Title: string;
  item2Subtitle: string;
  item2Tone: string;
  item2Badge: string;
  item2HostId: string;
  item2WorktreeId: string;
  item2PaneKey: string;
  item2TargetTab: string;
  item2CanCancel: boolean;
  item3Title: string;
  item3Subtitle: string;
  item3Tone: string;
  item3Badge: string;
  item3HostId: string;
  item3WorktreeId: string;
  item3PaneKey: string;
  item3TargetTab: string;
  item3CanCancel: boolean;
  stopActionLabel: string;
  emptyTitle: string;
  emptySubtitle: string;
  openActionLabel: string;
  openActionTab: string;
}

interface PersistedWidgetSummary {
  title: string;
  hostCount: number;
  onlineHostCount: number;
  activeAgents: number;
  pendingApprovals: number;
  customStatusText: string;
  updatedAt: string;
  items: OrcaWidgetFocusItem[];
}

interface PersistedWidgetState {
  formIds: string[];
  dimensions: Record<string, number>;
  summary: PersistedWidgetSummary;
}

function formatClock(): string {
  const now = new Date();
  const h = now.getHours().toString().padStart(2, '0');
  const m = now.getMinutes().toString().padStart(2, '0');
  return `${h}:${m}`;
}

function ensureWidgetLocaleSync(context: common.Context): void {
  try {
    const settings = new SettingsStore();
    settings.init(context);
    setHarmonyLocaleSync(settings.getUiLanguagePreference(), context);
  } catch {
    setHarmonyLocaleSync('system', context);
  }
}

function buildDefaultSummary(): PersistedWidgetSummary {
  return {
    title: '',
    hostCount: 0,
    onlineHostCount: 0,
    activeAgents: 0,
    pendingApprovals: 0,
    customStatusText: '',
    updatedAt: formatClock(),
    items: []
  };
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

function sanitizeFocusItem(raw: Record<string, Object>): OrcaWidgetFocusItem | null {
  const title = typeof raw['title'] === 'string' ? (raw['title'] as string).trim() : '';
  if (!title) {
    return null;
  }
  const tone = normalizeTone(raw['tone']);
  const hostId = typeof raw['hostId'] === 'string' ? (raw['hostId'] as string) : '';
  const worktreeId = typeof raw['worktreeId'] === 'string' ? (raw['worktreeId'] as string) : '';
  const paneKey = typeof raw['paneKey'] === 'string' ? (raw['paneKey'] as string) : '';
  return {
    title,
    subtitle: typeof raw['subtitle'] === 'string' ? (raw['subtitle'] as string).trim() : '',
    tone,
    badge: typeof raw['badge'] === 'string' ? (raw['badge'] as string).trim() : '',
    hostId,
    worktreeId,
    paneKey,
    targetTab: typeof raw['targetTab'] === 'string' ? (raw['targetTab'] as string) : 'feed',
    canCancel: tone === 'running' && raw['canCancel'] === true && Boolean(hostId && (worktreeId || paneKey))
  };
}

function parseSummaryRecord(parsed: Record<string, Object>): PersistedWidgetSummary {
  const hostCount = typeof parsed['hostCount'] === 'number'
    ? Math.max(0, Math.floor(parsed['hostCount'] as number))
    : 0;
  const rawOnline = parsed['onlineHostCount'];
  const onlineHostCount = typeof rawOnline === 'number'
    ? Math.max(0, Math.floor(rawOnline as number))
    : hostCount;
  const items: OrcaWidgetFocusItem[] = [];
  const rawItems = parsed['items'];
  if (Array.isArray(rawItems)) {
    for (let i = 0; i < rawItems.length && items.length < MAX_FOCUS_ITEMS; i++) {
      const candidate = rawItems[i] as Object;
      if (candidate && typeof candidate === 'object' && !Array.isArray(candidate)) {
        const sanitized = sanitizeFocusItem(candidate as Record<string, Object>);
        if (sanitized) {
          items.push(sanitized);
        }
      }
    }
  }
  return {
    title: typeof parsed['title'] === 'string' ? (parsed['title'] as string) : '',
    hostCount,
    onlineHostCount,
    activeAgents: typeof parsed['activeAgents'] === 'number'
      ? Math.max(0, Math.floor(parsed['activeAgents'] as number))
      : 0,
    pendingApprovals: typeof parsed['pendingApprovals'] === 'number'
      ? Math.max(0, Math.floor(parsed['pendingApprovals'] as number))
      : 0,
    customStatusText: typeof parsed['customStatusText'] === 'string'
      ? (parsed['customStatusText'] as string)
      : '',
    updatedAt: typeof parsed['updatedAt'] === 'string' && (parsed['updatedAt'] as string).length > 0
      ? (parsed['updatedAt'] as string)
      : formatClock(),
    items
  };
}

function stateFilePath(context: common.Context): string {
  return `${context.filesDir}/${WIDGET_STATE_FILENAME}`;
}

function readTextFileSync(path: string): string {
  let file: fileIo.File | null = null;
  try {
    if (!fileIo.accessSync(path)) {
      return '';
    }
    const stat = fileIo.statSync(path);
    if (!stat || stat.size <= 0 || stat.size > 512 * 1024) {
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

function writeTextFileAtomicSync(path: string, content: string): void {
  const bytes = utf8(content);
  const tmpPath = `${path}.tmp`;
  let file: fileIo.File | null = null;
  try {
    file = fileIo.openSync(
      tmpPath,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC
    );
    let offset = 0;
    while (offset < bytes.byteLength) {
      const chunk = fileIo.writeSync(file.fd, bytes.buffer, {
        offset,
        length: bytes.byteLength - offset
      });
      if (chunk <= 0) {
        break;
      }
      offset += chunk;
    }
    fileIo.closeSync(file);
    file = null;
    fileIo.renameSync(tmpPath, path);
  } catch {
    if (file) {
      try {
        fileIo.closeSync(file);
      } catch {
        // Ignore close failure
      }
    }
  }
}

function readLegacyPreferencesState(context: common.Context): PersistedWidgetState | null {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: LEGACY_FORM_PREFS_NAME });
    const rawIds = prefs.getSync(LEGACY_KEY_FORM_IDS, '[]') as string;
    const rawDims = prefs.getSync(LEGACY_KEY_FORM_DIMENSIONS, '{}') as string;
    const rawSummary = prefs.getSync(LEGACY_KEY_SUMMARY_JSON, '') as string;
    const parsedIds = JSON.parse(rawIds) as string[];
    const formIds = Array.isArray(parsedIds)
      ? parsedIds.filter((id: string) => typeof id === 'string' && id.length > 0)
      : [];
    const parsedDims = JSON.parse(rawDims) as Record<string, number>;
    const dimensions: Record<string, number> = parsedDims && typeof parsedDims === 'object' ? parsedDims : {};
    let summary = buildDefaultSummary();
    if (rawSummary) {
      const parsedSummary = JSON.parse(rawSummary) as Record<string, Object>;
      if (parsedSummary && typeof parsedSummary === 'object') {
        summary = parseSummaryRecord(parsedSummary);
      }
    }
    if (formIds.length === 0 && !rawSummary) {
      return null;
    }
    return { formIds, dimensions, summary };
  } catch {
    return null;
  }
}

function readWidgetStateSync(context: common.Context): PersistedWidgetState {
  const path = stateFilePath(context);
  const raw = readTextFileSync(path);
  if (raw) {
    try {
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const rawIds = parsed['formIds'];
      const formIds = Array.isArray(rawIds)
        ? (rawIds as string[]).filter((id: string) => typeof id === 'string' && id.length > 0)
        : [];
      const rawDims = parsed['dimensions'];
      const dimensions: Record<string, number> = {};
      if (rawDims && typeof rawDims === 'object' && !Array.isArray(rawDims)) {
        const dimObj = rawDims as Record<string, Object>;
        const keys = Object.keys(dimObj);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const v = dimObj[k];
          if (typeof v === 'number') {
            dimensions[k] = v;
          }
        }
      }
      const rawSummary = parsed['summary'];
      const summary = rawSummary && typeof rawSummary === 'object' && !Array.isArray(rawSummary)
        ? parseSummaryRecord(rawSummary as Record<string, Object>)
        : buildDefaultSummary();
      return { formIds, dimensions, summary };
    } catch {
      // Fall through to legacy migration / default
    }
  }
  const migrated = readLegacyPreferencesState(context);
  if (migrated) {
    writeWidgetStateSync(context, migrated);
    return migrated;
  }
  return {
    formIds: [],
    dimensions: {},
    summary: buildDefaultSummary()
  };
}

function writeWidgetStateSync(context: common.Context, state: PersistedWidgetState): void {
  writeTextFileAtomicSync(stateFilePath(context), JSON.stringify(state));
}

function resolveHeroTone(summary: PersistedWidgetSummary): string {
  if (summary.pendingApprovals > 0) {
    return 'attention';
  }
  if (summary.activeAgents > 0) {
    return 'running';
  }
  if (summary.onlineHostCount > 0) {
    return 'ready';
  }
  return 'offline';
}

function defaultBadgeForTone(tone: OrcaWidgetItemTone): string {
  if (tone === 'attention') {
    return t('platform.widget.itemApproval');
  }
  if (tone === 'running') {
    return t('platform.widget.itemRunning');
  }
  if (tone === 'done') {
    return t('platform.widget.itemDone');
  }
  return t('platform.widget.itemIdle');
}

function buildStatusText(summary: PersistedWidgetSummary): string {
  if (summary.customStatusText.trim().length > 0) {
    return summary.customStatusText.trim();
  }
  if (summary.pendingApprovals > 0) {
    return t('platform.widget.pendingApprovalsStatus', buildI18nParams('count', summary.pendingApprovals));
  }
  if (summary.activeAgents > 0) {
    return t(
      'platform.widget.activeAgentsStatus',
      buildI18nParams('activeAgents', summary.activeAgents, 'hostCount', summary.onlineHostCount)
    );
  }
  if (summary.onlineHostCount > 0) {
    return t('platform.widget.readyHostsStatus', buildI18nParams('hostCount', summary.onlineHostCount));
  }
  if (summary.hostCount > 0) {
    return t('platform.widget.emptyOfflineSubtitle', buildI18nParams('paired', summary.hostCount));
  }
  return t('platform.widget.unpairedStatus');
}

function toCardFormData(summary: PersistedWidgetSummary, dimension: number): OrcaCardFormData {
  const heroTone = resolveHeroTone(summary);
  let heroNumber = '';
  let heroLabel = '';
  let headerBadge = '';

  if (heroTone === 'attention') {
    heroNumber = `${summary.pendingApprovals}`;
    heroLabel = t('platform.widget.heroApprovalLabel');
    headerBadge = t('platform.widget.badgePending', buildI18nParams('count', summary.pendingApprovals));
  } else if (heroTone === 'running') {
    heroNumber = `${summary.activeAgents}`;
    heroLabel = t('platform.widget.heroRunningLabel');
    headerBadge = t('platform.widget.badgeActive', buildI18nParams('count', summary.activeAgents));
  } else if (heroTone === 'ready') {
    heroLabel = t('platform.widget.heroReadyLabel');
    headerBadge = t('platform.widget.badgeReady');
  } else if (summary.hostCount > 0) {
    heroLabel = t('platform.widget.heroOfflineLabel');
    headerBadge = t('platform.widget.badgeOffline', buildI18nParams('paired', summary.hostCount));
  } else {
    heroLabel = t('platform.widget.heroUnpairedLabel');
    headerBadge = t('platform.widget.offlineCompact');
  }

  const onlineBadge = summary.onlineHostCount > 0
    ? t('platform.widget.onlineCompact', buildI18nParams('online', summary.onlineHostCount))
    : t('platform.widget.offlineCompact');

  const summaryDevicesText = summary.onlineHostCount > 0
    ? t('platform.widget.summaryDevices', buildI18nParams('online', summary.onlineHostCount))
    : (summary.hostCount > 0
      ? t('platform.widget.summaryDevicesOffline', buildI18nParams('paired', summary.hostCount))
      : t('platform.widget.offlineCompact'));
  const summaryRunningText = t('platform.widget.summaryRunning', buildI18nParams('count', summary.activeAgents));
  const summaryApprovalsText = t(
    'platform.widget.summaryApprovals',
    buildI18nParams('count', summary.pendingApprovals)
  );

  const item0 = summary.items.length > 0 ? summary.items[0] : null;
  const item1 = summary.items.length > 1 ? summary.items[1] : null;
  const item2 = summary.items.length > 2 ? summary.items[2] : null;
  const item3 = summary.items.length > 3 ? summary.items[3] : null;

  let emptyTitle = '';
  let emptySubtitle = '';
  let openActionLabel = t('platform.widget.openAction');
  let openActionTab = 'agents';

  if (summary.onlineHostCount > 0) {
    emptyTitle = t('platform.widget.emptyReadyTitle');
    emptySubtitle = t(
      'platform.widget.emptyReadySubtitle',
      buildI18nParams('online', summary.onlineHostCount)
    );
    openActionTab = 'agents';
  } else if (summary.hostCount > 0) {
    emptyTitle = t('platform.widget.emptyOfflineTitle');
    emptySubtitle = t('platform.widget.emptyOfflineSubtitle', buildI18nParams('paired', summary.hostCount));
    openActionTab = 'feed';
  } else {
    emptyTitle = t('platform.widget.emptyUnpairedTitle');
    emptySubtitle = t('platform.widget.emptyUnpairedSubtitle');
    openActionLabel = t('platform.widget.pairAction');
    openActionTab = 'feed';
  }

  return {
    title: summary.title.trim().length > 0 ? summary.title.trim() : t('platform.widget.title'),
    hostCount: summary.hostCount,
    onlineHostCount: summary.onlineHostCount,
    activeAgents: summary.activeAgents,
    pendingApprovals: summary.pendingApprovals,
    heroNumber,
    heroLabel,
    heroTone,
    headerBadge,
    onlineBadge,
    summaryDevicesText,
    summaryRunningText,
    summaryApprovalsText,
    statusText: buildStatusText(summary),
    updatedAt: summary.updatedAt,
    dimension,
    itemCount: Math.min(MAX_FOCUS_ITEMS, summary.items.length),
    item0Title: item0 ? item0.title : '',
    item0Subtitle: item0 ? item0.subtitle : '',
    item0Tone: item0 ? item0.tone : 'idle',
    item0Badge: item0 ? (item0.badge || defaultBadgeForTone(item0.tone)) : '',
    item0HostId: item0 ? item0.hostId : '',
    item0WorktreeId: item0 ? item0.worktreeId : '',
    item0PaneKey: item0 ? item0.paneKey : '',
    item0TargetTab: item0 ? item0.targetTab : 'feed',
    item0CanCancel: item0 ? (item0.tone === 'running' && item0.canCancel === true) : false,
    item1Title: item1 ? item1.title : '',
    item1Subtitle: item1 ? item1.subtitle : '',
    item1Tone: item1 ? item1.tone : 'idle',
    item1Badge: item1 ? (item1.badge || defaultBadgeForTone(item1.tone)) : '',
    item1HostId: item1 ? item1.hostId : '',
    item1WorktreeId: item1 ? item1.worktreeId : '',
    item1PaneKey: item1 ? item1.paneKey : '',
    item1TargetTab: item1 ? item1.targetTab : 'feed',
    item1CanCancel: item1 ? (item1.tone === 'running' && item1.canCancel === true) : false,
    item2Title: item2 ? item2.title : '',
    item2Subtitle: item2 ? item2.subtitle : '',
    item2Tone: item2 ? item2.tone : 'idle',
    item2Badge: item2 ? (item2.badge || defaultBadgeForTone(item2.tone)) : '',
    item2HostId: item2 ? item2.hostId : '',
    item2WorktreeId: item2 ? item2.worktreeId : '',
    item2PaneKey: item2 ? item2.paneKey : '',
    item2TargetTab: item2 ? item2.targetTab : 'feed',
    item2CanCancel: item2 ? (item2.tone === 'running' && item2.canCancel === true) : false,
    item3Title: item3 ? item3.title : '',
    item3Subtitle: item3 ? item3.subtitle : '',
    item3Tone: item3 ? item3.tone : 'idle',
    item3Badge: item3 ? (item3.badge || defaultBadgeForTone(item3.tone)) : '',
    item3HostId: item3 ? item3.hostId : '',
    item3WorktreeId: item3 ? item3.worktreeId : '',
    item3PaneKey: item3 ? item3.paneKey : '',
    item3TargetTab: item3 ? item3.targetTab : 'feed',
    item3CanCancel: item3 ? (item3.tone === 'running' && item3.canCancel === true) : false,
    stopActionLabel: t('platform.widget.stopAction'),
    emptyTitle,
    emptySubtitle,
    openActionLabel,
    openActionTab
  };
}

async function pushSummaryToAllForms(
  context: common.Context,
  state: PersistedWidgetState
): Promise<number> {
  if (state.formIds.length === 0) {
    return 0;
  }

  const staleIds: Set<string> = new Set();
  let updatedCount = 0;

  for (let i = 0; i < state.formIds.length; i++) {
    const formId = state.formIds[i];
    const dim = typeof state.dimensions[formId] === 'number'
      ? state.dimensions[formId]
      : formInfo.FormDimension.Dimension_2_4;
    const payload = toCardFormData(state.summary, dim);
    try {
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(payload));
      updatedCount += 1;
    } catch (err) {
      const error = err as BusinessError;
      if (error.code === FORM_NOT_EXIST_ERROR) {
        staleIds.add(formId);
      }
    }
  }

  if (staleIds.size > 0) {
    const nextIds = state.formIds.filter((id: string) => !staleIds.has(id));
    const nextDims: Record<string, number> = {};
    for (let i = 0; i < nextIds.length; i++) {
      const id = nextIds[i];
      if (typeof state.dimensions[id] === 'number') {
        nextDims[id] = state.dimensions[id];
      }
    }
    writeWidgetStateSync(context, {
      formIds: nextIds,
      dimensions: nextDims,
      summary: state.summary
    });
  }

  return updatedCount;
}

/**
 * Persist live Orca agent/approval metrics to shared disk storage and refresh all pinned
 * Form Kit widgets across processes. Safe no-op when no widgets are pinned.
 */
export async function syncOrcaWidgetSummary(
  context: common.Context,
  input: OrcaCardSummaryInput
): Promise<number> {
  ensureWidgetLocaleSync(context);
  const state = readWidgetStateSync(context);
  const hostCount = Math.max(0, Math.floor(input.hostCount));
  const onlineHostCount = typeof input.onlineHostCount === 'number'
    ? Math.max(0, Math.floor(input.onlineHostCount))
    : hostCount;
  const items: OrcaWidgetFocusItem[] = [];
  if (input.items && input.items.length > 0) {
    for (let i = 0; i < input.items.length && items.length < MAX_FOCUS_ITEMS; i++) {
      const raw = input.items[i];
      if (raw && raw.title.trim().length > 0) {
        items.push({
          title: raw.title.trim(),
          subtitle: raw.subtitle.trim(),
          tone: raw.tone,
          badge: raw.badge.trim(),
          hostId: raw.hostId,
          worktreeId: raw.worktreeId,
          paneKey: raw.paneKey,
          targetTab: raw.targetTab || 'feed',
          canCancel: raw.tone === 'running' && raw.canCancel === true && Boolean(raw.hostId && (raw.worktreeId || raw.paneKey))
        });
      }
    }
  }

  const nextSummary: PersistedWidgetSummary = {
    title: input.title && input.title.trim().length > 0 ? input.title.trim() : '',
    hostCount,
    onlineHostCount,
    activeAgents: Math.max(0, Math.floor(input.activeAgents)),
    pendingApprovals: Math.max(0, Math.floor(input.pendingApprovals)),
    customStatusText: input.statusText && input.statusText.trim().length > 0 ? input.statusText.trim() : '',
    updatedAt: formatClock(),
    items
  };

  const nextState: PersistedWidgetState = {
    formIds: state.formIds,
    dimensions: state.dimensions,
    summary: nextSummary
  };
  writeWidgetStateSync(context, nextState);
  return await pushSummaryToAllForms(context, nextState);
}

/**
 * Re-render all pinned Form Kit widgets in the current active locale without changing metrics.
 */
export async function refreshOrcaWidgetLocale(context: common.Context): Promise<number> {
  ensureWidgetLocaleSync(context);
  const state = readWidgetStateSync(context);
  return await pushSummaryToAllForms(context, state);
}

/**
 * HarmonyOS Form Kit desktop widget provider (`2x2` glance card, `2x4` Agent focus card, & `4x4` Agent control card).
 */
export default class OrcaFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    ensureWidgetLocaleSync(this.context);
    const formId = this.extractFormId(want);
    const dimension = this.extractDimension(want);
    const state = readWidgetStateSync(this.context);

    if (formId) {
      if (state.formIds.indexOf(formId) < 0) {
        state.formIds.push(formId);
      }
      state.dimensions[formId] = dimension;
      writeWidgetStateSync(this.context, state);
    }

    const data = toCardFormData(state.summary, dimension);
    return formBindingData.createFormBindingData(data);
  }

  onUpdateForm(formId: string): void {
    this.pushLatestToForm(formId);
  }

  onFormEvent(formId: string, _message: string): void {
    this.pushLatestToForm(formId);
  }

  onRemoveForm(formId: string): void {
    if (!formId) {
      return;
    }
    const state = readWidgetStateSync(this.context);
    const nextIds = state.formIds.filter((id: string) => id !== formId);
    const nextDims: Record<string, number> = {};
    for (let i = 0; i < nextIds.length; i++) {
      const id = nextIds[i];
      if (typeof state.dimensions[id] === 'number') {
        nextDims[id] = state.dimensions[id];
      }
    }
    writeWidgetStateSync(this.context, {
      formIds: nextIds,
      dimensions: nextDims,
      summary: state.summary
    });
  }

  onAcquireFormState(_want: Want): formInfo.FormState {
    return formInfo.FormState.READY;
  }

  private pushLatestToForm(formId: string): void {
    if (!formId) {
      return;
    }
    ensureWidgetLocaleSync(this.context);
    const state = readWidgetStateSync(this.context);
    const dim = typeof state.dimensions[formId] === 'number'
      ? state.dimensions[formId]
      : formInfo.FormDimension.Dimension_2_4;
    const data = toCardFormData(state.summary, dim);
    try {
      formProvider.updateForm(formId, formBindingData.createFormBindingData(data)).catch(() => {});
    } catch {
      // Never crash form extension on update errors
    }
  }

  private extractFormId(want: Want): string {
    const params = want.parameters;
    if (!params) {
      return '';
    }
    const raw = params[formInfo.FormParam.IDENTITY_KEY];
    if (typeof raw === 'string') {
      return raw;
    }
    if (typeof raw === 'number') {
      return String(raw);
    }
    return '';
  }

  private extractDimension(want: Want): number {
    const params = want.parameters;
    if (!params) {
      return formInfo.FormDimension.Dimension_2_4;
    }
    const raw = params[formInfo.FormParam.DIMENSION_KEY];
    if (typeof raw === 'number') {
      return raw;
    }
    return formInfo.FormDimension.Dimension_2_4;
  }
}

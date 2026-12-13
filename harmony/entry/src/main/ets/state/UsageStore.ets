import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostConnectionService } from '../application/host-connection-service';
import { t } from '../i18n/harmony-i18n';
import {
  aggregateHomeStats,
  applyAccountsUsageStreamEvent,
  displayedUsageProvidersForRefresh,
  HomeStatsRowView,
  HomeStatsSummaryView,
  parseAccountsSnapshotFromReply,
  parseHomeStatsRow,
  projectHomeUsageSections,
  UsageCardView,
  UsageDisplayMode,
  UsageSectionView,
  UsageWindowView
} from '../mobile/orca-mobile';
import { PairedHost } from '../persistence/host-store';
import { readResult } from '../protocol/reply-readers';
import { CatalogStore } from './CatalogStore';
import { isDemoModeEffective, isDemoShowcaseHostId } from './demo-mode-mask';
import { SettingsState, StoreBridge } from './SettingsState';

interface AccountsRefreshParams {
  refreshUsage: boolean;
  displayedAccounts: string[];
}

interface RealUsageBackup {
  selectedHostId: string;
  snapshotsByHost: Map<string, object>;
  rosterRevByHost: Map<string, number>;
  statsByHost: Map<string, HomeStatsRowView>;
  errorsByHost: Map<string, string>;
}

interface RankedUsageWindow {
  win: UsageWindowView;
  start: number;
  minutes: number;
  origIndex: number;
}

const POOL_LABEL_SEPARATOR = ' · ';
const SESSION_WINDOW_MINUTES = 300;
const WEEKLY_WINDOW_MINUTES = 10_080;

function parseUsageWindowMinutes(suffix: string): number {
  const clean = suffix.trim().toLowerCase();
  if (!clean) {
    return 0;
  }
  const sessionLabel = t('accounts.screen.sessionWindow').trim().toLowerCase();
  if (sessionLabel && clean === sessionLabel) {
    return SESSION_WINDOW_MINUTES;
  }
  const weeklyLabel = t('accounts.screen.weeklyWindow').trim().toLowerCase();
  if (weeklyLabel && clean === weeklyLabel) {
    return WEEKLY_WINDOW_MINUTES;
  }
  if (clean === 'wk' || clean === 'weekly' || clean === '周') {
    return WEEKLY_WINDOW_MINUTES;
  }
  const minMatch = /^(\d+)\s*(m|min|mins|分钟)$/.exec(clean);
  if (minMatch) {
    return Number(minMatch[1]);
  }
  const hrMatch = /^(\d+)\s*(h|hr|hrs|小时)$/.exec(clean);
  if (hrMatch) {
    return Number(hrMatch[1]) * 60;
  }
  const dayMatch = /^(\d+)\s*(d|day|days|天)$/.exec(clean);
  if (dayMatch) {
    return Number(dayMatch[1]) * 1440;
  }
  const weekMatch = /^(\d+)\s*(w|wk|week|weeks|周)$/.exec(clean);
  if (weekMatch) {
    return Number(weekMatch[1]) * WEEKLY_WINDOW_MINUTES;
  }
  const monthMatch = /^(\d+)\s*(mo|month|months|月)$/.exec(clean);
  if (monthMatch) {
    return Number(monthMatch[1]) * 43_200;
  }
  return 0;
}

// Shortest window first; unknown length (0) sorts last.
function compareUsageWindowMinutes(a: number, b: number): number {
  if (a === b) {
    return 0;
  }
  if (a === 0) {
    return 1;
  }
  if (b === 0) {
    return -1;
  }
  return a - b;
}

function normalizeUsageCardWindows(card: UsageCardView): UsageWindowView[] {
  const hasUsageData =
    card.windows.some((win: UsageWindowView) => win.usedPercent >= 0) ||
    card.balances.length > 0 ||
    card.balanceNotice.length > 0;
  const visible = hasUsageData
    ? card.windows.filter((win: UsageWindowView) => win.usedPercent >= 0)
    : card.windows.slice();

  let hasGroupedPool = false;
  for (let i = 0; i < visible.length; i++) {
    const win = visible[i];
    if (win.key.startsWith('bucket:') && win.label.lastIndexOf(POOL_LABEL_SEPARATOR) > 0) {
      hasGroupedPool = true;
      break;
    }
  }
  if (!hasGroupedPool) {
    return visible;
  }

  const poolStart = new Map<string, number>();
  const ranked: RankedUsageWindow[] = [];
  for (let i = 0; i < visible.length; i++) {
    const win = visible[i];
    const sepIdx = win.key.startsWith('bucket:') ? win.label.lastIndexOf(POOL_LABEL_SEPARATOR) : -1;
    if (sepIdx > 0) {
      const poolName = win.label.slice(0, sepIdx);
      const suffix = win.label.slice(sepIdx + POOL_LABEL_SEPARATOR.length);
      const existingStart = poolStart.get(poolName);
      const start = existingStart !== undefined ? existingStart : i;
      if (existingStart === undefined) {
        poolStart.set(poolName, start);
      }
      ranked.push({
        win: win,
        start: start,
        minutes: parseUsageWindowMinutes(suffix),
        origIndex: i
      });
    } else {
      ranked.push({
        win: win,
        start: i,
        minutes: 0,
        origIndex: i
      });
    }
  }

  ranked.sort((a: RankedUsageWindow, b: RankedUsageWindow) => {
    if (a.start !== b.start) {
      return a.start - b.start;
    }
    const cmp = compareUsageWindowMinutes(a.minutes, b.minutes);
    return cmp !== 0 ? cmp : a.origIndex - b.origIndex;
  });

  const ordered: UsageWindowView[] = [];
  for (let i = 0; i < ranked.length; i++) {
    ordered.push(ranked[i].win);
  }
  return ordered;
}

function normalizeUsageSections(sections: UsageSectionView[]): UsageSectionView[] {
  return sections.map((section: UsageSectionView): UsageSectionView => ({
    id: section.id,
    title: section.title,
    updatedLabel: section.updatedLabel,
    cards: section.cards.map((card: UsageCardView): UsageCardView => ({
      key: card.key,
      provider: card.provider,
      accountId: card.accountId,
      title: card.title,
      subtitle: card.subtitle,
      managedProvider: card.managedProvider,
      active: card.active,
      fetching: card.fetching,
      metered: card.metered,
      windows: normalizeUsageCardWindows(card),
      balances: card.balances,
      balanceNotice: card.balanceNotice,
      balanceWarning: card.balanceWarning,
      statusLabel: card.statusLabel,
      statusMessage: card.statusMessage
    }))
  }));
}

@ObservedV2
export class UsageStore {
  @Trace selectedHostId: string = '';
  @Trace displayMode: UsageDisplayMode = 'used';
  @Trace loadingHostId: string = '';
  @Trace refreshingHostId: string = '';
  @Trace revision: number = 0;

  private readonly settingsState: SettingsState;
  private readonly catalogStore: CatalogStore;
  private readonly bridge: StoreBridge;
  private service: HostConnectionService | null = null;
  @Trace private snapshotsByHost: Map<string, object> = new Map();
  private readonly rosterRevByHost: Map<string, number> = new Map();
  @Trace private statsByHost: Map<string, HomeStatsRowView> = new Map();
  @Trace private errorsByHost: Map<string, string> = new Map();
  private readonly subscriptionIds: Map<string, string> = new Map();
  private readonly statsInFlight: Set<string> = new Set();
  private demoShowcaseActive: boolean = false;
  private realBackup: RealUsageBackup | null = null;

  constructor(settingsState: SettingsState, catalogStore: CatalogStore, bridge: StoreBridge) {
    this.settingsState = settingsState;
    this.catalogStore = catalogStore;
    this.bridge = bridge;
  }

  applyDemoShowcase(snapshotsByHost: Map<string, object>, statsByHost: Map<string, object>): void {
    if (!isDemoModeEffective(this.settingsState.demoModeEnabled)) {
      return;
    }
    if (!this.demoShowcaseActive) {
      const snapCopy: Map<string, object> = new Map();
      this.snapshotsByHost.forEach((v: object, k: string) => snapCopy.set(k, v));
      const revCopy: Map<string, number> = new Map();
      this.rosterRevByHost.forEach((v: number, k: string) => revCopy.set(k, v));
      const statsCopy: Map<string, HomeStatsRowView> = new Map();
      this.statsByHost.forEach((v: HomeStatsRowView, k: string) => statsCopy.set(k, v));
      const errCopy: Map<string, string> = new Map();
      this.errorsByHost.forEach((v: string, k: string) => errCopy.set(k, v));
      this.realBackup = {
        selectedHostId: this.selectedHostId,
        snapshotsByHost: snapCopy,
        rosterRevByHost: revCopy,
        statsByHost: statsCopy,
        errorsByHost: errCopy
      };
      this.demoShowcaseActive = true;
    }
    const nextSnaps: Map<string, object> = new Map();
    snapshotsByHost.forEach((v: object, k: string) => nextSnaps.set(k, v));
    this.snapshotsByHost = nextSnaps;

    const nextStats: Map<string, HomeStatsRowView> = new Map();
    statsByHost.forEach((v: object, k: string) => {
      nextStats.set(k, v as HomeStatsRowView);
    });
    this.statsByHost = nextStats;
    this.errorsByHost = new Map();
    this.loadingHostId = '';
    this.refreshingHostId = '';
    const firstHost = this.catalogStore.hosts[0]?.id ?? '';
    if (firstHost) {
      this.selectedHostId = firstHost;
    }
    this.bump();
  }

  restoreFromDemoShowcase(): void {
    const backup = this.realBackup;
    this.demoShowcaseActive = false;
    this.realBackup = null;
    if (backup) {
      this.selectedHostId = backup.selectedHostId;
      this.snapshotsByHost = backup.snapshotsByHost;
      this.rosterRevByHost.clear();
      backup.rosterRevByHost.forEach((v: number, k: string) => this.rosterRevByHost.set(k, v));
      this.statsByHost = backup.statsByHost;
      this.errorsByHost = backup.errorsByHost;
    } else {
      this.selectedHostId = '';
      this.snapshotsByHost = new Map();
      this.rosterRevByHost.clear();
      this.statsByHost = new Map();
      this.errorsByHost = new Map();
    }
    this.loadingHostId = '';
    this.refreshingHostId = '';
    this.bump();
  }

  attachRuntime(service: HostConnectionService): void {
    this.service = service;
  }

  resolveActiveHostId(): string {
    const hosts = this.catalogStore.hosts;
    if (hosts.length === 0) {
      return '';
    }
    if (this.selectedHostId && hosts.some((host: PairedHost) => host.id === this.selectedHostId)) {
      return this.selectedHostId;
    }
    for (const host of hosts) {
      if (this.catalogStore.connectedIds.includes(host.id)) {
        return host.id;
      }
    }
    return hosts[0].id;
  }

  selectHost(hostId: string): void {
    if (!hostId || hostId === this.selectedHostId) {
      return;
    }
    this.selectedHostId = hostId;
    this.ensureHostUsage(hostId);
    this.bump();
  }

  setDisplayMode(mode: UsageDisplayMode): void {
    if (this.displayMode === mode) {
      return;
    }
    this.displayMode = mode;
    this.bump();
  }

  hasSnapshot(hostId: string): boolean {
    return !!hostId && this.snapshotsByHost.has(hostId);
  }

  getHostError(hostId: string): string {
    return hostId ? (this.errorsByHost.get(hostId) ?? '') : '';
  }

  isHostLoading(hostId: string): boolean {
    return !!hostId && this.loadingHostId === hostId && !this.snapshotsByHost.has(hostId);
  }

  isHostRefreshing(hostId: string): boolean {
    return !!hostId && this.refreshingHostId === hostId;
  }

  getSections(hostId: string, now: number): UsageSectionView[] {
    const snapshot = hostId ? this.snapshotsByHost.get(hostId) : undefined;
    if (!snapshot) {
      return [];
    }
    return normalizeUsageSections(projectHomeUsageSections(snapshot, now, this.displayMode));
  }

  getStatsSummary(): HomeStatsSummaryView | null {
    const rows: HomeStatsRowView[] = [];
    for (const host of this.catalogStore.hosts) {
      const row = this.statsByHost.get(host.id);
      if (row) {
        rows.push(row);
      }
    }
    return aggregateHomeStats(rows);
  }

  ensureActiveUsage(): void {
    const hostId = this.resolveActiveHostId();
    if (hostId && !this.selectedHostId) {
      this.selectedHostId = hostId;
    }
    if (hostId) {
      this.ensureHostUsage(hostId);
    }
    this.refreshConnectedStats();
  }

  ensureHostUsage(hostId: string): void {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return;
    }
    if (!this.service || !hostId || !this.catalogStore.connectedIds.includes(hostId)) {
      return;
    }
    if (!this.subscriptionIds.has(hostId)) {
      this.subscribeHostAccounts(hostId);
    }
    if (!this.statsByHost.has(hostId)) {
      void this.loadHostStats(hostId);
    }
  }

  async refreshUsage(hostId?: string): Promise<void> {
    const targetHostId = hostId || this.resolveActiveHostId();
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(targetHostId)) {
      this.bump();
      return;
    }
    if (!this.service || !targetHostId) {
      return;
    }
    if (!this.catalogStore.connectedIds.includes(targetHostId)) {
      return;
    }
    if (this.refreshingHostId === targetHostId) {
      return;
    }
    this.refreshingHostId = targetHostId;
    this.errorsByHost.delete(targetHostId);
    this.bump();
    try {
      this.ensureHostUsage(targetHostId);
      const snapshot = this.snapshotsByHost.get(targetHostId) ?? null;
      const params: AccountsRefreshParams = {
        refreshUsage: true,
        displayedAccounts: displayedUsageProvidersForRefresh(snapshot)
      };
      const reply = await this.service.client(targetHostId).request('accounts.list', params);
      const parsed = parseAccountsSnapshotFromReply(readResult(reply));
      if (parsed.ok && parsed.snapshot) {
        this.snapshotsByHost.set(targetHostId, parsed.snapshot);
        if (parsed.rosterRevision >= 0) {
          this.rosterRevByHost.set(targetHostId, parsed.rosterRevision);
        }
        this.errorsByHost.delete(targetHostId);
      }
      await Promise.allSettled(
        this.catalogStore.connectedIds.map((id: string) => this.loadHostStats(id))
      );
    } catch (error) {
      hilog.warn(0x0001, 'OrcaUsage', 'refreshUsage failed host=%{public}s err=%{public}s',
        targetHostId, (error as Error).message);
      if (!this.snapshotsByHost.has(targetHostId)) {
        this.errorsByHost.set(targetHostId, (error as Error).message || t('accounts.screen.invalidSnapshot'));
      }
    } finally {
      if (this.refreshingHostId === targetHostId) {
        this.refreshingHostId = '';
      }
      this.bump();
    }
  }

  onHostConnected(hostId: string, isUsageTabActive: boolean): void {
    if (!hostId) {
      return;
    }
    this.errorsByHost.delete(hostId);
    const activeHostId = this.resolveActiveHostId();
    if (isUsageTabActive || activeHostId === hostId) {
      this.ensureHostUsage(hostId);
    }
    void this.loadHostStats(hostId);
  }

  onHostDisconnected(hostId: string): void {
    this.unsubscribeHost(hostId);
    if (this.loadingHostId === hostId) {
      this.loadingHostId = '';
    }
    if (this.refreshingHostId === hostId) {
      this.refreshingHostId = '';
    }
    this.bump();
  }

  onHostRemoved(hostId: string): void {
    this.unsubscribeHost(hostId);
    this.snapshotsByHost.delete(hostId);
    this.rosterRevByHost.delete(hostId);
    this.statsByHost.delete(hostId);
    this.errorsByHost.delete(hostId);
    if (this.selectedHostId === hostId) {
      this.selectedHostId = '';
    }
    this.bump();
  }

  dispose(): void {
    const ids: string[] = [];
    this.subscriptionIds.forEach((_subId: string, hostId: string) => {
      ids.push(hostId);
    });
    for (const hostId of ids) {
      this.unsubscribeHost(hostId);
    }
    this.subscriptionIds.clear();
  }

  private subscribeHostAccounts(hostId: string): void {
    if (!this.service) {
      return;
    }
    this.unsubscribeHost(hostId);
    if (!this.snapshotsByHost.has(hostId)) {
      this.loadingHostId = hostId;
      this.bump();
    }
    try {
      const client = this.service.client(hostId);
      const emptyParams: Record<string, Object> = {};
      let subId = '';
      subId = client.subscribe('accounts.subscribe', emptyParams, (event: Record<string, Object>) => {
        const currentSnapshot = this.snapshotsByHost.get(hostId) ?? null;
        const currentRev = this.rosterRevByHost.get(hostId) ?? -1;
        const result = applyAccountsUsageStreamEvent(currentSnapshot, currentRev, event);
        if (result.kind === 'snapshot' && result.snapshot) {
          this.snapshotsByHost.set(hostId, result.snapshot);
          this.rosterRevByHost.set(hostId, result.rosterRevision);
          this.errorsByHost.delete(hostId);
          if (this.loadingHostId === hostId) {
            this.loadingHostId = '';
          }
          this.bump();
          return;
        }
        if (result.kind === 'invalid') {
          this.errorsByHost.set(hostId, t('accounts.screen.invalidSnapshot'));
          if (this.loadingHostId === hostId) {
            this.loadingHostId = '';
          }
          this.bump();
          return;
        }
        if (result.kind === 'error') {
          if (this.subscriptionIds.get(hostId) === subId) {
            this.subscriptionIds.delete(hostId);
          }
          void this.fallbackFetchAccounts(hostId);
        }
      });
      this.subscriptionIds.set(hostId, subId);
    } catch (error) {
      hilog.warn(0x0001, 'OrcaUsage', 'accounts.subscribe failed host=%{public}s err=%{public}s',
        hostId, (error as Error).message);
      void this.fallbackFetchAccounts(hostId);
    }
  }

  private async fallbackFetchAccounts(hostId: string): Promise<void> {
    if (!this.service || !this.catalogStore.connectedIds.includes(hostId)) {
      if (this.loadingHostId === hostId) {
        this.loadingHostId = '';
        this.bump();
      }
      return;
    }
    try {
      const reply = await this.service.client(hostId).request('accounts.list');
      const parsed = parseAccountsSnapshotFromReply(readResult(reply));
      if (parsed.ok && parsed.snapshot) {
        this.snapshotsByHost.set(hostId, parsed.snapshot);
        this.rosterRevByHost.set(hostId, parsed.rosterRevision);
        this.errorsByHost.delete(hostId);
      } else {
        this.errorsByHost.set(hostId, t('accounts.screen.invalidSnapshot'));
      }
    } catch (error) {
      hilog.warn(0x0001, 'OrcaUsage', 'accounts.list fallback failed host=%{public}s err=%{public}s',
        hostId, (error as Error).message);
      if (!this.snapshotsByHost.has(hostId)) {
        this.errorsByHost.set(hostId, (error as Error).message || t('accounts.screen.invalidSnapshot'));
      }
    } finally {
      if (this.loadingHostId === hostId) {
        this.loadingHostId = '';
      }
      this.bump();
    }
  }

  private refreshConnectedStats(): void {
    for (const hostId of this.catalogStore.connectedIds) {
      void this.loadHostStats(hostId);
    }
  }

  private async loadHostStats(hostId: string): Promise<void> {
    if (isDemoModeEffective(this.settingsState.demoModeEnabled) && isDemoShowcaseHostId(hostId)) {
      return;
    }
    if (!this.service || !this.catalogStore.connectedIds.includes(hostId) || this.statsInFlight.has(hostId)) {
      return;
    }
    this.statsInFlight.add(hostId);
    try {
      const reply = await this.service.client(hostId).request('stats.summary');
      const row = parseHomeStatsRow(readResult(reply));
      this.statsByHost.set(hostId, row);
      this.bump();
    } catch {
      // Optional decorative totals; leave existing stats untouched on error.
    } finally {
      this.statsInFlight.delete(hostId);
    }
  }

  private unsubscribeHost(hostId: string): void {
    const subId = this.subscriptionIds.get(hostId);
    if (!subId) {
      return;
    }
    this.subscriptionIds.delete(hostId);
    if (!this.service) {
      return;
    }
    try {
      void this.service.client(hostId).unsubscribe(subId).catch(() => {});
    } catch {
      // Ignore unsubscribe errors when client is already closed.
    }
  }

  private bump(): void {
    this.revision++;
    this.bridge.notify('home');
  }
}

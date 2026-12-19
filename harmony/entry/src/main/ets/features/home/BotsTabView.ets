import { SymbolGlyphModifier } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { compareActivityRows } from '../../application/activity-ranking';
import {
  formatBotCountBadge,
  matchesBotSearchText,
  normalizeBotSearchQuery
} from '../../application/bot-management-service';
import {
  BotGroupRecord,
  formatGroupLatestPreview
} from '../../application/bot-group-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore, BotComputerGroup } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaContextMenuOptions } from '../../ui/OrcaMotion';
import { OrcaSkeletonCard } from '../../ui/OrcaPrimitives';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  contentMaxWidth,
  floatingTabBottomClearance,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';
import { EmptyStateView, SectionHeaderView } from '../../ui/StatusViews';
import { BotRowCard } from '../bots/BotRowCard';
import { BotGroupSettingsSheet } from '../bots/BotGroupSettingsSheet';
import { HOME_TAB_BOTS } from './HomeTabConfig';
import {
  HomeTabControlStrip,
  resolveSelectedHostName
} from './HomeTabControlStrip';

function botRowRenderKey(hostId: string, connected: boolean, row: HomeRow, idx: number): string {
  const idPart = row.botId || `${row.workspace}:${row.pane}`;
  return `bot:${hostId}:${idPart}:${idx}:${connected ? 1 : 0}:${row.paused ? 1 : 0}:${row.state ?? ''}:${row.dot ?? ''}:${row.unread ? 1 : 0}:${row.needsYou ?? 0}:${row.mascot ?? ''}:${row.avatarVersion ?? ''}:${row.avatarUri ? 1 : 0}:${row.detail.length}:${row.title}`;
}

function filterBotsForHost(rawBots: HomeRow[], displayHost: string, store: AppStore): HomeRow[] {
  const words = normalizeBotSearchQuery(store.catalogStore.botQuery);
  const filter = store.catalogStore.botsFilter;
  const demoFiltered = store.catalogStore.filterHomeRowsForDemo(rawBots);
  return demoFiltered.filter((row: HomeRow) => {
    if (filter === 'needs-you' && (row.needsYou ?? 0) <= 0) {
      return false;
    }
    if (filter === 'active' && row.paused) {
      return false;
    }
    if (filter === 'paused' && !row.paused) {
      return false;
    }
    if (!words) {
      return true;
    }
    return matchesBotSearchText(row.title, words) ||
      matchesBotSearchText(displayHost, words) ||
      matchesBotSearchText(row.detail, words) ||
      matchesBotSearchText(row.botAgent ?? '', words);
  });
}

function filterBotGroupsForHost(rawGroups: BotGroupRecord[], displayHost: string, store: AppStore): BotGroupRecord[] {
  const words = normalizeBotSearchQuery(store.catalogStore.botQuery);
  const filter = store.catalogStore.botsFilter;
  if (filter === 'needs-you' || filter === 'paused') {
    return [];
  }
  if (!words) {
    return rawGroups.slice();
  }
  return rawGroups.filter((group: BotGroupRecord) => {
    const preview = group.latest?.text ?? '';
    return matchesBotSearchText(group.name, words) ||
      matchesBotSearchText(displayHost, words) ||
      matchesBotSearchText(preview, words);
  });
}

@ComponentV2
struct BotGroupSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param fallbackHostName: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Event onCreateGroup: (hostId: string) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get isConnected(): boolean {
    return this.store.catalogStore.connectedIds.includes(this.hostId);
  }

  @Computed
  get resolvedHostName(): string {
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === this.hostId);
    if (host) {
      return this.store.displayHostName(host.id, host.name);
    }
    return this.store.displayHostName(this.hostId, this.fallbackHostName);
  }

  @Computed
  get botCount(): number {
    const rawBots = this.store.catalogStore.hostBotsByHost.get(this.hostId) ?? [];
    const botRowsCount = filterBotsForHost(rawBots, this.resolvedHostName, this.store).length;
    const rawGroups = this.store.botGroupStore.groupsForHost(this.hostId);
    const groupRowsCount = filterBotGroupsForHost(rawGroups, this.resolvedHostName, this.store).length;
    return botRowsCount + groupRowsCount;
  }

  @Computed
  get canCreateGroup(): boolean {
    if (!this.isConnected || !this.store.botGroupStore.supportsGroups(this.hostId)) {
      return false;
    }
    const rawBots = this.store.catalogStore.hostBotsByHost.get(this.hostId) ?? [];
    return rawBots.some((r: HomeRow) => !!(r.botId ?? ''));
  }

  build() {
    if (this.store.catalogStore.catalogHost === '' || !this.isConnected || this.canCreateGroup) {
      Column() {
        Column() {
          SectionHeaderView({
            title: this.isConnected
              ? this.resolvedHostName
              : `${this.resolvedHostName} · ${t('home.harmony.offline')}`,
            countText: formatBotCountBadge(this.botCount),
            actionLabel: this.canCreateGroup ? t('bots.groups.newGroup') : '',
            onAction: () => {
              if (this.canCreateGroup) {
                this.onCreateGroup(this.hostId);
              }
            }
          })
        }
        .width('100%')
        .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
  }
}

@ComponentV2
struct BotHostCardList {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param fallbackHostName: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Param focusedIndex: number = -1;
  @Param flatBotRows: HomeRow[] = [];
  @Param duplicateBotTitleSet: Set<string> = new Set();
  @Event onOpenBotRow: (row: HomeRow) => void = () => {};
  @Event onOpenBotDetail: (hostId: string, botId: string) => void = () => {};
  @Event onOpenBotGroup: (group: BotGroupRecord) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get isConnected(): boolean {
    return this.store.catalogStore.connectedIds.includes(this.hostId);
  }

  @Computed
  get resolvedHostName(): string {
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === this.hostId);
    if (host) {
      return this.store.displayHostName(host.id, host.name);
    }
    return this.store.displayHostName(this.hostId, this.fallbackHostName);
  }

  @Computed
  get bots(): HomeRow[] {
    const rawBots = this.store.catalogStore.hostBotsByHost.get(this.hostId) ?? [];
    const filtered = filterBotsForHost(rawBots, this.resolvedHostName, this.store);
    filtered.sort((a: HomeRow, b: HomeRow) => compareActivityRows(a, b, true));
    return filtered;
  }

  @Computed
  get groups(): BotGroupRecord[] {
    const rawGroups = this.store.botGroupStore.groupsForHost(this.hostId);
    return filterBotGroupsForHost(rawGroups, this.resolvedHostName, this.store);
  }

  private groupMemberCountText(group: BotGroupRecord): string {
    const count = group.members.length + group.remoteMembers.length;
    const p: I18nParams = {};
    p['count'] = count;
    return t(count === 1 ? 'bots.groups.memberAgents_one' : 'bots.groups.memberAgents_other', p);
  }

  private activeBotId(): string {
    return this.store.activeBotRow?.botId ?? this.store.activeBotId ?? '';
  }

  private activeBotHostId(): string {
    return this.store.activeBotRow?.hostId ?? this.store.activeBotHostId ?? '';
  }

  private isBotRowSelected(row: HomeRow): boolean {
    const curBotId = this.activeBotId();
    if (!curBotId || !row.botId || row.botId !== curBotId) {
      return false;
    }
    const curHostId = this.activeBotHostId();
    if (curHostId && row.hostId && row.hostId !== curHostId) {
      return false;
    }
    return true;
  }

  private isBotRowFocused(row: HomeRow): boolean {
    if (this.focusedIndex < 0 || this.focusedIndex >= this.flatBotRows.length) {
      return false;
    }
    const target = this.flatBotRows[this.focusedIndex];
    return target === row || (!!row.botId && target.botId === row.botId && target.hostId === row.hostId);
  }

  @Builder
  private botRowContextMenu(row: HomeRow) {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.CHAT)
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: t('home.harmony.openChat')
      })
        .onClick(() => this.onOpenBotRow(row))

      if (row.hostId && row.botId) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(
            row.paused ? $r('sys.symbol.play_circle') : $r('sys.symbol.pause')
          )
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_foreground')]),
          content: row.paused ? t('home.harmony.resumeBot') : t('home.harmony.pauseBot')
        })
          .enabled(!this.store.botDetailStore.botActionBusy)
          .onClick(() => {
            void this.store.updateBotSettings(row.hostId!, row.botId!, { paused: !row.paused });
          })

        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.ITEMS)
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_foreground')]),
          content: t('home.harmony.viewBotDetails')
        })
          .onClick(() => this.onOpenBotDetail(row.hostId!, row.botId!))
      }
    }
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      if (this.groups.length > 0) {
        Column() {
          ForEach(
            this.groups,
            (group: BotGroupRecord, idx: number) => {
              Column() {
                if (idx > 0) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                }
                Row({ space: OrcaSpacing.MD }) {
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph(OrcaIcons.CHAT)
                      .fontSize(OrcaIconSize.MD)
                      .fontColor([$r('app.color.orca_blue')])
                  }
                  .width(32)
                  .height(32)
                  .borderRadius(OrcaRadius.PILL)
                  .backgroundColor($r('app.color.orca_composer_control'))

                  Column({ space: 3 }) {
                    Row({ space: OrcaSpacing.XS }) {
                      Text(group.name)
                        .layoutWeight(1)
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .lineHeight($r('app.float.orca_rowtitle_line'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.isConnected ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.groupMemberCountText(group))
                        .fontSize($r('app.float.orca_meta_size'))
                        .lineHeight($r('app.float.orca_meta_line'))
                        .fontColor($r('app.color.orca_text_tertiary'))
                        .maxLines(1)
                    }
                    .width('100%')

                    if (formatGroupLatestPreview(group, t('bots.groups.you')).length > 0) {
                      Text(formatGroupLatestPreview(group, t('bots.groups.you')))
                        .width('100%')
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .lineHeight($r('app.float.orca_rowsubtitle_line'))
                        .fontColor($r('app.color.orca_muted'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  SymbolGlyph(OrcaIcons.CHEVRON_RIGHT)
                    .fontSize(OrcaIconSize.SM)
                    .fontColor([$r('app.color.orca_text_tertiary')])
                }
                .width('100%')
                .constraintSize({ minHeight: 54 })
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                .alignItems(VerticalAlign.Center)
                .stateStyles({
                  normal: { .backgroundColor(Color.Transparent) },
                  pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                })
                .onClick(() => this.onOpenBotGroup(group))
              }
              .width('100%')
            },
            (group: BotGroupRecord, idx: number) => `bot-group-row:${this.hostId}:${group.executionHostId}:${group.id}:${idx}:${group.latest?.at ?? 0}`
          )
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_card'))
        .borderRadius(OrcaRadius.CARD)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clip(true)
      }

      if (this.bots.length > 0) {
        Column() {
          ForEach(
            this.bots,
            (row: HomeRow, idx: number) => {
              Column() {
                if (idx > 0) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 56 })
                }
                BotRowCard({
                  row: row,
                  showComputerSubtitle: !this.store.catalogStore.catalogHost && this.duplicateBotTitleSet.has(row.title.trim().normalize('NFC').toLowerCase()),
                  computerSubtitleOverride: this.resolvedHostName,
                  first: idx === 0,
                  last: idx === this.bots.length - 1,
                  embedded: true,
                  dimmed: !this.isConnected,
                  useHostOffline: true,
                  hostOffline: !this.isConnected,
                  isSelected: this.isBotRowSelected(row) || this.isBotRowFocused(row),
                  breakpoint: this.effectiveBreakpoint(),
                  onSelect: () => this.onOpenBotRow(row)
                })
                  .bindContextMenu(this.botRowContextMenu(row), ResponseType.LongPress, orcaContextMenuOptions())
              }
              .width('100%')
            },
            (row: HomeRow, idx: number) => botRowRenderKey(this.hostId, this.isConnected, row, idx)
          )
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_card'))
        .borderRadius(OrcaRadius.CARD)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clip(true)
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
  }
}

@ComponentV2
export struct BotsTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Event onOpenSession: () => void = () => {};

  @Local private refreshing: boolean = false;
  private refreshInFlight: boolean = false;
  @Local private focusedIndex: number = -1;
  @Local private showCreateGroupSheet: boolean = false;
  @Local private createGroupHostId: string = '';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private async handleRefresh(): Promise<void> {
    if (this.refreshInFlight) {
      return;
    }
    this.refreshInFlight = true;
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
    } finally {
      this.refreshInFlight = false;
      this.refreshing = false;
    }
  }

  @Computed
  get botsFilterCount(): number {
    return this.store.activeBotsFilterCount();
  }

  @Computed
  get botGroups(): BotComputerGroup[] {
    const catalogHost = this.store.catalogStore.catalogHost;
    const targetHosts = catalogHost
      ? this.store.catalogStore.hosts.filter((h: PairedHost) => h.id === catalogHost)
      : this.store.catalogStore.hosts;
    const groups: BotComputerGroup[] = [];
    for (const host of targetHosts) {
      const rawBots = this.store.catalogStore.hostBotsByHost.get(host.id) ?? [];
      const displayHost = this.store.displayHostName(host.id, host.name);
      const filtered = filterBotsForHost(rawBots, displayHost, this.store);
      const rawGroups = this.store.botGroupStore.groupsForHost(host.id);
      const filteredGroups = filterBotGroupsForHost(rawGroups, displayHost, this.store);
      if (filtered.length > 0 || filteredGroups.length > 0) {
        filtered.sort((a: HomeRow, b: HomeRow) => compareActivityRows(a, b, true));
        groups.push({
          hostId: host.id,
          hostName: displayHost,
          connected: this.store.catalogStore.connectedIds.includes(host.id),
          offlineSince: this.store.catalogStore.hostOfflineSince.get(host.id) ?? 0,
          bots: filtered
        });
      }
    }
    return groups;
  }

  @Computed
  get duplicateBotTitleSet(): Set<string> {
    const rows = this.store.botsCatalog();
    const counts: Map<string, number> = new Map();
    for (const row of rows) {
      const key = row.title.trim().normalize('NFC').toLowerCase();
      if (!key) {
        continue;
      }
      counts.set(key, (counts.get(key) ?? 0) + 1);
    }
    const dupes: Set<string> = new Set();
    counts.forEach((count: number, key: string) => {
      if (count > 1) {
        dupes.add(key);
      }
    });
    return dupes;
  }

  @Computed
  get flatBotRows(): HomeRow[] {
    const flat: HomeRow[] = [];
    for (const group of this.botGroups) {
      for (const row of group.bots) {
        flat.push(row);
      }
    }
    return flat;
  }

  private handleListKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    const flat = this.flatBotRows;
    if (flat.length === 0) {
      return;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      const next = this.focusedIndex < 0 ? 0 : Math.min(flat.length - 1, this.focusedIndex + 1);
      this.focusedIndex = next;
      const groupIdx = this.groupIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      const next = this.focusedIndex <= 0 ? 0 : this.focusedIndex - 1;
      this.focusedIndex = next;
      const groupIdx = this.groupIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER) {
      const targetIdx = this.focusedIndex >= 0 && this.focusedIndex < flat.length ? this.focusedIndex : 0;
      this.openBotRow(flat[targetIdx]);
    }
  }

  private groupIndexForFlatIndex(flatIdx: number): number {
    let offset = 0;
    const groups = this.botGroups;
    for (let i = 0; i < groups.length; i++) {
      const nextOffset = offset + groups[i].bots.length;
      if (flatIdx < nextOffset) {
        return i;
      }
      offset = nextOffset;
    }
    return -1;
  }

  private openBotRow(row: HomeRow): void {
    const hostId = row.hostId || this.store.catalogStore.catalogHost || this.store.catalogStore.connectedIds[0] || this.store.catalogStore.hosts[0]?.id || '';
    this.store.kits?.haptics.impact('selection');
    if (hostId && row.botId) {
      this.store.activeBotHostId = hostId;
      this.store.activeBotId = row.botId;
      this.store.activeBotRow = row;
      void this.store.loadBotDetail(hostId, row.botId);
    }
    void this.store.openCatalogRow(row);
    this.onOpenSession();
  }

  private openBotDetail(hostId: string, botId: string): void {
    this.store.kits?.haptics.impact('selection');
    void this.store.openBotDetail(hostId, botId);
    this.store.openRoute({ kind: 'bot-detail', hostId: hostId, botId: botId });
  }

  private openBotGroup(group: BotGroupRecord): void {
    this.store.kits?.haptics.impact('selection');
    this.store.openRoute({
      kind: 'bot-group',
      hostId: group.hostId,
      groupId: group.id,
      executionHostId: group.executionHostId
    });
  }

  @Builder
  private botGroupHeader(hostId: string, hostName: string) {
    BotGroupSectionHeader({
      store: this.store,
      hostId: hostId,
      fallbackHostName: hostName,
      fallbackBreakpoint: this.breakpoint,
      onCreateGroup: (targetHostId: string) => {
        this.createGroupHostId = targetHostId;
        this.showCreateGroupSheet = true;
      }
    })
  }

  @Builder
  private createGroupSheetBuilder() {
    BotGroupSettingsSheet({
      store: this.store,
      mode: 'create',
      hostId: this.createGroupHostId,
      onClose: () => {
        this.showCreateGroupSheet = false;
      },
      onSaved: (created: BotGroupRecord | null) => {
        if (created) {
          this.openBotGroup(created);
        }
      }
    })
  }

  build() {
    Column() {
      HomeTabControlStrip({
        store: this.store,
        hostCount: this.store.catalogStore.hosts.length,
        connectedCount: this.store.catalogStore.connectedIds.length,
        catalogHost: this.store.catalogStore.catalogHost,
        selectedHostName: resolveSelectedHostName(this.store.catalogStore.hosts, this.store.catalogStore.catalogHost),
        onRetry: () => void this.handleRefresh()
      })

      if (this.store.catalogStore.hosts.length === 0) {
        Column() {
          EmptyStateView({
            icon: $r('app.media.orca_laptop'),
            title: this.store.emptyTitle(HOME_TAB_BOTS),
            subtitle: t('home.emptyState.openSettingsMobile')
          })
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, bottom: 84 })
      } else {
        Refresh({ refreshing: this.refreshing!! }) {
          List({ scroller: this.listScroller }) {
            if (this.store.catalogStore.catalogLoading && this.botGroups.length === 0) {
              ListItem() {
                Column({ space: OrcaSpacing.MD }) {
                  OrcaSkeletonCard({ rowCount: 4 })
                }
                .width('100%')
                .padding({
                  left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
                  right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
                  top: OrcaSpacing.MD
                })
              }
            } else if (this.botGroups.length === 0) {
              ListItem() {
                EmptyStateView({
                  title: this.store.emptyTitle(HOME_TAB_BOTS),
                  subtitle: t('home.harmony.pullToRefreshBot'),
                  actionLabel: (!!this.store.catalogStore.botQuery.trim() || this.botsFilterCount > 0)
                    ? t('home.bots.clearSearchAndFilters')
                    : '',
                  onAction: () => {
                    this.store.setBotQuery('');
                    this.store.setBotsFilter('all');
                    if (this.store.catalogStore.catalogHost) {
                      this.store.selectDevice('');
                    }
                  }
                })
              }
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
            } else {
              ForEach(
                this.botGroups,
                (group: BotComputerGroup) => {
                  ListItemGroup({
                    header: this.botGroupHeader(group.hostId, group.hostName)
                  }) {
                    ListItem() {
                      BotHostCardList({
                        store: this.store,
                        hostId: group.hostId,
                        fallbackHostName: group.hostName,
                        fallbackBreakpoint: this.breakpoint,
                        focusedIndex: this.focusedIndex,
                        flatBotRows: this.flatBotRows,
                        duplicateBotTitleSet: this.duplicateBotTitleSet,
                        onOpenBotRow: (row: HomeRow) => this.openBotRow(row),
                        onOpenBotDetail: (hostId: string, botId: string) => this.openBotDetail(hostId, botId),
                        onOpenBotGroup: (group: BotGroupRecord) => this.openBotGroup(group)
                      })
                    }
                    .width('100%')
                  }
                },
                (group: BotComputerGroup) => `bot-group:${group.hostId}:${group.connected ? 1 : 0}:${this.store.catalogStore.catalogHost === '' ? 1 : 0}`
              )
            }
          }
          .cachedCount(6)
          .contentEndOffset(floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) + 48)
          .alignListItem(ListItemAlign.Center)
          .chainAnimation(true)
          .width('100%')
          .height('100%')
          .padding({
            left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
            right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane)
          })
          .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .fadingEdge(true)
          .edgeEffect(EdgeEffect.Spring)
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
          .focusable(true)
          .onKeyEvent((event: KeyEvent) => this.handleListKeyEvent(event))
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => void this.handleRefresh())
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .bindSheet(
      this.showCreateGroupSheet!!,
      this.createGroupSheetBuilder(),
      orcaSheetOptions(this.effectiveBreakpoint(), SheetSize.LARGE)
    )
  }
}

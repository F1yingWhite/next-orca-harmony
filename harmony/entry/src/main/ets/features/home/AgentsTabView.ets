import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import {
  activityRowPriority,
  isWorkingActivityRow,
  sanitizeActivityDetail
} from '../../application/activity-ranking';
import { RelayedServerTooLargeEntry } from '../../application/host-relay-servers-service';
import { t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import { HomeRow } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight, orcaStatusGlow } from '../../ui/OrcaImmersiveLight';
import { OrcaMotion, orcaContextMenuOptions } from '../../ui/OrcaMotion';
import { OrcaSkeletonCard } from '../../ui/OrcaPrimitives';
import { OrcaActivityPill, normalizeOrcaLiveState } from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  contentMaxWidth,
  floatingTabBottomClearance,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';
import {
  BotAvatarView,
  EmptyStateView,
  OrcaPullRefreshIndicator,
  OrcaPullRefreshState,
  SectionHeaderView,
  StatusDot,
  orcaEmptyRefreshBuilder
} from '../../ui/StatusViews';
import { stripMarkdownPreview } from './FeedActionCard';
import { HOME_TAB_AGENTS } from './HomeTabConfig';
import {
  HomeTabControlStrip,
  resolveSelectedHostName
} from './HomeTabControlStrip';

export interface AgentGroupBucket {
  key: string;
  title: string;
  baseName?: string;
  connected: boolean;
  rows: HomeRow[];
}

function visibleAgentBucketRows(store: AppStore): HomeRow[] {
  const all = store.catalogStore.agentCatalog(store.catalogStore.catalogHost);
  if (store.catalogStore.agentQuery.trim().length > 0 || store.catalogStore.groupBy !== 'status') {
    return all;
  }
  return all.filter((row: HomeRow) => row.group !== 'idle');
}

function agentBucketKeyForRow(row: HomeRow, store: AppStore): string {
  const searching = store.catalogStore.agentQuery.trim().length > 0;
  if (!searching && store.catalogStore.groupBy === 'desktop') {
    return row.hostId || (row.desktopName || 'default');
  }
  if (row.group && row.group.length > 0) {
    return row.group;
  }
  return row.hostId || (row.desktopName || 'default');
}

function resolveAgentStatusBucketTitle(bucketKey: string): string {
  if (bucketKey === 'needs-you') {
    return t('agents.sections.needsYou');
  }
  if (bucketKey === 'failed') {
    return t('common.status.error');
  }
  if (bucketKey === 'working') {
    return t('common.status.working');
  }
  if (bucketKey === 'done') {
    return t('common.status.done');
  }
  if (bucketKey === 'idle') {
    return t('common.status.idle');
  }
  if (bucketKey === 'search') {
    return t('common.search');
  }
  return '';
}

function isAgentRowOffline(store: AppStore, row: HomeRow): boolean {
  if (row.hostId) {
    return !store.catalogStore.connectedIds.includes(row.hostId);
  }
  return row.offline === true;
}

function sortAgentBucketRows(rows: HomeRow[], preserveSectionOrder: boolean): HomeRow[] {
  if (preserveSectionOrder) {
    return rows.slice();
  }
  return rows.slice().sort((a: HomeRow, b: HomeRow) => {
    const pDiff = activityRowPriority(a, false) - activityRowPriority(b, false);
    if (pDiff !== 0) {
      return pDiff;
    }
    return (b.activityAt ?? 0) - (a.activityAt ?? 0);
  });
}

function agentRowRenderKey(prefix: string, store: AppStore, row: HomeRow, idx: number): string {
  const offline = isAgentRowOffline(store, row);
  const state = offline ? 'idle' : (row.state || 'working');
  const stale = row.stale === true ? 1 : 0;
  const unread = !offline && row.unread === true ? 1 : 0;
  const needsYou = offline ? 0 : (row.needsYou ?? 0);
  const clearable = !offline && row.clearable === true ? 1 : 0;
  const workers = row.workers?.length ?? 0;
  return `${prefix}:${agentRowId(row)}:${idx}:${offline ? 1 : 0}:${state}:${stale}:${unread}:${needsYou}:${clearable}:${workers}:${row.title}`;
}

@ComponentV2
struct AgentBucketSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param bucketKey: string = '';
  @Param baseName: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Event onClear: () => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get bucketRows(): HomeRow[] {
    return visibleAgentBucketRows(this.store).filter(
      (row: HomeRow) => agentBucketKeyForRow(row, this.store) === this.bucketKey
    );
  }

  @Computed
  get resolvedTitle(): string {
    const statusTitle = resolveAgentStatusBucketTitle(this.bucketKey);
    if (statusTitle) {
      return statusTitle;
    }
    const candidateHostId = this.bucketKey.startsWith('desktop:')
      ? this.bucketKey.slice('desktop:'.length)
      : this.bucketKey;
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === candidateHostId);
    if (host) {
      const name = this.store.displayHostName(host.id, host.name);
      return this.store.catalogStore.connectedIds.includes(host.id)
        ? name
        : `${name} · ${t('home.harmony.offline')}`;
    }
    if (this.baseName) {
      return this.baseName;
    }
    const groupTitle = this.bucketRows.find((r: HomeRow) => !!r.groupTitle)?.groupTitle ?? '';
    if (groupTitle) {
      return groupTitle;
    }
    const firstHostId = this.bucketRows.find((r: HomeRow) => !!r.hostId)?.hostId ?? '';
    const resolvedBase =
      this.store.displayHostName(firstHostId, this.bucketRows[0]?.desktopName || '') ||
      t('home.harmony.computer');
    const connected = firstHostId
      ? this.store.catalogStore.connectedIds.includes(firstHostId)
      : (this.bucketRows.length === 0 || !this.bucketRows.every((r: HomeRow) => r.offline === true));
    return connected ? resolvedBase : `${resolvedBase} · ${t('home.harmony.offline')}`;
  }

  @Computed
  get hasClearable(): boolean {
    return this.bucketRows.some((r: HomeRow) => r.clearable === true);
  }

  build() {
    Column() {
      Column() {
        SectionHeaderView({
          title: this.resolvedTitle,
          countText: String(this.bucketRows.length),
          actionLabel: this.hasClearable ? t('home.harmony.clear') : '',
          onAction: () => this.onClear()
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }
}

@ComponentV2
struct AgentBucketCardList {
  @Param compact: boolean = false;
  @Param store: AppStore = new AppStore();
  @Param bucketKey: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';
  @Param focusedRowId: string = '';
  @Event onOpenRow: (row: HomeRow) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Computed
  get bucketRows(): HomeRow[] {
    const preserveOrder = this.store.catalogStore.agentQuery.trim().length > 0 ||
      this.store.catalogStore.groupBy !== 'desktop';
    return sortAgentBucketRows(
      visibleAgentBucketRows(this.store).filter(
        (row: HomeRow) => agentBucketKeyForRow(row, this.store) === this.bucketKey
      ),
      preserveOrder
    );
  }

  private hasNeedsYouRow(): boolean {
    const rows = this.bucketRows;
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      if (!isAgentRowOffline(this.store, row) && ((row.needsYou ?? 0) > 0 || row.group === 'needs-you')) {
        return true;
      }
    }
    return false;
  }

  build() {
    Column() {
      Column() {
        ForEach(
          this.bucketRows,
          (row: HomeRow, idx: number) => {
            Column() {
              if (idx > 0) {
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 44 })
              }
              AgentRowItem({
                compact: this.compact,
                store: this.store,
                row: row,
                isChild: false,
                isFocused: !!this.focusedRowId && agentRowId(row) === this.focusedRowId,
                onOpenRow: (r: HomeRow) => this.onOpenRow(r)
              })
            }
            .width('100%')
          },
          (row: HomeRow, idx: number) => agentRowRenderKey(`agent:${this.bucketKey}`, this.store, row, idx)
        )
      }
      .width('100%')
      .backgroundColor($r('app.color.orca_card'))
      .borderRadius(OrcaRadius.CARD)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .clip(true)
      .attributeModifier(this.hasNeedsYouRow() ? orcaStatusGlow('needs_you') : orcaPointLight('card'))
    }
    .width('100%')
    .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
  }
}

const EMPTY_AGENT_ROW: HomeRow = {
  title: '',
  detail: '',
  workspace: '',
  pane: ''
};

function agentRowId(row: HomeRow): string {
  if (row.key && row.key.length > 0) {
    return row.key;
  }
  const hostPart = row.hostId ? `${row.hostId}:` : '';
  return `${hostPart}${row.pane || row.workspace || row.title}`;
}

@ComponentV2
struct AgentRowItem {
  @Param compact: boolean = false;
  @Param store: AppStore = new AppStore();
  @Param row: HomeRow = EMPTY_AGENT_ROW;
  @Param isChild: boolean = false;
  @Param isFocused: boolean = false;
  @Event onOpenRow: (row: HomeRow) => void = () => {};

  @Local private hovered: boolean = false;

  private rowOffline(row: HomeRow = this.row): boolean {
    return isAgentRowOffline(this.store, row);
  }

  private isRowSelected(): boolean {
    const activeBotId = this.store.activeBotRow?.botId ?? this.store.activeBotId ?? '';
    if (activeBotId) {
      return false;
    }
    const activeHostId = this.store.catalogStore.currentHost?.id ?? '';
    if (activeHostId && this.row.hostId && this.row.hostId !== activeHostId) {
      return false;
    }
    if (this.row.pane) {
      const paneKey = this.store.currentSession?.paneKey ?? '';
      const sessionId = this.store.currentSession?.id ?? '';
      return this.row.pane === paneKey || this.row.pane === sessionId;
    }
    if (this.row.workspace) {
      return this.row.workspace === (this.store.catalogStore.selectedWorkspace ?? '');
    }
    return false;
  }

  private visibleAgentStateWord(row: HomeRow): string {
    const word = (row.stateWord ?? '').trim();
    if (!word) {
      return '';
    }
    if (!this.rowOffline(row) && isWorkingActivityRow(row, false)) {
      return sanitizeActivityDetail(word, '', true);
    }
    return word;
  }

  private visibleAgentDetail(row: HomeRow): string {
    const isRunningPillVisible = !this.rowOffline(row) &&
      (row.needsYou ?? 0) <= 0 &&
      isWorkingActivityRow(row, false);
    const pillLabel = isRunningPillVisible ? (row.stateWord || t('common.status.working')) : '';
    return stripMarkdownPreview(sanitizeActivityDetail(row.detail, pillLabel, isRunningPillVisible));
  }

  private stateWordColor(row: HomeRow): Resource {
    if (row.state === 'failed' || row.state === 'error' || row.group === 'failed') {
      return $r('app.color.orca_destructive');
    }
    if (row.state === 'needs-you' || row.state === 'blocked' || row.state === 'permission' || row.group === 'needs-you') {
      return $r('app.color.orca_question');
    }
    return $r('app.color.orca_muted');
  }

  private agentPlaceLine(row: HomeRow): string {
    const parts: string[] = [];
    if (row.place) {
      parts.push(row.place);
    }
    if (row.executionHost && !row.place?.includes(row.executionHost)) {
      parts.push(this.store.maskText(row.executionHost));
    }
    const desktopLabel = row.desktopName ? this.store.displayHostName(row.hostId ?? '', row.desktopName) : '';
    if (desktopLabel && !row.place?.includes(desktopLabel)) {
      parts.push(desktopLabel);
    }
    return parts.join(' · ');
  }

  @Builder
  private agentRowContextMenu(row: HomeRow) {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(OrcaIcons.CHAT)
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: t('home.harmony.openSession')
      })
        .onClick(() => this.onOpenRow(row))

      if (row.hostId && !this.rowOffline(row)) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(
            row.unread ? $r('sys.symbol.envelope_open') : $r('sys.symbol.bell_fill')
          )
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_foreground')]),
          content: row.unread ? t('home.harmony.markRead') : t('home.harmony.markUnread')
        })
          .onClick(() => {
            this.store.kits?.haptics.impact('light');
            void this.store.markAgentRead(row.hostId!, agentRowId(row), !row.unread);
          })
      }

      if (row.clearable && row.hostId && !this.rowOffline(row)) {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.trash'))
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_destructive')]),
          content: t('home.harmony.clearSession')
        })
          .contentFontColor($r('app.color.orca_destructive'))
          .onClick(() => {
            this.store.kits?.haptics.impact('medium');
            void this.store.clearFinishedAgent(row.hostId!, agentRowId(row));
          })
      }
    }
  }

  @Builder
  private rowActions() {
    if (this.row.forked) {
      Text(t('home.harmony.fork'))
        .fontSize($r('app.float.orca_badge_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
        .backgroundColor($r('app.color.orca_accent'))
        .borderRadius(OrcaRadius.PILL)
        .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
    }
    if ((this.row.needsYou ?? 0) > 0 && !this.rowOffline()) {
      OrcaActivityPill({
        state: 'needs_you',
        label: String(this.row.needsYou),
        solid: true,
        compact: true
      })
    } else if (!this.rowOffline() && (this.row.state === 'working' || this.row.state === 'monitoring' || this.row.state === 'running')) {
      OrcaActivityPill({
        state: normalizeOrcaLiveState(this.row.state),
        label: this.row.stateWord || '',
        compact: true
      })
    }
    if (this.row.unread && this.row.hostId && !this.rowOffline()) {
      Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
        Text(t('home.harmony.markRead'))
          .fontSize($r('app.float.orca_badge_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_blue'))
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      }
        .height(32)
        .padding({ left: 10, right: 10 })
        .flexShrink(0)
        .stateEffect(false)
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
        .responseRegion({ x: -4, y: -6, width: '108%', height: OrcaTouch.ICON_BUTTON })
        .hoverEffect(HoverEffect.Highlight)
        .stateStyles({
          normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .onClick(() => {
          this.store.kits?.haptics.impact('light');
          void this.store.markAgentRead(this.row.hostId!, agentRowId(this.row), false);
        })
    }
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        if (this.isChild) {
          Column()
            .width(2)
            .height(34)
            .borderRadius(1)
            .backgroundColor($r('app.color.orca_border'))
            .margin({ left: 10, right: 2 })
        }

        Stack() {
          StatusDot({
            state: this.rowOffline() ? 'idle' : (this.row.state || 'working'),
            dotSize: this.isChild ? 7 : 8
          })
        }
        .width(20)
        .height((this.row.unread && this.row.hostId && !this.rowOffline()) ? 32 : 22)
        .alignContent(Alignment.Center)

        Column({ space: 3 }) {
          Row({ space: OrcaSpacing.XSM }) {
            if (this.row.unread && !this.rowOffline()) {
              SymbolGlyph($r('sys.symbol.bell_fill'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_question')])
            }
            Text(this.row.title)
              .layoutWeight(1)
              .constraintSize({ minWidth: 0 })
              .fontSize(this.isChild ? $r('app.float.orca_code_size') : $r('app.float.orca_rowtitle_size'))
              .fontWeight((this.row.unread && !this.rowOffline()) ? FontWeight.Bold : FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(this.compact ? 2 : 1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.row.age) {
              Text(this.row.age)
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
            }
            if (!this.compact) {
              this.rowActions()
            }
          }
          .width('100%')
          .constraintSize({ minHeight: (this.row.unread && this.row.hostId && !this.rowOffline() && !this.compact) ? 32 : 22 })
          .alignItems(VerticalAlign.Center)

          if (
            this.compact &&
            (
              this.row.forked ||
              ((this.row.needsYou ?? 0) > 0 && !this.rowOffline()) ||
              (!this.rowOffline() && (this.row.state === 'working' || this.row.state === 'monitoring' || this.row.state === 'running')) ||
              (this.row.unread && this.row.hostId && !this.rowOffline())
            )
          ) {
            Flex({
              wrap: FlexWrap.Wrap,
              alignItems: ItemAlign.Center,
              space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XS) }
            }) {
              this.rowActions()
            }
            .width('100%')
          }

          if (this.visibleAgentStateWord(this.row) || this.visibleAgentDetail(this.row)) {
            Text() {
              if (this.visibleAgentStateWord(this.row)) {
                Span(this.visibleAgentStateWord(this.row))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.stateWordColor(this.row))
                if (this.visibleAgentDetail(this.row)) {
                  Span(' · ')
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              if (this.visibleAgentDetail(this.row)) {
                Span(this.store.maskText(this.visibleAgentDetail(this.row)))
                  .fontColor($r('app.color.orca_muted'))
              }
            }
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          }

          if (this.row.agentType || this.row.botAgent || this.agentPlaceLine(this.row)) {
            Row({ space: OrcaSpacing.XSM }) {
              if (this.row.botAgent) {
                BotAvatarView({
                  avatarUri: this.row.avatarUri ?? '',
                  mascot: this.row.mascot ?? '',
                  avatarColor: this.row.avatarColor ?? '',
                  avatarText: this.row.avatarText ?? '',
                  avatarSize: 15
                })
              } else if (this.row.agentType && resolveAgentIcon(this.row.agentType) !== undefined) {
                Image(resolveAgentIcon(this.row.agentType) as Resource)
                  .width(OrcaIconSize.SM)
                  .height(OrcaIconSize.SM)
              }
              Text(this.agentPlaceLine(this.row) || this.row.agentType || '')
                .fontSize($r('app.float.orca_meta_size'))
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }

          if (!this.isChild && ((this.row.workerCount ?? 0) > 0 || (this.row.workers && this.row.workers.length > 0))) {
            Row() {
              Text(
                `${t('home.harmony.workersCount', buildI18nParams('count', this.row.workerCount ?? this.row.workers?.length ?? 0))} ${this.store.catalogStore.expandedCoordinators.includes(agentRowId(this.row)) ? '⌃' : '⌄'}`
              )
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
                .padding({ left: 10, right: 10, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                .borderRadius(OrcaRadius.PILL)
                .backgroundColor($r('app.color.orca_accent'))
            }
            .constraintSize({ minHeight: 44 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.store.kits?.haptics.impact('selection');
              this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                this.store.toggleCoordinatorExpanded(agentRowId(this.row));
              });
            })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .alignItems(VerticalAlign.Top)
      .width('100%')
      .constraintSize({ minHeight: this.isChild ? 52 : 62 })
      .padding({
        left: (this.isRowSelected() || this.isFocused) ? (this.isChild ? 13 : 11) : (this.isChild ? 16 : 14),
        right: 14,
        top: 10,
        bottom: 10
      })
      .opacity(this.rowOffline() ? 0.55 : 1)
      .backgroundColor(
        (this.isRowSelected() || this.isFocused)
          ? $r('app.color.orca_selected')
          : (this.hovered ? $r('app.color.orca_accent') : Color.Transparent)
      )
      .borderWidth({
        left: (this.isRowSelected() || this.isFocused) ? 3 : 0,
        right: 0,
        top: 0,
        bottom: 0
      })
      .borderColor((this.isRowSelected() || this.isFocused) ? $r('app.color.orca_blue') : Color.Transparent)
      .attributeModifier(
        orcaPointLight(
          'row',
          !this.rowOffline() && ((this.row.needsYou ?? 0) > 0 || this.row.group === 'needs-you')
            ? 'needs_you'
            : 'none'
        )
      )
      .stateStyles({
        normal: {
          .backgroundColor(
            (this.isRowSelected() || this.isFocused)
              ? $r('app.color.orca_selected')
              : (this.hovered ? $r('app.color.orca_accent') : Color.Transparent)
          )
        },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
      .hoverEffect(HoverEffect.Highlight)
      .onHover((isHover: boolean) => {
        this.hovered = isHover;
      })
      .accessibilityGroup(true)
      .accessibilityText(this.row.title)
      .onClick(() => this.onOpenRow(this.row))
      .bindContextMenu(this.agentRowContextMenu(this.row), ResponseType.LongPress, orcaContextMenuOptions())

      if (!this.isChild && this.row.workers && this.row.workers.length > 0 && this.store.catalogStore.expandedCoordinators.includes(agentRowId(this.row))) {
        Column() {
          ForEach(
            this.row.workers,
            (worker: HomeRow) => {
              Column() {
                Divider().color($r('app.color.orca_border')).strokeWidth(0.5).margin({ left: 42 })
                AgentRowItem({
                  compact: this.compact,
                  store: this.store,
                  row: worker,
                  isChild: true,
                  isFocused: false,
                  onOpenRow: (r: HomeRow) => this.onOpenRow(r)
                })
              }
              .width('100%')
            },
            (worker: HomeRow, idx: number) => agentRowRenderKey(`worker:${agentRowId(this.row)}`, this.store, worker, idx)
          )
        }
        .width('100%')
      }
    }
    .width('100%')
    .backgroundColor(Color.Transparent)
  }
}

@ComponentV2
export struct AgentsTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param topHeaderInsetVp: number = 0;
  @Event onOpenSession: () => void = () => {};

  @Local private refreshing: boolean = false;
  private readonly pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  private refreshInFlight: boolean = false;
  @Local private focusedIndex: number = -1;
  @Local private idleToggleHovered: boolean = false;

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
      this.pullState.reset();
    }
  }

  @Computed
  get agentsFilterCount(): number {
    return this.store.activeAgentFilterCount();
  }

  @Computed
  get idleAgents(): HomeRow[] {
    if (this.store.catalogStore.groupBy !== 'status') {
      return [];
    }
    return this.store.catalogStore.agentCatalog(this.store.catalogStore.catalogHost).filter((row: HomeRow) => row.group === 'idle');
  }

  @Computed
  get agentBuckets(): AgentGroupBucket[] {
    const rows = visibleAgentBucketRows(this.store);
    const searching = this.store.catalogStore.agentQuery.trim().length > 0;
    const isDesktopGrouping = !searching && this.store.catalogStore.groupBy === 'desktop';
    const buckets: AgentGroupBucket[] = [];
    const indexByKey: Map<string, number> = new Map();
    const hostNameById: Map<string, string> = new Map();
    for (const host of this.store.catalogStore.hosts) {
      hostNameById.set(host.id, this.store.displayHostName(host.id, host.name));
    }
    for (const row of rows) {
      const hostId = row.hostId || '';
      const key = agentBucketKeyForRow(row, this.store);
      const statusTitle = resolveAgentStatusBucketTitle(key);
      const desktopHostId = key.startsWith('desktop:') ? key.slice('desktop:'.length) : hostId;
      const isDesktopBucket = isDesktopGrouping || key.startsWith('desktop:') || hostNameById.has(key);
      const connected = desktopHostId ? this.store.catalogStore.connectedIds.includes(desktopHostId) : !row.offline;
      let baseName = '';
      let title = '';
      if (statusTitle) {
        baseName = statusTitle;
        title = statusTitle;
      } else if (isDesktopBucket) {
        baseName = hostNameById.get(desktopHostId) ||
          this.store.displayHostName(desktopHostId, row.groupTitle || row.desktopName || '') ||
          t('home.harmony.computer');
        title = connected ? baseName : `${baseName} · ${t('home.harmony.offline')}`;
      } else {
        baseName = row.groupTitle || row.place || row.agentType || key;
        title = baseName;
      }
      const existingIdx = indexByKey.get(key);
      if (existingIdx !== undefined) {
        buckets[existingIdx].rows.push(row);
      } else {
        indexByKey.set(key, buckets.length);
        buckets.push({ key: key, title: title, baseName: baseName, connected: connected, rows: [row] });
      }
    }
    if (isDesktopGrouping) {
      for (const bucket of buckets) {
        bucket.rows = sortAgentBucketRows(bucket.rows, false);
      }
    }
    return buckets;
  }

  private focusedAgentRowId(): string {
    const flat = this.flatNavRows;
    if (this.focusedIndex < 0 || this.focusedIndex >= flat.length) {
      return '';
    }
    return agentRowId(flat[this.focusedIndex]);
  }

  @Computed
  get flatNavRows(): HomeRow[] {
    const flat: HomeRow[] = [];
    for (const bucket of this.agentBuckets) {
      for (const row of bucket.rows) {
        flat.push(row);
      }
    }
    if (this.store.catalogStore.idleOpen && !this.store.catalogStore.agentQuery.trim()) {
      for (const row of this.idleAgents) {
        flat.push(row);
      }
    }
    return flat;
  }

  private isAgentRowFocused(row: HomeRow): boolean {
    const flat = this.flatNavRows;
    if (this.focusedIndex < 0 || this.focusedIndex >= flat.length) {
      return false;
    }
    return agentRowId(flat[this.focusedIndex]) === agentRowId(row);
  }

  private bucketIndexForFlatIndex(flatIdx: number): number {
    let offset = 0;
    const buckets = this.agentBuckets;
    for (let i = 0; i < buckets.length; i++) {
      offset += buckets[i].rows.length;
      if (flatIdx < offset) {
        return i;
      }
    }
    return buckets.length;
  }

  private handleListKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    const flat = this.flatNavRows;
    if (flat.length === 0) {
      return;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      const next = this.focusedIndex < 0 ? 0 : Math.min(flat.length - 1, this.focusedIndex + 1);
      this.focusedIndex = next;
      const groupIdx = this.bucketIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      const next = this.focusedIndex <= 0 ? 0 : this.focusedIndex - 1;
      this.focusedIndex = next;
      const groupIdx = this.bucketIndexForFlatIndex(next);
      if (groupIdx >= 0) {
        this.listScroller.scrollToIndex(groupIdx, true, ScrollAlign.AUTO);
      }
    } else if (event.keyCode === KeyCode.KEYCODE_ENTER || event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER) {
      const targetIdx = this.focusedIndex >= 0 && this.focusedIndex < flat.length ? this.focusedIndex : 0;
      this.openAgentRow(flat[targetIdx]);
    }
  }

  private openAgentRow(row: HomeRow): void {
    this.store.kits?.haptics.impact('selection');
    this.store.activeBotRow = null;
    this.store.activeBotId = '';
    this.store.activeBotHostId = '';
    void this.store.openCatalogRow(row);
    this.onOpenSession();
  }

  @Builder
  private agentBucketHeader(bucketKey: string, baseName: string) {
    AgentBucketSectionHeader({
      store: this.store,
      bucketKey: bucketKey,
      baseName: baseName,
      fallbackBreakpoint: this.breakpoint,
      onClear: () => {
        this.store.kits?.haptics.impact('light');
        void this.store.clearAllFinishedAgents();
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
            title: this.store.emptyTitle(HOME_TAB_AGENTS),
            subtitle: t('home.emptyState.openSettingsMobile')
          })
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: this.topHeaderInsetVp, bottom: 84 })
      } else {
        Stack({ alignContent: Alignment.Top }) {
          Refresh({ refreshing: this.refreshing!!, builder: orcaEmptyRefreshBuilder }) {
          List({ scroller: this.listScroller }) {
            if (this.store.catalogStore.tooLargeRelayedServers().length > 0) {
              ListItem() {
                Column({ space: OrcaSpacing.XS }) {
                  ForEach(
                    this.store.catalogStore.tooLargeRelayedServers(),
                    (entry: RelayedServerTooLargeEntry) => {
                      Row({ space: OrcaSpacing.SM }) {
                        SymbolGlyph($r('sys.symbol.info_circle'))
                          .fontSize(OrcaIconSize.SM)
                          .fontColor([$r('app.color.orca_muted')])
                        Text(`${this.store.maskText(entry.label)} · ${t('common.retry')}`)
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontColor($r('app.color.orca_muted'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                          .layoutWeight(1)
                      }
                      .width('100%')
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
                      .backgroundColor($r('app.color.orca_card'))
                      .borderRadius(OrcaRadius.SURFACE)
                      .border({ width: 0.5, color: $r('app.color.orca_border') })
                      .onClick(() => {
                        void this.store.catalogStore.retryTooLargeRelayedServers(entry.desktopHostId);
                      })
                    },
                    (entry: RelayedServerTooLargeEntry) => `too-large:${entry.desktopHostId}:${entry.hostId}`
                  )
                }
                .width('100%')
                .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                .margin({ top: OrcaSpacing.SM })
              }
              .width('100%')
            }

            if (this.store.catalogStore.catalogLoading && this.agentBuckets.length === 0 && this.idleAgents.length === 0) {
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
            } else if (this.agentBuckets.length === 0 && this.idleAgents.length === 0) {
              ListItem() {
                EmptyStateView({
                  title: this.store.emptyTitle(HOME_TAB_AGENTS),
                  subtitle: t('home.harmony.pullToRefreshSession'),
                  actionLabel: (!!this.store.catalogStore.agentQuery.trim() || this.agentsFilterCount > 0)
                    ? t('home.bots.clearSearchAndFilters')
                    : '',
                  onAction: () => {
                    this.store.setAgentQuery('');
                    this.store.resetAgentFilters();
                  }
                })
              }
              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
            } else {
              Repeat(this.agentBuckets)
                .each((bucketItem: RepeatItem<AgentGroupBucket>) => {
                  ListItemGroup({
                    header: this.agentBucketHeader(bucketItem.item.key, bucketItem.item.baseName ?? '')
                  }) {
                    ListItem() {
                      AgentBucketCardList({
                        compact: this.inSplitPane,
                        store: this.store,
                        bucketKey: bucketItem.item.key,
                        fallbackBreakpoint: this.breakpoint,
                        focusedRowId: this.focusedAgentRowId(),
                        onOpenRow: (r: HomeRow) => this.openAgentRow(r)
                      })
                    }
                    .width('100%')
                  }
                })
                .key((bucket: AgentGroupBucket) => `agent-bucket:${this.store.catalogStore.groupBy}:${bucket.key}:${bucket.connected ? 1 : 0}`)

              if (this.idleAgents.length > 0 && !this.store.catalogStore.agentQuery.trim()) {
                ListItem() {
                  Column() {
                    Column() {
                      Row({ space: OrcaSpacing.SM }) {
                        Text(t('agents.list.idleCount', buildI18nParams('count', this.idleAgents.length)))
                          .fontSize($r('app.float.orca_code_size'))
                          .fontWeight(FontWeight.Medium)
                          .fontColor($r('app.color.orca_muted'))
                          .layoutWeight(1)
                        Text(this.store.catalogStore.idleOpen ? '⌃' : '⌄')
                          .fontSize($r('app.float.orca_code_size'))
                          .fontColor($r('app.color.orca_muted'))
                      }
                      .width('100%')
                      .constraintSize({ minHeight: 48 })
                      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
                      .stateStyles({
                        normal: { .backgroundColor(this.idleToggleHovered ? $r('app.color.orca_accent') : Color.Transparent) },
                        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
                      })
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                      .hoverEffect(HoverEffect.Highlight)
                      .onHover((isHover: boolean) => {
                        this.idleToggleHovered = isHover;
                      })
                      .onClick(() => {
                        this.store.kits?.haptics.impact('selection');
                        this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
                          this.store.catalogStore.idleOpen = !this.store.catalogStore.idleOpen;
                          this.store.notify();
                        });
                      })

                      if (this.store.catalogStore.idleOpen) {
                        ForEach(
                          this.idleAgents,
                          (row: HomeRow) => {
                            Column() {
                              Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 44 })
                              AgentRowItem({
                                compact: this.inSplitPane,
                                store: this.store,
                                row: row,
                                isChild: false,
                                isFocused: this.isAgentRowFocused(row),
                                onOpenRow: (r: HomeRow) => this.openAgentRow(r)
                              })
                            }
                            .width('100%')
                          },
                          (row: HomeRow, idx: number) => agentRowRenderKey('idle', this.store, row, idx)
                        )
                      }
                    }
                    .width('100%')
                    .backgroundColor($r('app.color.orca_card'))
                    .borderRadius(OrcaRadius.CARD)
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .clip(true)
                  }
                  .width('100%')
                  .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                  .margin({ top: 14 })
                }
                .width('100%')
              }
            }
          }
          .cachedCount(6)
          .contentStartOffset(this.topHeaderInsetVp + OrcaSpacing.XS)
          .contentEndOffset(floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) + 88)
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
          .fadingEdge(false)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .focusable(true)
          .onKeyEvent((event: KeyEvent) => this.handleListKeyEvent(event))
        }
        .width('100%')
        .height('100%')
        .refreshOffset(64)
        .onOffsetChange((offset: number) => {
          this.pullState.update(offset, this.refreshing);
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onRefreshing(() => void this.handleRefresh())

          OrcaPullRefreshIndicator({
            topInsetVp: this.topHeaderInsetVp,
            pullState: this.pullState,
            refreshing: this.refreshing
          })
        }
        .layoutWeight(1)
        .width('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

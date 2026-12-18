import { SymbolGlyphModifier } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import {
  HomeStatsSummaryView,
  UsageBalanceRowView,
  UsageCardView,
  UsageDisplayMode,
  UsageMeterTone,
  UsageSectionView,
  UsageWindowView
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import {
  AntigravityAccountItem,
  AntigravityAccountsView,
  ManagedDataAccountItem,
  ManagedDataProviderSection
} from '../../state/UsageStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showToastMessage } from '../../ui/Feedback';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaGroupedCard,
  OrcaIconButton,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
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
  orcaScrollBarWidth,
  responsiveCardPadding,
  responsiveSectionGap
} from '../../ui/OrcaTheme';
import {
  EmptyStateView,
  OrcaPullRefreshIndicator,
  OrcaPullRefreshState,
  SectionHeaderView,
  StatusDot,
  orcaEmptyRefreshBuilder
} from '../../ui/StatusViews';

// Keep header title and non-wide progress bars on the same 48vp left grid.
const USAGE_ICON_TILE_SIZE: number = 36;
const USAGE_HEADER_GAP: number = OrcaSpacing.MD;
const USAGE_LEADING_GUTTER: number = USAGE_ICON_TILE_SIZE + USAGE_HEADER_GAP;
const USAGE_WINDOW_GAP: number = OrcaSpacing.SM;
const USAGE_WINDOW_LABEL_WIDTH: number = 48;
const USAGE_VALUE_WIDTH: number = 48;
const USAGE_METER_SEGMENTS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
const USAGE_METER_HEIGHT: number = 6;
const USAGE_METER_RADIUS: number = 3;
const USAGE_METER_SEGMENT_GAP: number = 3;
const USAGE_METER_ANIMATION_MS: number = 240;

function usageMeterColor(tone: UsageMeterTone): Resource {
  if (tone === 'red') {
    return $r('app.color.orca_destructive');
  }
  if (tone === 'amber') {
    return $r('app.color.orca_question');
  }
  if (tone === 'green') {
    return $r('app.color.orca_done');
  }
  return $r('app.color.orca_muted');
}

function usageProviderInitial(card: UsageCardView): string {
  const label = (card.title || card.provider).trim();
  return label.length > 0 ? label.charAt(0).toUpperCase() : '';
}

function formatUsageWindowDisplayValue(win: UsageWindowView): string {
  if (win.unavailable || win.shownPercent < 0) {
    return '—';
  }
  return `${Math.max(0, Math.min(100, Math.round(win.shownPercent)))}%`;
}

function formatUsageWindowA11yValue(win: UsageWindowView, displayMode: UsageDisplayMode): string {
  if (win.unavailable || win.shownPercent < 0) {
    return '—';
  }
  const pct = Math.max(0, Math.min(100, Math.round(win.shownPercent)));
  const modeLabel = displayMode === 'remaining'
    ? t('home.usage.displayRemaining')
    : t('home.usage.displayUsed');
  return `${modeLabel} ${pct}%`;
}

@ObservedV2
class UsageProjectionStore {
  @Trace nowMs: number = Date.now();
  @Trace private store: AppStore | null = null;

  bind(store: AppStore): void {
    this.store = store;
  }

  @Computed
  get activeHostId(): string {
    return this.store ? this.store.usageStore.resolveActiveHostId() : '';
  }

  @Computed
  get displayMode(): UsageDisplayMode {
    return this.store ? this.store.usageStore.displayMode : 'used';
  }

  @Computed
  get revision(): number {
    return this.store ? this.store.usageStore.revision : 0;
  }

  @Computed
  get sections(): UsageSectionView[] {
    if (!this.store) {
      return [];
    }
    const hostId = this.activeHostId;
    const mode = this.displayMode;
    const rev = this.revision;
    if (!hostId || !this.store.usageStore.hasSnapshot(hostId) || !mode || rev < 0) {
      return [];
    }
    return this.store.usageStore.getSections(hostId, this.nowMs);
  }

  findSection(sectionId: string): UsageSectionView | null {
    const list = this.sections;
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === sectionId) {
        return list[i];
      }
    }
    return null;
  }

  findCard(sectionId: string, cardKey: string): UsageCardView | null {
    const section = this.findSection(sectionId);
    if (!section) {
      return null;
    }
    for (let i = 0; i < section.cards.length; i++) {
      if (section.cards[i].key === cardKey) {
        return section.cards[i];
      }
    }
    return null;
  }

  findWindow(sectionId: string, cardKey: string, winKey: string): UsageWindowView | null {
    const card = this.findCard(sectionId, cardKey);
    if (!card) {
      return null;
    }
    for (let i = 0; i < card.windows.length; i++) {
      if (card.windows[i].key === winKey) {
        return card.windows[i];
      }
    }
    return null;
  }
}

@ComponentV2
struct UsageSegmentedMeter {
  @Param percent: number = 0;
  @Param fillColor: Resource = $r('app.color.orca_muted');

  private segmentFillPct(index: number): number {
    const clampedPercent = Math.max(0, Math.min(100, this.percent));
    return Math.max(0, Math.min(100, Math.round((clampedPercent - index * 10) * 10)));
  }

  build() {
    Row({ space: USAGE_METER_SEGMENT_GAP }) {
      ForEach(USAGE_METER_SEGMENTS, (segIndex: number) => {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .height('100%')
            .width(`${this.segmentFillPct(segIndex)}%`)
            .backgroundColor(this.fillColor)
            .animation({ duration: USAGE_METER_ANIMATION_MS, curve: Curve.EaseOut })
        }
        .layoutWeight(1)
        .height(USAGE_METER_HEIGHT)
        .borderRadius(USAGE_METER_RADIUS)
        .backgroundColor($r('app.color.orca_translucent_fill'))
        .clip(true)
      }, (segIndex: number) => `seg:${segIndex}`)
    }
    .width('100%')
    .height(USAGE_METER_HEIGHT)
    .alignItems(VerticalAlign.Center)
  }
}

@ComponentV2
struct UsageWindowRow {
  @Param projection: UsageProjectionStore = new UsageProjectionStore();
  @Param store: AppStore = new AppStore();
  @Param sectionId: string = '';
  @Param cardKey: string = '';
  @Param winKey: string = '';

  @Computed
  get win(): UsageWindowView | null {
    return this.projection.findWindow(this.sectionId, this.cardKey, this.winKey);
  }

  private rowAccessibilityText(): string {
    const win = this.win;
    if (!win) {
      return '';
    }
    const valueText = formatUsageWindowA11yValue(win, this.projection.displayMode);
    const resetSuffix = win.resetLabel ? `, ${win.resetLabel}` : '';
    return `${win.label}, ${valueText}${resetSuffix}`;
  }

  @Builder
  private meterTrackAndValue() {
    if (this.win !== null) {
      Row({ space: OrcaSpacing.SM }) {
        UsageSegmentedMeter({
          percent: this.win.shownPercent >= 0 ? this.win.shownPercent : 0,
          fillColor: usageMeterColor(this.win.tone)
        })
          .layoutWeight(1)

        Row() {
          if (this.win.loading) {
            LoadingProgress()
              .width(14)
              .height(14)
              .color($r('app.color.orca_muted'))
          } else {
            Text(formatUsageWindowDisplayValue(this.win))
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.win.unavailable ? $r('app.color.orca_text_tertiary') : $r('app.color.orca_foreground'))
              .fontFeature('"tnum" on')
              .textAlign(TextAlign.End)
              .maxLines(1)
              .maxFontScale(1.15)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width(USAGE_VALUE_WIDTH)
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .flexShrink(0)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  build() {
    if (this.win !== null) {
      if (this.win.wide) {
        Column({ space: OrcaSpacing.XS }) {
          Text(this.win.label)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          this.meterTrackAndValue()

          if (this.win.resetLabel) {
            Text(this.win.resetLabel)
              .fontSize($r('app.float.orca_badge_size'))
              .lineHeight($r('app.float.orca_badge_line'))
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .width('100%')
        .accessibilityGroup(true)
        .accessibilityText(this.rowAccessibilityText())
      } else {
        Column({ space: OrcaSpacing.XXS }) {
          Row({ space: USAGE_WINDOW_GAP }) {
            Text(this.win.label)
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .constraintSize({ minWidth: USAGE_WINDOW_LABEL_WIDTH })
              .flexShrink(0)
              .maxLines(1)
              .maxFontScale(1.15)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Row() {
              this.meterTrackAndValue()
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.win.resetLabel) {
            Text(this.win.resetLabel)
              .fontSize($r('app.float.orca_badge_size'))
              .lineHeight($r('app.float.orca_badge_line'))
              .fontColor($r('app.color.orca_text_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .padding({ left: USAGE_LEADING_GUTTER })
          }
        }
        .width('100%')
        .accessibilityGroup(true)
        .accessibilityText(this.rowAccessibilityText())
      }
    }
  }
}

@ComponentV2
struct UsageCardItem {
  @Param projection: UsageProjectionStore = new UsageProjectionStore();
  @Param store: AppStore = new AppStore();
  @Param sectionId: string = '';
  @Param cardKey: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  @Computed
  get card(): UsageCardView | null {
    return this.projection.findCard(this.sectionId, this.cardKey);
  }

  @Computed
  get showTopDivider(): boolean {
    const section = this.projection.findSection(this.sectionId);
    if (!section || section.cards.length === 0) {
      return false;
    }
    return section.cards[0].key !== this.cardKey;
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  @Builder
  private providerIconTile() {
    if (this.card !== null) {
      Stack({ alignContent: Alignment.Center }) {
        if (resolveAgentIcon(this.card.provider)) {
          Image(resolveAgentIcon(this.card.provider)!)
            .width(20)
            .height(20)
            .borderRadius(OrcaRadius.MARK)
            .objectFit(ImageFit.Contain)
        } else if (usageProviderInitial(this.card).length > 0) {
          Text(usageProviderInitial(this.card))
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
        } else {
          SymbolGlyph(OrcaIcons.AGENT)
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_muted')])
        }
      }
      .width(USAGE_ICON_TILE_SIZE)
      .height(USAGE_ICON_TILE_SIZE)
      .flexShrink(0)
      .borderRadius(OrcaRadius.TILE)
      .backgroundColor($r('app.color.orca_accent'))
    }
  }

  @Builder
  private balanceSection() {
    if (this.card !== null) {
      Column({ space: OrcaSpacing.XS }) {
        ForEach(this.card.balances, (entry: UsageBalanceRowView) => {
          Column({ space: OrcaSpacing.XXS }) {
            Row({ space: OrcaSpacing.SM }) {
              Text(entry.label)
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_muted'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(entry.totalText)
                .fontSize($r('app.float.orca_rowsubtitle_size'))
                .lineHeight($r('app.float.orca_rowsubtitle_line'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .fontFeature('"tnum" on')
                .flexShrink(0)
                .maxLines(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (entry.breakdownText) {
              Text(entry.breakdownText)
                .fontSize($r('app.float.orca_badge_size'))
                .lineHeight($r('app.float.orca_badge_line'))
                .fontColor($r('app.color.orca_text_tertiary'))
                .fontFeature('"tnum" on')
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
        }, (entry: UsageBalanceRowView) => `${this.cardKey}:${entry.currencyCode}:${this.projection.revision}:${entry.totalText}:${entry.breakdownText}`)

        if (this.card.balanceNotice) {
          Text(this.card.balanceNotice)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor(this.card.balanceWarning ? $r('app.color.orca_question') : $r('app.color.orca_text_tertiary'))
            .width('100%')
        }
      }
      .width('100%')
      .padding({ top: OrcaSpacing.XS })
    }
  }

  private canSwitchCard(): boolean {
    if (!this.card || !this.card.managedProvider || this.card.active) {
      return false;
    }
    return this.card.provider === 'claude' || this.card.provider === 'codex';
  }

  private isCardSwitching(): boolean {
    if (!this.card || !this.card.managedProvider) {
      return false;
    }
    const key = `${this.card.provider}:${this.card.accountId || 'default'}`;
    return this.store.usageStore.switchingKey === key;
  }

  private async handleSwitchCard(): Promise<void> {
    if (!this.card || !this.canSwitchCard() || this.store.usageStore.switchingKey.length > 0) {
      return;
    }
    const hostId = this.projection.activeHostId;
    if (!hostId || !this.store.connectedIds.includes(hostId)) {
      return;
    }
    this.store.kits?.haptics.impact('selection');
    const provider: 'claude' | 'codex' = this.card.provider === 'codex' ? 'codex' : 'claude';
    const accountId = this.card.accountId.length > 0 ? this.card.accountId : null;
    const err = await this.store.usageStore.selectManagedAccount(hostId, provider, accountId);
    if (err) {
      showToastMessage(err, 2200, this.getUIContext());
    } else {
      this.store.kits?.haptics.notify('success');
    }
  }

  build() {
    if (this.card !== null) {
      Column() {
        if (this.showTopDivider) {
          Divider()
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)
            .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
        }

        Column({ space: OrcaSpacing.SM }) {
          Row({ space: USAGE_HEADER_GAP }) {
            this.providerIconTile()

            Column({ space: OrcaSpacing.XXS }) {
              Text(this.store.maskText(this.card.title))
                .fontSize($r('app.float.orca_rowtitle_size'))
                .lineHeight($r('app.float.orca_rowtitle_line'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })

              if (this.card.subtitle) {
                Text(this.store.maskText(this.card.subtitle))
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            if (this.isCardSwitching()) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color($r('app.color.orca_blue'))
            } else if (this.card.active) {
              OrcaStatusPill({
                label: t('home.usage.active'),
                tone: 'done'
              })
            } else if (this.canSwitchCard()) {
              Text('Use')
                .fontSize($r('app.float.orca_badge_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_blue'))
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .borderRadius(OrcaRadius.PILL)
                .backgroundColor($r('app.color.orca_accent'))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.card.windows.length > 0) {
            Column({ space: OrcaSpacing.SM }) {
              ForEach(this.card.windows, (win: UsageWindowView) => {
                UsageWindowRow({
                  projection: this.projection,
                  store: this.store,
                  sectionId: this.sectionId,
                  cardKey: this.cardKey,
                  winKey: win.key
                })
              }, (win: UsageWindowView) => `${this.cardKey}:${win.key}`)
            }
            .width('100%')
            .padding({ top: OrcaSpacing.XXS })
          }

          if (this.card.windows.length === 0 && (this.card.balances.length > 0 || this.card.balanceNotice)) {
            this.balanceSection()
          }

          if (this.card.statusLabel || this.card.statusMessage) {
            Column({ space: OrcaSpacing.XXS }) {
              if (this.card.statusLabel) {
                Text(this.card.statusLabel)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              if (this.card.statusMessage) {
                Text(this.card.statusMessage)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_text_tertiary'))
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .width('100%')
            .padding({ top: OrcaSpacing.XXS })
          }
        }
        .width('100%')
        .padding({
          left: responsiveCardPadding(this.effectiveBreakpoint()),
          right: responsiveCardPadding(this.effectiveBreakpoint()),
          top: this.effectiveBreakpoint() === 'sm' ? OrcaSpacing.MD : 14,
          bottom: this.effectiveBreakpoint() === 'sm' ? OrcaSpacing.MD : 14
        })
        .attributeModifier(orcaPointLight('row'))
        .onClick(() => {
          if (this.canSwitchCard()) {
            void this.handleSwitchCard();
          }
        })
      }
      .width('100%')
    }
  }
}

@ComponentV2
struct UsageSectionBlock {
  @Param projection: UsageProjectionStore = new UsageProjectionStore();
  @Param store: AppStore = new AppStore();
  @Param sectionId: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';

  @Computed
  get section(): UsageSectionView | null {
    return this.projection.findSection(this.sectionId);
  }

  private localizedSectionTitle(section: UsageSectionView): string {
    if (section.id === 'other') {
      return this.projection.sections.length === 1
        ? t('home.tabs.agents')
        : t('accounts.screen.otherAgents');
    }
    return section.title;
  }

  build() {
    if (this.section !== null) {
      Column({ space: 0 }) {
        SectionHeaderView({
          title: this.localizedSectionTitle(this.section),
          countText: this.section.updatedLabel
        })

        // Avoid OrcaGroupedCard @BuilderParam closure capture inside dynamic lists.
        Column() {
          ForEach(this.section.cards, (card: UsageCardView) => {
            UsageCardItem({
              projection: this.projection,
              store: this.store,
              sectionId: this.sectionId,
              cardKey: card.key,
              fallbackBreakpoint: this.fallbackBreakpoint
            })
          }, (card: UsageCardView) => `${this.sectionId}:${card.key}`)
        }
        .width('100%')
        .backgroundColor($r('app.color.orca_card'))
        .borderRadius(OrcaRadius.CARD)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .attributeModifier(orcaPointLight('card'))
        .clip(true)
      }
      .width('100%')
    }
  }
}

@ComponentV2
export struct UsageTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param active: boolean = false;
  @Param topHeaderInsetVp: number = 0;
  @Event onOpenPairSheet: () => void = () => {};

  @Local private refreshing: boolean = false;
  private readonly pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  private refreshInFlight: boolean = false;
  @Local private nowMs: number = Date.now();

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly scrollController: Scroller = new Scroller();
  private readonly projection: UsageProjectionStore = new UsageProjectionStore();
  private clockTimer: number = -1;

  aboutToAppear(): void {
    const now = Date.now();
    this.nowMs = now;
    this.projection.bind(this.store);
    this.projection.nowMs = now;
    this.refreshing = this.storeRefreshing;
    if (this.active) {
      this.store.usageStore.ensureActiveUsage();
      this.startClockTimer();
    }
  }

  aboutToDisappear(): void {
    this.stopClockTimer();
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  @Monitor('active')
  onActiveChanged(): void {
    if (this.active) {
      const now = Date.now();
      this.nowMs = now;
      this.projection.nowMs = now;
      this.store.usageStore.ensureActiveUsage();
      this.startClockTimer();
    } else {
      this.stopClockTimer();
    }
  }

  @Computed
  get activeHostId(): string {
    return this.store.usageStore.resolveActiveHostId();
  }

  @Computed
  get displayMode(): UsageDisplayMode {
    return this.store.usageStore.displayMode;
  }

  @Computed
  get hasSnapshot(): boolean {
    return this.store.usageStore.hasSnapshot(this.activeHostId);
  }

  @Computed
  get loading(): boolean {
    return this.store.usageStore.isHostLoading(this.activeHostId);
  }

  @Computed
  get storeRefreshing(): boolean {
    return this.store.usageStore.isHostRefreshing(this.activeHostId);
  }

  @Monitor('storeRefreshing')
  onStoreRefreshingChanged(): void {
    this.refreshing = this.storeRefreshing;
  }

  @Computed
  get hostError(): string {
    return this.store.usageStore.getHostError(this.activeHostId);
  }

  @Computed
  get stats(): HomeStatsSummaryView | null {
    return this.store.usageStore.getStatsSummary();
  }

  @Computed
  get managedDataSections(): ManagedDataProviderSection[] {
    const rev = this.store.usageStore.revision;
    if (rev < 0 || !this.activeHostId) {
      return [];
    }
    return this.store.usageStore.getManagedDataSections(this.activeHostId);
  }

  @Computed
  get antigravityState(): AntigravityAccountsView | null {
    const rev = this.store.usageStore.revision;
    if (rev < 0 || !this.activeHostId) {
      return null;
    }
    return this.store.usageStore.getAntigravityState(this.activeHostId);
  }

  private async handleSwitchDataAccount(provider: 'opencode' | 'devin', accountId: string | null): Promise<void> {
    if (!this.activeHostId || !this.isHostConnected(this.activeHostId)) {
      return;
    }
    this.store.kits?.haptics.impact('selection');
    const err = await this.store.usageStore.selectDataAccount(this.activeHostId, provider, accountId);
    if (err) {
      showToastMessage(err, 2200, this.getUIContext());
    } else {
      this.store.kits?.haptics.notify('success');
    }
  }

  private async handleSwitchAntigravityAccount(accountId: string): Promise<void> {
    if (!this.activeHostId || !this.isHostConnected(this.activeHostId)) {
      return;
    }
    this.store.kits?.haptics.impact('selection');
    const err = await this.store.usageStore.selectAntigravityAccount(this.activeHostId, accountId);
    if (err) {
      showToastMessage(err, 2200, this.getUIContext());
    } else {
      this.store.kits?.haptics.notify('success');
    }
  }

  private startClockTimer(): void {
    if (this.clockTimer >= 0) {
      return;
    }
    this.clockTimer = setInterval(() => {
      const now = Date.now();
      this.nowMs = now;
      this.projection.nowMs = now;
    }, 60_000);
  }

  private stopClockTimer(): void {
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  private activeHost(): PairedHost | null {
    if (!this.activeHostId) {
      return null;
    }
    return this.store.hosts.find((host: PairedHost) => host.id === this.activeHostId) ?? null;
  }

  private isHostConnected(hostId: string): boolean {
    return !!hostId && this.store.connectedIds.includes(hostId);
  }

  private activeHostTitle(): string {
    const host = this.activeHost();
    if (!host) {
      return '';
    }
    return this.store.displayHostName(host.id, host.name);
  }

  private async handleRefresh(): Promise<void> {
    if (this.refreshInFlight) {
      return;
    }
    if (!this.activeHostId || !this.isHostConnected(this.activeHostId)) {
      this.refreshing = false;
      this.pullState.reset();
      return;
    }
    this.refreshInFlight = true;
    this.refreshing = true;
    this.store.kits?.haptics.impact('light');
    const now = Date.now();
    this.nowMs = now;
    this.projection.nowMs = now;
    try {
      await this.store.usageStore.refreshUsage(this.activeHostId);
    } finally {
      this.refreshInFlight = false;
      this.refreshing = false;
      this.pullState.reset();
    }
  }

  private async handleReconnectActiveHost(): Promise<void> {
    const host = this.activeHost();
    if (!host) {
      return;
    }
    this.store.kits?.haptics.impact('selection');
    await this.store.refreshAllHosts();
    this.store.usageStore.ensureActiveUsage();
    if (!this.isHostConnected(host.id)) {
      showToastMessage(t('home.harmony.allOfflineReconnecting'), 1800, this.getUIContext());
    }
  }

  @Builder
  private hostPickerMenu() {
    Menu() {
      ForEach(this.store.hosts, (host: PairedHost) => {
        MenuItem({
          symbolStartIcon: new SymbolGlyphModifier(
            this.isHostConnected(host.id) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle')
          )
            .fontSize(OrcaIconSize.MD)
            .fontColor([
              this.isHostConnected(host.id) ? $r('app.color.orca_done') : $r('app.color.orca_muted')
            ]),
          content: this.store.displayHostName(host.id, host.name),
          labelInfo: host.id === this.activeHostId ? t('home.usage.active') : ''
        })
          .onClick(() => {
            this.store.kits?.haptics.impact('selection');
            this.store.usageStore.selectHost(host.id);
          })
      }, (host: PairedHost) => `${host.id}:${this.isHostConnected(host.id) ? 1 : 0}:${host.id === this.activeHostId ? 1 : 0}`)
    }
  }

  @Builder
  private controlBar() {
    Row({ space: OrcaSpacing.SM }) {
      Row() {
        if (this.activeHost() !== null) {
          if (this.store.hosts.length > 1) {
            Row({ space: OrcaSpacing.XSM }) {
              StatusDot({
                state: this.isHostConnected(this.activeHostId) ? 'connected' : 'inactive',
                dotSize: 7
              })
              Text(this.activeHostTitle())
                .fontSize($r('app.float.orca_buttoncompact_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .flexShrink(1)
                .constraintSize({ minWidth: 0, maxWidth: this.effectiveBreakpoint() === 'sm' ? 124 : 160 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(OrcaIconSize.XS)
                .fontColor([$r('app.color.orca_muted')])
            }
            .height(36)
            .constraintSize({ maxWidth: '100%' })
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.SM })
            .borderRadius(OrcaRadius.PILL)
            .backgroundColor($r('app.color.orca_card'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .attributeModifier(orcaPointLight('pill'))
            .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.ICON_BUTTON })
            .alignItems(VerticalAlign.Center)
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
            .bindMenu(this.hostPickerMenu())
          } else {
            Row({ space: OrcaSpacing.XSM }) {
              StatusDot({
                state: this.isHostConnected(this.activeHostId) ? 'connected' : 'inactive',
                dotSize: 7
              })
              Text(this.activeHostTitle())
                .fontSize($r('app.float.orca_buttoncompact_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .flexShrink(1)
                .constraintSize({ minWidth: 0, maxWidth: this.effectiveBreakpoint() === 'sm' ? 124 : 180 })
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .height(34)
            .constraintSize({ maxWidth: '100%' })
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
            .borderRadius(OrcaRadius.PILL)
            .backgroundColor($r('app.color.orca_card'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .alignItems(VerticalAlign.Center)
          }
        }
      }
      .layoutWeight(1)
      .constraintSize({ minWidth: 0 })
      .alignItems(VerticalAlign.Center)

      // Segmented display mode toggle: Used vs Remaining
      Row({ space: 2 }) {
        this.displayModePill('used', t('home.usage.displayUsed'))
        this.displayModePill('remaining', t('home.usage.displayRemaining'))
      }
      .padding(2)
      .borderRadius(OrcaRadius.PILL)
      .backgroundColor($r('app.color.orca_card'))
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .attributeModifier(orcaPointLight('pill'))

      if (this.activeHost() !== null) {
        OrcaIconButton({
          symbol: $r('sys.symbol.arrow_clockwise'),
          iconSize: OrcaIconSize.MD,
          buttonSize: 38,
          glass: true,
          isEnabled: this.isHostConnected(this.activeHostId) && !this.refreshing,
          a11yLabel: t('home.usage.refresh'),
          onTap: () => {
            void this.handleRefresh();
          }
        })
          .responseRegion({ x: -3, y: -3, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private displayModePill(mode: UsageDisplayMode, label: string) {
    Text(label)
      .fontSize($r('app.float.orca_badge_size'))
      .fontWeight(this.displayMode === mode ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.displayMode === mode ? $r('app.color.orca_foreground') : $r('app.color.orca_muted'))
      .constraintSize({ minHeight: 36 })
      .textAlign(TextAlign.Center)
      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XSM })
      .borderRadius(OrcaRadius.PILL)
      .backgroundColor(this.displayMode === mode ? $r('app.color.orca_accent') : Color.Transparent)
      .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.ICON_BUTTON })
      .maxLines(1)
      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      .onClick(() => {
        if (this.displayMode !== mode) {
          this.store.kits?.haptics.impact('selection');
          this.store.usageStore.setDisplayMode(mode);
        }
      })
  }

  @Builder
  private statsSummarySection(summary: HomeStatsSummaryView) {
    Column({ space: 0 }) {
      SectionHeaderView({
        title: t('home.stats.heading')
      })

      OrcaGroupedCard() {
        Row() {
          this.statCell(summary.agentsSpawnedText, t('home.stats.agentsSpawned'))

          Divider()
            .vertical(true)
            .height(34)
            .alignSelf(ItemAlign.Center)
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)

          this.statCell(summary.agentTimeText, t('home.stats.agentTime'))

          Divider()
            .vertical(true)
            .height(34)
            .alignSelf(ItemAlign.Center)
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)

          this.statCell(summary.prsCreatedText, t('home.stats.prsCreated'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ top: 14, bottom: 13 })
      }
    }
    .width('100%')
  }

  @Builder
  private statCell(value: string, label: string) {
    Column({ space: OrcaSpacing.XXS }) {
      Text(value)
        .fontSize($r('app.float.orca_detailtitle_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.orca_foreground'))
        .fontFeature('"tnum" on')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label)
        .fontSize($r('app.float.orca_meta_size'))
        .fontColor($r('app.color.orca_muted'))
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
    .alignItems(HorizontalAlign.Center)
    .accessibilityGroup(true)
    .accessibilityText(`${label}, ${value}`)
  }

  @Builder
  private managedDataAccountRow(
    provider: 'opencode' | 'devin',
    accountId: string | null,
    title: string,
    subtitle: string,
    active: boolean,
    showDivider: boolean
  ) {
    Column() {
      if (showDivider) {
        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      }
      Row({ space: OrcaSpacing.MD }) {
        Column({ space: OrcaSpacing.XXS }) {
          Text(this.store.maskText(title))
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (subtitle) {
            Text(this.store.maskText(subtitle))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.store.usageStore.switchingKey === `data:${provider}:${accountId ?? 'default'}`) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color($r('app.color.orca_blue'))
        } else if (active) {
          OrcaStatusPill({
            label: t('home.usage.active'),
            tone: 'done'
          })
        } else {
          Text('Use')
            .fontSize($r('app.float.orca_badge_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_blue'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .borderRadius(OrcaRadius.PILL)
            .backgroundColor($r('app.color.orca_accent'))
        }
      }
      .width('100%')
      .padding({
        left: responsiveCardPadding(this.effectiveBreakpoint()),
        right: responsiveCardPadding(this.effectiveBreakpoint()),
        top: 12,
        bottom: 12
      })
      .alignItems(VerticalAlign.Center)
      .attributeModifier(orcaPointLight('row'))
      .onClick(() => {
        if (!active && !this.store.usageStore.switchingKey) {
          void this.handleSwitchDataAccount(provider, accountId);
        }
      })
    }
    .width('100%')
  }

  @Builder
  private extraAccountSwitchers() {
    if (this.managedDataSections.length > 0 || (this.antigravityState !== null && this.antigravityState.accounts.length > 0)) {
      Column({ space: OrcaSpacing.MD }) {
        ForEach(this.managedDataSections, (section: ManagedDataProviderSection) => {
          Column({ space: 0 }) {
            SectionHeaderView({ title: section.title })
            Column() {
              this.managedDataAccountRow(
                section.provider,
                null,
                t('accounts.screen.default'),
                t('accounts.screen.agentLogin'),
                section.activeAccountId === null,
                false
              )
              ForEach(section.accounts, (acct: ManagedDataAccountItem) => {
                this.managedDataAccountRow(
                  section.provider,
                  acct.id,
                  acct.label,
                  acct.subtitle,
                  acct.active,
                  true
                )
              }, (acct: ManagedDataAccountItem) => `${section.provider}:${acct.id}:${acct.active ? 1 : 0}`)
            }
            .width('100%')
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .attributeModifier(orcaPointLight('card'))
            .clip(true)
          }
          .width('100%')
        }, (section: ManagedDataProviderSection) => `data-sec:${section.provider}:${section.activeAccountId ?? 'default'}`)

        if (this.antigravityState !== null && this.antigravityState.accounts.length > 0) {
          Column({ space: 0 }) {
            SectionHeaderView({ title: 'Antigravity' })
            Column() {
              ForEach(this.antigravityState.accounts, (acct: AntigravityAccountItem, idx: number) => {
                Column() {
                  if (idx > 0) {
                    Divider()
                      .color($r('app.color.orca_separator'))
                      .strokeWidth(0.5)
                      .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
                  }
                  Row({ space: OrcaSpacing.MD }) {
                    Column({ space: OrcaSpacing.XXS }) {
                      Text(this.store.maskText(acct.title))
                        .fontSize($r('app.float.orca_rowtitle_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_foreground'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      if (acct.subtitle) {
                        Text(this.store.maskText(acct.subtitle))
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontColor($r('app.color.orca_muted'))
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)

                    if (this.store.usageStore.switchingKey === `antigravity:${acct.id}`) {
                      LoadingProgress()
                        .width(16)
                        .height(16)
                        .color($r('app.color.orca_blue'))
                    } else if (acct.active) {
                      OrcaStatusPill({
                        label: t('home.usage.active'),
                        tone: 'done'
                      })
                    } else {
                      Text('Use')
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.orca_blue'))
                        .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                        .borderRadius(OrcaRadius.PILL)
                        .backgroundColor($r('app.color.orca_accent'))
                    }
                  }
                  .width('100%')
                  .padding({
                    left: responsiveCardPadding(this.effectiveBreakpoint()),
                    right: responsiveCardPadding(this.effectiveBreakpoint()),
                    top: 12,
                    bottom: 12
                  })
                  .alignItems(VerticalAlign.Center)
                  .attributeModifier(orcaPointLight('row'))
                  .onClick(() => {
                    if (!acct.active && !this.store.usageStore.switchingKey) {
                      void this.handleSwitchAntigravityAccount(acct.id);
                    }
                  })
                }
                .width('100%')
              }, (acct: AntigravityAccountItem) => `agy:${acct.id}:${acct.active ? 1 : 0}`)
            }
            .width('100%')
            .backgroundColor($r('app.color.orca_card'))
            .borderRadius(OrcaRadius.CARD)
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .attributeModifier(orcaPointLight('card'))
            .clip(true)
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  private hostUsageContent() {
    if (this.store.hosts.length === 0) {
      EmptyStateView({
        symbolIcon: OrcaIcons.USAGE,
        title: t('home.usage.emptyTitle'),
        subtitle: t('home.usage.pairComputer'),
        actionLabel: t('hosts.tab.addDevice'),
        actionSymbol: $r('sys.symbol.plus'),
        onAction: () => {
          this.onOpenPairSheet();
        }
      })
        .margin({ top: OrcaSpacing.XL })
    } else if (!this.isHostConnected(this.activeHostId)) {
      EmptyStateView({
        symbolIcon: OrcaIcons.USAGE,
        title: t('home.usage.emptyTitle'),
        subtitle: t('home.usage.connectDesktop', buildI18nParams('desktop', this.activeHostTitle())),
        actionLabel: t('home.harmony.retry'),
        actionSymbol: $r('sys.symbol.arrow_clockwise'),
        onAction: () => {
          void this.handleReconnectActiveHost();
        }
      })
        .margin({ top: OrcaSpacing.XL })
    } else if (this.loading && !this.hasSnapshot) {
      Column({ space: OrcaSpacing.MD }) {
        LoadingProgress()
          .width(32)
          .height(32)
          .color($r('app.color.orca_blue'))
        Text(t('accounts.screen.loadingAccounts'))
          .fontSize($r('app.float.orca_rowsubtitle_size'))
          .fontColor($r('app.color.orca_muted'))
      }
      .width('100%')
      .padding({ top: 56, bottom: 48 })
      .alignItems(HorizontalAlign.Center)
    } else if (!this.hasSnapshot && this.hostError) {
      EmptyStateView({
        symbolIcon: $r('sys.symbol.exclamationmark_triangle'),
        title: t('home.usage.emptyTitle'),
        subtitle: this.hostError,
        actionLabel: t('home.harmony.retry'),
        actionSymbol: $r('sys.symbol.arrow_clockwise'),
        onAction: () => {
          void this.handleRefresh();
        }
      })
        .margin({ top: OrcaSpacing.XL })
    } else if (
      this.projection.sections.length === 0 &&
      this.managedDataSections.length === 0 &&
      (this.antigravityState === null || this.antigravityState.accounts.length === 0)
    ) {
      EmptyStateView({
        symbolIcon: OrcaIcons.USAGE,
        title: t('home.usage.emptyTitle'),
        subtitle: t('home.usage.addAccountsOnComputer'),
        actionLabel: t('home.usage.refresh'),
        actionSymbol: $r('sys.symbol.arrow_clockwise'),
        onAction: () => {
          void this.handleRefresh();
        }
      })
        .margin({ top: OrcaSpacing.XL })
    } else {
      Column({ space: OrcaSpacing.MD }) {
        ForEach(this.projection.sections, (section: UsageSectionView) => {
          UsageSectionBlock({
            projection: this.projection,
            store: this.store,
            sectionId: section.id,
            fallbackBreakpoint: this.effectiveBreakpoint()
          })
        }, (section: UsageSectionView) => `${this.activeHostId}:${section.id}`)

        this.extraAccountSwitchers()
      }
      .width('100%')
    }
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Top }) {
        Refresh({ refreshing: this.refreshing!!, builder: orcaEmptyRefreshBuilder }) {
        Scroll(this.scrollController) {
          Column() {
            Column({ space: responsiveSectionGap(this.effectiveBreakpoint()) }) {
              if (this.store.hosts.length > 0) {
                this.controlBar()
              }

              if (this.stats !== null) {
                this.statsSummarySection(this.stats)
              }

              this.hostUsageContent()
            }
            .width('100%')
            .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
            .padding({
              left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
              right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
              top: this.topHeaderInsetVp + OrcaSpacing.XS,
              bottom: floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp)
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
        }
        .align(Alignment.TopStart)
        .width('100%')
        .height('100%')
        .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
        .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
        .fadingEdge(false)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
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
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

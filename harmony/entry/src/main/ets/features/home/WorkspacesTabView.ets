import { LengthMetrics, SymbolGlyphModifier } from '@kit.ArkUI';
import { Workspace } from '../../application/agent-catalog-service';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import { NewAgentSessionSheet } from './NewAgentSessionSheet';
import { KeyCode } from '@kit.InputKit';
import {
  WorkspaceCardItem,
  WorkspaceHostGroup
} from '../../application/workspace-projection';
import { t } from '../../i18n/harmony-i18n';
import { resolveAgentIcon } from '../../mobile/agent-icons';
import { CardAgent, ComputerCard } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { showConfirmDialog, showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { orcaContextMenuOptions } from '../../ui/OrcaMotion';
import { OrcaGroupedCard, OrcaStatusPill } from '../../ui/OrcaPrimitives';
import { normalizeOrcaLiveState, OrcaActivityPill } from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  contentMaxWidth,
  floatingTabBottomClearance,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { EmptyStateView, OfflineBanner, SectionHeaderView, StatusDot } from '../../ui/StatusViews';

const EMPTY_COMPUTER_CARD: ComputerCard = {
  id: '',
  title: '',
  active: false,
  unread: false,
  state: '',
  count: 0,
  pr: '',
  repo: '',
  meta: '',
  host: '',
  compactAgents: false,
  agents: []
};

interface WorkspaceNavEntry {
  hostId: string;
  workspaceId: string;
}

@ComponentV2
struct WorkspacesRecentSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param fallbackBreakpoint: BreakpointType = 'sm';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.fallbackBreakpoint;
  }

  build() {
    Column() {
      Column() {
        SectionHeaderView({
          title: this.store.catalogStore.workspacesFilterState.searchQuery.trim().length > 0
            ? t('home.workspaces.searchResults')
            : t('home.workspaces.recentWorkspaces'),
          countText: String(this.store.catalogStore.recentWorkspaces.length)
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
struct WorkspacesDeviceSectionHeader {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param fallbackHostName: string = '';
  @Param fallbackBreakpoint: BreakpointType = 'sm';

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
  get cardCount(): number {
    const group = this.store.catalogStore.workspaceGroups.find((g: WorkspaceHostGroup) => g.hostId === this.hostId);
    return group ? group.flatCards.length : 0;
  }

  build() {
    Column() {
      Column() {
        SectionHeaderView({
          title: `${this.resolvedHostName} · ${this.cardCount}`,
          countText: this.isConnected
            ? t('home.harmony.online')
            : t('home.harmony.offline')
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
struct WorkspaceCardItemView {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param hostName: string = '';
  @Param card: ComputerCard = EMPTY_COMPUTER_CARD;
  @Param showDeviceBadge: boolean = false;
  @Param isFocused: boolean = false;
  @Event onOpenWorkspace: (hostId: string, workspaceId: string, pane: string) => void = () => {};
  @Event onOpenFiles: (hostId: string, workspaceId: string, title: string) => void = () => {};
  @Event onArchive: (hostId: string, card: ComputerCard) => void = () => {};
  @Event onTogglePin: (hostId: string, card: ComputerCard) => void = () => {};

  @Local private hovered: boolean = false;

  private isWorkspaceSelected(): boolean {
    const hasActiveBot = !!(this.store.activeBotRow?.botId || this.store.activeBotId);
    const selectedWorkspaceId = this.store.selectedWorkspace ?? '';
    if (hasActiveBot || !selectedWorkspaceId || selectedWorkspaceId !== this.card.id) {
      return false;
    }
    const selectedHostId = this.store.currentHost?.id ?? '';
    if (selectedHostId && this.hostId && selectedHostId !== this.hostId) {
      return false;
    }
    return true;
  }

  private isWorkspaceAgentSelected(pane: string): boolean {
    const selectedPaneId = this.store.currentSession?.paneKey || this.store.currentSession?.id || '';
    return this.isWorkspaceSelected() && !!pane && pane === selectedPaneId;
  }

  private cardNeedsYouCount(): number {
    let count = 0;
    for (const agent of this.card.agents) {
      if (
        agent.state === 'waiting' ||
        agent.state === 'blocked' ||
        agent.state === 'permission' ||
        agent.state === 'needs-you'
      ) {
        count++;
      }
    }
    return count;
  }

  private cardStatusText(): string {
    const needsYou = this.cardNeedsYouCount();
    if (needsYou > 0) {
      return t('home.workspaces.needsYouCount', buildI18nParams('count', needsYou));
    }
    if (this.card.agents.length > 0) {
      const firstAgent = this.card.agents[0];
      const countText = t('home.workspaces.agentCount_one', buildI18nParams('count', this.card.agents.length));
      return firstAgent.stateLabel ? `${countText} · ${firstAgent.stateLabel}` : countText;
    }
    if (this.card.count > 0) {
      return t('home.workspaces.terminalCount_one', buildI18nParams('count', this.card.count));
    }
    if (this.card.active) {
      return t('home.workspaces.active');
    }
    return '';
  }

  private cardStatusColor(): Resource {
    const needsYou = this.cardNeedsYouCount();
    if (needsYou > 0 || this.card.state === 'blocked' || this.card.state === 'permission' || this.card.state === 'waiting') {
      return $r('app.color.orca_question');
    }
    if (this.card.state === 'failed' || this.card.state === 'error') {
      return $r('app.color.orca_destructive');
    }
    if (this.card.state === 'working' || this.card.state === 'monitoring') {
      return $r('app.color.orca_working');
    }
    if (this.card.active || this.card.state === 'active' || this.card.state === 'done') {
      return $r('app.color.orca_done');
    }
    return $r('app.color.orca_muted');
  }

  private cardPathSubtitle(): string {
    const parts: string[] = [];
    if (this.card.repo) {
      parts.push(this.card.repo);
    }
    if (this.card.path) {
      parts.push(this.store.maskText(this.card.path));
    } else if (this.card.meta && this.card.meta !== this.card.branch) {
      parts.push(this.store.maskText(this.card.meta));
    }
    return parts.join(' · ');
  }

  @Builder
  private workspaceMenu() {
    Menu() {
      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier(
          this.card.pinned ? $r('sys.symbol.pin_slash') : $r('sys.symbol.pin')
        ).fontSize(OrcaIconSize.LG).fontColor([$r('app.color.orca_foreground')]),
        content: this.card.pinned ? t('home.workspaces.unpin') : t('home.workspaces.pin')
      })
        .onClick(() => this.onTogglePin(this.hostId, this.card))

      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.folder'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_foreground')]),
        content: t('home.workspaces.files')
      })
        .onClick(() => {
          this.onOpenFiles(this.hostId, this.card.id, this.card.title);
        })

      MenuItem({
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.archivebox'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([$r('app.color.orca_destructive')]),
        content: t('home.workspaces.archive')
      })
        .contentFontColor($r('app.color.orca_destructive'))
        .onClick(() => {
          this.onArchive(this.hostId, this.card);
        })
    }
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Column({ space: OrcaSpacing.XS }) {
          StatusDot({
            state: this.card.state || (this.card.active ? 'active' : 'idle'),
            dotSize: 8
          })
          if (this.card.unread) {
            Row()
              .width(6)
              .height(6)
              .borderRadius(99)
              .backgroundColor($r('app.color.orca_question'))
          }
        }
        .width(18)
        .padding({ top: 5 })
        .alignItems(HorizontalAlign.Center)

        Column({ space: 5 }) {
          Row({ space: OrcaSpacing.XSM }) {
            Text(this.card.title)
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(this.card.unread ? FontWeight.Bold : FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .constraintSize({ minWidth: 0 })
              .maxLines(getWindowMetrics().windowBreakpoint === 'sm' ? 2 : 1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (getWindowMetrics().windowBreakpoint !== 'sm' && this.card.pinned) {
              OrcaStatusPill({
                label: t('home.workspaces.pinned'),
                tone: 'accent',
                leadingSymbol: $r('sys.symbol.pin_fill')
              })
            }

            if (getWindowMetrics().windowBreakpoint !== 'sm' && this.card.active && this.cardNeedsYouCount() === 0) {
              OrcaActivityPill({
                state: normalizeOrcaLiveState(this.card.state || 'working'),
                label: t('home.workspaces.active'),
                compact: true
              })
            }

            if (this.cardNeedsYouCount() > 0) {
              OrcaActivityPill({
                state: 'needs_you',
                label: String(this.cardNeedsYouCount()),
                solid: true,
                compact: true
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Flex({
            wrap: FlexWrap.Wrap,
            alignItems: ItemAlign.Center,
            space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) }
          }) {
            if (getWindowMetrics().windowBreakpoint === 'sm' && this.card.pinned) {
              OrcaStatusPill({
                label: t('home.workspaces.pinned'),
                tone: 'accent',
                leadingSymbol: $r('sys.symbol.pin_fill')
              })
            }

            if (getWindowMetrics().windowBreakpoint === 'sm' && this.card.active && this.cardNeedsYouCount() === 0) {
              OrcaActivityPill({
                state: normalizeOrcaLiveState(this.card.state || 'working'),
                label: t('home.workspaces.active'),
                compact: true
              })
            }

            if (this.card.isFolder) {
              Row({ space: OrcaSpacing.XS }) {
                Image($r('app.media.orca_folder'))
                  .width(11)
                  .height(11)
                Text(t('home.workspaces.folder'))
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_foreground'))
              }
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
              .borderRadius(OrcaRadius.PILL)
              .backgroundColor($r('app.color.orca_accent'))
            } else if (this.card.branch) {
              Row({ space: OrcaSpacing.XS }) {
                Image($r('app.media.orca_branch'))
                  .width(11)
                  .height(11)
                Text(this.card.branch)
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_foreground'))
                  .flexShrink(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 150 })
              }
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
              .borderRadius(OrcaRadius.PILL)
              .backgroundColor($r('app.color.orca_accent'))
            }

            if (this.card.pr) {
              Row({ space: 3 }) {
                Image($r('app.media.orca_pr'))
                  .width(10)
                  .height(10)
                Text(this.card.pr)
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_foreground'))
              }
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
              .borderRadius(OrcaRadius.PILL)
              .backgroundColor($r('app.color.orca_accent'))
            }

            if (this.showDeviceBadge && this.store.catalogStore.hosts.length > 1) {
              Row({ space: OrcaSpacing.XS }) {
                Image($r('app.media.orca_laptop'))
                  .width(11)
                  .height(11)
                Text(this.hostName)
                  .fontSize($r('app.float.orca_badge_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .flexShrink(1)
                  .maxLines(1)
                  .constraintSize({ maxWidth: 110 })
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
              .borderRadius(OrcaRadius.PILL)
              .backgroundColor($r('app.color.orca_panel'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
            }
          }
          .width('100%')

          if (this.cardStatusText()) {
            Text(this.cardStatusText())
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(this.cardNeedsYouCount() > 0 ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.cardStatusColor())
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }

          if (this.card.agents.length > 0) {
            Column({ space: 3 }) {
              Repeat(this.card.agents.slice(0, 2))
                .each((agentItem: RepeatItem<CardAgent>) => {
                  Row({ space: OrcaSpacing.XSM }) {
                    StatusDot({ state: agentItem.item.state, dotSize: 6 })
                    if (agentItem.item.agent && resolveAgentIcon(agentItem.item.agent) !== undefined) {
                      Image(resolveAgentIcon(agentItem.item.agent) as Resource)
                        .width(13)
                        .height(13)
                        .borderRadius(3)
                    }
                    Text(agentItem.item.title || agentItem.item.agent)
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontColor($r('app.color.orca_foreground'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (agentItem.item.age) {
                      Text(agentItem.item.age)
                        .fontSize($r('app.float.orca_badge_size'))
                        .fontColor($r('app.color.orca_muted'))
                    }
                  }
                  .width('100%')
                  .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
                  .borderRadius(OrcaRadius.TILE)
                  .backgroundColor(
                    this.isWorkspaceAgentSelected(agentItem.item.pane)
                      ? $r('app.color.orca_selected')
                      : Color.Transparent
                  )
                  .border({
                    width: this.isWorkspaceAgentSelected(agentItem.item.pane) ? 1 : 0,
                    color: this.isWorkspaceAgentSelected(agentItem.item.pane)
                      ? $r('app.color.orca_blue')
                      : Color.Transparent
                  })
                  .stateStyles({
                    normal: {
                      .backgroundColor(
                        this.isWorkspaceAgentSelected(agentItem.item.pane)
                          ? $r('app.color.orca_selected')
                          : Color.Transparent
                      )
                    },
                    pressed: {
                      .backgroundColor($r('app.color.orca_pressed'))
                    }
                  })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                  .onClick(() => {
                    this.onOpenWorkspace(this.hostId, this.card.id, agentItem.item.pane);
                  })
                })
                .key((agent: CardAgent, idx: number) => `${this.card.id}:agent:${agent.pane || idx}`)
            }
            .width('100%')
            .padding({ top: OrcaSpacing.XXS })
          }

          if (this.cardPathSubtitle()) {
            Text(this.cardPathSubtitle())
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.dot_grid_1x2'))
            .fontSize(OrcaIconSize.LG)
            .fontWeight(FontWeight.Medium)
            .fontColor([$r('app.color.orca_button_secondary_fg')])
        }
          .width(OrcaTouch.ICON_BUTTON)
          .height(OrcaTouch.ICON_BUTTON)
          .padding(0)
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
          .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
          .accessibilityText(t('home.workspaces.workspaceActions'))
          .bindMenu(this.workspaceMenu())
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({
        left: (this.isWorkspaceSelected() || this.isFocused) ? 13 : OrcaSpacing.LG,
        right: OrcaSpacing.MD,
        top: 14,
        bottom: 14
      })
    }
    .width('100%')
    .backgroundColor(
      (this.isWorkspaceSelected() || this.isFocused)
        ? $r('app.color.orca_selected')
        : (this.hovered ? $r('app.color.orca_accent') : Color.Transparent)
    )
    .borderWidth({
      left: (this.isWorkspaceSelected() || this.isFocused) ? 3 : 0,
      right: 0,
      top: 0,
      bottom: 0
    })
    .borderColor((this.isWorkspaceSelected() || this.isFocused) ? $r('app.color.orca_blue') : Color.Transparent)
    .stateStyles({
      normal: {
        .backgroundColor(
          (this.isWorkspaceSelected() || this.isFocused)
            ? $r('app.color.orca_selected')
            : (this.hovered ? $r('app.color.orca_accent') : Color.Transparent)
        )
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    .hoverEffect(HoverEffect.Highlight)
    .onHover((isHover: boolean) => {
      this.hovered = isHover;
    })
    .accessibilityGroup(true)
    .accessibilityText(this.card.title)
    .onClick(() => {
      this.onOpenWorkspace(this.hostId, this.card.id, '');
    })
    .bindContextMenu(this.workspaceMenu(), ResponseType.LongPress, orcaContextMenuOptions())
  }
}

@ComponentV2
export struct WorkspacesTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param embeddedInTab: boolean = true;
  @Event onOpenNewWorkspace: () => void = () => {};

  @Local private refreshing: boolean = false;
  @Local private emptySheetOpen: boolean = false;
  @Local private emptyWorkspace: Workspace | null = null;
  @Local private emptyHostId: string = '';
  private openingWorkspace: boolean = false;
  @Local private focusedIndex: number = -1;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly listScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.store.refreshWorkspacesTab();
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private async handleRefresh(): Promise<void> {
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
      this.store.refreshWorkspacesTab();
    } finally {
      this.refreshing = false;
    }
  }

  @Computed
  get useFlatRecentList(): boolean {
    const filterState = this.store.catalogStore.workspacesFilterState;
    return filterState.groupBy === 'recent' || this.hasSearchQuery;
  }

  @Computed
  get visibleGroups(): WorkspaceHostGroup[] {
    const groups = this.store.catalogStore.workspaceGroups;
    if (groups.length <= 1) {
      return groups;
    }
    const nonEmpty = groups.filter((g: WorkspaceHostGroup) => g.flatCards.length > 0);
    return nonEmpty.length > 0 ? nonEmpty : groups;
  }

  @Computed
  get hasAnyCards(): boolean {
    if (this.useFlatRecentList) {
      return this.store.catalogStore.recentWorkspaces.length > 0;
    }
    for (const grp of this.store.catalogStore.workspaceGroups) {
      if (grp.flatCards.length > 0) {
        return true;
      }
    }
    return false;
  }

  @Computed
  get hasSearchQuery(): boolean {
    return this.store.catalogStore.workspacesFilterState.searchQuery.trim().length > 0;
  }

  @Computed
  get hasActiveFilters(): boolean {
    const filterState = this.store.catalogStore.workspacesFilterState;
    return filterState.onlyActive ||
      filterState.hideFolders ||
      this.hasSearchQuery;
  }

  @Computed
  get flatNavEntries(): WorkspaceNavEntry[] {
    const entries: WorkspaceNavEntry[] = [];
    if (this.useFlatRecentList) {
      for (const item of this.store.catalogStore.recentWorkspaces) {
        entries.push({ hostId: item.hostId, workspaceId: item.card.id });
      }
    } else {
      for (const group of this.visibleGroups) {
        for (const card of group.flatCards) {
          entries.push({ hostId: group.hostId, workspaceId: card.id });
        }
      }
    }
    return entries;
  }

  private isCardFocused(hostId: string, cardId: string): boolean {
    const flat = this.flatNavEntries;
    if (this.focusedIndex < 0 || this.focusedIndex >= flat.length) {
      return false;
    }
    const entry = flat[this.focusedIndex];
    return entry.hostId === hostId && entry.workspaceId === cardId;
  }

  private groupIndexForFlatIndex(flatIdx: number): number {
    if (this.useFlatRecentList) {
      return 0;
    }
    let offset = 0;
    const groups = this.visibleGroups;
    for (let i = 0; i < groups.length; i++) {
      offset += groups[i].flatCards.length;
      if (flatIdx < offset) {
        return i;
      }
    }
    return -1;
  }

  private handleListKeyEvent(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    const flat = this.flatNavEntries;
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
      const target = flat[targetIdx];
      void this.openWorkspace(target.hostId, target.workspaceId);
    }
  }

  private async openWorkspace(hostId: string, workspaceId: string, pane: string = ''): Promise<void> {
    if (this.openingWorkspace || this.emptySheetOpen) {
      return;
    }
    this.openingWorkspace = true;
    systemKits.haptics.impact('selection');
    this.store.activeBotRow = null;
    this.store.activeBotId = '';
    this.store.activeBotHostId = '';
    let opened = false;
    try {
      opened = await this.store.openWorkspaceCard(hostId, workspaceId, pane, (workspace: Workspace) => {
        this.emptyHostId = hostId;
        this.emptyWorkspace = workspace;
        this.emptySheetOpen = true;
      });
    } finally {
      this.openingWorkspace = false;
    }
    if (opened) {
      this.store.openRoute({
        kind: 'session',
        hostId: hostId,
        worktreeId: workspaceId,
        sessionKey: this.store.currentSession?.id ?? ''
      });
    } else if (!this.emptySheetOpen && this.store.bannerMessage) {
      showHarmonySnackBar(this.getUIContext(), this.store.bannerMessage, true);
    }
  }

  private prepareWorkspaceContext(hostId: string, workspaceId: string): boolean {
    const host = this.store.catalogStore.hosts.find((h: PairedHost) => h.id === hostId);
    if (!host) {
      return false;
    }
    this.store.currentHost = host;
    this.store.workspaces = this.store.catalogStore.mergedWorkspacesForHost(host.id);
    this.store.selectedWorkspace = workspaceId;
    this.store.selectedExecutionHost =
      this.store.catalogStore.resolveExecutionHostForWorkspace(host.id, workspaceId);
    return true;
  }

  private openWorkspaceFiles(hostId: string, workspaceId: string, title: string): void {
    systemKits.haptics.impact('selection');
    if (this.prepareWorkspaceContext(hostId, workspaceId)) {
      this.store.openRoute({
        kind: 'files',
        hostId: hostId,
        workspaceId: workspaceId,
        workspaceName: title,
        workspacePath: ''
      });
    }
  }

  private confirmArchiveWorkspace(hostId: string, card: ComputerCard): void {
    const uiContext = this.getUIContext();
    showConfirmDialog({
      title: t('home.workspaces.archiveTitle'),
      message: t('home.workspaces.archiveMessage', buildI18nParams('name', card.title)),
      confirmLabel: t('home.workspaces.archive'),
      cancelLabel: t('common.cancel'),
      destructive: true,
      onConfirm: () => {
        void this.store.archiveWorkspace(hostId, card.id).then((ok: boolean) => {
          if (ok) {
            showToastMessage(t('home.workspaces.archivedToast'), 1800, uiContext);
          } else if (this.store.bannerMessage) {
            showHarmonySnackBar(uiContext, this.store.bannerMessage, true);
          }
        });
      }
    }, uiContext);
  }

  private toggleWorkspacePin(hostId: string, card: ComputerCard): void {
    systemKits.haptics.impact('light');
    const uiContext = this.getUIContext();
    const nextPinned = !card.pinned;
    void this.store.setWorkspacePinned(hostId, card.id, nextPinned).then((ok: boolean) => {
      if (ok) {
        showToastMessage(
          nextPinned
            ? t('home.workspaces.pinnedToast')
            : t('home.workspaces.unpinnedToast'),
          1800,
          uiContext
        );
      } else if (this.store.bannerMessage) {
        showHarmonySnackBar(uiContext, this.store.bannerMessage, true);
      }
    });
  }

  build() {
    Column() {
      OfflineBanner({
        visible: !this.store.demoModeEnabled &&
          this.store.catalogStore.hosts.length > 0 &&
          this.store.catalogStore.connectedIds.length === 0,
        message: t('home.workspaces.cachedOffline'),
        retryLabel: t('home.harmony.retry'),
        onRetry: () => void this.handleRefresh()
      })

      if (!this.hasAnyCards) {
        Column() {
          EmptyStateView({
            icon: $r('app.media.orca_folder'),
            title: this.hasActiveFilters
              ? t('home.workspaces.noMatchingTitle')
              : t('home.workspaces.noWorkspacesTitle'),
            subtitle: this.hasActiveFilters
              ? t('home.workspaces.noMatchingSubtitle')
              : (this.store.catalogStore.hosts.length === 0
                ? t('home.workspaces.pairFirstSubtitle')
                : t('home.workspaces.createFirstSubtitle')),
            actionLabel: this.hasSearchQuery
              ? t('hosts.tab.clearSearch')
              : this.hasActiveFilters
                ? t('home.feed.resetFilters')
                : this.store.catalogStore.hosts.length > 0 ? t('home.workspaces.newWorkspace') : '',
            actionSymbol: this.hasActiveFilters ? null : $r('sys.symbol.plus'),
            onAction: () => {
              if (this.hasSearchQuery) {
                this.store.setWorkspacesSearchQuery('');
              } else if (this.hasActiveFilters) {
                this.store.resetWorkspacesFilters();
              } else {
                this.onOpenNewWorkspace();
              }
            }
          })
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({
          left: horizontalInset(this.effectiveBreakpoint()),
          right: horizontalInset(this.effectiveBreakpoint()),
          bottom: this.embeddedInTab
            ? floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp)
            : safeBottomInset(this.windowMetrics.navIndicatorHeightVp)
        })
      } else {
        Refresh({ refreshing: this.refreshing!! }) {
          List({ space: OrcaSpacing.MD, scroller: this.listScroller }) {
            if (this.useFlatRecentList) {
              ListItemGroup({
                header: this.recentSectionHeader()
              }) {
                ListItem() {
                  Column() {
                    Column() {
                      Repeat(this.store.catalogStore.recentWorkspaces)
                        .each((entryItem: RepeatItem<WorkspaceCardItem>) => {
                          Column() {
                            if (entryItem.index > 0) {
                              Divider()
                                .color($r('app.color.orca_separator'))
                                .strokeWidth(0.5)
                                .margin({ left: 44 })
                            }
                            WorkspaceCardItemView({
                              store: this.store,
                              hostId: entryItem.item.hostId,
                              hostName: entryItem.item.hostName,
                              card: entryItem.item.card,
                              showDeviceBadge: true,
                              isFocused: this.isCardFocused(entryItem.item.hostId, entryItem.item.card.id),
                              onOpenWorkspace: (hId: string, wId: string, pane: string) => {
                                void this.openWorkspace(hId, wId, pane);
                              },
                              onOpenFiles: (hId: string, wId: string, title: string) => {
                                this.openWorkspaceFiles(hId, wId, title);
                              },
                              onArchive: (hId: string, c: ComputerCard) => {
                                this.confirmArchiveWorkspace(hId, c);
                              },
                              onTogglePin: (hId: string, c: ComputerCard) => {
                                this.toggleWorkspacePin(hId, c);
                              }
                            })
                          }
                          .width('100%')
                        })
                        .key((entry: WorkspaceCardItem) => `ws-recent:${entry.hostId}:${entry.card.id}`)
                    }
                    .width('100%')
                    .backgroundColor($r('app.color.orca_card'))
                    .borderRadius(OrcaRadius.CARD)
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .clip(true)
                  }
                  .width('100%')
                  .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
                }
                .width('100%')
              }
            } else {
              Repeat(this.visibleGroups)
                .each((groupItem: RepeatItem<WorkspaceHostGroup>) => {
                  ListItemGroup({
                    header: this.deviceSectionHeader(groupItem.item.hostId, groupItem.item.hostName)
                  }) {
                    ListItem() {
                      Column() {
                        if (groupItem.item.flatCards.length === 0) {
                          OrcaGroupedCard() {
                            Text(t('home.workspaces.noOnDevice'))
                              .fontSize($r('app.float.orca_footnote_size'))
                              .fontColor($r('app.color.orca_muted'))
                              .width('100%')
                              .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 14, bottom: 14 })
                          }
                        } else {
                          Column() {
                            Repeat(groupItem.item.flatCards)
                              .each((cardItem: RepeatItem<ComputerCard>) => {
                                Column() {
                                  if (cardItem.index > 0) {
                                    Divider()
                                      .color($r('app.color.orca_separator'))
                                      .strokeWidth(0.5)
                                      .margin({ left: 44 })
                                  }
                                  WorkspaceCardItemView({
                                    store: this.store,
                                    hostId: groupItem.item.hostId,
                                    hostName: groupItem.item.hostName,
                                    card: cardItem.item,
                                    showDeviceBadge: false,
                                    isFocused: this.isCardFocused(groupItem.item.hostId, cardItem.item.id),
                                    onOpenWorkspace: (hId: string, wId: string, pane: string) => {
                                      void this.openWorkspace(hId, wId, pane);
                                    },
                                    onOpenFiles: (hId: string, wId: string, title: string) => {
                                      this.openWorkspaceFiles(hId, wId, title);
                                    },
                                    onArchive: (hId: string, c: ComputerCard) => {
                                      this.confirmArchiveWorkspace(hId, c);
                                    },
                                    onTogglePin: (hId: string, c: ComputerCard) => {
                                      this.toggleWorkspacePin(hId, c);
                                    }
                                  })
                                }
                                .width('100%')
                              })
                              .key((card: ComputerCard) => `ws-card:${groupItem.item.hostId}:${card.id}`)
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
                    .width('100%')
                  }
                })
                .key((group: WorkspaceHostGroup) => `ws-group:${group.hostId}:${group.connected ? 1 : 0}`)
            }
          }
          .cachedCount(6)
          .contentEndOffset(
            this.embeddedInTab
              ? floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) + 48
              : safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
          )
          .alignListItem(ListItemAlign.Center)
          .chainAnimation(true)
          .width('100%')
          .height('100%')
          .padding({ left: horizontalInset(this.effectiveBreakpoint()), right: horizontalInset(this.effectiveBreakpoint()) })
          .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
          .fadingEdge(true)
          .edgeEffect(EdgeEffect.Spring)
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
    .backgroundColor($r('app.color.orca_grouped'))
    .bindSheet(this.emptySheetOpen!!, this.emptySessionSheet(), orcaSheetOptions(this.effectiveBreakpoint()))
  }

  @Builder
  private emptySessionSheet() {
    NewAgentSessionSheet({
      store: this.store,
      rev: this.store.rev,
      initialHostId: this.emptyHostId,
      targetWorkspace: this.emptyWorkspace,
      onClose: () => { this.emptySheetOpen = false; }
    })
  }

  @Builder
  recentSectionHeader() {
    WorkspacesRecentSectionHeader({
      store: this.store,
      fallbackBreakpoint: this.breakpoint
    })
  }

  @Builder
  deviceSectionHeader(hostId: string, hostName: string) {
    WorkspacesDeviceSectionHeader({
      store: this.store,
      hostId: hostId,
      fallbackHostName: hostName,
      fallbackBreakpoint: this.breakpoint
    })
  }
}

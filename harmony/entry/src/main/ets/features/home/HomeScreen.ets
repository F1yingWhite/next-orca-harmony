import { deviceInfo } from '@kit.BasicServicesKit';
import { motion } from '@kit.MultimodalAwarenessKit';
import { DividerMode, HdsTabs, HdsTabsAttribute, HdsTabsController, hdsMaterial } from '@kit.UIDesignKit';
import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaMotion } from '../../ui/OrcaMotion';
import { orcaSheetOptions } from '../../ui/OrcaSheet';
import { OrcaIconSize, OrcaShadow, OrcaTypography } from '../../ui/OrcaTheme';
import { OrcaEdgeFadeBackdrop } from '../../ui/StatusViews';
import { NewBotSheet } from '../bots/NewBotSheet';
import { MeTabView } from '../hosts/MeTabView';
import { AgentsFilterSheet } from './AgentsFilterSheet';
import { AgentsTabView } from './AgentsTabView';
import { BotsFilterSheet } from './BotsFilterSheet';
import { BotsTabView } from './BotsTabView';
import { FeedFilterSheet } from './FeedFilterSheet';
import { FeedTabView } from './FeedTabView';
import {
  HOME_TABS,
  HOME_TAB_AGENTS,
  HOME_TAB_BOTS,
  HOME_TAB_FEED,
  HOME_TAB_ME,
  HOME_TAB_USAGE,
  HomeTabItem
} from './HomeTabConfig';
import { HomeTopBar } from './HomeTopBar';
import { NewAgentSessionSheet } from './NewAgentSessionSheet';
import { NewWorkspaceSheet } from './NewWorkspaceSheet';
import { UsageTabView } from './UsageTabView';

class HomeTabsFloatingModifier implements AttributeModifier<HdsTabsAttribute> {
  private readonly smallWidthVp: number;
  private readonly mediumWidthVp: number;
  private readonly largeWidthVp: number;
  private readonly bottomMargin: number;
  private readonly adaptToHandedness: boolean;

  constructor(
    smallWidthVp: number,
    mediumWidthVp: number,
    largeWidthVp: number,
    bottomMargin: number,
    adaptToHandedness: boolean
  ) {
    this.smallWidthVp = smallWidthVp;
    this.mediumWidthVp = mediumWidthVp;
    this.largeWidthVp = largeWidthVp;
    this.bottomMargin = bottomMargin;
    this.adaptToHandedness = adaptToHandedness;
  }

  applyNormalAttribute(instance: HdsTabsAttribute): void {
    if (deviceInfo.sdkApiVersion >= 23) {
      if (canIUse('SystemCapability.UIDesign.HDSComponent.Core')) {
        instance.barFloatingStyle({
          barWidth: {
            smallWidth: this.smallWidthVp,
            mediumWidth: this.mediumWidthVp,
            largeWidth: this.largeWidthVp
          },
          barBottomMargin: this.bottomMargin,
          adaptToHandedness: this.adaptToHandedness,
          systemMaterialEffect: {
            materialType: hdsMaterial.MaterialType.IMMERSIVE,
            materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
          }
        });
        return;
      }
    }
    instance.barBackgroundColor($r('app.color.orca_glass_surface'));
    instance.barBackgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK);
  }
}

@ComponentV2
export struct HomeScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param navDepth: number = 0;
  @Event onOpenSettings: () => void = () => {};
  @Event onOpenPair: () => void = () => {};
  @Event onScanPair: () => void = () => {};
  @Event onOpenHost: (host: PairedHost) => void = () => {};
  @Event onOpenSession: () => void = () => {};
  @Event onOpenTasks: () => void = () => {};

  private readonly tabsController: HdsTabsController = new HdsTabsController();
  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Local private activeTab: number = 0;
  @Local private showFeedFilterSheet: boolean = false;
  @Local private showBotsFilterSheet: boolean = false;
  @Local private showAgentsFilterSheet: boolean = false;
  @Local private newBotOpen: boolean = false;
  @Local private showNewWorkspaceSheet: boolean = false;
  @Local private showNewAgentSheet: boolean = false;
  @Local private createTargetHostId: string = '';
  @Local private fabBounce: number = 0;
  @Local private searchTrigger: number = 0;
  @Local private compactSearchExpandedTab: number = -1;
  @Local private leftHandHeld: boolean = false;
  @Local private localWidthVp: number = 0;
  @Local private tabsModifier: HomeTabsFloatingModifier = new HomeTabsFloatingModifier(336, 400, 440, 8, true);

  private readonly holdingHandCallback = (status: number): void => {
    const nextLeft = canIUse('SystemCapability.MultimodalAwareness.Motion')
      ? status === motion.HoldingHandStatus.LEFT_HAND_HELD
      : false;
    try {
      this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_BOUNCY }, () => {
        this.leftHandHeld = nextLeft;
      });
    } catch {
      this.leftHandHeld = nextLeft;
    }
  };

  private cachedTabsSmallWidth: number = 336;
  private cachedTabsMediumWidth: number = 400;
  private cachedTabsLargeWidth: number = 440;
  private cachedTabsBottomMargin: number = -1;
  private cachedTabsPhone: boolean = true;

  @Computed
  private get trackedBreakpoint(): BreakpointType {
    return this.metrics.windowBreakpoint;
  }

  @Computed
  private get trackedNavIndicatorHeight(): number {
    return this.metrics.navIndicatorHeightVp;
  }

  @Computed
  private get storeActiveTab(): number {
    return this.store.catalogStore.activeTab;
  }

  @Monitor('trackedBreakpoint', 'trackedNavIndicatorHeight')
  onWindowMetricsChanged(): void {
    this.updateTabsModifier();
  }

  @Monitor('storeActiveTab')
  onStoreActiveTabChanged(): void {
    if (this.store.activeTab !== this.activeTab) {
      this.closeFilterSheets();
      this.activeTab = this.store.activeTab;
      this.tabsController.changeIndex(this.activeTab);
    }
  }

  private updateTabsModifier(): void {
    const capWidthVp = this.localWidthVp > 0 ? Math.max(240, Math.floor(this.localWidthVp) - 24) : 0;
    const smallWidthVp = capWidthVp > 0 ? Math.min(372, capWidthVp) : 336;
    const mediumWidthVp = capWidthVp > 0 ? Math.min(400, capWidthVp) : 400;
    const largeWidthVp = capWidthVp > 0 ? Math.min(440, capWidthVp) : 440;
    const bottomMargin = Math.max(8, this.metrics.navIndicatorHeightVp);
    const isPhone = this.metrics.windowBreakpoint === 'sm';
    if (
      this.cachedTabsBottomMargin < 0 ||
      this.cachedTabsSmallWidth !== smallWidthVp ||
      this.cachedTabsMediumWidth !== mediumWidthVp ||
      this.cachedTabsLargeWidth !== largeWidthVp ||
      this.cachedTabsBottomMargin !== bottomMargin ||
      this.cachedTabsPhone !== isPhone
    ) {
      this.cachedTabsSmallWidth = smallWidthVp;
      this.cachedTabsMediumWidth = mediumWidthVp;
      this.cachedTabsLargeWidth = largeWidthVp;
      this.cachedTabsBottomMargin = bottomMargin;
      this.cachedTabsPhone = isPhone;
      this.tabsModifier = new HomeTabsFloatingModifier(
        smallWidthVp,
        mediumWidthVp,
        largeWidthVp,
        bottomMargin,
        isPhone
      );
    }
  }

  aboutToAppear(): void {
    this.activeTab = this.store.activeTab;
    this.updateTabsModifier();
    if (canIUse('SystemCapability.MultimodalAwareness.Motion')) {
      try {
        motion.on('holdingHandChanged', this.holdingHandCallback);
      } catch {
        // Unsupported device or missing capability; fall back to default right-hand layout
      }
    }
  }

  aboutToDisappear(): void {
    if (canIUse('SystemCapability.MultimodalAwareness.Motion')) {
      try {
        motion.off('holdingHandChanged', this.holdingHandCallback);
      } catch {
        // Ignore if listener was not registered
      }
    }
  }

  private isLeftHanded(): boolean {
    return this.leftHandHeld;
  }

  private isInSplitPane(): boolean {
    if (this.localWidthVp > 0) {
      return this.localWidthVp < 560;
    }
    return this.metrics.windowBreakpoint === 'lg' || this.metrics.windowBreakpoint === 'xl';
  }

  private closeFilterSheets(): void {
    this.showFeedFilterSheet = false;
    this.showBotsFilterSheet = false;
    this.showAgentsFilterSheet = false;
  }

  private selectTab(index: number): void {
    if (index < 0 || index >= HOME_TABS.length) {
      return;
    }
    if (index !== this.activeTab) {
      this.closeFilterSheets();
    }
    this.activeTab = index;
    this.tabsController.changeIndex(index);
    this.store.setActiveTab(index);
  }

  private resolveCreateTargetHostId(): string {
    if (this.store.catalogHost && this.store.connectedIds.includes(this.store.catalogHost)) {
      return this.store.catalogHost;
    }
    if (this.store.connectedIds.length > 0) {
      return this.store.connectedIds[0];
    }
    return this.store.hosts[0]?.id ?? '';
  }

  private fabMargin(): Margin {
    const bottomClearance = 74 + Math.max(8, this.metrics.navIndicatorHeightVp);
    return this.isLeftHanded() ? { left: 20, bottom: bottomClearance } : { right: 20, bottom: bottomClearance };
  }

  private shouldShowPrimaryFab(): boolean {
    if (this.activeTab === HOME_TAB_BOTS) {
      return this.store.hosts.length > 0;
    }
    if (this.activeTab === HOME_TAB_AGENTS) {
      return this.store.connectedIds.length > 0;
    }
    return false;
  }

  private triggerPrimaryFab(): void {
    this.fabBounce++;
    this.store.kits?.haptics.impact('medium');
    this.createTargetHostId = this.resolveCreateTargetHostId();
    if (this.activeTab === HOME_TAB_BOTS) {
      this.newBotOpen = true;
      return;
    }
    if (this.store.connectedIds.length === 0) {
      this.store.setBanner(t('home.harmony.connectComputerFirst'), false);
      return;
    }
    if (this.activeTab === HOME_TAB_AGENTS) {
      this.showNewAgentSheet = true;
    }
  }

  private openFilterSheetForTab(tabIndex: number): void {
    this.closeFilterSheets();
    if (tabIndex === HOME_TAB_FEED) {
      this.showFeedFilterSheet = true;
    } else if (tabIndex === HOME_TAB_BOTS) {
      this.showBotsFilterSheet = true;
    } else if (tabIndex === HOME_TAB_AGENTS) {
      this.showAgentsFilterSheet = true;
    }
  }

  @Builder
  private tabPageHeader(tabIndex: number) {
    HomeTopBar({
      store: this.store,
      rev: this.activeTab === tabIndex ? this.rev : 0,
      breakpoint: this.metrics.windowBreakpoint,
      activeTab: tabIndex,
      title: this.store.tabLabel(tabIndex),
      hostCount: this.store.hosts.length,
      connectedCount: this.store.connectedIds.length,
      showSidebarButton: (this.metrics.windowBreakpoint !== 'xl' || this.metrics.isFloatingWindow) &&
        this.store.isSidebarVisibleTab(tabIndex) &&
        (
          this.navDepth === 0 ||
          this.store.deviceSidebarOpen ||
          (!this.metrics.isFloatingWindow && (
            this.metrics.windowBreakpoint === 'lg' ||
            (this.metrics.windowBreakpoint === 'md' && this.metrics.windowWidthVp >= 720)
          ))
        ),
      sidebarButtonOverlay: true,
      sidebarActive: this.store.deviceSidebarOpen,
      searchTrigger: this.activeTab === tabIndex ? this.searchTrigger : 0,
      onOpenFilter: () => this.openFilterSheetForTab(tabIndex),
      onToggleSidebar: () => this.store.toggleDeviceSidebar(),
      onOpenPairSheet: () => this.store.openPairingSheet(),
      onSearchExpandedChange: (expanded: boolean) => {
        if (expanded) {
          this.compactSearchExpandedTab = tabIndex;
        } else if (this.compactSearchExpandedTab === tabIndex) {
          this.compactSearchExpandedTab = -1;
        }
      }
    })
  }

  private tabBadgeCount(index: number): number {
    if (index === HOME_TAB_BOTS) {
      return this.store.botsNeedsYou;
    }
    if (index === HOME_TAB_AGENTS) {
      return this.store.agentsNeedsYou;
    }
    return 0;
  }

  @Builder
  tabBarItem(tab: HomeTabItem) {
    Column({ space: 2 }) {
      Badge({
        count: this.tabBadgeCount(tab.index),
        maxCount: 99,
        position: BadgePosition.RightTop,
        style: {
          badgeColor: $r('app.color.orca_question'),
          badgeSize: 16,
          fontSize: 10,
          color: $r('app.color.orca_on_question')
        }
      }) {
        if (tab.symbolIcon !== undefined) {
          SymbolGlyph(this.activeTab === tab.index ? (tab.symbolSelectedIcon ?? tab.symbolIcon) : tab.symbolIcon)
            .fontSize(21)
            .fontColor([
              this.activeTab === tab.index ? $r('app.color.orca_blue') : $r('app.color.orca_muted')
            ])
        } else {
          Image(this.activeTab === tab.index ? (tab.selectedIcon ?? tab.icon) : tab.icon)
            .width(21)
            .height(21)
        }
      }
      .width(22)
      .height(22)

      Text(this.store.tabLabel(tab.index))
        .fontSize($r('app.float.orca_tablabel_size'))
        .fontWeight(this.activeTab === tab.index ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.activeTab === tab.index ? $r('app.color.orca_blue') : $r('app.color.orca_muted'))
        .padding({ left: 2, right: 2 })
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .maxFontScale(1.15)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('92%')
    .height(48)
    .borderRadius(20)
    .backgroundColor(this.activeTab === tab.index ? $r('app.color.orca_selected') : Color.Transparent)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .animation({ curve: OrcaMotion.SPRING_SNAPPY })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
  }

  @Builder
  newBotSheetBuilder() {
    NewBotSheet({
      store: this.store,
      rev: this.store.rev,
      initialHostId: this.resolveCreateTargetHostId(),
      onClose: () => {
        this.newBotOpen = false;
      },
      onCreated: (hostId: string, botId: string) => {
        this.newBotOpen = false;
        if (hostId && botId) {
          void this.store.openBotDetail(hostId, botId);
          this.store.openRoute({ kind: 'bot-detail', hostId: hostId, botId: botId });
        }
      }
    })
  }

  @Builder
  botsFilterSheetBuilder() {
    BotsFilterSheet({
      store: this.store,
      rev: this.store.rev,
      onClose: () => {
        this.showBotsFilterSheet = false;
      }
    })
  }

  @Builder
  agentsFilterSheetBuilder() {
    AgentsFilterSheet({
      store: this.store,
      rev: this.store.rev,
      onClose: () => {
        this.showAgentsFilterSheet = false;
      }
    })
  }

  @Builder
  feedFilterSheetBuilder() {
    FeedFilterSheet({
      store: this.store,
      rev: this.store.rev,
      onClose: () => {
        this.showFeedFilterSheet = false;
      }
    })
  }

  @Builder
  newWorkspaceSheetBuilder() {
    NewWorkspaceSheet({
      store: this.store,
      rev: this.store.rev,
      initialHostId: this.createTargetHostId || this.resolveCreateTargetHostId(),
      onClose: () => {
        this.showNewWorkspaceSheet = false;
      }
    })
  }

  @Builder
  newAgentSheetBuilder() {
    NewAgentSessionSheet({
      store: this.store,
      rev: this.store.rev,
      initialHostId: this.createTargetHostId || this.resolveCreateTargetHostId(),
      onClose: () => {
        this.showNewAgentSheet = false;
      },
      onRequestNewWorkspace: (hostId: string) => {
        this.showNewAgentSheet = false;
        this.createTargetHostId = hostId;
        this.showNewWorkspaceSheet = true;
      }
    })
  }

  private floatingTopHeaderHeightVp(tabIndex: number = -1): number {
    const searchExtra = tabIndex >= 0 && this.compactSearchExpandedTab === tabIndex ? 46 : 0;
    return this.metrics.statusBarHeightVp + 56 + searchExtra;
  }

  @Builder
  private floatingTabHeaderOverlay(tabIndex: number) {
    Stack({ alignContent: Alignment.Top }) {
      OrcaEdgeFadeBackdrop({
        edge: 'top',
        tone: 'grouped',
        heightVp: this.floatingTopHeaderHeightVp(tabIndex) + 24,
        blurHeightVp: this.floatingTopHeaderHeightVp(tabIndex),
        blurEnabled: this.activeTab === tabIndex && this.navDepth === 0
      })
      this.tabPageHeader(tabIndex)
    }
    .width('100%')
  }

  build() {
    Column() {
      Stack({ alignContent: this.isLeftHanded() ? Alignment.BottomStart : Alignment.BottomEnd }) {
        HdsTabs({ controller: this.tabsController, index: this.activeTab, barPosition: BarPosition.End }) {
          TabContent() {
            Stack({ alignContent: Alignment.Top }) {
              FeedTabView({
                store: this.store,
                rev: this.activeTab === HOME_TAB_FEED ? this.rev : 0,
                breakpoint: this.metrics.windowBreakpoint,
                inSplitPane: this.isInSplitPane(),
                topHeaderInsetVp: this.floatingTopHeaderHeightVp(HOME_TAB_FEED)
              })
                .width('100%')
                .height('100%')
              this.floatingTabHeaderOverlay(HOME_TAB_FEED)
            }
            .width('100%')
            .height('100%')
          }
          .tabBar(this.tabBarItem(HOME_TABS[HOME_TAB_FEED]))

          TabContent() {
            Stack({ alignContent: Alignment.Top }) {
              BotsTabView({
                store: this.store,
                rev: this.activeTab === HOME_TAB_BOTS ? this.rev : 0,
                breakpoint: this.metrics.windowBreakpoint,
                inSplitPane: this.isInSplitPane(),
                topHeaderInsetVp: this.floatingTopHeaderHeightVp(HOME_TAB_BOTS),
                onOpenSession: () => this.onOpenSession()
              })
                .width('100%')
                .height('100%')
              this.floatingTabHeaderOverlay(HOME_TAB_BOTS)
            }
            .width('100%')
            .height('100%')
          }
          .tabBar(this.tabBarItem(HOME_TABS[HOME_TAB_BOTS]))

          TabContent() {
            Stack({ alignContent: Alignment.Top }) {
              AgentsTabView({
                store: this.store,
                rev: this.activeTab === HOME_TAB_AGENTS ? this.rev : 0,
                breakpoint: this.metrics.windowBreakpoint,
                inSplitPane: this.isInSplitPane(),
                topHeaderInsetVp: this.floatingTopHeaderHeightVp(HOME_TAB_AGENTS),
                onOpenSession: () => this.onOpenSession()
              })
                .width('100%')
                .height('100%')
              this.floatingTabHeaderOverlay(HOME_TAB_AGENTS)
            }
            .width('100%')
            .height('100%')
          }
          .tabBar(this.tabBarItem(HOME_TABS[HOME_TAB_AGENTS]))

          TabContent() {
            Stack({ alignContent: Alignment.Top }) {
              UsageTabView({
                store: this.store,
                rev: this.activeTab === HOME_TAB_USAGE ? this.rev : 0,
                breakpoint: this.metrics.windowBreakpoint,
                inSplitPane: this.isInSplitPane(),
                active: this.activeTab === HOME_TAB_USAGE,
                topHeaderInsetVp: this.floatingTopHeaderHeightVp(),
                onOpenPairSheet: () => {
                  this.store.openPairingSheet();
                }
              })
                .width('100%')
                .height('100%')
              this.floatingTabHeaderOverlay(HOME_TAB_USAGE)
            }
            .width('100%')
            .height('100%')
          }
          .tabBar(this.tabBarItem(HOME_TABS[HOME_TAB_USAGE]))

          TabContent() {
            Stack({ alignContent: Alignment.Top }) {
              MeTabView({
                store: this.store,
                rev: this.activeTab === HOME_TAB_ME ? this.rev : 0,
                breakpoint: this.metrics.windowBreakpoint,
                inSplitPane: this.isInSplitPane(),
                navDepth: this.navDepth,
                topHeaderInsetVp: this.floatingTopHeaderHeightVp(),
                onOpenPairSheet: () => {
                  this.store.openPairingSheet();
                }
              })
                .width('100%')
                .height('100%')
              this.floatingTabHeaderOverlay(HOME_TAB_ME)
            }
            .width('100%')
            .height('100%')
          }
          .tabBar(this.tabBarItem(HOME_TABS[HOME_TAB_ME]))
        }
        .vertical(false)
        .scrollable(false)
        .animationDuration(0)
        .barOverlap(true)
        .barPosition(BarPosition.End)
        .divider({ mode: DividerMode.NONE, style: { strokeWidth: 0, color: Color.Transparent } })
        .attributeModifier(this.tabsModifier)
        .onAppear(() => {
          try {
            this.tabsController.preloadItems([HOME_TAB_BOTS, HOME_TAB_AGENTS, HOME_TAB_USAGE, HOME_TAB_ME]);
          } catch {
            // Ignore on SDKs/environments where preloadItems is unavailable
          }
        })
        .onChange((index: number) => {
          if (index >= 0 && index < HOME_TABS.length) {
            if (index !== this.activeTab) {
              this.closeFilterSheets();
            }
            this.activeTab = index;
            this.store.setActiveTab(index);
          }
        })
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.orca_grouped'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .bindSheet(
          this.showFeedFilterSheet!!,
          this.feedFilterSheetBuilder(),
          orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.FIT_CONTENT)
        )

        if (this.shouldShowPrimaryFab()) {
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(OrcaIconSize.XXL)
              .fontWeight(FontWeight.Medium)
              .fontColor([$r('app.color.orca_button_primary_fg')])
              .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP), this.fabBounce)
          }
          .width(56)
          .height(56)
          .margin(this.fabMargin())
          .animation({ curve: OrcaMotion.SPRING_BOUNCY })
          .transition(
            TransitionEffect.OPACITY.animation({ duration: 140, curve: Curve.EaseOut })
              .combine(TransitionEffect.scale({ x: 0.88, y: 0.88 }).animation({ duration: 140, curve: Curve.EaseOut }))
          )
          .stateEffect(false)
          .backgroundColor($r('app.color.orca_button_primary_bg'))
          .stateStyles({
            normal: {
              .opacity(1)
            },
            pressed: {
              .opacity(0.86)
            }
          })
          .shadow(OrcaShadow.FAB)
          .accessibilityText(
            this.activeTab === HOME_TAB_BOTS
              ? t('home.harmony.newBot')
              : t('home.harmony.newAgentSession')
          )
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .hoverEffect(HoverEffect.Scale)
          .onClick(() => this.triggerPrimaryFab())
        }

        // Dedicated 0x0 sheet anchors so each bindSheet has its own node
        Column().width(0).height(0)
          .bindSheet(
            this.newBotOpen!!,
            this.newBotSheetBuilder(),
            orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.LARGE)
          )
        Column().width(0).height(0)
          .bindSheet(
            this.showBotsFilterSheet!!,
            this.botsFilterSheetBuilder(),
            orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.FIT_CONTENT)
          )
        Column().width(0).height(0)
          .bindSheet(
            this.showAgentsFilterSheet!!,
            this.agentsFilterSheetBuilder(),
            orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.FIT_CONTENT)
          )
        Column().width(0).height(0)
          .bindSheet(
            this.showNewWorkspaceSheet!!,
            this.newWorkspaceSheetBuilder(),
            orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.LARGE)
          )
        Column().width(0).height(0)
          .bindSheet(
            this.showNewAgentSheet!!,
            this.newAgentSheetBuilder(),
            orcaSheetOptions(this.metrics.windowBreakpoint, SheetSize.LARGE)
          )
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .onAreaChange((_old: Area, area: Area) => {
      const rawWidth = Number(area.width);
      if (rawWidth > 0) {
        const bucketWidth = Math.floor(rawWidth / 8) * 8;
        const quantizedWidth = bucketWidth > 0 ? bucketWidth : Math.floor(rawWidth);
        if (quantizedWidth !== this.localWidthVp) {
          this.localWidthVp = quantizedWidth;
          this.updateTabsModifier();
        }
      }
    })
    .keyboardShortcut('1', [ModifierKey.CTRL], () => {
      this.selectTab(HOME_TAB_FEED);
    })
    .keyboardShortcut('2', [ModifierKey.CTRL], () => {
      this.selectTab(HOME_TAB_BOTS);
    })
    .keyboardShortcut('3', [ModifierKey.CTRL], () => {
      this.selectTab(HOME_TAB_AGENTS);
    })
    .keyboardShortcut('4', [ModifierKey.CTRL], () => {
      this.selectTab(HOME_TAB_USAGE);
    })
    .keyboardShortcut('5', [ModifierKey.CTRL], () => {
      this.selectTab(HOME_TAB_ME);
    })
    .keyboardShortcut('k', [ModifierKey.CTRL], () => {
      this.searchTrigger++;
    })
  }
}

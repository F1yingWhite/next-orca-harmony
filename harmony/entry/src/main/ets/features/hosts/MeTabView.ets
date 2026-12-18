import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import { showToastMessage } from '../../ui/Feedback';
import { OrcaGroupedCard, OrcaPrimaryButton } from '../../ui/OrcaPrimitives';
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
  responsiveSectionGap
} from '../../ui/OrcaTheme';
import { OrcaPullRefreshIndicator, OrcaPullRefreshState, orcaEmptyRefreshBuilder } from '../../ui/StatusViews';
import { SettingsMenuSections } from '../settings/SettingsMenuSections';

@ComponentV2
export struct MeTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param navDepth: number = 0;
  @Param topHeaderInsetVp: number = 0;
  @Event onOpenPairSheet: () => void = () => {};

  @Local private refreshing: boolean = false;
  private readonly pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  private refreshInFlight: boolean = false;
  @Local private overviewHovered: boolean = false;
  @Local private activeSettingsRoute: string = '';

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly scrollController: Scroller = new Scroller();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  @Monitor('navDepth')
  onNavDepthChanged(): void {
    if (this.navDepth <= 0) {
      this.activeSettingsRoute = '';
    }
  }

  private openSettingsRoute(route: string): void {
    this.activeSettingsRoute = route;
    this.store.openRoute({ kind: 'settings', route: route });
  }

  private async handleRefreshAll(): Promise<void> {
    if (this.refreshInFlight) {
      return;
    }
    this.refreshInFlight = true;
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
      if (embeddedTailscaleService.isAvailable()) {
        void embeddedTailscaleService.refreshStatus();
      }
      if (!this.store.demoModeEnabled) {
        showToastMessage(
          t('hosts.tab.refreshed'),
          1800,
          this.getUIContext()
        );
      }
    } finally {
      this.refreshInFlight = false;
      this.refreshing = false;
      this.pullState.reset();
    }
  }

  @Builder
  private deviceOverviewCard() {
    OrcaGroupedCard() {
      Column({ space: 0 }) {
        Row({ space: OrcaSpacing.MD }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.computer'))
              .fontSize(OrcaIconSize.XXL)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width(46)
          .height(46)
          .borderRadius(OrcaRadius.SURFACE)
          .backgroundColor($r('app.color.orca_accent'))

          Column({ space: OrcaSpacing.XXS }) {
            Text(t('hosts.tab.noPairedDevices'))
              .fontSize($r('app.float.orca_navtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(t('home.emptyState.openSettingsMobile'))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding(OrcaSpacing.LG)
        .alignItems(VerticalAlign.Center)
        .stateStyles({
          normal: { .backgroundColor(this.overviewHovered ? $r('app.color.orca_accent') : Color.Transparent) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
        .hoverEffect(HoverEffect.Highlight)
        .onHover((isHover: boolean) => {
          this.overviewHovered = isHover;
        })
        .accessibilityGroup(true)
        .onClick(() => {
          this.store.kits?.haptics.impact('selection');
          this.onOpenPairSheet();
        })

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

        Column() {
          OrcaPrimaryButton({
            label: t('hosts.tab.addDevice'),
            leadingSymbol: $r('sys.symbol.plus'),
            buttonHeight: OrcaTouch.COMPACT_CHIP,
            onTap: () => {
              this.onOpenPairSheet();
            }
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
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
              if (this.store.hosts.length === 0) {
                this.deviceOverviewCard()
              }

              SettingsMenuSections({
                store: this.store,
                rev: this.rev,
                showDevicesAndWorkspaces: true,
                inSplitPane: this.inSplitPane,
                navDepth: this.navDepth,
                activeSettingsRoute: this.activeSettingsRoute,
                refreshing: this.refreshing,
                sectionGap: responsiveSectionGap(this.effectiveBreakpoint()),
                onSelectRoute: (route: string) => this.openSettingsRoute(route)
              })
            }
            .width('100%')
            .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
            .padding({
              left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
              right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
              top: this.topHeaderInsetVp + OrcaSpacing.MD,
              bottom: floatingTabBottomClearance(this.windowMetrics.navIndicatorHeightVp) + OrcaSpacing.XL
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
      .onRefreshing(() => void this.handleRefreshAll())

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
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

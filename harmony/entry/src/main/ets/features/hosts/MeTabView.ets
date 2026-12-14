import { t } from '../../i18n/harmony-i18n';
import {
  BreakpointType,
  ROUTE_SETTINGS_ABOUT,
  ROUTE_SETTINGS_APPEARANCE,
  ROUTE_SETTINGS_DEMO_MODE,
  ROUTE_SETTINGS_DEVICES,
  ROUTE_SETTINGS_DIAGNOSTICS,
  ROUTE_SETTINGS_NOTIFICATIONS,
  ROUTE_SETTINGS_SECURITY,
  ROUTE_SETTINGS_TAILSCALE,
  ROUTE_SETTINGS_TERMINAL,
  ROUTE_SETTINGS_WORKSPACES
} from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { DefaultAgentViewPreference } from '../../persistence/settings-store';
import { APP_VERSION, DEMO_MODE_AVAILABLE } from '../../protocol/build-info';
import { AppStore } from '../../state/AppStore';
import { isDemoModeEffective } from '../../state/demo-mode-mask';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import { showToastMessage } from '../../ui/Feedback';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton
} from '../../ui/OrcaPrimitives';
import { OrcaActivityPill, OrcaLiveState } from '../../ui/OrcaStatusIndicator';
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
import { StatusDot } from '../../ui/StatusViews';
import { SettingsRowItem } from '../../ui/SwipeRows';
import { DefaultAgentViewCard } from '../settings/DefaultAgentViewCard';
import { countConnectedHosts } from './host-device-actions';

@ComponentV2
export struct MeTabView {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onOpenPairSheet: () => void = () => {};

  @Local private refreshing: boolean = false;
  @Local private tailscaleSnap: TailscaleStateSnapshot = createInitialTailscaleSnapshot();
  @Local private overviewHovered: boolean = false;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private readonly scrollController: Scroller = new Scroller();
  private unsubscribeTailscale: (() => void) | null = null;

  aboutToAppear(): void {
    this.tailscaleSnap = embeddedTailscaleService.getSnapshot();
    this.unsubscribeTailscale = embeddedTailscaleService.onStateChange((next: TailscaleStateSnapshot) => {
      this.tailscaleSnap = next;
    });
  }

  aboutToDisappear(): void {
    if (this.unsubscribeTailscale) {
      this.unsubscribeTailscale();
      this.unsubscribeTailscale = null;
    }
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  @Computed
  get workspaceCount(): number {
    let totalWorkspaces = 0;
    for (const host of this.store.hosts) {
      totalWorkspaces += this.store.hostSummary(host).worktreeCount;
    }
    return totalWorkspaces;
  }

  @Computed
  get connectedCount(): number {
    return countConnectedHosts(this.store.hosts, this.store.connectedIds);
  }

  private hostsPreviewLine(): string {
    const hosts = this.store.hosts;
    if (hosts.length === 0) {
      return t('home.emptyState.openSettingsMobile');
    }
    const names = hosts.slice(0, 2).map((host: PairedHost) => this.store.displayHostName(host.id, host.name));
    if (hosts.length > 2) {
      return `${names.join(' · ')} +${hosts.length - 2}`;
    }
    return names.join(' · ');
  }

  private overviewDotState(): string {
    if (this.refreshing) {
      return 'working';
    }
    if (this.connectedCount > 0) {
      return 'connected';
    }
    return 'inactive';
  }

  private overviewLiveState(): OrcaLiveState {
    if (this.refreshing) {
      return 'working';
    }
    if (this.connectedCount > 0) {
      return 'completed';
    }
    return 'offline';
  }

  private overviewStatusLabel(): string {
    if (this.refreshing) {
      return t('hosts.tab.refreshingShort');
    }
    if (this.connectedCount > 0) {
      return t('settings.harmony.menu.tailscaleConnected');
    }
    return t('settings.harmony.menu.tailscaleNotConnected');
  }

  private tailscaleTrailingText(): string {
    if (isDemoModeEffective(this.store.demoModeEnabled)) {
      return '100.64.•••.•••';
    }
    if (this.tailscaleSnap.state === 'running') {
      return this.store.displayIp(this.tailscaleSnap.selfIp) || t('settings.harmony.menu.tailscaleConnected');
    }
    if (this.tailscaleSnap.state === 'starting' || this.tailscaleSnap.state === 'needs-login') {
      return tailscaleStatusLabel(this.tailscaleSnap.state, this.store.language);
    }
    return t('settings.harmony.menu.tailscaleNotConnected');
  }

  private tailscaleSubtitleText(): string {
    if (isDemoModeEffective(this.store.demoModeEnabled)) {
      return 'demo-tailnet.ts.net';
    }
    if (this.tailscaleSnap.state === 'running' && this.tailscaleSnap.tailnetName) {
      return this.store.displayTailnet(this.tailscaleSnap.tailnetName);
    }
    return t('settings.harmony.menu.tailscaleSubtitle');
  }

  private openSettingsRoute(route: string): void {
    this.store.openRoute({ kind: 'settings', route: route });
  }

  private async handleRefreshAll(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    try {
      await this.store.refreshAllHosts();
      if (!this.store.demoModeEnabled) {
        showToastMessage(
          t('hosts.tab.refreshed'),
          1800,
          this.getUIContext()
        );
      }
    } finally {
      this.refreshing = false;
    }
  }

  private isZh(): boolean {
    return this.store.language.toLowerCase().startsWith('zh');
  }

  @Builder
  private sectionLabel(title: string) {
    Text(title)
      .fontSize($r('app.float.orca_sectionheader_size'))
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.orca_muted'))
      .width('100%')
      .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })
  }

  @Builder
  private rowDivider() {
    Divider()
      .color($r('app.color.orca_separator'))
      .strokeWidth(0.5)
      .margin({ left: 60, right: OrcaSpacing.LG })
  }

  @Builder
  private deviceOverviewCard() {
    OrcaGroupedCard() {
      Column({ space: 0 }) {
        Row({ space: OrcaSpacing.MD }) {
          Stack({ alignContent: Alignment.BottomEnd }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.computer'))
                .fontSize(OrcaIconSize.XXL)
                .fontColor([this.connectedCount > 0 ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
            }
            .width(46)
            .height(46)
            .borderRadius(OrcaRadius.SURFACE)
            .backgroundColor($r('app.color.orca_accent'))

            if (this.store.hosts.length > 0) {
              Stack({ alignContent: Alignment.Center }) {
                StatusDot({
                  state: this.overviewDotState(),
                  dotSize: 8
                })
              }
              .width(14)
              .height(14)
              .borderRadius(7)
              .backgroundColor($r('app.color.orca_card'))
              .translate({ x: 3, y: 3 })
            }
          }
          .width(46)
          .height(46)

          Column({ space: OrcaSpacing.XXS }) {
            Text(
              this.store.hosts.length === 0
                ? t('hosts.tab.noPairedDevices')
                : t('hosts.tab.connectedProgress', buildI18nParams('connected', this.connectedCount, 'total', this.store.hosts.length))
            )
              .fontSize($r('app.float.orca_navtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(this.hostsPreviewLine())
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(this.store.hosts.length === 0 ? 2 : 1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            if (this.store.hosts.length > 0 && this.effectiveBreakpoint() === 'sm') {
              OrcaActivityPill({
                state: this.overviewLiveState(),
                label: this.overviewStatusLabel(),
                compact: true
              })
            }
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .alignItems(HorizontalAlign.Start)

          if (this.store.hosts.length > 0) {
            Row({ space: OrcaSpacing.XS }) {
              if (this.effectiveBreakpoint() !== 'sm') {
                OrcaActivityPill({
                  state: this.overviewLiveState(),
                  label: this.overviewStatusLabel(),
                  compact: true
                })
              }
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(OrcaIconSize.MD)
                .fontColor([$r('app.color.orca_muted')])
            }
            .alignItems(VerticalAlign.Center)
          }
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
          if (this.store.hosts.length > 0) {
            this.openSettingsRoute(ROUTE_SETTINGS_DEVICES);
          } else {
            this.onOpenPairSheet();
          }
        })

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

        if (this.store.hosts.length === 0) {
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
        } else {
          Row({ space: OrcaSpacing.SM }) {
            Column() {
              OrcaSecondaryButton({
                label: this.refreshing ? t('hosts.tab.refreshingShort') : t('hosts.tab.refresh'),
                leadingSymbol: $r('sys.symbol.arrow_clockwise'),
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                isEnabled: !this.refreshing,
                onTap: () => {
                  void this.handleRefreshAll();
                }
              })
            }
            .layoutWeight(1)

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
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
        }
      }
      .width('100%')
    }
  }

  build() {
    Column() {
      Refresh({ refreshing: this.refreshing!! }) {
        Scroll(this.scrollController) {
          Column() {
            Column({ space: responsiveSectionGap(this.effectiveBreakpoint()) }) {
              this.deviceOverviewCard()

              // Group 1: Workspaces, paired devices, and Tailscale
              Column() {
                this.sectionLabel(this.isZh() ? '工作区与连接' : 'Workspaces & Network')
                OrcaGroupedCard() {
                  SettingsRowItem({
                    title: t('home.tabs.workspaces'),
                    subtitle: t('home.workspaces.meEntrySubtitle'),
                    trailingValue: this.workspaceCount > 0 ? String(this.workspaceCount) : '',
                    leadingSymbol: $r('sys.symbol.folder'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_WORKSPACES)
                  })
                  this.rowDivider()
                  SettingsRowItem({
                    title: t('hosts.tab.myDevices'),
                    subtitle: t('hosts.tab.subtitle'),
                    trailingValue: this.store.hosts.length > 0
                      ? `${this.connectedCount}/${this.store.hosts.length}`
                      : t('hosts.devices.noPaired'),
                    leadingSymbol: $r('sys.symbol.desktop'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_DEVICES)
                  })
                  this.rowDivider()
                  SettingsRowItem({
                    title: 'Tailscale',
                    subtitle: this.tailscaleSubtitleText(),
                    trailingValue: this.tailscaleTrailingText(),
                    leadingSymbol: $r('sys.symbol.link'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_TAILSCALE)
                  })
                }
              }
              .width('100%')

              // Group 2: General preferences (Default agent view + Appearance, Notifications, Terminal)
              Column() {
                this.sectionLabel(t('settings.harmony.menu.general'))
                OrcaGroupedCard() {
                  DefaultAgentViewCard({
                    selected: this.store.settingsState.defaultAgentView,
                    language: this.store.language,
                    onSelect: (next: DefaultAgentViewPreference) => {
                      this.store.settingsState.setDefaultAgentView(next);
                    }
                  })
                  Divider()
                    .color($r('app.color.orca_separator'))
                    .strokeWidth(0.5)
                    .margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
                  SettingsRowItem({
                    title: t('settings.menuItems.appearance'),
                    leadingSymbol: $r('sys.symbol.paintpalette'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_APPEARANCE)
                  })
                  this.rowDivider()
                  SettingsRowItem({
                    title: t('settings.harmony.menu.notificationsTitle'),
                    subtitle: t('settings.harmony.menu.notificationsSubtitle'),
                    leadingSymbol: $r('sys.symbol.bell_fill'),
                    leadingSymbolColor: $r('app.color.orca_question'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_NOTIFICATIONS)
                  })
                  this.rowDivider()
                  SettingsRowItem({
                    title: t('settings.menuItems.terminal'),
                    leadingSymbol: OrcaIcons.TUI,
                    leadingSymbolColor: $r('app.color.orca_foreground'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_TERMINAL)
                  })
                }
              }
              .width('100%')

              // Group 3: Security, diagnostics, and About
              Column() {
                this.sectionLabel(this.isZh() ? '安全与支持' : 'Security & Support')
                OrcaGroupedCard() {
                  SettingsRowItem({
                    title: t('settings.harmony.menu.securityTitle'),
                    subtitle: t('settings.harmony.menu.securitySubtitle'),
                    trailingValue: this.store.biometricGuardEnabled
                      ? t('settings.harmony.menu.on')
                      : t('settings.harmony.menu.off'),
                    leadingSymbol: $r('sys.symbol.checkmark_shield_fill'),
                    leadingSymbolColor: $r('app.color.orca_done'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_SECURITY)
                  })
                  if (DEMO_MODE_AVAILABLE) {
                    this.rowDivider()
                    SettingsRowItem({
                      title: t('settings.harmony.menu.demoModeTitle'),
                      subtitle: t('settings.harmony.menu.demoModeSubtitle'),
                      trailingValue: this.store.demoModeEnabled
                        ? t('settings.harmony.menu.on')
                        : t('settings.harmony.menu.off'),
                      leadingSymbol: $r('sys.symbol.eye_slash'),
                      leadingSymbolColor: $r('app.color.orca_blue'),
                      grouped: true,
                      onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_DEMO_MODE)
                    })
                  }
                  this.rowDivider()
                  SettingsRowItem({
                    title: t('settings.harmony.menu.diagnosticsTitle'),
                    subtitle: t('settings.harmony.menu.diagnosticsSubtitle'),
                    leadingSymbol: $r('sys.symbol.wrench_and_screwdriver'),
                    leadingSymbolColor: $r('app.color.orca_status_purple'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_DIAGNOSTICS)
                  })
                  this.rowDivider()
                  SettingsRowItem({
                    title: t('settings.menuItems.about'),
                    trailingValue: `v${APP_VERSION}`,
                    leadingSymbol: $r('sys.symbol.info_circle'),
                    leadingSymbolColor: $r('app.color.orca_muted'),
                    grouped: true,
                    onTap: () => this.openSettingsRoute(ROUTE_SETTINGS_ABOUT)
                  })
                }
              }
              .width('100%')
            }
            .width('100%')
            .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
            .padding({
              left: horizontalInset(this.effectiveBreakpoint()),
              right: horizontalInset(this.effectiveBreakpoint()),
              top: OrcaSpacing.SM,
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
        .fadingEdge(true)
        .edgeEffect(EdgeEffect.Spring)
      }
      .layoutWeight(1)
      .width('100%')
      .onRefreshing(() => void this.handleRefreshAll())
    }
    .width('100%')
    .height('100%')
  }
}

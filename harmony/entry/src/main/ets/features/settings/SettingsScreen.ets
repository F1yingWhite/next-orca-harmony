import { t } from '../../i18n/harmony-i18n';
import {
  BreakpointType,
  ROUTE_SETTINGS_ABOUT,
  ROUTE_SETTINGS_APPEARANCE,
  ROUTE_SETTINGS_DEMO_MODE,
  ROUTE_SETTINGS_DIAGNOSTICS,
  ROUTE_SETTINGS_NOTIFICATIONS,
  ROUTE_SETTINGS_SECURITY,
  ROUTE_SETTINGS_TAILSCALE,
  ROUTE_SETTINGS_TERMINAL
} from '../../navigation/Routes';
import { APP_VERSION, DEMO_MODE_AVAILABLE } from '../../protocol/build-info';
import { AppStore } from '../../state/AppStore';
import { isDemoModeEffective } from '../../state/demo-mode-mask';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import {
  OrcaSpacing,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar } from '../../ui/StatusViews';
import { SettingsRowItem } from '../../ui/SwipeRows';
import { DefaultAgentViewCard } from './DefaultAgentViewCard';

@ComponentV2
export struct SettingsScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onNavigate: (route: string) => void = () => {};

  @Local private tailscaleSnap: TailscaleStateSnapshot = createInitialTailscaleSnapshot();

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private unsubscribeTailscale: (() => void) | null = null;

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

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

  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('common.settings'),
        onBack: () => this.onBack()
      })

      Scroll() {
        Column() {
          Column({ space: OrcaSpacing.LG }) {
            // Network group (global Tailscale)
            Column() {
              Text(t('settings.harmony.menu.network'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                SettingsRowItem({
                  title: 'Tailscale',
                  subtitle: this.tailscaleSubtitleText(),
                  trailingValue: this.tailscaleTrailingText(),
                  leadingSymbol: $r('sys.symbol.link'),
                  leadingSymbolColor: $r('app.color.orca_blue'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_TAILSCALE)
                })
              }
            }
            .width('100%')

            // Default agent view (explicit Chat UI vs TUI choice)
            Column() {
              Text(t('home.tabs.agents'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                DefaultAgentViewCard({
                  selected: this.store.settingsState.defaultAgentView,
                  language: this.store.language,
                  onSelect: (next) => {
                    this.store.settingsState.setDefaultAgentView(next);
                  }
                })
              }
            }
            .width('100%')

            // General group
            Column() {
              Text(t('settings.harmony.menu.general'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                SettingsRowItem({
                  title: t('settings.menuItems.appearance'),
                  leadingSymbol: $r('sys.symbol.paintpalette'),
                  leadingSymbolColor: $r('app.color.orca_blue'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_APPEARANCE)
                })
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 60, right: OrcaSpacing.LG })
                SettingsRowItem({
                  title: t('settings.harmony.menu.notificationsTitle'),
                  subtitle: t('settings.harmony.menu.notificationsSubtitle'),
                  leadingSymbol: $r('sys.symbol.bell_fill'),
                  leadingSymbolColor: $r('app.color.orca_question'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_NOTIFICATIONS)
                })
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 60, right: OrcaSpacing.LG })
                SettingsRowItem({
                  title: t('settings.menuItems.terminal'),
                  leadingSymbol: OrcaIcons.TUI,
                  leadingSymbolColor: $r('app.color.orca_foreground'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_TERMINAL)
                })
              }
            }
            .width('100%')

            // Security & Diagnostics group
            Column() {
              Text(t('settings.harmony.menu.securityAndDiagnostics'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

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
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_SECURITY)
                })
                if (DEMO_MODE_AVAILABLE) {
                  Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 60, right: OrcaSpacing.LG })
                  SettingsRowItem({
                    title: t('settings.harmony.menu.demoModeTitle'),
                    subtitle: t('settings.harmony.menu.demoModeSubtitle'),
                    trailingValue: this.store.demoModeEnabled
                      ? t('settings.harmony.menu.on')
                      : t('settings.harmony.menu.off'),
                    leadingSymbol: $r('sys.symbol.eye_slash'),
                    leadingSymbolColor: $r('app.color.orca_blue'),
                    grouped: true,
                    onTap: () => this.onNavigate(ROUTE_SETTINGS_DEMO_MODE)
                  })
                }
                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: 60, right: OrcaSpacing.LG })
                SettingsRowItem({
                  title: t('settings.harmony.menu.diagnosticsTitle'),
                  subtitle: t('settings.harmony.menu.diagnosticsSubtitle'),
                  leadingSymbol: $r('sys.symbol.wrench_and_screwdriver'),
                  leadingSymbolColor: $r('app.color.orca_status_purple'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_DIAGNOSTICS)
                })
              }
            }
            .width('100%')

            // About group
            Column() {
              Text(t('settings.harmony.menu.about'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                SettingsRowItem({
                  title: t('settings.menuItems.about'),
                  trailingValue: `v${APP_VERSION}`,
                  leadingSymbol: $r('sys.symbol.info_circle'),
                  leadingSymbolColor: $r('app.color.orca_muted'),
                  grouped: true,
                  onTap: () => this.onNavigate(ROUTE_SETTINGS_ABOUT)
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
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }
}

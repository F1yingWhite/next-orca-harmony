import { t, tDynamic } from '../../i18n/harmony-i18n';
import {
  ROUTE_AUTOMATIONS,
  ROUTE_SETTINGS_ABOUT,
  ROUTE_SETTINGS_APPEARANCE,
  ROUTE_SETTINGS_BROWSER,
  ROUTE_SETTINGS_CHAT,
  ROUTE_SETTINGS_DEFAULT_AGENT_VIEW,
  ROUTE_SETTINGS_DEMO_MODE,
  ROUTE_SETTINGS_DEVICES,
  ROUTE_SETTINGS_DIAGNOSTICS,
  ROUTE_SETTINGS_NOTIFICATIONS,
  ROUTE_SETTINGS_SECURITY,
  ROUTE_SETTINGS_TAILSCALE,
  ROUTE_SETTINGS_TERMINAL,
  ROUTE_SETTINGS_VOICE,
  ROUTE_SETTINGS_WORKSPACES
} from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { APP_VERSION, DEMO_MODE_AVAILABLE } from '../../protocol/build-info';
import { AppStore } from '../../state/AppStore';
import { isDemoModeEffective } from '../../state/demo-mode-mask';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import { OrcaIcons } from '../../ui/OrcaIcons';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import {
  OrcaSettingsDivider,
  OrcaSettingsSection,
  SETTINGS_DIVIDER_INSET_ICON
} from '../../ui/OrcaSettingsShell';
import { OrcaSpacing } from '../../ui/OrcaTheme';
import { SettingsRowItem } from '../../ui/SwipeRows';
import { countConnectedHosts } from '../hosts/host-device-actions';

@ComponentV2
struct SettingsDestinationRow {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param trailingValue: string = '';
  @Param leadingSymbol: Resource = $r('sys.symbol.gearshape');
  @Param leadingSymbolColor: Resource = $r('app.color.orca_blue');
  @Param trailingDotColor: Resource | null = null;
  @Param selected: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Column() {
      SettingsRowItem({
        title: this.title,
        subtitle: this.subtitle,
        trailingValue: this.trailingValue,
        trailingDotColor: this.trailingDotColor,
        leadingSymbol: this.leadingSymbol,
        leadingSymbolColor: this.leadingSymbolColor,
        grouped: true,
        onTap: () => this.onTap()
      })
    }
    .width('100%')
    .backgroundColor(this.selected ? $r('app.color.orca_selected') : Color.Transparent)
    .borderWidth({
      left: this.selected ? 3 : 0,
      right: 0,
      top: 0,
      bottom: 0
    })
    .borderColor(this.selected ? $r('app.color.orca_blue') : Color.Transparent)
    .attributeModifier(orcaPointLight('row'))
  }
}

@ComponentV2
export struct SettingsMenuSections {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param showDevicesAndWorkspaces: boolean = true;
  @Param inSplitPane: boolean = false;
  @Param navDepth: number = 0;
  @Param activeSettingsRoute: string = '';
  @Param refreshing: boolean = false;
  @Param sectionGap: number = OrcaSpacing.LG;
  @Event onSelectRoute: (route: string) => void = () => {};

  @Local private tailscaleSnap: TailscaleStateSnapshot = createInitialTailscaleSnapshot();
  private unsubscribeTailscale: (() => void) | null = null;

  aboutToAppear(): void {
    this.tailscaleSnap = embeddedTailscaleService.getSnapshot();
    this.unsubscribeTailscale = embeddedTailscaleService.onStateChange((next: TailscaleStateSnapshot) => {
      this.tailscaleSnap = next;
    });
    if (embeddedTailscaleService.isAvailable()) {
      void embeddedTailscaleService.refreshStatus();
    }
  }

  aboutToDisappear(): void {
    if (this.unsubscribeTailscale) {
      this.unsubscribeTailscale();
      this.unsubscribeTailscale = null;
    }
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

  private isRouteSelected(route: string): boolean {
    return this.inSplitPane && this.navDepth > 0 && this.activeSettingsRoute === route;
  }

  private hostsPreviewLine(): string {
    const hosts = this.store.hosts;
    if (hosts.length === 0) {
      return '';
    }
    const names = hosts.slice(0, 2).map((host: PairedHost) => this.store.displayHostName(host.id, host.name));
    if (hosts.length > 2) {
      return `${names.join(' · ')} +${hosts.length - 2}`;
    }
    return names.join(' · ');
  }

  private deviceStatusDotColor(): Resource {
    if (this.refreshing) {
      return $r('app.color.orca_working');
    }
    if (this.connectedCount > 0) {
      return $r('app.color.orca_done');
    }
    return $r('app.color.orca_muted');
  }

  private deviceStatusLabel(): string {
    if (this.refreshing) {
      return t('hosts.tab.refreshingShort');
    }
    if (this.connectedCount > 0) {
      return t('transport.state.connected');
    }
    return t('platform.state.notConnected');
  }

  private tailscaleStatusDotColor(): Resource {
    if (isDemoModeEffective(this.store.demoModeEnabled) || this.tailscaleSnap.state === 'running') {
      return $r('app.color.orca_done');
    }
    if (this.tailscaleSnap.state === 'starting' || this.tailscaleSnap.state === 'needs-login') {
      return $r('app.color.orca_working');
    }
    return $r('app.color.orca_muted');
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
    return '';
  }

  private defaultAgentViewLabel(): string {
    if (this.store.settingsState.defaultAgentView === 'chat') {
      return t('settings.harmony.menu.chatUi');
    }
    return t('settings.harmony.defaultAgentView.tuiTitle');
  }

  private browserLinkModeShortLabel(): string {
    const mode = this.store.settingsState.browserLinkMode;
    if (mode === 'orca-browser') {
      return tDynamic('settings.browserSettingsScreen.desktopBrowser', undefined, 'Desktop');
    }
    if (mode === 'phone-browser') {
      return tDynamic('settings.browserSettingsScreen.phoneBrowser', undefined, 'Phone');
    }
    return tDynamic('settings.browserSettingsScreen.askEachTime', undefined, 'Ask');
  }

  build() {
    Column({ space: this.sectionGap }) {
      if (this.showDevicesAndWorkspaces) {
        OrcaSettingsSection({ title: t('settings.harmony.menu.devicesAndWorkspaces') }) {
          SettingsDestinationRow({
            title: t('hosts.tab.myDevices'),
            subtitle: this.hostsPreviewLine(),
            trailingValue: this.store.hosts.length > 0
              ? `${this.connectedCount}/${this.store.hosts.length} · ${this.deviceStatusLabel()}`
              : t('hosts.devices.noPaired'),
            trailingDotColor: this.store.hosts.length > 0 ? this.deviceStatusDotColor() : null,
            leadingSymbol: $r('sys.symbol.desktop'),
            leadingSymbolColor: $r('app.color.orca_blue'),
            selected: this.isRouteSelected(ROUTE_SETTINGS_DEVICES),
            onTap: () => this.onSelectRoute(ROUTE_SETTINGS_DEVICES)
          })
          OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
          SettingsDestinationRow({
            title: t('home.tabs.workspaces'),
            trailingValue: this.store.hosts.length > 0 ? String(this.workspaceCount) : '',
            leadingSymbol: $r('sys.symbol.folder'),
            leadingSymbolColor: $r('app.color.orca_question'),
            selected: this.isRouteSelected(ROUTE_SETTINGS_WORKSPACES),
            onTap: () => this.onSelectRoute(ROUTE_SETTINGS_WORKSPACES)
          })
          OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
          SettingsDestinationRow({
            title: tDynamic('bots.tabs.automations', undefined, 'Automations'),
            leadingSymbol: OrcaIcons.AUTOMATIONS,
            leadingSymbolColor: $r('app.color.orca_status_purple'),
            selected: this.isRouteSelected(ROUTE_AUTOMATIONS),
            onTap: () => this.onSelectRoute(ROUTE_AUTOMATIONS)
          })
        }
      }

      OrcaSettingsSection({ title: t('settings.harmony.menu.network') }) {
        SettingsDestinationRow({
          title: 'Tailscale',
          subtitle: this.tailscaleSubtitleText(),
          trailingValue: this.tailscaleTrailingText(),
          trailingDotColor: this.tailscaleStatusDotColor(),
          leadingSymbol: $r('sys.symbol.link'),
          leadingSymbolColor: $r('app.color.orca_done'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_TAILSCALE),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_TAILSCALE)
        })
      }

      OrcaSettingsSection({ title: t('settings.harmony.menu.general') }) {
        SettingsDestinationRow({
          title: t('settings.harmony.menu.defaultAgentView'),
          trailingValue: this.defaultAgentViewLabel(),
          leadingSymbol: $r('sys.symbol.rectangle_on_rectangle'),
          leadingSymbolColor: $r('app.color.orca_blue'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_DEFAULT_AGENT_VIEW),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_DEFAULT_AGENT_VIEW)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: t('settings.menuItems.appearance'),
          trailingValue: this.store.themeName(this.store.themeIndex),
          leadingSymbol: $r('sys.symbol.paintpalette'),
          leadingSymbolColor: $r('app.color.orca_status_purple'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_APPEARANCE),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_APPEARANCE)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: tDynamic('settings.menuItems.chat', undefined, 'Chat'),
          trailingValue: `${this.store.settingsState.chatTextSize}pt`,
          leadingSymbol: OrcaIcons.CHAT,
          leadingSymbolColor: $r('app.color.orca_blue'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_CHAT),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_CHAT)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: tDynamic('settings.voiceSettingsScreen.title', undefined, 'Voice'),
          trailingValue: this.store.settingsState.voiceDictationEnabled
            ? t('settings.harmony.menu.on')
            : t('settings.harmony.menu.off'),
          leadingSymbol: OrcaIcons.VOICE,
          leadingSymbolColor: $r('app.color.orca_done'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_VOICE),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_VOICE)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: tDynamic('settings.browserSettingsScreen.title', undefined, 'Browser'),
          trailingValue: this.browserLinkModeShortLabel(),
          leadingSymbol: OrcaIcons.BROWSER,
          leadingSymbolColor: $r('app.color.orca_blue'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_BROWSER),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_BROWSER)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: t('settings.harmony.menu.notificationsTitle'),
          trailingValue: this.store.notificationsEnabled
            ? t('settings.harmony.menu.on')
            : t('settings.harmony.menu.off'),
          leadingSymbol: $r('sys.symbol.bell_fill'),
          leadingSymbolColor: $r('app.color.orca_question'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_NOTIFICATIONS),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_NOTIFICATIONS)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: t('settings.menuItems.terminal'),
          trailingValue: `${this.store.terminalFont}pt`,
          leadingSymbol: OrcaIcons.TUI,
          leadingSymbolColor: $r('app.color.orca_foreground'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_TERMINAL),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_TERMINAL)
        })
      }

      OrcaSettingsSection({ title: t('settings.harmony.menu.securityAndSupport') }) {
        SettingsDestinationRow({
          title: t('settings.harmony.menu.securityTitle'),
          trailingValue: this.store.biometricGuardEnabled
            ? t('settings.harmony.menu.on')
            : t('settings.harmony.menu.off'),
          leadingSymbol: $r('sys.symbol.checkmark_shield_fill'),
          leadingSymbolColor: $r('app.color.orca_done'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_SECURITY),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_SECURITY)
        })
        if (DEMO_MODE_AVAILABLE) {
          OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
          SettingsDestinationRow({
            title: t('settings.harmony.menu.demoModeTitle'),
            trailingValue: this.store.demoModeEnabled
              ? t('settings.harmony.menu.on')
              : t('settings.harmony.menu.off'),
            leadingSymbol: $r('sys.symbol.eye_slash'),
            leadingSymbolColor: $r('app.color.orca_foreground'),
            selected: this.isRouteSelected(ROUTE_SETTINGS_DEMO_MODE),
            onTap: () => this.onSelectRoute(ROUTE_SETTINGS_DEMO_MODE)
          })
        }
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: t('settings.harmony.menu.diagnosticsTitle'),
          leadingSymbol: $r('sys.symbol.wrench_and_screwdriver'),
          leadingSymbolColor: $r('app.color.orca_muted'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_DIAGNOSTICS),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_DIAGNOSTICS)
        })
        OrcaSettingsDivider({ insetLeft: SETTINGS_DIVIDER_INSET_ICON })
        SettingsDestinationRow({
          title: t('settings.menuItems.about'),
          trailingValue: `v${APP_VERSION}`,
          leadingSymbol: $r('sys.symbol.info_circle'),
          leadingSymbolColor: $r('app.color.orca_muted'),
          selected: this.isRouteSelected(ROUTE_SETTINGS_ABOUT),
          onTap: () => this.onSelectRoute(ROUTE_SETTINGS_ABOUT)
        })
      }
    }
    .width('100%')
  }
}

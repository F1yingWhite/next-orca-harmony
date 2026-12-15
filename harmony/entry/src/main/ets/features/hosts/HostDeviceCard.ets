import { LengthMetrics } from '@kit.ArkUI';
import { t } from '../../i18n/harmony-i18n';
import { adapterTranslate, diagnoseConnection } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore, HostSummary, connectionStateLabel } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { connectionPathLabel, connectionPreferenceLabel } from '../../transport/transport-types';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import { orcaImmersiveSurface, orcaPointLight, orcaStatusGlow } from '../../ui/OrcaImmersiveLight';
import { orcaContextMenuOptions } from '../../ui/OrcaMotion';
import { OrcaPillTone, OrcaStatusPill } from '../../ui/OrcaPrimitives';
import { OrcaActivityPill } from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  responsiveCardPadding
} from '../../ui/OrcaTheme';
import { StatusDot } from '../../ui/StatusViews';
import {
  hostLiveState,
  hostOfflineDiagnosticText,
  hostStatusDotState
} from './host-device-actions';
import { HostUpdatesSection } from './HostUpdatesSection';

const EMPTY_PAIRED_HOST: PairedHost = {
  id: '',
  name: '',
  endpoint: '',
  publicKeyB64: '',
  fingerprint: ''
};

const EMPTY_HOST_SUMMARY: HostSummary = {
  hostId: '',
  hostName: '',
  connected: false,
  state: 'disconnected',
  offlineSince: 0,
  worktreeCount: 0,
  activeAgentCount: 0,
  worktreeSummary: '',
  machineLine: '',
  needsYouCount: 0
};

@Builder
export function buildHostDeviceOverflowMenu(
  connected: boolean,
  showCopyAction: boolean,
  onOpenNetwork: () => void,
  onReconnect: () => void,
  onCopyEndpoint: () => void,
  onDisconnect: () => void,
  onDiagnostics: () => void,
  onRemove: () => void
) {
  Menu() {
    MenuItem({ content: t('hosts.devices.connectionSettings') })
      .onClick(() => onOpenNetwork())
    MenuItem({ content: t('hosts.devices.reconnect') })
      .onClick(() => onReconnect())
    if (showCopyAction) {
      MenuItem({ content: t('hosts.tab.copyEndpoint') })
        .onClick(() => onCopyEndpoint())
    }
    if (connected) {
      MenuItem({ content: t('hosts.tab.disconnect') })
        .onClick(() => onDisconnect())
    }
    MenuItem({ content: t('hosts.tab.diagnostics') })
      .onClick(() => onDiagnostics())
    MenuItem({ content: t('home.screen.removeComputerTitle') })
      .contentFontColor($r('app.color.orca_destructive'))
      .onClick(() => onRemove())
  }
}

@ComponentV2
export struct HostDeviceCardUpper {
  @Param store: AppStore = new AppStore();
  @Param host: PairedHost = EMPTY_PAIRED_HOST;
  @Param summary: HostSummary = EMPTY_HOST_SUMMARY;
  @Param reconnecting: boolean = false;
  @Param showCopyAction: boolean = false;
  @Param breakpoint: BreakpointType = 'sm';

  @Event onOpenNetwork: () => void = () => {};
  @Event onReconnect: () => void = () => {};
  @Event onDisconnect: () => void = () => {};
  @Event onDiagnostics: () => void = () => {};
  @Event onRemove: () => void = () => {};
  @Event onCopyEndpoint: () => void = () => {};

  @Computed
  private get effectiveSummary(): HostSummary {
    return this.host.id ? this.store.hostSummary(this.host) : this.summary;
  }

  private pathTone(path: string | null): OrcaPillTone {
    if (path === 'lan') {
      return 'done';
    }
    if (path === 'tailscale') {
      return 'purple';
    }
    if (path === 'relay') {
      return 'accent';
    }
    return 'muted';
  }

  private latencyTone(latencyMs: number): OrcaPillTone {
    if (latencyMs < 80) {
      return 'done';
    }
    if (latencyMs <= 220) {
      return 'accent';
    }
    return 'question';
  }

  private activeEndpointLine(): string {
    const activePath = this.store.hostPath(this.host.id);
    if (activePath === 'tailscale' && this.host.vpnEndpoint) {
      return `${t('hosts.networkSheet.privateMeshLabel')}: ${this.store.displayEndpoint(this.host.vpnEndpoint, this.host.id)}`;
    }
    if (activePath === 'relay' && this.host.relay) {
      return `Orca Relay: ${this.store.displayEndpoint(this.host.relay.cellUrl, this.host.id)}`;
    }
    return `${t('hosts.tab.primary')}: ${this.store.displayEndpoint(this.host.endpoint, this.host.id)}`;
  }

  private offlineDiagnosisMessage(): string {
    const events = this.store.service?.getConnectionEvents(this.host.id) ?? [];
    if (events.length > 0 && this.effectiveSummary.state !== 'auth-failed') {
      const activePath = this.store.hostPath(this.host.id) ?? undefined;
      const diagnosis = diagnoseConnection(
        {
          endpoint: this.host.endpoint,
          state: this.effectiveSummary.state,
          activePath,
          pendingPath: this.host.relay ? 'relay' : null,
          entries: events
        },
        adapterTranslate
      );
      if (diagnosis.likelyCause && !diagnosis.likelyCause.startsWith('No single failure cause')) {
        return diagnosis.nextStep
          ? `${diagnosis.likelyCause} ${diagnosis.nextStep}`
          : diagnosis.likelyCause;
      }
    }
    return hostOfflineDiagnosticText(this.store, this.host, this.effectiveSummary);
  }

  @Builder
  private overflowMenu() {
    buildHostDeviceOverflowMenu(
      this.effectiveSummary.connected,
      this.showCopyAction,
      () => this.onOpenNetwork(),
      () => this.onReconnect(),
      () => this.onCopyEndpoint(),
      () => this.onDisconnect(),
      () => this.onDiagnostics(),
      () => this.onRemove()
    );
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      // Header row: icon + name + overflow menu
      Row({ space: OrcaSpacing.MD }) {
        Row({ space: OrcaSpacing.MD }) {
          Stack({ alignContent: Alignment.BottomEnd }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.desktop'))
                .fontSize(OrcaIconSize.XL)
                .fontColor([this.effectiveSummary.connected ? $r('app.color.orca_blue') : $r('app.color.orca_muted')])
            }
            .width(40)
            .height(40)
            .borderRadius(14)
            .backgroundColor($r('app.color.orca_accent'))

            Stack({ alignContent: Alignment.Center }) {
              StatusDot({
                state: hostStatusDotState(this.effectiveSummary, this.reconnecting),
                dotSize: 8
              })
            }
            .width(14)
            .height(14)
            .borderRadius(7)
            .backgroundColor($r('app.color.orca_card'))
            .translate({ x: 3, y: 3 })
          }
          .width(40)
          .height(40)

          Column({ space: 3 }) {
            Text(this.store.displayHostName(this.host.id, this.host.name))
              .fontSize($r('app.float.orca_navtitle_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.effectiveSummary.machineLine || this.store.displayEndpoint(this.host.endpoint, this.host.id))
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .alignItems(VerticalAlign.Center)

        // Use native Button directly so .bindMenu is not shadowed by OrcaIconButton's inner Button.onClick
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph($r('sys.symbol.ellipsis_circle'))
              .fontSize(OrcaIconSize.XL)
              .fontWeight(FontWeight.Medium)
              .fontColor([$r('app.color.orca_button_secondary_fg')])
          }
          .width(40)
          .height(40)
        }
        .width(40)
        .height(40)
        .padding(0)
        .attributeModifier(orcaImmersiveSurface('control', true))
        .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
        .stateEffect(false)
        .stateStyles({
          normal: {
            .opacity(1)
          },
          pressed: {
            .opacity(0.78)
          }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .hoverEffect(HoverEffect.Scale)
        .accessibilityText(t('common.more'))
        .bindMenu(this.overflowMenu())
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // Status + transport path + preference + workspaces pills
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(OrcaSpacing.XSM), cross: LengthMetrics.vp(OrcaSpacing.XSM) } }) {
        OrcaActivityPill({
          state: hostLiveState(this.effectiveSummary, this.reconnecting),
          label: this.reconnecting
            ? t('hosts.tab.reconnecting')
            : connectionStateLabel(this.effectiveSummary.state, this.store.language),
          compact: true
        })

        if (this.effectiveSummary.connected && this.store.hostPath(this.host.id) !== null) {
          OrcaStatusPill({
            label: connectionPathLabel(this.store.hostPath(this.host.id), this.store.language),
            tone: this.pathTone(this.store.hostPath(this.host.id))
          })
          if ((this.effectiveSummary.latencyMs ?? 0) > 0) {
            OrcaStatusPill({
              label: `${this.effectiveSummary.latencyMs} ms`,
              tone: this.latencyTone(this.effectiveSummary.latencyMs ?? 0)
            })
          }
        }

        if (this.breakpoint !== 'sm' || !(this.effectiveSummary.connected && this.store.hostPath(this.host.id) !== null)) {
          OrcaStatusPill({
            label: connectionPreferenceLabel(this.host.connectionPreference ?? 'auto', this.store.language),
            tone: 'muted'
          })
        }

        if (this.effectiveSummary.worktreeCount > 0) {
          OrcaStatusPill({
            label: this.effectiveSummary.worktreeSummary,
            tone: 'muted'
          })
        }

        if (this.effectiveSummary.needsYouCount > 0) {
          OrcaActivityPill({
            state: 'needs_you',
            label: t('hosts.tab.needsYouBadge', buildI18nParams('count', this.effectiveSummary.needsYouCount)),
            solid: true,
            compact: true
          })
        }
      }
      .width('100%')

      // Endpoint details (single active line on sm phones; full list on md/lg)
      Column({ space: OrcaSpacing.XS }) {
        if (this.breakpoint === 'sm') {
          Text(this.activeEndpointLine())
            .fontSize($r('app.float.orca_badge_size'))
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Text(`${t('hosts.tab.primary')}: ${this.store.displayEndpoint(this.host.endpoint, this.host.id)}`)
            .fontSize($r('app.float.orca_badge_size'))
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontColor($r('app.color.orca_muted'))
            .wordBreak(WordBreak.BREAK_ALL)
          if (this.host.vpnEndpoint) {
            Text(`${t('hosts.networkSheet.privateMeshLabel')}: ${this.store.displayEndpoint(this.host.vpnEndpoint, this.host.id)}`)
              .fontSize($r('app.float.orca_badge_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .wordBreak(WordBreak.BREAK_ALL)
          }
          if (this.host.relay) {
            Text(`Orca Relay: ${this.store.displayEndpoint(this.host.relay.cellUrl, this.host.id)}`)
              .fontSize($r('app.float.orca_badge_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .wordBreak(WordBreak.BREAK_ALL)
          }
        }
      }
      .width('100%')
      .padding(this.breakpoint === 'sm' ? OrcaSpacing.SM : 10)
      .borderRadius(OrcaRadius.SURFACE)
      .backgroundColor($r('app.color.orca_panel'))
      .alignItems(HorizontalAlign.Start)

      // Full diagnostic / error banner when disconnected or auth-failed
      if (!this.effectiveSummary.connected && !this.store.demoModeEnabled) {
        OrcaInlineBanner({
          message: this.offlineDiagnosisMessage(),
          tone: this.effectiveSummary.state === 'auth-failed' ? 'error' : 'warning',
          cardRadius: OrcaRadius.SURFACE
        })
      }

      if (this.effectiveSummary.connected && !this.store.demoModeEnabled && this.host.id) {
        HostUpdatesSection({
          store: this.store,
          hostId: this.host.id,
          connected: this.effectiveSummary.connected
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct HostDeviceCardActions {
  @Param reconnecting: boolean = false;
  @Event onOpenNetwork: () => void = () => {};
  @Event onReconnect: () => void = () => {};

  build() {
    Row({ space: OrcaSpacing.SM }) {
      Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
        Row({ space: 5 }) {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_blue')])
          Text(t('hosts.tab.settingsShort'))
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_blue'))
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        }
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
      }
      .layoutWeight(1)
      .height(38)
      .responseRegion({ x: 0, y: -3, width: '100%', height: OrcaTouch.ICON_BUTTON })
      .backgroundColor($r('app.color.orca_button_secondary_bg'))
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .attributeModifier(orcaPointLight('pill'))
      .stateEffect(false)
      .stateStyles({
        normal: {
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
        },
        pressed: {
          .backgroundColor($r('app.color.orca_pressed'))
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .hoverEffect(HoverEffect.Highlight)
      .onClick(() => this.onOpenNetwork())

      Button(
        this.reconnecting
          ? t('hosts.tab.connecting')
          : t('hosts.devices.reconnect'),
        { type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }
      )
        .layoutWeight(1)
        .height(38)
        .responseRegion({ x: 0, y: -3, width: '100%', height: OrcaTouch.ICON_BUTTON })
        .fontSize($r('app.float.orca_meta_size'))
        .fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
        .fontColor($r('app.color.orca_button_secondary_fg'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .attributeModifier(orcaPointLight('pill'))
        .enabled(!this.reconnecting)
        .stateEffect(false)
        .stateStyles({
          normal: {
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
          },
          pressed: {
            .backgroundColor($r('app.color.orca_pressed'))
          }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .hoverEffect(HoverEffect.Highlight)
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .onClick(() => this.onReconnect())
    }
    .width('100%')
  }
}

@ComponentV2
export struct HostDeviceCard {
  @Param store: AppStore = new AppStore();
  @Param host: PairedHost = EMPTY_PAIRED_HOST;
  @Param summary: HostSummary = EMPTY_HOST_SUMMARY;
  @Param reconnecting: boolean = false;
  @Param embedded: boolean = false;
  @Param showCopyAction: boolean = false;
  @Param useLongPressActionSheet: boolean = false;
  @Param breakpoint: BreakpointType = 'sm';

  @Event onOpenNetwork: () => void = () => {};
  @Event onReconnect: () => void = () => {};
  @Event onDisconnect: () => void = () => {};
  @Event onDiagnostics: () => void = () => {};
  @Event onRemove: () => void = () => {};
  @Event onCopyEndpoint: () => void = () => {};
  @Event onLongPressActionSheet: () => void = () => {};

  @Computed
  private get effectiveSummary(): HostSummary {
    return this.host.id ? this.store.hostSummary(this.host) : this.summary;
  }

  private cardLightModifier(): AttributeModifier<CommonAttribute> | undefined {
    if (this.embedded) {
      return undefined;
    }
    if (this.effectiveSummary.state === 'auth-failed') {
      return orcaStatusGlow('destructive', true);
    }
    if (this.effectiveSummary.needsYouCount > 0) {
      return orcaStatusGlow('needs_you', true);
    }
    if (this.reconnecting || this.effectiveSummary.state === 'connecting') {
      return orcaStatusGlow('working', true);
    }
    return orcaPointLight('card');
  }

  @Builder
  private hostOverflowMenu() {
    buildHostDeviceOverflowMenu(
      this.effectiveSummary.connected,
      this.showCopyAction,
      () => this.onOpenNetwork(),
      () => this.onReconnect(),
      () => this.onCopyEndpoint(),
      () => this.onDisconnect(),
      () => this.onDiagnostics(),
      () => this.onRemove()
    );
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      HostDeviceCardUpper({
        store: this.store,
        host: this.host,
        summary: this.summary,
        reconnecting: this.reconnecting,
        showCopyAction: this.showCopyAction,
        breakpoint: this.breakpoint,
        onOpenNetwork: () => this.onOpenNetwork(),
        onReconnect: () => this.onReconnect(),
        onDisconnect: () => this.onDisconnect(),
        onDiagnostics: () => this.onDiagnostics(),
        onRemove: () => this.onRemove(),
        onCopyEndpoint: () => this.onCopyEndpoint()
      })

      HostDeviceCardActions({
        reconnecting: this.reconnecting,
        onOpenNetwork: () => this.onOpenNetwork(),
        onReconnect: () => this.onReconnect()
      })
    }
    .width('100%')
    .padding(responsiveCardPadding(this.breakpoint))
    .backgroundColor(this.embedded ? Color.Transparent : $r('app.color.orca_card'))
    .borderRadius(this.embedded ? 0 : OrcaRadius.CARD)
    .border(this.embedded ? { width: 0 } : { width: 0.5, color: $r('app.color.orca_border') })
    .attributeModifier(this.cardLightModifier())
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityGroup(true)
    .bindContextMenu(
      this.useLongPressActionSheet ? undefined : this.hostOverflowMenu(),
      ResponseType.LongPress,
      orcaContextMenuOptions()
    )
    .gesture(
      this.useLongPressActionSheet
        ? LongPressGesture({ repeat: false, duration: 420 })
            .onAction(() => this.onLongPressActionSheet())
        : undefined
    )
  }
}

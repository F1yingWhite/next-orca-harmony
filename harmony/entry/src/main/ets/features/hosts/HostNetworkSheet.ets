import { formatShortDateTime } from '../../i18n/harmony-date-format';
import { HarmonyI18nKey, t, tDynamic } from '../../i18n/harmony-i18n';
import { isTailscaleEndpoint } from '../../mobile/orca-mobile';
import { ROUTE_SETTINGS_TAILSCALE } from '../../navigation/Routes';
import { PairedHost } from '../../persistence/host-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import {
  ConnectionPath,
  ConnectionPreference,
  connectionPathLabel
} from '../../transport/transport-types';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import {
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import { OrcaActivityPill, OrcaLiveState } from '../../ui/OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { StatusDot } from '../../ui/StatusViews';

interface PreferenceOption {
  id: ConnectionPreference;
  labelKey: HarmonyI18nKey;
  descKey: HarmonyI18nKey;
}

const PREF_OPTIONS: PreferenceOption[] = [
  {
    id: 'auto',
    labelKey: 'hosts.networkSheet.modeAuto',
    descKey: 'hosts.networkSheet.modeAutoDesc'
  },
  {
    id: 'direct',
    labelKey: 'hosts.networkSheet.modeDirect',
    descKey: 'hosts.networkSheet.modeDirectDesc'
  },
  {
    id: 'tailscale',
    labelKey: 'hosts.networkSheet.modeTailscale',
    descKey: 'hosts.networkSheet.modeTailscaleDesc'
  },
  {
    id: 'relay',
    labelKey: 'hosts.networkSheet.modeRelay',
    descKey: 'hosts.networkSheet.modeRelayDesc'
  }
];

@ComponentV2
export struct HostNetworkSheet {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param hostId: string = '';
  @Event onClose: () => void = () => {};
  @Event onOpenTailscaleSettings: (() => void) | undefined = undefined;

  @Local private hostNameInput: string = '';
  @Local private renamingHost: boolean = false;
  @Local private vpnInput: string = '';
  @Local private candidates: string[] = [];
  @Local private discovering: boolean = false;
  @Local private verifying: boolean = false;
  @Local private switchingPref: boolean = false;
  @Local private statusNote: string = '';
  @Local private statusIsError: boolean = false;
  @Local private resumeExpiresAt: number = 0;
  @Local private selectedPref: ConnectionPreference = 'auto';
  @Local private tailscaleSnap: TailscaleStateSnapshot = createInitialTailscaleSnapshot();

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private unsubscribeTailscale: (() => void) | null = null;

  aboutToAppear(): void {
    this.syncFromHost();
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

  private tailscaleLiveState(): OrcaLiveState {
    if (this.tailscaleSnap.state === 'running') {
      return 'completed';
    }
    if (this.tailscaleSnap.state === 'starting' || this.tailscaleSnap.state === 'needs-login') {
      return 'working';
    }
    if (this.tailscaleSnap.state === 'error') {
      return 'error';
    }
    return 'offline';
  }

  private openGlobalTailscaleSettings(): void {
    this.onClose();
    if (this.onOpenTailscaleSettings) {
      this.onOpenTailscaleSettings();
      return;
    }
    this.store.openRoute({ kind: 'settings', route: ROUTE_SETTINGS_TAILSCALE });
  }

  @Monitor('hostId')
  onHostChanged(): void {
    this.syncFromHost();
  }

  private prefPillLabel(opt: PreferenceOption): string {
    if (opt.id === 'direct') {
      return t('hosts.networkSheet.lanShort');
    }
    if (opt.id === 'tailscale') {
      return 'Tailscale';
    }
    if (opt.id === 'relay') {
      return 'Relay';
    }
    return t('hosts.networkSheet.modeAuto');
  }

  private selectedPrefOption(): PreferenceOption {
    return PREF_OPTIONS.find((item: PreferenceOption) => item.id === this.selectedPref) ?? PREF_OPTIONS[0];
  }

  private syncFromHost(): void {
    const host = this.currentHost();
    this.candidates = [];
    this.statusNote = '';
    this.statusIsError = false;
    if (host) {
      this.hostNameInput = host.name;
      this.vpnInput = host.vpnEndpoint ?? '';
      this.selectedPref = host.connectionPreference ?? 'auto';
      void this.loadRelayMeta(host);
    } else {
      this.hostNameInput = '';
      this.vpnInput = '';
      this.selectedPref = 'auto';
      this.resumeExpiresAt = 0;
    }
  }

  private currentHost(): PairedHost | null {
    if (this.hostId) {
      return this.store.hosts.find((item: PairedHost) => item.id === this.hostId) ?? null;
    }
    return this.store.currentHost;
  }

  private activePath(host: PairedHost): ConnectionPath | null {
    return this.store.hostPath(host.id);
  }

  private async loadRelayMeta(host: PairedHost): Promise<void> {
    try {
      const cred = await this.store.service?.hosts.relayCredentialForHost(host);
      this.resumeExpiresAt = cred?.expiresAt ?? 0;
    } catch {
      this.resumeExpiresAt = 0;
    }
  }

  private async discoverTailscale(): Promise<void> {
    const host = this.currentHost();
    if (!host || this.discovering) {
      return;
    }
    this.discovering = true;
    this.statusNote = '';
    try {
      const found = await this.store.suggestedVpn(host.id);
      this.candidates = found;
      if (found.length === 0) {
        const online = this.store.connectedIds.includes(host.id);
        const msg = online
          ? t('hosts.networkSheet.noVpnOnline')
          : t('hosts.networkSheet.noVpnOffline');
        this.statusNote = msg;
        this.statusIsError = false;
        showToastMessage(msg, 2400, this.getUIContext());
      } else if (!this.vpnInput) {
        this.vpnInput = found[0];
      }
    } finally {
      this.discovering = false;
    }
  }

  private async saveHostName(): Promise<void> {
    const host = this.currentHost();
    const clean = this.hostNameInput.trim();
    if (!host || !clean || clean === host.name || this.renamingHost) {
      return;
    }
    this.renamingHost = true;
    try {
      const renamed = await this.store.service?.hosts.renameHost(host.id, clean);
      if (renamed) {
        this.store.service?.onHostsChanged();
        this.hostNameInput = clean;
        showToastMessage(
          tDynamic(
            'hosts.networkSheet.hostRenamed',
            undefined,
            this.store.language.toLowerCase().startsWith('zh') ? '已更新设备名称' : 'Host renamed'
          ),
          1800,
          this.getUIContext()
        );
      }
    } catch (error) {
      showHarmonySnackBar(this.getUIContext(), (error as Error).message, true);
    } finally {
      this.renamingHost = false;
    }
  }

  private async verifyAndSaveVpn(): Promise<void> {
    const host = this.currentHost();
    const target = this.vpnInput.trim();
    if (!host || !target || this.verifying) {
      return;
    }
    this.verifying = true;
    this.statusNote = '';
    try {
      const ok = await this.store.verifyVpn(host.id, target);
      if (ok) {
        const msg = t('hosts.networkSheet.vpnVerified');
        this.statusNote = msg;
        this.statusIsError = false;
        showHarmonySnackBar(this.getUIContext(), msg, false);
      } else {
        const msg = t('hosts.networkSheet.vpnUnreachable');
        this.statusNote = msg;
        this.statusIsError = true;
        showHarmonySnackBar(this.getUIContext(), msg, true);
      }
    } finally {
      this.verifying = false;
    }
  }

  private async selectPreference(pref: ConnectionPreference): Promise<void> {
    const host = this.currentHost();
    if (!host || this.switchingPref) {
      return;
    }
    this.switchingPref = true;
    this.statusNote = '';
    try {
      await this.store.setConnectionPreference(host.id, pref);
      const opt = PREF_OPTIONS.find((item: PreferenceOption) => item.id === pref);
      if (!this.store.connectedIds.includes(host.id) && this.store.bannerIsError && this.store.bannerMessage) {
        this.statusNote = this.store.bannerMessage;
        this.statusIsError = true;
        showHarmonySnackBar(this.getUIContext(), this.store.bannerMessage, true);
      } else if (opt) {
        showToastMessage(
          t('hosts.networkSheet.switchedTo', buildI18nParams('mode', t(opt.labelKey))),
          1800,
          this.getUIContext()
        );
      }
    } finally {
      this.switchingPref = false;
    }
  }

  private formatExpiry(epochMs: number): string {
    if (!epochMs || epochMs <= 0) {
      return t('hosts.networkSheet.autoRenewed');
    }
    return formatShortDateTime(epochMs) || t('hosts.networkSheet.autoRenewed');
  }

  build() {
    Column({ space: 0 }) {
      OrcaSheetHeader({
        title: t('hosts.network.title'),
        actionLabel: t('home.harmony.done'),
        onAction: () => this.onClose()
      })

      Scroll() {
        Column({ space: 14 }) {
          if (this.currentHost()) {
            // 1. Current Active Connection Path
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('hosts.networkSheet.activePath'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                  Blank()
                  Text(this.store.displayHostName(this.currentHost()!.id, this.currentHost()!.name))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_text_tertiary'))
                    .flexShrink(1)
                    .constraintSize({ minWidth: 0, maxWidth: '55%' })
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')

                Row({ space: OrcaSpacing.SM }) {
                  StatusDot({
                    state: this.activePath(this.currentHost()!) !== null ? 'connected' : 'inactive',
                    dotSize: 8
                  })
                  Text(connectionPathLabel(this.activePath(this.currentHost()!), this.store.language))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                  Blank()
                  if (this.activePath(this.currentHost()!) === 'lan') {
                    OrcaStatusPill({ label: t('hosts.networkSheet.lanShort'), tone: 'done' })
                  } else if (this.activePath(this.currentHost()!) === 'tailscale') {
                    OrcaStatusPill({ label: 'Tailscale', tone: 'purple' })
                  } else if (this.activePath(this.currentHost()!) === 'relay') {
                    OrcaStatusPill({ label: 'E2EE', tone: 'accent' })
                  }
                }
                .width('100%')

                Text(`${t('hosts.tab.primary')}: ${this.store.displayEndpoint(this.currentHost()!.endpoint, this.currentHost()!.id)}`)
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontColor($r('app.color.orca_muted'))
                  .wordBreak(WordBreak.BREAK_ALL)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 1.5 Local Host Display Name
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Text(
                  tDynamic(
                    'hosts.networkSheet.hostName',
                    undefined,
                    this.store.language.toLowerCase().startsWith('zh') ? '设备名称' : 'Computer Name'
                  )
                )
                  .fontSize($r('app.float.orca_sectionheader_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_muted'))
                  .width('100%')

                Row({ space: OrcaSpacing.SM }) {
                  Column() {
                    OrcaTextField({
                      value: this.hostNameInput,
                      placeholder: this.currentHost()!.name,
                      fieldHeight: OrcaTouch.ICON_BUTTON,
                      fieldRadius: OrcaRadius.CONTROL,
                      fieldBg: $r('app.color.orca_surface_raised'),
                      showClearButton: true,
                      onChange: (val: string) => {
                        this.hostNameInput = val;
                      },
                      onSubmit: () => {
                        void this.saveHostName();
                      }
                    })
                  }
                  .layoutWeight(1)

                  OrcaPrimaryButton({
                    label: t('terminal.panels.save'),
                    fullWidth: false,
                    buttonHeight: OrcaTouch.ICON_BUTTON,
                    horizontalPadding: OrcaSpacing.LG,
                    loading: this.renamingHost,
                    isEnabled: !this.renamingHost &&
                      this.hostNameInput.trim().length > 0 &&
                      this.hostNameInput.trim() !== this.currentHost()!.name,
                    onTap: () => {
                      void this.saveHostName();
                    }
                  })
                }
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 2. Connection Preference Selector
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Row() {
                  Text(t('hosts.networkSheet.connectionMode'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                  Text(t(this.selectedPrefOption().labelKey))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_blue'))
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                }
                .width('100%')

                Row({ space: 2 }) {
                  Repeat(PREF_OPTIONS)
                    .each((optWrap: RepeatItem<PreferenceOption>) => {
                      Text(this.prefPillLabel(optWrap.item))
                        .layoutWeight(1)
                        .height(32)
                        .textAlign(TextAlign.Center)
                        .padding({ left: 2, right: 2 })
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .maxLines(1)
                        .maxFontScale(1.15)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .fontColor(
                          this.selectedPref === optWrap.item.id
                            ? $r('app.color.orca_button_primary_fg')
                            : $r('app.color.orca_muted')
                        )
                        .backgroundColor(
                          this.selectedPref === optWrap.item.id
                            ? $r('app.color.orca_button_primary_bg')
                            : Color.Transparent
                        )
                        .borderRadius(OrcaRadius.PILL)
                        .hoverEffect(HoverEffect.Highlight)
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                        .onClick(() => {
                          if (this.switchingPref) {
                            return;
                          }
                          this.store.kits?.haptics.impact('selection');
                          this.selectedPref = optWrap.item.id;
                          void this.selectPreference(optWrap.item.id);
                        })
                    })
                    .key((opt: PreferenceOption) => opt.id)
                }
                .width('100%')
                .padding(3)
                .borderRadius(OrcaRadius.PILL)
                .backgroundColor($r('app.color.orca_panel'))
                .border({ width: 0.5, color: $r('app.color.orca_border') })
                .attributeModifier(orcaPointLight('pill'))

                Text(t(this.selectedPrefOption().descKey))
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_muted'))
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 2.5 Global Tailscale Status & Settings Link
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Row({ space: OrcaSpacing.SM }) {
                  SymbolGlyph($r('sys.symbol.link'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_blue')])
                  Text(t('hosts.networkSheet.globalTailscale'))
                    .fontSize($r('app.float.orca_code_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  OrcaActivityPill({
                    state: this.tailscaleLiveState(),
                    label: this.tailscaleSnap.state === 'running'
                      ? (this.store.displayIp(this.tailscaleSnap.selfIp) || t('settings.harmony.menu.tailscaleConnected'))
                      : tailscaleStatusLabel(this.tailscaleSnap.state, this.store.language),
                    compact: true
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Text(t('hosts.networkSheet.globalTailscaleDesc'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .lineHeight($r('app.float.orca_meta_line'))
                  .fontColor($r('app.color.orca_muted'))

                OrcaSecondaryButton({
                  label: t('hosts.networkSheet.openTailscaleSettings'),
                  leadingSymbol: $r('sys.symbol.link'),
                  buttonHeight: OrcaTouch.COMPACT_CHIP,
                  onTap: () => this.openGlobalTailscaleSettings()
                })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 3. Private Mesh / Tailscale Endpoint
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: 10 }) {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('hosts.network.tailscaleEndpoint'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                  if (this.currentHost()!.vpnEndpoint) {
                    OrcaStatusPill({
                      label: isTailscaleEndpoint(this.currentHost()!.vpnEndpoint!)
                        ? 'Tailscale'
                        : t('hosts.networkSheet.privateMeshShort'),
                      tone: isTailscaleEndpoint(this.currentHost()!.vpnEndpoint!) ? 'purple' : 'accent'
                    })
                  }
                }
                .width('100%')

                OrcaTextField({
                  value: this.vpnInput,
                  placeholder: 'ws://100.x.x.x:43123 / wss://host.ts.net:43123',
                  fieldHeight: OrcaTouch.ICON_BUTTON,
                  fieldRadius: OrcaRadius.CONTROL,
                  fieldBg: $r('app.color.orca_surface_raised'),
                  monospace: true,
                  showClearButton: true,
                  onChange: (val: string) => {
                    this.vpnInput = val;
                  }
                })

                Row({ space: OrcaSpacing.SM }) {
                  Column() {
                    OrcaSecondaryButton({
                      label: this.discovering
                        ? t('hosts.networkSheet.discovering')
                        : t('hosts.networkSheet.discoverTailscale'),
                      buttonHeight: OrcaTouch.ICON_BUTTON,
                      isEnabled: !this.discovering,
                      onTap: () => {
                        void this.discoverTailscale();
                      }
                    })
                  }
                  .layoutWeight(1)

                  Column() {
                    OrcaPrimaryButton({
                      label: this.verifying
                        ? t('hosts.networkSheet.testing')
                        : t('hosts.networkSheet.verifySave'),
                      buttonHeight: OrcaTouch.ICON_BUTTON,
                      loading: this.verifying,
                      isEnabled: !this.verifying && this.vpnInput.trim().length > 0,
                      onTap: () => {
                        void this.verifyAndSaveVpn();
                      }
                    })
                  }
                  .layoutWeight(1)
                }
                .width('100%')

                if (this.candidates.length > 0) {
                  Column({ space: OrcaSpacing.XSM }) {
                    Text(t('hosts.networkSheet.discoveredCandidates'))
                      .fontSize($r('app.float.orca_badge_size'))
                      .fontColor($r('app.color.orca_muted'))
                    ForEach(this.candidates, (ep: string) => {
                      Row({ space: OrcaSpacing.XSM }) {
                        Text(this.store.displayEndpoint(ep, this.currentHost()!.id))
                          .fontSize($r('app.float.orca_meta_size'))
                          .fontFamily(OrcaTypography.MONO_FAMILY)
                          .fontColor($r('app.color.orca_foreground'))
                          .layoutWeight(1)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        if (isTailscaleEndpoint(ep)) {
                          OrcaStatusPill({ label: 'TS', tone: 'purple' })
                        }
                      }
                      .width('100%')
                      .height(OrcaTouch.ICON_BUTTON)
                      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                      .borderRadius(OrcaRadius.CONTROL)
                      .backgroundColor($r('app.color.orca_surface_raised'))
                      .border({ width: 0.5, color: $r('app.color.orca_border') })
                      .attributeModifier(orcaPointLight('row'))
                      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                      .hoverEffect(HoverEffect.Highlight)
                      .accessibilityGroup(true)
                      .onClick(() => {
                        this.store.kits?.haptics.impact('selection');
                        this.vpnInput = ep;
                      })
                    }, (ep: string) => ep)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                }

                if (this.currentHost()!.vpnEndpoint) {
                  OrcaSecondaryButton({
                    label: t('hosts.networkSheet.clearSavedVpn'),
                    buttonHeight: OrcaTouch.COMPACT_CHIP,
                    destructive: true,
                    onTap: () => {
                      this.vpnInput = '';
                      this.statusNote = '';
                      void this.store.clearVpnEndpoint(this.currentHost()!.id);
                      showToastMessage(
                        t('hosts.networkSheet.clearedSavedVpn'),
                        1800,
                        this.getUIContext()
                      );
                    }
                  })
                }

                if (this.statusNote) {
                  OrcaInlineBanner({
                    message: this.statusNote,
                    tone: this.statusIsError ? 'error' : 'success',
                    cardRadius: OrcaRadius.SURFACE
                  })
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }

            // 4. Orca Relay Status
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: OrcaSpacing.XSM }) {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('hosts.network.relayStatus'))
                    .fontSize($r('app.float.orca_sectionheader_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                  OrcaStatusPill({
                    label: this.currentHost()!.relay
                      ? t('hosts.tab.configured')
                      : t('hosts.tab.notConfigured'),
                    tone: this.currentHost()!.relay ? 'done' : 'muted'
                  })
                }
                .width('100%')

                if (this.currentHost()!.relay) {
                  Text(`Host ID: ${this.store.demoModeEnabled ? 'demo-relay-host' : this.currentHost()!.relay!.relayHostId}`)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_foreground'))
                  Text(`Cell: ${this.store.displayEndpoint(this.currentHost()!.relay!.cellUrl, this.currentHost()!.id)} (epoch ${this.currentHost()!.relay!.assignmentEpoch})`)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_muted'))
                    .wordBreak(WordBreak.BREAK_ALL)
                  Text(`${t('hosts.networkSheet.resumeCredential')}: ${this.formatExpiry(this.resumeExpiresAt)}`)
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_muted'))
                } else {
                  Text(t('hosts.networkSheet.relayHint'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .lineHeight($r('app.float.orca_meta_line'))
                    .fontColor($r('app.color.orca_muted'))
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
        }
        .padding({
          left: OrcaSpacing.LGX,
          right: OrcaSpacing.LGX,
          top: OrcaSpacing.MD,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
        })
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.windowMetrics.windowBreakpoint, this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.windowMetrics.windowBreakpoint, this.windowMetrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}

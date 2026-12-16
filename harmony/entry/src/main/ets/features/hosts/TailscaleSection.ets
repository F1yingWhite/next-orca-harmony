import { pasteboard } from '@kit.BasicServicesKit';
import { t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';
import { buildI18nParams } from '../../state/SettingsState';
import { isDemoModeEffective, maskDemoIp, maskDemoTailnet } from '../../state/demo-mode-mask';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscalePeer,
  TailscaleStateSnapshot,
  TailscaleStatus,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import { showConfirmDialog, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner, OrcaToggleRow } from '../../ui/OrcaFormRows';
import {
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import { OrcaSettingsDivider } from '../../ui/OrcaSettingsShell';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch, OrcaTypography } from '../../ui/OrcaTheme';
import { StatusDot } from '../../ui/StatusViews';
import { TailscalePeerRow } from './TailscalePeerRow';

const DEMO_PEERS: TailscalePeer[] = [
  {
    id: 'demo-peer-1',
    hostName: 'Demo MacBook',
    dnsName: 'demo-macbook.demo-tailnet.ts.net.',
    tailscaleIps: ['100.64.12.14'],
    online: true,
    os: 'macOS'
  },
  {
    id: 'demo-peer-2',
    hostName: 'Dev Server',
    dnsName: 'dev-server.demo-tailnet.ts.net.',
    tailscaleIps: ['100.64.12.22'],
    online: true,
    os: 'linux'
  }
];

@ComponentV2
export struct TailscaleSection {
  @Param language: string = 'en';
  @Param demoMode: boolean = false;
  @Event onStatusChanged: (status: TailscaleStatus) => void = () => {};
  @Event onEditServer: (() => void) | undefined = undefined;

  @Local private snapshot: TailscaleStateSnapshot = createInitialTailscaleSnapshot();
  @Local private tailscaleEnabled: boolean = false;
  @Local private busy: boolean = false;
  @Local private note: string = '';
  @Local private noteIsError: boolean = false;
  @Local private peersExpanded: boolean = false;

  private unsubscribeState: (() => void) | null = null;
  private userRequestedSignIn: boolean = false;
  private lastAutoOpenedAuthUrl: string = '';

  aboutToAppear(): void {
    const cfg = embeddedTailscaleService.getConfig();
    this.tailscaleEnabled = cfg.enabled;
    this.snapshot = embeddedTailscaleService.getSnapshot();

    this.unsubscribeState = embeddedTailscaleService.onStateChange((next: TailscaleStateSnapshot) => {
      const prevState = this.snapshot.state;
      this.snapshot = next;
      const latestCfg = embeddedTailscaleService.getConfig();
      this.tailscaleEnabled = latestCfg.enabled;
      if (next.state === 'running') {
        this.userRequestedSignIn = false;
        this.note = '';
        this.noteIsError = false;
      } else if (next.error) {
        this.note = next.error;
        this.noteIsError = true;
      } else if (next.authUrl && this.userRequestedSignIn && next.authUrl !== this.lastAutoOpenedAuthUrl) {
        this.lastAutoOpenedAuthUrl = next.authUrl;
        void embeddedTailscaleService.openAuthUrl(next.authUrl);
      }
      if (prevState !== next.state) {
        this.onStatusChanged(next.state);
      }
    });

    if (embeddedTailscaleService.isAvailable()) {
      void embeddedTailscaleService.refreshStatus();
    }
  }

  aboutToDisappear(): void {
    if (this.unsubscribeState) {
      this.unsubscribeState();
      this.unsubscribeState = null;
    }
  }

  private isDemoShowcase(): boolean {
    return isDemoModeEffective(this.demoMode);
  }

  private effectiveState(): TailscaleStatus {
    return this.isDemoShowcase() ? 'running' : this.snapshot.state;
  }

  private dotState(): string {
    switch (this.effectiveState()) {
      case 'running':
        return 'connected';
      case 'starting':
      case 'needs-login':
        return 'working';
      case 'error':
        return 'error';
      default:
        return 'inactive';
    }
  }

  private isCustomServer(): boolean {
    if (this.isDemoShowcase()) {
      return false;
    }
    return this.snapshot.isCustomControlServer || embeddedTailscaleService.isCustomControlServer();
  }

  private customServerHost(): string {
    return embeddedTailscaleService.getControlServerDisplayHost();
  }

  private effectiveSelfIp(): string {
    if (this.isDemoShowcase()) {
      return maskDemoIp('100.64.12.8', this.demoMode);
    }
    return this.snapshot.selfIp.trim();
  }

  private effectiveTailnet(): string {
    if (this.isDemoShowcase()) {
      return maskDemoTailnet('demo-tailnet.ts.net', this.demoMode);
    }
    return this.snapshot.tailnetName.trim();
  }

  private effectivePeers(): TailscalePeer[] {
    if (this.isDemoShowcase()) {
      return DEMO_PEERS;
    }
    return this.snapshot.peers;
  }

  private onlinePeerCount(): number {
    const peers = this.effectivePeers();
    let count = 0;
    for (const p of peers) {
      if (p.online) {
        count++;
      }
    }
    return count;
  }

  private hasErrorState(): boolean {
    if (this.isDemoShowcase()) {
      return false;
    }
    return this.snapshot.state === 'error' || (this.noteIsError && this.note.length > 0);
  }

  private errorHeadline(): string {
    switch (this.snapshot.errorCode) {
      case 'auth-failed':
        return t('hosts.tailscale.errorTitleAuth');
      case 'network-error':
        return t('hosts.tailscale.errorTitleNetwork');
      case 'start-failed':
        return t('hosts.tailscale.errorTitleStart');
      case 'logout-failed':
        return t('hosts.tailscale.errorTitleLogout');
      default:
        return t('hosts.tailscale.errorTitleGeneric');
    }
  }

  private effectiveErrorMessage(): string {
    if (this.noteIsError && this.note.length > 0) {
      return this.note;
    }
    return this.snapshot.error || t('hosts.tailscale.errorFallbackMessage');
  }

  private copyToClipboard(text: string, toastMessage: string): void {
    const trimmed = text.trim();
    if (!trimmed) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, trimmed);
      pasteboard.getSystemPasteboard().setDataSync(data);
      systemKits.haptics.impact('light');
      showToastMessage(toastMessage, 1800, this.getUIContext());
    } catch {
      this.note = trimmed;
      this.noteIsError = false;
    }
  }

  private async toggleEnabled(isOn: boolean): Promise<void> {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    this.tailscaleEnabled = isOn;
    this.busy = true;
    this.note = '';
    this.noteIsError = false;
    try {
      if (isOn) {
        embeddedTailscaleService.clearError();
        this.userRequestedSignIn = true;
        const snap = await embeddedTailscaleService.signIn();
        if (snap.authUrl) {
          this.lastAutoOpenedAuthUrl = snap.authUrl;
        }
        if (snap.state === 'error' && snap.error) {
          this.note = snap.error;
          this.noteIsError = true;
        }
      } else {
        this.userRequestedSignIn = false;
        this.lastAutoOpenedAuthUrl = '';
        await embeddedTailscaleService.stop();
      }
    } catch (err) {
      this.note = err instanceof Error ? err.message : String(err);
      this.noteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  private async handleSignIn(): Promise<void> {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    this.busy = true;
    this.note = '';
    this.noteIsError = false;
    this.userRequestedSignIn = true;
    try {
      embeddedTailscaleService.clearError();
      if (this.snapshot.authUrl && this.snapshot.state !== 'error') {
        this.lastAutoOpenedAuthUrl = this.snapshot.authUrl;
        const opened = await embeddedTailscaleService.openAuthUrl(this.snapshot.authUrl);
        if (!opened) {
          this.note = t('hosts.tailscale.openBrowserFailed');
          this.noteIsError = true;
        }
        return;
      }
      this.tailscaleEnabled = true;
      const snap = await embeddedTailscaleService.signIn();
      if (snap.authUrl) {
        this.lastAutoOpenedAuthUrl = snap.authUrl;
      } else if (snap.state === 'error' && snap.error) {
        this.note = snap.error;
        this.noteIsError = true;
      } else if (snap.state !== 'running') {
        this.note = t('hosts.tailscale.requestingAuthUrl');
        this.noteIsError = false;
      }
    } catch (err) {
      this.note = err instanceof Error ? err.message : String(err);
      this.noteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  private copyAuthUrl(): void {
    const url = this.snapshot.authUrl.trim();
    if (!url) {
      return;
    }
    this.copyToClipboard(url, t('hosts.tailscale.authUrlCopied'));
  }

  private confirmLogout(): void {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    showConfirmDialog(
      {
        title: t('hosts.tailscale.logoutConfirmTitle'),
        message: t('hosts.tailscale.logoutConfirmMessage'),
        confirmLabel: t('hosts.tailscale.logout'),
        cancelLabel: t('common.cancel'),
        destructive: true,
        onConfirm: () => {
          void this.handleLogout();
        }
      },
      this.getUIContext()
    );
  }

  private async handleLogout(): Promise<void> {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    this.busy = true;
    this.note = '';
    this.noteIsError = false;
    this.userRequestedSignIn = false;
    this.lastAutoOpenedAuthUrl = '';
    try {
      await embeddedTailscaleService.logout();
      this.peersExpanded = false;
      showToastMessage(t('hosts.tailscale.loggedOut'), 2000, this.getUIContext());
    } catch (err) {
      this.note = err instanceof Error ? err.message : String(err);
      this.noteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  private peersCountLabel(): string {
    const peers = this.effectivePeers();
    const params = buildI18nParams('online', this.onlinePeerCount(), 'total', peers.length);
    return t('hosts.tailscale.peersOnlineCount', params);
  }

  build() {
    Column({ space: 0 }) {
      OrcaToggleRow({
        title: t('hosts.tailscale.title'),
        subtitle: t('hosts.tailscale.subtitle'),
        isOn: this.isDemoShowcase() ? true : this.tailscaleEnabled,
        isEnabled: !this.isDemoShowcase() && !this.busy && embeddedTailscaleService.isAvailable(),
        grouped: true,
        showDivider: false,
        onChange: (isOn: boolean) => {
          void this.toggleEnabled(isOn);
        }
      })
      OrcaSettingsDivider()

      Column({ space: OrcaSpacing.MD }) {
        // Status & Server badge row
        Row({ space: OrcaSpacing.SM }) {
          StatusDot({
            state: this.dotState(),
            dotSize: 8
          })
          Text(tailscaleStatusLabel(this.effectiveState(), this.language))
            .layoutWeight(1)
            .constraintSize({ minWidth: 0 })
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor(
              this.effectiveState() === 'error'
                ? $r('app.color.orca_destructive')
                : $r('app.color.orca_foreground')
            )
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          if (this.isCustomServer()) {
            OrcaStatusPill({
              label: this.customServerHost(),
              tone: 'purple',
              leadingSymbol: $r('sys.symbol.link')
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // Connected node overview card
        if (this.effectiveState() === 'running' && (this.effectiveSelfIp().length > 0 || this.effectiveTailnet().length > 0 || this.effectivePeers().length > 0)) {
          Column({ space: 0 }) {
            if (this.effectiveSelfIp().length > 0) {
              Row({ space: OrcaSpacing.SM }) {
                Text(t('hosts.tailscale.selfIpLabel'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(1)
                Blank()
                Row({ space: OrcaSpacing.XS }) {
                  Text(this.effectiveSelfIp())
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .constraintSize({ minWidth: 0 })
                    .flexShrink(1)
                  if (!this.isDemoShowcase()) {
                    SymbolGlyph($r('sys.symbol.doc_text_on_doc_text'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_blue')])
                  }
                }
                .alignItems(VerticalAlign.Center)
                .flexShrink(1)
                .constraintSize({ minWidth: 0 })
              }
              .width('100%')
              .constraintSize({ minHeight: 42 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .hoverEffect(HoverEffect.Highlight)
              .accessibilityText(t('hosts.tailscale.copyIpA11y'))
              .onClick(() => {
                if (!this.isDemoShowcase()) {
                  this.copyToClipboard(this.snapshot.selfIp, t('hosts.tailscale.ipCopied'));
                }
              })
            }

            if (this.effectiveTailnet().length > 0) {
              if (this.effectiveSelfIp().length > 0) {
                OrcaSettingsDivider({ insetLeft: OrcaSpacing.MD, insetRight: OrcaSpacing.MD })
              }
              Row({ space: OrcaSpacing.SM }) {
                Text(t('hosts.tailscale.tailnetLabel'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(1)
                Blank()
                Text(this.effectiveTailnet())
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontColor($r('app.color.orca_foreground'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)
                  .constraintSize({ minWidth: 0 })
              }
              .width('100%')
              .constraintSize({ minHeight: 38 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
            }

            if (this.effectivePeers().length > 0) {
              if (this.effectiveSelfIp().length > 0 || this.effectiveTailnet().length > 0) {
                OrcaSettingsDivider({ insetLeft: OrcaSpacing.MD, insetRight: OrcaSpacing.MD })
              }
              Row({ space: OrcaSpacing.SM }) {
                Text(t('hosts.tailscale.peersLabel'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_muted'))
                  .maxLines(1)
                Blank()
                Text(this.peersCountLabel())
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontColor($r('app.color.orca_foreground'))
                  .maxLines(1)
                SymbolGlyph(this.peersExpanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                  .fontSize(OrcaIconSize.SM)
                  .fontColor([$r('app.color.orca_muted')])
              }
              .width('100%')
              .constraintSize({ minHeight: 40 })
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
              .alignItems(VerticalAlign.Center)
              .stateStyles({
                normal: { .backgroundColor(Color.Transparent) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                systemKits.haptics.impact('selection');
                this.peersExpanded = !this.peersExpanded;
              })

              if (this.peersExpanded) {
                OrcaSettingsDivider({ insetLeft: OrcaSpacing.MD, insetRight: OrcaSpacing.MD })
                Column({ space: 0 }) {
                  Repeat<TailscalePeer>(this.effectivePeers())
                    .each((itemWrap: RepeatItem<TailscalePeer>) => {
                      TailscalePeerRow({
                        peer: itemWrap.item,
                        demoMode: this.demoMode,
                        showDivider: itemWrap.index < this.effectivePeers().length - 1,
                        onCopyIp: (ip: string) => {
                          this.copyToClipboard(ip, t('hosts.tailscale.peerIpCopied'));
                        }
                      })
                    })
                    .key((peer: TailscalePeer) => peer.id || peer.hostName)
                }
                .width('100%')
              }
            }
          }
          .width('100%')
          .backgroundColor($r('app.color.orca_panel'))
          .borderRadius(OrcaRadius.CONTROL)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .clip(true)
        }

        // Needs Auth card
        if (!this.isDemoShowcase() && embeddedTailscaleService.isAvailable() && this.snapshot.authUrl.length > 0 && this.snapshot.state !== 'running') {
          Column({ space: OrcaSpacing.SM }) {
            Row({ space: OrcaSpacing.SM }) {
              SymbolGlyph($r('sys.symbol.link'))
                .fontSize(OrcaIconSize.MD)
                .fontColor([$r('app.color.orca_blue')])
              Text(t('hosts.tailscale.authRequiredTitle'))
                .fontSize($r('app.float.orca_rowsubtitle_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(this.snapshot.authUrl)
              .fontSize($r('app.float.orca_meta_size'))
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')

            Row({ space: OrcaSpacing.SM }) {
              Column() {
                OrcaPrimaryButton({
                  label: t('hosts.tailscale.openLogin'),
                  leadingSymbol: $r('sys.symbol.arrow_up_right'),
                  buttonHeight: OrcaTouch.COMPACT_CHIP,
                  isEnabled: !this.busy,
                  loading: this.busy,
                  onTap: () => {
                    void this.handleSignIn();
                  }
                })
              }
              .layoutWeight(1)

              OrcaSecondaryButton({
                label: t('hosts.tailscale.copyUrl'),
                leadingSymbol: $r('sys.symbol.doc_text_on_doc_text'),
                fullWidth: false,
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                onTap: () => this.copyAuthUrl()
              })
            }
            .width('100%')
          }
          .width('100%')
          .padding(OrcaSpacing.MD)
          .backgroundColor($r('app.color.orca_panel'))
          .borderRadius(OrcaRadius.CONTROL)
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .alignItems(HorizontalAlign.Start)
        }

        // Actionable Error state
        if (this.hasErrorState()) {
          Column({ space: OrcaSpacing.SM }) {
            OrcaInlineBanner({
              title: this.errorHeadline(),
              message: this.effectiveErrorMessage(),
              tone: 'error',
              cardRadius: OrcaRadius.CONTROL
            })

            if (embeddedTailscaleService.isAvailable()) {
              Row({ space: OrcaSpacing.SM }) {
                Column() {
                  OrcaPrimaryButton({
                    label: t('hosts.tailscale.retry'),
                    leadingSymbol: $r('sys.symbol.arrow_clockwise'),
                    buttonHeight: OrcaTouch.COMPACT_CHIP,
                    isEnabled: !this.busy,
                    loading: this.busy,
                    onTap: () => {
                      void this.handleSignIn();
                    }
                  })
                }
                .layoutWeight(1)

                if (this.onEditServer !== undefined) {
                  OrcaSecondaryButton({
                    label: t('hosts.tailscale.editServer'),
                    leadingSymbol: $r('sys.symbol.gearshape'),
                    fullWidth: false,
                    buttonHeight: OrcaTouch.COMPACT_CHIP,
                    isEnabled: !this.busy,
                    onTap: () => {
                      if (this.onEditServer) {
                        this.onEditServer();
                      }
                    }
                  })
                }
              }
              .width('100%')
            }
          }
          .width('100%')
        } else if (!this.isDemoShowcase() && embeddedTailscaleService.isAvailable()) {
          // Standard Sign-In / Log-Out action row (when not showing Auth card or Error card)
          if (this.snapshot.authUrl.length === 0 && this.snapshot.state !== 'running') {
            Row({ space: OrcaSpacing.SM }) {
              Column() {
                OrcaPrimaryButton({
                  label: this.busy || this.snapshot.state === 'starting'
                    ? t('hosts.tailscale.preparingLogin')
                    : t('hosts.tailscale.signIn'),
                  buttonHeight: OrcaTouch.COMPACT_CHIP,
                  isEnabled: !this.busy,
                  loading: this.busy || this.snapshot.state === 'starting',
                  onTap: () => {
                    void this.handleSignIn();
                  }
                })
              }
              .layoutWeight(1)
            }
            .width('100%')
          } else if (this.snapshot.state === 'running') {
            Row({ space: OrcaSpacing.SM }) {
              OrcaSecondaryButton({
                label: t('hosts.tailscale.logout'),
                fullWidth: false,
                destructive: true,
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                isEnabled: !this.busy,
                onTap: () => {
                  this.confirmLogout();
                }
              })
            }
            .width('100%')
          }
        }

        // Non-error informational note
        if (this.note.length > 0 && !this.noteIsError && !this.isDemoShowcase()) {
          OrcaInlineBanner({
            message: this.note,
            tone: 'info',
            cardRadius: OrcaRadius.CONTROL
          })
        }
      }
      .width('100%')
      .padding(OrcaSpacing.LG)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
  }
}

import { pasteboard } from '@kit.BasicServicesKit';
import { t } from '../../i18n/harmony-i18n';
import { buildI18nParams } from '../../state/SettingsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot,
  TailscaleStatus,
  tailscaleStatusLabel
} from '../../tailscale/tailscale-types';
import { OrcaInlineBanner, OrcaToggleRow } from '../../ui/OrcaFormRows';
import {
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import { OrcaSettingsDivider } from '../../ui/OrcaSettingsShell';
import { OrcaRadius, OrcaSpacing, OrcaTouch, OrcaTypography } from '../../ui/OrcaTheme';
import { StatusDot } from '../../ui/StatusViews';
import { isDemoModeEffective, maskDemoIp, maskDemoTailnet } from '../../state/demo-mode-mask';

@ComponentV2
export struct TailscaleSection {
  @Param language: string = 'en';
  @Param demoMode: boolean = false;
  @Event onStatusChanged: (status: TailscaleStatus) => void = () => {};

  @Local private snapshot: TailscaleStateSnapshot = createInitialTailscaleSnapshot();
  @Local private tailscaleEnabled: boolean = false;
  @Local private busy: boolean = false;
  @Local private note: string = '';
  @Local private noteIsError: boolean = false;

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
      default:
        return 'inactive';
    }
  }

  private onlinePeerCount(): number {
    if (this.isDemoShowcase()) {
      return 2;
    }
    let count = 0;
    for (const p of this.snapshot.peers) {
      if (p.online) {
        count++;
      }
    }
    return count;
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
      if (this.snapshot.authUrl) {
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
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.note = t('hosts.tailscale.authUrlCopied');
      this.noteIsError = false;
    } catch {
      this.note = url;
      this.noteIsError = false;
    }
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
      this.note = t('hosts.tailscale.loggedOut');
      this.noteIsError = false;
    } catch (err) {
      this.note = err instanceof Error ? err.message : String(err);
      this.noteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  private peersSummaryText(): string {
    const rawTailnet = this.isDemoShowcase() ? 'demo-tailnet.ts.net' : this.snapshot.tailnetName;
    const totalPeers = this.isDemoShowcase() ? 2 : this.snapshot.peers.length;
    const tailnet = maskDemoTailnet(rawTailnet, this.demoMode) || t('settings.harmony.menu.tailscaleConnected');
    const params = buildI18nParams('tailnet', tailnet, 'online', this.onlinePeerCount());
    params['total'] = totalPeers;
    return t('hosts.tailscale.peersSummary', params);
  }

  build() {
    Column() {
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

      Column({ space: 10 }) {
        // Status row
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
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.isDemoShowcase() || this.snapshot.selfIp) {
            OrcaStatusPill({
              label: maskDemoIp(this.isDemoShowcase() ? '100.64.12.8' : this.snapshot.selfIp, this.demoMode),
              tone: 'accent'
            })
          }
        }
        .width('100%')

        if (this.isDemoShowcase() || this.snapshot.tailnetName || (this.snapshot.state === 'running' && this.snapshot.peers.length > 0)) {
          Text(this.peersSummaryText())
            .fontSize($r('app.float.orca_badge_size'))
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .fontColor($r('app.color.orca_muted'))
        }

        if (!this.isDemoShowcase() && embeddedTailscaleService.isAvailable()) {
          Row({ space: OrcaSpacing.SM }) {
            if (this.snapshot.authUrl.length > 0 && this.snapshot.state !== 'running') {
              Column() {
                OrcaPrimaryButton({
                  label: t('hosts.tailscale.openLogin'),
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
                fullWidth: false,
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                onTap: () => this.copyAuthUrl()
              })
            } else if (this.snapshot.state !== 'running') {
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
            } else {
              OrcaSecondaryButton({
                label: t('hosts.tailscale.logout'),
                fullWidth: false,
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                isEnabled: !this.busy,
                onTap: () => {
                  void this.handleLogout();
                }
              })
            }
          }
          .width('100%')
        }

        if (this.note.length > 0 && !this.demoMode) {
          OrcaInlineBanner({
            message: this.note,
            tone: this.noteIsError ? 'error' : 'info',
            cardRadius: OrcaRadius.SURFACE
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

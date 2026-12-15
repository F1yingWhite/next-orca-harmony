import { t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';
import { isDemoModeEffective } from '../../state/demo-mode-mask';
import { buildI18nParams } from '../../state/SettingsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import {
  ControlUrlValidationResult,
  OFFICIAL_TAILSCALE_CONTROL_URL,
  TailscaleControlUrlErrorCode
} from '../../tailscale/tailscale-control-server';
import {
  createInitialTailscaleSnapshot,
  TailscaleStateSnapshot
} from '../../tailscale/tailscale-types';
import { showConfirmDialog, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill,
  OrcaTextField
} from '../../ui/OrcaPrimitives';
import { OrcaSettingsDivider } from '../../ui/OrcaSettingsShell';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';

export function localizeControlUrlError(code: TailscaleControlUrlErrorCode | null): string {
  switch (code) {
    case 'invalid-scheme':
      return t('settings.harmony.tailscale.errorInvalidScheme');
    case 'missing-host':
      return t('settings.harmony.tailscale.errorMissingHost');
    case 'unsupported-credentials':
      return t('settings.harmony.tailscale.errorUnsupportedCredentials');
    case 'has-query-or-fragment':
      return t('settings.harmony.tailscale.errorQueryOrFragment');
    case 'invalid-url':
      return t('settings.harmony.tailscale.errorInvalidUrl');
    default:
      return '';
  }
}

@ComponentV2
export struct TailscaleControlServerSection {
  @Param language: string = 'en';
  @Param demoMode: boolean = false;
  @Param expandTrigger: number = 0;

  @Local private expanded: boolean = false;
  @Local private snapshot: TailscaleStateSnapshot = createInitialTailscaleSnapshot();
  @Local private savedControlUrl: string = '';
  @Local private controlUrlDraft: string = '';
  @Local private authKeyDraft: string = '';
  @Local private busy: boolean = false;
  @Local private statusNote: string = '';
  @Local private statusNoteIsError: boolean = false;

  private unsubscribeState: (() => void) | null = null;

  @Monitor('expandTrigger')
  onExpandTriggerChanged(): void {
    if (this.expandTrigger > 0) {
      this.expanded = true;
    }
  }

  aboutToAppear(): void {
    this.snapshot = embeddedTailscaleService.getSnapshot();
    this.savedControlUrl = embeddedTailscaleService.getControlUrl();
    this.controlUrlDraft = this.savedControlUrl;
    if (embeddedTailscaleService.isCustomControlServer()) {
      this.expanded = true;
    }

    this.unsubscribeState = embeddedTailscaleService.onStateChange((next: TailscaleStateSnapshot) => {
      const prevSaved = this.savedControlUrl;
      const latestSaved = embeddedTailscaleService.getControlUrl();
      this.snapshot = next;
      this.savedControlUrl = latestSaved;
      if (latestSaved !== prevSaved && this.controlUrlDraft === prevSaved) {
        this.controlUrlDraft = latestSaved;
      }
    });
  }

  aboutToDisappear(): void {
    if (this.unsubscribeState) {
      this.unsubscribeState();
      this.unsubscribeState = null;
    }
    this.authKeyDraft = '';
  }

  private isDemoShowcase(): boolean {
    return isDemoModeEffective(this.demoMode);
  }

  private isServiceActive(): boolean {
    return (
      this.snapshot.state === 'running' ||
      this.snapshot.state === 'starting' ||
      this.snapshot.state === 'needs-login'
    );
  }

  private isCustomConfigured(): boolean {
    return !this.isDemoShowcase() && this.savedControlUrl.length > 0;
  }

  private currentValidation(): ControlUrlValidationResult {
    return embeddedTailscaleService.validateControlUrl(this.controlUrlDraft);
  }

  private inlineValidationError(): string {
    const trimmed = this.controlUrlDraft.trim();
    if (trimmed.length === 0) {
      return '';
    }
    const result = this.currentValidation();
    return result.valid ? '' : localizeControlUrlError(result.errorCode);
  }

  private hasUrlChanged(): boolean {
    const result = this.currentValidation();
    if (!result.valid) {
      return false;
    }
    return result.normalizedUrl !== this.savedControlUrl;
  }

  private hasAuthKey(): boolean {
    return this.authKeyDraft.trim().length > 0;
  }

  private canApply(): boolean {
    if (this.busy || this.isDemoShowcase() || !embeddedTailscaleService.isAvailable()) {
      return false;
    }
    const validation = this.currentValidation();
    if (!validation.valid) {
      return false;
    }
    return this.hasUrlChanged() || this.hasAuthKey();
  }

  private canResetToOfficial(): boolean {
    if (this.busy || this.isDemoShowcase() || !embeddedTailscaleService.isAvailable()) {
      return false;
    }
    return this.savedControlUrl.length > 0 || this.controlUrlDraft.trim().length > 0;
  }

  private primaryButtonLabel(): string {
    if (this.busy) {
      return t('settings.harmony.tailscale.applyingServer');
    }
    if (this.hasUrlChanged() && this.hasAuthKey()) {
      return t('settings.harmony.tailscale.applyAndSignIn');
    }
    if (this.hasUrlChanged()) {
      return t('settings.harmony.tailscale.saveServer');
    }
    if (this.hasAuthKey()) {
      return t('settings.harmony.tailscale.signInWithKey');
    }
    return t('settings.harmony.tailscale.saveServer');
  }

  private headerSubtitle(): string {
    if (this.isCustomConfigured()) {
      const host = embeddedTailscaleService.getControlServerDisplayHost();
      return t('settings.harmony.tailscale.customServerHost', buildI18nParams('host', host));
    }
    return t('settings.harmony.tailscale.officialServerSummary');
  }

  private handleApplyTap(): void {
    if (!this.canApply()) {
      return;
    }
    const urlChanged = this.hasUrlChanged();
    if (urlChanged && this.isServiceActive()) {
      showConfirmDialog(
        {
          title: t('settings.harmony.tailscale.switchConfirmTitle'),
          message: t('settings.harmony.tailscale.switchConfirmMessage'),
          confirmLabel: t('settings.harmony.tailscale.switchConfirmAction'),
          cancelLabel: t('common.cancel'),
          destructive: false,
          onConfirm: () => {
            void this.executeApply();
          }
        },
        this.getUIContext()
      );
      return;
    }
    void this.executeApply();
  }

  private async executeApply(): Promise<void> {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    const validation = this.currentValidation();
    if (!validation.valid) {
      this.statusNote = localizeControlUrlError(validation.errorCode);
      this.statusNoteIsError = true;
      return;
    }

    const urlChanged = validation.normalizedUrl !== this.savedControlUrl;
    const oneShotKey = this.authKeyDraft.trim();
    this.authKeyDraft = '';

    this.busy = true;
    this.statusNote = '';
    this.statusNoteIsError = false;
    try {
      if (urlChanged) {
        const shouldRestart = this.isServiceActive() || oneShotKey.length > 0;
        const result = await embeddedTailscaleService.setControlServer(this.controlUrlDraft, {
          autoRestart: shouldRestart,
          authKey: oneShotKey.length > 0 ? oneShotKey : undefined
        });
        if (!result.ok) {
          this.statusNote = localizeControlUrlError(result.errorCode) || t('settings.harmony.tailscale.serverSwitchFailed');
          this.statusNoteIsError = true;
          return;
        }
        this.savedControlUrl = result.controlUrl;
        this.controlUrlDraft = result.controlUrl;
        if (result.snapshot.state === 'error' && result.snapshot.error) {
          this.statusNote = result.snapshot.error;
          this.statusNoteIsError = true;
        } else {
          const toastKey = oneShotKey.length > 0
            ? 'settings.harmony.tailscale.serverSwitchedSigningIn'
            : 'settings.harmony.tailscale.serverSaved';
          showToastMessage(t(toastKey), 2200, this.getUIContext());
        }
      } else if (oneShotKey.length > 0) {
        const snap = await embeddedTailscaleService.signIn({
          authKey: oneShotKey,
          openBrowser: false
        });
        if (snap.state === 'error' && snap.error) {
          this.statusNote = snap.error;
          this.statusNoteIsError = true;
        } else {
          showToastMessage(t('settings.harmony.tailscale.authKeySubmitted'), 2200, this.getUIContext());
        }
      }
    } catch (err) {
      this.statusNote = err instanceof Error ? err.message : String(err);
      this.statusNoteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  private handleResetTap(): void {
    if (!this.canResetToOfficial()) {
      return;
    }
    if (this.savedControlUrl.length === 0) {
      this.controlUrlDraft = '';
      this.authKeyDraft = '';
      this.statusNote = '';
      this.statusNoteIsError = false;
      return;
    }
    if (this.isServiceActive()) {
      showConfirmDialog(
        {
          title: t('settings.harmony.tailscale.resetConfirmTitle'),
          message: t('settings.harmony.tailscale.resetConfirmMessage'),
          confirmLabel: t('settings.harmony.tailscale.resetOfficial'),
          cancelLabel: t('common.cancel'),
          destructive: false,
          onConfirm: () => {
            void this.executeReset();
          }
        },
        this.getUIContext()
      );
      return;
    }
    void this.executeReset();
  }

  private async executeReset(): Promise<void> {
    if (this.busy || this.isDemoShowcase()) {
      return;
    }
    this.busy = true;
    this.authKeyDraft = '';
    this.statusNote = '';
    this.statusNoteIsError = false;
    try {
      const result = await embeddedTailscaleService.resetControlServer({
        autoRestart: this.isServiceActive()
      });
      this.savedControlUrl = result.controlUrl;
      this.controlUrlDraft = '';
      if (result.snapshot.state === 'error' && result.snapshot.error) {
        this.statusNote = result.snapshot.error;
        this.statusNoteIsError = true;
      } else {
        showToastMessage(t('settings.harmony.tailscale.resetOfficialDone'), 2000, this.getUIContext());
      }
    } catch (err) {
      this.statusNote = err instanceof Error ? err.message : String(err);
      this.statusNoteIsError = true;
    } finally {
      this.busy = false;
    }
  }

  build() {
    Column({ space: 0 }) {
      // Collapsible accordion header row
      Row({ space: OrcaSpacing.MD }) {
        Column({ space: OrcaSpacing.XXS }) {
          Row({ space: OrcaSpacing.SM }) {
            Text(t('settings.harmony.tailscale.controlServerTitle'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .lineHeight($r('app.float.orca_rowtitle_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
              .constraintSize({ minWidth: 0 })

            if (this.isCustomConfigured()) {
              OrcaStatusPill({
                label: t('settings.harmony.tailscale.customBadge'),
                tone: 'purple'
              })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.headerSubtitle())
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .constraintSize({ minWidth: 0 })
        .alignItems(HorizontalAlign.Start)

        SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_muted')])
      }
      .width('100%')
      .constraintSize({ minHeight: 56 })
      .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
      .alignItems(VerticalAlign.Center)
      .stateStyles({
        normal: { .backgroundColor(Color.Transparent) },
        pressed: { .backgroundColor($r('app.color.orca_pressed')) }
      })
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .accessibilityText(t('settings.harmony.tailscale.controlServerTitle'))
      .onClick(() => {
        systemKits.haptics.impact('selection');
        this.expanded = !this.expanded;
      })

      if (this.expanded) {
        OrcaSettingsDivider()

        Column({ space: OrcaSpacing.MD }) {
          // Control Server URL field
          Column({ space: OrcaSpacing.XS }) {
            OrcaTextField({
              label: t('settings.harmony.tailscale.controlUrlLabel'),
              placeholder: OFFICIAL_TAILSCALE_CONTROL_URL,
              value: this.controlUrlDraft,
              errorText: this.inlineValidationError(),
              inputType: InputType.URL,
              enterKeyType: EnterKeyType.Next,
              monospace: true,
              showClearButton: true,
              isEnabled: !this.busy && !this.isDemoShowcase() && embeddedTailscaleService.isAvailable(),
              onChange: (next: string) => {
                this.controlUrlDraft = next;
                if (this.statusNoteIsError) {
                  this.statusNote = '';
                  this.statusNoteIsError = false;
                }
              },
              onSubmit: () => {
                if (this.canApply()) {
                  this.handleApplyTap();
                }
              }
            })

            Text(t('settings.harmony.tailscale.controlUrlHint'))
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontColor($r('app.color.orca_muted'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // One-shot Pre-Auth Key field
          Column({ space: OrcaSpacing.XS }) {
            OrcaTextField({
              label: t('settings.harmony.tailscale.authKeyLabel'),
              placeholder: 'tskey-auth-...',
              value: this.authKeyDraft,
              inputType: InputType.Password,
              enterKeyType: EnterKeyType.Done,
              monospace: true,
              showClearButton: true,
              isEnabled: !this.busy && !this.isDemoShowcase() && embeddedTailscaleService.isAvailable(),
              onChange: (next: string) => {
                this.authKeyDraft = next;
              },
              onSubmit: () => {
                if (this.canApply()) {
                  this.handleApplyTap();
                }
              }
            })

            Text(t('settings.harmony.tailscale.authKeyHint'))
              .fontSize($r('app.float.orca_meta_size'))
              .lineHeight($r('app.float.orca_meta_line'))
              .fontColor($r('app.color.orca_muted'))
              .width('100%')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // Warning notice when changing server while active
          if (this.hasUrlChanged() && this.isServiceActive()) {
            OrcaInlineBanner({
              message: t('settings.harmony.tailscale.switchActiveNotice'),
              tone: 'warning',
              cardRadius: OrcaRadius.CONTROL
            })
          }

          // Action buttons
          Row({ space: OrcaSpacing.SM }) {
            Column() {
              OrcaPrimaryButton({
                label: this.primaryButtonLabel(),
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                isEnabled: this.canApply(),
                loading: this.busy,
                onTap: () => {
                  this.handleApplyTap();
                }
              })
            }
            .layoutWeight(1)

            if (this.canResetToOfficial()) {
              OrcaSecondaryButton({
                label: t('settings.harmony.tailscale.resetOfficial'),
                fullWidth: false,
                buttonHeight: OrcaTouch.COMPACT_CHIP,
                isEnabled: !this.busy,
                onTap: () => {
                  this.handleResetTap();
                }
              })
            }
          }
          .width('100%')

          if (this.statusNote.length > 0 && !this.isDemoShowcase()) {
            OrcaInlineBanner({
              message: this.statusNote,
              tone: this.statusNoteIsError ? 'error' : 'info',
              cardRadius: OrcaRadius.CONTROL
            })
          }
        }
        .width('100%')
        .padding(OrcaSpacing.LG)
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }
}

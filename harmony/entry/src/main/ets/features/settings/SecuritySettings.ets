import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaSettingsPage, OrcaSettingsSection } from '../../ui/OrcaSettingsShell';
import { OrcaIconSize, OrcaSpacing } from '../../ui/OrcaTheme';

@ComponentV2
export struct SecuritySettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private availabilityText: string = '';
  @Local private available: boolean = false;

  aboutToAppear(): void {
    void this.checkAvailability();
  }

  private async checkAvailability(): Promise<void> {
    if (!this.store.kits) {
      this.availabilityText = t('settings.harmony.security.unavailable');
      return;
    }
    const status = await this.store.kits.auth.isAvailable();
    this.available = status.available;
    this.availabilityText = status.available
      ? t('settings.harmony.security.supportedMethods', buildI18nParams('methods', status.supportedKinds.join(', ')))
      : status.message;
  }

  private async toggleBiometric(next: boolean): Promise<void> {
    if (next && this.store.kits) {
      const result = await this.store.kits.auth.authenticate({
        title: t('settings.harmony.security.enableTitle'),
        reason: t('settings.harmony.security.enableReason'),
        allowPinFallback: true
      });
      if (!result.authenticated) {
        if (!result.cancelled && result.message) {
          this.store.setBanner(result.message, true);
        }
        this.store.notify();
        return;
      }
    }
    this.store.setBiometricGuardEnabled(next);
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.harmony.security.title'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: t('settings.harmony.security.authSection'),
        footer: this.availabilityText
      }) {
        OrcaToggleRow({
          title: t('settings.harmony.security.biometricGuard'),
          subtitle: t('settings.harmony.security.biometricGuardDesc'),
          isOn: this.store.biometricGuardEnabled,
          isEnabled: this.available || this.store.biometricGuardEnabled,
          grouped: true,
          showDivider: false,
          onChange: (v: boolean) => {
            void this.toggleBiometric(v);
          }
        })
      }

      OrcaSettingsSection({
        title: t('settings.harmony.security.encryptionSection'),
        cardPadding: OrcaSpacing.LG
      }) {
        Column({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.SM }) {
            SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_done')])
            Text(t('settings.harmony.security.e2eeStorage'))
              .layoutWeight(1)
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(t('settings.harmony.security.e2eeStorageDesc'))
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight(19)
            .fontColor($r('app.color.orca_muted'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
  }
}

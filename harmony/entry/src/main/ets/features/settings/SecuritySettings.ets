import { t } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaSpacing,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar } from '../../ui/StatusViews';

@ComponentV2
export struct SecuritySettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private availabilityText: string = '';
  @Local private available: boolean = false;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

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
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('settings.harmony.security.title'),
        onBack: () => this.onBack()
      })

      Scroll() {
        Column() {
          Column({ space: OrcaSpacing.LG }) {
            Column() {
              Text(t('settings.harmony.security.authSection'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                OrcaToggleRow({
                  title: t('settings.harmony.security.biometricGuard'),
                  subtitle: t('settings.harmony.security.biometricGuardDesc'),
                  isOn: this.store.biometricGuardEnabled,
                  isEnabled: this.available || this.store.biometricGuardEnabled,
                  grouped: true,
                  showDivider: this.availabilityText.length > 0,
                  onChange: (v: boolean) => {
                    void this.toggleBiometric(v);
                  }
                })

                if (this.availabilityText) {
                  Text(this.availabilityText)
                    .fontSize($r('app.float.orca_rowsubtitle_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .width('100%')
                    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: OrcaSpacing.MD })
                }
              }
            }
            .width('100%')

            Column() {
              Text(t('settings.harmony.security.encryptionSection'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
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

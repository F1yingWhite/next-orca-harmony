import { unifiedDataChannel } from '@kit.ArkData';
import { BreakpointType } from '../../navigation/Routes';
import { isTailscaleEndpoint } from '../../mobile/orca-mobile';
import { hostFingerprint } from '../../security/byte-codec';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import {
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaStatusPill
} from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar } from '../../ui/StatusViews';
import { t } from '../../i18n/harmony-i18n';

@ComponentV2
export struct PairConfirmScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onPaired: () => void = () => {};

  @Local private pairSubmitting: boolean = false;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private isBusyState(): boolean {
    return this.pairSubmitting || this.store.busy;
  }


  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('app.pairConfirm.title'),
        backA11y: t('common.back'),
        onBack: () => {
          this.store.pendingOffer = null;
          this.onBack();
        }
      })

      Scroll() {
        Column() {
          Column() {
            if (this.store.pendingOffer !== null) {
            OrcaGroupedCard({ cardPadding: OrcaSpacing.LGX }) {
              Column({ space: 14 }) {
                Row({ space: OrcaSpacing.MD }) {
                  Stack({ alignContent: Alignment.Center }) {
                    SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                      .fontSize(OrcaIconSize.XXL)
                      .fontColor([$r('app.color.orca_blue')])
                  }
                  .width(44)
                  .height(44)
                  .borderRadius(OrcaRadius.CONTROL)
                  .backgroundColor($r('app.color.orca_skill_token_bg'))

                  Column({ space: OrcaSpacing.XXS }) {
                    Text(this.store.displayHostName('', this.store.pendingOffer.hostName))
                      .fontSize($r('app.float.orca_chatheading1_size'))
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.orca_foreground'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(t('home.pairing.e2eeVerification'))
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Row({ space: OrcaSpacing.XSM }) {
                  OrcaStatusPill({
                    label: this.store.pendingOffer.relay
                      ? t('home.pairing.directRelay')
                      : (isTailscaleEndpoint(this.store.pendingOffer.endpoint)
                        ? t('home.pairing.directTailscale')
                        : t('home.pairing.directLan')),
                    tone: 'accent'
                  })

                  if (this.store.pendingOffer.relay && isTailscaleEndpoint(this.store.pendingOffer.endpoint)) {
                    OrcaStatusPill({
                      label: 'Tailscale',
                      tone: 'muted'
                    })
                  }
                }
                .width('100%')

                Column({ space: 4 }) {
                  Text(this.store.displayEndpoint(this.store.pendingOffer.endpoint, ''))
                    .fontSize(OrcaTypography.CODE_DENSE)
                    .lineHeight(OrcaTypography.CODE_DENSE_LINE)
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_muted'))
                    .wordBreak(WordBreak.BREAK_ALL)

                  if (this.store.pendingOffer.relay) {
                    Text(`Relay: ${this.store.demoModeEnabled ? 'demo-relay-host' : this.store.pendingOffer.relay.relayHostId} · ${this.store.displayEndpoint(this.store.pendingOffer.relay.cellUrl, '')}`)
                      .fontSize(OrcaTypography.BADGE)
                      .lineHeight(OrcaTypography.BADGE_LINE)
                      .fontFamily(OrcaTypography.MONO_FAMILY)
                      .fontColor($r('app.color.orca_text_tertiary'))
                      .wordBreak(WordBreak.BREAK_ALL)
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Divider()
                  .color($r('app.color.orca_separator'))
                  .strokeWidth(0.5)

                Column({ space: OrcaSpacing.SM }) {
                  Row({ space: OrcaSpacing.XSM }) {
                    SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_done')])
                    Text(t('app.pairConfirm.fingerprint'))
                      .fontSize($r('app.float.orca_meta_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_muted'))
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text(hostFingerprint(this.store.pendingOffer.publicKeyB64))
                    .fontSize($r('app.float.orca_chatheading1_size'))
                    .lineHeight($r('app.float.orca_chatheading1_line'))
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontWeight(FontWeight.Bold)
                    .letterSpacing(1.5)
                    .fontColor($r('app.color.orca_foreground'))
                    .textAlign(TextAlign.Center)
                    .width('100%')
                    .padding(OrcaSpacing.LG)
                    .backgroundColor($r('app.color.orca_surface_raised'))
                    .border({ width: 0.5, color: $r('app.color.orca_border') })
                    .borderRadius(OrcaRadius.CONTROL)
                    .copyOption(CopyOptions.LocalDevice)
                    .draggable(true)
                    .onDragStart((event: DragEvent) => {
                      if (!this.store.pendingOffer) {
                        return {};
                      }
                      const data = new unifiedDataChannel.UnifiedData();
                      const record = new unifiedDataChannel.PlainText();
                      record.textContent = hostFingerprint(this.store.pendingOffer.publicKeyB64);
                      data.addRecord(record);
                      event.setData(data);
                      return {};
                    })

                  Text(t('home.pairing.compareFingerprint'))
                    .fontSize($r('app.float.orca_footnote_size'))
                    .lineHeight($r('app.float.orca_footnote_line'))
                    .fontColor($r('app.color.orca_muted'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Column({ space: 10 }) {
                  OrcaPrimaryButton({
                    label: this.isBusyState()
                      ? t('home.pairing.connectingVerifying')
                      : t('home.pairing.fingerprintMatches'),
                    leadingSymbol: $r('sys.symbol.checkmark_shield_fill'),
                    loading: this.isBusyState(),
                    isEnabled: !this.isBusyState(),
                    onTap: () => {
                      this.pairSubmitting = true;
                      void this.store.confirmPair().then((host) => {
                        this.pairSubmitting = false;
                        if (host) {
                          this.onPaired();
                        }
                      });
                    }
                  })

                  OrcaSecondaryButton({
                    label: t('common.cancel'),
                    isEnabled: !this.isBusyState(),
                    onTap: () => {
                      this.store.pendingOffer = null;
                      this.onBack();
                    }
                  })
                }
                .width('100%')
                .margin({ top: OrcaSpacing.XS })
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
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

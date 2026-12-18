import { unifiedDataChannel } from '@kit.ArkData';
import { BreakpointType } from '../../navigation/Routes';
import { isTailscaleEndpoint } from '../../mobile/orca-mobile';
import { hostFingerprint } from '../../security/byte-codec';
import { PairingOffer, PairingRelay } from '../../security/pairing-codec';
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
  @Local private offerSnapshot: PairingOffer | null = null;

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  aboutToAppear(): void {
    this.offerSnapshot = this.store.pendingOffer;
  }

  aboutToDisappear(): void {
    if (this.offerSnapshot !== null && this.store.pendingOffer === this.offerSnapshot) {
      this.store.pendingOffer = null;
    }
  }

  private activeOffer(): PairingOffer | null {
    return this.store.pendingOffer ?? this.offerSnapshot;
  }

  private activeOfferHostName(): string {
    return this.activeOffer()?.hostName ?? '';
  }

  private activeOfferEndpoint(): string {
    return this.activeOffer()?.endpoint ?? '';
  }

  private activeOfferRelay(): PairingRelay | undefined {
    return this.activeOffer()?.relay;
  }

  private activeOfferTransportLabel(): string {
    if (this.activeOfferRelay()) {
      return t('home.pairing.directRelay');
    }
    return isTailscaleEndpoint(this.activeOfferEndpoint())
      ? t('home.pairing.directTailscale')
      : t('home.pairing.directLan');
  }

  private activeOfferRelaySummary(): string {
    const relay = this.activeOfferRelay();
    if (!relay) {
      return '';
    }
    const relayHost = this.store.demoModeEnabled ? 'demo-relay-host' : relay.relayHostId;
    return `Relay: ${relayHost} · ${this.store.displayEndpoint(relay.cellUrl, '')}`;
  }

  private activeOfferFingerprint(): string {
    const key = this.activeOffer()?.publicKeyB64 ?? '';
    if (!key) {
      return '';
    }
    try {
      return hostFingerprint(key);
    } catch {
      return '';
    }
  }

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
          this.onBack();
        }
      })

      Scroll() {
        Column() {
          Column() {
            if (this.activeOffer() !== null) {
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
                    Text(this.store.displayHostName('', this.activeOfferHostName()))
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
                    label: this.activeOfferTransportLabel(),
                    tone: 'accent'
                  })

                  if (this.activeOfferRelay() && isTailscaleEndpoint(this.activeOfferEndpoint())) {
                    OrcaStatusPill({
                      label: 'Tailscale',
                      tone: 'muted'
                    })
                  }
                }
                .width('100%')

                Column({ space: 4 }) {
                  Text(this.store.displayEndpoint(this.activeOfferEndpoint(), ''))
                    .fontSize(OrcaTypography.CODE_DENSE)
                    .lineHeight(OrcaTypography.CODE_DENSE_LINE)
                    .fontFamily(OrcaTypography.MONO_FAMILY)
                    .fontColor($r('app.color.orca_muted'))
                    .wordBreak(WordBreak.BREAK_ALL)

                  if (this.activeOfferRelay()) {
                    Text(this.activeOfferRelaySummary())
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

                  Text(this.activeOfferFingerprint())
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
                      const fingerprint = this.activeOfferFingerprint();
                      if (!fingerprint) {
                        return {};
                      }
                      const data = new unifiedDataChannel.UnifiedData();
                      const record = new unifiedDataChannel.PlainText();
                      record.textContent = fingerprint;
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
                      if (this.isBusyState()) {
                        return;
                      }
                      this.pairSubmitting = true;
                      void this.store.confirmPair().then((host) => {
                        this.pairSubmitting = false;
                        if (host) {
                          this.onPaired();
                        }
                      }).catch(() => {
                        this.pairSubmitting = false;
                      });
                    }
                  })

                  OrcaSecondaryButton({
                    label: t('common.cancel'),
                    isEnabled: !this.isBusyState(),
                    onTap: () => {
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

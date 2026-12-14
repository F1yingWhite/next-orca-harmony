import { LengthMetrics } from '@kit.ArkUI';
import { BreakpointType } from '../../navigation/Routes';
import { systemKits } from '../../platform/system-kits-facade';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import {
  OrcaGroupedCard,
  OrcaPrimaryButton,
  OrcaSecondaryButton
} from '../../ui/OrcaPrimitives';
import {
  OrcaFeedback,
  OrcaIconSize,
  OrcaRadius,
  OrcaShadow,
  OrcaSpacing,
  OrcaTouch,
  orcaScrollBarState,
  orcaScrollBarWidth
} from '../../ui/OrcaTheme';
import {
  getPrivacyConsentCopy,
  LegalDocumentKind,
  PrivacyConsentCopy
} from './legal-content';

@ComponentV2
export struct PrivacyConsentDialog {
  @Param language: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param accepting: boolean = false;
  @Event onAccept: () => void = () => {};
  @Event onDecline: () => void = () => {};
  @Event onOpenDocument: (kind: LegalDocumentKind) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private copy(): PrivacyConsentCopy {
    return getPrivacyConsentCopy(this.language || undefined);
  }

  private scrollMaxHeight(): number {
    const windowHeight = this.windowMetrics.windowHeightVp;
    if (windowHeight <= 0) {
      return 340;
    }
    const usableHeight = Math.max(
      240,
      windowHeight - this.windowMetrics.statusBarHeightVp - this.windowMetrics.navIndicatorHeightVp - OrcaSpacing.LG * 2
    );
    // Reserve height for header, dividers, and the two footer buttons so they never clip on short/landscape screens.
    return Math.max(120, Math.floor(usableHeight * 0.88 - 260));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.orca_scrim'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.Block)

      Column({ space: 0 }) {
        Column({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.MD }) {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                .fontSize(OrcaIconSize.XXL)
                .fontColor([$r('app.color.orca_blue')])
            }
            .width(44)
            .height(44)
            .borderRadius(OrcaRadius.CONTROL)
            .backgroundColor($r('app.color.orca_selected'))

            Column({ space: OrcaSpacing.XXS }) {
              Text(this.copy().title)
                .fontSize($r('app.float.orca_navtitle_size'))
                .lineHeight($r('app.float.orca_navtitle_line'))
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.orca_foreground'))
                .width('100%')
              Text(this.copy().subtitle)
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .flexShrink(0)
        .padding({
          left: OrcaSpacing.LGX,
          right: OrcaSpacing.LGX,
          top: OrcaSpacing.LGX,
          bottom: OrcaSpacing.MD
        })

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)

        Scroll() {
          Column({ space: OrcaSpacing.MD }) {
            Text(this.copy().summaryLead)
              .fontSize($r('app.float.orca_body_size'))
              .lineHeight($r('app.float.orca_body_line'))
              .fontColor($r('app.color.orca_foreground'))
              .width('100%')

            OrcaGroupedCard({
              cardRadius: OrcaRadius.SURFACE,
              cardColor: $r('app.color.orca_grouped'),
              cardPadding: OrcaSpacing.MD
            }) {
              Column({ space: OrcaSpacing.SM }) {
                ForEach(this.copy().highlights, (item: string, idx: number) => {
                  Row({ space: OrcaSpacing.SM }) {
                    Text('•')
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .fontWeight(FontWeight.Bold)
                      .fontColor($r('app.color.orca_blue'))
                    Text(item)
                      .fontSize($r('app.float.orca_rowsubtitle_size'))
                      .lineHeight(19)
                      .fontColor($r('app.color.orca_foreground'))
                      .layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                }, (item: string, idx: number) => `consent-point-${idx}`)
              }
              .width('100%')
            }

            Column({ space: OrcaSpacing.XS }) {
              Text() {
                Span(this.copy().promptPrefix)
                  .fontColor($r('app.color.orca_muted'))
                Span(this.copy().privacyLinkLabel)
                  .fontColor($r('app.color.orca_blue'))
                  .fontWeight(FontWeight.Medium)
                  .decoration({ type: TextDecorationType.Underline, color: $r('app.color.orca_blue') })
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    this.onOpenDocument('privacy');
                  })
                Span(this.copy().andLabel)
                  .fontColor($r('app.color.orca_muted'))
                Span(this.copy().termsLinkLabel)
                  .fontColor($r('app.color.orca_blue'))
                  .fontWeight(FontWeight.Medium)
                  .decoration({ type: TextDecorationType.Underline, color: $r('app.color.orca_blue') })
                  .onClick(() => {
                    systemKits.haptics.impact('selection');
                    this.onOpenDocument('terms');
                  })
                Span(this.copy().promptSuffix)
                  .fontColor($r('app.color.orca_muted'))
              }
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .lineHeight(20)
              .width('100%')

              Flex({
                wrap: FlexWrap.Wrap,
                space: { main: LengthMetrics.vp(OrcaSpacing.SM), cross: LengthMetrics.vp(OrcaSpacing.SM) }
              }) {
                Button({ type: ButtonType.Capsule }) {
                  Row({ space: OrcaSpacing.XS }) {
                    SymbolGlyph($r('sys.symbol.checkmark_shield_fill'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_blue')])
                    Text(this.copy().privacyLinkLabel)
                      .fontSize($r('app.float.orca_buttoncompact_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_blue'))
                      .maxLines(1)
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .height(OrcaTouch.COMPACT_CHIP)
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                .backgroundColor($r('app.color.orca_selected'))
                .stateEffect(false)
                .stateStyles({
                  normal: { .opacity(1) },
                  pressed: { .opacity(OrcaFeedback.PRESSED_OPACITY) }
                })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  this.onOpenDocument('privacy');
                })

                Button({ type: ButtonType.Capsule }) {
                  Row({ space: OrcaSpacing.XS }) {
                    SymbolGlyph($r('sys.symbol.doc_text'))
                      .fontSize(OrcaIconSize.SM)
                      .fontColor([$r('app.color.orca_blue')])
                    Text(this.copy().termsLinkLabel)
                      .fontSize($r('app.float.orca_buttoncompact_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_blue'))
                      .maxLines(1)
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .height(OrcaTouch.COMPACT_CHIP)
                .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                .backgroundColor($r('app.color.orca_selected'))
                .stateEffect(false)
                .stateStyles({
                  normal: { .opacity(1) },
                  pressed: { .opacity(OrcaFeedback.PRESSED_OPACITY) }
                })
                .onClick(() => {
                  systemKits.haptics.impact('selection');
                  this.onOpenDocument('terms');
                })
              }
              .width('100%')
              .margin({ top: OrcaSpacing.XS })
            }
            .width('100%')
          }
          .width('100%')
          .padding({
            left: OrcaSpacing.LGX,
            right: OrcaSpacing.LGX,
            top: OrcaSpacing.MD,
            bottom: OrcaSpacing.MD
          })
        }
        .constraintSize({ maxHeight: this.scrollMaxHeight() })
        .flexShrink(1)
        .width('100%')
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
        .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
        .edgeEffect(EdgeEffect.Spring)

        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)

        Column({ space: OrcaSpacing.SM }) {
          OrcaPrimaryButton({
            label: this.copy().agreeLabel,
            loading: this.accepting,
            isEnabled: !this.accepting,
            onTap: () => this.onAccept()
          })

          OrcaSecondaryButton({
            label: this.copy().declineLabel,
            isEnabled: !this.accepting,
            onTap: () => this.onDecline()
          })
        }
        .width('100%')
        .flexShrink(0)
        .padding({
          left: OrcaSpacing.LGX,
          right: OrcaSpacing.LGX,
          top: OrcaSpacing.MD,
          bottom: OrcaSpacing.LGX
        })
      }
      .width('100%')
      .constraintSize({ maxWidth: 460, maxHeight: '88%' })
      .backgroundColor($r('app.color.orca_card'))
      .borderRadius(OrcaRadius.FLOATING)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
      .shadow(OrcaShadow.FLOATING)
      .clip(true)
    }
    .width('100%')
    .height('100%')
    .padding({
      left: OrcaSpacing.LG,
      right: OrcaSpacing.LG,
      top: this.windowMetrics.statusBarHeightVp + OrcaSpacing.LG,
      bottom: this.windowMetrics.navIndicatorHeightVp + OrcaSpacing.LG
    })
  }
}

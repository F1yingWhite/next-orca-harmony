import { BreakpointType } from '../../navigation/Routes';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaSpacing,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import {
  getAboutLegalCopy,
  getLegalDocument,
  LegalDocumentContent,
  LegalDocumentKind,
  LegalDocumentSection
} from './legal-content';

@ComponentV2
export struct LegalDocumentSheet {
  @Param kind: LegalDocumentKind = 'privacy';
  @Param language: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Event onClose: () => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private documentContent(): LegalDocumentContent {
    return getLegalDocument(this.kind, this.language || undefined);
  }

  private closeLabel(): string {
    return getAboutLegalCopy(this.language || undefined).closeLabel;
  }

  build() {
    Column({ space: 0 }) {
      OrcaSheetHeader({
        title: this.documentContent().title,
        cancelLabel: this.closeLabel(),
        onCancel: () => this.onClose()
      })

      Scroll() {
        Column({ space: OrcaSpacing.MD }) {
          OrcaGroupedCard({
            cardColor: $r('app.color.orca_sheet_group'),
            cardPadding: OrcaSpacing.LG
          }) {
            Column({ space: OrcaSpacing.XS }) {
              Text(this.documentContent().subtitle)
                .fontSize($r('app.float.orca_rowsubtitle_size'))
                .lineHeight($r('app.float.orca_rowsubtitle_line'))
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
              Text(this.documentContent().effectiveDate)
                .fontSize($r('app.float.orca_meta_size'))
                .lineHeight($r('app.float.orca_meta_line'))
                .fontColor($r('app.color.orca_text_tertiary'))
                .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          ForEach(this.documentContent().sections, (section: LegalDocumentSection, idx: number) => {
            OrcaGroupedCard({
              cardColor: $r('app.color.orca_sheet_group'),
              cardPadding: OrcaSpacing.LG
            }) {
              Column({ space: OrcaSpacing.SM }) {
                Text(section.heading)
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .lineHeight($r('app.float.orca_rowtitle_line'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .width('100%')
                Text(section.body)
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .lineHeight(21)
                  .fontColor($r('app.color.orca_foreground'))
                  .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }, (section: LegalDocumentSection, idx: number) => `${this.kind}-${idx}-${section.heading}`)
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          top: OrcaSpacing.MD,
          bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
        })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollable(ScrollDirection.Vertical)
      .nestedScroll({
        scrollForward: NestedScrollMode.SELF_FIRST,
        scrollBackward: NestedScrollMode.SELF_FIRST
      })
      .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_sheet_surface'))
  }
}

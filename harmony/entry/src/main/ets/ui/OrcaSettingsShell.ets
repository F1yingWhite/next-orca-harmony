import { BreakpointType } from '../navigation/Routes';
import { getWindowMetrics, WindowMetricsState } from '../state/WindowMetricsState';
import { OrcaGroupedCard } from './OrcaPrimitives';
import {
  OrcaSpacing,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from './OrcaTheme';
import { OrcaEdgeFadeBackdrop, PageHeaderBar } from './StatusViews';

export const SETTINGS_DIVIDER_INSET_TEXT: number = 16;
export const SETTINGS_DIVIDER_INSET_ICON: number = 56;

@ComponentV2
export struct OrcaSettingsPage {
  @Param title: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param inSplitPane: boolean = false;
  @Param showBack: boolean = true;
  @Param sectionGap: number = OrcaSpacing.LG;
  @BuilderParam content: () => void = this.defaultContent;
  @Event onBack: () => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  @Builder
  private defaultContent() {
  }

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private floatingHeaderHeightVp(): number {
    return 56 + this.windowMetrics.statusBarHeightVp;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll() {
        Column() {
          Column({ space: this.sectionGap }) {
            this.content()
          }
          .width('100%')
          .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
          .padding({
            left: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
            right: horizontalInset(this.effectiveBreakpoint(), this.inSplitPane),
            top: this.floatingHeaderHeightVp() + OrcaSpacing.SM,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.TopStart)
      .width('100%')
      .height('100%')
      .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .fadingEdge(false)
      .edgeEffect(EdgeEffect.Spring)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      Stack({ alignContent: Alignment.Top }) {
        OrcaEdgeFadeBackdrop({
          edge: 'top',
          tone: 'grouped',
          heightVp: this.floatingHeaderHeightVp() + 22,
          blurHeightVp: this.floatingHeaderHeightVp()
        })
        PageHeaderBar({
          title: this.title,
          showBack: this.showBack,
          onBack: () => this.onBack()
        })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}

@ComponentV2
export struct OrcaSettingsSection {
  @Param title: string = '';
  @Param footer: string = '';
  @Param cardPadding: number = 0;
  @Param showBorder: boolean = true;
  @Param luminous: boolean = true;
  @BuilderParam content: () => void = this.defaultContent;

  @Builder
  private defaultContent() {
  }

  build() {
    Column({ space: 0 }) {
      if (this.title) {
        Text(this.title)
          .fontSize($r('app.float.orca_sectionheader_size'))
          .lineHeight($r('app.float.orca_sectionheader_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, bottom: OrcaSpacing.XSM })
      }

      OrcaGroupedCard({
        cardPadding: this.cardPadding,
        showBorder: this.showBorder,
        luminous: this.luminous
      }) {
        this.content()
      }

      if (this.footer) {
        Text(this.footer)
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight($r('app.float.orca_meta_line'))
          .fontColor($r('app.color.orca_muted'))
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.XSM })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct OrcaSettingsDivider {
  @Param insetLeft: number = SETTINGS_DIVIDER_INSET_TEXT;
  @Param insetRight: number = OrcaSpacing.LG;

  build() {
    Divider()
      .color($r('app.color.orca_separator'))
      .strokeWidth(0.5)
      .margin({ left: this.insetLeft, right: this.insetRight })
  }
}

import { BreakpointType } from '../navigation/Routes';
import { systemKits } from '../platform/system-kits-facade';
import { getWindowMetrics, WindowMetricsState } from '../state/WindowMetricsState';
import { OrcaFeedback, OrcaSpacing, OrcaTouch, OrcaTypography, safeBottomInset } from './OrcaTheme';

export function filterSheetPadding(metrics: WindowMetricsState): Padding {
  const compact = metrics.windowBreakpoint === 'sm';
  const inset = compact ? OrcaSpacing.LG : OrcaSpacing.LGX;
  return {
    left: inset,
    right: inset,
    top: compact ? OrcaSpacing.SM : OrcaSpacing.LG,
    bottom: safeBottomInset(metrics.navIndicatorHeightVp, compact ? OrcaSpacing.MD : OrcaSpacing.LGX)
  };
}

export function orcaSheetOptions(
  breakpoint: BreakpointType,
  height: SheetSize | Length = SheetSize.LARGE,
  onDisappear?: () => void
): SheetOptions {
  const metrics = getWindowMetrics();
  const useBottomSheet = breakpoint === 'sm' || metrics.windowHeightCompact || metrics.isFloatingWindow;
  const options: SheetOptions = {
    height: height,
    dragBar: true,
    showClose: false,
    preferType: useBottomSheet ? SheetType.BOTTOM : SheetType.CENTER,
    backgroundColor: $r('app.color.orca_sheet_surface'),
    shouldDismiss: (sheetDismiss: SheetDismiss) => {
      sheetDismiss.dismiss();
    }
  };
  if (onDisappear) {
    options.onDisappear = onDisappear;
  }
  return options;
}

@ComponentV2
export struct OrcaSheetHeader {
  @Param title: string = '';
  @Param cancelLabel: string = '';
  @Param actionLabel: string = '';
  @Param actionEnabled: boolean = true;
  @Param actionDestructive: boolean = false;
  @Event onCancel: () => void = () => {};
  @Event onAction: () => void = () => {};

  build() {
    Column() {
      Row({ space: OrcaSpacing.SM }) {
        if (this.cancelLabel) {
          Button(this.cancelLabel, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(OrcaTouch.ICON_BUTTON)
            .constraintSize({ minWidth: OrcaTouch.ICON_BUTTON })
            .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
            .backgroundColor(Color.Transparent)
            .fontSize($r('app.float.orca_navaction_size'))
            .fontWeight(FontWeight.Regular)
            .fontColor($r('app.color.orca_muted'))
            .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(1) },
              pressed: { .opacity(OrcaFeedback.PRESSED_OPACITY) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onCancel();
            })
        } else if (!this.actionLabel) {
          Blank().width(OrcaTouch.ICON_BUTTON)
        }

        Text(this.title)
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .textAlign(!this.cancelLabel && this.actionLabel ? TextAlign.Start : TextAlign.Center)
          .padding({ left: !this.cancelLabel && this.actionLabel ? OrcaSpacing.SM : 0 })
          .fontSize($r('app.float.orca_navtitle_size'))
          .lineHeight($r('app.float.orca_navtitle_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.actionLabel) {
          Button(this.actionLabel, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(OrcaTouch.ICON_BUTTON)
            .constraintSize({ minWidth: OrcaTouch.ICON_BUTTON })
            .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
            .backgroundColor(Color.Transparent)
            .fontSize($r('app.float.orca_navaction_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.actionDestructive ? $r('app.color.orca_destructive') : $r('app.color.orca_blue'))
            .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis })
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .enabled(this.actionEnabled)
            .opacity(this.actionEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
            .stateEffect(false)
            .stateStyles({
              normal: { .opacity(this.actionEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY) },
              pressed: { .opacity(OrcaFeedback.PRESSED_OPACITY) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => {
              if (!this.actionEnabled) {
                return;
              }
              systemKits.haptics.impact('light');
              this.onAction();
            })
        } else {
          Blank().width(OrcaTouch.ICON_BUTTON)
        }
      }
      .width('100%')
      .height(52)
      .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
      .alignItems(VerticalAlign.Center)

      Divider()
        .color($r('app.color.orca_separator'))
        .strokeWidth(0.5)
    }
    .width('100%')
  }
}

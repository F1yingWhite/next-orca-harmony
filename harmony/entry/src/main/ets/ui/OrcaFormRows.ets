import { getWindowMetrics, WindowMetricsState } from '../state/WindowMetricsState';
import { systemKits } from '../platform/system-kits-facade';
import { OrcaStatusGlowTone, orcaPointLight, orcaStatusGlow } from './OrcaImmersiveLight';
import { OrcaPillTone, OrcaToneColors, resolveOrcaPillColors } from './OrcaPrimitives';
import { OrcaFeedback, OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch, OrcaTypography } from './OrcaTheme';

export type OrcaBannerTone = 'info' | 'warning' | 'error' | 'success';

@ComponentV2
struct FormRowLeadingBadge {
  @Param symbol: Resource = $r('sys.symbol.gearshape');
  @Param iconColor: Resource = $r('app.color.orca_blue');

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.symbol)
        .fontSize(OrcaIconSize.LG)
        .fontColor([this.iconColor])
    }
    .width(32)
    .height(32)
    .borderRadius(OrcaRadius.TILE)
    .backgroundColor($r('app.color.orca_accent'))
  }
}

@ComponentV2
struct FormRowTextColumn {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param titleBold: boolean = false;
  @Param monospaceTitle: boolean = false;
  @Param subtitleMaxLines: number = 4;

  build() {
    Column({ space: OrcaSpacing.XXS }) {
      Text(this.title)
        .fontSize($r('app.float.orca_rowtitle_size'))
        .lineHeight($r('app.float.orca_rowtitle_line'))
        .fontWeight(this.titleBold ? FontWeight.Medium : FontWeight.Normal)
        .fontFamily(this.monospaceTitle ? OrcaTypography.MONO_FAMILY : undefined)
        .fontColor($r('app.color.orca_foreground'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.subtitle) {
        Text(this.subtitle)
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight($r('app.float.orca_meta_line'))
          .fontColor($r('app.color.orca_muted'))
          .maxLines(this.subtitleMaxLines > 0 ? this.subtitleMaxLines : undefined)
          .textOverflow(this.subtitleMaxLines > 0 ? { overflow: TextOverflow.Ellipsis } : undefined)
      }
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct OrcaToggleRow {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param isOn: boolean = false;
  @Param grouped: boolean = true;
  @Param showDivider: boolean = false;
  @Param leadingSymbol: Resource | null = null;
  @Param leadingSymbolColor: Resource = $r('app.color.orca_blue');
  @Param monospaceTitle: boolean = false;
  @Param subtitleMaxLines: number = 4;
  @Param isEnabled: boolean = true;
  @Param a11yLabel: string = '';
  @Event onChange: (value: boolean) => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Computed
  private get compact(): boolean {
    return this.grouped && this.metrics.windowBreakpoint === 'sm';
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.MD }) {
        if (this.leadingSymbol !== null) {
          FormRowLeadingBadge({
            symbol: this.leadingSymbol,
            iconColor: this.leadingSymbolColor
          })
        }

        FormRowTextColumn({
          title: this.title,
          subtitle: this.subtitle,
          titleBold: true,
          monospaceTitle: this.monospaceTitle,
          subtitleMaxLines: this.subtitleMaxLines
        })

        Toggle({ type: ToggleType.Switch, isOn: this.isOn })
          .selectedColor($r('app.color.orca_blue'))
          .enabled(this.isEnabled)
          .onChange((value: boolean) => {
            if (!this.isEnabled || value === this.isOn) {
              return;
            }
            systemKits.haptics.impact('selection');
            this.onChange(value);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: this.compact ? OrcaTouch.MIN_TARGET : 56 })
      .padding({
        left: OrcaSpacing.LG, right: OrcaSpacing.LG,
        top: this.compact ? OrcaSpacing.XSM : 10, bottom: this.compact ? OrcaSpacing.XSM : 10
      })
      .backgroundColor(this.grouped ? Color.Transparent : $r('app.color.orca_card'))
      .borderRadius(this.grouped ? 0 : OrcaRadius.SURFACE)
      .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
      .attributeModifier(orcaPointLight('row'))
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .accessibilityText(this.a11yLabel || this.title)

      if (this.showDivider) {
        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: this.leadingSymbol !== null ? 60 : OrcaSpacing.LG, right: OrcaSpacing.LG })
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct OrcaSelectRow {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param selected: boolean = false;
  @Param grouped: boolean = true;
  @Param showDivider: boolean = false;
  @Param leadingSymbol: Resource | null = null;
  @Param leadingSymbolColor: Resource = $r('app.color.orca_blue');
  @Param isEnabled: boolean = true;
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  @Computed
  private get compact(): boolean {
    return this.grouped && this.metrics.windowBreakpoint === 'sm';
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.MD }) {
        if (this.leadingSymbol !== null) {
          FormRowLeadingBadge({
            symbol: this.leadingSymbol,
            iconColor: this.leadingSymbolColor
          })
        }

        FormRowTextColumn({
          title: this.title,
          subtitle: this.subtitle,
          titleBold: this.selected,
          monospaceTitle: false
        })

        if (this.selected) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(OrcaIconSize.LG)
            .fontColor([$r('app.color.orca_blue')])
        }
      }
      .width('100%')
      .constraintSize({ minHeight: this.compact ? OrcaTouch.MIN_TARGET : 52 })
      .padding({
        left: OrcaSpacing.LG, right: OrcaSpacing.LG,
        top: this.compact ? OrcaSpacing.XSM : 10, bottom: this.compact ? OrcaSpacing.XSM : 10
      })
      .backgroundColor(this.grouped ? Color.Transparent : $r('app.color.orca_card'))
      .borderRadius(this.grouped ? 0 : OrcaRadius.SURFACE)
      .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
      .enabled(this.isEnabled)
      .stateStyles({
        normal: {
          .backgroundColor(this.grouped ? Color.Transparent : $r('app.color.orca_card'))
        },
        pressed: {
          .backgroundColor($r('app.color.orca_pressed'))
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
      .attributeModifier(orcaPointLight('row'))
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityGroup(true)
      .accessibilityText(this.a11yLabel || this.title)
      .onClick(() => {
        if (!this.isEnabled) {
          return;
        }
        systemKits.haptics.impact('selection');
        this.onTap();
      })

      if (this.showDivider) {
        Divider()
          .color($r('app.color.orca_separator'))
          .strokeWidth(0.5)
          .margin({ left: this.leadingSymbol !== null ? 60 : OrcaSpacing.LG, right: OrcaSpacing.LG })
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct OrcaInlineBanner {
  @Param message: string = '';
  @Param title: string = '';
  @Param tone: OrcaBannerTone = 'info';
  @Param actionLabel: string = '';
  @Param symbol: Resource | null = null;
  @Param cardRadius: number = OrcaRadius.SURFACE;
  @Event onAction: () => void = () => {};

  private mappedPillTone(): OrcaPillTone {
    if (this.tone === 'error') {
      return 'destructive';
    }
    if (this.tone === 'warning') {
      return 'question';
    }
    if (this.tone === 'success') {
      return 'done';
    }
    return 'accent';
  }

  private toneColors(): OrcaToneColors {
    return resolveOrcaPillColors(this.mappedPillTone(), false);
  }

  private resolvedSymbol(): Resource {
    if (this.symbol !== null) {
      return this.symbol;
    }
    if (this.tone === 'error' || this.tone === 'warning') {
      return $r('sys.symbol.exclamationmark_triangle_fill');
    }
    if (this.tone === 'success') {
      return $r('sys.symbol.checkmark_circle_fill');
    }
    return $r('sys.symbol.info_circle_fill');
  }

  private resolvedIconColor(): Resource {
    if (this.tone === 'warning') {
      return $r('app.color.orca_question');
    }
    return this.toneColors().fg;
  }

  private resolvedBorderColor(): Resource {
    if (this.tone === 'error') {
      return $r('app.color.orca_destructive');
    }
    if (this.tone === 'warning') {
      return $r('app.color.orca_question');
    }
    return $r('app.color.orca_border');
  }

  private resolvedTextColor(): Resource {
    return this.tone === 'error' ? $r('app.color.orca_destructive') : $r('app.color.orca_foreground');
  }

  private resolvedGlowTone(): OrcaStatusGlowTone {
    if (this.tone === 'error') {
      return 'destructive';
    }
    if (this.tone === 'warning') {
      return 'needs_you';
    }
    return 'none';
  }

  build() {
    if (this.message || this.title) {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph(this.resolvedSymbol())
          .fontSize(OrcaIconSize.LG)
          .fontColor([this.resolvedIconColor()])

        Column({ space: OrcaSpacing.XXS }) {
          if (this.title) {
            Text(this.title)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .lineHeight($r('app.float.orca_rowsubtitle_line'))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.resolvedTextColor())
          }
          if (this.message) {
            Text(this.message)
              .fontSize($r('app.float.orca_footnote_size'))
              .lineHeight($r('app.float.orca_footnote_line'))
              .fontColor(this.resolvedTextColor())
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (this.actionLabel) {
          Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
            Text(this.actionLabel)
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_button_secondary_fg'))
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
            .height(32)
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
            .responseRegion({ x: -4, y: -6, width: '100%', height: OrcaTouch.ICON_BUTTON })
            .stateEffect(false)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .hoverEffect(HoverEffect.Highlight)
            .accessibilityText(this.actionLabel)
            .onClick(() => {
              systemKits.haptics.impact('light');
              this.onAction();
            })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
      .backgroundColor($r('app.color.orca_card'))
      .borderRadius(this.cardRadius)
      .border({ width: 0.5, color: this.resolvedBorderColor() })
      .attributeModifier(this.resolvedGlowTone() !== 'none' ? orcaStatusGlow(this.resolvedGlowTone()) : undefined)
      .alignItems(this.title && this.message ? VerticalAlign.Top : VerticalAlign.Center)
    }
  }
}

@ComponentV2
export struct OrcaLoadingBanner {
  @Param message: string = '';
  @Param compact: boolean = false;
  @Param inline: boolean = false;
  @Param cardRadius: number = OrcaRadius.SURFACE;

  build() {
    Row({ space: OrcaSpacing.SM }) {
      LoadingProgress()
        .width(this.compact ? OrcaIconSize.MD : OrcaIconSize.LG)
        .height(this.compact ? OrcaIconSize.MD : OrcaIconSize.LG)
        .color($r('app.color.orca_blue'))

      if (this.message) {
        if (this.inline) {
          Text(this.message)
            .fontSize(this.compact ? $r('app.float.orca_meta_size') : $r('app.float.orca_footnote_size'))
            .lineHeight(this.compact ? $r('app.float.orca_meta_line') : $r('app.float.orca_footnote_line'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Text(this.message)
            .fontSize(this.compact ? $r('app.float.orca_meta_size') : $r('app.float.orca_footnote_size'))
            .lineHeight(this.compact ? $r('app.float.orca_meta_line') : $r('app.float.orca_footnote_line'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
      }
    }
    .width(this.inline ? undefined : '100%')
    .padding(this.inline
      ? { top: OrcaSpacing.XS, bottom: OrcaSpacing.XS }
      : {
          left: OrcaSpacing.MD,
          right: OrcaSpacing.MD,
          top: this.compact ? OrcaSpacing.SM : OrcaSpacing.MD,
          bottom: this.compact ? OrcaSpacing.SM : OrcaSpacing.MD
        })
    .backgroundColor(this.inline ? Color.Transparent : $r('app.color.orca_card'))
    .borderRadius(this.inline ? 0 : this.cardRadius)
    .border(this.inline ? { width: 0 } : { width: 0.5, color: $r('app.color.orca_border') })
    .alignItems(VerticalAlign.Center)
    .accessibilityGroup(true)
    .accessibilityText(this.message)
  }
}

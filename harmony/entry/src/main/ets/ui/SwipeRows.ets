import { systemKits } from '../platform/system-kits-facade';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTypography } from './OrcaTheme';

@ComponentV2
export struct SettingsRowItem {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param trailingValue: string = '';
  @Param trailingDotColor: Resource | null = null;
  @Param showChevron: boolean = true;
  @Param destructive: boolean = false;
  @Param grouped: boolean = false;
  @Param cornerRadius: number = 16;
  @Param leadingSymbol: Resource | null = null;
  @Param leadingSymbolColor: Resource = $r('app.color.orca_blue');
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  build() {
    Row({ space: 12 }) {
      if (this.leadingSymbol !== null) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.leadingSymbol)
            .fontSize(OrcaIconSize.MD)
            .fontColor([this.destructive ? $r('app.color.orca_destructive') : this.leadingSymbolColor])
        }
        .width(28)
        .height(28)
        .borderRadius(7)
        .backgroundColor($r('app.color.orca_accent'))
      }
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize($r('app.float.orca_rowtitle_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_foreground'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle) {
          Text(this.subtitle)
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.trailingValue) {
        if (this.trailingDotColor !== null) {
          Row({ space: OrcaSpacing.XSM }) {
            Row()
              .width(7)
              .height(7)
              .borderRadius(99)
              .backgroundColor(this.trailingDotColor)
            Text(this.trailingValue)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(TextAlign.End)
              .flexShrink(1)
              .constraintSize({ minWidth: 0 })
          }
          .alignItems(VerticalAlign.Center)
          .constraintSize({ maxWidth: '42%' })
        } else {
          Text(this.trailingValue)
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.End)
            .constraintSize({ maxWidth: '40%' })
        }
      }
      if (this.showChevron) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_muted')])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .backgroundColor(this.grouped ? Color.Transparent : $r('app.color.orca_card'))
    .borderRadius(this.grouped ? 0 : this.cornerRadius)
    .clip(!this.grouped)
    .stateStyles({
      normal: {
        .backgroundColor(this.grouped ? Color.Transparent : $r('app.color.orca_card'))
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.99 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityGroup(true)
    .accessibilityText(this.a11yLabel || this.title)
    .onClick(() => {
      systemKits.haptics.impact('selection');
      this.onTap();
    })
  }
}

@ComponentV2
export struct SwipeActionPill {
  @Param label: string = '';
  @Param destructive: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Button(this.label, { type: ButtonType.Capsule })
      .height(40)
      .padding({ left: 16, right: 16 })
      .margin({ left: 4, right: 4 })
      .fontSize(OrcaTypography.BUTTON_COMPACT)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.orca_button_primary_fg'))
      .backgroundColor(this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_button_primary_bg'))
      .stateEffect(false)
      .stateStyles({
        normal: {
          .opacity(1)
        },
        pressed: {
          .opacity(0.88)
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
      .hoverEffect(HoverEffect.Scale)
      .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
      .onClick(() => {
        systemKits.haptics.impact('light');
        this.onTap();
      })
  }
}

@ComponentV2
export struct OrcaSwipeActionButton {
  @Param symbol: Resource = $r('sys.symbol.trash');
  @Param label: string = '';
  @Param destructive: boolean = false;
  @Param bgColor: Resource | null = null;
  @Param fgColor: Resource | null = null;
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  private resolveBg(): Resource {
    if (this.bgColor !== null) {
      return this.bgColor;
    }
    return this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_button_primary_bg');
  }

  private resolveFg(): Resource {
    if (this.fgColor !== null) {
      return this.fgColor;
    }
    return this.destructive ? $r('app.color.orca_on_destructive') : $r('app.color.orca_button_primary_fg');
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: OrcaSpacing.XXS }) {
        SymbolGlyph(this.symbol)
          .fontSize(OrcaIconSize.LG)
          .fontWeight(FontWeight.Medium)
          .fontColor([this.resolveFg()])
        if (this.label) {
          Text(this.label)
            .fontSize($r('app.float.orca_badge_size'))
            .lineHeight($r('app.float.orca_badge_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.resolveFg())
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    }
    .constraintSize({ minWidth: 64, minHeight: 48 })
    .height('100%')
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
    .margin({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
    .borderRadius(OrcaRadius.SURFACE)
    .backgroundColor(this.resolveBg())
    .stateEffect(false)
    .stateStyles({
      normal: { .opacity(1) },
      pressed: { .opacity(0.86) }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
    .hoverEffect(HoverEffect.Scale)
    .accessibilityText(this.a11yLabel || this.label)
    .onClick(() => {
      systemKits.haptics.impact('light');
      this.onTap();
    })
  }
}

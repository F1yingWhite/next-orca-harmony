import { systemKits } from '../platform/system-kits-facade';
import { orcaImmersiveSurface, orcaPointLight } from './OrcaImmersiveLight';
import { OrcaFeedback, OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch, OrcaTypography } from './OrcaTheme';

export type OrcaPillTone = 'question' | 'working' | 'done' | 'destructive' | 'muted' | 'accent' | 'purple';

export interface OrcaToneColors {
  fg: Resource;
  bg: Resource;
}

export function resolveOrcaPillColors(tone: OrcaPillTone, solid: boolean = false): OrcaToneColors {
  if (tone === 'question') {
    return {
      fg: solid ? $r('app.color.orca_on_question') : $r('app.color.orca_question_text'),
      bg: solid ? $r('app.color.orca_question') : $r('app.color.orca_question_tint')
    };
  }
  if (tone === 'working') {
    return {
      fg: $r('app.color.orca_working'),
      bg: $r('app.color.orca_accent')
    };
  }
  if (tone === 'done') {
    return {
      fg: solid ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_done'),
      bg: solid ? $r('app.color.orca_merge_green') : $r('app.color.orca_diff_added_bg')
    };
  }
  if (tone === 'destructive') {
    return {
      fg: solid ? $r('app.color.orca_on_destructive') : $r('app.color.orca_destructive'),
      bg: solid ? $r('app.color.orca_destructive') : $r('app.color.orca_diff_deleted_bg')
    };
  }
  if (tone === 'accent') {
    return {
      fg: solid ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_skill_token'),
      bg: solid ? $r('app.color.orca_blue') : $r('app.color.orca_skill_token_bg')
    };
  }
  if (tone === 'purple') {
    return {
      fg: $r('app.color.orca_status_purple'),
      bg: $r('app.color.orca_accent')
    };
  }
  return {
    fg: $r('app.color.orca_muted'),
    bg: $r('app.color.orca_accent')
  };
}

@ComponentV2
export struct OrcaGroupedCard {
  @Param cardRadius: number = OrcaRadius.CARD;
  @Param cardColor: ResourceColor = $r('app.color.orca_card');
  @Param showBorder: boolean = true;
  @Param cardPadding: number = 0;
  @Param luminous: boolean = true;
  @BuilderParam content: () => void = this.defaultContent;

  @Builder
  private defaultContent() {
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .padding(this.cardPadding)
    .backgroundColor(this.cardColor)
    .borderRadius(this.cardRadius)
    .border(this.showBorder ? { width: 0.5, color: $r('app.color.orca_border') } : { width: 0 })
    .attributeModifier(this.luminous ? orcaPointLight('card') : undefined)
    .clip(true)
  }
}

@ComponentV2
export struct OrcaPrimaryButton {
  @Param label: string = '';
  @Param leadingSymbol: Resource | null = null;
  @Param fullWidth: boolean = true;
  @Param isEnabled: boolean = true;
  @Param loading: boolean = false;
  @Param destructive: boolean = false;
  @Param buttonHeight: number = OrcaTouch.MIN_TARGET;
  @Param horizontalPadding: number = OrcaSpacing.LGX;
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  build() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: OrcaSpacing.SM }) {
        if (this.loading) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(this.destructive ? $r('app.color.orca_on_destructive') : $r('app.color.orca_button_primary_fg'))
        } else if (this.leadingSymbol !== null) {
          SymbolGlyph(this.leadingSymbol)
            .fontSize(OrcaIconSize.LG)
            .fontColor([
              this.destructive ? $r('app.color.orca_on_destructive') : $r('app.color.orca_button_primary_fg')
            ])
        }
        Text(this.label)
          .fontSize($r('app.float.orca_button_size'))
          .lineHeight($r('app.float.orca_button_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.destructive ? $r('app.color.orca_on_destructive') : $r('app.color.orca_button_primary_fg'))
          .flexShrink(1)
          .constraintSize({ minWidth: 0 })
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .width(this.fullWidth ? '100%' : undefined)
    .height(this.buttonHeight)
    .padding({ left: this.horizontalPadding, right: this.horizontalPadding })
    .backgroundColor(this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_button_primary_bg'))
    .enabled(this.isEnabled && !this.loading)
    .opacity(this.isEnabled && !this.loading ? 1 : OrcaFeedback.DISABLED_OPACITY)
    .stateEffect(false)
    .stateStyles({
      normal: {
        .opacity(this.isEnabled && !this.loading ? 1 : OrcaFeedback.DISABLED_OPACITY)
      },
      pressed: {
        .opacity(0.86)
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(this.a11yLabel || this.label)
    .onClick(() => {
      if (!this.isEnabled || this.loading) {
        return;
      }
      systemKits.haptics.impact('light');
      this.onTap();
    })
  }
}

@ComponentV2
export struct OrcaSecondaryButton {
  @Param label: string = '';
  @Param leadingSymbol: Resource | null = null;
  @Param fullWidth: boolean = true;
  @Param isEnabled: boolean = true;
  @Param destructive: boolean = false;
  @Param buttonHeight: number = OrcaTouch.MIN_TARGET;
  @Param horizontalPadding: number = OrcaSpacing.LGX;
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  build() {
    Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
      Row({ space: OrcaSpacing.SM }) {
        if (this.leadingSymbol !== null) {
          SymbolGlyph(this.leadingSymbol)
            .fontSize(OrcaIconSize.LG)
            .fontColor([
              this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_button_secondary_fg')
            ])
        }
        Text(this.label)
          .fontSize($r('app.float.orca_button_size'))
          .lineHeight($r('app.float.orca_button_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_button_secondary_fg'))
          .flexShrink(1)
          .constraintSize({ minWidth: 0 })
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .width(this.fullWidth ? '100%' : undefined)
    .height(this.buttonHeight)
    .padding({ left: this.horizontalPadding, right: this.horizontalPadding })
    .backgroundColor($r('app.color.orca_button_secondary_bg'))
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .attributeModifier(orcaPointLight('pill'))
    .enabled(this.isEnabled)
    .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
    .stateEffect(false)
    .stateStyles({
      normal: {
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
      },
      pressed: {
        .backgroundColor($r('app.color.orca_pressed'))
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(this.a11yLabel || this.label)
    .onClick(() => {
      if (!this.isEnabled) {
        return;
      }
      systemKits.haptics.impact('light');
      this.onTap();
    })
  }
}

@ComponentV2
export struct OrcaIconButton {
  @Param symbol: Resource = $r('sys.symbol.chevron_backward');
  @Param iconSize: number = 20;
  @Param buttonSize: number = OrcaTouch.ICON_BUTTON;
  @Param active: boolean = false;
  @Param glass: boolean = false;
  @Param iconColor: Resource | null = null;
  @Param isEnabled: boolean = true;
  @Param a11yLabel: string = '';
  @Param bounceTrigger: number = 0;
  @Event onTap: () => void = () => {};

  private resolvedIconColor(): Resource {
    if (this.iconColor !== null) {
      return this.iconColor;
    }
    return this.active ? $r('app.color.orca_blue') : $r('app.color.orca_foreground');
  }

  private resolvedBackground(): ResourceColor {
    if (this.active) {
      return $r('app.color.orca_selected');
    }
    return Color.Transparent;
  }

  build() {
    if (this.glass) {
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.symbol)
            .fontSize(this.iconSize)
            .fontWeight(FontWeight.Medium)
            .fontColor([this.resolvedIconColor()])
            .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP), this.bounceTrigger)
        }
        .width(this.buttonSize)
        .height(this.buttonSize)
      }
      .width(this.buttonSize)
      .height(this.buttonSize)
      .padding(0)
      .attributeModifier(orcaImmersiveSurface('control', true, undefined, this.active ? 'working' : 'none'))
      .enabled(this.isEnabled)
      .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
      .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
      .stateEffect(false)
      .stateStyles({
        normal: {
          .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
        },
        pressed: {
          .opacity(0.8)
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
      .hoverEffect(HoverEffect.Scale)
      .accessibilityText(this.a11yLabel)
      .onClick(() => {
        if (!this.isEnabled) {
          return;
        }
        systemKits.haptics.impact('light');
        this.onTap();
      })
    } else {
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(this.symbol)
            .fontSize(this.iconSize)
            .fontWeight(FontWeight.Medium)
            .fontColor([this.resolvedIconColor()])
            .symbolEffect(new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP), this.bounceTrigger)
        }
        .width(this.buttonSize)
        .height(this.buttonSize)
      }
      .width(this.buttonSize)
      .height(this.buttonSize)
      .padding(0)
      .backgroundColor(this.resolvedBackground())
      .enabled(this.isEnabled)
      .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
      .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
      .stateEffect(false)
      .stateStyles({
        normal: {
          .backgroundColor(this.resolvedBackground())
        },
        pressed: {
          .backgroundColor($r('app.color.orca_pressed'))
        }
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
      .hoverEffect(HoverEffect.Scale)
      .accessibilityText(this.a11yLabel)
      .onClick(() => {
        if (!this.isEnabled) {
          return;
        }
        systemKits.haptics.impact('light');
        this.onTap();
      })
    }
  }
}

@ComponentV2
export struct OrcaStatusPill {
  @Param label: string = '';
  @Param tone: OrcaPillTone = 'muted';
  @Param solid: boolean = false;
  @Param leadingSymbol: Resource | null = null;

  private toneColors(): OrcaToneColors {
    return resolveOrcaPillColors(this.tone, this.solid);
  }

  build() {
    Row({ space: OrcaSpacing.XS }) {
      if (this.leadingSymbol !== null) {
        SymbolGlyph(this.leadingSymbol)
          .fontSize(OrcaIconSize.XS)
          .fontColor([this.toneColors().fg])
      }
      Text(this.label)
        .fontSize($r('app.float.orca_badge_size'))
        .lineHeight($r('app.float.orca_badge_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.toneColors().fg)
        .flexShrink(1)
        .constraintSize({ minWidth: 0 })
        .maxLines(1)
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: 3, bottom: 3 })
    .backgroundColor(this.toneColors().bg)
    .borderRadius(OrcaRadius.PILL)
    .alignItems(VerticalAlign.Center)
  }
}

@ComponentV2
export struct OrcaTextField {
  @Param value: string = '';
  @Param placeholder: string = '';
  @Param label: string = '';
  @Param errorText: string = '';
  @Param inputType: InputType = InputType.Normal;
  @Param enterKeyType: EnterKeyType = EnterKeyType.Done;
  @Param maxLength: number = 0;
  @Param fieldHeight: number = 46;
  @Param fieldRadius: number = OrcaRadius.CONTROL;
  @Param fieldBg: ResourceColor = $r('app.color.orca_composer_control');
  @Param showClearButton: boolean = false;
  @Param isEnabled: boolean = true;
  @Param monospace: boolean = false;
  @Event onChange: (value: string) => void = () => {};
  @Event onSubmit: (enterKey: EnterKeyType) => void = () => {};

  build() {
    Column({ space: OrcaSpacing.XSM }) {
      if (this.label) {
        Text(this.label)
          .fontSize($r('app.float.orca_sectionheader_size'))
          .lineHeight($r('app.float.orca_sectionheader_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .width('100%')
      }

      Row({ space: OrcaSpacing.XS }) {
        TextInput({ text: this.value, placeholder: this.placeholder })
          .layoutWeight(1)
          .height('100%')
          .type(this.inputType)
          .enterKeyType(this.enterKeyType)
          .maxLength(this.maxLength > 0 ? this.maxLength : 32768)
          .fontSize($r('app.float.orca_field_size'))
          .fontFamily(this.monospace ? OrcaTypography.MONO_FAMILY : undefined)
          .fontColor($r('app.color.orca_foreground'))
          .placeholderColor($r('app.color.orca_muted'))
          .backgroundColor(Color.Transparent)
          .padding({ left: 0, right: 0 })
          .enabled(this.isEnabled)
          .onChange((next: string) => {
            this.onChange(next);
          })
          .onSubmit((enterKey: EnterKeyType) => {
            this.onSubmit(enterKey);
          })

        if (this.showClearButton && this.value.length > 0 && this.isEnabled) {
          Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
            SymbolGlyph($r('sys.symbol.xmark_circle_fill'))
              .fontSize(OrcaIconSize.MD)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width(24)
          .height(24)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .responseRegion({ x: -10, y: -10, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.onChange('');
          })
        }
      }
      .width('100%')
      .height(this.fieldHeight)
      .constraintSize({ minHeight: OrcaTouch.ICON_BUTTON })
      .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
      .backgroundColor(this.fieldBg)
      .borderRadius(this.fieldRadius)
      .border({
        width: this.errorText ? 1 : 0.75,
        color: this.errorText ? $r('app.color.orca_destructive') : $r('app.color.orca_input_border')
      })
      .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
      .alignItems(VerticalAlign.Center)

      if (this.errorText) {
        Text(this.errorText)
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight($r('app.float.orca_meta_line'))
          .fontColor($r('app.color.orca_destructive'))
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct OrcaTextArea {
  @Param value: string = '';
  @Param placeholder: string = '';
  @Param label: string = '';
  @Param errorText: string = '';
  @Param enterKeyType: EnterKeyType = EnterKeyType.NEW_LINE;
  @Param maxLength: number = 0;
  @Param areaHeight: number = 104;
  @Param fieldRadius: number = OrcaRadius.CONTROL;
  @Param fieldBg: ResourceColor = $r('app.color.orca_composer_control');
  @Param isEnabled: boolean = true;
  @Param monospace: boolean = false;
  @Event onChange: (value: string) => void = () => {};
  @Event onSubmit: (enterKey: EnterKeyType) => void = () => {};

  build() {
    Column({ space: OrcaSpacing.XSM }) {
      if (this.label) {
        Text(this.label)
          .fontSize($r('app.float.orca_sectionheader_size'))
          .lineHeight($r('app.float.orca_sectionheader_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .width('100%')
      }

      TextArea({ text: this.value, placeholder: this.placeholder })
        .width('100%')
        .height(this.areaHeight)
        .enterKeyType(this.enterKeyType)
        .maxLength(this.maxLength > 0 ? this.maxLength : 32768)
        .fontSize($r('app.float.orca_field_size'))
        .fontFamily(this.monospace ? OrcaTypography.MONO_FAMILY : undefined)
        .fontColor($r('app.color.orca_foreground'))
        .placeholderColor($r('app.color.orca_muted'))
        .backgroundColor(this.fieldBg)
        .borderRadius(this.fieldRadius)
        .border({
          width: this.errorText ? 1 : 0.75,
          color: this.errorText ? $r('app.color.orca_destructive') : $r('app.color.orca_input_border')
        })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .enabled(this.isEnabled)
        .opacity(this.isEnabled ? 1 : OrcaFeedback.DISABLED_OPACITY)
        .onChange((next: string) => {
          this.onChange(next);
        })
        .onSubmit((enterKey: EnterKeyType) => {
          this.onSubmit(enterKey);
        })

      if (this.errorText) {
        Text(this.errorText)
          .fontSize($r('app.float.orca_meta_size'))
          .lineHeight($r('app.float.orca_meta_line'))
          .fontColor($r('app.color.orca_destructive'))
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
export struct OrcaFilterChip {
  @Param label: string = '';
  @Param selected: boolean = false;
  @Param leadingSymbol: Resource | null = null;
  @Param badgeText: string = '';
  @Param fullWidth: boolean = false;
  @Param chipHeight: number = OrcaTouch.COMPACT_CHIP;
  @Param a11yLabel: string = '';
  @Event onTap: () => void = () => {};

  private fgColor(): Resource {
    return this.selected ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_button_secondary_fg');
  }

  private bgColor(): Resource {
    return this.selected ? $r('app.color.orca_button_primary_bg') : $r('app.color.orca_button_secondary_bg');
  }

  build() {
    Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
      Row({ space: OrcaSpacing.XSM }) {
        if (this.leadingSymbol !== null) {
          SymbolGlyph(this.leadingSymbol)
            .fontSize(OrcaIconSize.SM)
            .fontColor([this.fgColor()])
        }
        Text(this.label)
          .fontSize($r('app.float.orca_buttoncompact_size'))
          .lineHeight($r('app.float.orca_buttoncompact_line'))
          .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.fgColor())
          .flexShrink(1)
          .constraintSize({ minWidth: 0 })
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.badgeText) {
          Text(this.badgeText)
            .fontSize($r('app.float.orca_badge_size'))
            .lineHeight($r('app.float.orca_badge_line'))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.fgColor())
            .opacity(0.85)
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        }
      }
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    }
    .width(this.fullWidth ? '100%' : undefined)
    .height(this.chipHeight)
    .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
    .backgroundColor(this.bgColor())
    .border(this.selected ? { width: 0 } : { width: 0.5, color: $r('app.color.orca_border') })
    .attributeModifier(orcaPointLight('pill'))
    .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.MIN_TARGET })
    .stateEffect(false)
    .stateStyles({
      normal: {
        .backgroundColor(this.bgColor())
        .opacity(1)
      },
      pressed: {
        .opacity(0.85)
      }
    })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
    .hoverEffect(HoverEffect.Highlight)
    .accessibilityText(this.a11yLabel || this.label)
    .onClick(() => {
      systemKits.haptics.impact('selection');
      this.onTap();
    })
  }
}

@ComponentV2
export struct OrcaBadgeIconButton {
  @Param symbol: Resource = $r('sys.symbol.slider_horizontal_2');
  @Param badgeCount: number = 0;
  @Param badgeText: string = '';
  @Param badgeTone: OrcaPillTone = 'accent';
  @Param iconSize: number = OrcaIconSize.LG;
  @Param buttonSize: number = OrcaTouch.ICON_BUTTON;
  @Param active: boolean = false;
  @Param glass: boolean = false;
  @Param iconColor: Resource | null = null;
  @Param isEnabled: boolean = true;
  @Param a11yLabel: string = '';
  @Param bounceTrigger: number = 0;
  @Event onTap: () => void = () => {};

  private resolvedBadgeText(): string {
    if (this.badgeText) {
      return this.badgeText;
    }
    if (this.badgeCount > 0) {
      return this.badgeCount > 99 ? '99+' : String(this.badgeCount);
    }
    return '';
  }

  private badgeColors(): OrcaToneColors {
    return resolveOrcaPillColors(this.badgeTone, true);
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      OrcaIconButton({
        symbol: this.symbol,
        iconSize: this.iconSize,
        buttonSize: this.buttonSize,
        active: this.active,
        glass: this.glass,
        iconColor: this.iconColor,
        isEnabled: this.isEnabled,
        a11yLabel: this.a11yLabel,
        bounceTrigger: this.bounceTrigger,
        onTap: () => {
          this.onTap();
        }
      })

      if (this.resolvedBadgeText().length > 0) {
        Text(this.resolvedBadgeText())
          .fontSize(OrcaTypography.BADGE)
          .lineHeight(OrcaTypography.BADGE_LINE)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.badgeColors().fg)
          .backgroundColor(this.badgeColors().bg)
          .borderRadius(OrcaRadius.PILL)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .margin({ top: 2, right: 2 })
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.buttonSize)
    .height(this.buttonSize)
  }
}

@ComponentV2
export struct OrcaSkeletonRow {
  @Param showAvatar: boolean = true;
  @Param compact: boolean = false;
  @Local private pulseOpacity: number = 0.45;

  build() {
    Row({ space: OrcaSpacing.MD }) {
      if (this.showAvatar) {
        Column()
          .width(this.compact ? 28 : 36)
          .height(this.compact ? 28 : 36)
          .borderRadius(OrcaRadius.TILE)
          .backgroundColor($r('app.color.orca_translucent_fill'))
      }
      Column({ space: OrcaSpacing.SM }) {
        Column()
          .width('62%')
          .height(14)
          .borderRadius(OrcaRadius.MARK)
          .backgroundColor($r('app.color.orca_translucent_fill'))
        Column()
          .width('86%')
          .height(11)
          .borderRadius(OrcaRadius.MARK)
          .backgroundColor($r('app.color.orca_translucent_fill'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({
      left: OrcaSpacing.LG,
      right: OrcaSpacing.LG,
      top: this.compact ? OrcaSpacing.MD : 14,
      bottom: this.compact ? OrcaSpacing.MD : 14
    })
    .alignItems(VerticalAlign.Center)
    .opacity(this.pulseOpacity)
    .onAppear(() => {
      try {
        this.getUIContext().animateTo(
          {
            duration: 900,
            curve: Curve.EaseInOut,
            iterations: -1,
            playMode: PlayMode.Alternate
          },
          () => {
            this.pulseOpacity = 0.85;
          }
        );
      } catch {
        this.pulseOpacity = 0.7;
      }
    })
  }
}

@ComponentV2
export struct OrcaSkeletonCard {
  @Param rowCount: number = 3;
  @Param showAvatar: boolean = true;

  private rowIndices(): number[] {
    const count = Math.max(1, Math.min(8, this.rowCount));
    const list: number[] = [];
    for (let i = 0; i < count; i++) {
      list.push(i);
    }
    return list;
  }

  build() {
    OrcaGroupedCard() {
      ForEach(this.rowIndices(), (idx: number) => {
        if (idx > 0) {
          Divider()
            .color($r('app.color.orca_separator'))
            .strokeWidth(0.5)
            .margin({ left: this.showAvatar ? 64 : OrcaSpacing.LG })
        }
        OrcaSkeletonRow({ showAvatar: this.showAvatar })
      }, (idx: number) => `orca-skeleton-row-${idx}`)
    }
  }
}

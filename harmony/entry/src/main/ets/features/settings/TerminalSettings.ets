import { common } from '@kit.AbilityKit';
import {
  DEFAULT_PREDICTIVE_ECHO_MODE,
  DEFAULT_PREDICTIVE_ECHO_STYLE,
  PredictiveEchoMode,
  PredictiveEchoStyle,
  TerminalPredictiveEchoSettings,
  terminalPredictiveEchoStore
} from '../../application/terminal-predictive-echo-store';
import { t, tDynamic } from '../../i18n/harmony-i18n';
import {
  KeyEntry,
  TERMINAL_MAX_FONT_PX,
  TERMINAL_MIN_FONT_PX,
  terminalKeys
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import {
  normalizeSplitLayout,
  normalizeTerminalFontFamily,
  TERMINAL_LINE_HEIGHT_OPTIONS,
  TerminalFontWeightPreference
} from '../../persistence/settings-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { orcaPointLight } from '../../ui/OrcaImmersiveLight';
import {
  OrcaSettingsDivider,
  OrcaSettingsPage,
  OrcaSettingsSection
} from '../../ui/OrcaSettingsShell';
import {
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography
} from '../../ui/OrcaTheme';

interface TerminalFontOption {
  id: string;
  label: string;
  previewFamily: string;
}

const FONT_OPTIONS: TerminalFontOption[] = [
  { id: 'system', label: 'System Mono', previewFamily: OrcaTypography.MONO_FAMILY },
  { id: 'jetbrains-mono', label: 'JetBrains Mono', previewFamily: 'JetBrains Mono' },
  { id: 'fira-code', label: 'Fira Code', previewFamily: 'Fira Code' },
  { id: 'geist-mono', label: 'Geist Mono', previewFamily: 'Geist Mono' },
  { id: 'menlo', label: 'Menlo', previewFamily: 'Menlo' },
  { id: 'courier-new', label: 'Courier New', previewFamily: 'Courier New' }
];
const SPLIT_LAYOUTS: string[] = ['auto', 'side-by-side', 'stacked'];
const FONT_WEIGHTS: TerminalFontWeightPreference[] = ['normal', 'medium'];
const PREDICTIVE_ECHO_MODES: PredictiveEchoMode[] = ['off', 'auto', 'always'];
const PREDICTIVE_ECHO_STYLES: PredictiveEchoStyle[] = ['underline', 'dim', 'none'];

@ComponentV2
export struct TerminalSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  @Local private predictiveEchoMode: PredictiveEchoMode = DEFAULT_PREDICTIVE_ECHO_MODE;
  @Local private predictiveEchoStyle: PredictiveEchoStyle = DEFAULT_PREDICTIVE_ECHO_STYLE;
  private unsubPredictiveEcho: (() => void) | null = null;

  private resolveHostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      return undefined;
    }
  }

  aboutToAppear(): void {
    const settings = terminalPredictiveEchoStore.ensureLoaded(this.resolveHostContext());
    this.predictiveEchoMode = settings.mode;
    this.predictiveEchoStyle = settings.style;
    this.unsubPredictiveEcho = terminalPredictiveEchoStore.subscribe(
      (next: TerminalPredictiveEchoSettings) => {
        this.predictiveEchoMode = next.mode;
        this.predictiveEchoStyle = next.style;
      }
    );
  }

  aboutToDisappear(): void {
    if (this.unsubPredictiveEcho) {
      this.unsubPredictiveEcho();
      this.unsubPredictiveEcho = null;
    }
  }

  private fontOptionLabel(option: TerminalFontOption): string {
    if (option.id === 'system') {
      return tDynamic('app.terminalSettings.systemMono', undefined, option.label);
    }
    return option.label;
  }

  private selectedFontIndex(): number {
    const currentId = normalizeTerminalFontFamily(this.store.terminalFontFamily);
    const idx = FONT_OPTIONS.findIndex((item: TerminalFontOption) => item.id === currentId);
    return idx >= 0 ? idx : 0;
  }

  private selectedFontOption(): TerminalFontOption {
    return FONT_OPTIONS[this.selectedFontIndex()] ?? FONT_OPTIONS[0];
  }

  private isZh(): boolean {
    return this.store.language.toLowerCase().startsWith('zh');
  }

  private lineHeightLabel(): string {
    return tDynamic('settings.harmony.terminal.lineHeight', undefined, this.isZh() ? '行高' : 'Line height');
  }

  private fontWeightLabel(): string {
    return tDynamic('settings.harmony.terminal.fontWeight', undefined, this.isZh() ? '字重' : 'Font weight');
  }

  private fontWeightOptionLabel(weight: TerminalFontWeightPreference): string {
    if (weight === 'medium') {
      return tDynamic('settings.harmony.terminal.fontWeightMedium', undefined, this.isZh() ? '中等' : 'Medium');
    }
    return tDynamic('settings.harmony.terminal.fontWeightNormal', undefined, this.isZh() ? '常规' : 'Regular');
  }

  private currentLineHeight(): number {
    return this.store.settingsState.terminalLineHeight;
  }

  private currentFontWeight(): TerminalFontWeightPreference {
    return this.store.settingsState.terminalFontWeight;
  }

  private resolvedPreviewFontWeight(): FontWeight {
    return this.currentFontWeight() === 'medium' ? FontWeight.Medium : FontWeight.Regular;
  }

  private resolvedPreviewLineHeightPx(): number {
    return Math.round(this.store.terminalFont * this.currentLineHeight());
  }

  private formatLineHeightValue(value: number): string {
    return `${value.toFixed(2).replace(/0$/, '')}×`;
  }

  private predictiveEchoDetail(): string {
    if (this.predictiveEchoMode === 'auto') {
      return tDynamic(
        'app.terminalSettings.predictiveEchoAutoDetail',
        undefined,
        'Predict typing automatically on high-latency links.'
      );
    }
    if (this.predictiveEchoMode === 'always') {
      return tDynamic(
        'app.terminalSettings.predictiveEchoAlwaysDetail',
        undefined,
        'Predict typing once the prompt confirms echo.'
      );
    }
    return tDynamic(
      'app.terminalSettings.predictiveEchoOffDetail',
      undefined,
      'Wait for the host to echo every keystroke.'
    );
  }

  private splitLayoutLabel(layout: string): string {
    if (layout === 'side-by-side') {
      return t('terminal.panels.layoutSideBySide');
    }
    if (layout === 'stacked') {
      return t('terminal.panels.layoutStacked');
    }
    return t('terminal.panels.layoutAuto');
  }

  private predictiveEchoModeLabel(mode: PredictiveEchoMode): string {
    if (mode === 'auto') {
      return tDynamic('app.terminalSettings.predictiveEchoAuto', undefined, 'Auto');
    }
    if (mode === 'always') {
      return tDynamic('app.terminalSettings.predictiveEchoAlways', undefined, 'Always');
    }
    return tDynamic('app.terminalSettings.predictiveEchoOff', undefined, 'Off');
  }

  private predictiveEchoStyleLabel(style: PredictiveEchoStyle): string {
    if (style === 'dim') {
      return tDynamic('app.terminalSettings.predictiveEchoStyleDim', undefined, 'Dim');
    }
    if (style === 'none') {
      return tDynamic('app.terminalSettings.predictiveEchoStyleNone', undefined, 'None');
    }
    return tDynamic('app.terminalSettings.predictiveEchoStyleUnderline', undefined, 'Underline');
  }

  build() {
    OrcaSettingsPage({
      title: t('settings.menuItems.terminal'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: t('settings.harmony.terminal.typography')
      }) {
        Column({ space: OrcaSpacing.XSM }) {
          Row() {
            Text(t('settings.harmony.terminal.fontSize', buildI18nParams('size', this.store.terminalFont)))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(tDynamic('app.terminalSettings.sizePoints', buildI18nParams('size', this.store.terminalFont), `${this.store.terminalFont} pt`))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')

          Slider({
            value: this.store.terminalFont,
            min: TERMINAL_MIN_FONT_PX,
            max: TERMINAL_MAX_FONT_PX,
            step: 1
          })
            .width('100%')
            .selectedColor($r('app.color.orca_blue'))
            .onChange((value: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click || mode === SliderChangeMode.Moving) {
                this.store.setTerminalFont(Math.round(value));
              }
            })

          Column({ space: 2 }) {
            Row({ space: 6 }) {
              Text('❯')
                .fontFamily(this.selectedFontOption().previewFamily)
                .fontSize(this.store.terminalFont)
                .lineHeight(this.resolvedPreviewLineHeightPx())
                .fontWeight(FontWeight.Bold)
                .fontColor('#60A5FA')
              Text('git status -sb')
                .fontFamily(this.selectedFontOption().previewFamily)
                .fontSize(this.store.terminalFont)
                .lineHeight(this.resolvedPreviewLineHeightPx())
                .fontWeight(this.resolvedPreviewFontWeight())
                .fontColor('#F3F4F6')
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')

            Text('## main...origin/main')
              .fontFamily(this.selectedFontOption().previewFamily)
              .fontSize(this.store.terminalFont)
              .lineHeight(this.resolvedPreviewLineHeightPx())
              .fontWeight(this.resolvedPreviewFontWeight())
              .fontColor('#34D399')
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })

            Text(' M entry/src/main/ets/pages/Index.ets')
              .fontFamily(this.selectedFontOption().previewFamily)
              .fontSize(this.store.terminalFont)
              .lineHeight(this.resolvedPreviewLineHeightPx())
              .fontWeight(this.resolvedPreviewFontWeight())
              .fontColor('#D1D5DB')
              .width('100%')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: 10 })
          .backgroundColor('#12151B')
          .borderRadius(OrcaRadius.CONTROL)
          .border({ width: 0.5, color: $r('app.color.orca_luminous_border') })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
        .hoverEffect(HoverEffect.Highlight)

        OrcaSettingsDivider()

        Row({ space: OrcaSpacing.SM }) {
          Text(t('settings.harmony.terminal.fontFamily'))
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .layoutWeight(1)
          Select(FONT_OPTIONS.map((opt: TerminalFontOption): SelectOption => ({ value: this.fontOptionLabel(opt) })))
            .constraintSize({ maxWidth: '55%' })
            .selected(this.selectedFontIndex())
            .value(this.fontOptionLabel(this.selectedFontOption()))
            .onSelect((idx: number) => {
              this.store.kits?.haptics.impact('selection');
              const chosen = FONT_OPTIONS[idx] ?? FONT_OPTIONS[0];
              this.store.setTerminalFontFamily(chosen.id);
            })
        }
        .width('100%')
        .constraintSize({ minHeight: 56 })
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
        .hoverEffect(HoverEffect.Highlight)

        OrcaSettingsDivider()

        Column({ space: 10 }) {
          Row() {
            Text(this.lineHeightLabel())
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(this.formatLineHeightValue(this.currentLineHeight()))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')

          Row({ space: 2 }) {
            Repeat(TERMINAL_LINE_HEIGHT_OPTIONS)
              .each((lhWrap: RepeatItem<number>) => {
                Text(this.formatLineHeightValue(lhWrap.item))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .fontColor(
                    this.currentLineHeight() === lhWrap.item
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_muted')
                  )
                  .backgroundColor(
                    this.currentLineHeight() === lhWrap.item
                      ? $r('app.color.orca_button_primary_bg')
                      : Color.Transparent
                  )
                  .borderRadius(OrcaRadius.PILL)
                  .hoverEffect(HoverEffect.Highlight)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.store.kits?.haptics.impact('selection');
                    this.store.settingsState.setTerminalLineHeight(lhWrap.item);
                  })
              })
              .key((lh: number) => String(lh))
          }
          .width('100%')
          .padding(3)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .attributeModifier(orcaPointLight('pill'))
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })

        OrcaSettingsDivider()

        Column({ space: 10 }) {
          Row() {
            Text(this.fontWeightLabel())
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 2 }) {
            Repeat(FONT_WEIGHTS)
              .each((fwWrap: RepeatItem<TerminalFontWeightPreference>) => {
                Text(this.fontWeightOptionLabel(fwWrap.item))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(fwWrap.item === 'medium' ? FontWeight.Medium : FontWeight.Regular)
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(
                    this.currentFontWeight() === fwWrap.item
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_muted')
                  )
                  .backgroundColor(
                    this.currentFontWeight() === fwWrap.item
                      ? $r('app.color.orca_button_primary_bg')
                      : Color.Transparent
                  )
                  .borderRadius(OrcaRadius.PILL)
                  .hoverEffect(HoverEffect.Highlight)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.store.kits?.haptics.impact('selection');
                    this.store.settingsState.setTerminalFontWeight(fwWrap.item);
                  })
              })
              .key((fw: TerminalFontWeightPreference) => fw)
          }
          .width('100%')
          .padding(3)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .attributeModifier(orcaPointLight('pill'))
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })

        OrcaSettingsDivider()

        Column({ space: 10 }) {
          Row() {
            Text(t('settings.harmony.terminal.splitLayout'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 2 }) {
            Repeat(SPLIT_LAYOUTS)
              .each((itemWrap: RepeatItem<string>) => {
                Text(this.splitLayoutLabel(itemWrap.item))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(
                    normalizeSplitLayout(this.store.splitLayout) === itemWrap.item
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_muted')
                  )
                  .backgroundColor(
                    normalizeSplitLayout(this.store.splitLayout) === itemWrap.item
                      ? $r('app.color.orca_button_primary_bg')
                      : Color.Transparent
                  )
                  .borderRadius(OrcaRadius.PILL)
                  .hoverEffect(HoverEffect.Highlight)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.store.kits?.haptics.impact('selection');
                    this.store.setSplitLayout(itemWrap.item);
                  })
              })
              .key((layout: string) => layout)
          }
          .width('100%')
          .padding(3)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .attributeModifier(orcaPointLight('pill'))
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })
      }

      OrcaSettingsSection({
        title: t('settings.harmony.terminal.behavior')
      }) {
        OrcaToggleRow({
          title: t('components.smartRailRow.title'),
          isOn: this.store.smartRail,
          grouped: true,
          showDivider: false,
          onChange: (enabled: boolean) => this.store.setSmartRail(enabled)
        })
        OrcaSettingsDivider()
        OrcaToggleRow({
          title: t('settings.harmony.terminal.keepScreenAwake'),
          isOn: this.store.keepScreenOn,
          grouped: true,
          showDivider: false,
          onChange: (enabled: boolean) => this.store.setKeepScreenOn(enabled)
        })
        OrcaSettingsDivider()
        OrcaToggleRow({
          title: t('settings.harmony.terminal.haptics'),
          isOn: this.store.hapticsEnabled,
          grouped: true,
          showDivider: false,
          onChange: (enabled: boolean) => this.store.setHapticsEnabled(enabled)
        })
      }

      OrcaSettingsSection({
        title: tDynamic('app.terminalSettings.predictiveEcho', undefined, 'Predictive local echo'),
        footer: tDynamic('app.terminalSettings.predictiveEchoFooter', undefined, 'Shows typing before the host replies.')
      }) {
        Column({ space: 10 }) {
          Row({ space: 2 }) {
            Repeat(PREDICTIVE_ECHO_MODES)
              .each((modeWrap: RepeatItem<PredictiveEchoMode>) => {
                Text(this.predictiveEchoModeLabel(modeWrap.item))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(
                    this.predictiveEchoMode === modeWrap.item
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_muted')
                  )
                  .backgroundColor(
                    this.predictiveEchoMode === modeWrap.item
                      ? $r('app.color.orca_button_primary_bg')
                      : Color.Transparent
                  )
                  .borderRadius(OrcaRadius.PILL)
                  .hoverEffect(HoverEffect.Highlight)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.store.kits?.haptics.impact('selection');
                    this.predictiveEchoMode = modeWrap.item;
                    terminalPredictiveEchoStore.setMode(modeWrap.item, this.resolveHostContext());
                  })
              })
              .key((mode: PredictiveEchoMode) => mode)
          }
          .width('100%')
          .padding(3)
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .attributeModifier(orcaPointLight('pill'))

          Text(this.predictiveEchoDetail())
            .fontSize($r('app.float.orca_rowsubtitle_size'))
            .lineHeight($r('app.float.orca_rowsubtitle_line'))
            .fontColor($r('app.color.orca_muted'))
            .width('100%')
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })

        if (this.predictiveEchoMode !== 'off') {
          OrcaSettingsDivider()

          Column({ space: 10 }) {
            Row() {
              Text(tDynamic('app.terminalSettings.predictiveEchoStyle', undefined, 'Predicted text style'))
                .fontSize($r('app.float.orca_rowtitle_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .layoutWeight(1)
            }
            .width('100%')

            Row({ space: 2 }) {
              Repeat(PREDICTIVE_ECHO_STYLES)
                .each((styleWrap: RepeatItem<PredictiveEchoStyle>) => {
                  Text(this.predictiveEchoStyleLabel(styleWrap.item))
                    .layoutWeight(1)
                    .height(34)
                    .textAlign(TextAlign.Center)
                    .fontSize($r('app.float.orca_buttoncompact_size'))
                    .fontWeight(FontWeight.Medium)
                    .maxLines(1)
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .fontColor(
                      this.predictiveEchoStyle === styleWrap.item
                        ? $r('app.color.orca_button_primary_fg')
                        : $r('app.color.orca_muted')
                    )
                    .backgroundColor(
                      this.predictiveEchoStyle === styleWrap.item
                        ? $r('app.color.orca_button_primary_bg')
                        : Color.Transparent
                    )
                    .borderRadius(OrcaRadius.PILL)
                    .hoverEffect(HoverEffect.Highlight)
                    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                    .onClick(() => {
                      this.store.kits?.haptics.impact('selection');
                      this.predictiveEchoStyle = styleWrap.item;
                      terminalPredictiveEchoStore.setStyle(styleWrap.item, this.resolveHostContext());
                    })
                })
                .key((style: PredictiveEchoStyle) => style)
            }
            .width('100%')
            .padding(3)
            .borderRadius(OrcaRadius.PILL)
            .backgroundColor($r('app.color.orca_panel'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .attributeModifier(orcaPointLight('pill'))
          }
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })
        }
      }

      OrcaSettingsSection({
        title: t('settings.harmony.terminal.visibleKeys')
      }) {
        Repeat(terminalKeys)
          .each((keyWrap: RepeatItem<KeyEntry>) => {
            Column() {
              OrcaToggleRow({
                title: keyWrap.item.label,
                isOn: !this.store.hiddenKeys.includes(keyWrap.item.id),
                monospaceTitle: true,
                grouped: true,
                showDivider: false,
                onChange: (show: boolean) => this.store.toggleHiddenKey(keyWrap.item.id, show)
              })
              if (keyWrap.index < terminalKeys.length - 1) {
                OrcaSettingsDivider()
              }
            }
            .width('100%')
          })
          .key((key: KeyEntry) => key.id)
      }
    }
  }
}

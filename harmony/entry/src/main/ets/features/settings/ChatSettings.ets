import { tDynamic } from '../../i18n/harmony-i18n';
import { BreakpointType } from '../../navigation/Routes';
import {
  CHAT_TEXT_SIZE_DEFAULT,
  CHAT_TEXT_SIZE_MAX,
  CHAT_TEXT_SIZE_MIN,
  ChatFontStylePreference,
  ChatLineSpacingPreference
} from '../../persistence/settings-store';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { OrcaSelectRow } from '../../ui/OrcaFormRows';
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
import { SettingsRowItem } from '../../ui/SwipeRows';

interface ChatFontOption {
  id: ChatFontStylePreference;
  labelKey: string;
  labelFallback: string;
  subtitleKey: string;
  subtitleFallback: string;
}

const CHAT_FONT_OPTIONS: ChatFontOption[] = [
  {
    id: 'system',
    labelKey: 'settings.nativeChatText.fontSystem',
    labelFallback: 'System',
    subtitleKey: '',
    subtitleFallback: ''
  },
  {
    id: 'serif',
    labelKey: 'settings.nativeChatText.fontSerif',
    labelFallback: 'Serif',
    subtitleKey: '',
    subtitleFallback: ''
  },
  {
    id: 'mono',
    labelKey: 'settings.nativeChatText.fontMono',
    labelFallback: 'Monospace',
    subtitleKey: 'settings.nativeChatText.fontMonoSubtitle',
    subtitleFallback: 'Same as code'
  }
];

const LINE_SPACINGS: ChatLineSpacingPreference[] = ['compact', 'default', 'relaxed'];

@ComponentV2
export struct ChatSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private currentTextSize(): number {
    return this.store.settingsState.chatTextSize;
  }

  private currentFontStyle(): ChatFontStylePreference {
    return this.store.settingsState.chatFontStyle;
  }

  private currentLineSpacing(): ChatLineSpacingPreference {
    return this.store.settingsState.chatLineSpacing;
  }

  private isCustomized(): boolean {
    return this.currentTextSize() !== CHAT_TEXT_SIZE_DEFAULT ||
      this.currentFontStyle() !== 'system' ||
      this.currentLineSpacing() !== 'default';
  }

  private previewFontFamily(): string | undefined {
    const style = this.currentFontStyle();
    if (style === 'mono') {
      return OrcaTypography.MONO_FAMILY;
    }
    if (style === 'serif') {
      return 'serif';
    }
    return undefined;
  }

  private previewLineHeight(): number {
    const size = this.currentTextSize();
    const spacing = this.currentLineSpacing();
    if (spacing === 'compact') {
      return Math.round(size * 1.25);
    }
    if (spacing === 'relaxed') {
      return Math.round(size * 1.65);
    }
    return Math.round(size * 1.45);
  }

  private previewSampleText(): string {
    const fallback = this.store.language.toLowerCase().startsWith('zh')
      ? '重构已完成：所有 24 项检查全部通过，可随时合入主分支。'
      : 'Refactor complete: all 24 checks passed and ready to merge.';
    return tDynamic('settings.nativeChatText.previewSample', undefined, fallback);
  }

  private lineSpacingLabel(spacing: ChatLineSpacingPreference): string {
    if (spacing === 'compact') {
      return tDynamic('settings.nativeChatText.spacingCompact', undefined, 'Compact');
    }
    if (spacing === 'relaxed') {
      return tDynamic('settings.nativeChatText.spacingRelaxed', undefined, 'Relaxed');
    }
    return tDynamic('settings.nativeChatText.spacingDefault', undefined, 'Default');
  }

  build() {
    OrcaSettingsPage({
      title: tDynamic('settings.menuItems.chat', undefined, 'Chat'),
      breakpoint: this.breakpoint,
      onBack: () => this.onBack()
    }) {
      OrcaSettingsSection({
        title: tDynamic('settings.nativeChatText.heading', undefined, 'Text'),
        footer: tDynamic('settings.nativeChatText.footer', undefined, 'Adjust chat message size, font style, and line spacing.')
      }) {
        Column({ space: OrcaSpacing.SM }) {
          Row() {
            Text(tDynamic('settings.nativeChatText.size', undefined, 'Text size'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
            Text(tDynamic('app.terminalSettings.sizePoints', buildI18nParams('size', this.currentTextSize()), `${this.currentTextSize()} pt`))
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontColor($r('app.color.orca_muted'))
          }
          .width('100%')

          Slider({
            value: this.currentTextSize(),
            min: CHAT_TEXT_SIZE_MIN,
            max: CHAT_TEXT_SIZE_MAX,
            step: 1
          })
            .width('100%')
            .selectedColor($r('app.color.orca_blue'))
            .onChange((value: number, mode: SliderChangeMode) => {
              if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click || mode === SliderChangeMode.Moving) {
                this.store.settingsState.setChatTextSize(Math.round(value));
              }
            })

          Text(this.previewSampleText())
            .fontSize(this.currentTextSize())
            .lineHeight(this.previewLineHeight())
            .fontFamily(this.previewFontFamily())
            .fontColor($r('app.color.orca_foreground'))
            .width('100%')
            .padding(OrcaSpacing.MD)
            .backgroundColor($r('app.color.orca_panel'))
            .borderRadius(OrcaRadius.CONTROL)
            .border({ width: 0.5, color: $r('app.color.orca_luminous_border') })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: OrcaSpacing.MD })

        OrcaSettingsDivider()

        Column({ space: 10 }) {
          Row() {
            Text(tDynamic('settings.nativeChatText.lineSpacing', undefined, 'Line spacing'))
              .fontSize($r('app.float.orca_rowtitle_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_foreground'))
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 2 }) {
            Repeat(LINE_SPACINGS)
              .each((spacingWrap: RepeatItem<ChatLineSpacingPreference>) => {
                Text(this.lineSpacingLabel(spacingWrap.item))
                  .layoutWeight(1)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(FontWeight.Medium)
                  .maxLines(1)
                  .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(
                    this.currentLineSpacing() === spacingWrap.item
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_muted')
                  )
                  .backgroundColor(
                    this.currentLineSpacing() === spacingWrap.item
                      ? $r('app.color.orca_button_primary_bg')
                      : Color.Transparent
                  )
                  .borderRadius(OrcaRadius.PILL)
                  .hoverEffect(HoverEffect.Highlight)
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
                  .onClick(() => {
                    this.store.kits?.haptics.impact('selection');
                    this.store.settingsState.setChatLineSpacing(spacingWrap.item);
                  })
              })
              .key((item: ChatLineSpacingPreference) => item)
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
        title: tDynamic('settings.nativeChatText.font', undefined, 'Font')
      }) {
        Repeat(CHAT_FONT_OPTIONS)
          .each((optWrap: RepeatItem<ChatFontOption>) => {
            Column() {
              OrcaSelectRow({
                title: tDynamic(optWrap.item.labelKey, undefined, optWrap.item.labelFallback),
                subtitle: optWrap.item.subtitleKey
                  ? tDynamic(optWrap.item.subtitleKey, undefined, optWrap.item.subtitleFallback)
                  : '',
                selected: this.currentFontStyle() === optWrap.item.id,
                grouped: true,
                showDivider: false,
                onTap: () => {
                  this.store.settingsState.setChatFontStyle(optWrap.item.id);
                }
              })
              if (optWrap.index < CHAT_FONT_OPTIONS.length - 1) {
                OrcaSettingsDivider()
              }
            }
            .width('100%')
          })
          .key((opt: ChatFontOption) => opt.id)
      }

      if (this.isCustomized()) {
        OrcaSettingsSection() {
          SettingsRowItem({
            title: tDynamic('settings.nativeChatText.reset', undefined, 'Reset text settings'),
            leadingSymbol: $r('sys.symbol.arrow_clockwise'),
            leadingSymbolColor: $r('app.color.orca_blue'),
            grouped: true,
            onTap: () => {
              this.store.kits?.haptics.impact('selection');
              this.store.settingsState.resetChatTextSettings();
            }
          })
        }
      }
    }
  }
}

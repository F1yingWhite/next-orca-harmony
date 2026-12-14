import { t } from '../../i18n/harmony-i18n';
import {
  KeyEntry,
  TERMINAL_MAX_FONT_PX,
  TERMINAL_MIN_FONT_PX,
  terminalKeys
} from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaGroupedCard } from '../../ui/OrcaPrimitives';
import {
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

const FONT_FAMILIES: string[] = [OrcaTypography.MONO_FAMILY, 'HarmonyOS Sans Mono', 'JetBrains Mono', 'Menlo'];
const SPLIT_LAYOUTS: string[] = ['auto', 'horizontal', 'vertical'];

@ComponentV2
export struct TerminalSettings {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  private splitLayoutLabel(layout: string): string {
    if (layout === 'horizontal') {
      return t('settings.harmony.terminal.layoutHorizontal');
    }
    if (layout === 'vertical') {
      return t('settings.harmony.terminal.layoutVertical');
    }
    return t('settings.harmony.terminal.layoutAuto');
  }

  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('settings.menuItems.terminal'),
        onBack: () => this.onBack()
      })

      Scroll() {
        Column() {
          Column({ space: OrcaSpacing.LG }) {
            // Font & display group
            Column() {
              Text(t('settings.harmony.terminal.typography'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                Column({ space: OrcaSpacing.XSM }) {
                  Row() {
                    Text(t('settings.harmony.terminal.fontSize', buildI18nParams('size', this.store.terminalFont)))
                      .fontSize($r('app.float.orca_rowtitle_size'))
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.orca_foreground'))
                      .layoutWeight(1)
                    Text('Aa 123')
                      .fontFamily(this.store.terminalFontFamily)
                      .fontSize(this.store.terminalFont)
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
                }
                .width('100%')
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 10 })
                .hoverEffect(HoverEffect.Highlight)

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

                Row({ space: OrcaSpacing.SM }) {
                  Text(t('settings.harmony.terminal.fontFamily'))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .layoutWeight(1)
                  Select(FONT_FAMILIES.map((f: string): SelectOption => ({ value: f })))
                    .constraintSize({ maxWidth: '55%' })
                    .selected(Math.max(0, FONT_FAMILIES.indexOf(this.store.terminalFontFamily)))
                    .value(this.store.terminalFontFamily)
                    .onSelect((idx: number) => {
                      this.store.kits?.haptics.impact('selection');
                      this.store.setTerminalFontFamily(FONT_FAMILIES[idx] ?? OrcaTypography.MONO_FAMILY);
                    })
                }
                .width('100%')
                .constraintSize({ minHeight: 56 })
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: 10, bottom: 10 })
                .hoverEffect(HoverEffect.Highlight)

                Divider().color($r('app.color.orca_separator')).strokeWidth(0.5).margin({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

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
                            (this.store.splitLayout || 'auto') === itemWrap.item
                              ? $r('app.color.orca_button_primary_fg')
                              : $r('app.color.orca_muted')
                          )
                          .backgroundColor(
                            (this.store.splitLayout || 'auto') === itemWrap.item
                              ? $r('app.color.orca_button_primary_bg')
                              : Color.Transparent
                          )
                          .borderRadius(OrcaRadius.PILL)
                          .hoverEffect(HoverEffect.Highlight)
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
                }
                .width('100%')
                .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG, top: OrcaSpacing.MD, bottom: 14 })
              }
            }
            .width('100%')

            // Behavior & toggles group
            Column() {
              Text(t('settings.harmony.terminal.behavior'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                OrcaToggleRow({
                  title: t('components.smartRailRow.title'),
                  isOn: this.store.smartRail,
                  grouped: true,
                  showDivider: true,
                  onChange: (enabled: boolean) => this.store.setSmartRail(enabled)
                })
                OrcaToggleRow({
                  title: t('settings.harmony.terminal.keepScreenAwake'),
                  isOn: this.store.keepScreenOn,
                  grouped: true,
                  showDivider: true,
                  onChange: (enabled: boolean) => this.store.setKeepScreenOn(enabled)
                })
                OrcaToggleRow({
                  title: t('settings.harmony.terminal.haptics'),
                  isOn: this.store.hapticsEnabled,
                  grouped: true,
                  showDivider: false,
                  onChange: (enabled: boolean) => this.store.setHapticsEnabled(enabled)
                })
              }
            }
            .width('100%')

            // Phone keys visibility group
            Column() {
              Text(t('settings.harmony.terminal.visibleKeys'))
                .fontSize($r('app.float.orca_sectionheader_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
                .padding({ left: OrcaSpacing.XS, bottom: OrcaSpacing.XSM })

              OrcaGroupedCard() {
                Repeat(terminalKeys)
                  .each((keyWrap: RepeatItem<KeyEntry>) => {
                    OrcaToggleRow({
                      title: keyWrap.item.label,
                      isOn: !this.store.hiddenKeys.includes(keyWrap.item.id),
                      monospaceTitle: true,
                      grouped: true,
                      showDivider: keyWrap.index < terminalKeys.length - 1,
                      onChange: (show: boolean) => this.store.toggleHiddenKey(keyWrap.item.id, show)
                    })
                  })
                  .key((key: KeyEntry) => key.id)
              }
            }
            .width('100%')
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

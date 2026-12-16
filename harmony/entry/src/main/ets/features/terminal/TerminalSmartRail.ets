import { tDynamic } from '../../i18n/harmony-i18n';
import { SmartKey } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaFeedback, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';

@ComponentV2
export struct TerminalSmartRail {
  @Param keys: SmartKey[] = [];
  @Param disabled: boolean = false;
  @Event onPressKey: (key: SmartKey) => void = () => {};

  private keyLabel(key: SmartKey): string {
    const word = tDynamic('session.smartKeys.' + key.id, undefined, '');
    return word ? word + ' ' + key.label : key.label;
  }

  build() {
    if (this.keys.length > 0) {
      Scroll() {
        Row({ space: OrcaSpacing.XSM }) {
          ForEach(this.keys, (key: SmartKey) => {
            Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.NORMAL }) {
              Text(this.keyLabel(key))
                .fontSize($r('app.float.orca_code_size'))
                .fontWeight(key.primary ? FontWeight.Bold : FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxLines(1)
                .maxFontScale(1.25)
            }
              .height(OrcaTouch.MIN_TARGET)
              .constraintSize({ minWidth: OrcaTouch.MIN_TARGET })
              .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
              .borderRadius($r('app.float.orca_radius_control'))
              .backgroundColor($r('app.color.orca_composer_control'))
              .border({
                width: key.primary ? 1 : 0.5,
                color: key.primary ? $r('app.color.orca_foreground') : $r('app.color.orca_border')
              })
              .stateEffect(false)
              .stateStyles({
                normal: {
                  .backgroundColor($r('app.color.orca_composer_control'))
                },
                pressed: {
                  .backgroundColor($r('app.color.orca_pressed'))
                }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .hoverEffect(HoverEffect.Highlight)
              .maxFontScale(1.25)
              .enabled(!this.disabled)
              .opacity(this.disabled ? OrcaFeedback.DISABLED_OPACITY : 1)
              .accessibilityText(this.keyLabel(key))
              .onClick(() => {
                if (this.disabled) {
                  return;
                }
                systemKits.haptics.impact('light');
                this.onPressKey(key);
              })
          }, (key: SmartKey) => key.id + ':' + this.keyLabel(key))
        }
        .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS })
      }
      .align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
    }
  }
}

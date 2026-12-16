import { t } from '../../i18n/harmony-i18n';
import { phoneKey } from '../../mobile/orca-mobile';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { OrcaFilterChip, OrcaTextField } from '../../ui/OrcaPrimitives';
import { OrcaFeedback, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';

@ComponentV2
export struct TerminalShortcutEditor {
  @Param maxHeight: number = 280;
  @Event onCancel: () => void = () => {};
  @Event onSave: (label: string, sequence: string, enter: boolean) => void = () => {};
  @Local private customMode: string = 'text';
  @Local private customLetter: string = '';
  @Local private customLabelInput: string = '';
  @Local private customSequenceInput: string = '';
  @Local private customEnterEnabled: boolean = false;

  private customBytes(): string {
    if (this.customMode === 'text') {
      return this.customSequenceInput;
    }
    if (!/^[a-zA-Z]$/.test(this.customLetter)) {
      return '';
    }
    return phoneKey(this.customLetter.toLowerCase(), this.customMode === 'Ctrl', this.customMode === 'Alt').bytes;
  }

  private customName(): string {
    return this.customLabelInput.trim() || (this.customMode === 'text' ?
      this.customSequenceInput.trim().slice(0, 18) : this.customMode + '+' + this.customLetter.toUpperCase());
  }

  private canAddKey(): boolean {
    return this.customName().length > 0 && this.customBytes().length > 0;
  }

  private submitCustomKeyForm(): void {
    if (!this.canAddKey()) {
      return;
    }
    this.onSave(this.customName(), this.customBytes(), this.customMode === 'text' && this.customEnterEnabled);
  }

  build() {
    Column({ space: OrcaSpacing.SM }) {
      Row() {
        OrcaFilterChip({
          label: t('terminal.keyDock.cancel'),
          onTap: () => this.onCancel()
        })
        Blank()
        Button(t('terminal.keyDock.add'), { type: ButtonType.Capsule })
          .height(OrcaTouch.COMPACT_CHIP)
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
          .fontSize($r('app.float.orca_rowsubtitle_size'))
          .fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.orca_button_primary_bg'))
          .fontColor($r('app.color.orca_button_primary_fg'))
          .enabled(this.canAddKey())
          .opacity(this.canAddKey() ? 1 : OrcaFeedback.DISABLED_OPACITY)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
          .onClick(() => this.submitCustomKeyForm())
      }
      .width('100%')
      Scroll() {
        Column({ space: OrcaSpacing.SM }) {
          Row({ space: OrcaSpacing.XSM }) {
            ForEach(['text', 'Ctrl', 'Alt'], (mode: string) => {
              OrcaFilterChip({
                label: mode === 'text' ? t('terminal.keyDock.snippet') : mode,
                selected: this.customMode === mode,
                onTap: () => { this.customMode = mode; }
              })
            })
          }
          if (this.customMode === 'text') {
            OrcaTextField({
              value: this.customSequenceInput,
              placeholder: t('terminal.keyDock.customSequencePlaceholder'),
              fieldHeight: OrcaTouch.ICON_BUTTON,
              monospace: true,
              onChange: (val: string) => { this.customSequenceInput = val; }
            })
          } else {
            OrcaTextField({
              value: this.customLetter,
              maxLength: 1,
              placeholder: t('terminal.keyDock.singleLetter'),
              fieldHeight: OrcaTouch.ICON_BUTTON,
              monospace: true,
              onChange: (val: string) => { this.customLetter = val; }
            })
          }
          OrcaTextField({
            value: this.customLabelInput,
            placeholder: this.canAddKey() ? this.customName() : t('terminal.keyDock.draftLabel'),
            fieldHeight: OrcaTouch.ICON_BUTTON,
            onChange: (val: string) => { this.customLabelInput = val; }
          })
          if (this.customMode === 'text') {
            OrcaToggleRow({
              title: t('terminal.keyDock.sendEnter'),
              isOn: this.customEnterEnabled,
              grouped: true,
              onChange: (isOn: boolean) => { this.customEnterEnabled = isOn; }
            })
          }
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: Math.max(112, this.maxHeight - OrcaTouch.COMPACT_CHIP - OrcaSpacing.SM) })
    }
    .width('100%')
  }
}

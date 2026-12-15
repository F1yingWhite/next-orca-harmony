import { common } from '@kit.AbilityKit';
import { LengthMetrics, window } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { phoneKey, phoneKeyRows, SmartKey } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { TerminalCustomKey } from '../../persistence/settings-store';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { OrcaToggleRow } from '../../ui/OrcaFormRows';
import { orcaImmersiveSurface, orcaPointLight } from '../../ui/OrcaImmersiveLight';
import { BANNER_TRANSITION, SPRING_SNAPPY } from '../../ui/OrcaMotion';
import { OrcaTextField } from '../../ui/OrcaPrimitives';
import {
  OrcaFeedback,
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography
} from '../../ui/OrcaTheme';
import { TerminalDpadCrossIcon, TerminalDpadOverlay } from './TerminalDpadOverlay';
import { TerminalSmartRail } from './TerminalSmartRail';

interface DpadPopupStateEvent {
  isVisible: boolean;
}

const DPAD_POPUP_NO_SHADOW: ShadowOptions = { radius: -1, color: Color.Transparent };
const MODIFIER_GLOW_SHADOW: ShadowOptions = {
  radius: 8,
  color: $r('app.color.orca_skill_token_bg'),
  offsetX: 0,
  offsetY: 0
};
const NO_SHADOW: ShadowOptions = { radius: 0, color: Color.Transparent };
// Zero-width sentinel lets live character-by-character mode detect Backspace cleanly.
const LIVE_INPUT_SENTINEL = '\u200b';

const PERSISTENT_SHORTCUT_KEYS: string[] = [
  'ctrl',
  'escape',
  'tab',
  'dpad',
  'shift',
  'alt'
];

const CSI_FINAL_KEYS: Record<string, string> = {
  'arrowUp': 'A',
  'arrowDown': 'B',
  'arrowRight': 'C',
  'arrowLeft': 'D',
  'home': 'H',
  'end': 'F',
  'f1': 'P',
  'f2': 'Q',
  'f3': 'R',
  'f4': 'S'
};

const CSI_TILDE_KEYS: Record<string, number> = {
  'insert': 2,
  'delete': 3,
  'pageUp': 5,
  'pageDown': 6,
  'f5': 15,
  'f6': 17,
  'f7': 18,
  'f8': 19,
  'f9': 20,
  'f10': 21,
  'f11': 23,
  'f12': 24
};

const SHIFTED_PRINTABLE: Record<string, string> = {
  '`': '~',
  '1': '!',
  '2': '@',
  '3': '#',
  '4': '$',
  '5': '%',
  '6': '^',
  '7': '&',
  '8': '*',
  '9': '(',
  '0': ')',
  '-': '_',
  '=': '+',
  '[': '{',
  ']': '}',
  '\\': '|',
  ';': ':',
  '\'': '"',
  ',': '<',
  '.': '>',
  '/': '?'
};

@ComponentV2
export struct TerminalKeyDock {
  @Param hostId: string = '';
  @Param terminalHandle: string = '';
  @Param smartKeys: SmartKey[] = [];
  @Param showSmartRail: boolean = true;
  @Param hiddenKeys: string[] = [];
  @Param customKeys: TerminalCustomKey[] = [];
  @Param breakpoint: BreakpointType = 'sm';
  @Param sending: boolean = false;
  @Param selecting: boolean = false;
  @Param isDark: boolean = true;
  @Param maxDrawerHeight: number = 280;
  @Param composerId: string = 'orca-terminal-live-input';
  @Param keyboardTrigger: number = 0;

  @Event onSendText: (text: string, enter: boolean) => void = () => {};
  @Event onSendSequence: (bytes: string) => void = () => {};
  @Event onPressSmartKey: (key: SmartKey) => void = () => {};
  @Event onAddCustomKey: (label: string, sequence: string, enter: boolean) => void = () => {};
  @Event onRemoveCustomKey: (id: string) => void = () => {};
  @Event onSelectAll: () => void = () => {};
  @Event onCancelSelect: () => void = () => {};
  @Event onScrollToBottom: () => void = () => {};
  @Event onMoreToggle: (open: boolean) => void = () => {};
  @Event onKeyboardVisibleChange: (visible: boolean) => void = () => {};
  @Param canAcceptText: () => boolean = () => true;
  @Event onHapticTap: () => void = () => {};
  @Event onError: (message: string) => void = () => {};

  @Local private moreOpen: boolean = false;
  @Local private dpadOpen: boolean = false;
  @Local private ctrlActive: boolean = false;
  @Local private shiftActive: boolean = false;
  @Local private altActive: boolean = false;
  @Local private keyboardOpen: boolean = false;
  @Local private liveInputMode: boolean = false;
  @Local private ephemeralInput: string = '';
  @Local private keyboardBounceTrigger: number = 0;
  @Local private customFormOpen: boolean = false;
  @Local private customLabelInput: string = '';
  @Local private customSequenceInput: string = '';
  @Local private customEnterEnabled: boolean = false;
  @Local private keyboardHeightVp: number = 0;
  @Local private dockWidthVp: number = 0;

  private readonly inputController: TextAreaController = new TextAreaController();
  private focusRequestTimer: number = -1;
  private focusGuardTimer: number = -1;
  private focusingKeyboard: boolean = false;
  private dpadClosedByAutoCancelAt: number = 0;
  private trackedWindow: window.Window | null = null;
  private readonly onKeyboardHeightChange = (heightPx: number): void => {
    if (heightPx <= 0) {
      this.keyboardHeightVp = 0;
      return;
    }
    try {
      this.keyboardHeightVp = this.getUIContext().px2vp(heightPx);
    } catch {
      this.keyboardHeightVp = heightPx;
    }
  };

  aboutToAppear(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      void window.getLastWindow(ctx).then((win: window.Window) => {
        this.trackedWindow = win;
        win.on('keyboardHeightChange', this.onKeyboardHeightChange);
      }).catch(() => {});
    } catch {
      // Ignore if host context is unavailable
    }
  }

  aboutToDisappear(): void {
    clearTimeout(this.focusRequestTimer);
    clearTimeout(this.focusGuardTimer);
    if (this.trackedWindow) {
      try {
        this.trackedWindow.off('keyboardHeightChange', this.onKeyboardHeightChange);
      } catch {
        // Ignore if window is already destroyed
      }
      this.trackedWindow = null;
    }
  }

  private maxKeyStripWidth(): number {
    const available = this.dockWidthVp > 0 ? this.dockWidthVp : getWindowMetrics().windowWidthVp;
    if (available <= 0) {
      return 240;
    }
    return Math.max(120, Math.floor(available) - 140);
  }

  private shownKeys(ids: string[]): string[] {
    return ids.filter((id: string) => !this.hiddenKeys.includes(id));
  }

  private shortKeyLabel(id: string): string {
    if (id === 'escape') {
      return 'Esc';
    }
    if (id === 'tab') {
      return 'Tab';
    }
    if (id === 'ctrl') {
      return 'Ctrl';
    }
    if (id === 'shift') {
      return 'Shift';
    }
    if (id === 'alt') {
      return 'Alt';
    }
    if (id === 'arrowUp') {
      return '↑';
    }
    if (id === 'arrowDown') {
      return '↓';
    }
    if (id === 'arrowLeft') {
      return '←';
    }
    if (id === 'arrowRight') {
      return '→';
    }
    if (id === 'ctrlC') {
      return '^C';
    }
    return phoneKey(id).label;
  }

  private chunkRows(ids: string[], columns: number): string[][] {
    const visible = this.shownKeys(ids);
    const rows: string[][] = [];
    for (let i = 0; i < visible.length; i += columns) {
      rows.push(visible.slice(i, i + columns));
    }
    return rows;
  }

  @Monitor('hostId', 'terminalHandle')
  private resetTerminalInput(): void {
    this.ephemeralInput = this.liveInputMode ? LIVE_INPUT_SENTINEL : '';
    this.clearModifiers();
    this.dpadOpen = false;
    if (this.keyboardOpen) {
      this.closeKeyboard();
    }
  }

  @Monitor('keyboardTrigger')
  private onKeyboardTriggerChanged(): void {
    if (this.keyboardTrigger > 0) {
      this.openKeyboard();
    }
  }

  private openKeyboard(): void {
    if (this.moreOpen) {
      this.getUIContext().animateTo({ curve: SPRING_SNAPPY }, () => {
        this.moreOpen = false;
      });
      this.onMoreToggle(false);
    }
    this.focusingKeyboard = true;
    this.keyboardOpen = true;
    if (this.liveInputMode && this.ephemeralInput.length === 0) {
      this.ephemeralInput = LIVE_INPUT_SENTINEL;
    }
    this.onKeyboardVisibleChange(true);
    clearTimeout(this.focusGuardTimer);
    clearTimeout(this.focusRequestTimer);
    this.focusRequestTimer = setTimeout(() => {
      if (!this.keyboardOpen) {
        return;
      }
      try {
        this.getUIContext().getFocusController().requestFocus(this.composerId);
      } catch {
        // Ignore if focus controller is temporarily unavailable
      }
    }, 40);
    this.focusGuardTimer = setTimeout(() => {
      this.focusingKeyboard = false;
    }, 350);
  }

  private closeKeyboard(): void {
    clearTimeout(this.focusGuardTimer);
    this.focusingKeyboard = false;
    clearTimeout(this.focusRequestTimer);
    this.keyboardOpen = false;
    this.onKeyboardVisibleChange(this.moreOpen);
    try {
      this.inputController.stopEditing();
      this.getUIContext().getFocusController().clearFocus();
    } catch {
      // Ignore if focus controller is temporarily unavailable
    }
  }

  private toggleKeyboard(): void {
    this.keyboardBounceTrigger++;
    this.onHapticTap();
    if (this.keyboardOpen) {
      this.closeKeyboard();
    } else {
      this.openKeyboard();
    }
  }

  private modifierParam(): number {
    return 1 + (this.shiftActive ? 1 : 0) + (this.altActive ? 2 : 0) + (this.ctrlActive ? 4 : 0);
  }

  private isModifierActive(id: string): boolean {
    return (
      (id === 'ctrl' && this.ctrlActive) ||
      (id === 'shift' && this.shiftActive) ||
      (id === 'alt' && this.altActive)
    );
  }

  private clearModifiers(): void {
    this.ctrlActive = false;
    this.shiftActive = false;
    this.altActive = false;
  }

  private applyShiftToChar(ch: string): string {
    if (ch >= 'a' && ch <= 'z') {
      return ch.toUpperCase();
    }
    const mapped = SHIFTED_PRINTABLE[ch];
    return mapped !== undefined ? mapped : ch;
  }

  private activeModifierPrefix(): string {
    const parts: string[] = [];
    if (this.ctrlActive) {
      parts.push('Ctrl');
    }
    if (this.shiftActive) {
      parts.push('Shift');
    }
    if (this.altActive) {
      parts.push('Alt');
    }
    return parts.join('+');
  }

  private ephemeralPlaceholder(): string {
    const prefix = this.activeModifierPrefix();
    if (!prefix) {
      return this.liveInputMode
        ? 'Live input (keys sent immediately)…'
        : t('terminal.keyDock.commandPlaceholder');
    }
    const params: I18nParams = {};
    params['prefix'] = prefix;
    return t('terminal.keyDock.armedPlaceholder', params);
  }

  private toggleLiveInputMode(): void {
    this.onHapticTap();
    const nextLive = !this.liveInputMode;
    this.liveInputMode = nextLive;
    if (nextLive) {
      const pending = this.ephemeralInput.replace(/\u200b/g, '');
      if (pending.length > 0 && this.canAcceptText()) {
        this.onSendSequence(pending);
      }
      this.ephemeralInput = LIVE_INPUT_SENTINEL;
    } else {
      this.ephemeralInput = this.ephemeralInput.replace(/\u200b/g, '');
    }
  }

  private deleteShortcutA11y(label: string): string {
    const params: I18nParams = {};
    params['label'] = label;
    return t('terminal.keyDock.deleteShortcut', params);
  }

  private pasteFromClipboard(): void {
    this.onHapticTap();
    pasteboard.getSystemPasteboard().getData().then((data: pasteboard.PasteData) => {
      const text = data.getPrimaryText() ?? '';
      if (text.length > 0) {
        this.onSendText(text, false);
      } else {
        this.onError(t('home.pairing.clipboardEmpty'));
      }
    }).catch((err: BusinessError) => {
      const code = err?.code ?? 0;
      const message = err?.message ?? String(err);
      const denied = code === 201 || code === 12900003 || message.toLowerCase().includes('permission');
      this.onError(
        denied ? t('terminal.keyDock.clipboardDeniedManual') : (message || t('home.pairing.clipboardReadFailed'))
      );
    });
  }

  private resolveDockKeyBytes(id: string): string {
    if (!this.shiftActive || id === 'enter') {
      return phoneKey(id, this.ctrlActive, this.altActive, this.shiftActive).bytes;
    }
    if (id === 'tab') {
      if (!this.ctrlActive && !this.altActive) {
        return '\x1b[Z';
      }
      return this.altActive ? '\x1b\t' : '\t';
    }
    if (id === 'escape') {
      return this.altActive ? '\x1b\x1b' : '\x1b';
    }
    const csiFinal = CSI_FINAL_KEYS[id];
    if (csiFinal !== undefined) {
      return '\x1b[1;' + String(this.modifierParam()) + csiFinal;
    }
    const csiTilde = CSI_TILDE_KEYS[id];
    if (csiTilde !== undefined) {
      return '\x1b[' + String(csiTilde) + ';' + String(this.modifierParam()) + '~';
    }
    return phoneKey(id, this.ctrlActive, this.altActive).bytes;
  }

  private pressDockKey(id: string): void {
    this.onHapticTap();
    if (id === 'ctrl') {
      this.ctrlActive = !this.ctrlActive;
      return;
    }
    if (id === 'shift') {
      this.shiftActive = !this.shiftActive;
      return;
    }
    if (id === 'alt') {
      this.altActive = !this.altActive;
      return;
    }
    const bytes = this.resolveDockKeyBytes(id);
    if (bytes) {
      this.clearModifiers();
      this.onSendSequence(bytes);
    }
  }

  private sendCustomKey(key: TerminalCustomKey): void {
    this.onHapticTap();
    const payload = key.enter ? key.sequence + '\r' : key.sequence;
    if (payload.length > 0) {
      this.onSendSequence(payload);
    }
  }

  private submitCustomKeyForm(): void {
    const label = this.customLabelInput.trim();
    const sequence = this.customSequenceInput;
    if (label.length === 0 || sequence.length === 0) {
      return;
    }
    this.onHapticTap();
    this.onAddCustomKey(label, sequence, this.customEnterEnabled);
    this.customLabelInput = '';
    this.customSequenceInput = '';
    this.customEnterEnabled = false;
    this.customFormOpen = false;
  }

  private handleEphemeralInputChange(value: string): void {
    if (this.liveInputMode) {
      if (value === LIVE_INPUT_SENTINEL) {
        this.ephemeralInput = LIVE_INPUT_SENTINEL;
        return;
      }
      if (value.length === 0) {
        if (this.canAcceptText()) {
          this.onSendSequence('\x7f');
        }
        this.ephemeralInput = LIVE_INPUT_SENTINEL;
        return;
      }
      const delta = value.replace(/\u200b/g, '');
      this.ephemeralInput = LIVE_INPUT_SENTINEL;
      if (delta.length === 0) {
        return;
      }
      if (!this.canAcceptText()) {
        this.onError(t('terminal.keyDock.desktopDisconnected'));
        return;
      }
      if ((this.ctrlActive || this.shiftActive || this.altActive) && delta.length === 1) {
        const effectiveChar = this.shiftActive ? this.applyShiftToChar(delta) : delta;
        if (this.ctrlActive || this.altActive) {
          const combo = phoneKey(effectiveChar, this.ctrlActive, this.altActive);
          if (combo.bytes) {
            this.clearModifiers();
            this.onHapticTap();
            this.onSendSequence(combo.bytes);
            return;
          }
        } else if (this.shiftActive) {
          this.clearModifiers();
          this.onHapticTap();
          this.onSendSequence(effectiveChar);
          return;
        }
      }
      const normalized = delta.replace(/\r?\n/g, '\r');
      this.onSendSequence(normalized);
      return;
    }

    if (
      (this.ctrlActive || this.shiftActive || this.altActive) &&
      value.startsWith(this.ephemeralInput) &&
      value.length === this.ephemeralInput.length + 1
    ) {
      const ch = value.slice(-1);
      const effectiveChar = this.shiftActive ? this.applyShiftToChar(ch) : ch;
      if (this.ctrlActive || this.altActive) {
        const combo = phoneKey(effectiveChar, this.ctrlActive, this.altActive);
        if (combo.bytes) {
          this.clearModifiers();
          this.onHapticTap();
          this.onSendSequence(combo.bytes);
          return;
        }
      } else if (this.shiftActive) {
        this.clearModifiers();
        this.onHapticTap();
        this.onSendSequence(effectiveChar);
        return;
      }
    }
    this.ephemeralInput = value;
  }

  private submitEphemeralInput(): void {
    this.onHapticTap();
    if (this.liveInputMode) {
      if (!this.canAcceptText()) {
        this.onError(t('terminal.keyDock.desktopDisconnected'));
        return;
      }
      this.ephemeralInput = LIVE_INPUT_SENTINEL;
      this.onSendSequence('\r');
      return;
    }
    if (this.ephemeralInput.length > 0) {
      if (!this.canAcceptText()) {
        this.onError(t('terminal.keyDock.desktopDisconnected'));
        return;
      }
      const payload = this.ephemeralInput;
      this.onSendText(payload, true);
      if (this.ephemeralInput === payload) {
        this.ephemeralInput = '';
      }
    } else {
      this.onSendSequence('\r');
    }
  }

  private toggleMore(): void {
    this.onHapticTap();
    if (!this.moreOpen && this.keyboardOpen) {
      this.closeKeyboard();
    }
    const nextOpen = !this.moreOpen;
    this.getUIContext().animateTo({ curve: SPRING_SNAPPY }, () => {
      if (nextOpen) {
        this.dpadOpen = false;
      }
      this.moreOpen = nextOpen;
    });
    this.onMoreToggle(nextOpen);
    this.onKeyboardVisibleChange(this.keyboardOpen || nextOpen);
  }

  private toggleDpad(): void {
    this.onHapticTap();
    if (!this.dpadOpen && Date.now() - this.dpadClosedByAutoCancelAt < 250) {
      return;
    }
    const nextOpen = !this.dpadOpen;
    if (nextOpen && this.moreOpen) {
      this.moreOpen = false;
      this.onMoreToggle(false);
    }
    this.dpadOpen = nextOpen;
  }

  @Builder
  private dpadPopupBuilder() {
    TerminalDpadOverlay({
      breakpoint: this.breakpoint,
      modifierParam: this.modifierParam(),
      open: this.dpadOpen,
      onSendSequence: (bytes: string) => this.onSendSequence(bytes),
      onHapticTap: () => this.onHapticTap()
    })
  }

  @Builder
  private keyGroup(title: string, ids: string[], columns: number) {
    Column({ space: OrcaSpacing.XSM }) {
      Text(title)
        .fontSize($r('app.float.orca_meta_size'))
        .fontColor($r('app.color.orca_muted'))
        .margin({ top: OrcaSpacing.XS })
      ForEach(this.chunkRows(ids, columns), (row: string[], _rowIndex: number) => {
        Row({ space: OrcaSpacing.XSM }) {
          ForEach(row, (id: string) => {
            Button(phoneKey(id).label, { type: ButtonType.Normal })
              .height(OrcaTouch.ICON_BUTTON)
              .layoutWeight(1)
              .borderRadius(OrcaRadius.CONTROL)
              .padding(0)
              .fontFamily(OrcaTypography.MONO_FAMILY)
              .fontSize($r('app.float.orca_rowsubtitle_size'))
              .fontWeight(this.isModifierActive(id) ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(
                this.isModifierActive(id)
                  ? $r('app.color.orca_button_primary_fg')
                  : $r('app.color.orca_foreground')
              )
              .backgroundColor(
                this.isModifierActive(id)
                  ? $r('app.color.orca_blue')
                  : $r('app.color.orca_composer_control')
              )
              .border({
                width: this.isModifierActive(id) ? 1 : 0.5,
                color: this.isModifierActive(id) ? $r('app.color.orca_blue') : $r('app.color.orca_border')
              })
              .shadow(this.isModifierActive(id) ? MODIFIER_GLOW_SHADOW : NO_SHADOW)
              .attributeModifier(
                this.isModifierActive(id) ? orcaPointLight('pill', 'working') : orcaPointLight('pill')
              )
              .stateEffect(false)
              .stateStyles({
                normal: { .opacity(1) },
                pressed: { .opacity(OrcaFeedback.PRESSED_OPACITY) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
              .hoverEffect(HoverEffect.Scale)
              .maxFontScale(1.25)
              .focusable(false)
              .onClick(() => this.pressDockKey(id))
          }, (id: string) => id)
        }
        .width('100%')
      }, (_row: string[], idx: number) => title + '-' + String(idx))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: OrcaSpacing.XSM }) {
      if (this.selecting) {
        Row({ space: OrcaSpacing.SM }) {
          Text(t('terminal.keyDock.selectionActive'))
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_muted'))
            .layoutWeight(1)
          Button(t('terminal.keyDock.selectAll'), { type: ButtonType.Capsule })
            .height(OrcaTouch.ICON_BUTTON)
            .padding({ left: 14, right: 14 })
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.orca_composer_control'))
            .fontColor($r('app.color.orca_foreground'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
            .hoverEffect(HoverEffect.Scale)
            .maxFontScale(1.25)
            .focusable(false)
            .onClick(() => {
              this.onHapticTap();
              this.onSelectAll();
            })
          Button(t('terminal.keyDock.done'), { type: ButtonType.Capsule })
            .height(OrcaTouch.ICON_BUTTON)
            .padding({ left: 14, right: 14 })
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.orca_button_primary_bg'))
            .fontColor($r('app.color.orca_button_primary_fg'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
            .hoverEffect(HoverEffect.Scale)
            .maxFontScale(1.25)
            .focusable(false)
            .onClick(() => {
              this.onHapticTap();
              this.onCancelSelect();
            })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
        .transition(BANNER_TRANSITION)
      } else if (this.showSmartRail && !this.moreOpen && this.smartKeys.length > 0) {
        Column() {
          TerminalSmartRail({
            keys: this.smartKeys,
            disabled: false,
            onPressKey: (key: SmartKey) => {
              this.onPressSmartKey(key);
            }
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM })
      }

      if (this.keyboardOpen) {
        Row({ space: OrcaSpacing.XSM }) {
          Button(this.liveInputMode ? 'Live' : 'Line', { type: ButtonType.Capsule })
            .height(OrcaTouch.ICON_BUTTON)
            .padding({ left: 10, right: 10 })
            .fontSize($r('app.float.orca_badge_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor(
              this.liveInputMode
                ? $r('app.color.orca_button_primary_fg')
                : $r('app.color.orca_foreground')
            )
            .backgroundColor(
              this.liveInputMode
                ? $r('app.color.orca_blue')
                : $r('app.color.orca_composer_control')
            )
            .border({
              width: this.liveInputMode ? 1 : 0.5,
              color: this.liveInputMode ? $r('app.color.orca_blue') : $r('app.color.orca_border')
            })
            .attributeModifier(
              this.liveInputMode ? orcaPointLight('pill', 'working') : orcaPointLight('pill')
            )
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .hoverEffect(HoverEffect.Scale)
            .focusable(false)
            .maxFontScale(1.2)
            .accessibilityText(this.liveInputMode ? 'Live character input mode' : 'Line buffered input mode')
            .onClick(() => this.toggleLiveInputMode())

          TextArea({
            controller: this.inputController,
            text: this.ephemeralInput,
            placeholder: this.ephemeralPlaceholder()
          })
            .id(this.composerId)
            .layoutWeight(1)
            .constraintSize({ minHeight: OrcaTouch.ICON_BUTTON, maxHeight: 112 })
            .fontSize($r('app.float.orca_field_size'))
            .fontFamily(OrcaTypography.MONO_FAMILY)
            .enterKeyType(EnterKeyType.Send)
            .backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_foreground'))
            .placeholderColor($r('app.color.orca_muted'))
            .padding({ left: OrcaSpacing.XS, right: OrcaSpacing.XS, top: 10, bottom: 10 })
            .onChange((value: string) => this.handleEphemeralInputChange(value))
            .onSubmit(() => this.submitEphemeralInput())
            .onEditChange((isEditing: boolean) => {
              if (!isEditing && this.keyboardOpen && !this.focusingKeyboard) {
                this.keyboardOpen = false;
                this.onKeyboardVisibleChange(this.moreOpen);
              }
            })

          if (!this.liveInputMode && this.ephemeralInput.length > 0) {
            Button({ type: ButtonType.Circle }) {
              SymbolGlyph($r('sys.symbol.arrow_up'))
                .fontSize(OrcaIconSize.LG)
                .fontColor([$r('app.color.orca_button_primary_fg')])
            }
            .width(OrcaTouch.ICON_BUTTON)
            .height(OrcaTouch.ICON_BUTTON)
            .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
            .backgroundColor($r('app.color.orca_button_primary_bg'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
            .hoverEffect(HoverEffect.Scale)
            .focusable(false)
            .accessibilityText(t('terminal.keyDock.sendToTerminal'))
            .onClick(() => this.submitEphemeralInput())
          }

          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.chevron_down'))
              .fontSize(OrcaIconSize.LG)
              .fontColor([$r('app.color.orca_muted')])
          }
          .width(OrcaTouch.ICON_BUTTON)
          .height(OrcaTouch.ICON_BUTTON)
          .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
          .backgroundColor($r('app.color.orca_composer_control'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
          .hoverEffect(HoverEffect.Scale)
          .focusable(false)
          .accessibilityText(t('terminal.keyDock.hideKeyboard'))
          .onClick(() => {
            this.onHapticTap();
            this.closeKeyboard();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
        .padding({ left: 10, right: OrcaSpacing.XSM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
        .borderRadius(OrcaRadius.CARD)
        .attributeModifier(orcaImmersiveSurface('composer', false, 'pill'))
        .transition(BANNER_TRANSITION)
      }

      if (this.moreOpen) {
        Column() {
          Scroll() {
            Column({ space: OrcaSpacing.SM }) {
              Row({ space: OrcaSpacing.XSM }) {
                Button(t('terminal.keyDock.scrollBottom'), { type: ButtonType.Capsule })
                  .height(OrcaTouch.ICON_BUTTON)
                  .padding({ left: 14, right: 14 })
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .backgroundColor($r('app.color.orca_composer_control'))
                  .fontColor($r('app.color.orca_foreground'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .hoverEffect(HoverEffect.Scale)
                  .maxFontScale(1.25)
                  .focusable(false)
                  .onClick(() => {
                    this.onHapticTap();
                    this.onScrollToBottom();
                  })
                Button(t('terminal.keyDock.selectAllText'), { type: ButtonType.Capsule })
                  .height(OrcaTouch.ICON_BUTTON)
                  .padding({ left: 14, right: 14 })
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .backgroundColor($r('app.color.orca_composer_control'))
                  .fontColor($r('app.color.orca_foreground'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .hoverEffect(HoverEffect.Scale)
                  .maxFontScale(1.25)
                  .focusable(false)
                  .onClick(() => {
                    this.onHapticTap();
                    this.onSelectAll();
                  })
              }
              .width('100%')

              this.keyGroup(t('terminal.keyDock.shortcuts'), phoneKeyRows.shortcuts, 3)
              this.keyGroup(t('terminal.keyDock.keys'), phoneKeyRows.keys, 4)

              if (this.smartKeys.length > 0) {
                Column({ space: OrcaSpacing.XSM }) {
                  Text(t('terminal.keyDock.smartActions'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                  TerminalSmartRail({
                    keys: this.smartKeys,
                    disabled: false,
                    onPressKey: (key: SmartKey) => {
                      this.onPressSmartKey(key);
                    }
                  })
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }

              this.keyGroup(t('terminal.keyDock.functionKeys'), phoneKeyRows.functionKeys, 4)

              Column({ space: OrcaSpacing.SM }) {
                Row({ space: OrcaSpacing.SM }) {
                  Text(t('terminal.keyDock.customShortcuts'))
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontColor($r('app.color.orca_muted'))
                    .layoutWeight(1)
                  Button({ type: ButtonType.Capsule }) {
                    Row({ space: OrcaSpacing.XS }) {
                      SymbolGlyph(this.customFormOpen ? $r('sys.symbol.xmark') : $r('sys.symbol.plus'))
                        .fontSize(OrcaIconSize.XS)
                        .fontColor([
                          this.customFormOpen
                            ? $r('app.color.orca_foreground')
                            : $r('app.color.orca_button_primary_fg')
                        ])
                      Text(
                        this.customFormOpen
                          ? t('terminal.keyDock.cancel')
                          : t('terminal.keyDock.addShortcut')
                      )
                        .fontSize($r('app.float.orca_meta_size'))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(
                          this.customFormOpen
                            ? $r('app.color.orca_foreground')
                            : $r('app.color.orca_button_primary_fg')
                        )
                    }
                  }
                  .height(36)
                  .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
                  .responseRegion({ x: 0, y: -4, width: '100%', height: OrcaTouch.ICON_BUTTON })
                  .backgroundColor(
                    this.customFormOpen
                      ? $r('app.color.orca_composer_control')
                      : $r('app.color.orca_button_primary_bg')
                  )
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                  .onClick(() => {
                    this.onHapticTap();
                    this.getUIContext().animateTo({ curve: SPRING_SNAPPY }, () => {
                      this.customFormOpen = !this.customFormOpen;
                    });
                  })
                }
                .width('100%')

                if (this.customFormOpen) {
                  Column({ space: OrcaSpacing.SM }) {
                    OrcaTextField({
                      value: this.customLabelInput,
                      placeholder: t('terminal.keyDock.customLabelPlaceholder'),
                      fieldHeight: OrcaTouch.ICON_BUTTON,
                      onChange: (val: string) => {
                        this.customLabelInput = val;
                      }
                    })

                    OrcaTextField({
                      value: this.customSequenceInput,
                      placeholder: t('terminal.keyDock.customSequencePlaceholder'),
                      fieldHeight: OrcaTouch.ICON_BUTTON,
                      monospace: true,
                      onChange: (val: string) => {
                        this.customSequenceInput = val;
                      }
                    })

                    OrcaToggleRow({
                      title: t('terminal.keyDock.sendEnter'),
                      isOn: this.customEnterEnabled,
                      grouped: true,
                      onChange: (isOn: boolean) => {
                        this.customEnterEnabled = isOn;
                      }
                    })

                    Row() {
                      Blank()
                      Button(t('terminal.keyDock.add'), { type: ButtonType.Capsule })
                        .height(OrcaTouch.COMPACT_CHIP)
                        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
                        .fontSize($r('app.float.orca_rowsubtitle_size'))
                        .fontWeight(FontWeight.Medium)
                        .backgroundColor($r('app.color.orca_button_primary_bg'))
                        .fontColor($r('app.color.orca_button_primary_fg'))
                        .enabled(
                          this.customLabelInput.trim().length > 0 &&
                          this.customSequenceInput.length > 0
                        )
                        .opacity(
                          this.customLabelInput.trim().length > 0 &&
                          this.customSequenceInput.length > 0
                            ? 1
                            : OrcaFeedback.DISABLED_OPACITY
                        )
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
                        .onClick(() => this.submitCustomKeyForm())
                    }
                    .width('100%')
                  }
                  .width('100%')
                  .padding(OrcaSpacing.MD)
                  .borderRadius(OrcaRadius.SURFACE)
                  .backgroundColor($r('app.color.orca_card'))
                  .border({ width: 0.5, color: $r('app.color.orca_border') })
                }

                if (this.customKeys.length > 0) {
                  Flex({
                    wrap: FlexWrap.Wrap,
                    space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) }
                  }) {
                    ForEach(this.customKeys, (key: TerminalCustomKey) => {
                      Row({ space: OrcaSpacing.XS }) {
                        Button({ type: ButtonType.Normal }) {
                          Row({ space: OrcaSpacing.XS }) {
                            Text(key.label)
                              .fontSize($r('app.float.orca_meta_size'))
                              .fontWeight(FontWeight.Medium)
                              .fontColor($r('app.color.orca_foreground'))
                              .flexShrink(1)
                              .constraintSize({ minWidth: 0, maxWidth: 200 })
                              .maxLines(1)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .maxFontScale(1.25)
                            if (key.enter) {
                              Text('↵')
                                .fontSize($r('app.float.orca_badge_size'))
                                .fontFamily(OrcaTypography.MONO_FAMILY)
                                .fontColor($r('app.color.orca_muted'))
                                .maxFontScale(1.25)
                            }
                          }
                        }
                        .height(OrcaTouch.COMPACT_CHIP)
                        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.XSM })
                        .backgroundColor(Color.Transparent)
                        .hoverEffect(HoverEffect.Scale)
                        .focusable(false)
                        .onClick(() => this.sendCustomKey(key))

                        Button({ type: ButtonType.Circle }) {
                          SymbolGlyph($r('sys.symbol.xmark'))
                            .fontSize(OrcaIconSize.XS)
                            .fontColor([$r('app.color.orca_muted')])
                        }
                        .width(30)
                        .height(30)
                        .padding(0)
                        .margin({ right: OrcaSpacing.XS })
                        .responseRegion({ x: -7, y: -7, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
                        .backgroundColor(Color.Transparent)
                        .hoverEffect(HoverEffect.Scale)
                        .focusable(false)
                        .accessibilityText(this.deleteShortcutA11y(key.label))
                        .onClick(() => {
                          this.onHapticTap();
                          this.onRemoveCustomKey(key.id);
                        })
                      }
                      .height(OrcaTouch.COMPACT_CHIP)
                      .borderRadius(OrcaRadius.CARD)
                      .backgroundColor($r('app.color.orca_composer_control'))
                      .border({ width: 0.5, color: $r('app.color.orca_border') })
                    }, (key: TerminalCustomKey) => key.id)
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding({ top: OrcaSpacing.XS })
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .padding({ bottom: OrcaSpacing.XS })
            .alignItems(HorizontalAlign.Start)
          }
          .align(Alignment.TopStart)
          .width('100%')
          .constraintSize({ maxHeight: Math.min(280, Math.max(180, this.maxDrawerHeight)) })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
          .nestedScroll({
            scrollForward: NestedScrollMode.SELF_ONLY,
            scrollBackward: NestedScrollMode.SELF_ONLY
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: 10, bottom: OrcaSpacing.SM })
        .borderRadius(OrcaRadius.CARD)
        .attributeModifier(orcaImmersiveSurface('card', false, 'pill'))
        .alignItems(HorizontalAlign.Start)
        .transition(
          TransitionEffect.OPACITY
            .combine(TransitionEffect.move(TransitionEdge.BOTTOM))
            .animation({ curve: SPRING_SNAPPY })
        )
      }

      Row({ space: OrcaSpacing.XSM }) {
        Scroll() {
          Row({ space: OrcaSpacing.XSM }) {
            PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
              .height(OrcaTouch.ICON_BUTTON)
              .width(OrcaTouch.ICON_BUTTON)
              .iconSize(OrcaIconSize.LG)
              .iconColor($r('app.color.orca_foreground'))
              .backgroundColor($r('app.color.orca_composer_control'))
              .borderWidth(0.5)
              .borderColor($r('app.color.orca_border'))
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.pasteFromClipboard();
                } else {
                  this.onError(t('terminal.keyDock.clipboardDeniedManual'));
                }
              })

            ForEach(this.shownKeys(PERSISTENT_SHORTCUT_KEYS), (id: string) => {
              if (id === 'dpad') {
                Button({ type: ButtonType.Capsule }) {
                  TerminalDpadCrossIcon({
                    active: this.dpadOpen,
                    iconColor: this.dpadOpen
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_foreground')
                  })
                }
                .height(OrcaTouch.ICON_BUTTON)
                .constraintSize({ minWidth: OrcaTouch.ICON_BUTTON })
                .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM })
                .backgroundColor(
                  this.dpadOpen
                    ? $r('app.color.orca_button_primary_bg')
                    : $r('app.color.orca_composer_control')
                )
                .border({ width: 0.5, color: $r('app.color.orca_border') })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .hoverEffect(HoverEffect.Scale)
                .focusable(false)
                .accessibilityText(t('terminal.keyDock.dpadController'))
                .bindPopup(this.dpadOpen, {
                  builder: () => {
                    this.dpadPopupBuilder();
                  },
                  placement: Placement.Top,
                  enableArrow: false,
                  autoCancel: true,
                  mask: false,
                  targetSpace: 22,
                  radius: OrcaRadius.FLOATING,
                  popupColor: Color.Transparent,
                  backgroundBlurStyle: BlurStyle.NONE,
                  shadow: DPAD_POPUP_NO_SHADOW,
                  onStateChange: (event: DpadPopupStateEvent) => {
                    if (!event.isVisible && this.dpadOpen) {
                      this.dpadOpen = false;
                      this.dpadClosedByAutoCancelAt = Date.now();
                    }
                  }
                })
                .onClick(() => this.toggleDpad())
              } else {
                Button(this.shortKeyLabel(id), { type: ButtonType.Capsule })
                  .height(OrcaTouch.ICON_BUTTON)
                  .constraintSize({ minWidth: OrcaTouch.ICON_BUTTON })
                  .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM })
                  .fontFamily(OrcaTypography.MONO_FAMILY)
                  .fontSize($r('app.float.orca_rowsubtitle_size'))
                  .fontWeight(this.isModifierActive(id) ? FontWeight.Bold : FontWeight.Medium)
                  .backgroundColor(
                    this.isModifierActive(id)
                      ? $r('app.color.orca_blue')
                      : $r('app.color.orca_composer_control')
                  )
                  .fontColor(
                    this.isModifierActive(id)
                      ? $r('app.color.orca_button_primary_fg')
                      : $r('app.color.orca_foreground')
                  )
                  .border({
                    width: this.isModifierActive(id) ? 1 : 0.5,
                    color: this.isModifierActive(id) ? $r('app.color.orca_blue') : $r('app.color.orca_border')
                  })
                  .shadow(this.isModifierActive(id) ? MODIFIER_GLOW_SHADOW : NO_SHADOW)
                  .attributeModifier(
                    this.isModifierActive(id) ? orcaPointLight('pill', 'working') : orcaPointLight('pill')
                  )
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                  .hoverEffect(HoverEffect.Scale)
                  .maxFontScale(1.25)
                  .focusable(false)
                  .onClick(() => this.pressDockKey(id))
              }
            }, (id: string) => id)

            ForEach(this.customKeys, (key: TerminalCustomKey) => {
              Button(key.enter ? key.label + ' ↵' : key.label, { type: ButtonType.Capsule })
                .height(OrcaTouch.ICON_BUTTON)
                .constraintSize({ minWidth: OrcaTouch.ICON_BUTTON })
                .padding({ left: 10, right: 10 })
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .backgroundColor($r('app.color.orca_composer_control'))
                .fontColor($r('app.color.orca_foreground'))
                .border({ width: 0.5, color: $r('app.color.orca_border') })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .hoverEffect(HoverEffect.Scale)
                .maxFontScale(1.25)
                .focusable(false)
                .onClick(() => this.sendCustomKey(key))
            }, (key: TerminalCustomKey) => key.id)
          }
          .padding({ left: OrcaSpacing.XXS, right: OrcaSpacing.XS })
        }
        .align(Alignment.Start)
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .fadingEdge(true)
        .edgeEffect(EdgeEffect.Spring)
        .constraintSize({ maxWidth: this.maxKeyStripWidth() })

        Divider()
          .vertical(true)
          .height(24)
          .color($r('app.color.orca_separator'))

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph(
            this.moreOpen
              ? $r('sys.symbol.square_fill_grid_2x2')
              : $r('sys.symbol.square_grid_2x2')
          )
            .fontSize(OrcaIconSize.LG)
            .fontColor([
              this.moreOpen
                ? $r('app.color.orca_button_primary_fg')
                : $r('app.color.orca_foreground')
            ])
        }
        .height(OrcaTouch.ICON_BUTTON)
        .width(OrcaTouch.ICON_BUTTON)
        .padding(0)
        .flexShrink(0)
        .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
        .accessibilityText(t('terminal.keyDock.moreKeys'))
        .backgroundColor(
          this.moreOpen
            ? $r('app.color.orca_button_primary_bg')
            : $r('app.color.orca_composer_control')
        )
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .hoverEffect(HoverEffect.Scale)
        .focusable(false)
        .onClick(() => this.toggleMore())

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.keyboard'))
            .fontSize(OrcaIconSize.XL)
            .fontColor([
              this.keyboardOpen
                ? $r('app.color.orca_button_primary_fg')
                : $r('app.color.orca_foreground')
            ])
            .symbolEffect(
              new BounceSymbolEffect(EffectScope.WHOLE, EffectDirection.UP),
              this.keyboardBounceTrigger
            )
        }
        .width(OrcaTouch.ICON_BUTTON)
        .height(OrcaTouch.ICON_BUTTON)
        .flexShrink(0)
        .responseRegion({ x: -2, y: -2, width: OrcaTouch.MIN_TARGET, height: OrcaTouch.MIN_TARGET })
        .backgroundColor(
          this.keyboardOpen
            ? $r('app.color.orca_button_primary_bg')
            : $r('app.color.orca_composer_control')
        )
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
        .hoverEffect(HoverEffect.Scale)
        .focusable(false)
        .accessibilityText(t('terminal.keyDock.toggleKeyboard'))
        .onClick(() => this.toggleKeyboard())
      }
      .constraintSize({ maxWidth: '100%' })
      .padding({ left: OrcaSpacing.XSM, right: OrcaSpacing.XSM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
      .borderRadius(OrcaRadius.FLOATING)
      .attributeModifier(orcaImmersiveSurface('bar', false, 'pill'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const nextWidth = Number(newValue.width);
      if (Number.isFinite(nextWidth) && nextWidth > 0) {
        const quantized = Math.floor(nextWidth / 4) * 4;
        if (quantized !== this.dockWidthVp) {
          this.dockWidthVp = quantized;
        }
      }
    })
    .padding({
      left: 10,
      right: 10,
      top: OrcaSpacing.XS,
      bottom: this.keyboardHeightVp > 0
        ? OrcaSpacing.XS
        : (getWindowMetrics().navIndicatorHeightVp > 0 ? getWindowMetrics().navIndicatorHeightVp + 4 : 10)
    })
    .backgroundColor(Color.Transparent)
  }
}

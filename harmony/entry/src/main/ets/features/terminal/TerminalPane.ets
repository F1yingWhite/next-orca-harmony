import { SessionTab } from '../../application/agent-catalog-service';
import { SessionCommandService } from '../../application/session-command-service';
import { TerminalStreamState } from '../../application/terminal-session-service';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import { encodeTerminalKeyForModes, SmartKey, terminalPaneDirection } from '../../mobile/orca-mobile';
import { BreakpointType } from '../../navigation/Routes';
import { TerminalCustomKey } from '../../persistence/settings-store';
import { systemKits } from '../../platform/system-kits-facade';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import { OrcaLoadingBanner } from '../../ui/OrcaFormRows';
import { BANNER_TRANSITION, CONTROL_SWAP_TRANSITION } from '../../ui/OrcaMotion';
import { OrcaIconButton } from '../../ui/OrcaPrimitives';
import { OrcaIconSize, OrcaRadius, OrcaShadow, OrcaSpacing, OrcaTouch, OrcaTypography } from '../../ui/OrcaTheme';
import { TerminalSurfaceController } from './terminal-bridge';
import { TerminalKeyDock } from './TerminalKeyDock';
import { TerminalModesState, TerminalSurfaceView } from './TerminalSurfaceView';

@ComponentV2
export struct TerminalPane {
  @Param client: DirectTransport | undefined = undefined;
  @Param commands: SessionCommandService | undefined = undefined;
  @Param hostId: string = '';
  @Param hostPlatform: string = '';
  @Param handle: string = '';
  @Param epoch: number = 0;
  @Param fontSize: number = 13;
  @Param fontFamily: string = 'system';
  @Param lineHeight: number = 1.0;
  @Param fontWeight: number = 400;
  @Param isDark: boolean = true;
  @Param terminalTheme: Record<string, Object> | undefined = undefined;

  @Param splitSession: SessionTab | undefined = undefined;
  @Param splitLayout: string = 'auto';

  @Param agentId: string = '';
  @Param smartKeys: SmartKey[] = [];
  @Param showSmartRail: boolean = true;
  @Param showKeyDock: boolean = true;
  @Param hiddenKeys: string[] = [];
  @Param customKeys: TerminalCustomKey[] = [];
  @Param sending: boolean = false;
  @Param composerId: string = 'orca-terminal-live-input';

  @Event onMode: (mode: string) => void = () => {};
  @Event onFontSizeChange: (fontSize: number) => void = () => {};
  @Event onSubscriber: (id: string, cols: number, rows: number) => void = () => {};
  @Event onSendText: (text: string, enter: boolean) => void = () => {};
  @Event onSendSequence: (bytes: string) => void = () => {};
  @Event onPressSmartKey: (key: SmartKey) => void = () => {};
  @Event onAddCustomKey: (label: string, sequence: string, enter: boolean) => void = () => {};
  @Event onRemoveCustomKey: (id: string) => void = () => {};
  @Event onSwapSplitSession: (tab: SessionTab) => void = () => {};
  @Event onCloseSplit: () => void = () => {};
  @Event onCopyText: (text: string) => void = () => {};
  @Event onOpenLink: (url: string) => void = () => {};
  @Event onMoreKeysToggle: (open: boolean) => void = () => {};
  @Event onHapticTap: () => void = () => {};
  @Event onError: (message: string) => void = () => {};

  private primaryController: TerminalSurfaceController = new TerminalSurfaceController();
  private splitController: TerminalSurfaceController = new TerminalSurfaceController();

  @Local private paneWidth: number = 360;
  @Local private availableHeight: number = 480;
  @Local private paneHeight: number = 480;
  @Local private selecting: boolean = false;
  @Local private streamState: TerminalStreamState = 'idle';
  @Local private recoverBanner: string = '';
  @Local private keyboardTrigger: number = 0;
  @Local private keyboardVisible: boolean = false;
  private terminalModes: TerminalModesState | undefined = undefined;


  private surfaceKey(): string {
    return this.hostId + '|' + this.handle + '|' + String(this.epoch);
  }

  private splitSurfaceKey(): string {
    return this.hostId + '|' + (this.splitSession?.terminal ?? '') + '|' + String(this.epoch);
  }

  private drawerMaxHeight(): number {
    return Math.min(280, Math.max(180, Math.round(this.availableHeight * 0.46)));
  }

  private currentBreakpoint(): BreakpointType {
    return getWindowMetrics().windowBreakpoint;
  }

  private requestKeyboard(): void {
    this.keyboardTrigger++;
  }

  build() {
    Column() {
      if (this.recoverBanner) {
        Row({ space: OrcaSpacing.SM }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_question')])
          Text(this.recoverBanner)
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .layoutWeight(1)
            .maxLines(2)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button({ type: ButtonType.Capsule }) {
            Row({ space: OrcaSpacing.XS }) {
              SymbolGlyph($r('sys.symbol.arrow_clockwise'))
                .fontSize(OrcaIconSize.XS)
                .fontColor([$r('app.color.orca_foreground')])
              Text(t('terminal.pane.reload'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            }
            .alignItems(VerticalAlign.Center)
          }
          .height(34)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
          .backgroundColor($r('app.color.orca_composer_control'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .responseRegion({ x: 0, y: -5, width: '100%', height: OrcaTouch.ICON_BUTTON })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_composer_control')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.onHapticTap();
            this.recoverBanner = '';
            this.primaryController.reloadSurface();
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .margin({ left: 10, right: 10, top: OrcaSpacing.XSM, bottom: OrcaSpacing.XS })
        .borderRadius(OrcaRadius.SURFACE)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_floating_border') })
        .shadow(OrcaShadow.HAIRLINE)
        .alignItems(VerticalAlign.Center)
        .transition(BANNER_TRANSITION)
      }

      Flex({
        direction: terminalPaneDirection(
          { width: this.paneWidth, height: this.paneHeight },
          this.splitLayout
        ) === 'row'
          ? FlexDirection.Row
          : FlexDirection.Column
      }) {
        Stack({ alignContent: Alignment.BottomEnd }) {
          if (this.client && this.commands) {
            ForEach([this.surfaceKey()], (_key: string) => {
              TerminalSurfaceView({
                client: this.client as DirectTransport,
                hostId: this.hostId,
                handle: this.handle,
                fontSize: this.fontSize,
                fontFamily: this.fontFamily,
                lineHeight: this.lineHeight,
                fontWeight: this.fontWeight,
                isDark: this.isDark,
                terminalTheme: this.terminalTheme,
                keyboardVisible: this.keyboardVisible,
                commands: this.commands as SessionCommandService,
                surfaceController: this.primaryController,
                onMode: this.onMode,
                onModesChange: (modes: TerminalModesState) => {
                  this.terminalModes = modes;
                },
                onFontSizeChange: this.onFontSizeChange,
                onSubscriber: this.onSubscriber,
                onError: this.onError,
                onKeyboard: () => this.requestKeyboard(),
                onSelectionModeChange: (active: boolean) => {
                  this.selecting = active;
                },
                onCopyText: this.onCopyText,
                onOpenLink: this.onOpenLink,
                onStreamStateChange: (state: TerminalStreamState) => {
                  this.streamState = state;
                  if (state === 'live') {
                    this.recoverBanner = '';
                  }
                },
                onRenderRecover: (attempt: number) => {
                  const params: I18nParams = {};
                  params['attempt'] = attempt;
                  this.recoverBanner = t('terminal.pane.recoveringRenderer', params);
                }
              })
                .width('100%')
                .height('100%')
            }, (key: string) => key)
          }

          if (this.streamState === 'opening') {
            Column() {
              OrcaLoadingBanner({
                message: t('terminal.pane.connecting'),
                compact: true,
                inline: true
              })
            }
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
            .margin({ right: OrcaSpacing.MD, bottom: OrcaSpacing.MD })
            .borderRadius(OrcaRadius.SURFACE)
            .backgroundColor($r('app.color.orca_card'))
            .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
            .border({ width: 0.5, color: $r('app.color.orca_floating_border') })
            .shadow(OrcaShadow.HAIRLINE)
            .transition(CONTROL_SWAP_TRANSITION)
          }
        }
        .layoutWeight(1)
        .width('100%')
        .height('100%')

        if (this.splitSession && this.splitSession.terminal) {
          Column() {
            Row({ space: OrcaSpacing.SM }) {
              Button({ type: ButtonType.Capsule }) {
                Row({ space: OrcaSpacing.XSM }) {
                  SymbolGlyph($r('sys.symbol.arrow_up_right'))
                    .fontSize(OrcaIconSize.XS)
                    .fontColor([$r('app.color.orca_muted')])
                  Text(this.splitSession.title)
                    .fontSize($r('app.float.orca_meta_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                    .maxLines(1)
                    .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(VerticalAlign.Center)
              }
              .height(34)
              .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
              .backgroundColor($r('app.color.orca_composer_control'))
              .border({ width: 0.5, color: $r('app.color.orca_border') })
              .responseRegion({ x: 0, y: -5, width: '100%', height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .stateStyles({
                normal: { .backgroundColor($r('app.color.orca_composer_control')) },
                pressed: { .backgroundColor($r('app.color.orca_pressed')) }
              })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .hoverEffect(HoverEffect.Highlight)
              .onClick(() => {
                systemKits.haptics.impact('light');
                if (this.splitSession) {
                  this.onSwapSplitSession(this.splitSession);
                }
              })
              Blank()
              OrcaIconButton({
                symbol: $r('sys.symbol.xmark'),
                iconSize: OrcaIconSize.MD,
                buttonSize: 36,
                a11yLabel: t('terminal.pane.closeSplit'),
                onTap: () => {
                  this.onCloseSplit();
                }
              })
            }
            .width('100%')
            .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
            .backgroundColor($r('app.color.orca_surface_raised'))
            .border({ width: { top: 0.5, bottom: 0.5 }, color: $r('app.color.orca_separator') })
            .alignItems(VerticalAlign.Center)

            if (this.client && this.commands) {
              ForEach([this.splitSurfaceKey()], (_key: string) => {
                TerminalSurfaceView({
                  client: this.client as DirectTransport,
                  hostId: this.hostId,
                  handle: this.splitSession?.terminal ?? '',
                  fontSize: this.fontSize,
                  fontFamily: this.fontFamily,
                  lineHeight: this.lineHeight,
                  fontWeight: this.fontWeight,
                  isDark: this.isDark,
                  terminalTheme: this.splitSession?.terminalTheme,
                  keyboardVisible: this.keyboardVisible,
                  commands: this.commands as SessionCommandService,
                  surfaceController: this.splitController,
                  onFontSizeChange: this.onFontSizeChange,
                  onCopyText: this.onCopyText,
                  onOpenLink: this.onOpenLink,
                  onError: this.onError
                })
                  .layoutWeight(1)
                  .width('100%')
              }, (key: string) => key)
            }
          }
          .layoutWeight(1)
          .width('100%')
          .height('100%')
        }
      }
      .layoutWeight(1)
      .width('100%')
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const w = Number(newArea.width);
        const h = Number(newArea.height);
        if (w > 0) {
          this.paneWidth = w;
        }
        if (h > 0) {
          this.paneHeight = h;
        }
      })

      if (this.showKeyDock) {
        TerminalKeyDock({
          hostId: this.hostId,
          terminalHandle: this.handle,
          agentId: this.agentId,
          smartKeys: this.smartKeys,
          showSmartRail: this.showSmartRail,
          hiddenKeys: this.hiddenKeys,
          customKeys: this.customKeys,
          breakpoint: this.currentBreakpoint(),
          sending: this.sending,
          selecting: this.selecting,
          isDark: this.isDark,
          maxDrawerHeight: this.drawerMaxHeight(),
          composerId: this.composerId,
          keyboardTrigger: this.keyboardTrigger,
          onSendText: this.onSendText,
          onSendSequence: (bytes: string) => {
            const encoded = encodeTerminalKeyForModes(bytes, this.terminalModes, this.hostPlatform || undefined);
            this.onSendSequence(encoded);
          },
          onPressSmartKey: this.onPressSmartKey,
          onAddCustomKey: this.onAddCustomKey,
          onRemoveCustomKey: this.onRemoveCustomKey,
          onSelectAll: () => this.primaryController.selectAll(),
          onCancelSelect: () => {
            this.selecting = false;
            this.primaryController.cancelSelect();
          },
          onScrollToBottom: () => this.primaryController.scrollToBottom(),
          onMoreToggle: this.onMoreKeysToggle,
          onKeyboardVisibleChange: (visible: boolean) => {
            this.keyboardVisible = visible;
          },
          canAcceptText: () => (this.client && this.commands ? this.commands.canAdmit(this.client) : true),
          onHapticTap: this.onHapticTap,
          onError: this.onError
        })
      }
    }
    .width('100%')
    .onAreaChange((_oldArea: Area, area: Area) => {
      const h = Number(area.height);
      if (h > 0) {
        this.availableHeight = h;
      }
    })
    .height('100%')
  }
}

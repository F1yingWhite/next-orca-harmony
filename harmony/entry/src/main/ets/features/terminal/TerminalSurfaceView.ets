import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { SessionCommandService } from '../../application/session-command-service';
import {
  DEFAULT_PREDICTIVE_ECHO_MODE,
  DEFAULT_PREDICTIVE_ECHO_STYLE,
  PredictiveEchoMode,
  PredictiveEchoStyle,
  TerminalPredictiveEchoSettings,
  terminalPredictiveEchoStore
} from '../../application/terminal-predictive-echo-store';
import { TerminalStreamState } from '../../application/terminal-session-service';
import {
  TerminalModesState,
  TerminalSurfaceOrchestrator,
  TerminalSurfacePropsSnapshot
} from '../../application/terminal-surface-controller';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { DirectTransport } from '../../transport/direct-transport';
import {
  TerminalDocumentBridge,
  TerminalSurfaceController
} from './terminal-bridge';

export { TerminalModesState };

let cachedPredictiveEchoScript: string | null = null;

function loadPredictiveEchoScriptSync(context: common.Context | undefined): string | null {
  if (cachedPredictiveEchoScript !== null) {
    return cachedPredictiveEchoScript;
  }
  if (!context) {
    return null;
  }
  try {
    const bytes = context.resourceManager.getRawFileContentSync('predictive-echo.js');
    cachedPredictiveEchoScript = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    return cachedPredictiveEchoScript;
  } catch {
    return null;
  }
}

class TerminalWebViewportModifier implements AttributeModifier<WebAttribute> {
  applyNormalAttribute(instance: WebAttribute): void {
    if (!getWindowMetrics().is2in1) {
      // Keep canIUse in its own if-condition so SyscapChecker suppresses the 2in1 warning.
      if (canIUse('SystemCapability.Web.Webview.Core')) {
        instance.metaViewport(true);
      }
    }
  }
}

@ComponentV2
export struct TerminalSurfaceView {
  @Param client: DirectTransport | undefined = undefined;
  @Param hostId: string = '';
  @Param handle: string = '';
  @Param fontSize: number = 13;
  @Param fontFamily: string = 'system';
  @Param lineHeight: number = 1.0;
  @Param fontWeight: number = 400;
  @Param isDark: boolean = true;
  @Param terminalTheme: Record<string, Object> | undefined = undefined;
  @Param keyboardVisible: boolean = false;
  @Param commands: SessionCommandService | undefined = undefined;
  @Param surfaceController: TerminalSurfaceController | undefined = undefined;
  @Event onMode: (mode: string) => void = () => {};
  @Event onModesChange: (modes: TerminalModesState) => void = () => {};
  @Event onFontSizeChange: (fontSize: number) => void = () => {};
  @Event onSubscriber: (id: string, cols: number, rows: number) => void = () => {};
  @Event onError: (message: string) => void = () => {};
  @Event onKeyboard: () => void = () => {};
  @Event onSelectionModeChange: (selecting: boolean) => void = () => {};
  @Event onCopyText: (text: string) => void = () => {};
  @Event onOpenLink: (url: string) => void = () => {};
  @Event onStreamStateChange: (state: TerminalStreamState) => void = () => {};
  @Event onRenderRecover: (attempt: number) => void = () => {};

  @Computed
  private get appForeground(): boolean {
    return getWindowMetrics().appForeground;
  }

  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: TerminalDocumentBridge = new TerminalDocumentBridge();
  private readonly webViewportModifier: TerminalWebViewportModifier = new TerminalWebViewportModifier();
  private alive: boolean = false;
  private hostContext: common.Context | undefined = undefined;
  private predictiveEchoMode: PredictiveEchoMode = DEFAULT_PREDICTIVE_ECHO_MODE;
  private predictiveEchoStyle: PredictiveEchoStyle = DEFAULT_PREDICTIVE_ECHO_STYLE;
  private unsubPredictiveEchoSettings: (() => void) | null = null;
  private orchestrator: TerminalSurfaceOrchestrator = new TerminalSurfaceOrchestrator(
    (): TerminalSurfacePropsSnapshot => ({
      client: this.client,
      commands: this.commands,
      hostId: this.hostId,
      handle: this.handle,
      fontSize: this.fontSize,
      fontFamily: this.fontFamily,
      lineHeight: this.lineHeight,
      fontWeight: this.fontWeight,
      isDark: this.isDark,
      terminalTheme: this.terminalTheme,
      keyboardVisible: this.keyboardVisible,
      appForeground: this.appForeground,
      predictiveEchoMode: this.predictiveEchoMode,
      predictiveEchoStyle: this.predictiveEchoStyle
    }),
    {
      runJavaScript: async (script: string): Promise<void> => {
        await this.controller.runJavaScript(script);
      },
      reloadUrl: (): void => {
        this.controller.loadUrl($rawfile('terminal.html'));
      },
      loadPredictiveEchoScript: (): string | null => {
        return loadPredictiveEchoScriptSync(this.hostContext);
      },
      copyToClipboard: (text: string, cancelSelection: boolean, onCopied: () => void): void => {
        this.copyToClipboard(text, cancelSelection, onCopied);
      },
      onMode: (mode: string): void => this.onMode(mode),
      onModesChange: (modes: TerminalModesState): void => this.onModesChange(modes),
      onFontSizeChange: (fontSize: number): void => this.onFontSizeChange(fontSize),
      onSubscriber: (id: string, cols: number, rows: number): void => this.onSubscriber(id, cols, rows),
      onError: (message: string): void => this.onError(message),
      onKeyboard: (): void => this.onKeyboard(),
      onSelectionModeChange: (selecting: boolean): void => this.onSelectionModeChange(selecting),
      onOpenLink: (url: string): void => this.onOpenLink(url),
      onStreamStateChange: (state: TerminalStreamState): void => this.onStreamStateChange(state),
      onRenderRecover: (attempt: number): void => this.onRenderRecover(attempt)
    }
  );

  aboutToAppear(): void {
    this.alive = true;
    try {
      this.hostContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      this.hostContext = undefined;
    }
    const echoSettings = terminalPredictiveEchoStore.ensureLoaded(this.hostContext);
    this.predictiveEchoMode = echoSettings.mode;
    this.predictiveEchoStyle = echoSettings.style;
    this.unsubPredictiveEchoSettings = terminalPredictiveEchoStore.subscribe(
      (next: TerminalPredictiveEchoSettings) => {
        this.predictiveEchoMode = next.mode;
        this.predictiveEchoStyle = next.style;
        this.orchestrator.setPredictiveEcho(next.mode, next.style);
      }
    );
    this.bridge.receive = (message: string) => this.orchestrator.receive(message);
    this.orchestrator.mount();
    this.surfaceController?.attach({
      scrollToBottom: () => this.orchestrator.scrollToBottom(),
      selectAll: () => this.orchestrator.selectAll(),
      cancelSelect: () => this.orchestrator.cancelSelect(),
      clearBuffer: () => this.orchestrator.clearBuffer(),
      resetZoom: () => this.orchestrator.resetZoom(),
      reloadSurface: () => this.orchestrator.reloadSurface(),
      setInteractionActive: (active: boolean) => this.orchestrator.setInteractionActive(active),
      setPredictiveEcho: (mode: PredictiveEchoMode, style: PredictiveEchoStyle) => {
        this.orchestrator.setPredictiveEcho(mode, style);
      },
      notifyPredictiveInput: (data: string, seq?: number) => {
        this.orchestrator.notifyPredictiveInput(data, seq);
      },
      notifyPredictiveAck: (seq: number) => {
        this.orchestrator.notifyPredictiveAck(seq);
      },
      resetPredictiveEcho: () => this.orchestrator.resetPredictiveEcho()
    });
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (this.unsubPredictiveEchoSettings) {
      this.unsubPredictiveEchoSettings();
      this.unsubPredictiveEchoSettings = null;
    }
    this.bridge.receive = () => {};
    this.surfaceController?.detach();
    this.orchestrator.unmount();
  }

  @Monitor('fontSize', 'fontFamily', 'lineHeight', 'fontWeight')
  onFontPropsChanged(): void {
    this.orchestrator.onFontPropsChanged();
  }

  @Monitor('isDark', 'terminalTheme')
  onThemePropsChanged(): void {
    this.orchestrator.onThemePropsChanged();
  }

  @Monitor('keyboardVisible')
  onKeyboardVisibleChanged(): void {
    this.orchestrator.onKeyboardVisibleChanged();
  }

  @Monitor('appForeground')
  onForegroundChanged(): void {
    this.orchestrator.onForegroundChanged();
  }

  private copyToClipboard(text: string, cancelSelection: boolean, onCopied: () => void): void {
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
      .then(() => {
        if (!this.alive) {
          return;
        }
        this.onCopyText(text);
        if (cancelSelection) {
          onCopied();
        }
      })
      .catch((error: Error) => {
        if (this.alive) {
          this.onError(error.message);
        }
      });
  }

  build() {
    Web({ src: $rawfile('terminal.html'), controller: this.controller })
      .attributeModifier(this.webViewportModifier)
      .javaScriptAccess(true)
      .blockNetwork(true)
      .domStorageAccess(false)
      .backgroundColor(this.isDark ? $r('app.color.orca_terminal') : $r('app.color.orca_panel'))
      .javaScriptProxy({
        object: this.bridge,
        name: 'ReactNativeWebView',
        methodList: ['postMessage'],
        controller: this.controller
      })
      .onLoadIntercept((event) => {
        const address = event?.data.getRequestUrl() ?? '';
        return !address.startsWith('resource://rawfile/terminal.html');
      })
      .onRenderExited(() => {
        this.orchestrator.recoverWebView(true);
      })
      .onErrorReceive(() => {
        this.orchestrator.recoverWebView(true);
      })
      .onRenderProcessNotResponding(() => {
        this.orchestrator.recoverWebView(true);
      })
      .width('100%')
      .height('100%')
  }
}

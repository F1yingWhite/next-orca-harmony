import { I18nParams, t } from '../i18n/harmony-i18n';
import {
  countTerminalGestureInputSequences,
  isGestureMouseTrackingMode,
  pinchedTerminalTextScale,
  reduceTerminalFrameHeightRefit,
  TERMINAL_GESTURE_INPUT_BUCKET_CAPACITY,
  TERMINAL_GESTURE_INPUT_REFILL_PER_SECOND,
  terminalFontPxForScale,
  TerminalFrameHeightRefitState,
  terminalGrid,
  terminalHostSettingsRead,
  terminalTextScaleForPx
} from '../mobile/orca-mobile';
import { DirectTransport } from '../transport/direct-transport';
import { SessionCommandService } from './session-command-service';
import { registerTerminalPredictiveObserver } from './terminal-input-sender';
import {
  DEFAULT_PREDICTIVE_ECHO_MODE,
  DEFAULT_PREDICTIVE_ECHO_STYLE,
  PredictiveEchoMode,
  PredictiveEchoStyle
} from './terminal-predictive-echo-store';
import { TerminalSessionService, TerminalStreamState } from './terminal-session-service';
import {
  TerminalPendingMessageQueue,
  TerminalWriteCoalescer
} from './terminal-write-coalescer';

const MAX_RENDER_RECOVERY_ATTEMPTS = 4;
const MAX_STREAM_RECOVERY_ATTEMPTS = 3;
const WEB_READY_WATCHDOG_MS = 15000;
const INITIAL_FIT_DEBOUNCE_MS = 60;
const VIEWPORT_REFIT_DEBOUNCE_MS = 150;
const WEBVIEW_INPUT_GESTURE_DEADLINE_MS = 400;

export interface TerminalModesState {
  altScreen: boolean;
  mouseTrackingMode: string;
  kittyKeyboardFlags: number;
  applicationCursorKeysMode: boolean;
  modifyOtherKeys: number;
}

export interface TerminalSurfaceCellBox {
  cellWidth: number;
  cellHeight: number;
  fontScale: number;
}

export interface TerminalSurfaceBridgeEvent {
  type: string;
  cellBox?: TerminalSurfaceCellBox;
  width?: number;
  height?: number;
  text?: string;
  bytes?: string;
  url?: string;
  enabled?: boolean;
  fatal?: boolean;
  message?: string;
  ackId?: number;
  click?: boolean;
  altScreen?: boolean;
  mouseTrackingMode?: string;
  kittyKeyboardFlags?: number;
  applicationCursorKeysMode?: boolean;
  modifyOtherKeys?: number;
  fontScale?: number;
}

export interface TerminalSurfacePropsSnapshot {
  client?: DirectTransport;
  commands?: SessionCommandService;
  hostId: string;
  handle: string;
  fontSize: number;
  fontFamily: string;
  lineHeight: number;
  fontWeight: number;
  isDark: boolean;
  terminalTheme?: Record<string, Object>;
  keyboardVisible: boolean;
  appForeground: boolean;
  predictiveEchoMode?: PredictiveEchoMode;
  predictiveEchoStyle?: PredictiveEchoStyle;
}

export interface TerminalSurfaceHostCallbacks {
  runJavaScript: (script: string) => Promise<void>;
  reloadUrl: () => void;
  copyToClipboard: (text: string, cancelSelection: boolean, onCopied: () => void) => void;
  onMode: (mode: string) => void;
  onModesChange: (modes: TerminalModesState) => void;
  onFontSizeChange: (fontSize: number) => void;
  onSubscriber: (id: string, cols: number, rows: number) => void;
  onError: (message: string) => void;
  onKeyboard: () => void;
  onSelectionModeChange: (selecting: boolean) => void;
  onOpenLink: (url: string) => void;
  onStreamStateChange: (state: TerminalStreamState) => void;
  onRenderRecover: (attempt: number) => void;
}

function normalizeTerminalFontId(fontFamily: string): string {
  const normalized = fontFamily.trim().toLowerCase();
  if (
    normalized === 'system' ||
    normalized === 'menlo' ||
    normalized === 'courier-new' ||
    normalized === 'jetbrains-mono' ||
    normalized === 'fira-code' ||
    normalized === 'geist-mono'
  ) {
    return normalized;
  }
  return 'system';
}

export function buildTerminalFontStylePayload(
  fontFamily: string,
  lineHeight: number,
  fontWeight: number
): Record<string, Object> {
  const safeLineHeight = lineHeight >= 1.25 ? 1.3 : lineHeight >= 1.1 ? 1.15 : 1.0;
  const safeWeight = fontWeight >= 450 ? 500 : fontWeight <= 350 ? 300 : 400;
  const payload: Record<string, Object> = {
    'font': normalizeTerminalFontId(fontFamily),
    'lineHeight': safeLineHeight,
    'weight': safeWeight
  };
  return payload;
}

export interface TerminalHostSettingsSnapshot {
  scrollbackRows: number;
  wordSeparator: string;
  scrollOnUserInput: boolean;
}

export function buildTerminalChromePayload(isDark: boolean): Record<string, Object> {
  if (isDark) {
    const darkChrome: Record<string, Object> = {
      'surface': '#1e1e22',
      'text': '#f0f0f0',
      'line': '#323238',
      'pressed': 'rgba(255,255,255,0.12)',
      'accent': '#3b82f6'
    };
    return darkChrome;
  }
  const lightChrome: Record<string, Object> = {
    'surface': '#ffffff',
    'text': '#171717',
    'line': '#e5e7eb',
    'pressed': 'rgba(0,0,0,0.06)',
    'accent': '#2563eb'
  };
  return lightChrome;
}

export function buildTerminalThemePayload(
  isDark: boolean,
  customTheme?: Record<string, Object>
): Record<string, Object> {
  if (customTheme) {
    const wrapped: Record<string, Object> = {};
    const existingTheme = customTheme['theme'];
    if (existingTheme && typeof existingTheme === 'object') {
      wrapped['mode'] = typeof customTheme['mode'] === 'string'
        ? customTheme['mode']
        : (isDark ? 'dark' : 'light');
      wrapped['theme'] = existingTheme;
      if (customTheme['minimumContrastRatio'] !== undefined) {
        wrapped['minimumContrastRatio'] = customTheme['minimumContrastRatio'];
      }
      return wrapped;
    }
    wrapped['mode'] = isDark ? 'dark' : 'light';
    wrapped['theme'] = customTheme;
    return wrapped;
  }

  if (isDark) {
    const darkColors: Record<string, Object> = {
      'background': '#1a1b26',
      'foreground': '#f0f0f0',
      'cursor': '#e5e5e5',
      'cursorAccent': '#1a1b26',
      'selectionBackground': '#33467c'
    };
    const darkPayload: Record<string, Object> = {
      'mode': 'dark',
      'theme': darkColors
    };
    return darkPayload;
  }

  const lightColors: Record<string, Object> = {
    'background': '#fafafa',
    'foreground': '#171717',
    'cursor': '#171717',
    'cursorAccent': '#fafafa',
    'selectionBackground': '#cbd5e1'
  };
  const lightPayload: Record<string, Object> = {
    'mode': 'light',
    'theme': lightColors
  };
  return lightPayload;
}

export function parseTerminalBridgePayload(raw: string): TerminalSurfaceBridgeEvent | null {
  let parsed: Record<string, Object>;
  try {
    parsed = JSON.parse(raw) as Record<string, Object>;
  } catch {
    return null;
  }
  const eventType = parsed['type'];
  if (typeof eventType !== 'string' || !eventType) {
    return null;
  }
  const event: TerminalSurfaceBridgeEvent = { type: eventType };
  const rawBox = parsed['cellBox'] as Record<string, Object> | undefined;
  if (rawBox && typeof rawBox === 'object') {
    const cw = Number(rawBox['cellWidth']);
    const ch = Number(rawBox['cellHeight']);
    const fs = Number(rawBox['fontScale']);
    if (cw > 0 && ch > 0) {
      event.cellBox = {
        cellWidth: cw,
        cellHeight: ch,
        fontScale: fs > 0 ? fs : 1
      };
    }
  }
  if (typeof parsed['width'] === 'number') {
    event.width = parsed['width'] as number;
  }
  if (typeof parsed['height'] === 'number') {
    event.height = parsed['height'] as number;
  }
  if (typeof parsed['text'] === 'string') {
    event.text = parsed['text'] as string;
  }
  if (typeof parsed['bytes'] === 'string') {
    event.bytes = parsed['bytes'] as string;
  }
  if (typeof parsed['url'] === 'string') {
    event.url = parsed['url'] as string;
  }
  if (typeof parsed['enabled'] === 'boolean') {
    event.enabled = parsed['enabled'] as boolean;
  }
  if (typeof parsed['fatal'] === 'boolean') {
    event.fatal = parsed['fatal'] as boolean;
  }
  if (typeof parsed['message'] === 'string') {
    event.message = parsed['message'] as string;
  }
  if (typeof parsed['ackId'] === 'number') {
    event.ackId = parsed['ackId'] as number;
  }
  if (parsed['click'] === true) {
    event.click = true;
  }
  if (typeof parsed['altScreen'] === 'boolean') {
    event.altScreen = parsed['altScreen'] as boolean;
  }
  if (typeof parsed['mouseTrackingMode'] === 'string') {
    event.mouseTrackingMode = parsed['mouseTrackingMode'] as string;
  }
  if (typeof parsed['kittyKeyboardFlags'] === 'number') {
    event.kittyKeyboardFlags = parsed['kittyKeyboardFlags'] as number;
  }
  if (typeof parsed['applicationCursorKeysMode'] === 'boolean') {
    event.applicationCursorKeysMode = parsed['applicationCursorKeysMode'] as boolean;
  }
  if (typeof parsed['modifyOtherKeys'] === 'number') {
    event.modifyOtherKeys = parsed['modifyOtherKeys'] as number;
  }
  if (typeof parsed['fontScale'] === 'number') {
    event.fontScale = parsed['fontScale'] as number;
  }
  return event;
}

/**
 * Pure session/bridge orchestrator for a Web-based terminal surface.
 */
export class TerminalSurfaceOrchestrator {
  private readonly callbacks: TerminalSurfaceHostCallbacks;
  private readonly getProps: () => TerminalSurfacePropsSnapshot;
  private readonly stream: TerminalSessionService = new TerminalSessionService();
  private readonly pendingQueue: TerminalPendingMessageQueue = new TerminalPendingMessageQueue();
  private readonly writeCoalescer: TerminalWriteCoalescer;

  private live: boolean = false;
  private webReady: boolean = false;
  private epoch: number = 0;
  private messageSeq: number = 0;
  private frameWidth: number = 0;
  private frameHeight: number = 0;
  private cellWidth: number = 0;
  private cellHeight: number = 0;
  private measuredScale: number = 1;
  private streamStarted: boolean = false;
  private refitState: TerminalFrameHeightRefitState = {
    frameHeight: 0,
    keyboardVisible: false,
    pending: false
  };
  private fitTimer: number = -1;
  private recoverTimer: number = -1;
  private streamRecoverTimer: number = -1;
  private streamRecoverAttempts: number = 0;
  private webReadyWatchdogTimer: number = -1;
  private recoverAttempts: number = 0;
  private pending: Promise<void> = Promise.resolve();
  private unsubConnection: (() => void) | null = null;
  private altScreen: boolean = false;
  private mouseTrackingMode: string = 'none';
  private kittyKeyboardFlags: number = 0;
  private applicationCursorKeysMode: boolean = false;
  private modifyOtherKeys: number = 0;
  private gestureTokens: number = TERMINAL_GESTURE_INPUT_BUCKET_CAPACITY;
  private gestureLastRefillMs: number = 0;
  private predictiveEchoMode: PredictiveEchoMode = DEFAULT_PREDICTIVE_ECHO_MODE;
  private predictiveEchoStyle: PredictiveEchoStyle = DEFAULT_PREDICTIVE_ECHO_STYLE;
  private predictiveDirty: boolean = false;
  private unsubPredictiveInput: (() => void) | null = null;
  private hostSettings: TerminalHostSettingsSnapshot | null = null;
  private hostSettingsLoadedForHost: string = '';
  private hostSettingsRequestGen: number = 0;

  constructor(
    getProps: () => TerminalSurfacePropsSnapshot,
    callbacks: TerminalSurfaceHostCallbacks
  ) {
    this.getProps = getProps;
    this.callbacks = callbacks;
    this.writeCoalescer = new TerminalWriteCoalescer(
      (data: string, ackId: number) => {
        const cmd: Record<string, Object> = { 'type': 'write', 'data': data };
        if (ackId > 0) {
          cmd['ackId'] = ackId;
        }
        this.sendFrame(cmd);
      }
    );
  }

  mount(): void {
    const props = this.getProps();
    this.live = true;
    this.predictiveEchoMode = props.predictiveEchoMode ?? DEFAULT_PREDICTIVE_ECHO_MODE;
    this.predictiveEchoStyle = props.predictiveEchoStyle ?? DEFAULT_PREDICTIVE_ECHO_STYLE;
    this.predictiveDirty = false;
    this.unsubPredictiveInput = registerTerminalPredictiveObserver(props.handle, {
      onPredictiveInput: (data: string, seq: number) => {
        this.notifyPredictiveInput(data, seq);
      },
      onPredictiveAck: (seq: number) => {
        this.notifyPredictiveAck(seq);
      },
      onPredictiveReset: () => {
        this.resetPredictiveEcho();
      }
    });
    this.stream.onMode = this.callbacks.onMode;
    this.stream.onSubscriber = this.callbacks.onSubscriber;
    this.stream.onFrame = (command: Record<string, Object>) => {
      const type = command['type'];
      if (type === 'init' || type === 'clear') {
        this.writeCoalescer.clear();
      } else if (type === 'resize' || type === 'reflow') {
        this.writeCoalescer.flushNow();
      }
      this.sendFrame(command);
    };
    this.stream.onOutput = (chunk: string, onParsed?: () => void) => {
      this.writeCoalescer.write(chunk, onParsed);
    };
    this.stream.onStateChange = (state: TerminalStreamState) => {
      if (state === 'live') {
        this.streamRecoverAttempts = 0;
      }
      if (this.live) {
        this.callbacks.onStreamStateChange(state);
      }
    };
    this.stream.onRecoverRequested = (reason: string) => {
      const currentProps = this.getProps();
      if (!this.live || !currentProps.client || !currentProps.client.isAuthenticated()) {
        return;
      }
      if (this.streamRecoverAttempts >= MAX_STREAM_RECOVERY_ATTEMPTS) {
        this.callbacks.onError(reason === 'ended' ? t('application.terminal.streamEnded') : reason);
        return;
      }
      this.streamRecoverAttempts += 1;
      const delay = 400 * this.streamRecoverAttempts;
      clearTimeout(this.streamRecoverTimer);
      this.streamRecoverTimer = setTimeout(() => {
        const latestProps = this.getProps();
        if (!this.live || !latestProps.client || !latestProps.client.isAuthenticated()) {
          return;
        }
        this.streamStarted = false;
        this.scheduleFit(false, true);
      }, delay);
    };
    this.stream.onError = (message: string) => {
      if (this.live) {
        this.callbacks.onError(message);
      }
    };
    if (props.client) {
      this.unsubConnection = props.client.addConnectionListener((connected: boolean) => {
        if (!this.live) {
          return;
        }
        const latestProps = this.getProps();
        if (connected) {
          this.refreshHostSettings(true);
          if (!this.streamStarted || !this.stream.isOpen()) {
            this.streamStarted = false;
            this.scheduleFit(false, true);
          }
        } else {
          this.resetPredictiveEcho();
          latestProps.commands?.cancelTerminal(latestProps.handle);
        }
      });
      if (props.client.isAuthenticated()) {
        this.refreshHostSettings(false);
      }
    }
    this.armWebReadyWatchdog();
  }

  onClientPropsChanged(): void {
    if (!this.live) {
      return;
    }
    const props = this.getProps();
    if (this.hostSettingsLoadedForHost !== props.hostId) {
      this.hostSettings = null;
      this.hostSettingsLoadedForHost = '';
    }
    if (props.client && props.client.isAuthenticated()) {
      this.refreshHostSettings(false);
    }
  }

  private refreshHostSettings(force: boolean): void {
    const props = this.getProps();
    if (!this.live || !props.client || !props.client.isAuthenticated()) {
      return;
    }
    const hostKey = props.hostId || '__default__';
    if (!force && this.hostSettingsLoadedForHost === hostKey && this.hostSettings !== null) {
      return;
    }
    const gen = ++this.hostSettingsRequestGen;
    void props.client.request('settings.get').then((reply) => {
      if (!this.live || gen !== this.hostSettingsRequestGen) {
        return;
      }
      const interpreted = terminalHostSettingsRead.interpret(reply as Object);
      if (!interpreted.accepted || !interpreted.value) {
        return;
      }
      this.hostSettings = {
        scrollbackRows: interpreted.value.scrollbackRows,
        wordSeparator: interpreted.value.wordSeparator,
        scrollOnUserInput: interpreted.value.scrollOnUserInput
      };
      this.hostSettingsLoadedForHost = hostKey;
      if (this.webReady) {
        this.sendHostSettingsFrame(this.hostSettings);
      }
    }).catch(() => {
      // Optional host settings read; terminal uses built-in defaults if unavailable.
    });
  }

  private sendHostSettingsFrame(settings: TerminalHostSettingsSnapshot): void {
    const cmd: Record<string, Object> = {
      'type': 'set-host-settings',
      'scrollbackRows': settings.scrollbackRows,
      'wordSeparator': settings.wordSeparator,
      'scrollOnUserInput': settings.scrollOnUserInput
    };
    this.dispatchFrame(cmd);
  }

  private sendChromeFrame(isDark: boolean): void {
    const chromeCmd: Record<string, Object> = {
      'type': 'set-chrome',
      'chrome': buildTerminalChromePayload(isDark)
    };
    this.dispatchFrame(chromeCmd);
  }

  scrollToBottom(): void {
    const cmd: Record<string, Object> = { 'type': 'scroll-to-bottom' };
    this.sendFrame(cmd);
  }

  selectAll(): void {
    const cmd: Record<string, Object> = { 'type': 'do-select-all' };
    this.sendFrame(cmd);
  }

  cancelSelect(): void {
    const cmd: Record<string, Object> = { 'type': 'cancel-select' };
    this.sendFrame(cmd);
  }

  clearBuffer(): void {
    this.writeCoalescer.clear();
    const cmd: Record<string, Object> = { 'type': 'clear' };
    this.sendFrame(cmd);
  }

  resetZoom(): void {
    const cmd: Record<string, Object> = { 'type': 'reset-zoom' };
    this.sendFrame(cmd);
  }

  reloadSurface(): void {
    this.recoverWebView(false);
  }

  setInteractionActive(active: boolean): void {
    if (active) {
      this.writeCoalescer.markInteractive();
    } else {
      this.predictiveDirty = false;
    }
    const cmd: Record<string, Object> = { 'type': 'set-interaction-active', 'active': active };
    this.sendFrame(cmd);
  }

  setPredictiveEcho(mode: PredictiveEchoMode, style: PredictiveEchoStyle): void {
    const changed = this.predictiveEchoMode !== mode || this.predictiveEchoStyle !== style;
    this.predictiveEchoMode = mode;
    this.predictiveEchoStyle = style;
    if (mode === 'off') {
      this.predictiveDirty = false;
    }
    if (!this.live || !this.webReady || !changed) {
      return;
    }
    const cmd: Record<string, Object> = {
      'type': 'set-predictive-echo',
      'mode': mode,
      'style': style
    };
    this.dispatchFrame(cmd);
  }

  notifyPredictiveInput(data: string, seq?: number): void {
    if (
      !this.live ||
      !this.webReady ||
      this.predictiveEchoMode === 'off' ||
      this.altScreen ||
      data.length === 0
    ) {
      return;
    }
    this.predictiveDirty = true;
    const cmd: Record<string, Object> = { 'type': 'predictive-input', 'data': data };
    if (seq !== undefined) {
      cmd['seq'] = seq;
    }
    this.dispatchFrame(cmd);
  }

  notifyPredictiveAck(seq: number): void {
    if (!this.live || !this.webReady || this.predictiveEchoMode === 'off') {
      return;
    }
    const cmd: Record<string, Object> = { 'type': 'predictive-ack', 'seq': seq };
    this.dispatchFrame(cmd);
  }

  resetPredictiveEcho(): void {
    if (!this.predictiveDirty) {
      return;
    }
    this.predictiveDirty = false;
    if (!this.live || !this.webReady || this.predictiveEchoMode === 'off') {
      return;
    }
    const cmd: Record<string, Object> = { 'type': 'predictive-reset' };
    this.dispatchFrame(cmd);
  }

  unmount(): void {
    const props = this.getProps();
    this.live = false;
    this.webReady = false;
    this.predictiveDirty = false;
    clearTimeout(this.fitTimer);
    clearTimeout(this.recoverTimer);
    clearTimeout(this.streamRecoverTimer);
    this.clearWebReadyWatchdog();
    if (this.unsubConnection) {
      this.unsubConnection();
      this.unsubConnection = null;
    }
    if (this.unsubPredictiveInput) {
      this.unsubPredictiveInput();
      this.unsubPredictiveInput = null;
    }
    this.epoch++;
    this.writeCoalescer.clear();
    this.pendingQueue.clear();
    props.commands?.cancelTerminal(props.handle);
    void this.stream.close();
  }

  onFontPropsChanged(): void {
    if (!this.live || !this.webReady) {
      return;
    }
    const props = this.getProps();
    const scale = terminalTextScaleForPx(props.fontSize);
    const scaleCmd: Record<string, Object> = { 'type': 'set-font-scale', 'fontScale': scale };
    this.sendFrame(scaleCmd);
    const styleCmd: Record<string, Object> = {
      'type': 'set-font-style',
      'fontStyle': buildTerminalFontStylePayload(props.fontFamily, props.lineHeight, props.fontWeight)
    };
    this.sendFrame(styleCmd);
    this.scheduleFit(false, false);
  }

  onThemePropsChanged(): void {
    if (!this.live || !this.webReady) {
      return;
    }
    const props = this.getProps();
    const themeCmd: Record<string, Object> = {
      'type': 'set-theme',
      'terminalTheme': buildTerminalThemePayload(props.isDark, props.terminalTheme)
    };
    this.sendFrame(themeCmd);
    const chromeCmd: Record<string, Object> = {
      'type': 'set-chrome',
      'chrome': buildTerminalChromePayload(props.isDark)
    };
    this.sendFrame(chromeCmd);
  }

  onKeyboardVisibleChanged(): void {
    const props = this.getProps();
    const res = reduceTerminalFrameHeightRefit(this.refitState, {
      type: 'keyboard-visibility',
      visible: props.keyboardVisible
    });
    this.refitState = res.state;
    if (!this.live || !this.streamStarted) {
      return;
    }
    if (res.shouldRefit) {
      this.scheduleFit(true, false);
    }
  }

  onForegroundChanged(): void {
    if (!this.live) {
      return;
    }
    const props = this.getProps();
    if (!props.appForeground) {
      this.resetPredictiveEcho();
    }
    if (this.webReady) {
      return;
    }
    if (props.appForeground) {
      this.armWebReadyWatchdog();
    } else {
      this.clearWebReadyWatchdog();
    }
  }

  receive(message: string): void {
    if (!this.live) {
      return;
    }
    const event = parseTerminalBridgePayload(message);
    if (!event) {
      return;
    }
    const props = this.getProps();
    const type = event.type;
    if (type === 'web-ready' || type === 'cell-box') {
      if (event.cellBox) {
        this.cellWidth = event.cellBox.cellWidth;
        this.cellHeight = event.cellBox.cellHeight;
        this.measuredScale = event.cellBox.fontScale;
      }
      if (type === 'web-ready') {
        this.webReady = true;
        this.clearWebReadyWatchdog();
        this.recoverAttempts = 0;
        const echoCmd: Record<string, Object> = {
          'type': 'set-predictive-echo',
          'mode': this.predictiveEchoMode,
          'style': this.predictiveEchoStyle
        };
        this.dispatchFrame(echoCmd);
        const themePayload = buildTerminalThemePayload(props.isDark, props.terminalTheme);
        const fontStylePayload = buildTerminalFontStylePayload(props.fontFamily, props.lineHeight, props.fontWeight);
        this.sendChromeFrame(props.isDark);
        if (!(this.cellWidth > 0 && this.cellHeight > 0)) {
          const measure: Record<string, Object> = {
            'type': 'init',
            'cols': 80,
            'rows': 24,
            'fontScale': terminalTextScaleForPx(props.fontSize),
            'terminalTheme': themePayload,
            'fontStyle': fontStylePayload
          };
          if (this.hostSettings) {
            measure['scrollbackRows'] = this.hostSettings.scrollbackRows;
            measure['wordSeparator'] = this.hostSettings.wordSeparator;
            measure['scrollOnUserInput'] = this.hostSettings.scrollOnUserInput;
          }
          this.dispatchFrame(measure);
        } else {
          const themeCmd: Record<string, Object> = { 'type': 'set-theme', 'terminalTheme': themePayload };
          this.dispatchFrame(themeCmd);
          const styleCmd: Record<string, Object> = { 'type': 'set-font-style', 'fontStyle': fontStylePayload };
          this.dispatchFrame(styleCmd);
        }
        if (this.hostSettings) {
          this.sendHostSettingsFrame(this.hostSettings);
        } else {
          this.refreshHostSettings(false);
        }
        this.enqueueJs(
          `(()=>{const post=()=>window.ReactNativeWebView.postMessage(JSON.stringify({type:'surface-size',width:innerWidth,height:innerHeight}));window.addEventListener('resize',post);post()})();void 0`
        );
        this.pendingQueue.flush((queued: Record<string, Object>) => {
          this.dispatchFrame(queued);
        });
      }
      this.scheduleFit(false, false);
    } else if (type === 'font-scale-changed' && typeof event.fontScale === 'number') {
      const currentScale = terminalTextScaleForPx(props.fontSize);
      const nextScale = pinchedTerminalTextScale(currentScale, event.fontScale);
      const nextPx = terminalFontPxForScale(nextScale);
      if (nextPx !== props.fontSize) {
        this.callbacks.onFontSizeChange(nextPx);
      }
      this.scheduleFit(false, false);
    } else if (type === 'surface-size') {
      if (event.width !== undefined && event.height !== undefined) {
        const prevWidth = this.frameWidth;
        this.frameWidth = event.width;
        this.frameHeight = event.height;
        const heightRes = reduceTerminalFrameHeightRefit(this.refitState, {
          type: 'frame-height',
          height: event.height
        });
        this.refitState = heightRes.state;
        if (!this.streamStarted) {
          this.scheduleFit(false, false);
        } else if (prevWidth > 0 && Math.abs(event.width - prevWidth) < 1) {
          if (heightRes.shouldRefit) {
            this.scheduleFit(true, false);
          }
        } else {
          this.scheduleFit(false, false);
        }
      }
    } else if (type === 'write-parsed' && typeof event.ackId === 'number') {
      this.writeCoalescer.ackParsed(event.ackId);
    } else if (type === 'selection' && typeof event.text === 'string') {
      this.callbacks.copyToClipboard(event.text, true, () => {
        const cmd: Record<string, Object> = { 'type': 'cancel-select' };
        this.sendFrame(cmd);
      });
    } else if (type === 'clipboard-write' && typeof event.text === 'string') {
      this.callbacks.copyToClipboard(event.text, false, () => {});
    } else if (type === 'set-select-mode' && typeof event.enabled === 'boolean') {
      this.callbacks.onSelectionModeChange(event.enabled);
    } else if (type === 'selection-evicted') {
      this.callbacks.onSelectionModeChange(false);
    } else if ((type === 'open-link' || type === 'open-url') && typeof event.url === 'string') {
      this.callbacks.onOpenLink(event.url);
    } else if (type === 'modes') {
      this.altScreen = event.altScreen === true;
      this.mouseTrackingMode = event.mouseTrackingMode ?? 'none';
      this.kittyKeyboardFlags = event.kittyKeyboardFlags ?? 0;
      this.applicationCursorKeysMode = event.applicationCursorKeysMode === true;
      this.modifyOtherKeys = event.modifyOtherKeys ?? 0;
      this.callbacks.onModesChange({
        altScreen: this.altScreen,
        mouseTrackingMode: this.mouseTrackingMode,
        kittyKeyboardFlags: this.kittyKeyboardFlags,
        applicationCursorKeysMode: this.applicationCursorKeysMode,
        modifyOtherKeys: this.modifyOtherKeys
      });
    } else if (type === 'terminal-data' && typeof event.bytes === 'string') {
      if (this.stream.isOpen() && props.client && props.client.isAuthenticated() && props.commands) {
        void props.commands.sendQueryReply(
          props.client,
          props.hostId,
          props.handle,
          event.bytes,
          this.resolvedClientId(props),
          this.stream.isOpen()
        );
      }
    } else if (type === 'terminal-input' && typeof event.bytes === 'string') {
      if (!this.stream.isOpen() || !props.client || !props.client.isAuthenticated() || !props.commands || event.bytes.length === 0) {
        return;
      }
      if (!this.altScreen && !isGestureMouseTrackingMode(this.mouseTrackingMode)) {
        return;
      }
      const sequenceCount = countTerminalGestureInputSequences(event.bytes);
      if (sequenceCount === null) {
        return;
      }
      this.writeCoalescer.markInteractive();
      if (event.click === true) {
        void props.commands.sendTerminalInput(
          props.client,
          props.handle,
          event.bytes,
          this.resolvedClientId(props)
        ).then((outcome) => {
          const latest = this.getProps();
          if (outcome === 'unknown' && this.live && latest.client && latest.client.isAuthenticated()) {
            this.callbacks.onError(t('application.terminal.inputUnconfirmed'));
          }
        }).catch(() => {});
        return;
      }
      if (!this.allowGestureInput(sequenceCount)) {
        return;
      }
      void props.commands.sendTerminalInput(
        props.client,
        props.handle,
        event.bytes,
        this.resolvedClientId(props),
        WEBVIEW_INPUT_GESTURE_DEADLINE_MS
      ).then((outcome) => {
        const latest = this.getProps();
        if (outcome === 'unknown' && this.live && latest.client && latest.client.isAuthenticated()) {
          this.callbacks.onError(t('application.terminal.inputUnconfirmed'));
        }
      }).catch(() => {});
    } else if (type === 'terminal-tap') {
      this.writeCoalescer.markInteractive();
      this.callbacks.onKeyboard();
    } else if (type === 'error' && event.fatal === true) {
      const errParams: I18nParams = {
        'message': event.message ?? t('application.terminal.unknownError')
      };
      this.callbacks.onError(t('application.terminal.renderFailed', errParams));
    }
  }

  recoverWebView(fromRenderCrash: boolean): void {
    if (!this.live) {
      return;
    }
    if (fromRenderCrash) {
      this.recoverAttempts++;
      if (this.recoverAttempts > MAX_RENDER_RECOVERY_ATTEMPTS) {
        this.callbacks.onError(t('application.terminal.renderCrashed'));
        return;
      }
      this.callbacks.onRenderRecover(this.recoverAttempts);
    }
    const props = this.getProps();
    clearTimeout(this.fitTimer);
    clearTimeout(this.recoverTimer);
    clearTimeout(this.streamRecoverTimer);
    this.clearWebReadyWatchdog();
    this.webReady = false;
    this.streamStarted = false;
    this.predictiveDirty = false;
    this.refitState = { frameHeight: this.frameHeight, keyboardVisible: props.keyboardVisible, pending: false };
    this.epoch++;
    this.writeCoalescer.clear();
    this.pendingQueue.clear((droppedAckId: number) => {
      this.writeCoalescer.ackParsed(droppedAckId);
    });
    void this.stream.close();
    const delayMs = fromRenderCrash ? Math.min(1500, 250 * this.recoverAttempts) : 50;
    this.recoverTimer = setTimeout(() => {
      if (!this.live) {
        return;
      }
      try {
        this.armWebReadyWatchdog();
        this.callbacks.reloadUrl();
      } catch (error) {
        this.callbacks.onError((error as Error).message);
      }
    }, delayMs);
  }

  private resolvedClientId(props: TerminalSurfacePropsSnapshot): string {
    return props.commands ? props.commands.getClientId(props.hostId) : '';
  }

  private allowGestureInput(sequenceCount: number): boolean {
    const now = Date.now();
    if (this.gestureLastRefillMs <= 0) {
      this.gestureTokens = TERMINAL_GESTURE_INPUT_BUCKET_CAPACITY;
      this.gestureLastRefillMs = now;
    } else {
      const elapsedSeconds = Math.max(0, now - this.gestureLastRefillMs) / 1000;
      this.gestureTokens = Math.min(
        TERMINAL_GESTURE_INPUT_BUCKET_CAPACITY,
        this.gestureTokens + elapsedSeconds * TERMINAL_GESTURE_INPUT_REFILL_PER_SECOND
      );
      this.gestureLastRefillMs = now;
    }
    if (this.gestureTokens < sequenceCount) {
      return false;
    }
    this.gestureTokens -= sequenceCount;
    return true;
  }

  private clearWebReadyWatchdog(): void {
    if (this.webReadyWatchdogTimer >= 0) {
      clearTimeout(this.webReadyWatchdogTimer);
      this.webReadyWatchdogTimer = -1;
    }
  }

  private armWebReadyWatchdog(): void {
    this.clearWebReadyWatchdog();
    if (!this.getProps().appForeground) {
      return;
    }
    this.webReadyWatchdogTimer = setTimeout(() => {
      this.webReadyWatchdogTimer = -1;
      if (!this.live || this.webReady || !this.getProps().appForeground) {
        return;
      }
      if (this.recoverAttempts < MAX_RENDER_RECOVERY_ATTEMPTS) {
        this.recoverWebView(true);
      } else {
        this.callbacks.onError(t('application.terminal.initTimeout'));
      }
    }, WEB_READY_WATCHDOG_MS);
  }

  private enqueueJs(script: string, reportErrors: boolean = true): void {
    const epoch = this.epoch;
    this.pending = this.pending.then(async () => {
      if (!this.live || epoch !== this.epoch) {
        return;
      }
      await this.callbacks.runJavaScript(script);
    }).catch((error: Error) => {
      if (reportErrors && this.live && epoch === this.epoch) {
        this.callbacks.onError(error.message);
      }
    });
  }

  private dispatchFrame(command: Record<string, Object>): void {
    this.messageSeq++;
    command['id'] = this.messageSeq;
    if (command['type'] === 'init' || command['type'] === 'resize' || command['type'] === 'reflow') {
      const frame: Record<string, Object> = { 'width': this.frameWidth, 'height': this.frameHeight };
      command['frame'] = frame;
    }
    const data = JSON.stringify(command);
    // Both terminal listeners accept object frames. Only writes have a fixed flat payload.
    const payload = command['type'] === 'write' ? data : JSON.stringify(data);
    this.enqueueJs('window.dispatchEvent(new MessageEvent("message",{data:' + payload + '}));void 0');
  }

  private sendFrame(command: Record<string, Object>): void {
    if (!this.webReady) {
      this.pendingQueue.queue(command, (droppedAckId: number) => {
        this.writeCoalescer.ackParsed(droppedAckId);
      });
      return;
    }
    this.dispatchFrame(command);
  }

  private scheduleFit(heightOriginated: boolean = false, immediateOpen: boolean = false): void {
    clearTimeout(this.fitTimer);
    const delayMs = !this.streamStarted
      ? (immediateOpen ? 0 : INITIAL_FIT_DEBOUNCE_MS)
      : VIEWPORT_REFIT_DEBOUNCE_MS;
    this.fitTimer = setTimeout(() => {
      if (
        !this.live ||
        !(this.frameWidth > 0 && this.frameHeight > 0 && this.cellWidth > 0 && this.cellHeight > 0)
      ) {
        return;
      }
      const props = this.getProps();
      if (heightOriginated) {
        const commitRes = reduceTerminalFrameHeightRefit(this.refitState, { type: 'refit-committed' });
        this.refitState = commitRes.state;
        if (!commitRes.shouldRefit) {
          return;
        }
      }
      const scale = terminalTextScaleForPx(props.fontSize);
      const ratio = scale / this.measuredScale;
      const grid = terminalGrid(
        this.cellWidth * ratio,
        this.cellHeight * ratio,
        this.frameWidth,
        this.frameHeight
      );
      if (this.streamStarted) {
        void this.stream.fit(props.handle, grid.cols, grid.rows);
        return;
      }
      if (!props.client || !props.client.isAuthenticated()) {
        return;
      }
      this.streamStarted = true;
      const epoch = ++this.epoch;
      const themePayload = buildTerminalThemePayload(props.isDark, props.terminalTheme);
      const fontStylePayload = buildTerminalFontStylePayload(props.fontFamily, props.lineHeight, props.fontWeight);
      this.stream.open(
        props.client,
        props.handle,
        grid.cols,
        grid.rows,
        scale,
        themePayload,
        fontStylePayload,
        this.recoverAttempts > 0,
        this.resolvedClientId(props)
      ).catch((error: Error) => {
        const latest = this.getProps();
        if (this.live && this.epoch === epoch) {
          this.streamStarted = false;
          if (latest.client && latest.client.isAuthenticated()) {
            this.callbacks.onError(error.message);
          }
        }
      });
    }, delayMs);
  }
}

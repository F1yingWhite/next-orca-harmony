import {
  PredictiveEchoMode,
  PredictiveEchoStyle
} from '../../application/terminal-predictive-echo-store';

export type TerminalThemeMode = 'dark' | 'light';

export interface TerminalFontConfig {
  fontSize: number;
  fontFamily: string;
  lineHeight: number;
  fontWeight: number;
}

export interface TerminalViewportSize {
  cols: number;
  rows: number;
}

export interface TerminalCellBox {
  cellWidth: number;
  cellHeight: number;
  fontScale: number;
}

export interface TerminalBridgeEvent {
  type: string;
  cellBox?: TerminalCellBox;
  width?: number;
  height?: number;
  text?: string;
  bytes?: string;
  url?: string;
  enabled?: boolean;
  fatal?: boolean;
  message?: string;
  pingId?: number;
  ackId?: number;
  click?: boolean;
  altScreen?: boolean;
  mouseTrackingMode?: string;
  kittyKeyboardFlags?: number;
  applicationCursorKeysMode?: boolean;
  modifyOtherKeys?: number;
  fontScale?: number;
}

export class TerminalDocumentBridge {
  receive: (message: string) => void = () => {};

  postMessage(message: string): void {
    this.receive(message);
  }
}

export interface TerminalSurfaceActions {
  scrollToBottom: () => void;
  selectAll: () => void;
  cancelSelect: () => void;
  clearBuffer: () => void;
  resetZoom: () => void;
  reloadSurface: () => void;
  setInteractionActive: (active: boolean) => void;
  setPredictiveEcho?: (mode: PredictiveEchoMode, style: PredictiveEchoStyle) => void;
  notifyPredictiveInput?: (data: string, seq?: number) => void;
  notifyPredictiveAck?: (seq: number) => void;
  resetPredictiveEcho?: () => void;
}

export class TerminalSurfaceController {
  private actions: TerminalSurfaceActions | null = null;

  attach(actions: TerminalSurfaceActions): void {
    this.actions = actions;
  }

  detach(): void {
    this.actions = null;
  }

  scrollToBottom(): void {
    this.actions?.scrollToBottom();
  }

  selectAll(): void {
    this.actions?.selectAll();
  }

  cancelSelect(): void {
    this.actions?.cancelSelect();
  }

  clearBuffer(): void {
    this.actions?.clearBuffer();
  }

  resetZoom(): void {
    this.actions?.resetZoom();
  }

  reloadSurface(): void {
    this.actions?.reloadSurface();
  }

  setInteractionActive(active: boolean): void {
    this.actions?.setInteractionActive(active);
  }

  setPredictiveEcho(mode: PredictiveEchoMode, style: PredictiveEchoStyle): void {
    this.actions?.setPredictiveEcho?.(mode, style);
  }

  notifyPredictiveInput(data: string, seq?: number): void {
    this.actions?.notifyPredictiveInput?.(data, seq);
  }

  notifyPredictiveAck(seq: number): void {
    this.actions?.notifyPredictiveAck?.(seq);
  }

  resetPredictiveEcho(): void {
    this.actions?.resetPredictiveEcho?.();
  }
}

export function defaultTerminalFontConfig(): TerminalFontConfig {
  return {
    fontSize: 13,
    fontFamily: 'system',
    lineHeight: 1.0,
    fontWeight: 400
  };
}

export function normalizeTerminalFontId(fontFamily: string): string {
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

export function buildFontStylePayload(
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

export function parseTerminalBridgeEvent(raw: string): TerminalBridgeEvent | null {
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
  const event: TerminalBridgeEvent = { type: eventType };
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
  if (typeof parsed['pingId'] === 'number') {
    event.pingId = parsed['pingId'] as number;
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

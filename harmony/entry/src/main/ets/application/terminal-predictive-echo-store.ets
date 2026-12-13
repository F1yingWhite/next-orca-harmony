import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export type PredictiveEchoMode = 'off' | 'auto' | 'always';
export type PredictiveEchoStyle = 'underline' | 'dim' | 'none';
export type PredictiveInputKind = 'printable' | 'backspace' | 'cursor-left' | 'cursor-right' | 'boundary';

export interface TerminalPredictiveEchoSettings {
  mode: PredictiveEchoMode;
  style: PredictiveEchoStyle;
}

export type PredictiveEchoSettingsListener = (settings: TerminalPredictiveEchoSettings) => void;

const TERMINAL_PREFS_STORE_NAME = 'orca-harmony-terminal-prefs';
const KEY_PREDICTIVE_ECHO_MODE = 'predictive_echo_mode_v1';
const KEY_PREDICTIVE_ECHO_STYLE = 'predictive_echo_style_v1';

export const DEFAULT_PREDICTIVE_ECHO_MODE: PredictiveEchoMode = 'off';
export const DEFAULT_PREDICTIVE_ECHO_STYLE: PredictiveEchoStyle = 'underline';

export function normalizePredictiveEchoMode(value: Object | undefined): PredictiveEchoMode {
  if (value === 'auto') {
    return 'auto';
  }
  if (value === 'always') {
    return 'always';
  }
  if (value === 'off') {
    return 'off';
  }
  return DEFAULT_PREDICTIVE_ECHO_MODE;
}

export function normalizePredictiveEchoStyle(value: Object | undefined): PredictiveEchoStyle {
  if (value === 'underline') {
    return 'underline';
  }
  if (value === 'dim') {
    return 'dim';
  }
  if (value === 'none') {
    return 'none';
  }
  return DEFAULT_PREDICTIVE_ECHO_STYLE;
}

export function classifyPredictiveInputKind(data: string): PredictiveInputKind {
  if (data.length === 1) {
    const code = data.charCodeAt(0);
    if (code >= 0x20 && code <= 0x7e) {
      return 'printable';
    }
    return code === 0x7f || code === 0x08 ? 'backspace' : 'boundary';
  }
  if (data === '\x1b[D' || data === '\x1bOD') {
    return 'cursor-left';
  }
  if (data === '\x1b[C' || data === '\x1bOC') {
    return 'cursor-right';
  }
  return 'boundary';
}

class TerminalPredictiveEchoStore {
  private prefs: preferences.Preferences | null = null;
  private loaded: boolean = false;
  private mode: PredictiveEchoMode = DEFAULT_PREDICTIVE_ECHO_MODE;
  private style: PredictiveEchoStyle = DEFAULT_PREDICTIVE_ECHO_STYLE;
  private readonly listeners: Set<PredictiveEchoSettingsListener> = new Set();

  ensureLoaded(context: common.Context | undefined): TerminalPredictiveEchoSettings {
    if (!this.loaded && context) {
      try {
        this.prefs = preferences.getPreferencesSync(context, { name: TERMINAL_PREFS_STORE_NAME });
        const rawMode = this.prefs.getSync(KEY_PREDICTIVE_ECHO_MODE, DEFAULT_PREDICTIVE_ECHO_MODE);
        const rawStyle = this.prefs.getSync(KEY_PREDICTIVE_ECHO_STYLE, DEFAULT_PREDICTIVE_ECHO_STYLE);
        this.mode = normalizePredictiveEchoMode(rawMode as Object);
        this.style = normalizePredictiveEchoStyle(rawStyle as Object);
        this.loaded = true;
      } catch {
        this.loaded = true;
      }
    }
    return this.getSettings();
  }

  getSettings(): TerminalPredictiveEchoSettings {
    return {
      mode: this.mode,
      style: this.style
    };
  }

  setMode(mode: PredictiveEchoMode, context?: common.Context): void {
    const normalized = normalizePredictiveEchoMode(mode);
    if (this.mode === normalized && this.loaded) {
      return;
    }
    this.mode = normalized;
    this.persist(context);
    this.emit();
  }

  setStyle(style: PredictiveEchoStyle, context?: common.Context): void {
    const normalized = normalizePredictiveEchoStyle(style);
    if (this.style === normalized && this.loaded) {
      return;
    }
    this.style = normalized;
    this.persist(context);
    this.emit();
  }

  subscribe(listener: PredictiveEchoSettingsListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private persist(context?: common.Context): void {
    try {
      if (!this.prefs && context) {
        this.prefs = preferences.getPreferencesSync(context, { name: TERMINAL_PREFS_STORE_NAME });
      }
      if (this.prefs) {
        this.prefs.putSync(KEY_PREDICTIVE_ECHO_MODE, this.mode);
        this.prefs.putSync(KEY_PREDICTIVE_ECHO_STYLE, this.style);
        this.prefs.flush().catch(() => {});
      }
      this.loaded = true;
    } catch {
      // Keep in-memory settings even if Preferences flush fails.
    }
  }

  private emit(): void {
    const snapshot = this.getSettings();
    this.listeners.forEach((listener: PredictiveEchoSettingsListener) => {
      try {
        listener(snapshot);
      } catch {
        // Isolate listener failures.
      }
    });
  }
}

export const terminalPredictiveEchoStore: TerminalPredictiveEchoStore = new TerminalPredictiveEchoStore();

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import {
  DEFAULT_NOTIFICATION_DELIVERY,
  TERMINAL_MAX_FONT_PX,
  TERMINAL_MIN_FONT_PX
} from '../mobile/orca-mobile';
import {
  AgentGroupByPreference,
  AgentsFilterPreference,
  AppSettings,
  AppSettingsPatch,
  BotsFilterPreference,
  FeedFilterPreference,
  LanguagePreference,
  SettingsStoreService,
  TasksProvider,
  ThemePreference,
  WorkspacesGroupBy
} from '../platform/contracts';

const STORE_NAME = 'orca-harmony-settings';
const SETTINGS_KEY = 'app_settings_v1';
const CUSTOM_KEYS_KEY = 'terminal_custom_keys_v1';
const DEFAULT_AGENT_VIEW_KEY = 'default_agent_view_v1';
const USAGE_DISPLAY_MODE_KEY = 'usage_display_mode_v1';
const CHAT_TEXT_SETTINGS_KEY = 'chat_text_settings_v1';
const VOICE_SETTINGS_KEY = 'voice_settings_v1';
const BROWSER_LINK_MODE_KEY = 'browser_link_mode_v1';
const TERMINAL_TYPOGRAPHY_KEY = 'terminal_typography_v1';

export type DefaultAgentViewPreference = 'chat' | 'terminal';
export type UsageDisplayModePreference = 'used' | 'remaining';
export type ChatFontStylePreference = 'system' | 'serif' | 'mono';
export type ChatLineSpacingPreference = 'compact' | 'default' | 'relaxed';
export type VoiceDictationModePreference = 'auto' | 'toggle' | 'hold';
export type VoiceTranscribeOnPreference = 'automatic' | 'phone' | 'computer';
export type BrowserLinkModePreference = 'ask' | 'orca-browser' | 'phone-browser';
export type TerminalFontWeightPreference = 'normal' | 'medium';

export const CHAT_TEXT_SIZE_MIN: number = 11;
export const CHAT_TEXT_SIZE_MAX: number = 28;
export const CHAT_TEXT_SIZE_DEFAULT: number = 14;
export const TERMINAL_LINE_HEIGHT_OPTIONS: number[] = [1.1, 1.25, 1.4];
export const DEFAULT_TERMINAL_LINE_HEIGHT: number = 1.25;

export interface TerminalTypographyPreference {
  lineHeight: number;
  fontWeight: TerminalFontWeightPreference;
}

export function defaultTerminalTypography(): TerminalTypographyPreference {
  return {
    lineHeight: DEFAULT_TERMINAL_LINE_HEIGHT,
    fontWeight: 'normal'
  };
}

export function normalizeTerminalLineHeight(value: Object | undefined): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return DEFAULT_TERMINAL_LINE_HEIGHT;
  }
  let closest = TERMINAL_LINE_HEIGHT_OPTIONS[0];
  let bestDiff = Math.abs(value - closest);
  for (let i = 1; i < TERMINAL_LINE_HEIGHT_OPTIONS.length; i++) {
    const candidate = TERMINAL_LINE_HEIGHT_OPTIONS[i];
    const diff = Math.abs(value - candidate);
    if (diff < bestDiff) {
      bestDiff = diff;
      closest = candidate;
    }
  }
  return closest;
}

export function normalizeTerminalFontWeight(value: Object | undefined): TerminalFontWeightPreference {
  if (value === 'medium' || value === 'normal') {
    return value as TerminalFontWeightPreference;
  }
  return 'normal';
}

export function normalizeTerminalTypography(value: Object | undefined): TerminalTypographyPreference {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return defaultTerminalTypography();
  }
  const rec = value as Record<string, Object>;
  return {
    lineHeight: normalizeTerminalLineHeight(rec['lineHeight']),
    fontWeight: normalizeTerminalFontWeight(rec['fontWeight'])
  };
}

export function loadTerminalTypography(context?: common.Context): TerminalTypographyPreference {
  if (!context) {
    return defaultTerminalTypography();
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(TERMINAL_TYPOGRAPHY_KEY, '') as string;
    if (!raw) {
      return defaultTerminalTypography();
    }
    return normalizeTerminalTypography(JSON.parse(raw) as Object);
  } catch {
    return defaultTerminalTypography();
  }
}

export async function saveTerminalTypography(
  pref: TerminalTypographyPreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    store.putSync(TERMINAL_TYPOGRAPHY_KEY, JSON.stringify(normalizeTerminalTypography(pref)));
    await store.flush();
  } catch {
    // Best-effort terminal typography preference persistence
  }
}

export interface ChatTextSettingsPreference {
  textSize: number;
  fontStyle: ChatFontStylePreference;
  lineSpacing: ChatLineSpacingPreference;
}

export interface VoiceSettingsPreference {
  enabled: boolean;
  mode: VoiceDictationModePreference;
  transcribeOn: VoiceTranscribeOnPreference;
}

export function defaultChatTextSettings(): ChatTextSettingsPreference {
  return {
    textSize: CHAT_TEXT_SIZE_DEFAULT,
    fontStyle: 'system',
    lineSpacing: 'default'
  };
}

export function normalizeChatTextSize(value: Object | undefined): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return CHAT_TEXT_SIZE_DEFAULT;
  }
  return Math.max(CHAT_TEXT_SIZE_MIN, Math.min(CHAT_TEXT_SIZE_MAX, Math.round(value)));
}

export function normalizeChatFontStyle(value: Object | undefined): ChatFontStylePreference {
  if (value === 'serif' || value === 'mono' || value === 'system') {
    return value as ChatFontStylePreference;
  }
  return 'system';
}

export function normalizeChatLineSpacing(value: Object | undefined): ChatLineSpacingPreference {
  if (value === 'compact' || value === 'relaxed' || value === 'default') {
    return value as ChatLineSpacingPreference;
  }
  return 'default';
}

export function normalizeChatTextSettings(value: Object | undefined): ChatTextSettingsPreference {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return defaultChatTextSettings();
  }
  const rec = value as Record<string, Object>;
  return {
    textSize: normalizeChatTextSize(rec['textSize']),
    fontStyle: normalizeChatFontStyle(rec['fontStyle']),
    lineSpacing: normalizeChatLineSpacing(rec['lineSpacing'])
  };
}

export function loadChatTextSettings(context?: common.Context): ChatTextSettingsPreference {
  if (!context) {
    return defaultChatTextSettings();
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(CHAT_TEXT_SETTINGS_KEY, '') as string;
    if (!raw) {
      return defaultChatTextSettings();
    }
    return normalizeChatTextSettings(JSON.parse(raw) as Object);
  } catch {
    return defaultChatTextSettings();
  }
}

export async function saveChatTextSettings(
  settings: ChatTextSettingsPreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const clean = normalizeChatTextSettings(settings as Object);
    store.putSync(CHAT_TEXT_SETTINGS_KEY, JSON.stringify(clean));
    await store.flush();
  } catch {
    // Best-effort persistence for chat text settings
  }
}

export function defaultVoiceSettings(): VoiceSettingsPreference {
  return {
    enabled: true,
    mode: 'auto',
    transcribeOn: 'automatic'
  };
}

export function normalizeVoiceDictationMode(value: Object | undefined): VoiceDictationModePreference {
  if (value === 'toggle' || value === 'hold' || value === 'auto') {
    return value as VoiceDictationModePreference;
  }
  return 'auto';
}

export function normalizeVoiceTranscribeOn(value: Object | undefined): VoiceTranscribeOnPreference {
  if (value === 'phone' || value === 'computer' || value === 'automatic') {
    return value as VoiceTranscribeOnPreference;
  }
  return 'automatic';
}

export function normalizeVoiceSettings(value: Object | undefined): VoiceSettingsPreference {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return defaultVoiceSettings();
  }
  const rec = value as Record<string, Object>;
  return {
    enabled: rec['enabled'] !== false,
    mode: normalizeVoiceDictationMode(rec['mode']),
    transcribeOn: normalizeVoiceTranscribeOn(rec['transcribeOn'])
  };
}

export function loadVoiceSettings(context?: common.Context): VoiceSettingsPreference {
  if (!context) {
    return defaultVoiceSettings();
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(VOICE_SETTINGS_KEY, '') as string;
    if (!raw) {
      return defaultVoiceSettings();
    }
    return normalizeVoiceSettings(JSON.parse(raw) as Object);
  } catch {
    return defaultVoiceSettings();
  }
}

export async function saveVoiceSettings(
  settings: VoiceSettingsPreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const clean = normalizeVoiceSettings(settings as Object);
    store.putSync(VOICE_SETTINGS_KEY, JSON.stringify(clean));
    await store.flush();
  } catch {
    // Best-effort persistence for voice dictation settings
  }
}

export function normalizeBrowserLinkMode(
  value: Object | undefined,
  fallback: BrowserLinkModePreference = 'ask'
): BrowserLinkModePreference {
  if (value === 'ask' || value === 'orca-browser' || value === 'phone-browser') {
    return value as BrowserLinkModePreference;
  }
  return fallback;
}

export function loadBrowserLinkMode(context?: common.Context): BrowserLinkModePreference {
  if (!context) {
    return 'ask';
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(BROWSER_LINK_MODE_KEY, 'ask') as Object;
    return normalizeBrowserLinkMode(raw, 'ask');
  } catch {
    return 'ask';
  }
}

export async function saveBrowserLinkMode(
  mode: BrowserLinkModePreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    store.putSync(BROWSER_LINK_MODE_KEY, normalizeBrowserLinkMode(mode, 'ask'));
    await store.flush();
  } catch {
    // Best-effort persistence for browser link preference
  }
}

export function normalizeUsageDisplayMode(
  value: Object | undefined,
  fallback: UsageDisplayModePreference = 'used'
): UsageDisplayModePreference {
  if (value === 'remaining') {
    return 'remaining';
  }
  if (value === 'used') {
    return 'used';
  }
  return fallback;
}

export function loadUsageDisplayMode(context?: common.Context): UsageDisplayModePreference {
  if (!context) {
    return 'used';
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(USAGE_DISPLAY_MODE_KEY, 'used') as Object;
    return normalizeUsageDisplayMode(raw, 'used');
  } catch {
    return 'used';
  }
}

export async function saveUsageDisplayMode(
  mode: UsageDisplayModePreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    store.putSync(USAGE_DISPLAY_MODE_KEY, normalizeUsageDisplayMode(mode, 'used'));
    await store.flush();
  } catch {
    // Best-effort persistence for usage display mode preference
  }
}

export function normalizeSplitLayout(value: Object | undefined): string {
  if (typeof value !== 'string') {
    return 'auto';
  }
  const normalized = value.trim().toLowerCase();
  if (normalized === 'side-by-side' || normalized === 'horizontal' || normalized === 'split') {
    return 'side-by-side';
  }
  if (normalized === 'stacked' || normalized === 'vertical' || normalized === 'stack') {
    return 'stacked';
  }
  return 'auto';
}

export function normalizeTerminalFontFamily(value: Object | undefined): string {
  if (typeof value !== 'string') {
    return 'system';
  }
  const normalized = value.trim().toLowerCase();
  if (normalized === 'jetbrains-mono' || normalized === 'jetbrains mono') {
    return 'jetbrains-mono';
  }
  if (normalized === 'fira-code' || normalized === 'fira code') {
    return 'fira-code';
  }
  if (normalized === 'geist-mono' || normalized === 'geist mono') {
    return 'geist-mono';
  }
  if (normalized === 'menlo') {
    return 'menlo';
  }
  if (normalized === 'courier-new' || normalized === 'courier new') {
    return 'courier-new';
  }
  return 'system';
}

export function normalizeDefaultAgentView(
  value: Object | undefined,
  fallback: DefaultAgentViewPreference = 'terminal'
): DefaultAgentViewPreference {
  if (value === 'chat') {
    return 'chat';
  }
  if (value === 'terminal') {
    return 'terminal';
  }
  return fallback;
}

export function loadDefaultAgentView(context?: common.Context): DefaultAgentViewPreference {
  if (!context) {
    return 'terminal';
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    const raw = store.getSync(DEFAULT_AGENT_VIEW_KEY, 'terminal') as Object;
    return normalizeDefaultAgentView(raw, 'terminal');
  } catch {
    return 'terminal';
  }
}

export async function saveDefaultAgentView(
  view: DefaultAgentViewPreference,
  context?: common.Context
): Promise<void> {
  if (!context) {
    return;
  }
  try {
    const store = preferences.getPreferencesSync(context, { name: STORE_NAME });
    store.putSync(DEFAULT_AGENT_VIEW_KEY, normalizeDefaultAgentView(view, 'terminal'));
    await store.flush();
  } catch {
    // Best-effort persistence for default agent view preference
  }
}

export type UiLanguagePreference =
  | 'system'
  | 'en'
  | 'zh'
  | 'zh-Hant'
  | 'ko'
  | 'ja'
  | 'es'
  | 'fr'
  | 'pt'
  | 'ru'
  | 'tr'
  | 'de';

const SUPPORTED_UI_LANGUAGES: ReadonlySet<string> = new Set([
  'system',
  'en',
  'zh',
  'zh-Hant',
  'ko',
  'ja',
  'es',
  'fr',
  'pt',
  'ru',
  'tr',
  'de'
]);

export function normalizeUiLanguagePreference(
  value: Object | undefined,
  fallback: UiLanguagePreference = 'system'
): UiLanguagePreference {
  if (typeof value !== 'string') {
    return fallback;
  }
  const trimmed = value.trim();
  if (trimmed === 'zh-CN' || trimmed === 'zh-Hans') {
    return 'zh';
  }
  if (SUPPORTED_UI_LANGUAGES.has(trimmed)) {
    return trimmed as UiLanguagePreference;
  }
  return fallback;
}

export interface TerminalCustomKey {
  id: string;
  label: string;
  sequence: string;
  enter: boolean;
}

export function defaultAppSettings(): AppSettings {
  return {
    theme: 'system',
    language: 'system',
    terminalFontSize: 13,
    terminalFontFamily: 'system',
    keepScreenOn: false,
    hapticsEnabled: true,
    biometricGuardEnabled: false,
    notificationsEnabled: false,
    notifyOnlyWhenDesktopAway: DEFAULT_NOTIFICATION_DELIVERY.onlyWhenDesktopAway,
    notifyOnlyWhenAgentNeedsInput: DEFAULT_NOTIFICATION_DELIVERY.onlyWhenAgentNeedsInput,
    notifySound: DEFAULT_NOTIFICATION_DELIVERY.sound,
    notifySuppressWhileViewing: DEFAULT_NOTIFICATION_DELIVERY.suppressWhileViewing,
    onboardingCompleted: false,
    agentGroupBy: 'status',
    agentShowWorkers: true,
    agentUnreadOnly: false,
    botsFilter: 'all',
    deviceSidebarOpen: false,
    feedFilter: 'all',
    agentsFilter: 'all',
    workspacesGroupBy: 'desktop',
    workspacesOnlyActive: false,
    workspacesHideFolders: false,
    tasksProvider: 'github',
    splitLayout: 'auto',
    smartRail: false,
    hiddenTerminalKeys: [],
    liveViewEnabled: true,
    privacyPolicyAccepted: false,
    diagnosticLogsEnabled: false,
    demoModeEnabled: false,
    demoSessionFilter: ''
  };
}

export class SettingsStore implements SettingsStoreService {
  private store: preferences.Preferences | null = null;
  private cached: AppSettings = defaultAppSettings();
  private cachedUiLanguage: UiLanguagePreference = 'system';

  init(context: common.Context): void {
    try {
      if (!this.store) {
        this.store = preferences.getPreferencesSync(context, { name: STORE_NAME });
      }
      if (!this.store.hasSync(SETTINGS_KEY)) {
        const migrated = migrateLegacyUiPrefs(context);
        if (migrated) {
          this.cached = migrated.settings;
          this.cachedUiLanguage = migrated.uiLanguage;
          this.persistSettingsSync(this.cached, this.cachedUiLanguage);
          return;
        }
      }
    } catch {
      this.store = null;
    }
    const loaded = this.readSyncWithUiLanguage();
    this.cached = loaded.settings;
    this.cachedUiLanguage = loaded.uiLanguage;
  }

  getCached(): AppSettings {
    return cloneSettings(this.cached);
  }

  getUiLanguagePreference(): UiLanguagePreference {
    return this.cachedUiLanguage;
  }

  async setUiLanguagePreference(language: UiLanguagePreference): Promise<UiLanguagePreference> {
    const normalized = normalizeUiLanguagePreference(language, 'system');
    this.cachedUiLanguage = normalized;
    this.cached = sanitizeSettings({
      theme: this.cached.theme,
      language: normalized,
      terminalFontSize: this.cached.terminalFontSize,
      terminalFontFamily: this.cached.terminalFontFamily,
      keepScreenOn: this.cached.keepScreenOn,
      hapticsEnabled: this.cached.hapticsEnabled,
      biometricGuardEnabled: this.cached.biometricGuardEnabled,
      notificationsEnabled: this.cached.notificationsEnabled,
      notifyOnlyWhenDesktopAway: this.cached.notifyOnlyWhenDesktopAway,
      notifyOnlyWhenAgentNeedsInput: this.cached.notifyOnlyWhenAgentNeedsInput,
      notifySound: this.cached.notifySound,
      notifySuppressWhileViewing: this.cached.notifySuppressWhileViewing,
      onboardingCompleted: this.cached.onboardingCompleted,
      agentGroupBy: this.cached.agentGroupBy,
      agentShowWorkers: this.cached.agentShowWorkers,
      agentUnreadOnly: this.cached.agentUnreadOnly,
      botsFilter: this.cached.botsFilter,
      deviceSidebarOpen: this.cached.deviceSidebarOpen,
      feedFilter: this.cached.feedFilter,
      agentsFilter: this.cached.agentsFilter,
      workspacesGroupBy: this.cached.workspacesGroupBy,
      workspacesOnlyActive: this.cached.workspacesOnlyActive,
      workspacesHideFolders: this.cached.workspacesHideFolders,
      tasksProvider: this.cached.tasksProvider,
      splitLayout: this.cached.splitLayout,
      smartRail: this.cached.smartRail,
      hiddenTerminalKeys: this.cached.hiddenTerminalKeys.slice(),
      liveViewEnabled: this.cached.liveViewEnabled,
      privacyPolicyAccepted: this.cached.privacyPolicyAccepted,
      diagnosticLogsEnabled: this.cached.diagnosticLogsEnabled,
      demoModeEnabled: this.cached.demoModeEnabled,
      demoSessionFilter: this.cached.demoSessionFilter
    });
    await this.persistSettings(this.cached, this.cachedUiLanguage);
    return this.cachedUiLanguage;
  }

  async load(): Promise<AppSettings> {
    const loaded = this.readSyncWithUiLanguage();
    this.cached = loaded.settings;
    this.cachedUiLanguage = loaded.uiLanguage;
    return cloneSettings(this.cached);
  }

  async save(settings: AppSettings): Promise<void> {
    this.cached = sanitizeSettings(settings);
    this.cachedUiLanguage = normalizeUiLanguagePreference(this.cached.language, this.cachedUiLanguage);
    await this.persistSettings(this.cached, this.cachedUiLanguage);
  }

  async patch(partial: AppSettingsPatch): Promise<AppSettings> {
    const nextUiLanguage = partial.language !== undefined
      ? normalizeUiLanguagePreference(partial.language, this.cachedUiLanguage)
      : this.cachedUiLanguage;
    const next: AppSettings = {
      theme: partial.theme !== undefined ? partial.theme : this.cached.theme,
      language: partial.language !== undefined ? partial.language : this.cached.language,
      terminalFontSize: partial.terminalFontSize !== undefined ? partial.terminalFontSize : this.cached.terminalFontSize,
      terminalFontFamily: partial.terminalFontFamily !== undefined ? partial.terminalFontFamily : this.cached.terminalFontFamily,
      keepScreenOn: partial.keepScreenOn !== undefined ? partial.keepScreenOn : this.cached.keepScreenOn,
      hapticsEnabled: partial.hapticsEnabled !== undefined ? partial.hapticsEnabled : this.cached.hapticsEnabled,
      biometricGuardEnabled: partial.biometricGuardEnabled !== undefined ? partial.biometricGuardEnabled : this.cached.biometricGuardEnabled,
      notificationsEnabled: partial.notificationsEnabled !== undefined ? partial.notificationsEnabled : this.cached.notificationsEnabled,
      notifyOnlyWhenDesktopAway: partial.notifyOnlyWhenDesktopAway !== undefined
        ? partial.notifyOnlyWhenDesktopAway : this.cached.notifyOnlyWhenDesktopAway,
      notifyOnlyWhenAgentNeedsInput: partial.notifyOnlyWhenAgentNeedsInput !== undefined
        ? partial.notifyOnlyWhenAgentNeedsInput : this.cached.notifyOnlyWhenAgentNeedsInput,
      notifySound: partial.notifySound !== undefined ? partial.notifySound : this.cached.notifySound,
      notifySuppressWhileViewing: partial.notifySuppressWhileViewing !== undefined
        ? partial.notifySuppressWhileViewing : this.cached.notifySuppressWhileViewing,
      onboardingCompleted: partial.onboardingCompleted !== undefined ? partial.onboardingCompleted : this.cached.onboardingCompleted,
      agentGroupBy: partial.agentGroupBy !== undefined ? partial.agentGroupBy : this.cached.agentGroupBy,
      agentShowWorkers: partial.agentShowWorkers !== undefined ? partial.agentShowWorkers : this.cached.agentShowWorkers,
      agentUnreadOnly: partial.agentUnreadOnly !== undefined ? partial.agentUnreadOnly : this.cached.agentUnreadOnly,
      botsFilter: partial.botsFilter !== undefined ? partial.botsFilter : this.cached.botsFilter,
      deviceSidebarOpen: partial.deviceSidebarOpen !== undefined ? partial.deviceSidebarOpen : this.cached.deviceSidebarOpen,
      feedFilter: partial.feedFilter !== undefined ? partial.feedFilter : this.cached.feedFilter,
      agentsFilter: partial.agentsFilter !== undefined ? partial.agentsFilter : this.cached.agentsFilter,
      workspacesGroupBy: partial.workspacesGroupBy !== undefined ? partial.workspacesGroupBy : this.cached.workspacesGroupBy,
      workspacesOnlyActive: partial.workspacesOnlyActive !== undefined ? partial.workspacesOnlyActive : this.cached.workspacesOnlyActive,
      workspacesHideFolders: partial.workspacesHideFolders !== undefined ? partial.workspacesHideFolders : this.cached.workspacesHideFolders,
      tasksProvider: partial.tasksProvider !== undefined ? partial.tasksProvider : this.cached.tasksProvider,
      splitLayout: partial.splitLayout !== undefined ? partial.splitLayout : this.cached.splitLayout,
      smartRail: partial.smartRail !== undefined ? partial.smartRail : this.cached.smartRail,
      hiddenTerminalKeys: partial.hiddenTerminalKeys !== undefined
        ? partial.hiddenTerminalKeys.slice() : this.cached.hiddenTerminalKeys,
      liveViewEnabled: partial.liveViewEnabled !== undefined ? partial.liveViewEnabled : this.cached.liveViewEnabled,
      privacyPolicyAccepted: partial.privacyPolicyAccepted !== undefined
        ? partial.privacyPolicyAccepted : this.cached.privacyPolicyAccepted,
      diagnosticLogsEnabled: partial.diagnosticLogsEnabled !== undefined
        ? partial.diagnosticLogsEnabled : this.cached.diagnosticLogsEnabled,
      demoModeEnabled: partial.demoModeEnabled !== undefined ? partial.demoModeEnabled : this.cached.demoModeEnabled,
      demoSessionFilter: partial.demoSessionFilter !== undefined
        ? partial.demoSessionFilter : this.cached.demoSessionFilter
    };
    this.cached = sanitizeSettings(next);
    this.cachedUiLanguage = nextUiLanguage;
    await this.persistSettings(this.cached, this.cachedUiLanguage);
    return cloneSettings(this.cached);
  }

  loadCustomTerminalKeys(): TerminalCustomKey[] {
    if (!this.store) {
      return [];
    }
    try {
      const raw = this.store.getSync(CUSTOM_KEYS_KEY, '') as string;
      if (!raw) {
        return [];
      }
      const parsed = JSON.parse(raw) as Object;
      return sanitizeCustomKeys(parsed);
    } catch {
      return [];
    }
  }

  async saveCustomTerminalKeys(keys: TerminalCustomKey[]): Promise<void> {
    if (!this.store) {
      return;
    }
    const clean = sanitizeCustomKeys(keys);
    try {
      this.store.putSync(CUSTOM_KEYS_KEY, JSON.stringify(clean));
      await this.store.flush();
    } catch {
      // Best-effort custom terminal key persistence
    }
  }

  loadUsageDisplayMode(): UsageDisplayModePreference {
    if (!this.store) {
      return 'used';
    }
    try {
      const raw = this.store.getSync(USAGE_DISPLAY_MODE_KEY, 'used') as Object;
      return normalizeUsageDisplayMode(raw, 'used');
    } catch {
      return 'used';
    }
  }

  async saveUsageDisplayMode(mode: UsageDisplayModePreference): Promise<void> {
    if (!this.store) {
      return;
    }
    try {
      this.store.putSync(USAGE_DISPLAY_MODE_KEY, normalizeUsageDisplayMode(mode, 'used'));
      await this.store.flush();
    } catch {
      // Best-effort usage display mode persistence
    }
  }

  private persistSettingsSync(settings: AppSettings, uiLanguage: UiLanguagePreference): void {
    if (!this.store) {
      return;
    }
    try {
      this.store.putSync(SETTINGS_KEY, serializeStoredSettings(settings, uiLanguage));
      this.store.flush().catch(() => {});
    } catch {
      // Best-effort settings persistence
    }
  }

  private async persistSettings(settings: AppSettings, uiLanguage: UiLanguagePreference): Promise<void> {
    if (!this.store) {
      return;
    }
    try {
      this.store.putSync(SETTINGS_KEY, serializeStoredSettings(settings, uiLanguage));
      await this.store.flush();
    } catch {
      // Best-effort settings persistence
    }
  }

  private readSyncWithUiLanguage(): LoadedSettings {
    if (!this.store) {
      return { settings: defaultAppSettings(), uiLanguage: 'system' };
    }
    try {
      const raw = this.store.getSync(SETTINGS_KEY, '') as string;
      if (!raw) {
        return { settings: defaultAppSettings(), uiLanguage: 'system' };
      }
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const base = defaultAppSettings();
      const uiLanguage = normalizeUiLanguagePreference(parsed['language'], 'system');
      const settings = sanitizeSettings({
        theme: readTheme(parsed['theme'], base.theme),
        language: readLanguage(parsed['language'], base.language),
        terminalFontSize: typeof parsed['terminalFontSize'] === 'number'
          ? parsed['terminalFontSize'] as number : base.terminalFontSize,
        terminalFontFamily: typeof parsed['terminalFontFamily'] === 'string'
          ? parsed['terminalFontFamily'] as string : base.terminalFontFamily,
        keepScreenOn: typeof parsed['keepScreenOn'] === 'boolean'
          ? parsed['keepScreenOn'] as boolean : base.keepScreenOn,
        hapticsEnabled: typeof parsed['hapticsEnabled'] === 'boolean'
          ? parsed['hapticsEnabled'] as boolean : base.hapticsEnabled,
        biometricGuardEnabled: typeof parsed['biometricGuardEnabled'] === 'boolean'
          ? parsed['biometricGuardEnabled'] as boolean : base.biometricGuardEnabled,
        notificationsEnabled: typeof parsed['notificationsEnabled'] === 'boolean'
          ? parsed['notificationsEnabled'] as boolean : base.notificationsEnabled,
        notifyOnlyWhenDesktopAway: typeof parsed['notifyOnlyWhenDesktopAway'] === 'boolean'
          ? parsed['notifyOnlyWhenDesktopAway'] as boolean : base.notifyOnlyWhenDesktopAway,
        notifyOnlyWhenAgentNeedsInput: typeof parsed['notifyOnlyWhenAgentNeedsInput'] === 'boolean'
          ? parsed['notifyOnlyWhenAgentNeedsInput'] as boolean : base.notifyOnlyWhenAgentNeedsInput,
        notifySound: typeof parsed['notifySound'] === 'boolean'
          ? parsed['notifySound'] as boolean : base.notifySound,
        notifySuppressWhileViewing: typeof parsed['notifySuppressWhileViewing'] === 'boolean'
          ? parsed['notifySuppressWhileViewing'] as boolean : base.notifySuppressWhileViewing,
        onboardingCompleted: typeof parsed['onboardingCompleted'] === 'boolean'
          ? parsed['onboardingCompleted'] as boolean : base.onboardingCompleted,
        agentGroupBy: readAgentGroupBy(parsed['agentGroupBy'], base.agentGroupBy),
        agentShowWorkers: typeof parsed['agentShowWorkers'] === 'boolean'
          ? parsed['agentShowWorkers'] as boolean : base.agentShowWorkers,
        agentUnreadOnly: typeof parsed['agentUnreadOnly'] === 'boolean'
          ? parsed['agentUnreadOnly'] as boolean : base.agentUnreadOnly,
        botsFilter: readBotsFilter(parsed['botsFilter'], base.botsFilter),
        deviceSidebarOpen: typeof parsed['deviceSidebarOpen'] === 'boolean'
          ? parsed['deviceSidebarOpen'] as boolean : base.deviceSidebarOpen,
        feedFilter: readFeedFilter(parsed['feedFilter'], base.feedFilter),
        agentsFilter: readAgentsFilter(parsed['agentsFilter'], base.agentsFilter),
        workspacesGroupBy: readWorkspacesGroupBy(parsed['workspacesGroupBy'], base.workspacesGroupBy),
        workspacesOnlyActive: typeof parsed['workspacesOnlyActive'] === 'boolean'
          ? parsed['workspacesOnlyActive'] as boolean : base.workspacesOnlyActive,
        workspacesHideFolders: typeof parsed['workspacesHideFolders'] === 'boolean'
          ? parsed['workspacesHideFolders'] as boolean : base.workspacesHideFolders,
        tasksProvider: readTasksProvider(parsed['tasksProvider'], base.tasksProvider),
        splitLayout: typeof parsed['splitLayout'] === 'string'
          ? parsed['splitLayout'] as string : base.splitLayout,
        smartRail: typeof parsed['smartRail'] === 'boolean'
          ? parsed['smartRail'] as boolean : base.smartRail,
        hiddenTerminalKeys: readStringArray(parsed['hiddenTerminalKeys'], base.hiddenTerminalKeys),
        liveViewEnabled: typeof parsed['liveViewEnabled'] === 'boolean'
          ? parsed['liveViewEnabled'] as boolean : base.liveViewEnabled,
        privacyPolicyAccepted: typeof parsed['privacyPolicyAccepted'] === 'boolean'
          ? parsed['privacyPolicyAccepted'] as boolean : base.privacyPolicyAccepted,
        diagnosticLogsEnabled: typeof parsed['diagnosticLogsEnabled'] === 'boolean'
          ? parsed['diagnosticLogsEnabled'] as boolean : base.diagnosticLogsEnabled,
        demoModeEnabled: typeof parsed['demoModeEnabled'] === 'boolean'
          ? parsed['demoModeEnabled'] as boolean : base.demoModeEnabled,
        demoSessionFilter: typeof parsed['demoSessionFilter'] === 'string'
          ? parsed['demoSessionFilter'] as string : base.demoSessionFilter
      });
      return { settings, uiLanguage };
    } catch {
      return { settings: defaultAppSettings(), uiLanguage: 'system' };
    }
  }
}

interface LoadedSettings {
  settings: AppSettings;
  uiLanguage: UiLanguagePreference;
}

function serializeStoredSettings(settings: AppSettings, uiLanguage: UiLanguagePreference): string {
  return JSON.stringify({
    theme: settings.theme,
    language: uiLanguage,
    terminalFontSize: settings.terminalFontSize,
    terminalFontFamily: settings.terminalFontFamily,
    keepScreenOn: settings.keepScreenOn,
    hapticsEnabled: settings.hapticsEnabled,
    biometricGuardEnabled: settings.biometricGuardEnabled,
    notificationsEnabled: settings.notificationsEnabled,
    notifyOnlyWhenDesktopAway: settings.notifyOnlyWhenDesktopAway,
    notifyOnlyWhenAgentNeedsInput: settings.notifyOnlyWhenAgentNeedsInput,
    notifySound: settings.notifySound,
    notifySuppressWhileViewing: settings.notifySuppressWhileViewing,
    onboardingCompleted: settings.onboardingCompleted,
    agentGroupBy: settings.agentGroupBy,
    agentShowWorkers: settings.agentShowWorkers,
    agentUnreadOnly: settings.agentUnreadOnly,
    botsFilter: settings.botsFilter,
    deviceSidebarOpen: settings.deviceSidebarOpen,
    feedFilter: settings.feedFilter,
    agentsFilter: settings.agentsFilter,
    workspacesGroupBy: settings.workspacesGroupBy,
    workspacesOnlyActive: settings.workspacesOnlyActive,
    workspacesHideFolders: settings.workspacesHideFolders,
    tasksProvider: settings.tasksProvider,
    splitLayout: settings.splitLayout,
    smartRail: settings.smartRail,
    hiddenTerminalKeys: settings.hiddenTerminalKeys,
    liveViewEnabled: settings.liveViewEnabled,
    privacyPolicyAccepted: settings.privacyPolicyAccepted,
    diagnosticLogsEnabled: settings.diagnosticLogsEnabled,
    demoModeEnabled: settings.demoModeEnabled,
    demoSessionFilter: settings.demoSessionFilter
  });
}

function readTheme(value: Object | undefined, fallback: ThemePreference): ThemePreference {
  if (value === 'system' || value === 'light' || value === 'dark') {
    return value as ThemePreference;
  }
  return fallback;
}

function readLanguage(value: Object | undefined, fallback: LanguagePreference): LanguagePreference {
  return normalizeUiLanguagePreference(value, normalizeUiLanguagePreference(fallback, 'system'));
}

function readAgentGroupBy(value: Object | undefined, fallback: AgentGroupByPreference): AgentGroupByPreference {
  if (value === 'status' || value === 'workspace' || value === 'project' || value === 'agent' || value === 'desktop') {
    return value as AgentGroupByPreference;
  }
  return fallback;
}

function readBotsFilter(value: Object | undefined, fallback: BotsFilterPreference): BotsFilterPreference {
  if (value === 'all' || value === 'needs-you' || value === 'active' || value === 'paused') {
    return value as BotsFilterPreference;
  }
  return fallback;
}

function readFeedFilter(value: Object | undefined, fallback: FeedFilterPreference): FeedFilterPreference {
  if (value === 'all' || value === 'needs-you' || value === 'running') {
    return value as FeedFilterPreference;
  }
  return fallback;
}

function readAgentsFilter(value: Object | undefined, fallback: AgentsFilterPreference): AgentsFilterPreference {
  if (value === 'all' || value === 'needs-you' || value === 'running' || value === 'unread') {
    return value as AgentsFilterPreference;
  }
  return fallback;
}

function readWorkspacesGroupBy(value: Object | undefined, fallback: WorkspacesGroupBy): WorkspacesGroupBy {
  if (value === 'desktop' || value === 'recent') {
    return value as WorkspacesGroupBy;
  }
  return fallback;
}

function readTasksProvider(value: Object | undefined, fallback: TasksProvider): TasksProvider {
  if (value === 'github' || value === 'gitlab' || value === 'linear' || value === 'jira') {
    return value as TasksProvider;
  }
  return fallback;
}

function sanitizeSettings(input: AppSettings): AppSettings {
  const fontSize = Math.max(TERMINAL_MIN_FONT_PX, Math.min(TERMINAL_MAX_FONT_PX, Math.round(input.terminalFontSize)));
  return {
    theme: input.theme,
    language: normalizeUiLanguagePreference(input.language, 'system'),
    terminalFontSize: fontSize,
    terminalFontFamily: normalizeTerminalFontFamily(input.terminalFontFamily),
    keepScreenOn: input.keepScreenOn,
    hapticsEnabled: input.hapticsEnabled,
    biometricGuardEnabled: input.biometricGuardEnabled,
    notificationsEnabled: input.notificationsEnabled,
    notifyOnlyWhenDesktopAway: input.notifyOnlyWhenDesktopAway,
    notifyOnlyWhenAgentNeedsInput: input.notifyOnlyWhenAgentNeedsInput,
    notifySound: input.notifySound,
    notifySuppressWhileViewing: input.notifySuppressWhileViewing,
    onboardingCompleted: input.onboardingCompleted,
    agentGroupBy: input.agentGroupBy,
    agentShowWorkers: input.agentShowWorkers,
    agentUnreadOnly: input.agentUnreadOnly,
    botsFilter: input.botsFilter,
    deviceSidebarOpen: input.deviceSidebarOpen,
    feedFilter: input.feedFilter,
    agentsFilter: input.agentsFilter,
    workspacesGroupBy: input.workspacesGroupBy,
    workspacesOnlyActive: input.workspacesOnlyActive,
    workspacesHideFolders: input.workspacesHideFolders,
    tasksProvider: input.tasksProvider,
    splitLayout: normalizeSplitLayout(input.splitLayout),
    smartRail: input.smartRail,
    hiddenTerminalKeys: input.hiddenTerminalKeys.filter((item: string) => item.length > 0),
    liveViewEnabled: input.liveViewEnabled,
    privacyPolicyAccepted: input.privacyPolicyAccepted === true,
    diagnosticLogsEnabled: input.diagnosticLogsEnabled === true,
    demoModeEnabled: input.demoModeEnabled === true,
    demoSessionFilter: input.demoSessionFilter.trim()
  };
}

function cloneSettings(s: AppSettings): AppSettings {
  return {
    theme: s.theme,
    language: s.language,
    terminalFontSize: s.terminalFontSize,
    terminalFontFamily: s.terminalFontFamily,
    keepScreenOn: s.keepScreenOn,
    hapticsEnabled: s.hapticsEnabled,
    biometricGuardEnabled: s.biometricGuardEnabled,
    notificationsEnabled: s.notificationsEnabled,
    notifyOnlyWhenDesktopAway: s.notifyOnlyWhenDesktopAway,
    notifyOnlyWhenAgentNeedsInput: s.notifyOnlyWhenAgentNeedsInput,
    notifySound: s.notifySound,
    notifySuppressWhileViewing: s.notifySuppressWhileViewing,
    onboardingCompleted: s.onboardingCompleted,
    agentGroupBy: s.agentGroupBy,
    agentShowWorkers: s.agentShowWorkers,
    agentUnreadOnly: s.agentUnreadOnly,
    botsFilter: s.botsFilter,
    deviceSidebarOpen: s.deviceSidebarOpen,
    feedFilter: s.feedFilter,
    agentsFilter: s.agentsFilter,
    workspacesGroupBy: s.workspacesGroupBy,
    workspacesOnlyActive: s.workspacesOnlyActive,
    workspacesHideFolders: s.workspacesHideFolders,
    tasksProvider: s.tasksProvider,
    splitLayout: s.splitLayout,
    smartRail: s.smartRail,
    hiddenTerminalKeys: s.hiddenTerminalKeys.slice(),
    liveViewEnabled: s.liveViewEnabled,
    privacyPolicyAccepted: s.privacyPolicyAccepted,
    diagnosticLogsEnabled: s.diagnosticLogsEnabled,
    demoModeEnabled: s.demoModeEnabled,
    demoSessionFilter: s.demoSessionFilter
  };
}

function readStringArray(value: Object | undefined, fallback: string[]): string[] {
  if (!Array.isArray(value)) {
    return fallback;
  }
  return (value as Object[]).filter((item: Object) => typeof item === 'string' && (item as string).length > 0) as string[];
}

function migrateLegacyUiPrefs(context: common.Context): LoadedSettings | null {
  try {
    const legacy = preferences.getPreferencesSync(context, { name: 'orca-harmony-ui' });
    const all = legacy.getAllSync() as Record<string, Object>;
    if (Object.keys(all).length === 0) {
      return null;
    }
    const base = defaultAppSettings();
    const themeNum = typeof all['theme'] === 'number' ? all['theme'] as number : 0;
    const langRaw = typeof all['language'] === 'string' ? all['language'] as string : '';
    const uiLanguage = normalizeUiLanguagePreference(langRaw, 'system');
    const hiddenRaw = typeof all['hiddenKeys'] === 'string' ? all['hiddenKeys'] as string : '';
    const settings = sanitizeSettings({
      theme: themeNum === 1 ? 'light' : themeNum === 2 ? 'dark' : base.theme,
      language: uiLanguage,
      terminalFontSize: typeof all['terminalFont'] === 'number' ? all['terminalFont'] as number : base.terminalFontSize,
      terminalFontFamily: typeof all['terminalFontFamily'] === 'string'
        ? all['terminalFontFamily'] as string : base.terminalFontFamily,
      keepScreenOn: typeof all['keepScreenOn'] === 'boolean' ? all['keepScreenOn'] as boolean : base.keepScreenOn,
      hapticsEnabled: typeof all['hapticsEnabled'] === 'boolean' ? all['hapticsEnabled'] as boolean : base.hapticsEnabled,
      biometricGuardEnabled: typeof all['biometricGuardEnabled'] === 'boolean'
        ? all['biometricGuardEnabled'] as boolean : base.biometricGuardEnabled,
      notificationsEnabled: typeof all['notificationsEnabled'] === 'boolean'
        ? all['notificationsEnabled'] as boolean : base.notificationsEnabled,
      notifyOnlyWhenDesktopAway: base.notifyOnlyWhenDesktopAway,
      notifyOnlyWhenAgentNeedsInput: base.notifyOnlyWhenAgentNeedsInput,
      notifySound: base.notifySound,
      notifySuppressWhileViewing: base.notifySuppressWhileViewing,
      onboardingCompleted: typeof all['onboardingCompleted'] === 'boolean'
        ? all['onboardingCompleted'] as boolean : base.onboardingCompleted,
      agentGroupBy: readAgentGroupBy(all['agentGroupBy'], base.agentGroupBy),
      agentShowWorkers: typeof all['agentShowWorkers'] === 'boolean'
        ? all['agentShowWorkers'] as boolean : base.agentShowWorkers,
      agentUnreadOnly: typeof all['agentUnreadOnly'] === 'boolean'
        ? all['agentUnreadOnly'] as boolean : base.agentUnreadOnly,
      botsFilter: readBotsFilter(all['botsFilter'], base.botsFilter),
      deviceSidebarOpen: base.deviceSidebarOpen,
      feedFilter: base.feedFilter,
      agentsFilter: base.agentsFilter,
      workspacesGroupBy: base.workspacesGroupBy,
      workspacesOnlyActive: base.workspacesOnlyActive,
      workspacesHideFolders: base.workspacesHideFolders,
      tasksProvider: base.tasksProvider,
      splitLayout: typeof all['splitLayout'] === 'string' ? all['splitLayout'] as string : base.splitLayout,
      smartRail: typeof all['smartRail'] === 'boolean' ? all['smartRail'] as boolean : base.smartRail,
      hiddenTerminalKeys: hiddenRaw ? hiddenRaw.split(',').filter((id: string) => !!id) : base.hiddenTerminalKeys,
      liveViewEnabled: typeof all['liveViewEnabled'] === 'boolean' ? all['liveViewEnabled'] as boolean : base.liveViewEnabled,
      privacyPolicyAccepted: base.privacyPolicyAccepted,
      diagnosticLogsEnabled: base.diagnosticLogsEnabled,
      demoModeEnabled: base.demoModeEnabled,
      demoSessionFilter: base.demoSessionFilter
    });
    return { settings, uiLanguage };
  } catch {
    return null;
  }
}

function sanitizeCustomKeys(input: Object): TerminalCustomKey[] {
  if (!Array.isArray(input)) {
    return [];
  }
  const result: TerminalCustomKey[] = [];
  for (const item of input as Object[]) {
    if (!item || typeof item !== 'object') {
      continue;
    }
    const rec = item as Record<string, Object>;
    const id = typeof rec['id'] === 'string' ? (rec['id'] as string).trim() : '';
    const label = typeof rec['label'] === 'string' ? (rec['label'] as string).trim() : '';
    const sequence = typeof rec['sequence'] === 'string' ? (rec['sequence'] as string) : '';
    const enter = rec['enter'] === true;
    if (id && label && sequence.length > 0) {
      result.push({ id: id, label: label, sequence: sequence, enter: enter });
    }
  }
  return result;
}

import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import {
  I18nParams,
  I18nParamValue,
  initHarmonyI18n,
  setHarmonyLocale,
  t
} from '../i18n/harmony-i18n';
import {
  DEFAULT_NOTIFICATION_DELIVERY,
  NotificationDeliveryPreferences,
  terminalFontPxForScale,
  terminalTextScaleForPx
} from '../mobile/orca-mobile';
import { AppRouteCommand } from '../navigation/Routes';
import {
  BrowserLinkModePreference,
  CHAT_TEXT_SIZE_DEFAULT,
  ChatFontStylePreference,
  ChatLineSpacingPreference,
  DEFAULT_TERMINAL_LINE_HEIGHT,
  DefaultAgentViewPreference,
  defaultChatTextSettings,
  loadBrowserLinkMode,
  loadChatTextSettings,
  loadDefaultAgentView,
  loadTerminalTypography,
  loadVoiceSettings,
  normalizeBrowserLinkMode,
  normalizeChatFontStyle,
  normalizeChatLineSpacing,
  normalizeChatTextSize,
  normalizeDefaultAgentView,
  normalizeSplitLayout,
  normalizeTerminalFontFamily,
  normalizeTerminalFontWeight,
  normalizeTerminalLineHeight,
  normalizeUiLanguagePreference,
  normalizeVoiceDictationMode,
  normalizeVoiceTranscribeOn,
  saveBrowserLinkMode,
  saveChatTextSettings,
  saveDefaultAgentView,
  saveTerminalTypography,
  saveVoiceSettings,
  TerminalFontWeightPreference,
  VoiceDictationModePreference,
  VoiceTranscribeOnPreference
} from '../persistence/settings-store';
import { diagnosticLogService } from '../platform/diagnostic-log-service';
import { DEMO_MODE_AVAILABLE } from '../protocol/build-info';
import {
  AppSettings,
  LiveViewSupportIssue,
  SystemKitsFacade,
  TerminalCustomKey,
  ThemePreference,
  UiLanguagePreference
} from '../platform/contracts';

export type StoreNotifyScope = 'all' | 'home' | 'chat' | 'host';

export function buildI18nParams(
  k1: string,
  v1: I18nParamValue,
  k2?: string,
  v2?: I18nParamValue
): I18nParams {
  const params: I18nParams = {};
  params[k1] = v1;
  if (k2 !== undefined && v2 !== undefined) {
    params[k2] = v2;
  }
  return params;
}

export interface StoreBridge {
  notify(scope?: StoreNotifyScope): void;
  notifyImmediate(scope?: StoreNotifyScope): void;
  notifyChatStream(): void;
  setBanner(message: string, isError?: boolean): void;
  clearBanner(): void;
  emitToast(message: string): void;
  openRoute(command: AppRouteCommand): void;
}

@ObservedV2
export class SettingsState {
  @Trace language: string = 'en';
  @Trace languagePreference: UiLanguagePreference = 'system';
  @Trace themeIndex: number = 0; // 0=system, 1=light, 2=dark
  @Trace terminalFont: number = 13;
  @Trace terminalFontFamily: string = 'system';
  @Trace terminalLineHeight: number = DEFAULT_TERMINAL_LINE_HEIGHT;
  @Trace terminalFontWeight: TerminalFontWeightPreference = 'normal';
  @Trace splitLayout: string = 'auto';
  @Trace smartRail: boolean = false;
  @Trace hiddenKeys: string[] = [];
  @Trace customTerminalKeys: TerminalCustomKey[] = [];
  @Trace keepScreenOn: boolean = false;
  @Trace hapticsEnabled: boolean = true;
  @Trace biometricGuardEnabled: boolean = false;
  @Trace notificationsEnabled: boolean = false;
  @Trace notifyOnlyWhenDesktopAway: boolean = DEFAULT_NOTIFICATION_DELIVERY.onlyWhenDesktopAway;
  @Trace notifyOnlyWhenAgentNeedsInput: boolean = DEFAULT_NOTIFICATION_DELIVERY.onlyWhenAgentNeedsInput;
  @Trace notifySound: boolean = DEFAULT_NOTIFICATION_DELIVERY.sound;
  @Trace notifySuppressWhileViewing: boolean = DEFAULT_NOTIFICATION_DELIVERY.suppressWhileViewing;
  @Trace liveViewEnabled: boolean = true;
  @Trace liveViewSupported: boolean = false;
  @Trace liveViewSupportIssue: LiveViewSupportIssue = 'none';
  @Trace privacyPolicyAccepted: boolean = false;
  @Trace diagnosticLogsEnabled: boolean = false;
  @Trace onboardingCompleted: boolean = false;
  @Trace demoModeEnabled: boolean = false;
  @Trace demoSessionFilter: string = '';
  @Trace defaultAgentView: DefaultAgentViewPreference = 'terminal';
  @Trace chatTextSize: number = CHAT_TEXT_SIZE_DEFAULT;
  @Trace chatFontStyle: ChatFontStylePreference = 'system';
  @Trace chatLineSpacing: ChatLineSpacingPreference = 'default';
  @Trace voiceDictationEnabled: boolean = true;
  @Trace voiceDictationMode: VoiceDictationModePreference = 'auto';
  @Trace voiceTranscribeOn: VoiceTranscribeOnPreference = 'automatic';
  @Trace browserLinkMode: BrowserLinkModePreference = 'ask';

  private context: common.UIAbilityContext | null = null;
  private kits: SystemKitsFacade | null = null;
  private readonly bridge: StoreBridge;
  private onDeliveryPrefsChanged: (prefs: NotificationDeliveryPreferences) => void = () => {};
  private onNotificationsEnabledChanged: (enabled: boolean) => void = () => {};
  private onLiveViewChanged: () => void = () => {};

  constructor(bridge: StoreBridge) {
    this.bridge = bridge;
  }

  attachRuntime(
    context: common.UIAbilityContext,
    kits: SystemKitsFacade | null,
    onDeliveryPrefsChanged: (prefs: NotificationDeliveryPreferences) => void,
    onNotificationsEnabledChanged: (enabled: boolean) => void,
    onLiveViewChanged: () => void
  ): void {
    this.context = context;
    this.kits = kits;
    this.onDeliveryPrefsChanged = onDeliveryPrefsChanged;
    this.onNotificationsEnabledChanged = onNotificationsEnabledChanged;
    this.onLiveViewChanged = onLiveViewChanged;
  }

  async init(context: common.UIAbilityContext, kits: SystemKitsFacade | null): Promise<AppSettings | null> {
    this.context = context;
    this.kits = kits;
    let saved: AppSettings | null = null;
    let pref: UiLanguagePreference = 'system';

    if (kits) {
      try {
        await kits.init(context);
        saved = kits.settings.getCached();
        pref = kits.settings.getUiLanguagePreference();
        this.customTerminalKeys = kits.settings.loadCustomTerminalKeys();
      } catch {
        // Fallback to default settings if SystemKits initialization partially fails
      }
    }

    const resolvedLocale = await initHarmonyI18n(context, pref);
    this.languagePreference = pref;
    this.language = resolvedLocale;
    this.defaultAgentView = loadDefaultAgentView(context);
    const chatPrefs = loadChatTextSettings(context);
    this.chatTextSize = chatPrefs.textSize;
    this.chatFontStyle = chatPrefs.fontStyle;
    this.chatLineSpacing = chatPrefs.lineSpacing;
    const voicePrefs = loadVoiceSettings(context);
    this.voiceDictationEnabled = voicePrefs.enabled;
    this.voiceDictationMode = voicePrefs.mode;
    this.voiceTranscribeOn = voicePrefs.transcribeOn;
    this.browserLinkMode = loadBrowserLinkMode(context);
    const termTypography = loadTerminalTypography(context);
    this.terminalLineHeight = termTypography.lineHeight;
    this.terminalFontWeight = termTypography.fontWeight;

    if (saved) {
      this.themeIndex = saved.theme === 'light' ? 1 : saved.theme === 'dark' ? 2 : 0;
      this.terminalFont = saved.terminalFontSize || this.terminalFont;
      this.terminalFontFamily = normalizeTerminalFontFamily(saved.terminalFontFamily);
      this.splitLayout = normalizeSplitLayout(saved.splitLayout);
      this.smartRail = saved.smartRail;
      this.hiddenKeys = saved.hiddenTerminalKeys.slice();
      this.liveViewEnabled = saved.liveViewEnabled;
      this.privacyPolicyAccepted = saved.privacyPolicyAccepted === true;
      this.diagnosticLogsEnabled = saved.diagnosticLogsEnabled === true;
      this.keepScreenOn = saved.keepScreenOn;
      this.hapticsEnabled = saved.hapticsEnabled;
      this.biometricGuardEnabled = saved.biometricGuardEnabled;
      this.notificationsEnabled = saved.notificationsEnabled;
      this.notifyOnlyWhenDesktopAway = saved.notifyOnlyWhenDesktopAway;
      this.notifyOnlyWhenAgentNeedsInput = saved.notifyOnlyWhenAgentNeedsInput;
      this.notifySound = saved.notifySound;
      this.notifySuppressWhileViewing = saved.notifySuppressWhileViewing;
      this.onboardingCompleted = saved.onboardingCompleted;
      this.demoModeEnabled = DEMO_MODE_AVAILABLE ? saved.demoModeEnabled : false;
      this.demoSessionFilter = saved.demoSessionFilter;
    }

    this.syncDiagnosticLogging();

    if (kits) {
      void this.refreshLiveViewSupport();
    }

    this.applyTheme();
    return saved;
  }

  themeName(i: number): string {
    const safe = Math.max(0, Math.min(2, i));
    if (safe === 1) {
      return t('settings.appearance.theme.light');
    }
    if (safe === 2) {
      return t('settings.appearance.theme.dark');
    }
    return t('settings.appearance.theme.system');
  }

  completeOnboarding(): void {
    this.onboardingCompleted = true;
    void this.kits?.settings.patch({ onboardingCompleted: true });
    this.bridge.notify();
  }

  setThemeIndex(index: number): void {
    this.themeIndex = index;
    this.applyTheme();
    const theme: ThemePreference = index === 1 ? 'light' : index === 2 ? 'dark' : 'system';
    void this.kits?.settings.patch({ theme: theme });
    this.bridge.notify();
  }

  applyTheme(): void {
    if (!this.context) {
      return;
    }
    const modes: ConfigurationConstant.ColorMode[] = [
      ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET,
      ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT,
      ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    ];
    const safe = Math.max(0, Math.min(2, this.themeIndex));
    try {
      this.context.getApplicationContext().setColorMode(modes[safe]);
    } catch {
      // Ignore color mode update errors on unsupported contexts
    }
  }

  async applyLanguageChange(locale: string): Promise<string> {
    const pref = normalizeUiLanguagePreference(locale, 'system');
    const resolved = await setHarmonyLocale(pref, this.context ?? undefined);
    this.languagePreference = pref;
    this.language = resolved;
    if (this.kits) {
      await this.kits.settings.setUiLanguagePreference(pref);
      await this.kits.refreshWidgetLocale();
    }
    return resolved;
  }

  syncSystemLocale(resolvedLocale: string): void {
    if (this.languagePreference !== 'system') {
      return;
    }
    this.language = resolvedLocale;
  }

  setTerminalFont(size: number): void {
    const clamped = terminalFontPxForScale(terminalTextScaleForPx(size));
    this.terminalFont = clamped;
    void this.kits?.settings.patch({ terminalFontSize: clamped });
    this.bridge.notify();
  }

  setTerminalFontFamily(family: string): void {
    const normalized = normalizeTerminalFontFamily(family);
    this.terminalFontFamily = normalized;
    void this.kits?.settings.patch({ terminalFontFamily: normalized });
    this.bridge.notify();
  }

  setDefaultAgentView(view: DefaultAgentViewPreference): void {
    const normalized = normalizeDefaultAgentView(view, 'terminal');
    if (this.defaultAgentView === normalized) {
      return;
    }
    this.defaultAgentView = normalized;
    void saveDefaultAgentView(normalized, this.context ?? undefined);
    this.bridge.notify();
  }

  setChatTextSize(size: number): void {
    const normalized = normalizeChatTextSize(size);
    if (this.chatTextSize === normalized) {
      return;
    }
    this.chatTextSize = normalized;
    void saveChatTextSettings({
      textSize: this.chatTextSize,
      fontStyle: this.chatFontStyle,
      lineSpacing: this.chatLineSpacing
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setChatFontStyle(style: ChatFontStylePreference): void {
    const normalized = normalizeChatFontStyle(style);
    if (this.chatFontStyle === normalized) {
      return;
    }
    this.chatFontStyle = normalized;
    void saveChatTextSettings({
      textSize: this.chatTextSize,
      fontStyle: this.chatFontStyle,
      lineSpacing: this.chatLineSpacing
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setChatLineSpacing(spacing: ChatLineSpacingPreference): void {
    const normalized = normalizeChatLineSpacing(spacing);
    if (this.chatLineSpacing === normalized) {
      return;
    }
    this.chatLineSpacing = normalized;
    void saveChatTextSettings({
      textSize: this.chatTextSize,
      fontStyle: this.chatFontStyle,
      lineSpacing: this.chatLineSpacing
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  resetChatTextSettings(): void {
    const defaults = defaultChatTextSettings();
    this.chatTextSize = defaults.textSize;
    this.chatFontStyle = defaults.fontStyle;
    this.chatLineSpacing = defaults.lineSpacing;
    void saveChatTextSettings(defaults, this.context ?? undefined);
    this.bridge.notify();
  }

  setVoiceDictationEnabled(enabled: boolean): void {
    if (this.voiceDictationEnabled === enabled) {
      return;
    }
    this.voiceDictationEnabled = enabled;
    void saveVoiceSettings({
      enabled: this.voiceDictationEnabled,
      mode: this.voiceDictationMode,
      transcribeOn: this.voiceTranscribeOn
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setVoiceDictationMode(mode: VoiceDictationModePreference): void {
    const normalized = normalizeVoiceDictationMode(mode);
    if (this.voiceDictationMode === normalized) {
      return;
    }
    this.voiceDictationMode = normalized;
    void saveVoiceSettings({
      enabled: this.voiceDictationEnabled,
      mode: this.voiceDictationMode,
      transcribeOn: this.voiceTranscribeOn
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setVoiceTranscribeOn(target: VoiceTranscribeOnPreference): void {
    const normalized = normalizeVoiceTranscribeOn(target);
    if (this.voiceTranscribeOn === normalized) {
      return;
    }
    this.voiceTranscribeOn = normalized;
    void saveVoiceSettings({
      enabled: this.voiceDictationEnabled,
      mode: this.voiceDictationMode,
      transcribeOn: this.voiceTranscribeOn
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setBrowserLinkMode(mode: BrowserLinkModePreference): void {
    const normalized = normalizeBrowserLinkMode(mode, 'ask');
    if (this.browserLinkMode === normalized) {
      return;
    }
    this.browserLinkMode = normalized;
    void saveBrowserLinkMode(normalized, this.context ?? undefined);
    this.bridge.notify();
  }

  setTerminalLineHeight(lineHeight: number): void {
    const normalized = normalizeTerminalLineHeight(lineHeight);
    if (this.terminalLineHeight === normalized) {
      return;
    }
    this.terminalLineHeight = normalized;
    void saveTerminalTypography({
      lineHeight: this.terminalLineHeight,
      fontWeight: this.terminalFontWeight
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setTerminalFontWeight(weight: TerminalFontWeightPreference): void {
    const normalized = normalizeTerminalFontWeight(weight);
    if (this.terminalFontWeight === normalized) {
      return;
    }
    this.terminalFontWeight = normalized;
    void saveTerminalTypography({
      lineHeight: this.terminalLineHeight,
      fontWeight: this.terminalFontWeight
    }, this.context ?? undefined);
    this.bridge.notify();
  }

  setSmartRail(enabled: boolean): void {
    this.smartRail = enabled;
    void this.kits?.settings.patch({ smartRail: enabled });
    this.bridge.notify();
  }

  toggleHiddenKey(keyId: string, show: boolean): void {
    this.hiddenKeys = this.hiddenKeys.filter((id: string) => id !== keyId);
    if (!show) {
      this.hiddenKeys = this.hiddenKeys.concat(keyId);
    }
    void this.kits?.settings.patch({ hiddenTerminalKeys: this.hiddenKeys.slice() });
    this.bridge.notify();
  }

  addCustomTerminalKey(label: string, sequence: string, enter: boolean): void {
    const cleanLabel = label.trim();
    if (!cleanLabel || sequence.length === 0) {
      return;
    }
    const nextItem: TerminalCustomKey = {
      id: util.generateRandomUUID(),
      label: cleanLabel,
      sequence: sequence,
      enter: enter
    };
    this.customTerminalKeys = this.customTerminalKeys.concat(nextItem);
    void this.kits?.settings.saveCustomTerminalKeys(this.customTerminalKeys);
    this.bridge.notify();
  }

  removeCustomTerminalKey(id: string): void {
    const next = this.customTerminalKeys.filter((item: TerminalCustomKey) => item.id !== id);
    if (next.length === this.customTerminalKeys.length) {
      return;
    }
    this.customTerminalKeys = next;
    void this.kits?.settings.saveCustomTerminalKeys(this.customTerminalKeys);
    this.bridge.notify();
  }

  setSplitLayout(layout: string): void {
    const normalized = normalizeSplitLayout(layout);
    this.splitLayout = normalized;
    void this.kits?.settings.patch({ splitLayout: normalized });
    this.bridge.notify();
  }

  setKeepScreenOn(enabled: boolean): void {
    this.keepScreenOn = enabled;
    void this.kits?.keepAwake.setKeepScreenOn(enabled);
    void this.kits?.settings.patch({ keepScreenOn: enabled });
    this.bridge.notify();
  }

  setHapticsEnabled(enabled: boolean): void {
    this.hapticsEnabled = enabled;
    this.kits?.haptics.setEnabled(enabled);
    void this.kits?.settings.patch({ hapticsEnabled: enabled });
    this.bridge.notify();
  }

  setBiometricGuardEnabled(enabled: boolean): void {
    this.biometricGuardEnabled = enabled;
    void this.kits?.settings.patch({ biometricGuardEnabled: enabled });
    this.bridge.notify();
  }

  async refreshLiveViewSupport(): Promise<boolean> {
    if (!this.kits) {
      return false;
    }
    try {
      const supported = await this.kits.liveView.isSupported();
      const issue = this.kits.liveView.getSupportIssue();
      const changed = supported !== this.liveViewSupported || issue !== this.liveViewSupportIssue;
      this.liveViewSupported = supported;
      this.liveViewSupportIssue = issue;
      if (changed) {
        this.bridge.notify();
      }
      return supported;
    } catch {
      return this.liveViewSupported;
    }
  }

  setLiveViewEnabled(enabled: boolean): void {
    this.liveViewEnabled = enabled;
    void this.kits?.settings.patch({ liveViewEnabled: enabled });
    if (enabled) {
      void this.refreshLiveViewSupport();
    }
    this.onLiveViewChanged();
    this.bridge.notify();
  }

  private syncDiagnosticLogging(): void {
    const shouldEnable = this.privacyPolicyAccepted && this.diagnosticLogsEnabled;
    diagnosticLogService.setEnabled(shouldEnable);
    if (shouldEnable && this.context) {
      diagnosticLogService.init(this.context);
    }
  }

  async acceptPrivacyPolicy(): Promise<void> {
    this.privacyPolicyAccepted = true;
    this.syncDiagnosticLogging();
    if (this.kits) {
      await this.kits.settings.patch({ privacyPolicyAccepted: true });
    }
    this.bridge.notify();
  }

  setDiagnosticLogsEnabled(enabled: boolean): void {
    this.diagnosticLogsEnabled = enabled;
    this.syncDiagnosticLogging();
    void this.kits?.settings.patch({ diagnosticLogsEnabled: enabled });
    this.bridge.notify();
  }

  setDemoModeEnabled(enabled: boolean): void {
    const effective = DEMO_MODE_AVAILABLE ? enabled : false;
    this.demoModeEnabled = effective;
    if (DEMO_MODE_AVAILABLE) {
      void this.kits?.settings.patch({ demoModeEnabled: effective });
    }
    this.onLiveViewChanged();
    this.bridge.notifyImmediate('all');
  }

  setDemoSessionFilter(filter: string): void {
    const clean = filter.trim();
    this.demoSessionFilter = clean;
    void this.kits?.settings.patch({ demoSessionFilter: clean });
    this.bridge.notifyImmediate('all');
  }

  buildNotificationDeliveryPrefs(): NotificationDeliveryPreferences {
    return {
      onlyWhenDesktopAway: this.notifyOnlyWhenDesktopAway,
      onlyWhenAgentNeedsInput: this.notifyOnlyWhenAgentNeedsInput,
      sound: this.notifySound,
      suppressWhileViewing: this.notifySuppressWhileViewing
    };
  }

  setNotifyOnlyWhenDesktopAway(enabled: boolean): void {
    this.notifyOnlyWhenDesktopAway = enabled;
    this.onDeliveryPrefsChanged(this.buildNotificationDeliveryPrefs());
    void this.kits?.settings.patch({ notifyOnlyWhenDesktopAway: enabled });
    this.bridge.notify();
  }

  setNotifyOnlyWhenAgentNeedsInput(enabled: boolean): void {
    this.notifyOnlyWhenAgentNeedsInput = enabled;
    this.onDeliveryPrefsChanged(this.buildNotificationDeliveryPrefs());
    void this.kits?.settings.patch({ notifyOnlyWhenAgentNeedsInput: enabled });
    this.bridge.notify();
  }

  setNotifySuppressWhileViewing(enabled: boolean): void {
    this.notifySuppressWhileViewing = enabled;
    this.onDeliveryPrefsChanged(this.buildNotificationDeliveryPrefs());
    void this.kits?.settings.patch({ notifySuppressWhileViewing: enabled });
    this.bridge.notify();
  }

  setNotifySound(enabled: boolean): void {
    this.notifySound = enabled;
    this.onDeliveryPrefsChanged(this.buildNotificationDeliveryPrefs());
    void this.kits?.settings.patch({ notifySound: enabled });
    this.bridge.notify();
  }

  setNotificationsEnabledState(enabled: boolean): void {
    this.notificationsEnabled = enabled;
    this.onNotificationsEnabledChanged(enabled);
    void this.kits?.settings.patch({ notificationsEnabled: enabled });
    this.onLiveViewChanged();
    this.bridge.notify();
  }

  async requireBiometricIfEnabled(title: string, reason: string): Promise<boolean> {
    if (!this.biometricGuardEnabled || !this.kits) {
      return true;
    }
    const availability = await this.kits.auth.isAvailable();
    if (!availability.available) {
      return true;
    }
    const res = await this.kits.auth.authenticate({
      title: title,
      reason: reason,
      allowPinFallback: true
    });
    if (!res.authenticated && !res.cancelled && res.message) {
      this.bridge.setBanner(res.message, true);
    }
    return res.authenticated;
  }
}

import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import {
  refreshOrcaWidgetLocale,
  syncOrcaWidgetSummary
} from '../formability/OrcaFormAbility';
import { initHarmonyI18n, resolveHarmonyLocale, setHarmonyLocale } from '../i18n/harmony-i18n';
import { PushKitController } from '../notifications/push-kit-controller';
import { SettingsStore } from '../persistence/settings-store';
import {
  getWindowStorageString,
  setWindowStorageString,
  WINDOW_STORAGE_KEYS
} from '../state/WindowStorageKeys';
import { HarmonyAppLinkingService } from './app-linking-service';
import { HarmonyAuthKitService } from './auth-kit-service';
import {
  continuationStateService,
  HarmonyContinuationStateService
} from './continuation-state-service';
import { OrcaCardSummaryInput, SystemKitsFacade } from './contracts';
import { HarmonyDictationService } from './dictation-service';
import { HarmonyFilePickerService } from './file-picker-service';
import { HarmonyHapticsService } from './haptics-service';
import { HarmonyKeepAwakeService } from './keep-awake-service';
import {
  HarmonyKnockShareContextService,
  knockShareContextService
} from './knock-share-context-service';
import { HarmonyLiveViewService } from './live-view-service';
import { HarmonyPasteboardService } from './pasteboard-service';
import { HarmonyPdfExportService } from './pdf-export-service';
import { HarmonyPhotoPickerService } from './photo-picker-service';
import { HarmonyScanKitService } from './scan-kit-service';
import {
  HarmonyServiceCollaborationService,
  serviceCollaborationService
} from './service-collaboration-service';
import { HarmonyShareKitService } from './share-kit-service';

export interface ContinuationSnapshot {
  activeTab: string;
  hostId: string;
  worktreeId: string;
  paneKey: string;
}

export interface PartialContinuationSnapshot {
  activeTab?: string;
  hostId?: string;
  worktreeId?: string;
  paneKey?: string;
}

export class DefaultSystemKitsFacade implements SystemKitsFacade {
  readonly auth: HarmonyAuthKitService = new HarmonyAuthKitService();
  readonly files: HarmonyFilePickerService = new HarmonyFilePickerService();
  readonly photos: HarmonyPhotoPickerService = new HarmonyPhotoPickerService();
  readonly pasteboard: HarmonyPasteboardService = new HarmonyPasteboardService();
  readonly scan: HarmonyScanKitService = new HarmonyScanKitService();
  readonly dictation: HarmonyDictationService = new HarmonyDictationService();
  readonly haptics: HarmonyHapticsService = new HarmonyHapticsService();
  readonly keepAwake: HarmonyKeepAwakeService = new HarmonyKeepAwakeService();
  readonly share: HarmonyShareKitService = new HarmonyShareKitService();
  readonly pdf: HarmonyPdfExportService;
  readonly appLinking: HarmonyAppLinkingService = new HarmonyAppLinkingService();
  readonly liveView: HarmonyLiveViewService = new HarmonyLiveViewService();
  readonly push: PushKitController = new PushKitController();
  readonly settings: SettingsStore = new SettingsStore();
  readonly continuationState: HarmonyContinuationStateService = continuationStateService;
  readonly serviceCollaboration: HarmonyServiceCollaborationService = serviceCollaborationService;
  readonly knockShare: HarmonyKnockShareContextService = knockShareContextService;

  private initialized: boolean = false;
  private initInFlight: boolean = false;
  private initPromise: Promise<void> = Promise.resolve();
  private appContext: common.UIAbilityContext | null = null;
  private localeListeners: Array<(resolvedLocale: string) => void> = [];
  private widgetRefreshHandler: (() => Promise<void>) | null = null;
  private continuation: ContinuationSnapshot = {
    activeTab: 'feed',
    hostId: '',
    worktreeId: '',
    paneKey: ''
  };

  constructor() {
    this.pdf = new HarmonyPdfExportService(this.share);
  }

  attachWindow(mainWindow: window.Window): void {
    this.keepAwake.attachWindow(mainWindow);
  }

  isInitialized(): boolean {
    return this.initialized;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    this.appContext = context;
    if (this.initialized) {
      return;
    }
    if (this.initInFlight) {
      await this.initPromise;
      return;
    }
    this.initInFlight = true;
    const pending = this.bootstrap(context);
    this.initPromise = pending;
    try {
      await pending;
    } finally {
      this.initInFlight = false;
    }
  }

  subscribeLocaleChange(listener: (resolvedLocale: string) => void): () => void {
    this.localeListeners.push(listener);
    return () => {
      const idx = this.localeListeners.indexOf(listener);
      if (idx >= 0) {
        this.localeListeners.splice(idx, 1);
      }
    };
  }

  async handleSystemLanguageChange(systemLanguage: string): Promise<void> {
    if (this.initInFlight) {
      try {
        await this.initPromise;
      } catch {
        // Continue with best-effort locale refresh
      }
    }
    if (this.settings.getUiLanguagePreference() !== 'system') {
      return;
    }
    const resolved = resolveHarmonyLocale('system', systemLanguage);
    await setHarmonyLocale(resolved, this.appContext ?? undefined, false);
    setWindowStorageString(WINDOW_STORAGE_KEYS.SYSTEM_LOCALE, resolved);
    await this.refreshWidgetLocale();
    for (let i = 0; i < this.localeListeners.length; i++) {
      this.localeListeners[i](resolved);
    }
  }

  /**
   * Push live host/agent/approval counts to any pinned Form Kit desktop cards.
   * Safe no-op before initialization or when no widgets are pinned.
   */
  async syncWidgetSummary(summary: OrcaCardSummaryInput): Promise<number> {
    if (!this.appContext) {
      return 0;
    }
    try {
      return await syncOrcaWidgetSummary(this.appContext, summary);
    } catch {
      return 0;
    }
  }

  async refreshWidgetLocale(): Promise<number> {
    if (!this.appContext) {
      return 0;
    }
    try {
      return await refreshOrcaWidgetLocale(this.appContext);
    } catch {
      return 0;
    }
  }

  setWidgetRefreshHandler(handler: (() => Promise<void>) | null): void {
    this.widgetRefreshHandler = handler;
  }

  async triggerSilentWidgetRefresh(context?: common.Context): Promise<void> {
    if (this.widgetRefreshHandler) {
      try {
        await this.widgetRefreshHandler();
        return;
      } catch {
        // Fall through to persisted state refresh
      }
    }
    const targetContext = context ?? this.appContext;
    if (!targetContext) {
      return;
    }
    try {
      await refreshOrcaWidgetLocale(targetContext);
    } catch {
      // Best-effort silent widget refresh
    }
  }

  /**
   * Record active tab / host / session context for cross-device Continuation.
   */
  updateContinuationState(patch: PartialContinuationSnapshot): void {
    if (typeof patch.activeTab === 'string' && patch.activeTab.length > 0) {
      this.continuation.activeTab = patch.activeTab;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_ACTIVE_TAB, patch.activeTab);
    }
    if (typeof patch.hostId === 'string') {
      this.continuation.hostId = patch.hostId;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_HOST_ID, patch.hostId);
    }
    if (typeof patch.worktreeId === 'string') {
      this.continuation.worktreeId = patch.worktreeId;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_WORKTREE_ID, patch.worktreeId);
    }
    if (typeof patch.paneKey === 'string') {
      this.continuation.paneKey = patch.paneKey;
      setWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_PANE_KEY, patch.paneKey);
    }
    this.continuationState.updateState({
      activeTab: patch.activeTab,
      hostId: patch.hostId,
      worktreeId: patch.worktreeId,
      paneKey: patch.paneKey
    });
  }

  getContinuationState(): ContinuationSnapshot {
    const storedTab = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_ACTIVE_TAB);
    const storedHostId = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_HOST_ID);
    const storedWorktreeId = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_WORKTREE_ID);
    const storedPaneKey = getWindowStorageString(WINDOW_STORAGE_KEYS.CONTINUE_PANE_KEY);
    return {
      activeTab: storedTab && storedTab.length > 0 ? storedTab : this.continuation.activeTab,
      hostId: typeof storedHostId === 'string' ? storedHostId : this.continuation.hostId,
      worktreeId: typeof storedWorktreeId === 'string' ? storedWorktreeId : this.continuation.worktreeId,
      paneKey: typeof storedPaneKey === 'string' ? storedPaneKey : this.continuation.paneKey
    };
  }

  private async bootstrap(context: common.UIAbilityContext): Promise<void> {
    this.files.setContext(context);
    this.dictation.setContext(context);
    this.share.setContext(context);
    this.pdf.setContext(context);
    this.liveView.setContext(context);
    this.continuationState.setContext(context);
    this.serviceCollaboration.setContext(context);
    this.settings.init(context);

    const loaded = await this.settings.load();
    const resolvedLocale = await initHarmonyI18n(context, this.settings.getUiLanguagePreference());
    setWindowStorageString(WINDOW_STORAGE_KEYS.SYSTEM_LOCALE, resolvedLocale);

    try {
      const mode = loaded.theme === 'light'
        ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
        : loaded.theme === 'dark'
          ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
          : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
      context.getApplicationContext().setColorMode(mode);
    } catch {
      // Best-effort color mode sync
    }

    this.haptics.setEnabled(loaded.hapticsEnabled);
    await this.keepAwake.setKeepScreenOn(loaded.keepScreenOn);

    // Non-blocking best-effort initialization for Push Kit and Deferred AppLinking
    this.push.initialize().catch(() => {});
    this.appLinking.checkDeferredLink().catch(() => {});

    this.initialized = true;
  }
}

export const systemKits: DefaultSystemKitsFacade = new DefaultSystemKitsFacade();

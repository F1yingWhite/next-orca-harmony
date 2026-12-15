import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { deviceInfo } from '@kit.BasicServicesKit';
import { rpc } from '@kit.IPCKit';
import { computeBreakpoint } from '../navigation/Routes';
import { registerFallbackUIContext } from '../ui/Feedback';
import { QUICK_REPLY_INPUT_KEY } from '../notifications/local-notification-controller';
import { nextNotificationTapIntent, notificationRoutes } from '../notifications/notification-route';
import { diagnosticLogService } from '../platform/diagnostic-log-service';
import { systemKits } from '../platform/system-kits-facade';
import { cancelAgentTurnFromWidget } from '../state/AppStore';
import { botAvatarRegistry } from '../state/BotAvatarRegistry';
import {
  setWindowBreakpointStorage,
  setWindowStorageBoolean,
  setWindowStorageNumber,
  setWindowStorageString,
  WINDOW_STORAGE_KEYS
} from '../state/WindowStorageKeys';
import { embeddedTailscaleBridge } from '../tailscale/embedded-tailscale-bridge';
import { embeddedTailscaleService } from '../tailscale/embedded-tailscale-service';
import { appLifecycleBus, networkMonitor } from '../transport/network-monitor';
import { networkBoostObserver } from '../transport/network-boost-observer';
import { registerTailscaleBridge } from '../transport/tailscale-bridge';

interface FormRouterPayload {
  source?: string;
  targetTab?: string;
  targetUri?: string;
  hostId?: string;
  worktreeId?: string;
  paneKey?: string;
}

interface WidgetCancelTurnPayload {
  hostId?: string;
  worktreeId?: string;
  paneKey?: string;
}

const FLOATING_DECOR_FALLBACK_VP = 40;
const FULLSCREEN_STATUS_BAR_FALLBACK_VP = 38;
const WINDOW_INSET_RESYNC_DELAY_MS = 150;

class CalleeVoidParcelable implements rpc.Parcelable {
  marshalling(_dataOut: rpc.MessageSequence): boolean {
    return true;
  }

  unmarshalling(_dataIn: rpc.MessageSequence): boolean {
    return true;
  }
}

export default class EntryAbility extends UIAbility {
  private mainWin: window.Window | null = null;
  private currentColorMode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  private currentSystemLanguage: string = '';
  private foldListenerRegistered: boolean = false;
  private deferredServicesStarted: boolean = false;
  private deferredServicesTimer: number = -1;
  private insetResyncTimer: number = -1;
  private rawStatusBarHeightVp: number = 0;
  private lastKnownFullscreenStatusBarHeightVp: number = 0;
  private currentWindowStatus: window.WindowStatusType = window.WindowStatusType.UNDEFINED;
  private currentDecorHeightVp: number = 0;
  private layoutFullScreenActive: boolean = false;
  private lastLoggedEffectiveStatusBarVp: number = -1;
  private readonly foldStatusHandler = (status: display.FoldStatus): void => {
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.FOLD_STATUS, status);
  };
  private readonly avoidAreaHandler = (data: window.AvoidAreaOptions): void => {
    if (!this.mainWin) {
      return;
    }
    if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
      this.rawStatusBarHeightVp = this.pxToVp(this.mainWin, data.area.topRect.height);
      this.syncEffectiveStatusBarHeight();
    } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
      setWindowStorageNumber(
        WINDOW_STORAGE_KEYS.NAV_INDICATOR_HEIGHT_VP,
        this.pxToVp(this.mainWin, data.area.bottomRect.height)
      );
    } else if (data.type === window.AvoidAreaType.TYPE_CUTOUT) {
      setWindowStorageNumber(
        WINDOW_STORAGE_KEYS.CUTOUT_LEFT_VP,
        this.pxToVp(this.mainWin, data.area.leftRect.width)
      );
      setWindowStorageNumber(
        WINDOW_STORAGE_KEYS.CUTOUT_RIGHT_VP,
        this.pxToVp(this.mainWin, data.area.rightRect.width)
      );
    }
  };
  private readonly windowSizeHandler = (size: window.Size): void => {
    if (!this.mainWin) {
      return;
    }
    const widthVp = this.pxToVp(this.mainWin, size.width);
    const heightVp = this.pxToVp(this.mainWin, size.height);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_WIDTH_VP, widthVp);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_VP, heightVp);
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_COMPACT, heightVp > 0 && heightVp < 500);
    setWindowBreakpointStorage(computeBreakpoint(widthVp));
    this.syncAvoidAreas(this.mainWin);
    this.syncKeyboardAvoidMode(this.mainWin);
  };
  private readonly windowStatusHandler = (status: window.WindowStatusType): void => {
    if (!this.mainWin) {
      return;
    }
    this.applyWindowStatus(this.mainWin, status, true);
    this.syncAvoidAreas(this.mainWin);
    this.syncWindowMetrics(this.mainWin);
    this.scheduleInsetResync();
  };
  private readonly refreshWidgetCalleeHandler = (_data: rpc.MessageSequence): rpc.Parcelable => {
    diagnosticLogService.info('OrcaWidget', 'callee refreshWidget invoked');
    void systemKits.triggerSilentWidgetRefresh(this.context);
    return new CalleeVoidParcelable();
  };
  private readonly cancelAgentTurnCalleeHandler = (data: rpc.MessageSequence): rpc.Parcelable => {
    let hostId = '';
    let worktreeId = '';
    let paneKey = '';
    try {
      const raw = data.readString();
      if (raw && raw.length > 0) {
        const parsed = JSON.parse(raw) as WidgetCancelTurnPayload;
        if (parsed && typeof parsed === 'object') {
          hostId = typeof parsed.hostId === 'string' ? parsed.hostId : '';
          worktreeId = typeof parsed.worktreeId === 'string' ? parsed.worktreeId : '';
          paneKey = typeof parsed.paneKey === 'string' ? parsed.paneKey : '';
        }
      }
    } catch {
      // Ignore malformed widget call payload
    }
    diagnosticLogService.info(
      'OrcaWidget',
      `callee cancelAgentTurn invoked hostId=${hostId} worktreeId=${worktreeId} paneKey=${paneKey}`
    );
    void cancelAgentTurnFromWidget(hostId, worktreeId, paneKey).then((handled: boolean) => {
      if (!handled) {
        void systemKits.triggerSilentWidgetRefresh(this.context);
      }
    }).catch(() => {
      void systemKits.triggerSilentWidgetRefresh(this.context);
    });
    return new CalleeVoidParcelable();
  };

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    diagnosticLogService.info('OrcaLifecycle', `onCreate launchReason=${launchParam.launchReason}`);
    try {
      this.callee.on('refreshWidget', this.refreshWidgetCalleeHandler);
    } catch {
      // Ignore if callee registration is unavailable
    }
    try {
      this.callee.on('cancelAgentTurn', this.cancelAgentTurnCalleeHandler);
    } catch {
      // Ignore if callee registration is unavailable
    }
    this.configureArkWebEngine();
    if (this.context.cacheDir) {
      botAvatarRegistry.init(this.context.cacheDir);
    }
    this.currentColorMode = this.context.config?.colorMode ?? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    this.currentSystemLanguage = (this.context.config?.language ?? '').trim();
    setWindowStorageBoolean(
      WINDOW_STORAGE_KEYS.IS_DARK_MODE,
      this.currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
    );
    void systemKits.init(this.context).then(() => {
      const updatedMode = this.context.config?.colorMode ?? this.currentColorMode;
      if (updatedMode !== this.currentColorMode) {
        this.currentColorMode = updatedMode;
        setWindowStorageBoolean(
          WINDOW_STORAGE_KEYS.IS_DARK_MODE,
          this.currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        );
        this.applySystemBarAppearance();
      }
    }).catch(() => {});
    if (launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION) {
      this.restoreContinuation(want);
      return;
    }
    this.handleIncomingWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION) {
      this.restoreContinuation(want);
      return;
    }
    this.handleIncomingWant(want);
  }

  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    return systemKits.continuationState.prepareContinue(this.context, wantParam);
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    if (newConfig.colorMode !== undefined) {
      this.currentColorMode = newConfig.colorMode;
      setWindowStorageBoolean(
        WINDOW_STORAGE_KEYS.IS_DARK_MODE,
        this.currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
      );
      this.applySystemBarAppearance();
    }
    if (typeof newConfig.language === 'string') {
      const lang = newConfig.language.trim();
      if (lang.length > 0 && lang !== this.currentSystemLanguage) {
        this.currentSystemLanguage = lang;
        void systemKits.handleSystemLanguageChange(lang);
      }
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.rawStatusBarHeightVp = 0;
    this.lastKnownFullscreenStatusBarHeightVp = 0;
    this.currentWindowStatus = window.WindowStatusType.UNDEFINED;
    this.currentDecorHeightVp = 0;
    this.layoutFullScreenActive = false;
    this.lastLoggedEffectiveStatusBarVp = -1;
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.STATUS_BAR_HEIGHT_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.NAV_INDICATOR_HEIGHT_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.CUTOUT_LEFT_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.CUTOUT_RIGHT_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_WIDTH_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_VP, 0);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_STATUS, window.WindowStatusType.UNDEFINED);
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_FLOATING_WINDOW, false);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.DECOR_HEIGHT_VP, 0);
    setWindowBreakpointStorage('sm');
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_FOLDABLE, false);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.FOLD_STATUS, 0);
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_2IN1, this.is2in1Device());
    this.syncFoldableState();
    windowStage.getMainWindow().then((mainWindow: window.Window) => {
      this.mainWin = mainWindow;
      systemKits.attachWindow(mainWindow);
      if (this.is2in1Device()) {
        this.apply2in1WindowPolicy(mainWindow);
        this.syncWindowStatus(mainWindow);
        this.syncAvoidAreas(mainWindow);
        this.syncWindowMetrics(mainWindow);
      } else {
        this.syncWindowStatus(mainWindow, true);
        this.syncAvoidAreas(mainWindow);
        this.syncWindowMetrics(mainWindow);
      }
      this.applySystemBarAppearance();
      this.syncWindowStatus(mainWindow);
      this.syncAvoidAreas(mainWindow);
      this.syncWindowMetrics(mainWindow);
      try {
        mainWindow.on('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore if avoidAreaChange listener registration fails
      }
      try {
        mainWindow.on('windowSizeChange', this.windowSizeHandler);
      } catch {
        // Ignore if windowSizeChange listener registration fails
      }
      try {
        mainWindow.on('windowStatusChange', this.windowStatusHandler);
      } catch {
        // Ignore if windowStatusChange listener registration fails
      }
    }).catch(() => {});
    // Register embedded Tailscale bridge before loading Index so cold-start dials wait for tsnet readiness.
    registerTailscaleBridge(embeddedTailscaleBridge);
    try {
      windowStage.loadContent('pages/Index', () => {
        if (this.mainWin) {
          if (this.is2in1Device()) {
            this.apply2in1WindowPolicy(this.mainWin);
          }
          this.syncWindowStatus(this.mainWin);
          this.syncAvoidAreas(this.mainWin);
          this.syncWindowMetrics(this.mainWin);
          this.syncKeyboardAvoidMode(this.mainWin);
          try {
            registerFallbackUIContext(this.mainWin.getUIContext());
          } catch {
            // Ignore UIContext registration failure
          }
        }
        this.scheduleDeferredServices();
      });
    } catch {
      this.scheduleDeferredServices();
    }
  }

  private scheduleDeferredServices(): void {
    if (this.deferredServicesStarted || this.deferredServicesTimer !== -1) {
      return;
    }
    this.deferredServicesTimer = setTimeout(() => {
      this.deferredServicesTimer = -1;
      if (this.deferredServicesStarted) {
        return;
      }
      this.deferredServicesStarted = true;
      embeddedTailscaleService.init(this.context);
      networkMonitor.start();
      networkBoostObserver.start(() => {
        networkMonitor.notifyExternalHandover();
      });
    }, 0);
  }

  private configureArkWebEngine(): void {
    if (!deviceInfo.apiAvailable(23) || !canIUse('SystemCapability.Web.Webview.Core')) {
      return;
    }
    try {
      webview.WebviewController.setActiveWebEngineVersion(webview.ArkWebEngineVersion.ARKWEB_EVERGREEN);
      diagnosticLogService.info('OrcaWeb', 'ArkWeb active engine set to ARKWEB_EVERGREEN');
    } catch {
      // Ignore if Evergreen engine is unavailable on this device
    }
  }

  private is2in1Device(): boolean {
    try {
      return deviceInfo.deviceType === '2in1';
    } catch {
      return false;
    }
  }

  private vpToPx(win: window.Window, vpValue: number): number {
    if (vpValue <= 0) {
      return 0;
    }
    try {
      return Math.round(win.getUIContext().vp2px(vpValue));
    } catch {
      try {
        const density = display.getDefaultDisplaySync().densityPixels;
        return Math.round(density > 0 ? vpValue * density : vpValue * 3);
      } catch {
        return Math.round(vpValue * 3);
      }
    }
  }

  private apply2in1WindowPolicy(win: window.Window): void {
    try {
      win.setWindowDecorVisible(true);
    } catch {
      // Ignore if window decor control is unavailable
    }
    try {
      const limits: window.WindowLimits = {
        minWidth: this.vpToPx(win, 600),
        minHeight: this.vpToPx(win, 400)
      };
      void win.setWindowLimits(limits).catch(() => {});
    } catch {
      // Ignore if window limits API is unavailable
    }
  }

  private pxToVp(win: window.Window, pxValue: number): number {
    if (pxValue <= 0) {
      return 0;
    }
    try {
      return win.getUIContext().px2vp(pxValue);
    } catch {
      try {
        const density = display.getDefaultDisplaySync().densityPixels;
        return density > 0 ? pxValue / density : pxValue / 3;
      } catch {
        return pxValue / 3;
      }
    }
  }

  private syncKeyboardAvoidMode(win: window.Window): void {
    try {
      win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch {
      // Ignore if UI context is not ready or keyboard avoid mode is unavailable
    }
  }

  private syncEffectiveStatusBarHeight(): void {
    const isFloating = this.currentWindowStatus === window.WindowStatusType.FLOATING;
    let effective = this.rawStatusBarHeightVp;
    if (!this.is2in1Device()) {
      if (isFloating) {
        effective = this.layoutFullScreenActive
          ? Math.max(this.rawStatusBarHeightVp, this.currentDecorHeightVp)
          : 0;
      } else if (this.rawStatusBarHeightVp > 0) {
        this.lastKnownFullscreenStatusBarHeightVp = this.rawStatusBarHeightVp;
        effective = this.rawStatusBarHeightVp;
      } else if (
        this.currentWindowStatus === window.WindowStatusType.FULL_SCREEN ||
        this.currentWindowStatus === window.WindowStatusType.UNDEFINED
      ) {
        effective = this.lastKnownFullscreenStatusBarHeightVp > 0
          ? this.lastKnownFullscreenStatusBarHeightVp
          : FULLSCREEN_STATUS_BAR_FALLBACK_VP;
      } else {
        effective = 0;
      }
    }
    if (effective !== this.lastLoggedEffectiveStatusBarVp) {
      this.lastLoggedEffectiveStatusBarVp = effective;
      diagnosticLogService.info(
        'OrcaWindow',
        `statusBarVp=${effective} raw=${this.rawStatusBarHeightVp} status=${this.currentWindowStatus} fullScreen=${this.layoutFullScreenActive}`
      );
    }
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.STATUS_BAR_HEIGHT_VP, effective);
  }

  private applyLayoutFullScreenPolicy(win: window.Window, shouldFullScreen: boolean): void {
    if (this.is2in1Device()) {
      return;
    }
    void win.setWindowLayoutFullScreen(shouldFullScreen).then(() => {
      if (this.mainWin !== win) {
        return;
      }
      this.layoutFullScreenActive = shouldFullScreen;
      this.syncAvoidAreas(win);
      this.syncWindowMetrics(win);
      this.syncKeyboardAvoidMode(win);
    }).catch(() => {
      if (this.mainWin !== win) {
        return;
      }
      this.syncAvoidAreas(win);
    });
  }

  private scheduleInsetResync(): void {
    if (this.insetResyncTimer !== -1) {
      clearTimeout(this.insetResyncTimer);
      this.insetResyncTimer = -1;
    }
    this.insetResyncTimer = setTimeout(() => {
      this.insetResyncTimer = -1;
      if (!this.mainWin) {
        return;
      }
      this.syncWindowStatus(this.mainWin);
      this.syncAvoidAreas(this.mainWin);
      this.syncWindowMetrics(this.mainWin);
    }, WINDOW_INSET_RESYNC_DELAY_MS);
  }

  private queryDecorHeightVp(win: window.Window, isFloating: boolean): number {
    try {
      const decorVp = win.getWindowDecorHeight();
      if (decorVp > 0) {
        return decorVp;
      }
    } catch {
      // Fall back below when getWindowDecorHeight is unavailable before loadContent or on this device
    }
    return isFloating ? FLOATING_DECOR_FALLBACK_VP : 0;
  }

  private applyWindowStatus(win: window.Window, status: window.WindowStatusType, forceLayoutPolicy: boolean = false): void {
    const statusChanged = this.currentWindowStatus !== status;
    this.currentWindowStatus = status;
    const isFloating = status === window.WindowStatusType.FLOATING;
    this.currentDecorHeightVp = isFloating ? this.queryDecorHeightVp(win, true) : 0;
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_STATUS, status);
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_FLOATING_WINDOW, isFloating);
    setWindowStorageNumber(WINDOW_STORAGE_KEYS.DECOR_HEIGHT_VP, this.currentDecorHeightVp);
    if (!this.is2in1Device() && (forceLayoutPolicy || statusChanged)) {
      this.applyLayoutFullScreenPolicy(win, !isFloating);
    }
    this.syncEffectiveStatusBarHeight();
  }

  private syncWindowStatus(win: window.Window, forceLayoutPolicy: boolean = false): void {
    try {
      const status = win.getWindowStatus();
      this.applyWindowStatus(win, status, forceLayoutPolicy);
    } catch {
      if (forceLayoutPolicy) {
        this.applyLayoutFullScreenPolicy(win, true);
      }
    }
  }

  private syncAvoidAreas(win: window.Window): void {
    try {
      const sysArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.rawStatusBarHeightVp = this.pxToVp(win, sysArea.topRect.height);
      this.syncEffectiveStatusBarHeight();
    } catch {
      // Ignore if TYPE_SYSTEM avoid area is unavailable
    }
    try {
      const navArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      setWindowStorageNumber(
        WINDOW_STORAGE_KEYS.NAV_INDICATOR_HEIGHT_VP,
        this.pxToVp(win, navArea.bottomRect.height)
      );
    } catch {
      // Ignore if TYPE_NAVIGATION_INDICATOR avoid area is unavailable
    }
    try {
      const cutoutArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      setWindowStorageNumber(WINDOW_STORAGE_KEYS.CUTOUT_LEFT_VP, this.pxToVp(win, cutoutArea.leftRect.width));
      setWindowStorageNumber(WINDOW_STORAGE_KEYS.CUTOUT_RIGHT_VP, this.pxToVp(win, cutoutArea.rightRect.width));
    } catch {
      // Ignore if TYPE_CUTOUT avoid area is unavailable
    }
  }

  private syncFoldableState(): void {
    try {
      const foldable = display.isFoldable();
      setWindowStorageBoolean(WINDOW_STORAGE_KEYS.IS_FOLDABLE, foldable);
      if (foldable) {
        setWindowStorageNumber(WINDOW_STORAGE_KEYS.FOLD_STATUS, display.getFoldStatus());
        if (!this.foldListenerRegistered) {
          display.on('foldStatusChange', this.foldStatusHandler);
          this.foldListenerRegistered = true;
        }
      }
    } catch {
      // Ignore if foldable display API is unavailable on this device
    }
  }

  private syncWindowMetrics(win: window.Window): void {
    try {
      const rect = win.getWindowProperties().windowRect;
      const widthVp = this.pxToVp(win, rect.width);
      const heightVp = this.pxToVp(win, rect.height);
      if (widthVp > 0) {
        setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_WIDTH_VP, widthVp);
        setWindowStorageNumber(WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_VP, heightVp);
        setWindowStorageBoolean(WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_COMPACT, heightVp > 0 && heightVp < 500);
        setWindowBreakpointStorage(computeBreakpoint(widthVp));
      }
    } catch {
      // Ignore if window properties are unavailable
    }
  }

  private applySystemBarAppearance(): void {
    if (!this.mainWin || this.is2in1Device()) {
      return;
    }
    const isDark = this.currentColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    const contentColor = isDark ? '#E5FFFFFF' : '#E5000000';
    try {
      void this.mainWin.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: contentColor,
        navigationBarContentColor: contentColor
      });
    } catch {
      // Ignore if system bar properties update fails
    }
  }

  onWindowStageRestore(windowStage: window.WindowStage): void {
    this.onWindowStageCreate(windowStage);
  }

  onForeground(): void {
    diagnosticLogService.info('OrcaLifecycle', 'onForeground');
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.APP_FOREGROUND, true);
    if (this.mainWin) {
      this.syncWindowStatus(this.mainWin, true);
      this.syncAvoidAreas(this.mainWin);
      this.syncWindowMetrics(this.mainWin);
      this.syncKeyboardAvoidMode(this.mainWin);
      this.scheduleInsetResync();
    }
    networkMonitor.start();
    networkBoostObserver.setLowPowerMode(false);
    appLifecycleBus.notifyForeground();
  }

  onBackground(): void {
    diagnosticLogService.info('OrcaLifecycle', 'onBackground');
    setWindowStorageBoolean(WINDOW_STORAGE_KEYS.APP_FOREGROUND, false);
    networkBoostObserver.setLowPowerMode(true);
    appLifecycleBus.notifyBackground();
    void systemKits.dictation.stopListening().catch(() => {});
  }

  onDestroy(): void {
    diagnosticLogService.info('OrcaLifecycle', 'onDestroy');
    try {
      this.callee.off('refreshWidget');
    } catch {
      // Ignore callee cleanup failure
    }
    try {
      this.callee.off('cancelAgentTurn');
    } catch {
      // Ignore callee cleanup failure
    }
    registerFallbackUIContext(null);
    if (this.deferredServicesTimer !== -1) {
      clearTimeout(this.deferredServicesTimer);
      this.deferredServicesTimer = -1;
    }
    if (this.insetResyncTimer !== -1) {
      clearTimeout(this.insetResyncTimer);
      this.insetResyncTimer = -1;
    }
    if (this.foldListenerRegistered) {
      try {
        display.off('foldStatusChange', this.foldStatusHandler);
      } catch {
        // Ignore cleanup failure
      }
      this.foldListenerRegistered = false;
    }
    if (this.mainWin) {
      try {
        this.mainWin.off('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore cleanup failure
      }
      try {
        this.mainWin.off('windowSizeChange', this.windowSizeHandler);
      } catch {
        // Ignore cleanup failure
      }
      try {
        this.mainWin.off('windowStatusChange', this.windowStatusHandler);
      } catch {
        // Ignore cleanup failure
      }
      this.mainWin = null;
    }
    networkMonitor.stop();
    networkBoostObserver.stop();
    systemKits.continuationState.dispose();
    void systemKits.liveView.stopAll();
    diagnosticLogService.dispose();
  }

  private restoreContinuation(want: Want): void {
    const restored = systemKits.continuationState.restoreFromWant(this.context, want);
    if (!restored) {
      return;
    }
    const tab = this.normalizeTab(restored.activeTab);
    if (tab) {
      this.publishTabNavigation(tab);
    }
    if (restored.hostId) {
      notificationRoutes.publish({
        hostId: restored.hostId,
        worktreeId: restored.worktreeId,
        paneKey: restored.paneKey,
        tapIntent: nextNotificationTapIntent()
      });
    }
  }

  private handleIncomingWant(want: Want): void {
    // 1. Direct URI launch (orca://pair, orca://tab/bots, orca://host/..., etc.)
    if (typeof want.uri === 'string' && want.uri.length > 0) {
      if (this.handleOrcaUri(want.uri)) {
        return;
      }
    }

    const parameters = want.parameters;
    if (!parameters) {
      return;
    }

    // 2. Form Kit postCardAction({ action: 'router', params: {...} }) arrives serialized under parameters['params']
    const formPayload = this.parseFormRouterParams(parameters);
    if (formPayload) {
      if (formPayload.targetUri && this.handleOrcaUri(formPayload.targetUri)) {
        return;
      }
      const formTab = this.normalizeTab(formPayload.targetTab);
      if (formTab) {
        this.publishTabNavigation(formTab);
        return;
      }
      if (formPayload.hostId) {
        const worktreeId = formPayload.worktreeId || '';
        const paneKey = formPayload.paneKey || '';
        systemKits.updateContinuationState({ hostId: formPayload.hostId, worktreeId, paneKey });
        notificationRoutes.publish({
          hostId: formPayload.hostId,
          worktreeId,
          paneKey,
          tapIntent: nextNotificationTapIntent()
        });
        return;
      }
    }

    // 3. HarmonyOS App Icon Quick Shortcuts (shortcuts_config.json)
    const shortcutUri = this.readStringParam(parameters, 'targetUri');
    if (shortcutUri && this.handleOrcaUri(shortcutUri)) {
      return;
    }

    const shortcutAction = this.readStringParam(parameters, 'shortcutAction');
    if (shortcutAction === 'pair') {
      this.handleOrcaUri('orca://pair');
      return;
    }

    const directTab = this.normalizeTab(parameters['targetTab']) || this.normalizeTab(shortcutAction);
    if (directTab) {
      this.publishTabNavigation(directTab);
      return;
    }

    // 4. Local Notification / LiveView tap parameters
    const hostId = this.readStringParam(parameters, 'hostId');
    if (!hostId) {
      return;
    }
    const worktreeId = this.readStringParam(parameters, 'worktreeId');
    const paneKey = this.readStringParam(parameters, 'paneKey');
    const botId = this.readStringParam(parameters, 'botId');
    const paneIntent = this.readStringParam(parameters, 'paneIntent') || nextNotificationTapIntent();
    const replyText = this.extractNotificationReplyText(parameters);
    systemKits.updateContinuationState({ hostId, worktreeId, paneKey });
    notificationRoutes.publish({
      hostId,
      worktreeId,
      paneKey,
      botId: botId || undefined,
      replyText: replyText || undefined,
      tapIntent: paneIntent
    });
  }

  private handleOrcaUri(uri: string): boolean {
    const trimmed = uri.trim();
    if (!trimmed) {
      return false;
    }

    // Support orca://tab/feed | orca://tab/bots | orca://tab/agents
    const tabMatch = trimmed.match(/^orca:\/\/tab\/([a-zA-Z0-9_-]+)/i);
    if (tabMatch && tabMatch[1]) {
      const normalized = this.normalizeTab(tabMatch[1]);
      if (normalized) {
        this.publishTabNavigation(normalized);
        return true;
      }
    }

    const deepLink = systemKits.appLinking.parseDeepLink(trimmed);
    if (!deepLink) {
      return false;
    }
    systemKits.appLinking.publishDeepLink(deepLink);
    if (deepLink.hostId) {
      systemKits.updateContinuationState({
        hostId: deepLink.hostId,
        worktreeId: deepLink.worktreeId,
        paneKey: deepLink.paneKey
      });
    }
    return true;
  }

  private publishTabNavigation(tab: string): void {
    setWindowStorageString(WINDOW_STORAGE_KEYS.PENDING_TAB, tab);
    systemKits.updateContinuationState({ activeTab: tab });
  }

  private parseFormRouterParams(parameters: Record<string, Object>): FormRouterPayload | null {
    const raw = parameters['params'];
    if (typeof raw !== 'string' || raw.length === 0) {
      return null;
    }
    try {
      const parsed = JSON.parse(raw) as FormRouterPayload;
      if (parsed && typeof parsed === 'object') {
        return parsed;
      }
    } catch {
      // Not JSON form params
    }
    return null;
  }

  private normalizeTab(value: Object | undefined): string {
    if (typeof value !== 'string') {
      return '';
    }
    const lower = value.trim().toLowerCase();
    if (lower === 'feed' || lower === 'bots' || lower === 'agents') {
      return lower;
    }
    return '';
  }

  private extractNotificationReplyText(parameters: Record<string, Object>): string {
    const direct = parameters[QUICK_REPLY_INPUT_KEY];
    if (typeof direct === 'string' && direct.trim().length > 0) {
      return direct.trim();
    }
    const nested = parameters['ohos.notification.userInput'];
    if (nested && typeof nested === 'object' && !Array.isArray(nested)) {
      const inputMap = nested as Record<string, Object>;
      const nestedValue = inputMap[QUICK_REPLY_INPUT_KEY];
      if (typeof nestedValue === 'string' && nestedValue.trim().length > 0) {
        return nestedValue.trim();
      }
    }
    return '';
  }

  private readStringParam(parameters: Record<string, Object>, key: string): string {
    const value = parameters[key];
    return typeof value === 'string' ? value : '';
  }
}

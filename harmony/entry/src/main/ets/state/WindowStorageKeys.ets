import { BreakpointType } from '../navigation/Routes';
import { getWindowMetrics } from './WindowMetricsState';

export class WINDOW_STORAGE_KEYS {
  static readonly STATUS_BAR_HEIGHT_VP: string = 'statusBarHeightVp';
  static readonly NAV_INDICATOR_HEIGHT_VP: string = 'navIndicatorHeightVp';
  static readonly CUTOUT_LEFT_VP: string = 'cutoutLeftVp';
  static readonly CUTOUT_RIGHT_VP: string = 'cutoutRightVp';
  static readonly WINDOW_WIDTH_VP: string = 'windowWidthVp';
  static readonly WINDOW_HEIGHT_VP: string = 'windowHeightVp';
  static readonly WINDOW_HEIGHT_COMPACT: string = 'windowHeightCompact';
  static readonly WINDOW_STATUS: string = 'windowStatus';
  static readonly IS_FLOATING_WINDOW: string = 'isFloatingWindow';
  static readonly DECOR_HEIGHT_VP: string = 'decorHeightVp';
  static readonly WINDOW_BREAKPOINT: string = 'windowBreakpoint';
  static readonly IS_FOLDABLE: string = 'isFoldable';
  static readonly FOLD_STATUS: string = 'foldStatus';
  static readonly IS_2IN1: string = 'is2in1';
  static readonly IS_DARK_MODE: string = 'isDarkMode';
  static readonly APP_FOREGROUND: string = 'appForeground';
  static readonly PENDING_TAB: string = 'orca_pending_tab';
  static readonly CONTINUE_ACTIVE_TAB: string = 'orca_active_tab';
  static readonly CONTINUE_HOST_ID: string = 'orca_continue_host_id';
  static readonly CONTINUE_WORKTREE_ID: string = 'orca_continue_worktree_id';
  static readonly CONTINUE_PANE_KEY: string = 'orca_continue_pane_key';
  static readonly SYSTEM_LOCALE: string = 'orca_system_locale';
}

function syncMetricNumber(key: string, value: number): void {
  const metrics = getWindowMetrics();
  if (key === WINDOW_STORAGE_KEYS.STATUS_BAR_HEIGHT_VP) {
    if (metrics.statusBarHeightVp !== value) {
      metrics.statusBarHeightVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.NAV_INDICATOR_HEIGHT_VP) {
    if (metrics.navIndicatorHeightVp !== value) {
      metrics.navIndicatorHeightVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.CUTOUT_LEFT_VP) {
    if (metrics.cutoutLeftVp !== value) {
      metrics.cutoutLeftVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.CUTOUT_RIGHT_VP) {
    if (metrics.cutoutRightVp !== value) {
      metrics.cutoutRightVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.WINDOW_WIDTH_VP) {
    if (metrics.windowWidthVp !== value) {
      metrics.windowWidthVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_VP) {
    if (metrics.windowHeightVp !== value) {
      metrics.windowHeightVp = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.FOLD_STATUS) {
    if (metrics.foldStatus !== value) {
      metrics.foldStatus = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.WINDOW_STATUS) {
    if (metrics.windowStatus !== value) {
      metrics.windowStatus = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.DECOR_HEIGHT_VP) {
    if (metrics.decorHeightVp !== value) {
      metrics.decorHeightVp = value;
    }
  }
}

function syncMetricBoolean(key: string, value: boolean): void {
  const metrics = getWindowMetrics();
  if (key === WINDOW_STORAGE_KEYS.WINDOW_HEIGHT_COMPACT) {
    if (metrics.windowHeightCompact !== value) {
      metrics.windowHeightCompact = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.IS_FOLDABLE) {
    if (metrics.isFoldable !== value) {
      metrics.isFoldable = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.IS_2IN1) {
    if (metrics.is2in1 !== value) {
      metrics.is2in1 = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.IS_DARK_MODE) {
    if (metrics.isDarkMode !== value) {
      metrics.isDarkMode = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.APP_FOREGROUND) {
    if (metrics.appForeground !== value) {
      metrics.appForeground = value;
    }
  } else if (key === WINDOW_STORAGE_KEYS.IS_FLOATING_WINDOW) {
    if (metrics.isFloatingWindow !== value) {
      metrics.isFloatingWindow = value;
    }
  }
}

export function setWindowStorageNumber(key: string, value: number): void {
  if (AppStorage.get<number>(key) !== value) {
    AppStorage.setOrCreate(key, value);
  }
  syncMetricNumber(key, value);
}

export function setWindowStorageBoolean(key: string, value: boolean): void {
  if (AppStorage.get<boolean>(key) !== value) {
    AppStorage.setOrCreate(key, value);
  }
  syncMetricBoolean(key, value);
}

export function getWindowStorageBoolean(key: string): boolean | undefined {
  return AppStorage.get<boolean>(key);
}

export function setWindowStorageString(key: string, value: string): void {
  if (AppStorage.get<string>(key) !== value) {
    AppStorage.setOrCreate(key, value);
  }
}

export function getWindowStorageString(key: string): string | undefined {
  return AppStorage.get<string>(key);
}

export function setWindowBreakpointStorage(breakpoint: BreakpointType): void {
  if (AppStorage.get<BreakpointType>(WINDOW_STORAGE_KEYS.WINDOW_BREAKPOINT) !== breakpoint) {
    AppStorage.setOrCreate(WINDOW_STORAGE_KEYS.WINDOW_BREAKPOINT, breakpoint);
  }
  const metrics = getWindowMetrics();
  if (metrics.windowBreakpoint !== breakpoint) {
    metrics.windowBreakpoint = breakpoint;
  }
}

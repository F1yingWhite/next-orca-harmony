import { AppStorageV2 } from '@kit.ArkUI';
import { BreakpointType } from '../navigation/Routes';

const WINDOW_METRICS_KEY: string = 'orcaWindowMetrics';

@ObservedV2
export class WindowMetricsState {
  @Trace windowBreakpoint: BreakpointType = 'sm';
  @Trace windowWidthVp: number = 0;
  @Trace windowHeightVp: number = 0;
  @Trace windowHeightCompact: boolean = false;
  @Trace windowStatus: number = 0;
  @Trace isFloatingWindow: boolean = false;
  @Trace decorHeightVp: number = 0;
  @Trace isFoldable: boolean = false;
  @Trace foldStatus: number = 0;
  @Trace is2in1: boolean = false;
  @Trace statusBarHeightVp: number = 0;
  @Trace navIndicatorHeightVp: number = 0;
  @Trace cutoutLeftVp: number = 0;
  @Trace cutoutRightVp: number = 0;
  @Trace isDarkMode: boolean = false;
  @Trace appForeground: boolean = false;
}

let fallbackMetrics: WindowMetricsState | null = null;

export function getWindowMetrics(): WindowMetricsState {
  try {
    const connected = AppStorageV2.connect(
      WindowMetricsState,
      WINDOW_METRICS_KEY,
      () => new WindowMetricsState()
    );
    if (connected) {
      return connected;
    }
  } catch {
    // Fallback when AppStorageV2 is unavailable outside UI runtime
  }
  if (!fallbackMetrics) {
    fallbackMetrics = new WindowMetricsState();
  }
  return fallbackMetrics;
}

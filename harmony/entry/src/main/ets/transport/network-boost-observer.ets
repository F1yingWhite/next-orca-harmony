import { deviceInfo } from '@kit.BasicServicesKit';
import { netBoost, netHandover } from '@kit.NetworkBoostKit';
import { appLog } from '../platform/diagnostic-log-service';

/**
 * Listens for HarmonyOS NetworkBoostKit handover completions and toggles network low-power mode
 * on foreground/background transitions when supported (API 24+/26+).
 */
class NetworkBoostObserver {
  private started: boolean = false;
  private onHandoverCallback: (() => void) | null = null;
  private readonly handoverHandler = (info: netHandover.HandoverInfo): void => {
    if (info.handoverComplete !== undefined) {
      appLog.info('OrcaNetBoost', 'network handover completed; triggering path refresh');
      if (this.onHandoverCallback) {
        try {
          this.onHandoverCallback();
        } catch {
          // Ignore callback failures during teardown
        }
      }
    }
  };

  start(onHandoverComplete: () => void): void {
    this.onHandoverCallback = onHandoverComplete;
    if (this.started) {
      return;
    }
    if (!canIUse('SystemCapability.Communication.NetworkBoost.Core')) {
      return;
    }
    try {
      netHandover.on('handoverChange', this.handoverHandler);
      this.started = true;
      appLog.info('OrcaNetBoost', 'NetworkBoost handover observer started');
    } catch {
      this.started = false;
    }
  }

  stop(): void {
    this.onHandoverCallback = null;
    if (!this.started) {
      return;
    }
    this.started = false;
    try {
      netHandover.off('handoverChange', this.handoverHandler);
    } catch {
      // Ignore cleanup failures
    }
  }

  setLowPowerMode(enabled: boolean): void {
    if (
      !deviceInfo.apiAvailable(24) ||
      !canIUse('SystemCapability.Communication.NetworkBoost.Core')
    ) {
      return;
    }
    try {
      netBoost.setLowPowerMode(enabled);
    } catch {
      // Ignore when NetworkBoost low-power API is unsupported on current device/network
    }
  }
}

export const networkBoostObserver = new NetworkBoostObserver();

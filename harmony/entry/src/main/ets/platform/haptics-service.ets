import { vibrator } from '@kit.SensorServiceKit';
import { HapticNotificationKind, HapticsService, HapticStyle } from './contracts';

const IMPACT_COOLDOWN_MS = 50;

export class HarmonyHapticsService implements HapticsService {
  private enabled: boolean = true;
  private lastImpactAtMs: number = 0;

  setEnabled(enabled: boolean): void {
    this.enabled = enabled;
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  impact(style: HapticStyle = 'light'): void {
    if (!this.enabled) {
      return;
    }
    const now = Date.now();
    if (now >= this.lastImpactAtMs && now - this.lastImpactAtMs < IMPACT_COOLDOWN_MS) {
      return;
    }
    this.lastImpactAtMs = now;
    let duration = 12;
    if (style === 'selection') {
      duration = 8;
    } else if (style === 'medium') {
      duration = 24;
    } else if (style === 'heavy') {
      duration = 40;
    }
    this.vibrateDuration(duration, 'touch');
  }

  notify(kind: HapticNotificationKind): void {
    if (!this.enabled) {
      return;
    }
    if (kind === 'success') {
      this.vibrateDuration(20, 'notification');
    } else if (kind === 'warning') {
      this.vibrateDuration(35, 'notification');
    } else {
      this.vibrateDuration(45, 'notification');
    }
  }

  private vibrateDuration(durationMs: number, usage: vibrator.Usage): void {
    try {
      vibrator.startVibration(
        { type: 'time', duration: durationMs },
        { id: 0, usage }
      ).catch(() => {});
    } catch {
      // Ignore devices without vibrator or missing permission
    }
  }
}

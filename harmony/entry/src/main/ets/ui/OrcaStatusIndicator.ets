import { t } from '../i18n/harmony-i18n';
import { appLifecycleBus } from '../transport/network-monitor';
import { OrcaStatusGlowTone, orcaImmersiveSurface } from './OrcaImmersiveLight';
import { BANNER_TRANSITION } from './OrcaMotion';
import { OrcaPillTone, OrcaToneColors, resolveOrcaPillColors } from './OrcaPrimitives';
import { OrcaRadius, OrcaSpacing, OrcaTypography } from './OrcaTheme';

export type OrcaLiveState =
  | 'working'
  | 'monitoring'
  | 'needs_you'
  | 'completed'
  | 'error'
  | 'idle'
  | 'offline';

export function normalizeOrcaLiveState(rawState: string): OrcaLiveState {
  const s = (rawState || '').trim().toLowerCase();
  if (
    s === 'working' ||
    s === 'running' ||
    s === 'streaming' ||
    s === 'thinking' ||
    s === 'tool_running' ||
    s === 'in_progress' ||
    s === 'unconfirmed'
  ) {
    return 'working';
  }
  if (s === 'monitoring' || s === 'watching') {
    return 'monitoring';
  }
  if (
    s === 'needs_you' ||
    s === 'needs-you' ||
    s === 'blocked' ||
    s === 'permission' ||
    s === 'waiting' ||
    s === 'waiting_approval' ||
    s === 'approval' ||
    s === 'question'
  ) {
    return 'needs_you';
  }
  if (s === 'completed' || s === 'done' || s === 'active' || s === 'connected' || s === 'ready') {
    return 'completed';
  }
  if (s === 'error' || s === 'failed' || s === 'auth-failed') {
    return 'error';
  }
  if (s === 'offline' || s === 'disconnected') {
    return 'offline';
  }
  return 'idle';
}

export function liveStateToPillTone(state: OrcaLiveState): OrcaPillTone {
  if (state === 'needs_you') {
    return 'question';
  }
  if (state === 'working') {
    return 'accent';
  }
  if (state === 'monitoring') {
    return 'purple';
  }
  if (state === 'completed') {
    return 'done';
  }
  if (state === 'error') {
    return 'destructive';
  }
  return 'muted';
}

export function resolveLiveStateColor(state: OrcaLiveState): Resource {
  if (state === 'working') {
    return $r('app.color.orca_blue');
  }
  if (state === 'monitoring') {
    return $r('app.color.orca_status_purple');
  }
  if (state === 'needs_you') {
    return $r('app.color.orca_question');
  }
  if (state === 'completed') {
    return $r('app.color.orca_done');
  }
  if (state === 'error') {
    return $r('app.color.orca_destructive');
  }
  if (state === 'offline') {
    return $r('app.color.orca_text_tertiary');
  }
  return $r('app.color.orca_muted');
}

export function defaultLiveStateLabel(state: OrcaLiveState): string {
  if (state === 'working') {
    return t('common.status.working');
  }
  if (state === 'monitoring') {
    return t('common.status.monitoring');
  }
  if (state === 'needs_you') {
    return t('common.status.needsYou');
  }
  if (state === 'completed') {
    return t('common.status.done');
  }
  if (state === 'error') {
    return t('common.status.error');
  }
  if (state === 'offline') {
    return t('common.status.offline');
  }
  return t('common.status.idle');
}

const WAVE_BAR_FRAMES: ReadonlyArray<ReadonlyArray<number>> = [
  [0.36, 0.94, 0.56],
  [0.88, 0.42, 0.96],
  [0.52, 0.96, 0.36],
  [0.94, 0.60, 0.78]
];

/**
 * Shared ref-counted ticker for all active OrcaActivityGlyph instances.
 * Replaces N per-glyph setInterval timers with at most 1 wave timer + 1 halo timer
 * across the entire app, and pauses automatically when the app enters background.
 */
@ObservedV2
class SharedActivityPulseClock {
  @Trace waveStep: number = 0;
  @Trace haloExpanded: boolean = false;

  private waveSubscribers: number = 0;
  private haloSubscribers: number = 0;
  private waveTimerId: number = -1;
  private haloTimerId: number = -1;
  private lifecycleBound: boolean = false;
  private inForeground: boolean = true;

  private ensureLifecycleBound(): void {
    if (this.lifecycleBound) {
      return;
    }
    this.lifecycleBound = true;
    this.inForeground = !appLifecycleBus.isInBackground();
    appLifecycleBus.subscribe((fg: boolean) => {
      this.inForeground = fg;
      if (fg) {
        this.syncTimers();
      } else {
        this.stopAllTimers();
      }
    });
  }

  private stopAllTimers(): void {
    if (this.waveTimerId !== -1) {
      clearInterval(this.waveTimerId);
      this.waveTimerId = -1;
    }
    if (this.haloTimerId !== -1) {
      clearInterval(this.haloTimerId);
      this.haloTimerId = -1;
    }
  }

  private syncTimers(): void {
    if (!this.inForeground) {
      this.stopAllTimers();
      return;
    }
    if (this.waveSubscribers > 0 && this.waveTimerId === -1) {
      this.waveTimerId = setInterval(() => {
        this.waveStep = (this.waveStep + 1) % WAVE_BAR_FRAMES.length;
      }, 280);
    } else if (this.waveSubscribers <= 0 && this.waveTimerId !== -1) {
      clearInterval(this.waveTimerId);
      this.waveTimerId = -1;
    }

    if (this.haloSubscribers > 0 && this.haloTimerId === -1) {
      this.haloTimerId = setInterval(() => {
        this.haloExpanded = !this.haloExpanded;
      }, 950);
    } else if (this.haloSubscribers <= 0 && this.haloTimerId !== -1) {
      clearInterval(this.haloTimerId);
      this.haloTimerId = -1;
    }
  }

  acquireWave(): void {
    this.ensureLifecycleBound();
    this.waveSubscribers++;
    this.syncTimers();
  }

  releaseWave(): void {
    if (this.waveSubscribers > 0) {
      this.waveSubscribers--;
    }
    this.syncTimers();
  }

  acquireHalo(): void {
    this.ensureLifecycleBound();
    this.haloSubscribers++;
    this.syncTimers();
  }

  releaseHalo(): void {
    if (this.haloSubscribers > 0) {
      this.haloSubscribers--;
    }
    this.syncTimers();
  }
}

const sharedActivityClock: SharedActivityPulseClock = new SharedActivityPulseClock();

@ComponentV2
export struct OrcaActivityGlyph {
  @Param state: OrcaLiveState = 'idle';
  @Param glyphSize: number = 14;
  @Param accentColor: Resource | null = null;

  private readonly pulseClock: SharedActivityPulseClock = sharedActivityClock;
  private activeSlot: 'none' | 'wave' | 'halo' = 'none';

  aboutToAppear(): void {
    this.syncSubscription();
  }

  aboutToDisappear(): void {
    this.releaseSubscription();
  }

  @Monitor('state')
  private onStateChanged(): void {
    this.syncSubscription();
  }

  private releaseSubscription(): void {
    if (this.activeSlot === 'wave') {
      this.pulseClock.releaseWave();
    } else if (this.activeSlot === 'halo') {
      this.pulseClock.releaseHalo();
    }
    this.activeSlot = 'none';
  }

  private syncSubscription(): void {
    const desired: 'none' | 'wave' | 'halo' =
      this.state === 'working'
        ? 'wave'
        : (this.state === 'monitoring' || this.state === 'needs_you' ? 'halo' : 'none');
    if (desired === this.activeSlot) {
      return;
    }
    this.releaseSubscription();
    if (desired === 'wave') {
      this.pulseClock.acquireWave();
    } else if (desired === 'halo') {
      this.pulseClock.acquireHalo();
    }
    this.activeSlot = desired;
  }

  private resolveColor(): Resource {
    if (this.accentColor !== null) {
      return this.accentColor;
    }
    return resolveLiveStateColor(this.state);
  }

  private barWidth(): number {
    return Math.max(2, Math.round(this.glyphSize * 0.18));
  }

  private barGap(): number {
    return Math.max(1.5, Math.round(this.glyphSize * 0.12));
  }

  private barHeight(barIndex: number): number {
    const frame = WAVE_BAR_FRAMES[this.pulseClock.waveStep % WAVE_BAR_FRAMES.length];
    const ratio = frame[barIndex] ?? 0.5;
    return Math.max(3, Math.round(this.glyphSize * 0.88 * ratio));
  }

  build() {
    if (this.state === 'working') {
      Row({ space: this.barGap() }) {
        Column()
          .width(this.barWidth())
          .height(this.barHeight(0))
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor(this.resolveColor())
          .animation({ duration: 240, curve: Curve.EaseInOut })
        Column()
          .width(this.barWidth())
          .height(this.barHeight(1))
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor(this.resolveColor())
          .animation({ duration: 240, curve: Curve.EaseInOut })
        Column()
          .width(this.barWidth())
          .height(this.barHeight(2))
          .borderRadius(OrcaRadius.PILL)
          .backgroundColor(this.resolveColor())
          .animation({ duration: 240, curve: Curve.EaseInOut })
      }
      .width(this.glyphSize)
      .height(this.glyphSize)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
    } else if (this.state === 'monitoring' || this.state === 'needs_you') {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(this.pulseClock.haloExpanded ? this.glyphSize : Math.round(this.glyphSize * 0.72))
          .height(this.pulseClock.haloExpanded ? this.glyphSize : Math.round(this.glyphSize * 0.72))
          .borderRadius(99)
          .backgroundColor(this.resolveColor())
          .opacity(this.pulseClock.haloExpanded ? 0.16 : 0.34)
          .animation({ duration: 850, curve: Curve.EaseInOut })
        Row()
          .width(Math.max(5, Math.round(this.glyphSize * 0.48)))
          .height(Math.max(5, Math.round(this.glyphSize * 0.48)))
          .borderRadius(99)
          .backgroundColor(this.resolveColor())
      }
      .width(this.glyphSize)
      .height(this.glyphSize)
    } else if (this.state === 'completed') {
      SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
        .fontSize(this.glyphSize)
        .fontColor([this.resolveColor()])
    } else if (this.state === 'error') {
      SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
        .fontSize(this.glyphSize)
        .fontColor([this.resolveColor()])
    } else if (this.state === 'offline') {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(Math.max(6, Math.round(this.glyphSize * 0.56)))
          .height(Math.max(6, Math.round(this.glyphSize * 0.56)))
          .borderRadius(99)
          .backgroundColor(Color.Transparent)
          .border({ width: 1.5, color: this.resolveColor() })
          .opacity(0.7)
      }
      .width(this.glyphSize)
      .height(this.glyphSize)
    } else {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(Math.max(6, Math.round(this.glyphSize * 0.54)))
          .height(Math.max(6, Math.round(this.glyphSize * 0.54)))
          .borderRadius(99)
          .backgroundColor(this.resolveColor())
          .opacity(0.55)
      }
      .width(this.glyphSize)
      .height(this.glyphSize)
    }
  }
}

@ComponentV2
export struct OrcaActivityPill {
  @Param state: OrcaLiveState = 'idle';
  @Param label: string = '';
  @Param solid: boolean = false;
  @Param compact: boolean = false;

  private resolvedLabel(): string {
    return this.label || defaultLiveStateLabel(this.state);
  }

  private pillColors(): OrcaToneColors {
    return resolveOrcaPillColors(liveStateToPillTone(this.state), this.solid);
  }

  build() {
    Row({ space: this.compact ? 4 : 5 }) {
      OrcaActivityGlyph({
        state: this.state,
        glyphSize: this.compact ? 11 : 13,
        accentColor: this.pillColors().fg
      })
      Text(this.resolvedLabel())
        .fontSize($r('app.float.orca_badge_size'))
        .lineHeight($r('app.float.orca_badge_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.pillColors().fg)
        .flexShrink(1)
        .constraintSize({ minWidth: 0 })
        .maxLines(1)
        .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .padding({
      left: this.compact ? 7 : 9,
      right: this.compact ? 7 : 9,
      top: this.compact ? 2.5 : 3.5,
      bottom: this.compact ? 2.5 : 3.5
    })
    .backgroundColor(this.pillColors().bg)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .borderRadius(OrcaRadius.PILL)
    .alignItems(VerticalAlign.Center)
    .accessibilityGroup(true)
    .accessibilityText(this.resolvedLabel())
  }
}

@ComponentV2
export struct OrcaStreamingBanner {
  @Param visible: boolean = true;
  @Param state: OrcaLiveState = 'working';
  @Param label: string = '';
  @Param detail: string = '';
  @Param compact: boolean = false;

  private resolvedLabel(): string {
    if (this.label) {
      return this.label;
    }
    if (this.state === 'monitoring') {
      return t('common.status.monitoringProgress');
    }
    if (this.state === 'needs_you') {
      return t('common.status.waitingForInput');
    }
    return t('common.status.responding');
  }

  private glowTone(): OrcaStatusGlowTone {
    if (this.state === 'working') {
      return 'working';
    }
    if (this.state === 'needs_you') {
      return 'needs_you';
    }
    if (this.state === 'error') {
      return 'destructive';
    }
    return 'none';
  }

  build() {
    if (this.visible) {
      Row({ space: OrcaSpacing.SM }) {
        OrcaActivityGlyph({
          state: this.state,
          glyphSize: this.compact ? 13 : 15
        })
        Text(this.resolvedLabel())
          .fontSize(this.compact ? $r('app.float.orca_meta_size') : $r('app.float.orca_rowsubtitle_size'))
          .lineHeight(this.compact ? $r('app.float.orca_meta_line') : $r('app.float.orca_rowsubtitle_line'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.detail) {
          Text(this.detail)
            .fontSize($r('app.float.orca_meta_size'))
            .lineHeight($r('app.float.orca_meta_line'))
            .fontColor($r('app.color.orca_text_tertiary'))
            .flexShrink(1)
            .constraintSize({ maxWidth: '45%' })
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .padding({
        left: this.compact ? OrcaSpacing.MD : 14,
        right: this.compact ? OrcaSpacing.MD : 14,
        top: this.compact ? 6 : 8,
        bottom: this.compact ? 6 : 8
      })
      .borderRadius(OrcaRadius.PILL)
      .attributeModifier(orcaImmersiveSurface('banner', false, 'pill', this.glowTone()))
      .alignItems(VerticalAlign.Center)
      .transition(BANNER_TRANSITION)
      .accessibilityGroup(true)
      .accessibilityText(this.detail ? `${this.resolvedLabel()} ${this.detail}` : this.resolvedLabel())
    }
  }
}

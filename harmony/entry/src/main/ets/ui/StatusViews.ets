import { t } from '../i18n/harmony-i18n';
import { BOT_MASCOTS } from '../mobile/bot-mascots';
import { BreakpointType } from '../navigation/Routes';
import { appLog } from '../platform/diagnostic-log-service';
import { systemKits } from '../platform/system-kits-facade';
import { avatarCacheKey, botAvatarRegistry } from '../state/BotAvatarRegistry';
import { getWindowMetrics, WindowMetricsState } from '../state/WindowMetricsState';
import { orcaImmersiveSurface, orcaPointLight } from './OrcaImmersiveLight';
import { BANNER_TRANSITION, OrcaMotion, TOP_BANNER_TRANSITION } from './OrcaMotion';
import {
  OrcaBadgeIconButton,
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton
} from './OrcaPrimitives';
import { OrcaActivityGlyph, normalizeOrcaLiveState, resolveLiveStateColor } from './OrcaStatusIndicator';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaShadow,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  responsivePageTitleLine,
  responsivePageTitleSize,
  safeBottomInset
} from './OrcaTheme';

export function statusDotColor(state: string): Resource {
  return resolveLiveStateColor(normalizeOrcaLiveState(state));
}

@ComponentV2
export struct StatusDot {
  @Param state: string = '';
  @Param dotSize: number = 8;

  build() {
    if (
      this.state === 'working' ||
      this.state === 'monitoring' ||
      this.state === 'blocked' ||
      this.state === 'permission' ||
      this.state === 'waiting' ||
      this.state === 'needs-you' ||
      this.state === 'needs_you'
    ) {
      OrcaActivityGlyph({
        state: normalizeOrcaLiveState(this.state),
        glyphSize: Math.max(12, this.dotSize + 4)
      })
    } else {
      Row()
        .width(this.dotSize)
        .height(this.dotSize)
        .borderRadius(99)
        .backgroundColor(statusDotColor(this.state))
        .opacity(!this.state ? 0 : (this.state === 'inactive' || this.state === 'idle' ? 0.45 : 1))
    }
  }
}

@ComponentV2
export struct BotAvatarView {
  @Param avatarUri: string = '';
  @Param uploadBotId: string = '';
  @Param avatarVersion: string = '';
  @Param mascot: string = '';
  @Param avatarColor: string = '';
  @Param avatarText: string = '';
  @Param avatarSize: number = 32;

  @Local private uriFailed: boolean = false;

  @Computed
  get effectiveAvatarUri(): string {
    if (this.uploadBotId && this.avatarVersion) {
      const key = avatarCacheKey(this.uploadBotId, this.avatarVersion);
      const regUri = botAvatarRegistry.uriByKey.get(key) ??
        botAvatarRegistry.getCachedUri(this.uploadBotId, this.avatarVersion);
      if (regUri) {
        return regUri;
      }
    }
    return this.avatarUri;
  }

  @Monitor('effectiveAvatarUri')
  private onAvatarUriChanged(): void {
    this.uriFailed = false;
  }

  private avatarCornerRadius(): number {
    return Math.max(10, Math.round(this.avatarSize * 0.34));
  }

  private resolvedMascotResource(): Resource | null {
    const raw = (this.mascot || '').trim();
    if (!raw) {
      return null;
    }
    const key = raw.startsWith('mascot:') ? raw.slice('mascot:'.length).trim() : raw;
    if (!key) {
      return null;
    }
    return BOT_MASCOTS[key] ?? BOT_MASCOTS[key.toUpperCase()] ?? null;
  }

  build() {
    if (this.effectiveAvatarUri && !this.uriFailed) {
      Image(this.effectiveAvatarUri)
        .width(this.avatarSize)
        .height(this.avatarSize)
        .borderRadius(this.avatarCornerRadius())
        .clip(true)
        .objectFit(ImageFit.Cover)
        .backgroundColor(this.avatarColor || $r('app.color.orca_grouped'))
        .onError((err: ImageError) => {
          appLog.warn(
            'OrcaAvatar',
            `image decode failed bot=${this.uploadBotId} uriPrefix=${this.effectiveAvatarUri.slice(0, 24)} msg=${err?.message ?? ''}`
          );
          this.uriFailed = true;
        })
    } else if (this.resolvedMascotResource() !== null) {
      Image(this.resolvedMascotResource() as Resource)
        .width(this.avatarSize)
        .height(this.avatarSize)
        .borderRadius(this.avatarCornerRadius())
        .clip(true)
        .objectFit(ImageFit.Cover)
        .backgroundColor(this.avatarColor || $r('app.color.orca_accent'))
    } else {
      Text(this.avatarText || '🤖')
        .width(this.avatarSize)
        .height(this.avatarSize)
        .textAlign(TextAlign.Center)
        .fontSize(Math.round(this.avatarSize * 0.58))
        .borderRadius(this.avatarCornerRadius())
        .fontColor($r('app.color.orca_muted'))
        .backgroundColor($r('app.color.orca_grouped'))
    }
  }
}

@ComponentV2
export struct EmptyStateView {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param actionLabel: string = '';
  @Param secondaryLabel: string = '';
  @Param icon: Resource | null = null;
  @Param symbolIcon: Resource | null = null;
  @Param actionSymbol: Resource | null = null;
  @Param secondarySymbol: Resource | null = null;
  @Param dockActionsBottom: boolean = false;
  @Event onAction: () => void = () => {};
  @Event onSecondary: () => void = () => {};

  private navIndicatorHeightVp(): number {
    return getWindowMetrics().navIndicatorHeightVp;
  }

  @Builder
  private emptyBody() {
    Column({ space: 10 }) {
      if (this.symbolIcon !== null || this.icon !== null) {
        Stack() {
          if (this.symbolIcon !== null) {
            SymbolGlyph(this.symbolIcon)
              .fontSize(30)
              .fontColor([$r('app.color.orca_muted')])
          } else if (this.icon !== null) {
            Image(this.icon)
              .width(30)
              .height(30)
              .opacity(0.75)
          }
        }
        .width(68)
        .height(68)
        .borderRadius(OrcaRadius.CARD)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .margin({ bottom: OrcaSpacing.XSM })
      }
      Text(this.title)
        .fontSize($r('app.float.orca_emptytitle_size'))
        .lineHeight($r('app.float.orca_emptytitle_line'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_foreground'))
        .textAlign(TextAlign.Center)
      if (this.subtitle) {
        Text(this.subtitle)
          .fontSize($r('app.float.orca_emptybody_size'))
          .lineHeight($r('app.float.orca_emptybody_line'))
          .fontColor($r('app.color.orca_muted'))
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private primaryActionButton(fullWidth: boolean) {
    OrcaPrimaryButton({
      label: this.actionLabel,
      leadingSymbol: this.actionSymbol,
      fullWidth: fullWidth,
      onTap: () => this.onAction()
    })
  }

  @Builder
  private secondaryActionButton(fullWidth: boolean) {
    OrcaSecondaryButton({
      label: this.secondaryLabel,
      leadingSymbol: this.secondarySymbol,
      fullWidth: fullWidth,
      onTap: () => this.onSecondary()
    })
  }

  build() {
    if (this.dockActionsBottom) {
      Column() {
        Column() {
          this.emptyBody()
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: OrcaSpacing.XL, right: OrcaSpacing.XL })
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)

        if (this.actionLabel || this.secondaryLabel) {
          Column({ space: 10 }) {
            if (this.actionLabel) {
              this.primaryActionButton(true)
            }
            if (this.secondaryLabel) {
              this.secondaryActionButton(true)
            }
          }
          .width('100%')
          .padding({ top: OrcaSpacing.MD, bottom: safeBottomInset(this.navIndicatorHeightVp(), OrcaSpacing.LG) })
        }
      }
      .width('100%')
      .height('100%')
    } else {
      Column({ space: 10 }) {
        this.emptyBody()
        if (this.actionLabel) {
          Column() {
            this.primaryActionButton(false)
          }
          .margin({ top: OrcaSpacing.SM })
        }
        if (this.secondaryLabel) {
          this.secondaryActionButton(false)
        }
      }
      .width('100%')
      .padding(28)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
    }
  }
}

@ComponentV2
export struct OfflineBanner {
  @Param visible: boolean = false;
  @Param message: string = '';
  @Param retryLabel: string = '';
  @Param inset: boolean = true;
  @Event onRetry: () => void = () => {};

  build() {
    if (this.visible) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.exclamationmark_triangle_fill'))
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_question')])
        Text(this.message)
          .fontSize($r('app.float.orca_footnote_size'))
          .lineHeight($r('app.float.orca_footnote_line'))
          .fontColor($r('app.color.orca_foreground'))
          .layoutWeight(1)
        if (this.retryLabel) {
          Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
            Text(this.retryLabel)
              .fontSize($r('app.float.orca_buttoncompact_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_button_secondary_fg'))
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
            .constraintSize({ minWidth: 56, minHeight: 36 })
            .height(36)
            .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
            .stateEffect(false)
            .stateStyles({
              normal: {
                .backgroundColor($r('app.color.orca_button_secondary_bg'))
              },
              pressed: {
                .backgroundColor($r('app.color.orca_pressed'))
              }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .accessibilityText(this.retryLabel)
            .onClick(() => this.onRetry())
        }
      }
      .width(this.inset ? undefined : '100%')
      .constraintSize({ minHeight: 52 })
      .padding({ left: OrcaSpacing.LG, right: 10, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
      .margin({
        left: this.inset ? OrcaSpacing.LG : 0,
        right: this.inset ? OrcaSpacing.LG : 0,
        bottom: OrcaSpacing.MD
      })
      .borderRadius(OrcaRadius.CARD)
      .attributeModifier(orcaImmersiveSurface('banner', false, 'pill', 'needs_you'))
      .alignItems(VerticalAlign.Center)
      .transition(BANNER_TRANSITION)
    }
  }
}

@ComponentV2
export struct SectionHeaderView {
  @Param title: string = '';
  @Param countText: string = '';
  @Param actionLabel: string = '';
  @Event onAction: () => void = () => {};

  build() {
    Row({ space: OrcaSpacing.SM }) {
      Text(this.title)
        .fontSize($r('app.float.orca_sectionheader_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.orca_muted'))
        .flexShrink(1)
        .constraintSize({ minWidth: 0 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.countText) {
        Text(this.countText)
          .fontSize($r('app.float.orca_badge_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_muted'))
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.SM, top: OrcaSpacing.XXS, bottom: OrcaSpacing.XXS })
          .backgroundColor($r('app.color.orca_accent'))
          .borderRadius(OrcaRadius.PILL)
      }
      Blank()
      if (this.actionLabel) {
        Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
          Text(this.actionLabel)
            .fontSize($r('app.float.orca_sectionheader_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_blue'))
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        }
          .height(28)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
          .flexShrink(0)
          .backgroundColor($r('app.color.orca_button_secondary_bg'))
          .responseRegion({ x: 0, y: -OrcaSpacing.SM, width: '100%', height: OrcaTouch.ICON_BUTTON })
          .stateEffect(false)
          .stateStyles({
            normal: {
              .backgroundColor($r('app.color.orca_button_secondary_bg'))
            },
            pressed: {
              .backgroundColor($r('app.color.orca_pressed'))
            }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .hoverEffect(HoverEffect.Highlight)
          .onClick(() => this.onAction())
      }
    }
    .width('100%')
    .padding({ left: 0, right: 0, top: 14, bottom: OrcaSpacing.SM })
    .alignItems(VerticalAlign.Center)
  }
}

@ComponentV2
export struct OrcaEdgeFadeBackdrop {
  @Param edge: 'top' | 'bottom' = 'top';
  @Param tone: 'grouped' | 'chat' = 'grouped';
  @Param heightVp: number = 96;
  @Param blurHeightVp: number = 0;
  @Param luminousWash: boolean = false;
  @Param blurEnabled: boolean = true;

  private readonly metrics: WindowMetricsState = getWindowMetrics();

  private scrimColors(): Array<[ResourceColor, number]> {
    const dark = this.metrics.isDarkMode;
    if (this.tone === 'chat') {
      if (dark) {
        return [
          ['#FA151515', 0.0],
          ['#EB151515', 0.56],
          ['#B3151515', 0.80],
          ['#00151515', 1.0]
        ];
      }
      return [
        ['#FAFFFFFF', 0.0],
        ['#EBFFFFFF', 0.56],
        ['#B3FFFFFF', 0.80],
        ['#00FFFFFF', 1.0]
      ];
    }
    if (dark) {
      return [
        ['#FA0A0A0A', 0.0],
        ['#EB0A0A0A', 0.56],
        ['#B30A0A0A', 0.80],
        ['#000A0A0A', 1.0]
      ];
    }
    return [
      ['#FAF5F5F5', 0.0],
      ['#EBF5F5F5', 0.56],
      ['#B3F5F5F5', 0.80],
      ['#00F5F5F5', 1.0]
    ];
  }

  private luminousWashColors(): Array<[ResourceColor, number]> {
    if (this.metrics.isDarkMode) {
      return [
        ['#22FFFFFF', 0.0],
        ['#0DFFFFFF', 0.44],
        ['#00FFFFFF', 1.0]
      ];
    }
    return [
      ['#40FFFFFF', 0.0],
      ['#18FFFFFF', 0.44],
      ['#00FFFFFF', 1.0]
    ];
  }

  build() {
    Stack({ alignContent: this.edge === 'top' ? Alignment.Top : Alignment.Bottom }) {
      if (this.blurEnabled && this.blurHeightVp > 0) {
        // 4-band progressive backdrop blur scoped to blurHeightVp: half the GPU offscreen
        // passes of 8 bands while compounding smoothly from 1.4px entry to ~15.6px at top.
        Column()
          .width('100%')
          .height(Math.max(1, Math.round(this.blurHeightVp * 0.96)))
          .backdropBlur(1.4)

        Column()
          .width('100%')
          .height(Math.max(1, Math.round(this.blurHeightVp * 0.72)))
          .backdropBlur(2.8)

        Column()
          .width('100%')
          .height(Math.max(1, Math.round(this.blurHeightVp * 0.48)))
          .backdropBlur(4.6)

        Column()
          .width('100%')
          .height(Math.max(1, Math.round(this.blurHeightVp * 0.24)))
          .backdropBlur(6.8)
      }

      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          direction: this.edge === 'top' ? GradientDirection.Bottom : GradientDirection.Top,
          colors: this.scrimColors()
        })

      if (this.luminousWash && this.edge === 'top') {
        Column()
          .width('100%')
          .height('100%')
          .linearGradient({
            direction: GradientDirection.Bottom,
            colors: this.luminousWashColors()
          })
      }
    }
    .width('100%')
    .height(Math.max(1, this.heightVp))
    .hitTestBehavior(HitTestMode.None)
  }
}

@Builder
export function orcaEmptyRefreshBuilder() {
  Row().width(0).height(0)
}

@ObservedV2
export class OrcaPullRefreshState {
  @Trace offsetVp: number = 0;

  update(rawOffset: number, refreshing: boolean = false): void {
    if (refreshing) {
      return;
    }
    const next = rawOffset <= 6 ? 0 : Math.min(88, Math.round(rawOffset / 2) * 2);
    if (next !== this.offsetVp) {
      this.offsetVp = next;
    }
  }

  reset(): void {
    if (this.offsetVp !== 0) {
      this.offsetVp = 0;
    }
  }
}

/**
 * Floating pull-to-refresh indicator positioned cleanly BELOW the top blurred header bar
 * (never trapped inside the top backdrop-blur mask) while preserving full-bleed scrolling.
 * Observes its own OrcaPullRefreshState so parent TabViews never re-render while dragging.
 */
@ComponentV2
export struct OrcaPullRefreshIndicator {
  @Param topInsetVp: number = 0;
  @Param pullState: OrcaPullRefreshState = new OrcaPullRefreshState();
  @Param refreshing: boolean = false;

  private pullProgress(): number {
    if (this.refreshing) {
      return 1;
    }
    const offset = this.pullState.offsetVp;
    return Math.max(0, Math.min(1, (offset - 6) / 52));
  }

  private pullTranslateY(): number {
    const offset = this.refreshing ? 88 : this.pullState.offsetVp;
    return Math.min(22, Math.max(0, (offset - 8) * 0.28));
  }

  build() {
    if (this.refreshing || this.pullState.offsetVp > 6) {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          if (this.refreshing) {
            LoadingProgress()
              .width(22)
              .height(22)
              .color($r('app.color.orca_blue'))
          } else {
            SymbolGlyph($r('sys.symbol.arrow_clockwise'))
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor([$r('app.color.orca_blue')])
              .rotate({ angle: Math.round(this.pullProgress() * 270) })
          }
        }
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor($r('app.color.orca_card'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .shadow(OrcaShadow.RAISED)
        .scale({
          x: 0.72 + 0.28 * this.pullProgress(),
          y: 0.72 + 0.28 * this.pullProgress()
        })
        .opacity(this.pullProgress())
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ top: this.topInsetVp + 8 })
      .translate({ y: this.pullTranslateY() })
      .hitTestBehavior(HitTestMode.None)
    }
  }
}

@ComponentV2
export struct PageHeaderBar {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param showBack: boolean = true;
  @Param backA11y: string = '';
  @Param includeStatusBarInset: boolean = true;
  @Param frosted: boolean = false;
  @BuilderParam trailing: () => void = this.emptyTrailing;
  @Event onBack: () => void = () => {};

  @Builder
  private emptyTrailing() {
  }

  private statusBarHeightVp(): number {
    return getWindowMetrics().statusBarHeightVp;
  }

  private cutoutLeftVp(): number {
    return getWindowMetrics().cutoutLeftVp;
  }

  private cutoutRightVp(): number {
    return getWindowMetrics().cutoutRightVp;
  }

  private topInset(): number {
    return this.includeStatusBarInset ? this.statusBarHeightVp() : 0;
  }

  build() {
    Row({ space: 10 }) {
      if (this.showBack) {
        OrcaIconButton({
          symbol: $r('sys.symbol.chevron_backward'),
          iconSize: OrcaIconSize.XL,
          buttonSize: OrcaTouch.ICON_BUTTON,
          glass: true,
          iconColor: $r('app.color.orca_button_secondary_fg'),
          a11yLabel: this.backA11y || t('common.back'),
          onTap: () => this.onBack()
        })
      }
      Column({ space: OrcaSpacing.XXS }) {
        Text(this.title)
          .fontSize($r('app.float.orca_detailtitle_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle) {
          Text(this.subtitle)
            .fontSize($r('app.float.orca_navsubtitle_size'))
            .fontColor($r('app.color.orca_muted'))
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      this.trailing()
    }
    .width('100%')
    .height(56 + this.topInset())
    .alignItems(VerticalAlign.Center)
    .padding({
      left: OrcaSpacing.MD + this.cutoutLeftVp(),
      right: OrcaSpacing.MD + this.cutoutRightVp(),
      top: this.topInset()
    })
    .attributeModifier(this.frosted ? orcaImmersiveSurface('bar', false) : undefined)
  }
}

@ComponentV2
export struct OrcaSearchHeader {
  @Param title: string = '';
  @Param breakpoint: BreakpointType = 'sm';
  @Param searchQuery: string = '';
  @Param searchPlaceholder: string = '';
  @Param cancelLabel: string = '';
  @Param searchA11yLabel: string = '';
  @Param filterA11yLabel: string = '';
  @Param showSearch: boolean = true;
  @Param showFilter: boolean = true;
  @Param filterCount: number = 0;
  @Param glassButtons: boolean = false;
  @Param inlineWidthThreshold: number = 460;
  @Param inlineSearchWidth: number = 196;
  @Param leftPaddingExtra: number = 0;
  @Param showSidebarButton: boolean = false;
  @Param sidebarButtonOverlay: boolean = false;
  @Param sidebarActive: boolean = false;
  @Param sidebarA11yLabel: string = '';
  @Param includeStatusBarInset: boolean = false;
  @Param backgroundColorToken: ResourceColor = Color.Transparent;
  @Param searchInputIdPrefix: string = 'orca_search_header';
  @Param searchTrigger: number = 0;
  @Param resetTrigger: number = 0;
  @BuilderParam leadingSlot: () => void = this.emptyLeadingSlot;
  @BuilderParam trailingSlot: () => void = this.emptyLeadingSlot;
  @Event onSearchChange: (query: string) => void = () => {};
  @Event onSearchSubmit: (query: string) => void = () => {};
  @Event onOpenFilter: () => void = () => {};
  @Event onToggleSidebar: () => void = () => {};
  @Event onSearchExpandedChange: (expanded: boolean) => void = () => {};

  private readonly searchController: SearchController = new SearchController();

  @Local private searchExpanded: boolean = false;
  @Local private searchBounce: number = 0;
  @Local private filterBounce: number = 0;
  @Local private sidebarBounce: number = 0;
  @Local private barWidthVp: number = 0;

  private statusBarHeightVp(): number {
    return getWindowMetrics().statusBarHeightVp;
  }

  private cutoutLeftVp(): number {
    return getWindowMetrics().cutoutLeftVp;
  }

  private cutoutRightVp(): number {
    return getWindowMetrics().cutoutRightVp;
  }

  @Builder
  private emptyLeadingSlot() {
  }

  private useInlineSearch(): boolean {
    if (this.barWidthVp === 0) {
      return this.breakpoint === 'lg' || this.breakpoint === 'xl';
    }
    return this.barWidthVp - this.cutoutLeftVp() - this.cutoutRightVp() >= this.inlineWidthThreshold;
  }

  private isCompactExpanded(): boolean {
    return this.showSearch && !this.useInlineSearch() &&
      (this.searchExpanded || this.searchQuery.trim().length > 0);
  }

  private resolvedCancelLabel(): string {
    return this.cancelLabel || t('common.cancel');
  }

  private resolvedSearchA11y(): string {
    return this.searchA11yLabel || t('common.search');
  }

  private resolvedFilterA11y(): string {
    return this.filterA11yLabel || t('common.filter');
  }

  private setSearchExpanded(next: boolean): void {
    if (this.searchExpanded !== next) {
      this.searchExpanded = next;
      this.onSearchExpandedChange(next);
    }
  }

  private focusActiveSearchInput(): void {
    const targetId = this.useInlineSearch()
      ? `${this.searchInputIdPrefix}_inline`
      : `${this.searchInputIdPrefix}_compact`;
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus(targetId);
      } catch {
        // Ignore if focus controller is unavailable
      }
    }, 60);
  }

  private animateExpanded(next: boolean, after?: () => void): void {
    try {
      this.getUIContext().animateTo({ curve: OrcaMotion.SPRING_SMOOTH }, () => {
        this.setSearchExpanded(next);
        if (after) {
          after();
        }
      });
    } catch {
      this.setSearchExpanded(next);
      if (after) {
        after();
      }
    }
  }

  @Monitor('searchTrigger')
  private onSearchTriggerChanged(): void {
    if (!this.showSearch) {
      return;
    }
    if (!this.useInlineSearch()) {
      this.animateExpanded(true);
    }
    this.focusActiveSearchInput();
  }

  @Monitor('resetTrigger')
  private onResetTriggerChanged(): void {
    this.searchController.stopEditing();
    this.setSearchExpanded(this.searchQuery.trim().length > 0);
  }

  private toggleCompactSearch(): void {
    if (this.searchExpanded) {
      this.searchController.stopEditing();
      if (this.searchQuery.trim().length === 0) {
        this.animateExpanded(false);
      }
      return;
    }
    this.animateExpanded(true);
    this.focusActiveSearchInput();
  }

  private cancelCompactSearch(): void {
    systemKits.haptics.impact('light');
    this.searchController.stopEditing();
    this.animateExpanded(false, () => {
      this.onSearchChange('');
    });
  }

  build() {
    Column() {
      Row({ space: this.showSidebarButton ? OrcaSpacing.SM : OrcaSpacing.XSM }) {
        if (this.showSidebarButton) {
          if (this.sidebarButtonOverlay) {
            Blank()
              .width(OrcaTouch.ICON_BUTTON)
              .height(OrcaTouch.ICON_BUTTON)
          } else {
            OrcaIconButton({
              symbol: this.sidebarActive ? $r('sys.symbol.open_sidebar') : $r('sys.symbol.close_sidebar'),
              iconSize: OrcaIconSize.XL,
              buttonSize: OrcaTouch.ICON_BUTTON,
              active: this.sidebarActive,
              glass: true,
              bounceTrigger: this.sidebarBounce,
              a11yLabel: this.sidebarA11yLabel || t('home.harmony.toggleSidebar'),
              onTap: () => {
                this.sidebarBounce++;
                this.onToggleSidebar();
              }
            })
          }
        }

        this.leadingSlot()
        if (this.title) {
          Text(this.title)
            .fontSize(responsivePageTitleSize(this.breakpoint))
            .lineHeight(responsivePageTitleLine(this.breakpoint))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(1)
            .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        } else {
          if (!this.useInlineSearch() || !this.showSearch || this.inlineSearchWidth > 0) {
            Blank()
          }
        }

        if (this.showSearch) {
          if (this.useInlineSearch()) {
            if (this.inlineSearchWidth > 0) {
              Search({
                value: this.searchQuery,
                placeholder: this.searchPlaceholder,
                controller: this.searchController
              })
                .id(`${this.searchInputIdPrefix}_inline`)
                .width(this.inlineSearchWidth)
                .height(36)
                .borderRadius(18)
                .backgroundColor($r('app.color.orca_card'))
                .attributeModifier(orcaPointLight('pill'))
                .cancelButton({ style: CancelButtonStyle.INPUT })
                .onChange((q: string) => {
                  this.onSearchChange(q);
                })
                .onSubmit((q: string) => {
                  this.searchController.stopEditing();
                  this.onSearchSubmit(q);
                })
            } else {
              Search({
                value: this.searchQuery,
                placeholder: this.searchPlaceholder,
                controller: this.searchController
              })
                .id(`${this.searchInputIdPrefix}_inline`)
                .layoutWeight(1)
                .height(38)
                .borderRadius(19)
                .backgroundColor($r('app.color.orca_card'))
                .attributeModifier(orcaPointLight('pill'))
                .cancelButton({ style: CancelButtonStyle.INPUT })
                .onChange((q: string) => {
                  this.onSearchChange(q);
                })
                .onSubmit((q: string) => {
                  this.searchController.stopEditing();
                  this.onSearchSubmit(q);
                })
            }
          } else {
            OrcaIconButton({
              symbol: $r('sys.symbol.magnifyingglass'),
              iconSize: OrcaIconSize.LG,
              glass: this.glassButtons,
              active: this.searchExpanded || this.searchQuery.length > 0,
              bounceTrigger: this.searchBounce,
              a11yLabel: this.resolvedSearchA11y(),
              onTap: () => {
                this.searchBounce++;
                this.toggleCompactSearch();
              }
            })
          }
        }

        if (this.showFilter) {
          OrcaBadgeIconButton({
            symbol: $r('sys.symbol.slider_horizontal_2'),
            iconSize: OrcaIconSize.LG,
            glass: this.glassButtons,
            active: this.filterCount > 0,
            badgeCount: this.filterCount,
            bounceTrigger: this.filterBounce,
            a11yLabel: this.resolvedFilterA11y(),
            onTap: () => {
              this.filterBounce++;
              this.onOpenFilter();
            }
          })
        }

        this.trailingSlot()
      }
      .width('100%')
      .height(this.title ? 56 : undefined)
      .padding({
        left: (this.showSidebarButton
          ? OrcaSpacing.MD
          : (this.title ? OrcaSpacing.LG + this.leftPaddingExtra : OrcaSpacing.LG)) + this.cutoutLeftVp(),
        right: (this.title ? OrcaSpacing.MD : OrcaSpacing.LG) + this.cutoutRightVp(),
        bottom: this.title ? 0 : OrcaSpacing.SM
      })
      .alignItems(VerticalAlign.Center)

      if (this.isCompactExpanded()) {
        Row({ space: OrcaSpacing.SM }) {
          Search({
            value: this.searchQuery,
            placeholder: this.searchPlaceholder,
            controller: this.searchController
          })
            .id(`${this.searchInputIdPrefix}_compact`)
            .height(38)
            .borderRadius(19)
            .layoutWeight(1)
            .backgroundColor($r('app.color.orca_card'))
            .attributeModifier(orcaPointLight('pill'))
            .cancelButton({ style: CancelButtonStyle.INPUT })
            .onChange((q: string) => {
              this.onSearchChange(q);
            })
            .onSubmit((q: string) => {
              this.searchController.stopEditing();
              this.onSearchSubmit(q);
            })

          Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
            Text(this.resolvedCancelLabel())
              .fontColor($r('app.color.orca_blue'))
              .fontSize(OrcaTypography.BUTTON_COMPACT)
              .fontWeight(FontWeight.Medium)
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
            .height(38)
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
            .flexShrink(0)
            .stateEffect(false)
            .backgroundColor($r('app.color.orca_button_secondary_bg'))
            .border({ width: 0.5, color: $r('app.color.orca_border') })
            .responseRegion({ x: 0, y: -3, width: '100%', height: OrcaTouch.ICON_BUTTON })
            .hoverEffect(HoverEffect.Highlight)
            .stateStyles({
              normal: { .backgroundColor($r('app.color.orca_button_secondary_bg')) },
              pressed: { .backgroundColor($r('app.color.orca_pressed')) }
            })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .onClick(() => this.cancelCompactSearch())
        }
        .width('100%')
        .padding({
          left: OrcaSpacing.LG + this.cutoutLeftVp(),
          right: OrcaSpacing.LG + this.cutoutRightVp(),
          bottom: OrcaSpacing.SM
        })
        .transition(TOP_BANNER_TRANSITION)
      }
    }
    .width('100%')
    .padding({ top: this.includeStatusBarInset ? this.statusBarHeightVp() : 0 })
    .backgroundColor(this.backgroundColorToken)
    .onAreaChange((_old: Area, area: Area) => {
      const nextWidth = Number(area.width);
      if (nextWidth > 0 && nextWidth !== this.barWidthVp) {
        this.barWidthVp = nextWidth;
      }
    })
  }
}

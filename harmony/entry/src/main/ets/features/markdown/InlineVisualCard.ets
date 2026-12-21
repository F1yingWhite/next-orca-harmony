import { webview } from '@kit.ArkWeb';
import { I18nParams, t } from '../../i18n/harmony-i18n';
import {
  buildVisualSandboxDocument,
  buildVisualThemePayload,
  clampVisualHeight,
  createVisualChannel,
  createVisualHeightGovernor,
  HarmonyVisualHeightGovernor,
  HarmonyVisualReadResult,
  HarmonyVisualReadyResult,
  isVisualCdnOriginAllowed
} from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { OrcaIcons } from '../../ui/OrcaIcons';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  OrcaTypography,
  safeBottomInset
} from '../../ui/OrcaTheme';

const VISUAL_INITIAL_HEIGHT_VP: number = 220;
const VISUAL_INLINE_MAX_HEIGHT_VP: number = 2400;
const VISUAL_PONG_TIMEOUT_MS: number = 5000;
const VISUAL_LINK_COOLDOWN_MS: number = 5000;
const VISUAL_AUTO_RETRY_DELAYS_MS: number[] = [1500, 5000];
const VISUAL_HOST_RAWFILE_URL: string = 'resource://rawfile/visual-host.html';

const KEPT_VISUAL_HEIGHT_LIMIT: number = 64;
const keptVisualHeights: Map<string, number> = new Map<string, number>();

function rememberVisualHeight(revision: string, height: number): void {
  if (!revision) {
    return;
  }
  keptVisualHeights.delete(revision);
  keptVisualHeights.set(revision, height);
  while (keptVisualHeights.size > KEPT_VISUAL_HEIGHT_LIMIT) {
    for (const oldest of keptVisualHeights.keys()) {
      keptVisualHeights.delete(oldest);
      break;
    }
  }
}

class VisualHostBridge {
  receive: (message: string) => void = () => {};

  postMessage(message: string): void {
    this.receive(message);
  }
}

interface VisualHostEvent {
  type: string;
  height?: number;
  url?: string;
  id?: number;
}

function parseVisualHostEvent(raw: string): VisualHostEvent | null {
  try {
    const parsed = JSON.parse(raw) as Record<string, Object>;
    const eventType = parsed['type'];
    if (typeof eventType !== 'string' || !eventType) {
      return null;
    }
    const ev: VisualHostEvent = { type: eventType };
    if (typeof parsed['height'] === 'number') {
      ev.height = parsed['height'] as number;
    }
    if (typeof parsed['url'] === 'string') {
      ev.url = parsed['url'] as string;
    }
    if (typeof parsed['id'] === 'number') {
      ev.id = parsed['id'] as number;
    }
    return ev;
  } catch {
    return null;
  }
}

function isVisualRequestAllowed(url: string, allowExternalOrigins: boolean): boolean {
  if (!url) {
    return false;
  }
  if (
    url.startsWith(VISUAL_HOST_RAWFILE_URL) ||
    url.startsWith('about:') ||
    url.startsWith('data:') ||
    url.startsWith('blob:')
  ) {
    return true;
  }
  return allowExternalOrigins && isVisualCdnOriginAllowed(url);
}

function createBlockedWebResponse(): WebResourceResponse {
  const response = new WebResourceResponse();
  response.setResponseData('');
  response.setResponseEncoding('utf-8');
  response.setResponseMimeType('text/plain');
  response.setResponseCode(403);
  response.setReasonMessage('Blocked');
  response.setResponseIsReady(true);
  return response;
}

@ComponentV2
struct InlineVisualFrame {
  @Require @Param html: string;
  @Require @Param revision: string;
  @Param title: string = '';
  @Param isDark: boolean = false;
  @Param hasLocalImages: boolean = true;
  @Param staticLinks: string[] = [];
  @Param fullscreenMode: boolean = false;
  @Event onOpenLink: (url: string) => void = () => {};
  @Event onRetired: () => void = () => {};

  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: VisualHostBridge = new VisualHostBridge();
  private live: boolean = false;
  private webReady: boolean = false;
  private channel: string = '';
  private loadedKey: string = '';
  private governor: HarmonyVisualHeightGovernor = createVisualHeightGovernor();
  private latestReportedHeight: number = 0;
  private heightDeferTimer: number = -1;
  private pongTimer: number = -1;
  private pendingPingId: number = -1;
  private lastLinkAtMs: number = 0;

  @Local private frameHeight: number = VISUAL_INITIAL_HEIGHT_VP;

  private allowExternalOrigins(): boolean {
    return this.hasLocalImages === false;
  }

  aboutToAppear(): void {
    this.live = true;
    this.bridge.receive = (raw: string) => this.handleHostMessage(raw);
    const remembered = keptVisualHeights.get(this.revision);
    if (remembered !== undefined) {
      this.frameHeight = Math.min(VISUAL_INLINE_MAX_HEIGHT_VP, remembered);
    }
  }

  aboutToDisappear(): void {
    this.live = false;
    this.webReady = false;
    this.bridge.receive = () => {};
    this.clearTimers();
  }

  private clearTimers(): void {
    if (this.heightDeferTimer !== -1) {
      clearTimeout(this.heightDeferTimer);
      this.heightDeferTimer = -1;
    }
    if (this.pongTimer !== -1) {
      clearTimeout(this.pongTimer);
      this.pongTimer = -1;
    }
    this.pendingPingId = -1;
  }

  @Monitor('html', 'revision', 'hasLocalImages')
  onDocumentChanged(): void {
    if (!this.live || !this.webReady) {
      return;
    }
    this.pushVisualDocument();
  }

  @Monitor('isDark')
  onThemeChanged(): void {
    if (!this.live || !this.webReady || !this.channel) {
      return;
    }
    const themeJson = buildVisualThemePayload(this.isDark, this.channel);
    this.controller
      .runJavaScript(`window.__orcaVisualTheme && window.__orcaVisualTheme(${themeJson});void 0`)
      .catch(() => {});
  }

  private pushVisualDocument(): void {
    const docKey = `${this.revision}:${this.hasLocalImages ? 1 : 0}:${this.html.length}`;
    if (docKey === this.loadedKey && this.channel) {
      return;
    }
    this.loadedKey = docKey;
    this.clearTimers();
    this.governor = createVisualHeightGovernor();
    this.latestReportedHeight = 0;
    const remembered = keptVisualHeights.get(this.revision);
    if (remembered !== undefined) {
      this.frameHeight = Math.min(VISUAL_INLINE_MAX_HEIGHT_VP, remembered);
    }
    const channel = createVisualChannel();
    this.channel = channel;
    const srcDoc = buildVisualSandboxDocument(
      this.html,
      channel,
      this.isDark,
      this.allowExternalOrigins()
    );
    const themeMsgJson = buildVisualThemePayload(this.isDark, channel);
    const payloadObj: Record<string, Object> = {
      'channel': channel,
      'srcDoc': srcDoc,
      'title': this.title || t('chat.nativeChatVisual.defaultTitle')
    };
    const payload = JSON.stringify(payloadObj);
    const script =
      `window.__orcaVisualLoad && window.__orcaVisualLoad(Object.assign(${payload}, { themeMsg: ${themeMsgJson} }));void 0`;
    this.controller.runJavaScript(script).catch(() => {});
  }

  private applyHeightDecision(): void {
    this.heightDeferTimer = -1;
    if (!this.live || this.fullscreenMode || this.latestReportedHeight <= 0) {
      return;
    }
    const decision = this.governor.decide(this.latestReportedHeight, Date.now());
    if (decision.kind === 'apply') {
      const clamped = clampVisualHeight(decision.height);
      rememberVisualHeight(this.revision, clamped);
      const inlineHeight = Math.min(VISUAL_INLINE_MAX_HEIGHT_VP, clamped);
      if (Math.abs(inlineHeight - this.frameHeight) >= 2) {
        this.frameHeight = inlineHeight;
      }
    } else if (decision.kind === 'defer' && decision.retryInMs > 0) {
      this.heightDeferTimer = setTimeout(() => {
        this.applyHeightDecision();
      }, decision.retryInMs);
    }
  }

  private handleHostMessage(raw: string): void {
    if (!this.live) {
      return;
    }
    const ev = parseVisualHostEvent(raw);
    if (!ev) {
      return;
    }
    if (ev.type === 'ready') {
      this.webReady = true;
      this.pushVisualDocument();
      return;
    }
    if (ev.type === 'size' && typeof ev.height === 'number' && ev.height > 0) {
      if (!this.fullscreenMode) {
        this.latestReportedHeight = ev.height;
        if (this.heightDeferTimer === -1) {
          this.applyHeightDecision();
        }
      }
      return;
    }
    if (ev.type === 'unexpected-load' && typeof ev.id === 'number') {
      if (this.pongTimer !== -1) {
        clearTimeout(this.pongTimer);
      }
      this.pendingPingId = ev.id;
      this.pongTimer = setTimeout(() => {
        this.pongTimer = -1;
        if (this.live) {
          this.onRetired();
        }
      }, VISUAL_PONG_TIMEOUT_MS);
      return;
    }
    if (ev.type === 'pong' && typeof ev.id === 'number') {
      if (ev.id === this.pendingPingId && this.pongTimer !== -1) {
        clearTimeout(this.pongTimer);
        this.pongTimer = -1;
        this.pendingPingId = -1;
      }
      return;
    }
    if (ev.type === 'open-link' && typeof ev.url === 'string') {
      const url = ev.url.trim();
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        return;
      }
      if (!this.allowExternalOrigins() && !this.staticLinks.includes(url)) {
        return;
      }
      const now = Date.now();
      if (now - this.lastLinkAtMs < VISUAL_LINK_COOLDOWN_MS) {
        return;
      }
      this.lastLinkAtMs = now;
      this.onOpenLink(url);
      return;
    }
    if (ev.type === 'error') {
      this.onRetired();
    }
  }

  build() {
    Web({ src: $rawfile('visual-host.html'), controller: this.controller })
      .javaScriptAccess(true)
      .domStorageAccess(false)
      .fileAccess(false)
      .geolocationAccess(false)
      .mixedMode(MixedMode.None)
      .zoomAccess(this.fullscreenMode)
      .overviewModeAccess(false)
      .blockNetwork(!this.allowExternalOrigins())
      .backgroundColor(Color.Transparent)
      .nestedScroll(
        this.fullscreenMode
          ? { scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST }
          : { scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.PARENT_FIRST }
      )
      .javaScriptProxy({
        object: this.bridge,
        name: 'OrcaVisualBridge',
        methodList: ['postMessage'],
        controller: this.controller
      })
      .onLoadIntercept((event) => {
        const url = event?.data?.getRequestUrl() ?? '';
        if (
          url.startsWith(VISUAL_HOST_RAWFILE_URL) ||
          url === 'about:srcdoc' ||
          url.startsWith('about:srcdoc#') ||
          url === 'about:blank'
        ) {
          return false;
        }
        return true;
      })
      .onPageEnd(() => {
        if (this.live && !this.webReady) {
          this.webReady = true;
          this.pushVisualDocument();
        }
      })
      .onInterceptRequest((event) => {
        const url = event?.request?.getRequestUrl() ?? '';
        if (isVisualRequestAllowed(url, this.allowExternalOrigins())) {
          return null;
        }
        return createBlockedWebResponse();
      })
      .onRenderExited(() => {
        if (!this.live) {
          return;
        }
        this.webReady = false;
        this.loadedKey = '';
        this.onRetired();
      })
      .width('100%')
      .height(this.fullscreenMode ? '100%' : this.frameHeight)
  }
}

@ComponentV2
export struct InlineVisualCard {
  @Require @Param file: string;
  @Param title: string = '';
  @Param scopeKey: string = '';
  @Param isDark: boolean = false;
  @Param loadVisual: (file: string, forceRefresh?: boolean) => Promise<HarmonyVisualReadResult> =
    async () => ({
      kind: 'unreachable',
      html: '',
      revision: '',
      hasLocalImages: true,
      hasRetryableImageFailure: false,
      staticLinks: []
    });
  @Param peekVisual: (file: string) => HarmonyVisualReadyResult | null = () => null;
  @Event onOpenLink: (url: string) => void = () => {};

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private live: boolean = false;
  private retryTimer: number = -1;
  private retriesUsed: number = 0;
  private requestEpoch: number = 0;
  private lastIdentityKey: string = '';

  @Local private status: 'loading' | 'ready' | 'unavailable' = 'loading';
  @Local private html: string = '';
  @Local private revision: string = '';
  @Local private hasLocalImages: boolean = true;
  @Local private staticLinks: string[] = [];
  @Local private fullscreenOpen: boolean = false;

  private identityKey(): string {
    return `${this.scopeKey}::${this.file}`;
  }

  aboutToAppear(): void {
    this.live = true;
    this.lastIdentityKey = this.identityKey();
    this.primeFromCache();
    this.startLoad(false);
  }

  aboutToDisappear(): void {
    this.live = false;
    this.requestEpoch++;
    this.clearRetryTimer();
  }

  @Monitor('file', 'scopeKey')
  onVisualIdentityChanged(): void {
    const nextKey = this.identityKey();
    if (!this.live || nextKey === this.lastIdentityKey) {
      return;
    }
    this.lastIdentityKey = nextKey;
    this.fullscreenOpen = false;
    this.retriesUsed = 0;
    this.clearRetryTimer();
    this.status = 'loading';
    this.html = '';
    this.revision = '';
    this.hasLocalImages = true;
    this.staticLinks = [];
    this.primeFromCache();
    this.startLoad(false);
  }

  private clearRetryTimer(): void {
    if (this.retryTimer !== -1) {
      clearTimeout(this.retryTimer);
      this.retryTimer = -1;
    }
  }

  private primeFromCache(): void {
    const cached = this.peekVisual(this.file);
    if (cached) {
      this.html = cached.html;
      this.revision = cached.revision;
      this.hasLocalImages = cached.hasLocalImages;
      this.staticLinks = cached.staticLinks;
      this.status = 'ready';
    }
  }

  private openFullscreenLabel(): string {
    const params: I18nParams = { 'title': this.displayTitle() };
    return t('chat.nativeChatVisual.openFullscreen', params);
  }

  private displayTitle(): string {
    const trimmed = this.title.trim();
    if (trimmed.length > 0) {
      return trimmed;
    }
    return this.file || t('chat.nativeChatVisual.defaultTitle');
  }

  private scheduleRetry(): void {
    if (!this.live || this.retriesUsed >= VISUAL_AUTO_RETRY_DELAYS_MS.length) {
      return;
    }
    const delay = VISUAL_AUTO_RETRY_DELAYS_MS[this.retriesUsed];
    this.retriesUsed++;
    this.clearRetryTimer();
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (this.live) {
        this.startLoad(false);
      }
    }, delay);
  }

  private startLoad(forceRefresh: boolean): void {
    const epoch = ++this.requestEpoch;
    const targetIdentity = this.identityKey();
    const targetFile = this.file;
    void this.loadVisual(targetFile, forceRefresh).then((res: HarmonyVisualReadResult) => {
      if (!this.live || epoch !== this.requestEpoch || targetIdentity !== this.identityKey()) {
        return;
      }
      if (res.kind === 'ready') {
        if (
          this.status !== 'ready' ||
          this.revision !== res.revision ||
          this.hasLocalImages !== res.hasLocalImages
        ) {
          this.html = res.html;
          this.revision = res.revision;
          this.hasLocalImages = res.hasLocalImages;
          this.staticLinks = res.staticLinks;
          this.status = 'ready';
        }
        if (res.hasRetryableImageFailure) {
          this.scheduleRetry();
        }
        return;
      }
      if (res.kind === 'unreachable' && this.retriesUsed < VISUAL_AUTO_RETRY_DELAYS_MS.length) {
        this.scheduleRetry();
        return;
      }
      if (this.status !== 'ready' || res.kind === 'refused') {
        this.fullscreenOpen = false;
        this.status = 'unavailable';
      }
    }).catch(() => {
      if (!this.live || epoch !== this.requestEpoch) {
        return;
      }
      if (this.retriesUsed < VISUAL_AUTO_RETRY_DELAYS_MS.length) {
        this.scheduleRetry();
      } else if (this.status !== 'ready') {
        this.status = 'unavailable';
      }
    });
  }

  private handleManualRetry(): void {
    systemKits.haptics.impact('selection');
    this.clearRetryTimer();
    this.retriesUsed = 0;
    this.status = 'loading';
    this.startLoad(true);
  }

  @Builder
  private fullscreenVisualBuilder() {
    Column({ space: 0 }) {
      Row({ space: OrcaSpacing.SM }) {
        SymbolGlyph(OrcaIcons.USAGE)
          .fontSize(OrcaIconSize.MD)
          .fontColor([$r('app.color.orca_blue')])
        Text(this.displayTitle())
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .fontSize($r('app.float.orca_rowtitle_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.orca_foreground'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph(OrcaIcons.CLOSE)
            .fontSize(OrcaIconSize.MD)
            .fontColor([$r('app.color.orca_foreground')])
        }
        .width(34)
        .height(34)
        .backgroundColor($r('app.color.orca_button_secondary_bg'))
        .accessibilityText(t('common.close'))
        .onClick(() => {
          systemKits.haptics.impact('selection');
          this.fullscreenOpen = false;
        })
      }
      .width('100%')
      .padding({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.MD,
        top: Math.max(OrcaSpacing.MD, this.windowMetrics.statusBarHeightVp + OrcaSpacing.XS),
        bottom: OrcaSpacing.SM
      })
      .backgroundColor($r('app.color.orca_background'))
      .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_border') })
      .alignItems(VerticalAlign.Center)

      Column() {
        if (this.status === 'ready' && this.html.length > 0) {
          InlineVisualFrame({
            html: this.html,
            revision: this.revision,
            title: this.displayTitle(),
            isDark: this.isDark,
            hasLocalImages: this.hasLocalImages,
            staticLinks: this.staticLinks,
            fullscreenMode: true,
            onOpenLink: (url: string) => this.onOpenLink(url),
            onRetired: () => {
              this.fullscreenOpen = false;
              this.status = 'unavailable';
            }
          })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding({
        left: OrcaSpacing.SM,
        right: OrcaSpacing.SM,
        top: OrcaSpacing.SM,
        bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.MD)
      })
      .backgroundColor($r('app.color.orca_chat_canvas'))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_background'))
  }

  build() {
    Column({ space: 0 }) {
      if (this.status === 'loading') {
        Column({ space: OrcaSpacing.SM }) {
          if (this.title.trim().length > 0) {
            Row({ space: OrcaSpacing.XS }) {
              SymbolGlyph(OrcaIcons.USAGE)
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_muted')])
              Text(this.displayTitle())
                .layoutWeight(1)
                .constraintSize({ minWidth: 0 })
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_muted'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          Row() {
            LoadingProgress()
              .width(22)
              .height(22)
              .color($r('app.color.orca_muted'))
          }
          .width('100%')
          .height(120)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding(OrcaSpacing.MD)
        .backgroundColor($r('app.color.orca_chat_canvas'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      } else if (this.status === 'unavailable') {
        Row({ space: OrcaSpacing.SM }) {
          SymbolGlyph(OrcaIcons.USAGE)
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_muted')])
          Column({ space: 2 }) {
            Text(t('chat.nativeChatVisual.unavailable'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontColor($r('app.color.orca_muted'))
            if (this.displayTitle().length > 0) {
              Text(this.displayTitle())
                .fontSize($r('app.float.orca_badge_size'))
                .fontColor($r('app.color.orca_text_tertiary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .alignItems(HorizontalAlign.Start)
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(OrcaIconSize.SM)
            .fontColor([$r('app.color.orca_blue')])
        }
        .width('100%')
        .constraintSize({ minHeight: OrcaTouch.MIN_TARGET })
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD, top: OrcaSpacing.SM, bottom: OrcaSpacing.SM })
        .backgroundColor($r('app.color.orca_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .alignItems(VerticalAlign.Center)
        .accessibilityText(t('chat.nativeChatVisual.unavailable'))
        .accessibilityDescription(t('chat.nativeChatVisual.retryHint'))
        .onClick(() => this.handleManualRetry())
      } else {
        Column({ space: 0 }) {
          // Header sits above the visual frame so top-right interactive controls inside the chart are never obscured.
          Row({ space: OrcaSpacing.XS }) {
            SymbolGlyph(OrcaIcons.USAGE)
              .fontSize(OrcaIconSize.XS)
              .fontColor([$r('app.color.orca_blue')])
            Text(this.displayTitle())
              .layoutWeight(1)
              .constraintSize({ minWidth: 0 })
              .fontSize($r('app.float.orca_badge_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            Button({ type: ButtonType.Normal, buttonStyle: ButtonStyleMode.NORMAL }) {
              SymbolGlyph($r('sys.symbol.arrow_up_right'))
                .fontSize(OrcaIconSize.XS)
                .fontColor([$r('app.color.orca_muted')])
            }
            .width(28)
            .height(28)
            .borderRadius(OrcaRadius.CONTROL)
            .backgroundColor(Color.Transparent)
            .accessibilityText(this.openFullscreenLabel())
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.fullscreenOpen = true;
            })
          }
          .width('100%')
          .padding({ left: OrcaSpacing.SM, right: OrcaSpacing.XS, top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
          .backgroundColor($r('app.color.orca_panel'))
          .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_border') })
          .alignItems(VerticalAlign.Center)

          Column() {
            InlineVisualFrame({
              html: this.html,
              revision: this.revision,
              title: this.displayTitle(),
              isDark: this.isDark,
              hasLocalImages: this.hasLocalImages,
              staticLinks: this.staticLinks,
              fullscreenMode: false,
              onOpenLink: (url: string) => this.onOpenLink(url),
              onRetired: () => {
                this.fullscreenOpen = false;
                this.status = 'unavailable';
              }
            })
          }
          .width('100%')
          .padding(OrcaSpacing.SM)
          .backgroundColor($r('app.color.orca_chat_canvas'))
        }
        .width('100%')
        .clip(true)
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .margin({ top: OrcaSpacing.XS, bottom: OrcaSpacing.XS })
    .bindContentCover(this.fullscreenOpen!!, this.fullscreenVisualBuilder(), {
      modalTransition: ModalTransition.DEFAULT,
      onDisappear: () => {
        this.fullscreenOpen = false;
      }
    })
  }
}

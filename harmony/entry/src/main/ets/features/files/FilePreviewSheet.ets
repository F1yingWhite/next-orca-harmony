import { webview } from '@kit.ArkWeb';
import {
  CachedPreviewFile,
  classifyFilePreviewKind,
  downloadWorkspaceBinaryFile,
  FilePreviewKind,
  formatByteSize,
  inferPreviewMimeType,
  MAX_PDF_PREVIEW_BYTES,
  readWorkspaceFilePreview,
  readWorkspaceImagePreview,
  saveCachedFileWithPicker,
  writeTextPreviewToCache
} from '../../application/workspace-tools-service';
import { t } from '../../i18n/harmony-i18n';
import { resolveMarkdownFileLinkTarget } from '../../mobile/orca-mobile';
import { systemKits } from '../../platform/system-kits-facade';
import { AppStore } from '../../state/AppStore';
import { buildI18nParams } from '../../state/SettingsState';
import { getWindowMetrics } from '../../state/WindowMetricsState';
import { MarkdownMessageView } from '../markdown/MarkdownMessageView';
import { showHarmonySnackBar, showToastMessage } from '../../ui/Feedback';
import { OrcaInlineBanner } from '../../ui/OrcaFormRows';
import {
  OrcaIconButton,
  OrcaPrimaryButton,
  OrcaSecondaryButton,
  OrcaSkeletonCard
} from '../../ui/OrcaPrimitives';
import { OrcaSheetHeader } from '../../ui/OrcaSheet';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTypography,
  safeBottomInset
} from '../../ui/OrcaTheme';

const MIN_IMAGE_SCALE = 1.0;
const MAX_IMAGE_SCALE = 5.0;
const DOUBLE_TAP_IMAGE_SCALE = 2.5;

@ComponentV2
export struct FilePreviewSheet {
  @Param store: AppStore = new AppStore();
  @Param hostId: string = '';
  @Param worktreeSelector: string = '';
  @Param filePath: string = '';
  @Param fileName: string = '';
  @Param isDark: boolean = false;
  @Event onClose: () => void = () => {};
  @Event onNavigateFile: (relativePath: string, displayName: string) => void = () => {};

  private readonly htmlWebController: webview.WebviewController = new webview.WebviewController();
  private readonly pdfWebController: webview.WebviewController = new webview.WebviewController();
  private loadSeq: number = 0;
  private htmlControllerAttached: boolean = false;

  @Local private previewKind: FilePreviewKind = 'text';
  @Local private loading: boolean = false;
  @Local private errorText: string = '';
  @Local private textContent: string = '';
  @Local private cachedFile: CachedPreviewFile | null = null;
  @Local private previewAsSource: boolean = false;
  @Local private downloadLoadedBytes: number = 0;
  @Local private downloadTotalBytes: number = 0;
  @Local private pdfInlineError: boolean = false;
  @Local private saving: boolean = false;

  // Image pinch/pan/double-tap zoom state
  @Local private imageScale: number = MIN_IMAGE_SCALE;
  @Local private pinchBaseScale: number = MIN_IMAGE_SCALE;
  @Local private imageOffsetX: number = 0;
  @Local private imageOffsetY: number = 0;
  @Local private panBaseOffsetX: number = 0;
  @Local private panBaseOffsetY: number = 0;

  aboutToAppear(): void {
    void this.loadFile();
  }

  aboutToDisappear(): void {
    this.loadSeq += 1;
    this.htmlControllerAttached = false;
  }

  @Monitor('filePath')
  private onFilePathChanged(): void {
    if (this.filePath) {
      void this.loadFile();
    }
  }

  private resetImageTransform(animated: boolean): void {
    if (animated) {
      this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
        this.imageScale = MIN_IMAGE_SCALE;
        this.pinchBaseScale = MIN_IMAGE_SCALE;
        this.imageOffsetX = 0;
        this.imageOffsetY = 0;
        this.panBaseOffsetX = 0;
        this.panBaseOffsetY = 0;
      });
    } else {
      this.imageScale = MIN_IMAGE_SCALE;
      this.pinchBaseScale = MIN_IMAGE_SCALE;
      this.imageOffsetX = 0;
      this.imageOffsetY = 0;
      this.panBaseOffsetX = 0;
      this.panBaseOffsetY = 0;
    }
  }

  private toggleDoubleTapZoom(): void {
    systemKits.haptics.impact('selection');
    const targetScale = this.imageScale > 1.2 ? MIN_IMAGE_SCALE : DOUBLE_TAP_IMAGE_SCALE;
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.imageScale = targetScale;
      this.pinchBaseScale = targetScale;
      if (targetScale <= MIN_IMAGE_SCALE) {
        this.imageOffsetX = 0;
        this.imageOffsetY = 0;
        this.panBaseOffsetX = 0;
        this.panBaseOffsetY = 0;
      }
    });
  }

  private resolveCacheDir(): string {
    return this.store.context?.cacheDir || '';
  }

  private async loadFile(): Promise<void> {
    const seq = ++this.loadSeq;
    const isCancelled = (): boolean => seq !== this.loadSeq;

    this.previewKind = classifyFilePreviewKind(this.filePath);
    this.loading = true;
    this.errorText = '';
    this.textContent = '';
    this.cachedFile = null;
    this.previewAsSource = false;
    this.downloadLoadedBytes = 0;
    this.downloadTotalBytes = 0;
    this.pdfInlineError = false;
    this.resetImageTransform(false);

    if (!this.hostId || !this.worktreeSelector || !this.filePath || !this.store.service) {
      this.errorText = t('files.harmony.unableToOpenFile');
      this.loading = false;
      return;
    }

    const rawWorkspaceId = this.worktreeSelector.startsWith('id:')
      ? this.worktreeSelector.slice(3)
      : this.worktreeSelector;
    const execHost = this.store.selectedExecutionHost ||
      this.store.catalogStore.resolveExecutionHostForWorkspace(this.hostId, rawWorkspaceId);
    const client = this.store.service.scopedClient(this.hostId, execHost);
    const cacheDir = this.resolveCacheDir();

    try {
      if (this.previewKind === 'image') {
        if (!cacheDir) {
          throw new Error(t('files.harmony.unableToOpenFile'));
        }
        const cached = await readWorkspaceImagePreview(
          client,
          this.worktreeSelector,
          this.filePath,
          cacheDir,
          (loaded: number, total: number) => {
            if (!isCancelled()) {
              this.downloadLoadedBytes = loaded;
              this.downloadTotalBytes = total;
            }
          },
          isCancelled
        );
        if (isCancelled()) {
          return;
        }
        this.cachedFile = cached;
      } else if (this.previewKind === 'pdf') {
        if (!cacheDir) {
          throw new Error(t('files.harmony.unableToOpenFile'));
        }
        const cached = await downloadWorkspaceBinaryFile(
          client,
          this.worktreeSelector,
          this.filePath,
          cacheDir,
          MAX_PDF_PREVIEW_BYTES,
          (loaded: number, total: number) => {
            if (!isCancelled()) {
              this.downloadLoadedBytes = loaded;
              this.downloadTotalBytes = total;
            }
          },
          isCancelled
        );
        if (isCancelled()) {
          return;
        }
        this.cachedFile = cached;
      } else {
        const text = await readWorkspaceFilePreview(client, this.worktreeSelector, this.filePath);
        if (isCancelled()) {
          return;
        }
        this.textContent = text;
        if (this.htmlControllerAttached && (this.previewKind === 'html' || this.previewKind === 'svg')) {
          this.loadSandboxedWebContent();
        }
      }
    } catch (err) {
      if (isCancelled()) {
        return;
      }
      const msg = (err as Error).message || t('files.harmony.unableToOpenFile');
      if (msg !== 'cancelled') {
        this.errorText = msg;
      }
    } finally {
      if (!isCancelled()) {
        this.loading = false;
      }
    }
  }

  private buildSandboxedWebDocument(): string {
    if (this.previewKind === 'svg') {
      const bg = this.isDark ? '#18181B' : '#F4F4F5';
      return `<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=4,user-scalable=yes"><style>html,body{margin:0;padding:16px;min-height:100%;box-sizing:border-box;display:flex;align-items:center;justify-content:center;background:${bg};}svg{max-width:100%;height:auto;}</style></head><body>${this.textContent}</body></html>`;
    }
    return this.textContent;
  }

  private loadSandboxedWebContent(): void {
    if (!this.htmlControllerAttached || !this.textContent) {
      return;
    }
    try {
      this.htmlWebController.loadData(
        this.buildSandboxedWebDocument(),
        'text/html',
        'UTF-8',
        'about:blank',
        'about:blank'
      );
    } catch {
      // Best-effort ArkWeb data load
    }
  }

  private hasPreviewSourceToggle(): boolean {
    return this.previewKind === 'markdown' || this.previewKind === 'html' || this.previewKind === 'svg';
  }

  private canCopyContent(): boolean {
    return !this.loading && !this.errorText && this.textContent.length > 0;
  }

  private canSaveOrShare(): boolean {
    if (this.loading || this.errorText.length > 0) {
      return false;
    }
    if (this.previewKind === 'image' || this.previewKind === 'pdf') {
      return this.cachedFile !== null;
    }
    return this.textContent.length > 0;
  }

  private async handleSaveFile(): Promise<void> {
    if (this.saving || !this.canSaveOrShare()) {
      return;
    }
    this.saving = true;
    systemKits.haptics.impact('light');
    try {
      if (this.cachedFile) {
        const res = await saveCachedFileWithPicker(this.store.context, this.cachedFile.localPath, this.fileName);
        if (res.ok) {
          systemKits.haptics.notify('success');
          showToastMessage(res.message, 1800, this.getUIContext());
        } else if (!res.cancelled) {
          showHarmonySnackBar(this.getUIContext(), res.message, true);
        }
        return;
      }
      if (this.store.kits && this.textContent) {
        const res = await this.store.kits.files.saveDocument({
          suggestedFileName: this.fileName || 'orca-file.txt',
          content: this.textContent,
          mimeType: inferPreviewMimeType(this.filePath)
        });
        if (res.ok) {
          systemKits.haptics.notify('success');
          showToastMessage(t('files.harmony.savedFile'), 1800, this.getUIContext());
        } else if (res.message && res.message !== t('platform.filePicker.saveCancelled')) {
          showHarmonySnackBar(this.getUIContext(), res.message, true);
        }
      }
    } finally {
      this.saving = false;
    }
  }

  private async handleShareFile(): Promise<void> {
    if (!this.store.kits || !this.canSaveOrShare()) {
      return;
    }
    systemKits.haptics.impact('light');
    if (this.cachedFile) {
      const res = await this.store.kits.share.shareFile({
        title: this.fileName,
        fileUri: this.cachedFile.fileUri,
        mimeType: this.cachedFile.mimeType,
        description: this.filePath
      });
      if (!res.ok) {
        showHarmonySnackBar(this.getUIContext(), res.message, true);
      }
      return;
    }
    if ((this.previewKind === 'html' || this.previewKind === 'svg') && this.resolveCacheDir()) {
      try {
        const tempCached = writeTextPreviewToCache(
          this.resolveCacheDir(),
          this.fileName,
          this.textContent,
          inferPreviewMimeType(this.filePath)
        );
        const res = await this.store.kits.share.shareFile({
          title: this.fileName,
          fileUri: tempCached.fileUri,
          mimeType: tempCached.mimeType,
          description: this.filePath
        });
        if (!res.ok) {
          showHarmonySnackBar(this.getUIContext(), res.message, true);
        }
        return;
      } catch {
        // Fallback to plain text share below
      }
    }
    const res = await this.store.kits.share.shareText({
      title: this.fileName,
      text: this.textContent
    });
    if (!res.ok) {
      showHarmonySnackBar(this.getUIContext(), res.message, true);
    }
  }

  private handleMarkdownLink(url: string): void {
    const target = resolveMarkdownFileLinkTarget(url, this.filePath, false);
    if (target) {
      const parts = target.relativePath.split('/');
      const name = parts[parts.length - 1] || target.relativePath;
      this.onNavigateFile(target.relativePath, name);
      return;
    }
    if (url.startsWith('http://') || url.startsWith('https://')) {
      if (this.store.context) {
        void this.store.context.openLink(url, { appLinkingOnly: false }).catch(() => {
          showHarmonySnackBar(this.getUIContext(), t('files.harmony.unableToOpenFile'), true);
        });
      }
      return;
    }
    showHarmonySnackBar(this.getUIContext(), t('files.harmony.unableToOpenFile'), true);
  }

  @Builder
  private previewToolbar() {
    Row({ space: OrcaSpacing.SM }) {
      if (this.hasPreviewSourceToggle()) {
        Row({ space: OrcaSpacing.XXS }) {
          Button(t('files.harmony.previewMode'), { type: ButtonType.Capsule })
            .height(30)
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(!this.previewAsSource ? FontWeight.Medium : FontWeight.Normal)
            .backgroundColor(!this.previewAsSource ? $r('app.color.orca_button_primary_bg') : Color.Transparent)
            .fontColor(!this.previewAsSource ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_muted'))
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.previewAsSource = false;
            })
          Button(t('files.harmony.sourceMode'), { type: ButtonType.Capsule })
            .height(30)
            .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
            .fontSize($r('app.float.orca_meta_size'))
            .fontWeight(this.previewAsSource ? FontWeight.Medium : FontWeight.Normal)
            .backgroundColor(this.previewAsSource ? $r('app.color.orca_button_primary_bg') : Color.Transparent)
            .fontColor(this.previewAsSource ? $r('app.color.orca_button_primary_fg') : $r('app.color.orca_muted'))
            .onClick(() => {
              systemKits.haptics.impact('selection');
              this.htmlControllerAttached = false;
              this.previewAsSource = true;
            })
        }
        .padding(2)
        .borderRadius(OrcaRadius.PILL)
        .backgroundColor($r('app.color.orca_composer_control'))
      } else if (this.cachedFile !== null) {
        Text(`${formatByteSize(this.cachedFile.byteLength)} · ${this.cachedFile.mimeType}`)
          .fontSize($r('app.float.orca_meta_size'))
          .fontColor($r('app.color.orca_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }

      if (this.hasPreviewSourceToggle() || this.cachedFile === null) {
        Blank()
      }

      if (this.previewKind === 'image' && this.imageScale > 1.05) {
        Button(`${this.imageScale.toFixed(1)}×`, { type: ButtonType.Capsule })
          .height(32)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_blue'))
          .backgroundColor($r('app.color.orca_accent'))
          .accessibilityText(t('files.harmony.resetZoom'))
          .onClick(() => {
            systemKits.haptics.impact('light');
            this.resetImageTransform(true);
          })
      }

      if (this.canSaveOrShare()) {
        OrcaIconButton({
          symbol: $r('sys.symbol.arrow_down'),
          iconSize: OrcaIconSize.LG,
          buttonSize: 38,
          glass: true,
          a11yLabel: t('files.harmony.saveFile'),
          onTap: () => {
            void this.handleSaveFile();
          }
        })
      }

      if (this.store.kits && this.canSaveOrShare()) {
        OrcaIconButton({
          symbol: $r('sys.symbol.share'),
          iconSize: OrcaIconSize.LG,
          buttonSize: 38,
          glass: true,
          a11yLabel: t('files.harmony.shareFile'),
          onTap: () => {
            void this.handleShareFile();
          }
        })
      }
    }
    .width('100%')
    .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private imagePreviewBody() {
    Stack({ alignContent: Alignment.Center }) {
      Image(this.cachedFile?.fileUri || '')
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .scale({ x: this.imageScale, y: this.imageScale })
        .translate({ x: this.imageOffsetX, y: this.imageOffsetY })
        .draggable(false)
    }
    .width('100%')
    .layoutWeight(1)
    .clip(true)
    .margin({
      left: OrcaSpacing.LG,
      right: OrcaSpacing.LG,
      bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
    })
    .backgroundColor($r('app.color.orca_chat_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .gesture(
      GestureGroup(
        GestureMode.Parallel,
        TapGesture({ count: 2 })
          .onAction(() => {
            this.toggleDoubleTapZoom();
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.pinchBaseScale = this.imageScale;
          })
          .onActionUpdate((event: GestureEvent) => {
            const next = Math.max(MIN_IMAGE_SCALE, Math.min(MAX_IMAGE_SCALE, this.pinchBaseScale * event.scale));
            this.imageScale = next;
            if (next <= MIN_IMAGE_SCALE + 0.02) {
              this.imageOffsetX = 0;
              this.imageOffsetY = 0;
            }
          })
          .onActionEnd(() => {
            if (this.imageScale < 1.05) {
              this.resetImageTransform(true);
            } else {
              this.pinchBaseScale = this.imageScale;
            }
          }),
        PanGesture()
          .onActionStart(() => {
            this.panBaseOffsetX = this.imageOffsetX;
            this.panBaseOffsetY = this.imageOffsetY;
          })
          .onActionUpdate((event: GestureEvent) => {
            if (this.imageScale <= 1.05) {
              return;
            }
            const limit = (this.imageScale - 1.0) * 180;
            this.imageOffsetX = Math.max(-limit, Math.min(limit, this.panBaseOffsetX + event.offsetX));
            this.imageOffsetY = Math.max(-limit, Math.min(limit, this.panBaseOffsetY + event.offsetY));
          })
          .onActionEnd(() => {
            this.panBaseOffsetX = this.imageOffsetX;
            this.panBaseOffsetY = this.imageOffsetY;
          })
      )
    )
  }

  @Builder
  private sandboxedWebPreviewBody() {
    Column({ space: OrcaSpacing.XS }) {
      if (this.previewKind === 'html') {
        Text(t('files.harmony.htmlSandboxedHint'))
          .fontSize($r('app.float.orca_badge_size'))
          .fontColor($r('app.color.orca_text_tertiary'))
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      }

      Column() {
        Web({ src: 'about:blank', controller: this.htmlWebController })
          .javaScriptAccess(false)
          .domStorageAccess(false)
          .fileAccess(false)
          .geolocationAccess(false)
          .mixedMode(MixedMode.None)
          .width('100%')
          .height('100%')
          .onControllerAttached(() => {
            this.htmlControllerAttached = true;
            this.loadSandboxedWebContent();
          })
          .onLoadIntercept((event) => {
            const reqUrl = event?.data?.getRequestUrl() ?? '';
            if (!reqUrl || reqUrl === 'about:blank' || reqUrl.startsWith('data:')) {
              return false;
            }
            if ((reqUrl.startsWith('http://') || reqUrl.startsWith('https://')) && this.store.context) {
              void this.store.context.openLink(reqUrl, { appLinkingOnly: false }).catch(() => {});
            }
            return true;
          })
      }
      .width('100%')
      .layoutWeight(1)
      .clip(true)
      .margin({
        left: OrcaSpacing.LG,
        right: OrcaSpacing.LG,
        bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
      })
      .backgroundColor($r('app.color.orca_chat_panel'))
      .borderRadius(OrcaRadius.SURFACE)
      .border({ width: 0.5, color: $r('app.color.orca_border') })
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private pdfPreviewBody() {
    Column({ space: OrcaSpacing.SM }) {
      if (this.pdfInlineError) {
        Column({ space: OrcaSpacing.MD }) {
          SymbolGlyph($r('sys.symbol.doc_text'))
            .fontSize(40)
            .fontColor([$r('app.color.orca_blue')])
          Text(this.fileName)
            .fontSize($r('app.float.orca_rowtitle_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_foreground'))
            .maxLines(2)
            .textAlign(TextAlign.Center)
          Text(t('files.harmony.pdfFallbackHint'))
            .fontSize($r('app.float.orca_footnote_size'))
            .fontColor($r('app.color.orca_muted'))
            .textAlign(TextAlign.Center)
          Row({ space: OrcaSpacing.SM }) {
            Column() {
              OrcaSecondaryButton({
                label: t('files.harmony.saveFile'),
                onTap: () => {
                  void this.handleSaveFile();
                }
              })
            }
            .layoutWeight(1)
            Column() {
              OrcaPrimaryButton({
                label: t('files.harmony.openOrSharePdf'),
                onTap: () => {
                  void this.handleShareFile();
                }
              })
            }
            .layoutWeight(1)
          }
          .width('100%')
        }
        .width('100%')
        .padding(OrcaSpacing.LGX)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .layoutWeight(1)
      } else {
        Text(t('files.harmony.pdfPreviewHint'))
          .fontSize($r('app.float.orca_badge_size'))
          .fontColor($r('app.color.orca_text_tertiary'))
          .width('100%')
          .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })

        Column() {
          Web({ src: this.cachedFile?.fileUri || '', controller: this.pdfWebController })
            .fileAccess(true)
            .javaScriptAccess(true)
            .domStorageAccess(false)
            .mixedMode(MixedMode.None)
            .width('100%')
            .height('100%')
            .onErrorReceive(() => {
              this.pdfInlineError = true;
            })
            .onRenderExited(() => {
              this.pdfInlineError = true;
            })
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .margin({
          left: OrcaSpacing.LG,
          right: OrcaSpacing.LG,
          bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
        })
        .backgroundColor($r('app.color.orca_chat_panel'))
        .borderRadius(OrcaRadius.SURFACE)
        .border({ width: 0.5, color: $r('app.color.orca_border') })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private textOrMarkdownBody() {
    Scroll() {
      if (this.previewKind === 'markdown' && !this.previewAsSource) {
        MarkdownMessageView({
          content: this.textContent || t('files.harmony.emptyOrBinary'),
          isDark: this.isDark,
          fontSize: 15,
          role: 'assistant',
          showBubble: false,
          onCopyCode: (code: string) => {
            void this.store.kits?.pasteboard.copyText(code);
            this.store.setBanner(t('files.harmony.copiedContent'), false);
          },
          onOpenLink: (url: string) => this.handleMarkdownLink(url)
        })
      } else {
        Text(this.textContent || t('files.harmony.emptyOrBinary'))
          .fontSize($r('app.float.orca_codedense_size'))
          .lineHeight($r('app.float.orca_codedense_line'))
          .fontFamily(OrcaTypography.MONO_FAMILY)
          .fontColor($r('app.color.orca_foreground'))
          .width('100%')
          .copyOption(CopyOptions.LocalDevice)
      }
    }
    .align(Alignment.TopStart)
    .layoutWeight(1)
    .width('100%')
    .padding(OrcaSpacing.MD)
    .margin({
      left: OrcaSpacing.LG,
      right: OrcaSpacing.LG,
      bottom: safeBottomInset(getWindowMetrics().navIndicatorHeightVp, OrcaSpacing.LG)
    })
    .backgroundColor($r('app.color.orca_chat_panel'))
    .borderRadius(OrcaRadius.SURFACE)
    .border({ width: 0.5, color: $r('app.color.orca_border') })
  }

  build() {
    Column({ space: OrcaSpacing.MD }) {
      OrcaSheetHeader({
        title: this.fileName,
        cancelLabel: t('common.close'),
        actionLabel: this.canCopyContent() && this.store.kits ? t('common.copy') : '',
        actionEnabled: this.canCopyContent(),
        onCancel: () => {
          this.onClose();
        },
        onAction: () => {
          void this.store.kits?.pasteboard.copyText(this.textContent);
          this.store.setBanner(t('files.harmony.copiedContent'), false);
        }
      })

      if (!this.loading && !this.errorText && (this.hasPreviewSourceToggle() || this.canSaveOrShare())) {
        this.previewToolbar()
      }

      if (this.loading) {
        Column({ space: OrcaSpacing.MD }) {
          if (this.downloadTotalBytes > 0) {
            Column({ space: OrcaSpacing.XS }) {
              Text(
                t(
                  'files.harmony.downloadProgress',
                  buildI18nParams('loaded', formatByteSize(this.downloadLoadedBytes), 'total', formatByteSize(this.downloadTotalBytes))
                )
              )
                .fontSize($r('app.float.orca_footnote_size'))
                .fontColor($r('app.color.orca_muted'))
                .width('100%')
              Progress({
                value: this.downloadLoadedBytes,
                total: Math.max(1, this.downloadTotalBytes),
                type: ProgressType.Linear
              })
                .width('100%')
                .height(4)
                .color($r('app.color.orca_blue'))
            }
            .width('100%')
          } else if (this.previewKind === 'pdf' || this.previewKind === 'image') {
            Text(t('files.harmony.downloading'))
              .fontSize($r('app.float.orca_footnote_size'))
              .fontColor($r('app.color.orca_muted'))
              .width('100%')
          }
          OrcaSkeletonCard({ rowCount: 4, showAvatar: false })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else if (this.errorText.length > 0) {
        Column({ space: OrcaSpacing.MD }) {
          OrcaInlineBanner({
            message: this.errorText,
            tone: 'error',
            cardRadius: OrcaRadius.SURFACE
          })
          OrcaSecondaryButton({
            label: t('files.harmony.retryPreview'),
            leadingSymbol: $r('sys.symbol.arrow_clockwise'),
            onTap: () => {
              void this.loadFile();
            }
          })
        }
        .width('100%')
        .padding({ left: OrcaSpacing.LG, right: OrcaSpacing.LG })
      } else if (this.previewKind === 'image' && this.cachedFile !== null) {
        this.imagePreviewBody()
      } else if (this.previewKind === 'pdf' && this.cachedFile !== null) {
        this.pdfPreviewBody()
      } else if ((this.previewKind === 'html' || this.previewKind === 'svg') && !this.previewAsSource) {
        this.sandboxedWebPreviewBody()
      } else {
        this.textOrMarkdownBody()
      }
    }
    .width('100%')
    .height('100%')
  }
}

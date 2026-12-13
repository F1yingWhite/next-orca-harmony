import { isRenderableImageUri } from '../../application/session-options-service';
import { t } from '../../i18n/harmony-i18n';
import { PickedAttachment } from '../../platform/contracts';
import { systemKits } from '../../platform/system-kits-facade';
import { OrcaFeedback, OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch } from '../../ui/OrcaTheme';

function formatByteSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '';
  }
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

@ComponentV2
export struct AttachmentStrip {
  @Param attachments: PickedAttachment[] = [];
  @Param disabled: boolean = false;
  @Param resolvedThumbnails: Record<string, string> = {};
  @Param loadingThumbnailKeys: string[] = [];
  @Event onRemove: (uri: string) => void = () => {};
  @Event onRequestThumbnailRestore: (item: PickedAttachment) => void = () => {};

  @Local private failedLocalUris: string[] = [];
  @Local private failedHostUris: string[] = [];

  private effectiveImageUri(item: PickedAttachment): string {
    const restored = this.resolvedThumbnails[item.uri];
    if (restored && isRenderableImageUri(restored) && !this.failedHostUris.includes(restored)) {
      return restored;
    }
    if (isRenderableImageUri(item.uri) && !this.failedLocalUris.includes(item.uri)) {
      return item.uri;
    }
    return '';
  }

  private handleImageLoadError(item: PickedAttachment, failedUri: string): void {
    const restored = this.resolvedThumbnails[item.uri];
    if (restored && failedUri === restored) {
      if (!this.failedHostUris.includes(restored)) {
        this.failedHostUris = this.failedHostUris.concat(restored);
      }
      return;
    }
    if (!this.failedLocalUris.includes(item.uri)) {
      this.failedLocalUris = this.failedLocalUris.concat(item.uri);
    }
    this.onRequestThumbnailRestore(item);
  }

  build() {
    if (this.attachments.length > 0) {
      Scroll() {
        Row({ space: OrcaSpacing.SM }) {
          ForEach(this.attachments, (item: PickedAttachment) => {
            Row({ space: OrcaSpacing.SM }) {
              if (item.kind === 'image' && this.effectiveImageUri(item).length > 0) {
                Image(this.effectiveImageUri(item))
                  .width(30)
                  .height(30)
                  .borderRadius(OrcaRadius.TILE)
                  .objectFit(ImageFit.Cover)
                  .onError(() => {
                    this.handleImageLoadError(item, this.effectiveImageUri(item));
                  })
              } else if (item.kind === 'image' && this.loadingThumbnailKeys.includes(item.uri)) {
                Stack({ alignContent: Alignment.Center }) {
                  LoadingProgress()
                    .width(16)
                    .height(16)
                    .color($r('app.color.orca_muted'))
                }
                .width(30)
                .height(30)
                .borderRadius(OrcaRadius.TILE)
                .backgroundColor($r('app.color.orca_chat_panel'))
              } else {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r(
                    item.kind === 'image'
                      ? 'sys.symbol.picture'
                      : (item.kind === 'video' ? 'sys.symbol.play_circle' : 'sys.symbol.doc_text')
                  ))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_blue')])
                }
                .width(30)
                .height(30)
                .borderRadius(OrcaRadius.TILE)
                .backgroundColor($r('app.color.orca_chat_panel'))
                .onAppear(() => {
                  if (item.kind === 'image' && item.uri && !this.resolvedThumbnails[item.uri]) {
                    this.onRequestThumbnailRestore(item);
                  }
                })
              }

              Column({ space: 1 }) {
                Text(item.name || t('common.attachment'))
                  .fontSize($r('app.float.orca_meta_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 140 })
                if (item.sizeBytes > 0) {
                  Text(formatByteSize(item.sizeBytes))
                    .fontSize($r('app.float.orca_badge_size'))
                    .fontColor($r('app.color.orca_text_tertiary'))
                }
              }
              .alignItems(HorizontalAlign.Start)

              Button({ type: ButtonType.Circle }) {
                Stack({ alignContent: Alignment.Center }) {
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(OrcaIconSize.XS)
                    .fontWeight(FontWeight.Medium)
                    .fontColor([$r('app.color.orca_muted')])
                }
                .width(24)
                .height(24)
              }
              .width(24)
              .height(24)
              .padding(0)
              .backgroundColor($r('app.color.orca_translucent_fill'))
              .enabled(!this.disabled)
              .opacity(this.disabled ? OrcaFeedback.DISABLED_OPACITY : 1)
              .responseRegion({ x: -10, y: -10, width: OrcaTouch.ICON_BUTTON, height: OrcaTouch.ICON_BUTTON })
              .stateEffect(false)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
              .accessibilityText(t('common.removeAttachment'))
              .onClick(() => {
                systemKits.haptics.impact('light');
                this.onRemove(item.uri);
              })
            }
            .padding({ left: 8, right: 6, top: 6, bottom: 6 })
            .borderRadius(OrcaRadius.CONTROL)
            .backgroundColor($r('app.color.orca_composer_control'))
            .border({ width: 0.5, color: $r('app.color.orca_composer_border') })
          }, (item: PickedAttachment) => item.uri + ':' + item.name)
        }
        .padding({ left: 2, right: 2 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .fadingEdge(true)
      .width('100%')
    }
  }
}

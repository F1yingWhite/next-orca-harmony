import { unifiedDataChannel } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { t } from '../../i18n/harmony-i18n';
import { systemKits } from '../../platform/system-kits-facade';
import { CONTROL_SWAP_TRANSITION, SPRING_SNAPPY } from '../../ui/OrcaMotion';
import { OrcaIconSize, OrcaRadius, OrcaSpacing, OrcaTouch, OrcaTypography } from '../../ui/OrcaTheme';

@ComponentV2
export struct CodeBlockCard {
  @Param code: string = '';
  @Param language: string = '';
  @Param showShare: boolean = true;
  @Event onCopy: (code: string, language: string) => void = () => {};
  @Event onShare: (code: string, language: string) => void = () => {};

  @Local private copied: boolean = false;
  private copiedTimer: number = -1;

  aboutToDisappear(): void {
    clearTimeout(this.copiedTimer);
  }

  private setCopiedAnimated(next: boolean): void {
    try {
      this.getUIContext().animateTo({ curve: SPRING_SNAPPY }, () => {
        this.copied = next;
      });
    } catch {
      this.copied = next;
    }
  }

  private handleCopy(): void {
    systemKits.haptics.impact('selection');
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.code))
      .then(() => {
        this.setCopiedAnimated(true);
        this.onCopy(this.code, this.language);
        clearTimeout(this.copiedTimer);
        this.copiedTimer = setTimeout(() => {
          this.setCopiedAnimated(false);
        }, 1800);
      })
      .catch(() => {
        this.onCopy(this.code, this.language);
      });
  }

  build() {
    Column() {
      Row({ space: OrcaSpacing.SM }) {
        Text(this.language || 'text')
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })
          .fontFamily(OrcaTypography.MONO_FAMILY)
          .fontSize($r('app.float.orca_meta_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.orca_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
        Button({ type: ButtonType.Capsule }) {
          Row({ space: OrcaSpacing.XS }) {
            SymbolGlyph($r(this.copied ? 'sys.symbol.checkmark' : 'sys.symbol.doc_text_on_doc_text'))
              .fontSize(OrcaIconSize.SM)
              .fontColor([this.copied ? $r('app.color.orca_green') : $r('app.color.orca_foreground')])
              .symbolEffect(new ReplaceSymbolEffect(EffectScope.WHOLE), this.copied ? 1 : 0)
            Text(this.copied ? t('session.markdown.copied') : t('session.markdown.copy'))
              .fontSize($r('app.float.orca_meta_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.copied ? $r('app.color.orca_green') : $r('app.color.orca_foreground'))
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
          .alignItems(VerticalAlign.Center)
          .transition(CONTROL_SWAP_TRANSITION)
        }
        .height(32)
        .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
        .backgroundColor($r('app.color.orca_composer_control'))
        .border({ width: 0.5, color: $r('app.color.orca_border') })
        .responseRegion({ x: -4, y: -6, width: '115%', height: OrcaTouch.ICON_BUTTON })
        .stateEffect(false)
        .stateStyles({
          normal: { .backgroundColor($r('app.color.orca_composer_control')) },
          pressed: { .backgroundColor($r('app.color.orca_pressed')) }
        })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText(this.copied ? t('session.markdown.codeCopied') : t('session.markdown.copyCode'))
        .onClick(() => this.handleCopy())

        if (this.showShare) {
          Button({ type: ButtonType.Capsule }) {
            Row({ space: OrcaSpacing.XS }) {
              SymbolGlyph($r('sys.symbol.share'))
                .fontSize(OrcaIconSize.SM)
                .fontColor([$r('app.color.orca_foreground')])
              Text(t('session.markdown.share'))
                .fontSize($r('app.float.orca_meta_size'))
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.orca_foreground'))
                .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
            }
            .alignItems(VerticalAlign.Center)
          }
          .height(32)
          .padding({ left: OrcaSpacing.MD, right: OrcaSpacing.MD })
          .backgroundColor($r('app.color.orca_composer_control'))
          .border({ width: 0.5, color: $r('app.color.orca_border') })
          .responseRegion({ x: -4, y: -6, width: '115%', height: OrcaTouch.ICON_BUTTON })
          .stateEffect(false)
          .stateStyles({
            normal: { .backgroundColor($r('app.color.orca_composer_control')) },
            pressed: { .backgroundColor($r('app.color.orca_pressed')) }
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
          .hoverEffect(HoverEffect.Highlight)
          .accessibilityText(t('session.markdown.shareCode'))
          .onClick(() => {
            systemKits.haptics.impact('selection');
            this.onShare(this.code, this.language);
          })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 10, top: 8, bottom: 8 })
      .backgroundColor($r('app.color.orca_chat_panel'))
      .border({ width: { bottom: 0.5 }, color: $r('app.color.orca_separator') })

      Scroll() {
        Text(this.code)
          .fontFamily(OrcaTypography.MONO_FAMILY)
          .fontSize($r('app.float.orca_codedense_size'))
          .lineHeight($r('app.float.orca_codedense_line'))
          .fontColor($r('app.color.orca_foreground'))
          .copyOption(CopyOptions.LocalDevice)
          .padding(12)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Auto)
      .width('100%')
    }
    .width('100%')
    .borderRadius(OrcaRadius.SURFACE)
    .clip(true)
    .backgroundColor($r('app.color.orca_chat_panel'))
    .border({ width: 0.5, color: $r('app.color.orca_border') })
    .draggable(true)
    .onDragStart((event: DragEvent) => {
      try {
        const data = new unifiedDataChannel.UnifiedData();
        const rec = new unifiedDataChannel.PlainText();
        rec.textContent = this.code;
        data.addRecord(rec);
        event.setData(data);
        systemKits.haptics.impact('light');
      } catch {}
      return {};
    })
  }
}

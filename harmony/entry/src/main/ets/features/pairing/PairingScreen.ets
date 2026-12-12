import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BreakpointType, ROUTE_SETTINGS_TAILSCALE } from '../../navigation/Routes';
import { AppStore } from '../../state/AppStore';
import { getWindowMetrics, WindowMetricsState } from '../../state/WindowMetricsState';
import { embeddedTailscaleService } from '../../tailscale/embedded-tailscale-service';
import { createInitialTailscaleSnapshot, TailscaleStateSnapshot } from '../../tailscale/tailscale-types';
import { OrcaGroupedCard, OrcaPrimaryButton, OrcaTextArea } from '../../ui/OrcaPrimitives';
import {
  OrcaIconSize,
  OrcaRadius,
  OrcaSpacing,
  OrcaTouch,
  contentMaxWidth,
  horizontalInset,
  orcaScrollBarState,
  orcaScrollBarWidth,
  safeBottomInset
} from '../../ui/OrcaTheme';
import { PageHeaderBar } from '../../ui/StatusViews';
import { SettingsRowItem } from '../../ui/SwipeRows';
import { t } from '../../i18n/harmony-i18n';
import { buildI18nParams } from '../../state/SettingsState';

@ComponentV2
export struct PairingScreen {
  @Param store: AppStore = new AppStore();
  @Param rev: number = 0;
  @Param breakpoint: BreakpointType = 'sm';
  @Event onBack: () => void = () => {};
  @Event onOfferReady: () => void = () => {};
  @Event onOpenTailscaleSettings: (() => void) | undefined = undefined;

  @Local private code: string = '';
  @Local private tailscaleSnap: TailscaleStateSnapshot = createInitialTailscaleSnapshot();

  private readonly windowMetrics: WindowMetricsState = getWindowMetrics();
  private unsubscribeTailscale: (() => void) | null = null;

  private effectiveBreakpoint(): BreakpointType {
    return this.windowMetrics.windowBreakpoint || this.breakpoint;
  }

  aboutToAppear(): void {
    this.code = this.store.pairingCode;
    this.tailscaleSnap = embeddedTailscaleService.getSnapshot();
    this.unsubscribeTailscale = embeddedTailscaleService.onStateChange((next: TailscaleStateSnapshot) => {
      this.tailscaleSnap = next;
    });
  }

  aboutToDisappear(): void {
    if (this.unsubscribeTailscale) {
      this.unsubscribeTailscale();
      this.unsubscribeTailscale = null;
    }
  }

  private openTailscaleSettings(): void {
    if (this.onOpenTailscaleSettings) {
      this.onOpenTailscaleSettings();
      return;
    }
    this.store.openRoute({ kind: 'settings', route: ROUTE_SETTINGS_TAILSCALE });
  }


  private async scanQr(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.store.kits) {
      const res = await this.store.kits.scan.scanQrCode(ctx);
      if (res.ok && res.text) {
        this.code = res.text;
        this.store.pairingCode = res.text;
        if (this.store.acceptPairingCode(res.text)) {
          this.onOfferReady();
        }
      } else if (!res.cancelled) {
        this.store.setBanner(
          res.message || t('home.pairing.scanFailed'),
          true
        );
      }
      return;
    }
    try {
      const result = await scanBarcode.startScanForResult(ctx, {
        scanTypes: [scanCore.ScanType.QR_CODE]
      });
      this.code = result.originalValue;
      this.store.pairingCode = result.originalValue;
      if (this.store.acceptPairingCode(result.originalValue)) {
        this.onOfferReady();
      }
    } catch {
      this.store.setBanner(
        t('home.harmony.scanFailed'),
        true
      );
    }
  }

  private async pasteFromClipboard(): Promise<void> {
    this.store.kits?.haptics.impact('light');
    if (this.store.kits) {
      const result = await this.store.kits.pasteboard.readTextDetailed();
      if (!result.ok) {
        const msg = result.denied
          ? t('home.pairing.clipboardDeniedManual')
          : (result.error || t('home.pairing.clipboardReadFailed'));
        this.store.setBanner(msg, true);
        return;
      }
      const trimmed = result.text.trim();
      if (trimmed.length > 0) {
        this.code = trimmed;
        this.store.pairingCode = this.code;
      } else {
        this.store.setBanner(t('home.pairing.clipboardEmpty'), false);
      }
      return;
    }

    // Fallback when kits facade is unavailable: read directly under PasteButton temporary auth.
    try {
      const board = pasteboard.getSystemPasteboard();
      const hasData = await board.hasData();
      if (!hasData) {
        this.store.setBanner(t('home.pairing.clipboardEmpty'), false);
        return;
      }
      const data = await board.getData();
      const trimmed = (data.getPrimaryText() ?? '').trim();
      if (trimmed.length > 0) {
        this.code = trimmed;
        this.store.pairingCode = this.code;
      } else {
        this.store.setBanner(t('home.pairing.clipboardEmpty'), false);
      }
    } catch (err) {
      const bizErr = err as BusinessError;
      const code = bizErr?.code ?? 0;
      const message = bizErr?.message ?? String(err);
      const denied = code === 201 || code === 12900003 || message.toLowerCase().includes('permission');
      this.store.setBanner(
        denied ? t('home.pairing.clipboardDeniedManual') : (message || t('home.pairing.clipboardReadFailed')),
        true
      );
    }
  }

  build() {
    Column({ space: 0 }) {
      PageHeaderBar({
        title: t('home.computers.pairComputer'),
        subtitle: t('home.pairing.subtitle'),
        backA11y: t('common.back'),
        onBack: () => this.onBack()
      })

      Scroll() {
        Column() {
          Column({ space: OrcaSpacing.LG }) {
            OrcaPrimaryButton({
              label: t('app.pairScan.scanCode'),
              leadingSymbol: $r('sys.symbol.qrcode'),
              onTap: () => {
                void this.scanQr();
              }
            })

            Column({ space: 10 }) {
              Row({ space: 10 }) {
                Text(t('home.pairing.pasteTitle'))
                  .fontSize($r('app.float.orca_rowtitle_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .layoutWeight(1)
                PasteButton({
                  icon: PasteIconStyle.LINES,
                  text: PasteDescription.PASTE,
                  buttonType: ButtonType.Capsule
                })
                  .height(OrcaTouch.ICON_BUTTON)
                  .fontSize($r('app.float.orca_buttoncompact_size'))
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.orca_foreground'))
                  .iconColor($r('app.color.orca_foreground'))
                  .backgroundColor($r('app.color.orca_composer_control'))
                  .borderWidth(0.5)
                  .borderColor($r('app.color.orca_border'))
                  .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                    if (result === PasteButtonOnClickResult.SUCCESS) {
                      void this.pasteFromClipboard();
                    } else {
                      this.store.setBanner(t('home.pairing.clipboardDeniedManual'), true);
                    }
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              OrcaTextArea({
                value: this.code,
                placeholder: t('home.pairing.pastePlaceholder'),
                areaHeight: 148,
                fieldRadius: OrcaRadius.SURFACE,
                fieldBg: $r('app.color.orca_card'),
                onChange: (value: string) => {
                  this.code = value;
                  this.store.pairingCode = value;
                }
              })
            }
            .width('100%')
            .margin({ top: OrcaSpacing.XS })

            OrcaPrimaryButton({
              label: t('common.continue'),
              isEnabled: this.code.trim().length > 0,
              onTap: () => {
                if (this.store.acceptPairingCode(this.code)) {
                  this.onOfferReady();
                }
              }
            })

            OrcaGroupedCard() {
              SettingsRowItem({
                title: t('home.pairing.tailnetTitle'),
                subtitle: this.tailscaleSnap.state === 'running'
                  ? (this.tailscaleSnap.selfIp
                    ? t('home.pairing.tailnetConnectedWithIp', buildI18nParams('ip', this.store.displayIp(this.tailscaleSnap.selfIp)))
                    : t('home.pairing.tailnetConnected'))
                  : t('home.pairing.tailnetSignInFirst'),
                trailingValue: this.tailscaleSnap.state === 'running'
                  ? (this.store.displayIp(this.tailscaleSnap.selfIp) || t('home.pairing.connected'))
                  : t('home.pairing.setUp'),
                leadingSymbol: $r('sys.symbol.link'),
                leadingSymbolColor: $r('app.color.orca_blue'),
                grouped: true,
                onTap: () => this.openTailscaleSettings()
              })
            }

            OrcaGroupedCard({ cardPadding: OrcaSpacing.LG }) {
              Column({ space: OrcaSpacing.XSM }) {
                Row({ space: OrcaSpacing.SM }) {
                  SymbolGlyph($r('sys.symbol.info_circle'))
                    .fontSize(OrcaIconSize.MD)
                    .fontColor([$r('app.color.orca_blue')])
                  Text(t('home.pairing.howToTitle'))
                    .fontSize($r('app.float.orca_rowtitle_size'))
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.orca_foreground'))
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Text(t('home.pairing.howToBody'))
                  .fontSize($r('app.float.orca_footnote_size'))
                  .lineHeight(20)
                  .fontColor($r('app.color.orca_muted'))
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: contentMaxWidth(this.effectiveBreakpoint()) })
          .padding({
            left: horizontalInset(this.effectiveBreakpoint()),
            right: horizontalInset(this.effectiveBreakpoint()),
            top: OrcaSpacing.SM,
            bottom: safeBottomInset(this.windowMetrics.navIndicatorHeightVp, OrcaSpacing.XL)
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
      }
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(orcaScrollBarState(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .scrollBarWidth(orcaScrollBarWidth(this.effectiveBreakpoint(), this.windowMetrics.is2in1))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.orca_grouped'))
  }
}

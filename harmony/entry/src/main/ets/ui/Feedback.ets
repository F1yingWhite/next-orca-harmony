import { LengthMetrics, SymbolGlyphModifier, TextModifier, UIContext, promptAction } from '@kit.ArkUI';
import {
  HdsSnackBar,
  SnackBarIconOptions,
  SnackBarIconType,
  SnackBarMessageOptions,
  SnackBarOperationOptions,
  SnackBarOperationType,
  SnackBarStyleOptions
} from '@kit.UIDesignKit';
import { t } from '../i18n/harmony-i18n';
import { BANNER_TRANSITION } from './OrcaMotion';
import { OrcaIconSize, OrcaRadius, OrcaTypography } from './OrcaTheme';

export interface ConfirmDialogOptions {
  title: string;
  message: string;
  confirmLabel: string;
  cancelLabel: string;
  destructive?: boolean;
  onConfirm: () => void;
  onCancel?: () => void;
}

export interface ActionSheetOption {
  title: string;
  action: () => void;
}

export interface SnackBarDetailLabels {
  detailsActionLabel?: string;
  detailsTitle?: string;
  detailsConfirmLabel?: string;
}

const activeSnackBars: WeakMap<UIContext, HdsSnackBar> = new WeakMap<UIContext, HdsSnackBar>();
let fallbackUIContext: UIContext | null = null;

export function registerFallbackUIContext(uiContext: UIContext | null): void {
  fallbackUIContext = uiContext;
}

function resolveFeedbackContext(uiContext?: UIContext): UIContext | null {
  return uiContext ?? fallbackUIContext;
}

function getOrCreateSnackBar(uiContext: UIContext): HdsSnackBar {
  const existing = activeSnackBars.get(uiContext);
  if (existing) {
    return existing;
  }
  const created = new HdsSnackBar(uiContext);
  activeSnackBars.set(uiContext, created);
  return created;
}

export function showToastMessage(message: string, durationMs: number = 2200, uiContext?: UIContext): void {
  if (!message.trim()) {
    return;
  }
  const ctx = resolveFeedbackContext(uiContext);
  if (!ctx) {
    return;
  }
  try {
    ctx.getPromptAction().openToast({
      message: message,
      duration: durationMs,
      bottom: 108
    }).catch(() => {
      // Ignore when UI context is tearing down
    });
  } catch {
    // Ignore when UI context is tearing down
  }
}

export function showAlertMessage(
  title: string,
  message: string,
  confirmLabel?: string,
  uiContext?: UIContext
): void {
  const resolvedConfirmLabel = (confirmLabel && confirmLabel.trim().length > 0)
    ? confirmLabel
    : t('common.ok');
  const ctx = resolveFeedbackContext(uiContext);
  if (!ctx) {
    return;
  }
  try {
    ctx.getPromptAction().showDialog({
      title: title,
      message: message,
      buttons: [
        {
          text: resolvedConfirmLabel,
          color: $r('app.color.orca_blue'),
          primary: true
        }
      ]
    }).catch(() => {
      // Ignore dismissal
    });
  } catch {
    // Ignore when UI context is tearing down
  }
}

export function showConfirmDialog(options: ConfirmDialogOptions, uiContext?: UIContext): void {
  const ctx = resolveFeedbackContext(uiContext);
  if (!ctx) {
    return;
  }
  try {
    const buttons: Array<promptAction.Button> = [
      {
        text: options.cancelLabel,
        color: $r('app.color.orca_muted'),
        primary: false
      },
      {
        text: options.confirmLabel,
        color: options.destructive ? $r('app.color.orca_destructive') : $r('app.color.orca_blue'),
        primary: !options.destructive
      }
    ];
    ctx.getPromptAction().showDialog({
      title: options.title,
      message: options.message,
      buttons: buttons
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        options.onConfirm();
      } else if (options.onCancel) {
        options.onCancel();
      }
    }).catch(() => {
      if (options.onCancel) {
        options.onCancel();
      }
    });
  } catch {
    // Ignore when UI context is tearing down
  }
}

export function showNativeActionSheet(
  title: string,
  message: string,
  options: ActionSheetOption[],
  cancelLabel: string,
  uiContext?: UIContext
): void {
  const ctx = resolveFeedbackContext(uiContext);
  if (!ctx) {
    return;
  }
  const sheets: SheetInfo[] = options.map((opt: ActionSheetOption): SheetInfo => ({
    title: opt.title,
    action: opt.action
  }));
  const sheetOptions: ActionSheetOptions = {
    title: title,
    message: message,
    autoCancel: true,
    cornerRadius: $r('app.float.orca_radius_floating'),
    confirm: {
      value: cancelLabel,
      action: () => {}
    },
    sheets: sheets
  };
  try {
    ctx.showActionSheet(sheetOptions);
  } catch {
    // Ignore when UI context is unavailable
  }
}

export function dismissHarmonySnackBar(uiContext: UIContext): void {
  try {
    const snackBar = activeSnackBars.get(uiContext);
    if (snackBar) {
      snackBar.dismiss();
    }
  } catch {
    // Ignore when UI context is unavailable or snackbar is already dismissed
  }
}

export function showHarmonySnackBar(
  uiContext: UIContext,
  message: string,
  isError: boolean,
  actionLabel?: string,
  onAction?: () => void,
  detailLabels?: SnackBarDetailLabels,
  onDismiss?: () => void
): void {
  if (!message.trim()) {
    dismissHarmonySnackBar(uiContext);
    return;
  }
  try {
    const snackBar = getOrCreateSnackBar(uiContext);
    const iconOptions: SnackBarIconOptions = {
      icon: isError
        ? $r('sys.symbol.exclamationmark_triangle_fill')
        : $r('sys.symbol.checkmark_circle_fill'),
      iconType: SnackBarIconType.NORMAL,
      iconSymbolModifier: new SymbolGlyphModifier().fontColor([
        isError ? $r('app.color.orca_destructive') : $r('app.color.orca_green')
      ])
    };
    const messageOptions: SnackBarMessageOptions = {
      content: message,
      contentModifier: new TextModifier().maxLines(10)
    };
    const trimmedAction = actionLabel ? actionLabel.trim() : '';
    const hasCustomAction = trimmedAction.length > 0;
    const isLongError = isError && !hasCustomAction && message.trim().length > 90;
    const detailsAction = detailLabels?.detailsActionLabel?.trim() || t('common.details');
    const detailsTitle = detailLabels?.detailsTitle?.trim() || t('common.errorDetailsTitle');
    const detailsConfirm = detailLabels?.detailsConfirmLabel?.trim() || t('common.dismiss');
    const effectiveActionLabel = hasCustomAction ? trimmedAction : (isLongError ? detailsAction : '');
    const operationOptions: SnackBarOperationOptions = effectiveActionLabel.length > 0
      ? {
          operationType: SnackBarOperationType.HIGHLIGHT_TEXT_WITH_CLOSE,
          content: effectiveActionLabel,
          onContentClick: () => {
            if (hasCustomAction && onAction) {
              onAction();
            } else if (isLongError) {
              showAlertMessage(
                detailsTitle,
                message,
                detailsConfirm,
                uiContext
              );
            }
            dismissHarmonySnackBar(uiContext);
            onDismiss?.();
          },
          onCloseButtonClick: () => {
            dismissHarmonySnackBar(uiContext);
            onDismiss?.();
          }
        }
      : {
          operationType: SnackBarOperationType.CLOSE_BUTTON_ONLY,
          onCloseButtonClick: () => {
            dismissHarmonySnackBar(uiContext);
            onDismiss?.();
          }
        };
    const styleOptions: SnackBarStyleOptions = {
      backgroundBlurStyle: BlurStyle.COMPONENT_THICK,
      duration: isError ? 5000 : 3000,
      keyboardDownAvoidHeight: LengthMetrics.vp(108),
      keyboardUpAvoidHeight: LengthMetrics.vp(16),
      isHeightAdaptive: true
    };
    snackBar.show(iconOptions, messageOptions, operationOptions, styleOptions);
  } catch {
    showToastMessage(message, isError ? 5000 : 3000, uiContext);
  }
}

@ComponentV2
export struct SnackBarBanner {
  @Param message: string = '';
  @Param isError: boolean = true;
  @Param actionLabel: string = '';
  @Event onDismiss: () => void = () => {};
  @Event onAction: () => void = () => {};

  build() {
    if (this.message) {
      Row({ space: 10 }) {
        SymbolGlyph(this.isError
          ? $r('sys.symbol.exclamationmark_triangle_fill')
          : $r('sys.symbol.checkmark_circle_fill'))
          .fontSize(OrcaIconSize.LG)
          .fontColor([this.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_green')])
        Text(this.message)
          .fontSize(OrcaTypography.SECONDARY)
          .lineHeight(OrcaTypography.SECONDARY_LINE)
          .fontColor($r('app.color.orca_foreground'))
          .layoutWeight(1)
          .maxLines(8)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.actionLabel) {
          Button({ type: ButtonType.Capsule, buttonStyle: ButtonStyleMode.NORMAL }) {
            Text(this.actionLabel)
              .fontSize(OrcaTypography.BUTTON_COMPACT)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.orca_blue'))
              .maxLines(1)
              .maxFontScale(OrcaTypography.MAX_CHROME_SCALE)
          }
            .height(32)
            .padding({ left: 12, right: 12 })
            .flexShrink(0)
            .backgroundColor($r('app.color.orca_accent'))
            .stateEffect(false)
            .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
            .hoverEffect(HoverEffect.Highlight)
            .onClick(() => this.onAction())
        }
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.NORMAL }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(OrcaIconSize.SM)
            .fontWeight(FontWeight.Medium)
            .fontColor([$r('app.color.orca_muted')])
        }
        .width(32)
        .height(32)
        .padding(0)
        .backgroundColor($r('app.color.orca_accent'))
        .responseRegion({ x: -6, y: -6, width: 44, height: 44 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
        .hoverEffect(HoverEffect.Scale)
        .onClick(() => this.onDismiss())
      }
      .width('100%')
      .padding({ left: 16, right: 10, top: 10, bottom: 10 })
      .backgroundColor($r('app.color.orca_card'))
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
      .border({ width: 0.8, color: this.isError ? $r('app.color.orca_destructive') : $r('app.color.orca_border') })
      .borderRadius(OrcaRadius.CARD)
      .shadow({ radius: 16, color: $r('app.color.orca_shadow_floating'), offsetY: 6 })
      .alignItems(VerticalAlign.Center)
      .transition(BANNER_TRANSITION)
    }
  }
}

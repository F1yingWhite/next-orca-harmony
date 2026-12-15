import { curves } from '@kit.ArkUI';

export const SPRING_SNAPPY: ICurve = curves.interpolatingSpring(0, 1, 320, 30);
export const SPRING_SMOOTH: ICurve = curves.springMotion(0.35, 0.92);
export const SPRING_BOUNCY: ICurve = curves.responsiveSpringMotion(0.35, 0.82);

export const CARD_APPEAR_TRANSITION: TransitionEffect = TransitionEffect.OPACITY
  .combine(TransitionEffect.translate({ y: 8 }))
  .animation({ curve: SPRING_SMOOTH });

export const CONTROL_SWAP_TRANSITION: TransitionEffect = TransitionEffect.OPACITY
  .combine(TransitionEffect.scale({ x: 0.9, y: 0.9 }))
  .animation({ curve: SPRING_SNAPPY });

export const BANNER_TRANSITION: TransitionEffect = TransitionEffect.OPACITY
  .combine(TransitionEffect.move(TransitionEdge.BOTTOM))
  .animation({ curve: SPRING_SMOOTH });

export const TOP_BANNER_TRANSITION: TransitionEffect = TransitionEffect.OPACITY
  .combine(TransitionEffect.move(TransitionEdge.TOP))
  .animation({ curve: SPRING_SMOOTH });

export const STEP_SLIDE_TRANSITION: TransitionEffect = TransitionEffect.OPACITY
  .combine(TransitionEffect.translate({ x: 16 }))
  .animation({ curve: SPRING_SMOOTH });

export function orcaContextMenuOptions(): ContextMenuOptions {
  return {
    preview: MenuPreviewMode.IMAGE,
    hapticFeedbackMode: HapticFeedbackMode.ENABLED,
    backgroundColor: $r('app.color.orca_glass_sheet'),
    backgroundBlurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
    outlineColor: $r('app.color.orca_luminous_border'),
    outlineWidth: 0.75
  };
}

export class OrcaMotion {
  static readonly SPRING_SNAPPY: ICurve = SPRING_SNAPPY;
  static readonly SPRING_SMOOTH: ICurve = SPRING_SMOOTH;
  static readonly SPRING_BOUNCY: ICurve = SPRING_BOUNCY;
  static readonly CARD_APPEAR_TRANSITION: TransitionEffect = CARD_APPEAR_TRANSITION;
  static readonly CONTROL_SWAP_TRANSITION: TransitionEffect = CONTROL_SWAP_TRANSITION;
  static readonly BANNER_TRANSITION: TransitionEffect = BANNER_TRANSITION;
  static readonly TOP_BANNER_TRANSITION: TransitionEffect = TOP_BANNER_TRANSITION;
  static readonly STEP_SLIDE_TRANSITION: TransitionEffect = STEP_SLIDE_TRANSITION;
}

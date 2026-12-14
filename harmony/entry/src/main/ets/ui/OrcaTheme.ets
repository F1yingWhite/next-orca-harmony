import { BreakpointType } from '../navigation/Routes';

export class OrcaSpacing {
  static readonly XXS: number = 2;
  static readonly XS: number = 4;
  static readonly XSM: number = 6;
  static readonly SM: number = 8;
  static readonly MD: number = 12;
  static readonly LG: number = 16;
  static readonly LGX: number = 20;
  static readonly XL: number = 24;
  static readonly XXL: number = 32;
}

export class OrcaRadius {
  static readonly MARK: number = 4;
  static readonly TILE: number = 10;
  static readonly CONTROL: number = 12;
  static readonly SURFACE: number = 16;
  static readonly CARD: number = 20;
  static readonly FLOATING: number = 24;
  static readonly PILL: number = 999;
}

export class OrcaIconSize {
  static readonly XS: number = 12;
  static readonly SM: number = 14;
  static readonly MD: number = 16;
  static readonly LG: number = 18;
  static readonly XL: number = 20;
  static readonly XXL: number = 24;
}

export class OrcaTouch {
  static readonly MIN_TARGET: number = 48;
  static readonly ICON_BUTTON: number = 44;
  static readonly COMPACT_CHIP: number = 40;
}

export class OrcaFeedback {
  static readonly PRESSED_OPACITY: number = 0.72;
  static readonly DISABLED_OPACITY: number = 0.4;
}

export class OrcaTypography {
  static readonly MAX_CHROME_SCALE: number = 1.4;
  static readonly MONO_FAMILY: string = 'monospace';

  static readonly PAGE_TITLE: Resource = $r('app.float.orca_pagetitle_size');
  static readonly PAGE_TITLE_LINE: Resource = $r('app.float.orca_pagetitle_line');
  static readonly DETAIL_TITLE: Resource = $r('app.float.orca_detailtitle_size');
  static readonly DETAIL_TITLE_LINE: Resource = $r('app.float.orca_detailtitle_line');
  static readonly NAV_TITLE: Resource = $r('app.float.orca_navtitle_size');
  static readonly NAV_TITLE_LINE: Resource = $r('app.float.orca_navtitle_line');
  static readonly FIELD: Resource = $r('app.float.orca_field_size');
  static readonly FIELD_LINE: Resource = $r('app.float.orca_field_line');
  static readonly ROW_TITLE: Resource = $r('app.float.orca_rowtitle_size');
  static readonly ROW_TITLE_LINE: Resource = $r('app.float.orca_rowtitle_line');
  static readonly BODY: Resource = $r('app.float.orca_body_size');
  static readonly BODY_LINE: Resource = $r('app.float.orca_body_line');
  static readonly BUTTON: Resource = $r('app.float.orca_button_size');
  static readonly BUTTON_LINE: Resource = $r('app.float.orca_button_line');
  static readonly SECONDARY: Resource = $r('app.float.orca_rowsubtitle_size');
  static readonly SECONDARY_LINE: Resource = $r('app.float.orca_rowsubtitle_line');
  static readonly SECTION_HEADER: Resource = $r('app.float.orca_sectionheader_size');
  static readonly SECTION_HEADER_LINE: Resource = $r('app.float.orca_sectionheader_line');
  static readonly BUTTON_COMPACT: Resource = $r('app.float.orca_buttoncompact_size');
  static readonly BUTTON_COMPACT_LINE: Resource = $r('app.float.orca_buttoncompact_line');
  static readonly META: Resource = $r('app.float.orca_meta_size');
  static readonly META_LINE: Resource = $r('app.float.orca_meta_line');
  static readonly BADGE: Resource = $r('app.float.orca_badge_size');
  static readonly BADGE_LINE: Resource = $r('app.float.orca_badge_line');
  static readonly TAB_LABEL: Resource = $r('app.float.orca_tablabel_size');
  static readonly TAB_LABEL_LINE: Resource = $r('app.float.orca_tablabel_line');
  static readonly CODE: Resource = $r('app.float.orca_code_size');
  static readonly CODE_LINE: Resource = $r('app.float.orca_code_line');
  static readonly CODE_DENSE: Resource = $r('app.float.orca_codedense_size');
  static readonly CODE_DENSE_LINE: Resource = $r('app.float.orca_codedense_line');
}

export class OrcaShadow {
  static readonly RAISED: ShadowOptions = {
    radius: 12,
    color: $r('app.color.orca_shadow_floating'),
    offsetX: 0,
    offsetY: 4
  };
  static readonly FLOATING: ShadowOptions = {
    radius: 20,
    color: $r('app.color.orca_shadow_floating'),
    offsetX: 0,
    offsetY: 6
  };
  static readonly FAB: ShadowOptions = {
    radius: 24,
    color: $r('app.color.orca_shadow_fab'),
    offsetX: 0,
    offsetY: 8
  };
  /** @deprecated Consolidated into 3 elevation tiers; use hairline borders or OrcaShadow.RAISED. */
  static readonly HAIRLINE: ShadowOptions = OrcaShadow.RAISED;
}

export function concentricRadius(parentRadius: number, inset: number): number {
  return Math.max(OrcaRadius.MARK, parentRadius - inset);
}

export function contentMaxWidth(breakpoint: BreakpointType): Length {
  if (breakpoint === 'xl') {
    return 880;
  }
  if (breakpoint === 'lg') {
    return 720;
  }
  if (breakpoint === 'md') {
    return 640;
  }
  return '100%';
}

export function horizontalInset(breakpoint: BreakpointType, inSplitPane: boolean = false): number {
  if (inSplitPane) {
    return OrcaSpacing.MD;
  }
  if (breakpoint === 'sm') {
    return OrcaSpacing.LG;
  }
  if (breakpoint === 'xl') {
    return OrcaSpacing.XXL;
  }
  return OrcaSpacing.XL;
}

export function responsivePageTitleSize(breakpoint: BreakpointType): Length {
  if (breakpoint === 'sm') {
    return 20;
  }
  if (breakpoint === 'md') {
    return 22;
  }
  return OrcaTypography.PAGE_TITLE;
}

export function responsivePageTitleLine(breakpoint: BreakpointType): Length {
  if (breakpoint === 'sm') {
    return 26;
  }
  if (breakpoint === 'md') {
    return 28;
  }
  return OrcaTypography.PAGE_TITLE_LINE;
}

export function responsiveRowTitleSize(breakpoint: BreakpointType): Length {
  return breakpoint === 'sm' ? 14 : OrcaTypography.ROW_TITLE;
}

export function responsiveRowTitleLine(breakpoint: BreakpointType): Length {
  return breakpoint === 'sm' ? 19 : OrcaTypography.ROW_TITLE_LINE;
}

export function responsiveSecondarySize(breakpoint: BreakpointType): Length {
  return breakpoint === 'sm' ? 12 : OrcaTypography.SECONDARY;
}

export function responsiveSecondaryLine(breakpoint: BreakpointType): Length {
  return breakpoint === 'sm' ? 16 : OrcaTypography.SECONDARY_LINE;
}

export function responsiveCardPadding(breakpoint: BreakpointType): number {
  return breakpoint === 'sm' ? OrcaSpacing.MD : OrcaSpacing.LG;
}

export function responsiveSectionGap(breakpoint: BreakpointType): number {
  return breakpoint === 'sm' ? OrcaSpacing.MD : OrcaSpacing.LG;
}

export function gridLanes(
  breakpoint: BreakpointType,
  inSplitPane: boolean = false,
  containerWidthVp: number = 0
): number {
  if (breakpoint === 'sm' || inSplitPane) {
    return 1;
  }
  if (containerWidthVp > 0) {
    if (containerWidthVp < 560) {
      return 1;
    }
    if (breakpoint === 'xl' && containerWidthVp >= 840) {
      return 3;
    }
    return 2;
  }
  if (breakpoint === 'xl') {
    return 3;
  }
  return 2;
}

export function chunkGridRows<T>(items: T[], lanes: number): T[][] {
  const safeLanes = Math.max(1, Math.floor(lanes));
  const rows: T[][] = [];
  for (let i = 0; i < items.length; i += safeLanes) {
    rows.push(items.slice(i, i + safeLanes));
  }
  return rows;
}

export function emptyGridSlotIndices(count: number): number[] {
  const slots: number[] = [];
  for (let i = 0; i < count; i++) {
    slots.push(i);
  }
  return slots;
}

export function orcaScrollBarState(breakpoint: BreakpointType, is2in1: boolean = false): BarState {
  return (is2in1 || breakpoint === 'xl') ? BarState.On : BarState.Auto;
}

export function orcaScrollBarWidth(breakpoint: BreakpointType, is2in1: boolean = false): number {
  return (is2in1 || breakpoint === 'xl') ? 6 : 3;
}

export function floatingTabBottomClearance(navIndicatorHeightVp: number): number {
  return 88 + navIndicatorHeightVp;
}

export function safeBottomInset(navIndicatorHeightVp: number, extra: number = OrcaSpacing.LG): number {
  return Math.max(extra, navIndicatorHeightVp + extra);
}

import { OrcaShadow } from './OrcaTheme';

export type OrcaImmersiveSurfaceTier = 'bar' | 'composer' | 'pill' | 'control' | 'fab' | 'card' | 'banner';
export type OrcaPointLightRole = 'card' | 'row' | 'pill' | 'fab' | 'hero';
export type OrcaStatusGlowTone = 'working' | 'needs_you' | 'destructive' | 'none';

const surfaceModifierCache: Map<string, AttributeModifier<CommonAttribute>> = new Map();
const pointLightModifierCache: Map<string, AttributeModifier<CommonAttribute>> = new Map();
const statusGlowModifierCache: Map<string, AttributeModifier<CommonAttribute>> = new Map();

export function isImmersiveMaterialAvailable(): boolean {
  return false;
}

function resolveStatusGlowColor(tone: OrcaStatusGlowTone): Resource | null {
  if (tone === 'working') {
    return $r('app.color.orca_glow_blue');
  }
  if (tone === 'needs_you') {
    return $r('app.color.orca_glow_question');
  }
  if (tone === 'destructive') {
    return $r('app.color.orca_glow_destructive');
  }
  return null;
}

export function orcaPointLightEffect(
  _role: OrcaPointLightRole,
  _accentTone: OrcaStatusGlowTone = 'none'
): VisualEffect | undefined {
  return undefined;
}

class OrcaImmersiveSurfaceModifier implements AttributeModifier<CommonAttribute> {
  private readonly tier: OrcaImmersiveSurfaceTier;
  private readonly statusGlow: OrcaStatusGlowTone;

  constructor(
    tier: OrcaImmersiveSurfaceTier,
    statusGlow: OrcaStatusGlowTone
  ) {
    this.tier = tier;
    this.statusGlow = statusGlow;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    const glowBorder = resolveStatusGlowColor(this.statusGlow);

    if (this.tier === 'fab') {
      instance.backgroundColor($r('app.color.orca_button_primary_bg'));
      instance.shadow(OrcaShadow.FAB);
      return;
    }

    if (this.tier === 'card') {
      instance.backgroundColor($r('app.color.orca_card'));
      instance.border({
        width: 0.75,
        color: glowBorder !== null ? glowBorder : $r('app.color.orca_border')
      });
      instance.shadow(OrcaShadow.RAISED);
      return;
    }

    if (this.tier === 'control' || this.tier === 'pill') {
      instance.backgroundColor($r('app.color.orca_composer_surface'));
      instance.border({
        width: 0.5,
        color: glowBorder !== null ? glowBorder : $r('app.color.orca_border')
      });
      instance.shadow({
        radius: 8,
        color: '#14000000',
        offsetX: 0,
        offsetY: 2
      });
      return;
    }

    // 'bar' | 'composer' | 'banner'
    instance.backgroundColor(
      this.tier === 'composer' ? $r('app.color.orca_composer_surface') : $r('app.color.orca_card')
    );
    instance.border({
      width: 0.5,
      color: glowBorder !== null && this.tier === 'banner' ? glowBorder : $r('app.color.orca_border')
    });
    if (this.tier === 'composer') {
      instance.shadow({
        radius: 14,
        color: '#1A000000',
        offsetX: 0,
        offsetY: 4
      });
    } else if (this.tier === 'banner') {
      instance.shadow({
        radius: 8,
        color: '#14000000',
        offsetX: 0,
        offsetY: 2
      });
    }
  }
}

class OrcaPointLightModifier implements AttributeModifier<CommonAttribute> {
  applyNormalAttribute(_instance: CommonAttribute): void {
    // Intentionally disabled: permanent HDS point-light bloom washes out controls on API 26.
  }
}

class OrcaStatusGlowModifier implements AttributeModifier<CommonAttribute> {
  private readonly tone: OrcaStatusGlowTone;

  constructor(tone: OrcaStatusGlowTone) {
    this.tone = tone;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    const glowColor = resolveStatusGlowColor(this.tone);
    if (glowColor === null) {
      return;
    }
    instance.border({ width: 0.75, color: glowColor });
    instance.shadow({
      radius: 6,
      color: glowColor,
      offsetX: 0,
      offsetY: 2
    });
  }
}

class OrcaComposedModifier implements AttributeModifier<CommonAttribute> {
  private readonly modifiers: ReadonlyArray<AttributeModifier<CommonAttribute>>;

  constructor(modifiers: ReadonlyArray<AttributeModifier<CommonAttribute>>) {
    this.modifiers = modifiers;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    for (let i = 0; i < this.modifiers.length; i++) {
      const mod = this.modifiers[i];
      if (mod.applyNormalAttribute) {
        mod.applyNormalAttribute(instance);
      }
    }
  }
}

/**
 * Floating translucent frosted-glass & elevated card surface modifier.
 * Keeps full signature backwards compatibility while avoiding default ArkUI blue bleed-through.
 */
export function orcaImmersiveSurface(
  tier: OrcaImmersiveSurfaceTier,
  interactive: boolean = false,
  pointLight?: OrcaPointLightRole,
  statusGlow: OrcaStatusGlowTone = 'none'
): AttributeModifier<CommonAttribute> {
  const role: OrcaPointLightRole | null = pointLight ?? null;
  const key = `${tier}:${interactive ? '1' : '0'}:${role ?? 'none'}:${statusGlow}`;
  const cached = surfaceModifierCache.get(key);
  if (cached) {
    return cached;
  }
  const modifier: AttributeModifier<CommonAttribute> = new OrcaImmersiveSurfaceModifier(
    tier,
    statusGlow
  );
  surfaceModifierCache.set(key, modifier);
  return modifier;
}

/**
 * Backwards-compatible no-op modifier (permanent point-light bloom disabled for contrast clarity).
 */
export function orcaPointLight(
  role: OrcaPointLightRole,
  accentTone: OrcaStatusGlowTone = 'none'
): AttributeModifier<CommonAttribute> {
  const key = `${role}:${accentTone}`;
  const cached = pointLightModifierCache.get(key);
  if (cached) {
    return cached;
  }
  const modifier: AttributeModifier<CommonAttribute> = new OrcaPointLightModifier();
  pointLightModifierCache.set(key, modifier);
  return modifier;
}

/**
 * Subtle status border & soft halo shadow for active working / needs_you / destructive surfaces.
 */
export function orcaStatusGlow(
  tone: OrcaStatusGlowTone,
  includePointLight: boolean = true
): AttributeModifier<CommonAttribute> {
  const key = `${tone}:${includePointLight ? '1' : '0'}`;
  const cached = statusGlowModifierCache.get(key);
  if (cached) {
    return cached;
  }
  const modifier: AttributeModifier<CommonAttribute> = new OrcaStatusGlowModifier(tone);
  statusGlowModifierCache.set(key, modifier);
  return modifier;
}

/**
 * Composes multiple CommonAttribute modifiers into a single AttributeModifier slot.
 */
export function orcaComposeModifiers(
  modifiers: ReadonlyArray<AttributeModifier<CommonAttribute>>
): AttributeModifier<CommonAttribute> {
  return new OrcaComposedModifier(modifiers);
}

/**
 * Applies crisp readable sheet surface to SheetOptions.
 */
export function applyImmersiveSheetMaterial(options: SheetOptions): void {
  options.backgroundColor = $r('app.color.orca_sheet_surface');
}

/**
 * Returns undefined so menus/sheets use crisp readable surfaces rather than experimental systemMaterial.
 */
export function orcaImmersiveSheetMaterial(): Object | undefined {
  return undefined;
}

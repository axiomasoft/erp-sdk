export const IMMUTABLE_STATUS_DANGER_OKLCH = 'oklch(0.5500 0.2200 27.00)';
export const DEFAULT_BRAND_ACCENT_LIGHT = 'oklch(0.4900 0.2000 262.00)';
export const DEFAULT_BRAND_ON_ACCENT_LIGHT = 'oklch(0.9900 0.0000 0.00)';
export const DEFAULT_BRAND_SURFACE_LIGHT = 'oklch(0.9850 0.0050 262.00)';
export const DEFAULT_BRAND_ACCENT_DARK = 'oklch(0.7300 0.1400 255.00)';
export const DEFAULT_BRAND_ON_ACCENT_DARK = 'oklch(0.1500 0.0100 255.00)';
export const DEFAULT_BRAND_SURFACE_DARK = 'oklch(0.1600 0.0120 255.00)';

export interface StyleTarget {
  setProperty(name: string, value: string): void;
  removeProperty(name: string): void;
}

export interface AppliedBrandTokens {
  readonly partnerFirmId: string | null;
  readonly orgId: string | null;
  readonly mode: 'light' | 'dark';
  readonly accent: string;
  readonly onAccent: string;
  readonly surface: string;
  readonly statusDanger: string;
}

interface DtcgColorTokenNode {
  readonly $value?: {
    readonly css?: unknown;
  };
}

interface DtcgThemeDocument {
  readonly meta?: {
    readonly partnerFirmId?: unknown;
  };
  readonly ax?: {
    readonly color?: {
      readonly brand?: {
        readonly light?: {
          readonly accent?: DtcgColorTokenNode;
          readonly on_accent?: DtcgColorTokenNode;
          readonly surface?: DtcgColorTokenNode;
        };
        readonly dark?: {
          readonly accent?: DtcgColorTokenNode;
          readonly on_accent?: DtcgColorTokenNode;
          readonly surface?: DtcgColorTokenNode;
        };
      };
    };
  };
}

const NUM = String.raw`-?\d{1,3}(?:\.\d{1,6})?`;
const OKLCH_RE = new RegExp(
  String.raw`^oklch\(\s*${NUM}%?\s+${NUM}%?\s+${NUM}(?:deg)?(?:\s*/\s*${NUM}%?)?\s*\)$`,
);

function readCssOklch(node: DtcgColorTokenNode | undefined, fallback: string): string {
  const css = node?.$value?.css;
  return typeof css === 'string' && OKLCH_RE.test(css) ? css : fallback;
}

export function applyBrandTokens(params: {
  dtcgBrandTokensJcs: string;
  activePartnerFirmId: string | null;
  activeOrgId: string | null;
  mode: 'light' | 'dark';
  target?: StyleTarget;
}): AppliedBrandTokens {
  const { dtcgBrandTokensJcs, activePartnerFirmId, activeOrgId, mode, target } = params;
  const baseAccent = mode === 'dark' ? DEFAULT_BRAND_ACCENT_DARK : DEFAULT_BRAND_ACCENT_LIGHT;
  const baseOnAccent = mode === 'dark' ? DEFAULT_BRAND_ON_ACCENT_DARK : DEFAULT_BRAND_ON_ACCENT_LIGHT;
  const baseSurface = mode === 'dark' ? DEFAULT_BRAND_SURFACE_DARK : DEFAULT_BRAND_SURFACE_LIGHT;

  let resolved: AppliedBrandTokens = {
    partnerFirmId: null,
    orgId: null,
    mode,
    accent: baseAccent,
    onAccent: baseOnAccent,
    surface: baseSurface,
    statusDanger: IMMUTABLE_STATUS_DANGER_OKLCH,
  };

  if (
    activePartnerFirmId !== null &&
    activePartnerFirmId.length > 0 &&
    activeOrgId !== null &&
    activeOrgId.length > 0 &&
    dtcgBrandTokensJcs.trim().length > 0
  ) {
    try {
      const parsed = JSON.parse(dtcgBrandTokensJcs) as DtcgThemeDocument;
      const metaFirm = parsed.meta?.partnerFirmId;
      if (typeof metaFirm !== 'string' || metaFirm === activePartnerFirmId) {
        const modeTokens =
          mode === 'dark' ? parsed.ax?.color?.brand?.dark : parsed.ax?.color?.brand?.light;
        resolved = {
          partnerFirmId: activePartnerFirmId,
          orgId: activeOrgId,
          mode,
          accent: readCssOklch(modeTokens?.accent, baseAccent),
          onAccent: readCssOklch(modeTokens?.on_accent, baseOnAccent),
          surface: readCssOklch(modeTokens?.surface, baseSurface),
          statusDanger: IMMUTABLE_STATUS_DANGER_OKLCH,
        };
      }
    } catch {
      // Keep safe default tokens on malformed theme JSON.
    }
  }

  target?.setProperty('--ax-brand-accent', resolved.accent);
  target?.setProperty('--ax-brand-on-accent', resolved.onAccent);
  target?.setProperty('--ax-brand-surface', resolved.surface);
  target?.setProperty('--ax-status-danger', resolved.statusDanger);
  return resolved;
}

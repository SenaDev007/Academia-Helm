'use client';

/**
 * ============================================================================
 * HELM CONNECT — PALETTE DYNAMIQUE (système de palette de l'école tenante)
 * ============================================================================
 *
 * ⭐ Alignement du module Helm Connect sur le système dynamique de palette
 *    de couleurs de la plateforme : les couleurs dérivent du THÈME DU
 *    TENANT (choisi dans le CMS « Site Institutionnel » en fonction de la
 *    palette de couleurs du logo de l'école tenante) — la même source de
 *    vérité que TenantThemeProvider, qui applique les variables CSS du
 *    thème sur <html>.
 *
 * Mécanisme :
 *   1. `useTenantTheme()` expose le themeId + mode résolus par le provider.
 *   2. Le thème est converti en couleurs hex (resolveThemeVariant + hslToHex).
 *   3. Une palette « chat » est dérivée en JS :
 *        - rail sombre  = teinte primaire de l'école assombrie (identité
 *          WhatsApp conservée : le rail reste sombre, MAIS prend la teinte
 *          de l'école — vert pour une école verte, etc.)
 *        - primary / deep / soft = déclinaisons de la couleur primaire
 *        - accent (doré par défaut) = accent du thème + déclinaisons
 *        - tints = fonds translucides de la primaire
 *   4. Les variables sont posées sur la racine du module (`--hc-*`) et
 *      consommées par les classes Tailwind arbitraires (`bg-[var(--hc-primary)]`).
 *
 * Contraste : `--hc-on-primary`, `--hc-accent-fg` et `--hc-on-rail` sont
 * calculés par luminance relative pour rester lisibles quelle que soit la
 * palette de l'école.
 * ============================================================================
 */

import { useEffect, useMemo, useState } from 'react';
import { useTenantTheme } from '@/providers/TenantThemeProvider';
import {
  getThemeById,
  DEFAULT_ACADEMIA_HELM_THEME,
  resolveThemeVariant,
  hslToHex,
} from '@/lib/themes/themes.config';

// ─── Utilitaires couleur ─────────────────────────────────────────────────────

/** Parse "H S% L%" (format shadcn) → { h, s, l } (s,l en 0..1). */
function parseHsl(hsl: string): { h: number; s: number; l: number } {
  const parts = hsl.trim().split(/\s+/);
  return {
    h: parseFloat(parts[0]) || 0,
    s: Math.min(1, Math.max(0, (parseFloat(parts[1]) || 0) / 100)),
    l: Math.min(1, Math.max(0, (parseFloat(parts[2]) || 0) / 100)),
  };
}

function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v));
}

/** HSL (h en 0..360, s/l 0..1) → hex. */
function hslObjToHex({ h, s, l }: { h: number; s: number; l: number }): string {
  return hslToHex(`${((h % 360) + 360) % 360} ${s * 100}% ${l * 100}%`);
}

/** Hex → { r, g, b } (0..255). */
function hexToRgb(hex: string): { r: number; g: number; b: number } {
  let h = hex.replace('#', '');
  if (h.length === 3) h = h.split('').map((c) => c + c).join('');
  const n = parseInt(h || '000000', 16);
  return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255 };
}

/** Luminance relative (WCAG) d'un hex — 0 (sombre) → 1 (clair). */
function luminance(hex: string): number {
  const { r, g, b } = hexToRgb(hex);
  const f = (c: number) => {
    const v = c / 255;
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
}

/** Premier plan lisible sur un fond donné. */
function readableFg(bgHex: string, dark: string, light: string): string {
  return luminance(bgHex) > 0.42 ? dark : light;
}

/** Hex + alpha (0..1) → rgba() string. */
function rgba(hex: string, a: number): string {
  const { r, g, b } = hexToRgb(hex);
  return `rgba(${r}, ${g}, ${b}, ${a})`;
}

// ─── Palette ─────────────────────────────────────────────────────────────────

export interface HelmConnectPalette {
  /** CSS variables `--hc-*` à poser sur la racine du module. */
  vars: Record<string, string>;
  /** true tant que le thème du tenant n'est pas encore chargé (fallback Helm). */
  loading: boolean;
}

const ALPHA_STEPS = [0.08, 0.1, 0.12, 0.15, 0.2, 0.25, 0.3, 0.4, 0.45, 0.5, 0.6, 0.7, 0.8, 0.9, 1] as const;

function alphaVarName(a: number): string {
  return String(Math.round(a * 100)).padStart(2, '0');
}

/**
 * Construit la palette Helm Connect depuis un thème résolu.
 * Exportée pour tests / usage hors hook.
 */
export function buildHelmConnectPalette(
  primaryHsl: string,
  accentHsl: string,
  darkHexFallback: string,
): Record<string, string> {
  const p = parseHsl(primaryHsl);
  const a = parseHsl(accentHsl);

  // ── Primaire de l'école ──
  const primary = hslObjToHex(p);                                   // couleur principale (boutons, liens)
  const primaryBright = hslObjToHex({ ...p, l: clamp01(p.l + 0.1) }); // dégradés (départ clair)
  const primaryDeep = hslObjToHex({ ...p, l: clamp01(Math.max(p.l - 0.16, 0.2)) }); // hovers / textes
  const primarySoft = hslObjToHex({ ...p, s: clamp01(p.s * 0.92), l: clamp01(Math.min(p.l + 0.26, 0.72)) }); // accents doux

  // ── Rail sombre (identité chat WhatsApp conservée, teinte école) ──
  const rail = hslObjToHex({ h: p.h, s: clamp01(Math.max(p.s, 0.45)), l: 0.15 });
  const rail2 = hslObjToHex({ h: p.h, s: clamp01(Math.max(p.s, 0.5)), l: 0.33 }); // fin de dégradé

  // ── Accent du thème (doré sur la palette Helm par défaut) ──
  const accent = hslObjToHex(a);
  const accentSoft = hslObjToHex({ ...a, l: clamp01(Math.min(a.l + 0.14, 0.82)) });
  const accentDeep = hslObjToHex({ ...a, l: clamp01(Math.max(a.l - 0.16, 0.25)) });

  // ── Premiers plans lisibles ──
  const onPrimary = readableFg(primary, '#0b1d3a', '#ffffff');
  const accentFg = readableFg(accentSoft, rail, '#ffffff');
  const onRail = '#ffffff';

  const vars: Record<string, string> = {
    '--hc-rail': rail,
    '--hc-rail-2': rail2,
    '--hc-primary': primary,
    '--hc-primary-bright': primaryBright,
    '--hc-primary-deep': primaryDeep,
    '--hc-primary-soft': primarySoft,
    '--hc-on-primary': onPrimary,
    '--hc-accent': accent,
    '--hc-accent-soft': accentSoft,
    '--hc-accent-deep': accentDeep,
    '--hc-accent-fg': accentFg,
    '--hc-on-rail': onRail,
    // Bordures/translucides dérivés de la primaire (usages /NN)
    '--hc-primary-border': rgba(primary, 0.3),
    // Barre d'indicateur actif sur le rail (accent lisible sur fond sombre)
    '--hc-active-chip': accentSoft,
    '--hc-active-chip-fg': accentFg,
  };

  // Translucides primaire + accent (alphas constatés dans le module)
  for (const step of ALPHA_STEPS) {
    vars[`--hc-primary-a${alphaVarName(step)}`] = rgba(primary, step);
    vars[`--hc-accent-a${alphaVarName(step)}`] = rgba(accent, step);
    vars[`--hc-rail-a${alphaVarName(step)}`] = rgba(rail, step);
  }

  // darkHexFallback gardé pour compat future (ex. ombres portées)
  void darkHexFallback;

  return vars;
}

/**
 * Hook principal — palette dynamique Helm Connect dérivée du thème tenant.
 *
 * @example
 *   const { vars } = useHelmConnectPalette();
 *   <div style={vars as React.CSSProperties}>…module…</div>
 */
export function useHelmConnectPalette(): HelmConnectPalette {
  const { themeId, mode, ready } = useTenantTheme();

  // mode 'auto' → suit l'OS (résolu côté client pour éviter tout mismatch SSR)
  const [osDark, setOsDark] = useState(false);
  useEffect(() => {
    if (typeof window === 'undefined') return;
    const mq = window.matchMedia('(prefers-color-scheme: dark)');
    setOsDark(mq.matches);
    const handler = (e: MediaQueryListEvent) => setOsDark(e.matches);
    mq.addEventListener('change', handler);
    return () => mq.removeEventListener('change', handler);
  }, []);

  const effectiveMode: 'light' | 'dark' = mode === 'auto' ? (osDark ? 'dark' : 'light') : mode;

  const vars = useMemo(() => {
    const theme = getThemeById(themeId || '') || DEFAULT_ACADEMIA_HELM_THEME;
    const variant = resolveThemeVariant(theme, effectiveMode);
    return buildHelmConnectPalette(variant.colors.primary, variant.colors.accent, hslToHex(variant.colors.sidebar));
  }, [themeId, effectiveMode]);

  return { vars, loading: !ready };
}

'use client';

/**
 * ============================================================================
 * TenantThemeProvider — Applique le thème du tenant à toute l'application
 * ============================================================================
 *
 * Composant client qui :
 *   1. Charge le thème du tenant courant via tenantThemeService.getSettings()
 *   2. Applique les CSS variables sur <html> via useThemeApplier
 *   3. Se met à jour si le thème change (re-fetch sur focus)
 *   4. ⭐ Nouveau — expose le thème résolu (themeId + mode) via un contexte
 *      React (TenantThemeContext) pour que les modules qui construisent des
 *      palettes dérivées en JS (ex. Helm Connect — rail sombre dérivé de la
 *      couleur primaire de l'école) consomment la MÊME source de vérité que
 *      les variables CSS appliquées sur <html>.
 *
 * À placer en haut du layout applicatif (AppLayoutClient) pour que tout
 * l'admin/back-office hérite des couleurs du thème choisi par le directeur.
 *
 * Non-bloquant : si l'API thème échoue, on garde le thème par défaut
 * (Academia Helm Navy/Blue/Gold).
 * ============================================================================
 */

import { useState, useEffect, useCallback, createContext, useContext } from 'react';
import { useThemeApplier } from '@/lib/themes/theme-applier';
import { tenantThemeService } from '@/services/tenant-theme.service';
import type { ThemeMode } from '@/lib/themes/themes.config';

interface Props {
  children: React.ReactNode;
}

// ⭐ Contexte d'exposition du thème tenant résolu (source de vérité unique)
export interface TenantThemeContextValue {
  /** themeId choisi par l'école (null = thème Academia Helm par défaut) */
  themeId: string | null;
  /** mode d'affichage du thème (light / dark / auto) */
  mode: ThemeMode;
  /** true dès que le fetch des settings a répondu (ok ou échec silencieux) */
  ready: boolean;
}

export const TenantThemeContext = createContext<TenantThemeContextValue>({
  themeId: null,
  mode: 'auto',
  ready: false,
});

/**
 * Hook d'accès au thème tenant résolu (thème choisi par l'école selon sa
 * palette logo — cf. CMS « Site Institutionnel » → galerie de thèmes).
 */
export function useTenantTheme(): TenantThemeContextValue {
  return useContext(TenantThemeContext);
}

export function TenantThemeProvider({ children }: Props) {
  const [themeId, setThemeId] = useState<string | null>(null);
  const [mode, setMode] = useState<ThemeMode>('auto');
  const [ready, setReady] = useState(false);

  // Applique le thème sur <html> dès que themeId/mode changent
  useThemeApplier({ themeId, mode });

  // Charge le thème du tenant courant au montage
  const loadTheme = useCallback(async () => {
    try {
      const settings = await tenantThemeService.getSettings();
      if (settings?.themeId) setThemeId(settings.themeId);
      if (settings?.mode) setMode(settings.mode as ThemeMode);
    } catch {
      // Silencieux : on garde le thème par défaut
    } finally {
      setReady(true);
    }
  }, []);

  useEffect(() => {
    loadTheme();
  }, [loadTheme]);

  // Re-fetch quand l'utilisateur revient sur l'onglet (pour capter un changement de thème)
  // ⭐ FIX PERFORMANCE CONCURRENCE — throttle 5 min : avant, CHAQUE focus de
  //    fenêtre (chaque alt-tab) re-fetchait /api/tenant-theme (no-store) —
  //    avec 20 enseignants qui alternent fenêtres, des rafales de requêtes
  //    pour un thème qui change quasi jamais. 5 min = toujours frais assez
  //    pour capter un changement de thème fait par le directeur.
  useEffect(() => {
    let lastFetchAt = Date.now();
    const handler = () => {
      if (Date.now() - lastFetchAt < 5 * 60 * 1000) return;
      lastFetchAt = Date.now();
      loadTheme();
    };
    window.addEventListener('focus', handler);
    return () => window.removeEventListener('focus', handler);
  }, [loadTheme]);

  return (
    <TenantThemeContext.Provider value={{ themeId, mode, ready }}>
      {children}
    </TenantThemeContext.Provider>
  );
}

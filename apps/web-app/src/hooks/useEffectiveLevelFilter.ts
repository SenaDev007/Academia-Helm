'use client';

/**
 * ============================================================================
 * USE EFFECTIVE LEVEL FILTER — filtre de niveau EFFECTIF à envoyer aux API
 * ============================================================================
 *
 * ⭐ FIX « directeur fusion Maternelle + Primaire » (retour promoteur) :
 *   Une école en mode FUSED_MATERNELLE_PRIMAIRE a UN directeur pour les DEUX
 *   niveaux (affectation StaffAdminAssignment schoolLevelCode = 'MAT_PRI').
 *   Son UI doit montrer TOUS les élèves (maternelle + primaire) et des stats
 *   couvrant les DEUX niveaux — pas seulement le niveau auto-sélectionné.
 *
 * Le backend résout déjà le composite 'MAT_PRI' (resolve-school-level.ts →
 * [MATERNELLE, PRIMAIRE]) dans /students/statistics, /dashboard/overview,
 * AccessScopeGuard, etc. Ce hook centralise la règle côté front pour que TOUS
 * les écrans (dashboards, modules) envoient la MÊME valeur :
 *
 *   - sélection 'ALL' (Tous les niveaux / Mon périmètre) → undefined
 *     (le périmètre serveur s'applique — cohérent avec les KPI Axios)
 *   - mode FUSED + niveau MATERNELLE/PRIMARY/NURSERY → 'MAT_PRI'
 *     (les DEUX niveaux fusionnés — miroir de l'affectation MAT_PRI)
 *   - sinon → UUID school_levels (schoolLevelId) ou fallback UUID education
 *
 * Le mode d'administration est lu SYNCHRONIQUEMENT depuis le cache localStorage
 * (écrit par useAdminStructureMode) pour éviter un premier rendu avec le
 * mauvais filtre (maternelle seule) pendant le chargement du mode.
 * ============================================================================
 */

import { useEffect, useState } from 'react';
import { useModuleContext } from './useModuleContext';
import {
  adminStructureService,
  type AdminStructureMode,
} from '@/services/admin-structure.service';

const STORAGE_KEY = 'admin_structure_mode';

/** Codes de niveau qui, en mode FUSED, désignent l'unité Maternelle+Primaire */
const FUSED_UNIT_CODES = ['MATERNELLE', 'PRIMARY', 'PRIMAIRE', 'NURSERY'];

/** Lecture synchrone du mode en cache (écrit par useAdminStructureMode). */
function readCachedMode(): AdminStructureMode | null {
  if (typeof window === 'undefined') return null;
  try {
    const v = localStorage.getItem(STORAGE_KEY);
    if (v === 'FUSED_MATERNELLE_PRIMAIRE' || v === 'SEPARATE') return v;
    return null;
  } catch {
    return null;
  }
}

export function useEffectiveLevelFilter(): string | undefined {
  const { schoolLevel } = useModuleContext();
  const [mode, setMode] = useState<AdminStructureMode | null>(() => readCachedMode());

  // Recharger le mode réel (le cache peut être périmé) — léger : 1 requête,
  // réponse mise en cache localStorage par le service.
  useEffect(() => {
    let cancelled = false;
    adminStructureService
      .getGroups()
      .then((data) => {
        if (cancelled) return;
        setMode(data.mode);
        // Rafraîchir le cache partagé (lu synchroniquement au prochain mount)
        try {
          localStorage.setItem(STORAGE_KEY, data.mode);
        } catch {
          /* ignore quota errors */
        }
      })
      .catch(() => {
        // Cache conservé (déjà initialisé) — sinon reste SEPARATE par défaut
        if (!cancelled && !mode) setMode('SEPARATE');
      });
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!schoolLevel) return undefined;
  // Sélection globale ('ALL' = Tous les niveaux / Mon périmètre) → pas de
  // filtre explicite : le périmètre serveur s'applique (MAT+PRI pour le
  // directeur fusionné, tous les niveaux pour le promoteur).
  if (schoolLevel.id === 'ALL' || schoolLevel.schoolLevelId === 'ALL') return undefined;
  // ⭐ Mode FUSED : un niveau Maternelle/Primaire sélectionné désigne
  //    l'UNITÉ fusionnée → composite résolu côté backend en 2 niveaux.
  if (
    mode === 'FUSED_MATERNELLE_PRIMAIRE' &&
    FUSED_UNIT_CODES.includes((schoolLevel.code || '').toUpperCase())
  ) {
    return 'MAT_PRI';
  }
  return schoolLevel.schoolLevelId || schoolLevel.id;
}

/**
 * ============================================================================
 * TYPES DE TENANT « ÉCOLE » — source unique de vérité
 * ============================================================================
 *
 * ⭐ Décision promoteur 02/12/2026 : type UNIFORME 'SCHOOL' pour toutes les
 * écoles. Les deux chemins de création (OnboardingService.activate et
 * PlatformService.createTenantManually) posent désormais `type: 'SCHOOL'`
 * quel que soit le type d'établissement déclaré (maternelle/primaire/
 * secondaire/les trois) — celui-ci ne sert plus qu'à pré-remplir les
 * niveaux scolaires. Plus AUCUN tenant école n'est créé avec
 * MATERNELLE/PRIMAIRE/SECONDAIRE/MIXTE.
 *
 * ⚠️ Historique : avant cette décision, l'onboarding stockait le type
 * d'établissement déclaré dans Tenant.type (ex : « Le Palmares Plus »,
 * MIXTE en production) — filtrer `type: 'SCHOOL'` EXCLUAIT donc des écoles
 * réelles. Les bases existantes ont été migrées (batch 204) mais ce helper
 * reste LA façon canonique de filtrer « les écoles » (défensif : anciennes
 * bases, exports, régressions) — jamais une comparaison stricte à 'SCHOOL'.
 */

/** Types de tenant représentant un établissement scolaire (insensible à la casse). */
export const SCHOOL_TENANT_TYPES = [
  'SCHOOL',
  'MATERNELLE',
  'PRIMAIRE',
  'SECONDAIRE',
  'MIXTE',
] as const;

/** Filtre Prisma where pour les tenants école (casse-insensible). */
export const schoolTenantTypeFilter = () => ({
  in: SCHOOL_TENANT_TYPES as unknown as string[],
  mode: 'insensitive' as const,
});

/** Ce type de tenant représente-t-il une école ? */
export function isSchoolTenantType(type?: string | null): boolean {
  if (!type) return false;
  const normalized = String(type).trim().toUpperCase();
  return (SCHOOL_TENANT_TYPES as readonly string[]).includes(normalized);
}

/**
 * ============================================================================
 * RISK SCORE — SCOPE & ACCÈS (2026-12-18)
 * ============================================================================
 * Utilitaires partagés RiskScore + Dropout :
 *   - scopeLevelIds : périmètre niveau fail-closed (un compte non résolu ne
 *     voit RIEN — fin du fail-open qui exposait tout le tenant aux parents) ;
 *   - assertDirectionAccess : module Espace Directeur réservé à la direction
 *     (promoteur / direction / plateforme) — retour promoteur : « le module
 *     espace directeur sera visible pour le promoteur aussi » + directeurs.
 * ============================================================================
 */

const DIRECTION_BASE_ROLES = new Set([
  'DIRECTEUR', 'DIRECTOR', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT',
  'DIRECTEUR_ADJOINT', 'DIRECTEUR_DES_ETUDES', 'PROVISEUR', 'SUPER_DIRECTOR',
  'SCHOOL_DIRECTOR', 'DIRECTOR_GENERAL',
]);

const TRANSVERSE_BASE_ROLES = new Set([
  'SUPER_ADMIN', 'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PLATFORM_ADMIN',
  'PLATFORM_SUPPORT', 'PLATFORM_BILLING', 'PLATFORM_MODERATOR',
  'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'OWNER', 'BOARD_PRESIDENT',
  'DIRECTOR_GENERAL', 'SCHOOL_ADMIN', 'SUPER_DIRECTOR', 'ADMIN', 'admin',
]);

/** Retire le suffixe de niveau/piste d'un rôle (DIRECTEUR_MAT_PRI → DIRECTEUR). */
function stripSuffix(role: string): string {
  return String(role || '')
    .trim()
    .replace(/_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC|GEN|EN|FR)$/i, '');
}

/**
 * ⭐ Périmètre niveau FAIL-CLOSED :
 *   - scope absent ou non résolu → [] (aucun niveau visible) ;
 *   - transverse/promoteur (allLevels) → null (pas de filtre — tous niveaux) ;
 *   - sinon → levelIds du scope (tableau non vide garanti).
 */
export function scopeLevelIds(scope: any): string[] | null {
  if (!scope || scope.resolved === false) return [];
  if (scope?.allLevels) return null;
  const ids: any = scope?.levelIds;
  if (Array.isArray(ids) && ids.length > 0) return ids.map(String);
  return [];
}

/**
 * ⭐ Garde métier : l'Espace Directeur (risque + décrochage) est réservé à la
 * direction de l'école et au promoteur. Un enseignant ou un parent ne peut ni
 * lire les scores ni déclencher un recalcul.
 */
export function isDirectionAccess(user: any): boolean {
  const roles: string[] = [];
  if (user?.role) roles.push(String(user.role));
  if (Array.isArray(user?.roles)) {
    for (const r of user.roles) {
      roles.push(typeof r === 'string' ? r : String(r?.role ?? r?.name ?? ''));
    }
  }
  if (user?.isSuperAdmin) return true;
  for (const raw of roles) {
    if (!raw) continue;
    const base = stripSuffix(raw);
    if (DIRECTION_BASE_ROLES.has(base) || TRANSVERSE_BASE_ROLES.has(base)) return true;
  }
  return false;
}

/**
 * Niveaux du périmètre pour un recalcul ciblé (fail-closed) :
 * le recalcul d'un directeur ne couvre QUE ses niveaux.
 */
export function recalculationLevelIds(user: any): string[] | null {
  const ids = scopeLevelIds(user?.scope);
  if (ids === null) return null; // transverse → tout le tenant
  return ids; // [] → rien à recalculer (guard amont a déjà bloqué)
}

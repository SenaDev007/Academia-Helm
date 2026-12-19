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

import { PrismaService } from '../database/prisma.service';
import { resolveSchoolLevelFilter } from '../common/context/resolve-school-level';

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
 *   - scope absent → null (pas de filtre) : l'Espace Directeur est d'abord
 *     gardé par assertDirectionAccess (promoteur / direction uniquement) —
 *     un scope non résolu (erreur ponctuelle de résolution) ne doit JAMAIS
 *     vider tout le module ni faire planter les requêtes SQL ;
 *   - transverse/promoteur (allLevels) → null (pas de filtre — tous niveaux),
 *     Y COMPRIS le scope rétro-compat « open » (resolved:false + allLevels:true
 *     — compte direction sans profil staff : AccessScopeService le rend
 *     volontairement ouvert ; le risk-score doit suivre la même règle) ;
 *   - scope résolu sans niveau ([] ou levelIds vide) → [] (rien — fail-closed,
 *     un compte scopé sans niveau ne voit RIEN) ;
 *   - sinon → levelIds du scope (tableau non vide garanti).
 */
export function scopeLevelIds(scope: any): string[] | null {
  if (!scope) return null;
  if (scope.allLevels === true) return null;
  if (scope.resolved === false) return null;
  const ids: any = scope?.levelIds;
  if (Array.isArray(ids) && ids.length > 0) return ids.map(String);
  return [];
}

/** ⭐ Garde SQL : un tableau VIDE ne doit JAMAIS être bindé dans ANY($n::text[])
 *  (Prisma $queryRawUnsafe ne sait pas typer un array vide → erreur → HTTP 500
 *  sur tout l'Espace Directeur). `null` = pas de filtre ; `[]` = fail-closed. */
export function hasLevelFilter(levelIds: string[] | null): boolean {
  return !!levelIds && levelIds.length > 0;
}

/**
 * ⭐ 2026-12-18 (I1 — retour promoteur « tout doit être bien scopé par
 *    niveau ») : périmètre EFFECTIF = périmètre du compte ∩ filtre niveau
 *    demandé par le client (sélecteur Maternelle/Primaire/Secondaire).
 *
 *  - scope = null (promoteur/transverse)  : le filtre demandé s'applique
 *    tel quel (null = tous les niveaux du tenant) ;
 *  - scope = [ids] (directeur MAT_PRI/SEC) : le filtre demandé est
 *    INTERSECTÉ avec le périmètre — un directeur secondaire qui demande
 *    « Maternelle » obtient [] (fail-closed, aucune fuite) ;
 *  - filtre non fourni → périmètre du compte.
 *
 * @returns null = aucun filtre (tout le périmètre) ; [] = rien ; sinon ids.
 */
export async function computeEffectiveLevelIds(
  prisma: PrismaService,
  tenantId: string,
  scope: any,
  requestedSchoolLevelId?: string | null,
): Promise<string[] | null> {
  const scopeIds = scopeLevelIds(scope);
  if (scopeIds && scopeIds.length === 0) return []; // périmètre vide → rien (fail-closed, sans bind SQL)

  let requestedIds: string[] | null = null;
  if (requestedSchoolLevelId && String(requestedSchoolLevelId).trim()) {
    requestedIds = await resolveSchoolLevelFilter(prisma, tenantId, requestedSchoolLevelId);
  }

  if (scopeIds === null) return requestedIds; // promoteur : filtre libre
  if (requestedIds === null) return scopeIds; // pas de filtre → périmètre
  return requestedIds.filter((id) => scopeIds.includes(id));
}

/**
 * Filtre SQL EXISTS sur le NIVEAU D'INSCRIPTION (StudentEnrollment.schoolLevelId
 * — même colonne que le recalcul) : lecture et écriture alignées, un élève
 * inscrit sans classe affectée (classId NULL) reste visible pour son niveau.
 */
export function enrollmentLevelExistsSql(
  alias: string,
  scoreTableAlias: string,
  paramIndex: number,
): string {
  return ` AND EXISTS (SELECT 1 FROM student_enrollments ${alias}
     WHERE ${alias}."studentId" = ${scoreTableAlias}."studentId"
       AND ${alias}."academicYearId" = ${scoreTableAlias}."academicYearId"
       AND ${alias}."schoolLevelId" = ANY($${paramIndex}::text[]))`;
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

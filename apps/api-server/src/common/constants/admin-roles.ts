/**
 * ============================================================================
 * ADMIN ROLES — Rôles administratifs académia Helm
 * ============================================================================
 *
 * Source unique de vérité pour tous les rôles administratifs d'une école.
 * Utilisé par :
 *   - staff-admin-assignment.service.ts (affectations par niveau)
 *   - stamps-signatures.service.ts (génération de signatures/cachets)
 *   - positions.service.ts (référentiel de postes)
 *   - school-directors.service.ts (rétro-compatibilité)
 *
 * Organisation par niveau scolaire typique :
 *   Maternelle  : Directeur, Surveillant, Secrétaire
 *   Primaire    : Directeur, Surveillant, Secrétaire, Comptable, Secrétaire-Comptable
 *   Secondaire  : Proviseur, Censeur, Surveillant Général, Intendant, Économe,
 *                 Secrétaire, Comptable, Secrétaire-Comptable,
 *                 Conseiller Pédagogique, Directeur des Études,
 *                 Responsable Scolarité, Responsable Orientations
 *
 * Mode bilingue : chaque poste existe en piste FR et piste EN (indépendant).
 * Mode FUSED_MATERNELLE_PRIMAIRE : les postes Maternelle+Primaire sont fusionnés
 *   (schoolLevelCode = 'MAT_PRI').
 * ============================================================================
 */

export const ADMIN_ROLES = [
  // ── Promoteur (propriétaire de l'école) ──
  'PROMOTEUR',              // Promoteur / Fondateur

  // ── Direction ──
  'DIRECTEUR',              // Directeur/Directrice (Maternelle, Primaire)
  'DIRECTEUR_GENERAL',      // Directeur Général (tous niveaux)
  'DIRECTEUR_ADJOINT',      // Directeur Adjoint
  'PROVISEUR',              // Proviseur (Secondaire — cycle 2, lycée)
  'DIRECTEUR_DES_ETUDES',   // Directeur des Études (Secondaire)

  // ── Surveillance / Discipline ──
  'SURVEILLANT_GENERAL',    // Surveillant Général (Secondaire)
  'SURVEILLANT',            // Surveillant de niveau (tous niveaux)

  // ── Censeur ──
  'CENSEUR',                // Censeur (Secondaire — gestion pédagogique)

  // ── Secrétariat ──
  'SECRETAIRE',             // Secrétaire
  'SECRETAIRE_COMPTABLE',   // Secrétaire-Comptable (fusion des deux fonctions)

  // ── Comptabilité / Économat ──
  'COMPTABLE',              // Comptable
  'ECONOME',                // Économe (gestion matérielle)
  'INTENDANT',              // Intendant (Secondaire — alternative à économe)

  // ── Scolarité ──
  'RESP_SCOLARITE',         // Responsable de la Scolarité

  // ── Pédagogie ──
  'CONSEILLER_PEDAGOGIQUE', // Conseiller Pédagogique (Secondaire)

  // ── Orientation ──
  'RESPONSABLE_ORIENTATIONS', // Responsable des Orientations (Secondaire)

  // ── Autre ──
  'AUTRE',                  // Autre poste (libre)
] as const;

export type AdminRole = typeof ADMIN_ROLES[number];

/**
 * Vérifie si un rôle est valide.
 */
export function isValidAdminRole(role: string): role is AdminRole {
  return (ADMIN_ROLES as readonly string[]).includes(role);
}

/**
 * Libellés affichables pour l'UI (français).
 */
export const ADMIN_ROLE_LABELS: Record<AdminRole, string> = {
  PROMOTEUR: 'Promoteur / Fondateur',
  DIRECTEUR: 'Directeur / Directrice',
  DIRECTEUR_GENERAL: 'Directeur Général',
  DIRECTEUR_ADJOINT: 'Directeur Adjoint',
  PROVISEUR: 'Proviseur',
  DIRECTEUR_DES_ETUDES: 'Directeur des Études',
  SURVEILLANT_GENERAL: 'Surveillant Général',
  SURVEILLANT: 'Surveillant',
  CENSEUR: 'Censeur',
  SECRETAIRE: 'Secrétaire',
  SECRETAIRE_COMPTABLE: 'Secrétaire-Comptable',
  COMPTABLE: 'Comptable',
  ECONOME: 'Économe',
  INTENDANT: 'Intendant',
  RESP_SCOLARITE: 'Responsable Scolarité',
  CONSEILLER_PEDAGOGIQUE: 'Conseiller Pédagogique',
  RESPONSABLE_ORIENTATIONS: 'Responsable Orientations',
  AUTRE: 'Autre',
};

/**
 * Rôles typiquement disponibles par niveau scolaire.
 * Utilisé par l'UI pour filtrer les postes proposés selon le niveau sélectionné.
 *
 * ⭐ LOT 225 (demande promoteur) — Proviseur, Intendant, Conseiller Pédagogique,
 *    Responsable Scolarité et Responsable Orientations retirés de la liste
 *    PROPOSÉE ; « Directeur des Études » remplacé par « Directeur ». Les codes
 *    restent dans ADMIN_ROLES/ADMIN_ROLE_LABELS pour les affectations héritées.
 */
export const ROLES_BY_LEVEL: Record<string, AdminRole[]> = {
  MATERNELLE: [
    'PROMOTEUR',
    'DIRECTEUR',
    'SURVEILLANT',
    'SECRETAIRE',
    'SECRETAIRE_COMPTABLE',
    'COMPTABLE',
    'AUTRE',
  ],
  PRIMAIRE: [
    'PROMOTEUR',
    'DIRECTEUR',
    'SURVEILLANT',
    'SECRETAIRE',
    'SECRETAIRE_COMPTABLE',
    'COMPTABLE',
    'ECONOME',
    'AUTRE',
  ],
  SECONDAIRE: [
    'PROMOTEUR',
    'DIRECTEUR',
    'DIRECTEUR_GENERAL',
    'DIRECTEUR_ADJOINT',
    'CENSEUR',
    'SURVEILLANT_GENERAL',
    'SURVEILLANT',
    'SECRETAIRE',
    'SECRETAIRE_COMPTABLE',
    'COMPTABLE',
    'ECONOME',
    'AUTRE',
  ],
  MAT_PRI: [
    'PROMOTEUR',
    'DIRECTEUR',
    'SURVEILLANT',
    'SECRETAIRE',
    'SECRETAIRE_COMPTABLE',
    'COMPTABLE',
    'ECONOME',
    'AUTRE',
  ],
  ALL: ADMIN_ROLES as AdminRole[],
};

/**
 * Rôles de direction (pour filtrer les postes de direction).
 * ⭐ Contient encore PROVISEUR / DIRECTEUR_DES_ETUDES pour la résolution des
 *    affectations HÉRITÉES (bulletins, cachets, portails) — ils ne sont plus
 *    proposés dans la liste du modal (voir ROLES_BY_LEVEL).
 */
export const DIRECTOR_ROLES: AdminRole[] = [
  'DIRECTEUR',
  'DIRECTEUR_GENERAL',
  'DIRECTEUR_ADJOINT',
  'PROVISEUR',
  'DIRECTEUR_DES_ETUDES',
];

/**
 * ⭐ LOT 225 — Libellé fléché selon le sexe du titulaire (miroir frontend) :
 *    directrice si sexe féminin, directeur sinon. Normalise MALE/FEMALE et M/F.
 */
export function isFemaleGender(gender?: string | null): boolean {
  const g = String(gender || '').trim().toUpperCase();
  return g === 'F' || g === 'FEMALE';
}

export function adminRoleLabelFor(role: string, gender?: string | null): string {
  const label = ADMIN_ROLE_LABELS[role as AdminRole] || role;
  if (!isFemaleGender(gender)) return label;
  switch (role) {
    case 'DIRECTEUR':
      return 'Directrice';
    case 'DIRECTEUR_GENERAL':
      return 'Directrice Générale';
    case 'DIRECTEUR_ADJOINT':
      return 'Directrice Adjointe';
    case 'DIRECTEUR_DES_ETUDES':
      return 'Directrice des Études';
    case 'PROVISEUR':
      return 'La Proviseure';
    case 'SURVEILLANT_GENERAL':
      return 'Surveillante Générale';
    case 'SURVEILLANT':
      return 'Surveillante';
    case 'CENSEUR':
      return 'La Censeure';
    default:
      return label;
  }
}

/**
 * ⭐ Mapping AdminRole (staff_admin_assignments) → UserRole (plateforme)
 *    Utilisé par staff-credential.service.ts pour déterminer le rôle du
 *    compte User lors de la création/régénération d'identifiants, et par
 *    staff-admin-assignment.service.ts pour mettre à jour le rôle du User
 *    existant quand une affectation admin est créée.
 *
 *    Prioritaire sur refineUserRole(roleType, position) car l'adminRole
 *    dans staff_admin_assignments est EXACT (pas du texte libre).
 *
 * ⭐⭐ Version niveau-spécifique : la fonction resolveUserRole ci-dessous
 *    prend en paramètre l'adminRole ET le schoolLevelCode de l'affectation
 *    pour produire le UserRole niveau-spécifique correspondant (ex:
 *    SECRETAIRE_COMPTABLE + MAT_PRI → SECRETAIRE_COMPTABLE_MAT_PRI).
 *    Cela garantit que l'AccessScopeGuard (P2) impose correctement les données
 *    par niveau (un SECRETAIRE_COMPTABLE_PRIMAIRE ne voit que le Primaire).
 */
export const ADMIN_ROLE_TO_USER_ROLE: Record<string, string> = {
  // ⭐ HOTFIX 2026-12-07 (retour promoteur) — PROMOTEUR/PROMOTER cartographiés :
  //    AVANT, l'absence de ces clés faisait retomber resolveUserRoleWithLevel /
  //    resolveAggregatedUserRole sur le fallback 'SECRETAIRE' dès qu'un
  //    promoteur avait une affectation (user.role = SECRETAIRE(_MAT_PRI)…), ou
  //    sur le poste de direction cumulé (DIRECTEUR…) — d'où la disparition des
  //    modules Finance et RH de la sidebar du promoteur concerné.
  PROMOTEUR: 'PROMOTEUR',
  PROMOTER: 'PROMOTEUR',
  DIRECTEUR: 'DIRECTEUR',
  DIRECTEUR_GENERAL: 'DIRECTEUR',
  DIRECTEUR_ADJOINT: 'DIRECTEUR',
  PROVISEUR: 'DIRECTEUR',
  DIRECTEUR_DES_ETUDES: 'DIRECTEUR',
  SURVEILLANT_GENERAL: 'SURVEILLANT_GENERAL',
  SURVEILLANT: 'SURVEILLANT',
  CENSEUR: 'CENSEUR',
  SECRETAIRE: 'SECRETAIRE',
  SECRETAIRE_COMPTABLE: 'SECRETAIRE_COMPTABLE',
  COMPTABLE: 'COMPTABLE',
  ECONOME: 'COMPTABLE',
  INTENDANT: 'COMPTABLE',
  RESP_SCOLARITE: 'SECRETAIRE',
  CONSEILLER_PEDAGOGIQUE: 'CENSEUR', // ⭐ Corrigé : était ENSEIGNANT (portail enseignant) → maintenant CENSEUR (portail école)
  RESPONSABLE_ORIENTATIONS: 'SECRETAIRE',
  AUTRE: 'SECRETAIRE',
};

/**
 * ⭐ Résout le UserRole final en tenant compte du niveau scolaire de l'affectation.
 *    Si l'adminRole a une version niveau-spécifique dans ROLE_LEVEL_SCOPES
 *    (ex: SECRETAIRE_COMPTABLE_MAT_PRI), on l'utilise pour que l'AccessScopeGuard (P2)
 *    filtre les données par niveau.
 *
 * @param adminRole L'adminRole de l'affectation (ex: SECRETAIRE_COMPTABLE)
 * @param schoolLevelCode Le code du niveau (ex: MAT_PRI, SEC, MAT, PRI)
 * @returns Le UserRole niveau-spécifique si disponible, sinon le UserRole générique
 */
export function resolveUserRoleWithLevel(adminRole: string, schoolLevelCode: string): string {
  const baseRole = ADMIN_ROLE_TO_USER_ROLE[adminRole] || 'SECRETAIRE';

  // ⭐ HOTFIX 2026-12-07 — le PROMOTEUR n'est JAMAIS niveau-spécifique : le
  //    propriétaire de l'école administre TOUS les niveaux (cf.
  //    getSchoolLevelFilter côté frontend : « Le promoteur n'est JAMAIS
  //    filtré par niveau scolaire »). Un suffixe _MAT/_PRI/_SEC/
  //    _MAT_PRI poserait un périmètre AccessScopeGuard sur ses données.
  if (baseRole === 'PROMOTEUR') return 'PROMOTEUR';

  // ⭐ Construire le rôle niveau-spécifique (ex: SECRETAIRE_COMPTABLE_MAT_PRI)
  const levelSpecificRole = `${baseRole}_${schoolLevelCode}`;

  // Vérifier si ce rôle niveau-spécifique existe dans ROLE_LEVEL_SCOPES
  // (rôles valides — la liste scope est portée par AccessScopeService, P1)
  // ⭐ FIX 2026-09-06 : les codes courts MAT / PRI / SEC sont documentés sur
  //    StaffAdminAssignment (« Code du niveau administré : MAT, PRI, SEC, MAT_PRI, ALL »)
  //    et utilisés en production. AVANT ce fix, une affectation « SECRETAIRE_COMPTABLE @ SEC »
  //    produisait le rôle GÉNÉRIQUE (tous niveaux) — la restriction niveau était
  //    perdue dès la création du compte.
  const LEVEL_SPECIFIC_SUFFIXES = [
    'MATERNELLE', 'PRIMAIRE', 'SECONDAIRE', 'MAT_PRI',
    'MAT', 'PRI', 'SEC',
  ];
  if (LEVEL_SPECIFIC_SUFFIXES.includes(schoolLevelCode)) {
    return levelSpecificRole;
  }

  // ALL / codes inconnus : rôle générique (pas de restriction de niveau via le rôle)
  return baseRole;
}

/**
 * ⭐ FIX CUMULS (2026-09-06) — Agrège PLUSIEURS affectations admin actives.
 *    Avant, seul la PREMIÈRE affectation (take:1) déterminait le rôle →
 *    un staff « Directeur MAT_PRI + Enseignant » ou « Directeur MAT + Directeur SEC »
 *    perdait ses autres casquettes.
 *
 * Stratégie :
 *   - Le rôle de BASE retenu est celui de la plus haute priorité hiérarchique
 *     (le portail/routing frontend en dépend — on garde le profil le plus englobant).
 *   - Le suffixe de NIVEAU reflète l'UNION des niveaux administrés :
 *     MAT+PRI → _MAT_PRI ; MAT+PRI+SEC (ou ALL) → rôle générique (tous niveaux).
 *
 * @param assignments Affectations actives {adminRole, schoolLevelCode}
 * @returns Le UserRole agrégé
 */
const ADMIN_ROLE_PRIORITY: string[] = [
  // ⭐ HOTFIX 2026-12-07 (retour promoteur) — PROMOTEUR en PREMIER : le
  //    promoteur est le PROPRIÉTAIRE de l'école, son profil est le PLUS
  //    englobant. Avant ce fix il était en avant-dernier : un promoteur qui
  //    détient AUSSI un poste de direction (Directeur, Comptable…) était
  //    agrégé vers CE poste (resolveAggregatedUserRole) → user.role devenait
  //    DIRECTEUR/… à la création/régénération d'identifiants → les modules
  //    Finance et RH disparaissaient de sa sidebar (showFinanceModules /
  //    showHrModules = false dans role-portal-map). Même règle que le garde
  //    PROTECTED_ROLES de staff-admin-assignment.service (create) : le rôle
  //    d'un promoteur ne doit JAMAIS être rabaissé par un autre poste.
  'PROMOTEUR',
  'DIRECTEUR_GENERAL', 'DIRECTEUR', 'PROVISEUR', 'DIRECTEUR_DES_ETUDES', 'DIRECTEUR_ADJOINT',
  'CENSEUR', 'SURVEILLANT_GENERAL', 'SURVEILLANT',
  'ECONOME', 'INTENDANT', 'SECRETAIRE_COMPTABLE', 'COMPTABLE',
  'SECRETAIRE', 'RESP_SCOLARITE', 'RESPONSABLE_ORIENTATIONS', 'CONSEILLER_PEDAGOGIQUE', 'AUTRE',
];

const LEVEL_CODE_TO_SET: Record<string, string[]> = {
  MAT: ['MAT'], MATERNELLE: ['MAT'],
  PRI: ['PRI'], PRIMAIRE: ['PRI'],
  SEC: ['SEC'], SECONDAIRE: ['SEC'],
  MAT_PRI: ['MAT', 'PRI'],
  ALL: ['MAT', 'PRI', 'SEC'],
};

const LEVEL_SET_TO_SUFFIX: Record<string, string> = {
  'MAT': 'MAT',
  'PRI': 'PRI',
  'SEC': 'SEC',
  'MAT+PRI': 'MAT_PRI',
};

export function resolveAggregatedUserRole(
  assignments: Array<{ adminRole: string; schoolLevelCode: string }>,
): string {
  if (!assignments || assignments.length === 0) {
    return 'SECRETAIRE';
  }
  if (assignments.length === 1) {
    return resolveUserRoleWithLevel(assignments[0].adminRole, assignments[0].schoolLevelCode);
  }

  // 1. Base role = plus haute priorité parmi les affectations
  let best = assignments[0];
  let bestRank = ADMIN_ROLE_PRIORITY.indexOf(ADMIN_ROLE_TO_USER_ROLE[best.adminRole] || best.adminRole);
  for (const a of assignments) {
    const mapped = ADMIN_ROLE_TO_USER_ROLE[a.adminRole] || a.adminRole;
    const rank = ADMIN_ROLE_PRIORITY.indexOf(mapped);
    if (rank !== -1 && (bestRank === -1 || rank < bestRank)) {
      best = a;
      bestRank = rank;
    }
  }
  const baseRole = ADMIN_ROLE_TO_USER_ROLE[best.adminRole] || 'SECRETAIRE';

  // ⭐ HOTFIX 2026-12-07 — le promoteur (propriétaire) reste PROMOTEUR générique,
  //    quel que soit le cumul de postes ou l'union des niveaux administrés.
  if (baseRole === 'PROMOTEUR') return 'PROMOTEUR';

  // 2. Union des niveaux administrés
  const levelSet = new Set<string>();
  for (const a of assignments) {
    const levels = LEVEL_CODE_TO_SET[a.schoolLevelCode];
    if (!levels) continue; // code inconnu → n'ajoute rien (prudence : on garde le résolu du best)
    levels.forEach((l) => levelSet.add(l));
  }
  if (levelSet.size === 0) {
    // Aucun niveau reconnu → rôle de la meilleure affectation, résolu comme une seule
    return resolveUserRoleWithLevel(best.adminRole, best.schoolLevelCode);
  }
  if (levelSet.has('MAT') && levelSet.has('PRI') && levelSet.has('SEC')) {
    return baseRole; // tous niveaux → générique
  }
  const key = Array.from(levelSet).sort().join('+');
  const suffix = LEVEL_SET_TO_SUFFIX[key];
  return suffix ? `${baseRole}_${suffix}` : baseRole;
}

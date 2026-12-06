/**
 * ============================================================================
 * ADMIN ROLES — Rôles administratifs Academia Helm (FRONTEND COPY)
 * ============================================================================
 *
 * ⚠️  COPIE EXACTE de apps/api-server/src/common/constants/admin-roles.ts
 *     Maintenir les deux fichiers synchronisés en cas de modification.
 *
 * Source unique de vérité pour tous les rôles administratifs d'une école.
 * Utilisé par :
 *   - UnifiedAdministrationWorkspace.tsx (affectations par niveau — point d'entrée centralisé)
 *   - StampDesigner.tsx (génération de signatures/cachets)
 *   - Tout composant frontend qui a besoin de filtrer les postes admin par niveau
 *
 * Organisation par niveau scolaire typique :
 *   Maternelle  : Directeur, Surveillant, Secrétaire
 *   Primaire    : Directeur, Surveillant, Secrétaire, Comptable, Secrétaire-Comptable
 *   Secondaire  : Directeur, Censeur, Surveillant Général, Économe,
 *                 Secrétaire, Comptable, Secrétaire-Comptable
 *
 * ⭐ LOT 225 (demande promoteur) — la liste PROPOSÉE dans le modal « Affecter
 *    un poste administratif » ne contient PLUS : Proviseur, Intendant,
 *    Conseiller Pédagogique, Responsable Scolarité, Responsable Orientations.
 *    « Directeur des Études » est remplacé par « Directeur » (si le titulaire
 *    est de sexe féminin, le système écrit « Directrice » — voir
 *    adminRoleLabelFor()). Les codes retirés RESTENT dans ADMIN_ROLES et
 *    ADMIN_ROLE_LABELS pour l'affichage des affectations héritées et la
 *    compatibilité des documents (bulletins, cachets, portails).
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
 * ⭐ Les clés MAT / PRI / SEC / MAT_PRI correspondent aux `unit` du AdminStructureService
 *    (groupes administratifs). On utilise MAT_PRI pour le mode FUSED_MATERNELLE_PRIMAIRE.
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
  // ⭐ LOT 225 — Proviseur, Intendant, Conseiller Pédagogique, Responsable
  //    Scolarité et Responsable Orientations retirés de la liste proposée ;
  //    « Directeur des Études » remplacé par « Directeur ».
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
 * Alias pour compatibilité avec les `unit` du AdminStructureService.
 * Permet de faire `ROLES_BY_UNIT[unit]` où unit ∈ {MAT, PRI, SEC, MAT_PRI, ALL}.
 */
export const ROLES_BY_UNIT: Record<string, AdminRole[]> = {
  MAT: ROLES_BY_LEVEL.MATERNELLE,
  PRI: ROLES_BY_LEVEL.PRIMAIRE,
  SEC: ROLES_BY_LEVEL.SECONDAIRE,
  MAT_PRI: ROLES_BY_LEVEL.MAT_PRI,
  ALL: ROLES_BY_LEVEL.ALL,
};

/**
 * Rôles de direction (pour filtrer les postes de direction).
 * ⭐ Contient encore PROVISEUR / DIRECTEUR_DES_ETUDES pour la résolution des
 *    affectations HÉRITÉES (bulletins, cachets) — mais ils ne sont plus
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
 * ⭐ LOT 225 — Libellé fléché selon le sexe du titulaire :
 *    « si celui qui a été sélectionné comme étant directeur est de sexe
 *    féminin, le système va systématiquement écrire directrice ; si la
 *    personne est de sexe masculin, on garde directeur ».
 *    Normalise les valeurs MALE/FEMALE (fiche staff) et M/F (anciens flux).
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
    case 'SECRETAIRE':
      return 'Secrétaire';
    default:
      return label;
  }
}

/**
 * Mapping entre les codes de niveaux (MATERNELLE/PRIMAIRE/SECONDAIRE) et les
 * codes d'unités administratives (MAT/PRI/SEC/MAT_PRI) utilisés par le backend.
 * Permet de faire le lien entre /api/school-levels et /api/admin-structure/groups.
 *
 * ⚠️ Les codes de niveaux sont en français (alignés sur l'enum SchoolLevelType
 *    du Prisma schema). Ne pas utiliser 'PRIMARY'/'SECONDARY' (anglais).
 */
export const LEVEL_CODE_TO_UNIT: Record<string, string> = {
  MATERNELLE: 'MAT',
  PRIMAIRE: 'PRI',
  SECONDAIRE: 'SEC',
};

/**
 * Libellés affichables pour les unités administratives.
 */
export const ADMIN_UNIT_LABELS: Record<string, string> = {
  MAT: 'Maternelle',
  PRI: 'Primaire',
  SEC: 'Secondaire',
  MAT_PRI: 'Maternelle + Primaire',
  ALL: 'Tous les niveaux',
};

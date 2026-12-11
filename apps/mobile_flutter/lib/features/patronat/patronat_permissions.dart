// ═══════════════════════════════════════════════════════════════════════════
// Permissions PATRONAT — transposition EXACTE de
// `apps/web-app/src/lib/patronat/permissions.ts` (parité 100 % web↔mobile).
//
// UI Shells par fonction (pattern Academia Helm) :
//   COORDONNATEUR  : le responsable — TOUTE l'application + comptes
//   SECRETAIRE     : secrétariat — registres, candidats, documents, PV
//   TRESORIER      : finances — abonnement, factures, quotas
//   ORGANISATEUR   : organisation — examens, centres, salles, candidats
//   CHARGE_MISSION : suivi & reporting — consultation, rapports
//   SAISIE_NOTES   : secrétaire de saisie (compte provisoire) — UI /saisie
//   OPERATOR / VIEWER : legacy lecture
// ═══════════════════════════════════════════════════════════════════════════

library;

/// Fonctions canoniques qui pilotent l'UI Shell.
enum PatronatFunction {
  coordonnateur,
  secretaire,
  tresorier,
  organisateur,
  chargeMission,
  operator, // legacy PATRONAT_OPERATOR / EXAM_SUPERVISOR
  viewer, // EXAM_VIEWER / inconnu
  saisieNotes,
}

/// Libellés métier des fonctions (mêmes chaînes que PATRONAT_FUNCTION_LABELS).
const Map<PatronatFunction, String> kPatronatFunctionLabels =
    <PatronatFunction, String>{
  PatronatFunction.coordonnateur: 'Coordonnateur',
  PatronatFunction.secretaire: 'Secrétaire',
  PatronatFunction.tresorier: 'Trésorier',
  PatronatFunction.organisateur: 'Organisateur',
  PatronatFunction.chargeMission: 'Chargé de mission',
  PatronatFunction.operator: 'Superviseur',
  PatronatFunction.viewer: 'Observateur',
  PatronatFunction.saisieNotes: 'Secrétaire de saisie',
};

/// Normalise un rôle technique (User.role préfixé, PatronatUser.role court ou
/// legacy) vers la fonction canonique — même switch que `normalizePatronatRole`.
PatronatFunction normalizePatronatRole(String? role) {
  switch (role) {
    case 'PLATFORM_OWNER':
    case 'PLATFORM_SUPER_ADMIN':
    case 'SUPER_ADMIN':
      return PatronatFunction.coordonnateur;
    case 'PATRONAT_ADMIN':
    case 'PATRONAT_COORDONNATEUR':
    case 'COORDONNATEUR':
      return PatronatFunction.coordonnateur;
    case 'PATRONAT_SECRETAIRE':
    case 'SECRETAIRE':
      return PatronatFunction.secretaire;
    case 'PATRONAT_TRESORIER':
    case 'TRESORIER':
      return PatronatFunction.tresorier;
    case 'PATRONAT_ORGANISATEUR':
    case 'ORGANISATEUR':
    case 'PATRONAT_OPERATOR':
      return PatronatFunction.organisateur;
    case 'PATRONAT_CHARGE_MISSION':
    case 'CHARGE_MISSION':
      return PatronatFunction.chargeMission;
    case 'EXAM_SUPERVISOR':
      return PatronatFunction.operator;
    case 'PATRONAT_SAISIE_NOTES':
    case 'SAISIE_NOTES':
      return PatronatFunction.saisieNotes;
    default:
      return PatronatFunction.viewer;
  }
}

/// Libellé lisible d'un rôle technique quelconque.
String patronatRoleLabel(String? role) =>
    kPatronatFunctionLabels[normalizePatronatRole(role)] ?? 'Observateur';

/// Fonctions créables par le coordonnateur (Équipe & Comptes).
const List<PatronatFunction> kCreatableFunctions = <PatronatFunction>[
  PatronatFunction.coordonnateur,
  PatronatFunction.secretaire,
  PatronatFunction.tresorier,
  PatronatFunction.organisateur,
  PatronatFunction.chargeMission,
];

/// Valeur API d'une fonction (POST /federis/patronat/users).
String patronatFunctionApiValue(PatronatFunction f) {
  switch (f) {
    case PatronatFunction.coordonnateur:
      return 'COORDONNATEUR';
    case PatronatFunction.secretaire:
      return 'SECRETAIRE';
    case PatronatFunction.tresorier:
      return 'TRESORIER';
    case PatronatFunction.organisateur:
      return 'ORGANISATEUR';
    case PatronatFunction.chargeMission:
      return 'CHARGE_MISSION';
    case PatronatFunction.saisieNotes:
      return 'SAISIE_NOTES';
    case PatronatFunction.operator:
      return 'OPERATOR';
    case PatronatFunction.viewer:
      return 'VIEWER';
  }
}

// ── Matrice routes ↔ fonctions (UI Shells) — copie de ROUTE_PERMISSIONS ──────

const Map<String, Set<PatronatFunction>> _kRoutePermissions =
    <String, Set<PatronatFunction>>{
  '/dashboard': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.tresorier,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
    PatronatFunction.viewer,
  },
  // §8.2 : réservé aux rôles nationaux — le niveau NATIONAL est vérifié côté API
  '/patronats': <PatronatFunction>{PatronatFunction.coordonnateur},
  '/bureau': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
  },
  '/schools': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.tresorier,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
  },
  '/exams': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.organisateur,
  },
  '/subjects': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
  },
  '/centers': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.organisateur,
  },
  '/candidates': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
  },
  '/grades': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
  },
  '/deliberations': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
  },
  '/documents': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
  },
  '/question-bank': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.organisateur,
  },
  '/reports': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.tresorier,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
    PatronatFunction.viewer,
  },
  '/archives': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.secretaire,
    PatronatFunction.tresorier,
    PatronatFunction.organisateur,
    PatronatFunction.chargeMission,
    PatronatFunction.operator,
    PatronatFunction.viewer,
  },
  '/settings': <PatronatFunction>{
    PatronatFunction.coordonnateur,
    PatronatFunction.tresorier,
  },
  '/team': <PatronatFunction>{PatronatFunction.coordonnateur},
  '/saisie': <PatronatFunction>{PatronatFunction.saisieNotes},
};

/// Vérifie si une fonction peut accéder à une route canonique (/dashboard…).
/// Route inconnue : autorisée (les pages gèrent leur propre protection).
bool canAccessPatronatRoute(String? role, String route) {
  final PatronatFunction fn = normalizePatronatRole(role);
  final String p = route.split('?').first;
  // Réduit à la première section (ex: /schools/xyz → /schools).
  final List<String> segments =
      p.split('/').where((String s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return true;
  final Set<PatronatFunction>? allowed = _kRoutePermissions['/${segments.first}'];
  if (allowed == null) return true;
  return allowed.contains(fn);
}

/// Écriture (boutons d'action) selon le domaine — même switch que `canWrite`.
bool canWritePatronat(String? role, String domain) {
  final PatronatFunction fn = normalizePatronatRole(role);
  switch (domain) {
    case 'exam_org': // examens, centres, salles, affectations
      return fn == PatronatFunction.coordonnateur ||
          fn == PatronatFunction.organisateur;
    case 'candidates': // candidats + import Excel
      return fn == PatronatFunction.coordonnateur ||
          fn == PatronatFunction.organisateur ||
          fn == PatronatFunction.secretaire;
    case 'users': // gestion des comptes
      return fn == PatronatFunction.coordonnateur;
    case 'billing': // abonnement / checkout
      return fn == PatronatFunction.coordonnateur ||
          fn == PatronatFunction.tresorier;
    default:
      return false;
  }
}

/// Carte des modules du shell école — labels EXACTS des sidebars web
/// (`PilotageSidebar.tsx` + `ADMIN_PORTALS` de `admin-portal-map.ts`).
///
/// Règle d'union web respectée : SECRETAIRE_COMPTABLE cumule les modules
/// secrétaire + comptable.
///
/// ⭐ 2026-12-12 — PARITÉ STRICTE (retour promoteur) :
///   • Bibliothèque, Transport, EduCast, Infirmerie sont MASQUÉS sur le web
///     (entrées commentées dans SUPPLEMENTARY_MODULES de PilotageSidebar.tsx,
///     « modules masqués temporairement — seront réactivés lors des mises à
///     jour futures ») → masqués sur le mobile pour TOUS les rôles ;
///   • « Ma Présence & Congés » / « Ma Paie » n'existent PAS dans l'UI du
///     promoteur web (PilotageSidebar — il gère le RH du personnel via le
///     module Personnel, RH & Paie) → retirés du shell promoteur ; ils
///     RESTENT dans les portails dédiés (directeur, secrétaire,
///     secrétaire-comptable, comptable, surveillant, censeur, enseignant),
///     comme les constantes MY_PRESENCE_MODULE / MY_PAYSLIPS_MODULE du
///     web admin-portal-map.ts.
library;

import 'package:flutter/material.dart';

import 'role_portal_map.dart';

const List<SchoolModule> _kFullAccessModules = <SchoolModule>[
  SchoolModule('Tableau de pilotage', '/app', Icons.dashboard),
  SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield, secondaryOnly: true),
  // ⭐ 2026-12-18 (retour promoteur) — Espace Directeur VISIBLE PAR LE
  //    PROMOTEUR : décrochages et score de risque de TOUS les niveaux
  //    (maternelle, primaire, secondaire).
  SchoolModule('Espace Directeur', '/app/director/oversight', Icons.psychology),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Personnel, RH & Paie', '/app/hr', Icons.manage_accounts),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Patronats & Examens', '/app/federis', Icons.hub),
  SchoolModule('Site Institutionnel', '/app/cms', Icons.public),
  SchoolModule('Paramètres', '/app/settings', Icons.settings_outlined),
  SchoolModule('Cantine', '/app/canteen', Icons.restaurant_outlined, isSupplementary: true),
  SchoolModule('Academia Shop', '/app/shop', Icons.shopping_bag_outlined, isSupplementary: true),
];

const List<SchoolModule> _kDirecteurModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/director', Icons.dashboard),
  // ⭐ 2026-12-18 (retour promoteur) — l'Espace Directeur N'EST PLUS limité au
  //    secondaire : visible pour le directeur maternelle/primaire (sa tranche)
  //    comme secondaire (sa tranche) — le filtrage est appliqué côté API via le
  //    périmètre du compte (AccessScope). Le promoteur voit tous les niveaux.
  SchoolModule('Espace Directeur', '/app/director/oversight', Icons.psychology),
  SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  // ⭐ 2026-12-17 (retour promoteur) — VIE SCOLAIRE RETIRÉE du portail
  //    directeur (web + mobile) : le directeur du primaire comme du
  //    secondaire n'a PAS accès au module Vie Scolaire (sanctions/conduite
  //    — réservé au surveillant général, censeur et promoteur).
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Personnel, RH & Paie', '/app/hr', Icons.manage_accounts),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Patronats & Examens fédérés', '/app/federis', Icons.hub),
  SchoolModule('Paramètres', '/app/director/settings', Icons.settings_outlined),
  // ⭐ déc. 2026 (parité web) — Cantine/Academia Shop ABSENTS du portail
  //    directeur web (ADMIN_PORTALS.directeur) → retirés du shell mobile.
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
];

const List<SchoolModule> _kSecretaireModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/secretaire', Icons.dashboard),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Réception des épreuves', '/app/exam-reception', Icons.history_edu),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Patronats & Examens fédérés', '/app/federis', Icons.hub),
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  // ⭐ Parité web 2026-12-08 : module Paramètres « Ma signature de secrétaire »
  SchoolModule('Paramètres', '/app/secretaire/settings', Icons.settings_outlined),
];

const List<SchoolModule> _kSecComptableModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/secretaire-comptable', Icons.dashboard),
  SchoolModule('Encaissements', '/app/finance/payments', Icons.receipt_long),
  SchoolModule('Tableau de bord financier', '/app/comptable', Icons.insights),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Réception des épreuves', '/app/exam-reception', Icons.history_edu),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Personnel, RH & Paie', '/app/hr', Icons.manage_accounts),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  // ⭐ Parité web : Paramètres « Ma signature de secrétaire-comptable » (reçus)
  SchoolModule('Paramètres', '/app/secretaire-comptable/settings', Icons.settings_outlined),
];

const List<SchoolModule> _kComptableModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/comptable', Icons.dashboard),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  // ⭐ déc. 2026 (parité web) — Cantine/Academia Shop ABSENTS du portail
  //    comptable web (ADMIN_PORTALS.comptable) → retirés du shell mobile.
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  // ⭐ Parité web : Paramètres « Ma signature de comptable » (reçus)
  SchoolModule('Paramètres', '/app/comptable/settings', Icons.settings_outlined),
];

const List<SchoolModule> _kSurveillantModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/surveillant', Icons.dashboard),
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield, secondaryOnly: true),
  SchoolModule('Espace Censeur', '/app/censeur', Icons.fact_check, secondaryOnly: true),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  // ⭐ Parité web : Paramètres « Ma signature de surveillant »
  SchoolModule('Paramètres', '/app/surveillant/settings', Icons.settings_outlined),
];

const List<SchoolModule> _kCenseurModules = <SchoolModule>[
  SchoolModule('Espace Censeur', '/app/censeur', Icons.fact_check),
  // ⭐ 2026-12-11 (parité web 1:1) — le portail censeur web inclut
  //    « Ma Présence & Congés » et « Ma Paie » (ADMIN_PORTALS.censeur) :
  //    les écrans existaient déjà en mobile (surveillant/comptable) —
  //    ils sont désormais aussi dans la coque censeur.
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield, secondaryOnly: true),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  // ⭐ Parité web : Paramètres « Ma signature de censeur » (PV, conseils…)
  SchoolModule('Paramètres', '/app/censeur/settings', Icons.settings_outlined),
];

/// Modules du shell école pour un rôle donné.
/// [secondary] : l'école couvre le Secondaire (Vie Scolaire, Espaces…).
List<SchoolModule> modulesForRole(String role, {bool secondary = true}) {
  final String r = role.trim().toUpperCase();
  List<SchoolModule> base;
  if (r.startsWith('DIRECTEUR') ||
      r.startsWith('DIRECTOR') ||
      r == 'PROVISEUR') {
    base = _kDirecteurModules;
  } else if (r.startsWith('SECRETAIRE_COMPTABLE') ||
      r.startsWith('SECRETARY_ACCOUNTANT')) {
    base = _kSecComptableModules;
  } else if (r.startsWith('SECRETAIRE') || r.startsWith('SECRETARY')) {
    base = _kSecretaireModules;
  } else if (r.startsWith('COMPTABLE') ||
      r.startsWith('ACCOUNTANT') ||
      r.startsWith('ECONOME') ||
      r.startsWith('INTENDANT') ||
      r.startsWith('CAISSIER') ||
      r.startsWith('CASHIER') ||
      r.startsWith('CFO') ||
      r.startsWith('FINANCE_MANAGER') ||
      r.startsWith('RECOVERY_MANAGER')) {
    base = _kComptableModules;
  } else if (r.startsWith('SURVEILLANT') || r.startsWith('GENERAL_MONITOR')) {
    base = _kSurveillantModules;
  } else if (r.startsWith('CENSEUR') || r.startsWith('CENSOR')) {
    base = _kCenseurModules;
  } else {
    // ⭐ déc. 2026 (fix audit parité — FIN du fail-open) — rôles auxiliaires
    //    NON migrés vers un portail dédié (HR_MANAGER, PAYROLL_MANAGER,
    //    SCOLARITE, RESP_SCOLARITE, IT_MANAGER, SETTINGS_MANAGER,
    //    COMMUNICATION_*, EXAM_MANAGER, PEDAGOGIC_*, BOARD_PRESIDENT,
    //    AUTRE/OTHER…) : au lieu d'ouvrir l'UI promoteur COMPLÈTE (finance,
    //    RH/paie, paramètres, CMS… qui 403 → « données qui ne s'affichent
    //    pas »), on applique le MÊME filtrage que le web
    //    (role-portal-map.ts getModuleVisibility) :
    //    • Élèves & Scolarité + tableau de pilotage : TOUS les rôles école ;
    //    • Direction (discipline/pédagogie) : DIRECTION_ROLES ;
    //    • Finance : FINANCE_ROLES ; RH : HR_ROLES (HR_MANAGER,
    //      PAYROLL_MANAGER, SECRETAIRE_COMPTABLE) ;
    //    • Examens : EXAM_ROLES ; Communication : COMMUNICATION_ROLES ;
    //    • Paramètres : SETTINGS_ACCESS_ROLES (IT_MANAGER, SETTINGS_MANAGER) ;
    //    • Cantine/Shop : FINANCE_ROLES ∪ COMMUNICATION_ROLES ;
    //    • Federis/CMS : accès complet uniquement (comme le web).
    final String baseRole = r.replaceAll(
        RegExp(r'_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC|GEN|EN)$'),
        '');
    const Set<String> fullAccess = <String>{
      'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SCHOOL_ADMIN',
      'PLATFORM_OWNER', 'PLATFORM_SUPER_ADMIN', 'PLATFORM_ADMIN',
      'SUPER_ADMIN', 'SUPER_DIRECTOR', 'ADMIN',
    };
    const Set<String> direction = <String>{
      'BOARD_PRESIDENT', 'DIRECTOR_GENERAL', 'SCHOOL_DIRECTOR',
      'DEPUTY_DIRECTOR', 'CENSEUR', 'CENSOR', 'SURVEILLANT',
      'SURVEILLANT_GENERAL', 'GENERAL_MONITOR', 'RESP_SECONDAIRE',
      'RESP_PRIMAIRE', 'RESP_MATERNELLE', 'PEDAGOGIC_DIRECTOR',
      'PEDAGOGIC_COORDINATOR', 'SUPER_DIRECTOR', 'DIRECTOR', 'DIRECTEUR',
      'SCOLARITE',
    };
    const Set<String> finance = <String>{
      'CFO', 'FINANCE_MANAGER', 'ACCOUNTANT', 'CASHIER', 'RECOVERY_MANAGER',
      'SECRETAIRE_COMPTABLE', 'ECONOME', 'INTENDANT', 'COMPTABLE',
      'SECRETAIRE', 'CAISSIER',
    };
    const Set<String> hr = <String>{
      'HR_MANAGER', 'PAYROLL_MANAGER', 'SECRETAIRE_COMPTABLE',
    };
    const Set<String> communication = <String>{
      'COMMUNICATION_MANAGER', 'COMMUNICATION_AGENT', 'SCHOOL_LIFE_MANAGER',
      'SECRETAIRE', 'SURVEILLANT', 'SURVEILLANT_GENERAL', 'GENERAL_MONITOR',
    };
    const Set<String> exams = <String>{
      'CENSOR', 'CENSEUR', 'EXAM_MANAGER', 'RESP_SECONDAIRE',
      'RESP_PRIMAIRE', 'RESP_MATERNELLE', 'PEDAGOGIC_COORDINATOR',
      'PEDAGOGIC_DIRECTOR', 'SECRETAIRE', 'SECRETAIRE_COMPTABLE',
      'COMPTABLE', 'SCOLARITE', 'RESP_SCOLARITE', 'SURVEILLANT',
      'SURVEILLANT_GENERAL', 'GENERAL_MONITOR', 'DIRECTOR', 'DIRECTEUR',
    };
    const Set<String> settingsRoles = <String>{'IT_MANAGER', 'SETTINGS_MANAGER'};
    final bool isFull =
        fullAccess.contains(r) || fullAccess.contains(baseRole);
    if (isFull) {
      base = _kFullAccessModules;
    } else {
      final bool isDirection = direction.contains(r) || direction.contains(baseRole);
      final bool isFinance = finance.contains(r) || finance.contains(baseRole);
      final bool isHr = hr.contains(r) || hr.contains(baseRole);
      final bool isComm = communication.contains(r) || communication.contains(baseRole);
      final bool isExams = exams.contains(r) || exams.contains(baseRole);
      final bool isSettings =
          settingsRoles.contains(r) || settingsRoles.contains(baseRole);
      base = <SchoolModule>[
        // Tableau de pilotage + Élèves : visibles pour tous les rôles école.
        const SchoolModule('Tableau de pilotage', '/app', Icons.dashboard),
        const SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
        if (isDirection || isFull)
          const SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
        if (isDirection || isFull)
          const SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield,
              secondaryOnly: true),
        if (isFinance || isFull)
          const SchoolModule('Finances & Économat', '/app/finance',
              Icons.account_balance_wallet),
        if (isExams || isFull)
          const SchoolModule('Examens, Notes & Bulletins', '/app/exams',
              Icons.assignment),
        if (isHr || isFull)
          const SchoolModule('Personnel, RH & Paie', '/app/hr',
              Icons.manage_accounts),
        if (isComm || isFull)
          const SchoolModule('Helm Connect', '/app/communication',
              Icons.chat_bubble_outline),
        if (isFull) ...<SchoolModule>[
          const SchoolModule('Patronats & Examens', '/app/federis', Icons.hub),
          const SchoolModule('Site Institutionnel', '/app/cms', Icons.public),
        ],
        if (isSettings || isFull)
          const SchoolModule('Paramètres', '/app/settings',
              Icons.settings_outlined),
        // Cantine/Shop : finance ∪ communication (miroir web
        // showSupplementaryModules) — sinon masqués.
        if (isFinance || isComm || isFull) ...<SchoolModule>[
          const SchoolModule('Cantine', '/app/canteen',
              Icons.restaurant_outlined,
              isSupplementary: true),
          const SchoolModule('Academia Shop', '/app/shop',
              Icons.shopping_bag_outlined,
              isSupplementary: true),
        ],
      ];
    }
  }
  return base
      .where((SchoolModule m) => secondary || !m.secondaryOnly)
      .toList();
}

/// Accents de portail (couleur d'identité par métier, comme ADMIN_PORTALS).
Color portalAccentForRole(String role) {
  final String r = role.trim().toUpperCase();
  if (r.startsWith('DIRECTEUR') || r.startsWith('DIRECTOR')) {
    return const Color(0xFF6366F1); // indigo
  }
  if (r.startsWith('SECRETAIRE_COMPTABLE') || r.startsWith('SECRETARY_ACCOUNTANT')) {
    return const Color(0xFF10B981); // emerald
  }
  if (r.startsWith('SECRETAIRE') || r.startsWith('SECRETARY')) {
    return const Color(0xFF0EA5E9); // sky
  }
  if (r.startsWith('COMPTABLE') || r.startsWith('ACCOUNTANT') || r.startsWith('ECONOME')) {
    return const Color(0xFF14B8A6); // teal
  }
  if (r.startsWith('SURVEILLANT') || r.startsWith('GENERAL_MONITOR')) {
    return const Color(0xFFF59E0B); // amber
  }
  if (r.startsWith('CENSEUR') || r.startsWith('CENSOR')) {
    return const Color(0xFF8B5CF6); // violet
  }
  return const Color(0xFF114FC4); // bleu Helm
}

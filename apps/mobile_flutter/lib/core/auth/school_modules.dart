/// Carte des modules du shell école — labels EXACTS des sidebars web
/// (`PilotageSidebar.tsx` + `ADMIN_PORTALS` de `admin-portal-map.ts`).
///
/// Règle d'union web respectée : SECRETAIRE_COMPTABLE cumule les modules
/// secrétaire + comptable.
library;

import 'package:flutter/material.dart';

import 'role_portal_map.dart';

const List<SchoolModule> _kFullAccessModules = <SchoolModule>[
  SchoolModule('Tableau de pilotage', '/app', Icons.dashboard),
  SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield, secondaryOnly: true),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Personnel, RH & Paie', '/app/hr', Icons.manage_accounts),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Patronats & Examens', '/app/federis', Icons.hub),
  SchoolModule('Site Institutionnel', '/app/cms', Icons.public),
  SchoolModule('Paramètres', '/app/settings', Icons.settings_outlined),
  SchoolModule('Cantine', '/app/canteen', Icons.restaurant_outlined),
  SchoolModule('Academia Shop', '/app/shop', Icons.shopping_bag_outlined),
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  SchoolModule('Bibliothèque', '/app/library', Icons.local_library),
  SchoolModule('Transport', '/app/transport', Icons.directions_bus),
  SchoolModule('EduCast', '/app/educast', Icons.play_circle_outline),
  SchoolModule('Infirmerie', '/app/infirmary', Icons.medical_services_outlined),
];

const List<SchoolModule> _kDirecteurModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/director', Icons.dashboard),
  SchoolModule('Espace Directeur', '/app/director/oversight', Icons.psychology,
      secondaryOnly: true),
  SchoolModule('Organisation Pédagogique', '/app/pedagogy', Icons.school),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Vie Scolaire', '/app/discipline', Icons.shield, secondaryOnly: true),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Personnel, RH & Paie', '/app/hr', Icons.manage_accounts),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Patronats & Examens fédérés', '/app/federis', Icons.hub),
  SchoolModule('Paramètres', '/app/director/settings', Icons.settings_outlined),
  SchoolModule('Cantine', '/app/canteen', Icons.restaurant_outlined),
  SchoolModule('Academia Shop', '/app/shop', Icons.shopping_bag_outlined),
  SchoolModule('Ma Présence & Congés', '/app/my-presence', Icons.fact_check_outlined),
  SchoolModule('Ma Paie', '/app/my-paie', Icons.wallet_outlined),
  SchoolModule('Bibliothèque', '/app/library', Icons.local_library),
  SchoolModule('Transport', '/app/transport', Icons.directions_bus),
  SchoolModule('EduCast', '/app/educast', Icons.play_circle_outline),
  SchoolModule('Infirmerie', '/app/infirmary', Icons.medical_services_outlined),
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
  SchoolModule('Bibliothèque', '/app/library', Icons.local_library),
  SchoolModule('Transport', '/app/transport', Icons.directions_bus),
  SchoolModule('EduCast', '/app/educast', Icons.play_circle_outline),
  SchoolModule('Infirmerie', '/app/infirmary', Icons.medical_services_outlined),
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
  SchoolModule('Bibliothèque', '/app/library', Icons.local_library),
  SchoolModule('Transport', '/app/transport', Icons.directions_bus),
  SchoolModule('EduCast', '/app/educast', Icons.play_circle_outline),
  SchoolModule('Infirmerie', '/app/infirmary', Icons.medical_services_outlined),
  // ⭐ Parité web : Paramètres « Ma signature de secrétaire-comptable » (reçus)
  SchoolModule('Paramètres', '/app/secretaire-comptable/settings', Icons.settings_outlined),
];

const List<SchoolModule> _kComptableModules = <SchoolModule>[
  SchoolModule('Tableau de bord', '/app/comptable', Icons.dashboard),
  SchoolModule('Finances & Économat', '/app/finance', Icons.account_balance_wallet),
  SchoolModule('Élèves & Scolarité', '/app/students', Icons.groups),
  SchoolModule('Examens, Notes & Bulletins', '/app/exams', Icons.assignment),
  SchoolModule('Helm Connect', '/app/communication', Icons.chat_bubble_outline),
  SchoolModule('Cantine', '/app/canteen', Icons.restaurant_outlined),
  SchoolModule('Academia Shop', '/app/shop', Icons.shopping_bag_outlined),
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
    // Promoteur / full-access / rôles auxiliaires non migrés → UI complète.
    base = _kFullAccessModules;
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

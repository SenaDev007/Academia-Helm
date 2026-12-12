/// Cartographie rôles → portails — transposée de
/// `src/lib/auth/role-portal-map.ts` et `admin-portal-map.ts` (web).
library;

import 'package:flutter/material.dart';

const List<String> kPlatformRoles = <String>[
  'PLATFORM_OWNER',
  'PLATFORM_SUPER_ADMIN',
  'PLATFORM_ADMIN',
  'BILLING_MANAGER',
  'SUPPORT_AGENT',
  'TECHNICAL_OPERATOR',
  'PLATFORM_AUDITOR',
  'SUPER_ADMIN',
];

const List<String> kPromoteurRoles = <String>[
  'PROMOTEUR',
  'PROMOTER',
  'SCHOOL_OWNER',
  'SUPER_DIRECTOR',
];

const List<String> kTeacherRoles = <String>[
  'ENSEIGNANT',
  'TEACHER',
  'PROFESSEUR',
  'INSTITUTEUR',
  'HEAD_TEACHER',
];

const List<String> kParentRoles = <String>[
  'PARENT',
  'ELEVE',
  'STUDENT',
  'GUARDIAN',
  'LEGAL_GUARDIAN',
];

/// Route d'accueil après login — même logique que le web :
/// promoteur multi-écoles → /promoteur, sinon shell selon le métier.
String homeRouteForRole(String role, {int tenantCount = 1}) {
  final String r = role.trim().toUpperCase();
  if (kPlatformRoles.contains(r)) return '/platform';
  if (kPromoteurRoles.any((String p) => r.startsWith(p))) {
    return tenantCount > 1 ? '/promoteur' : '/school';
  }
  if (kTeacherRoles.contains(r) || r.startsWith('ENSEIGNANT')) return '/teacher';
  if (kParentRoles.contains(r) || r.startsWith('ELEVE')) return '/parent';
  return '/school';
}

/// ⭐ DOUBLE CASQUETTE (parité web `getEffectivePortal`) — le PORTAIL
///    choisi prévaut sur le rôle de la base : un secrétaire basculé en UI
///    enseignant arrive sur /teacher, un enseignant basculé en UI école
///    arrive sur /school. Sans portalType connu, repli sur le rôle.
String homeRouteForPortal(String? portalType, String role, {int tenantCount = 1}) {
  final String p = (portalType ?? '').trim().toUpperCase();
  if (p == 'TEACHER') return '/teacher';
  if (p == 'PARENT') return '/parent';
  if (p == 'PLATFORM') return '/platform';
  if (p == 'SCHOOL') {
    final String r = role.trim().toUpperCase();
    if (kPromoteurRoles.any((String x) => r.startsWith(x)) && tenantCount > 1) {
      return '/promoteur';
    }
    return '/school';
  }
  return homeRouteForRole(role, tenantCount: tenantCount);
}

/// Libellé d'affichage d'un rôle — comme `getRoleDisplayLabel` web.
String roleDisplayLabel(String role) {
  final String r = role.trim().toUpperCase();
  if (r.startsWith('PROMOTEUR') || r.startsWith('PROMOTER')) return 'Promoteur';
  if (r.startsWith('DIRECTEUR') || r.startsWith('DIRECTOR')) return 'Directeur';
  if (r.startsWith('SECRETAIRE_COMPTABLE') || r.startsWith('SECRETARY_ACCOUNTANT')) {
    return 'Secrétaire comptable';
  }
  if (r.startsWith('SECRETAIRE') || r.startsWith('SECRETARY')) return 'Secrétaire';
  if (r.startsWith('COMPTABLE') || r.startsWith('ACCOUNTANT') || r.startsWith('ECONOME')) {
    return 'Comptable';
  }
  if (r.startsWith('CENSEUR') || r.startsWith('CENSOR')) return 'Censeur';
  if (r.startsWith('SURVEILLANT') || r.startsWith('GENERAL_MONITOR')) {
    return 'Surveillant';
  }
  if (kTeacherRoles.contains(r)) return 'Enseignant';
  if (kParentRoles.contains(r)) return 'Parent / Élève';
  if (kPlatformRoles.contains(r)) return 'Plateforme';
  // Formatage doux des variantes (DIRECTEUR_MAT_PRI → Directeur).
  final String cleaned = r.split('_').first.toLowerCase();
  return cleaned.isEmpty ? r : cleaned[0].toUpperCase() + cleaned.substring(1);
}

/// Modules du shell école partagé (PilotageLayout) — labels EXACTS du web,
/// section « Modules principaux ».
class SchoolModule {
  final String label;
  final String route;
  final IconData icon;
  final bool secondaryOnly;

  /// ⭐ 2026-12-12 — regroupement de la sidebar (parité web PilotageSidebar) :
  ///    true → section « Modules supplémentaires » (Cantine, Academia Shop) ;
  ///    false → section « Modules principaux ».
  final bool isSupplementary;

  const SchoolModule(
    this.label,
    this.route,
    this.icon, {
    this.secondaryOnly = false,
    this.isSupplementary = false,
  });
}

/// Modules supplémentaires (section repliable web) —
/// UtensilsCrossed → restaurant, ShoppingBag → shopping_bag.
const List<SchoolModule> kExtraModules = <SchoolModule>[
  SchoolModule('Cantine', '/app/canteen', Icons.restaurant),
  SchoolModule('Academia Shop', '/app/shop', Icons.shopping_bag),
];

/// Accents de portail (comme ADMIN_PORTALS web).
const String portalAccentDirecteur = '#6366F1'; // indigo
const String portalAccentSecretaire = '#0EA5E9'; // sky
const String portalAccentSecComptable = '#10B981'; // emerald
const String portalAccentComptable = '#14B8A6'; // teal
const String portalAccentSurveillant = '#F59E0B'; // amber
const String portalAccentCenseur = '#8B5CF6'; // violet

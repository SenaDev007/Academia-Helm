import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'academic_year_controller.dart';
import 'auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// HELPER UNIFIÉ « ANNÉE SCOLAIRE COURANTE » — consommé par TOUS les modules
// (miroir du hook `useAcademicYear()` / `useModuleContext()` web).
//
// ⭐ 2026-12-12 — retour promoteur : « année scolaire non sélectionnée » dans
//    tous les modules. Avant, chaque module lisait uniquement
//    `tenant.academicYearId` (null pour les logins SCHOOL/TEACHER/PARENT —
//    l'API ne renvoie pas le tenant au login) → aucune donnée ne chargeait.
//    Désormais : contexte global [AcademicYearProvider] (année ACTIVE du
//    tenant, résolue au login/shell, injectée en header
//    `x-academic-year-id` sur chaque requête) → repli année enrichie du
//    tenant → repli par-module `GET /academic-years/current` (endpoint API
//    réparé).
// ═══════════════════════════════════════════════════════════════════════════

/// Dans un écran / widget (WidgetRef).
String? academicYearIdFrom(WidgetRef ref) {
  final AcademicYearState ys = ref.read(academicYearProvider);
  final String? global = ys.yearId;
  if (global != null && global.isNotEmpty) return global;
  return ref.read(authControllerProvider).tenant?.academicYearId;
}

/// Dans un contrôleur Riverpod (Ref).
String? academicYearIdFromRef(Ref ref) {
  final AcademicYearState ys = ref.read(academicYearProvider);
  final String? global = ys.yearId;
  if (global != null && global.isNotEmpty) return global;
  return ref.read(authControllerProvider).tenant?.academicYearId;
}

/// Attend une année résolue (à employer au DÉBUT des chargements critiques :
/// dashboard, scolarité, pédagogie, finances, examens — élimine la course
/// entre le premier rendu et la résolution réseau).
Future<AcademicYearState> ensureAcademicYearFrom(WidgetRef ref) =>
    ref.read(academicYearProvider.notifier).ensureResolved();

Future<AcademicYearState> ensureAcademicYearFromRef(Ref ref) =>
    ref.read(academicYearProvider.notifier).ensureResolved();

import 'outbox_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// OFFLINE URL — helpers partagés « famille d'URL → store local ».
//
// Miroir web :
//   • `storeForTable` / `normalizeToIdbStoreName` (store-names.ts) —
//     normalisation d'un nom de table en nom de store SINGULIER ;
//   • `invalidateResponseCacheFamily` (offline-fetch.ts V18) — la famille
//     d'une URL de mutation = chemin amputé de ses segments UUID / verbes
//     d'action finaux (POST /students/123 → famille /students) ;
//   • fusion write-through (mergePendingEntities V18) — n'autorise la fusion
//     que si la famille correspond à un store d'entité connu (aucune fuite
//     vers d'autres familles).
//
// Fichier indépendant (n'importe que outbox_service) pour être utilisé par
// l'ApiClient ET le SyncEngine sans cycle d'imports.
// ═══════════════════════════════════════════════════════════════════════════

/// Tables essentielles du bootstrap initial — même whitelist que le web
/// (`ESSENTIAL_BOOTSTRAP_TABLES`) : dashboard pilotage, finances, pédagogie,
/// RH, élèves/parents, communication, paramètres, modules complémentaires.
const List<String> kEssentialBootstrapTables = <String>[
  // Dashboard pilotage
  'students', 'student_enrollments', 'classes', 'academic_classes',
  'school_levels', 'academic_years',
  // Finances
  'student_accounts', 'finance_transactions', 'fee_structures',
  'fee_overrides', 'fee_regimes', 'payments', 'invoices',
  // Pédagogie
  'subjects', 'attendance_records', 'class_subjects',
  'teacher_class_assignments', 'exam_scores', 'exams', 'evaluations',
  'grades', 'bulletins',
  // RH
  'staff', 'teachers', 'contracts',
  // Élèves : parents / tuteurs
  'guardians',
  // Communication
  'announcements', 'messages',
  // Paramètres
  'school_settings', 'settings_bilingual', 'settings_communication',
  'tenant_features', 'offline_sync_settings',
  // Academia Shop
  'shop_products', 'shop_categories', 'shop_sales', 'shop_orders',
  // Helm Connect / communauté
  'community_channels', 'community_messages', 'community_members',
];

/// Tables supplémentaires écrites par les modules mobiles (miroir
/// ENTITY_TO_TABLE web) — nécessaires au write-through hors ligne.
const List<String> kAdditionalEntityTables = <String>[
  'expenses',
  'payroll_items',
  'leaves',
  'documents',
  'discipline_sanctions',
];

/// Table pour chaque type d'entité — miroir `ENTITY_TO_TABLE` du web
/// (fallback : entityType.toLowerCase() + 's').
String tableForEntityType(String entityType) {
  const Map<String, String> map = <String, String>{
    SyncEntityType.student: 'students',
    SyncEntityType.studentEnrollment: 'student_enrollments',
    SyncEntityType.guardian: 'guardians',
    SyncEntityType.klass: 'classes',
    SyncEntityType.financeTransaction: 'finance_transactions',
    SyncEntityType.studentAccount: 'student_accounts',
    SyncEntityType.feeStructure: 'fee_structures',
    SyncEntityType.feeOverride: 'fee_overrides',
    SyncEntityType.payment: 'payments',
    SyncEntityType.expense: 'expenses',
    SyncEntityType.examScore: 'exam_scores',
    SyncEntityType.evaluation: 'evaluations',
    SyncEntityType.grade: 'grades',
    SyncEntityType.bulletin: 'bulletins',
    SyncEntityType.attendanceRecord: 'attendance_records',
    SyncEntityType.disciplineSanction: 'discipline_sanctions',
    SyncEntityType.staff: 'staff',
    SyncEntityType.payrollItem: 'payroll_items',
    SyncEntityType.leave: 'leaves',
    SyncEntityType.announcement: 'announcements',
    SyncEntityType.message: 'messages',
    SyncEntityType.document: 'documents',
  };
  return map[entityType] ?? '${entityType.toLowerCase()}s';
}

/// Normalise un nom d'entité/table retourné par le backend vers un nom de
/// store SQLite stable — miroir `normalizeToIdbStoreName` / store-names.ts :
/// lowercase, sans séparateurs, singulier (pas de « s » final sauf si le
/// nom singulier finit par « s »).
String storeForTable(String type) {
  String t = type.trim().toLowerCase().replaceAll('_', '').replaceAll('-', '');
  // Singuliarisation simple (students → student, class_diaries → classdiary).
  if (t.length > 3 && t.endsWith('ies')) {
    t = '${t.substring(0, t.length - 3)}y';
  } else if (t.length > 1 && t.endsWith('s') && !t.endsWith('ss')) {
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Stores d'entités « connus » — seuls ceux-là peuvent recevoir une écriture
/// locale hors ligne (write-through) ou fusionner dans une réponse GET
/// (miroir mergePendingEntities web : « aucune fuite vers d'autres familles »).
final Set<String> kKnownEntityStores = <String>{
  for (final String t in kEssentialBootstrapTables) storeForTable(t),
  for (final String t in kAdditionalEntityTables) storeForTable(t),
};

/// Segments d'URL reconnus comme verbes d'action (miroir web
/// invalidateResponseCacheFamily — ils ne désignent pas une entité).
/// ⭐ 2026-12-16 — « bulk » ajouté : POST /institutional-exams/evaluations/bulk
/// (programmation en masse) invalide désormais la famille GET
/// /institutional-exams/evaluations — avant, l'écriture en masse laissait la
/// liste GET en cache 5 min SANS les nouvelles évaluations (miroir web :
/// toute mutation invalide le cache — get-cache.ts:24-31).
const List<String> kActionSegments = <String>[
  'archive',
  'restore',
  'activate',
  'close',
  'promote',
  'validate',
  'admit',
  'pre-register',
  'generate-credentials',
  'duplicate',
  'transfer',
  'refund',
  'resend',
  'sign',
  'return',
  'bulk',
];

final RegExp _uuidSegmentRe = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Famille d'URL d'une requête (miroir `normalizeUrlForCache` +
/// `invalidateResponseCacheFamily` web) : chemin sans query, amputé de ses
/// segments UUID / verbes d'action finaux tant qu'il reste ≥ 2 segments.
///   POST /api/students/123            → /api/students
///   POST /api/finance/payments        → /api/finance/payments
///   DELETE /api/students/{uuid}/archive → /api/students
///   GET  /api/students?page=1         → /api/students
String responseFamilyPath(String url) {
  String path = url;
  final int qIdx = path.indexOf('?');
  if (qIdx >= 0) path = path.substring(0, qIdx);
  final Uri? uri = Uri.tryParse(path);
  if (uri != null && uri.scheme.isNotEmpty) path = uri.path;
  final List<String> segments = path
      .split('/')
      .where((String s) => s.isNotEmpty)
      .toList();
  while (segments.length > 2) {
    final String last = segments.last;
    final bool isUuid = _uuidSegmentRe.hasMatch(last);
    final bool isAction = kActionSegments.contains(last.toLowerCase());
    if (isUuid || isAction) {
      segments.removeLast();
    } else {
      break;
    }
  }
  return '/${segments.join('/')}';
}

/// Store d'entité correspondant à une famille d'URL (dernier segment
/// normalisé), ou null si la famille ne désigne pas un store connu —
/// ex. `/api/students` → `student` ; `/api/dashboard/stats` → null.
String? storeForFamilyPath(String familyPath) {
  final List<String> segments = familyPath
      .split('/')
      .where((String s) => s.isNotEmpty)
      .toList();
  if (segments.isEmpty) return null;
  final String store = storeForTable(segments.last);
  return kKnownEntityStores.contains(store) ? store : null;
}

/// Identifiant d'enregistrement d'une URL d'entité : dernier segment UUID
/// s'il existe (les verbes d'action sont ignorés), sinon le premier segment
/// non-action en partant de la fin.
///   /students/123/archive → 123 ; /students/{uuid} → {uuid} ;
///   /students → « students » (POST : l'appellant le remplace par l'ID local).
String? recordIdFromPath(String url) {
  String path = url;
  final int qIdx = path.indexOf('?');
  if (qIdx >= 0) path = path.substring(0, qIdx);
  final Uri? uri = Uri.tryParse(path);
  if (uri != null && uri.scheme.isNotEmpty) path = uri.path;
  final List<String> segments = path
      .split('/')
      .where((String s) => s.isNotEmpty)
      .toList();
  for (int i = segments.length - 1; i >= 0; i--) {
    final String seg = segments[i];
    if (_uuidSegmentRe.hasMatch(seg)) return seg;
    if (kActionSegments.contains(seg.toLowerCase())) continue;
    return seg;
  }
  return null;
}

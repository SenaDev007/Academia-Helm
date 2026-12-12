// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Recouvrement & Arriérés » — module Finances & Économat (mobile).
// Réplique 1:1 de `RecoveryContent.tsx` (web, route /app/finance/collection)
// — QUATRE sous-onglets (le contenu obsolète RecoveryRemindersContent a été
// remplacé sur le web par le système « collection » complet) :
//   1. « Tableau de bord » — KPIs + répartition par gravité + Top 10 ;
//   2. « Arriérés » — filtres année/niveau/classe/gravité/recherche, vue
//      Liste ou Récapitulatif (niveaux → classes dépliables), sélection
//      multiple, encaissement / modification / write-off / suppression,
//      relances par canal, pagination 50/page + totaux A+B=C ;
//   3. « Relances » — historique des relances avec renvoi email/Helm Connect ;
//   4. « Paramétrage » — relance automatique (canaux, fréquence, niveaux).
// Actions globales : Saisir un arriéré · Importer arriérés · Relance
// manuelle · Détecter arriérés · Lancer escalade auto.
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET   /finance/collection/arrears?academicYearId=
//  • GET   /finance/collection/statistics?academicYearId=
//  • GET   /finance/collection/reminders?academicYearId=
//  • POST  /finance/collection/detect-arrears        { academicYearId }
//  • POST  /finance/collection/run-escalation        { academicYearId }
//  • POST  /finance/collection/arrears/manual        { studentId,
//            academicYearName, amount, reason }
//  • POST  /finance/collection/arrears/:id/payment   { amount,
//            paymentMethod, reference, notes }
//  • PATCH /finance/collection/arrears/:id           { totalDue, totalPaid,
//            notes, reason }
//  • POST  /finance/collection/arrears/:id/write-off { reason }
//  • DELETE /finance/collection/arrears/:id
//  • POST  /finance/collection/arrears/bulk-delete   { ids }
//  • POST  /finance/recovery-reminders/:arrearId/notify
//            { channels:['email','helm_connect'], level }
//  • POST  /finance/recovery-reminders/manual        { studentAccountId,
//            level:'WARNING', channel:'SMS' }   (fallback ancien système)
//  • DELETE /finance/recovery-reminders/:id
//  • GET   /finance/settings · PATCH /finance/settings
//  • POST  /finance/settings/run-auto-recovery
//  • GET   /finance/arrears-import/template + POST preview/run
//  • GET   /academic-years (filtre année), /finance/accounts (sélecteurs)
//
// Écart noté : les exports Excel/PDF du web sont générés CÔTÉ CLIENT
// (jsPDF/SheetJS, aucun endpoint serveur) — le mobile fournit un export CSV
// réel des arriérés filtrés via la feuille de partage système.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../students/students_widgets.dart';
import 'finance_recovery_sheets.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_kNum.format(v ?? 0)} F CFA';

// Couleurs Tailwind du web, recopiées à l'identique.
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue700 = HelmPalette.navy700;
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kBlue100 = Color(0xFFDBEAFE);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue800 = HelmPalette.navy800;
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kIndigo700 = Color(0xFF4338CA);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald200 = Color(0xFFA7F3D0);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose200 = Color(0xFFFECDD3);
const Color _kRose100 = Color(0xFFFFE4E6);
const Color _kOrange600 = Color(0xFFEA580C);
const Color _kOrange700 = Color(0xFFC2410C);
const Color _kOrange100 = Color(0xFFFFEDD5);
const Color _kOrange200 = Color(0xFFFED7AA);
const Color _kOrange50 = Color(0xFFFFF7ED);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber500 = Color(0xFFF59E0B);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kRed600 = Color(0xFFDC2626);
const Color _kRed50 = Color(0xFFFEF2F2);
const Color _kRed700 = Color(0xFFB91C1C);
const Color _kPurple700 = Color(0xFF7E22CE);
const Color _kPurple200 = Color(0xFFE9D5FF);
const Color _kPurple50 = Color(0xFFFAF5FF);
const Color _kRose600Grad = Color(0xFFE11D48);

// ── Niveaux de gravité (ARREARS_LEVEL_CONFIG web) ──
const Map<String, ({String label, Color color, Color bg, Color border})>
    _kLevelConfig = <String, ({String label, Color color, Color bg, Color border})>{
  'LOW': (label: 'Faible', color: _kBlue800, bg: _kBlue50, border: _kBlue200),
  'MEDIUM': (label: 'Moyen', color: _kAmber700, bg: _kAmber50, border: _kAmber200),
  'HIGH': (label: 'Élevé', color: _kOrange700, bg: _kOrange50, border: _kOrange200),
  'CRITICAL': (label: 'Critique', color: _kRose700, bg: _kRose50, border: _kRose200),
};

const List<String> _kLevelOrder = <String>['LOW', 'MEDIUM', 'HIGH', 'CRITICAL'];

// ── Niveaux de relance (REMINDER_LEVEL_CONFIG web) ──
const Map<String, String> _kReminderLevelLabels = <String, String>{
  'WARNING': 'Avertissement',
  'URGENT': 'Urgent',
  'FINAL_NOTICE': 'Mise en demeure',
  'PREMIERE_RELANCE': 'Première relance',
  'DEUXIEME_RELANCE': 'Deuxième relance',
  'MISE_EN_DEMEURE': 'Mise en demeure',
};

// ── Statuts d'arriérés (ARREAR_STATUS_LABELS web) ──
const Map<String, ({String label, Color color, Color bg})> _kStatusConfig =
    <String, ({String label, Color color, Color bg})>{
  'OPEN': (label: 'Ouvert', color: _kRose700, bg: _kRose50),
  'PARTIALLY_PAID': (label: 'Partiellement payé', color: _kAmber700, bg: _kAmber50),
  'PAID': (label: 'Soldé', color: _kEmerald700, bg: _kEmerald50),
  'WRITTEN_OFF': (label: 'Abandonné', color: _kSlate700, bg: _kSlate100),
  'TRANSFERRED': (label: 'Reporté', color: _kIndigo700, bg: _kIndigo50),
};

// ── Ordre des niveaux scolaires du récapitulatif (ARREARS_LEVEL_ORDER web) ──
const List<({String key, String label, Color color, Color bg, Color border})>
    _kSchoolLevelOrder = <({String key, String label, Color color, Color bg, Color border})>[
  (key: 'MATERNELLE', label: 'Maternelle', color: _kAmber700, bg: _kAmber50, border: _kAmber200),
  (key: 'PRIMAIRE', label: 'Primaire', color: _kBlue800, bg: _kBlue50, border: _kBlue200),
  (key: 'SECONDAIRE', label: 'Secondaire', color: _kPurple700, bg: _kPurple50, border: _kPurple200),
  (key: 'AUTRE', label: 'Non classé', color: _kSlate700, bg: _kSlate100, border: HelmPalette.borderLight),
];

String _normalizeLevelCode(String? raw) {
  final String code = (raw ?? '').toUpperCase().trim();
  if (code.contains('MATERN')) return 'MATERNELLE';
  if (code.contains('PRIMAR') || code.contains('PRIMAIRE')) return 'PRIMAIRE';
  if (code.contains('SECONDAR') || code.contains('SECONDAIRE')) return 'SECONDAIRE';
  return 'AUTRE';
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles (parsing JSON tolérant, null-safe)
// ═══════════════════════════════════════════════════════════════════════════
Map<String, dynamic> _m(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const <dynamic>[];
String _s(dynamic v) => v == null ? '' : v.toString();
double _d(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

class RecoveryYearOpt {
  const RecoveryYearOpt({required this.id, required this.name});

  final String id;
  final String name;

  factory RecoveryYearOpt.fromJson(Map<String, dynamic> json) => RecoveryYearOpt(
        id: _s(json['id']),
        name: _s(json['name'] ?? json['label']),
      );
}

class RecoveryLevel {
  const RecoveryLevel({
    required this.id,
    required this.label,
    required this.code,
    required this.schoolLevelId,
  });

  final String id;
  final String label;
  final String code;
  final String schoolLevelId;

  factory RecoveryLevel.fromJson(Map<String, dynamic> json) => RecoveryLevel(
        id: _s(json['id']),
        label: _s(json['label'] ?? json['code'] ?? json['name']),
        code: _s(json['code']),
        schoolLevelId: _s(json['schoolLevelId'] ?? json['id']),
      );
}

class RecoveryClassOpt {
  const RecoveryClassOpt({
    required this.id,
    required this.name,
    required this.schoolLevelId,
    required this.levelCode,
  });

  final String id;
  final String name;
  final String schoolLevelId;
  final String levelCode;

  factory RecoveryClassOpt.fromJson(Map<String, dynamic> json) {
    final dynamic sl = json['schoolLevel'];
    return RecoveryClassOpt(
      id: _s(json['id']),
      name: _s(json['name']),
      schoolLevelId: _s(json['schoolLevelId'] ?? (sl is Map ? sl['id'] : null)),
      levelCode: sl is Map ? _s(sl['code']) : '',
    );
  }
}

/// Arriéré (FeeArrear — GET /finance/collection/arrears).
class RecoveryArrear {
  const RecoveryArrear({
    required this.id,
    required this.studentId,
    required this.studentAccountId,
    required this.studentName,
    required this.className,
    required this.classId,
    required this.feeLabel,
    required this.notes,
    required this.totalDue,
    required this.totalPaid,
    required this.balanceDue,
    required this.arrearsLevel,
    required this.status,
    required this.lastPaymentDate,
    required this.academicYearId,
    required this.levelCode,
  });

  final String id;
  final String studentId;
  final String studentAccountId;
  final String studentName;
  final String className;
  final String classId;
  final String feeLabel; // studentFee.feeDefinition.label
  final String notes;
  final double totalDue;
  final double totalPaid;
  final double balanceDue;
  final String arrearsLevel; // LOW | MEDIUM | HIGH | CRITICAL
  final String status;
  final String lastPaymentDate;
  final String academicYearId;
  final String levelCode;

  factory RecoveryArrear.fromJson(Map<String, dynamic> json) {
    final dynamic st = json['student'];
    final String studentId = st is Map ? _s(st['id']) : _s(json['studentId']);
    String className = '';
    String classId = '';
    if (st is Map && st['studentEnrollments'] is List) {
      final List<dynamic> en = st['studentEnrollments'] as List<dynamic>;
      if (en.isNotEmpty && en.first is Map) {
        final dynamic e = en.first;
        if (e['class'] is Map) {
          final dynamic cl = e['class'];
          className = _s(cl['name']);
          classId = _s(cl['id'] ?? e['classId']);
        }
        classId = classId.isEmpty ? _s(e['classId']) : classId;
      }
    }
    String feeLabel = '';
    final dynamic sf = json['studentFee'];
    if (sf is Map && sf['feeDefinition'] is Map) {
      feeLabel = _s((sf['feeDefinition'] as Map)['label']);
    }
    String levelCode = '';
    if (st is Map && st['schoolLevel'] is Map) {
      levelCode = _s((st['schoolLevel'] as Map)['code']);
    }
    return RecoveryArrear(
      id: _s(json['id']),
      studentId: studentId,
      studentAccountId: _s(json['studentAccountId']),
      studentName: st is Map
          ? '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim()
          : '',
      className: className,
      classId: classId,
      feeLabel: feeLabel,
      notes: _s(json['notes']),
      totalDue: _d(json['totalDue']),
      totalPaid: _d(json['totalPaid']),
      balanceDue: _d(json['balanceDue']),
      arrearsLevel: _s(json['arrearsLevel'] ?? 'LOW'),
      status: _s(json['status'] ?? 'OPEN'),
      lastPaymentDate: _s(json['lastPaymentDate']),
      academicYearId: _s(json['academicYearId']),
      levelCode: levelCode,
    );
  }
}

/// Statistiques de collection (getCollectionStatistics — { totals: {...} }).
class RecoveryStats {
  const RecoveryStats({required this.paid, required this.balanceDue, required this.collectionRate});

  final double paid;
  final double balanceDue;
  final double collectionRate;

  factory RecoveryStats.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> totals = _m(json['totals']);
    return RecoveryStats(
      paid: _d(totals['paid']),
      balanceDue: _d(totals['balanceDue']),
      collectionRate: _d(totals['collectionRate']),
    );
  }
}

/// Relance (historique — GET /finance/collection/reminders).
class RecoveryReminder {
  const RecoveryReminder({
    required this.id,
    required this.studentAccountId,
    required this.studentName,
    required this.amountDue,
    required this.reminderLevel,
    required this.sentVia,
    required this.sentAt,
    required this.createdBySystem,
  });

  final String id;
  final String studentAccountId;
  final String studentName;
  final double amountDue;
  final String reminderLevel;
  final String sentVia;
  final String sentAt;
  final bool createdBySystem;

  factory RecoveryReminder.fromJson(Map<String, dynamic> json) {
    final dynamic sa = json['studentAccount'];
    final dynamic st = sa is Map ? sa['student'] : null;
    return RecoveryReminder(
      id: _s(json['id']),
      studentAccountId: _s(json['studentAccountId']),
      studentName: st is Map
          ? '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim()
          : _s(json['studentAccountId']),
      amountDue: _d(json['amountDue']),
      reminderLevel: _s(json['reminderLevel']),
      sentVia: _s(json['sentVia']),
      sentAt: _s(json['sentAt']),
      createdBySystem: json['createdBySystem'] == true,
    );
  }
}

/// Compte élève (sélecteurs relance manuelle / saisie arriérée).
class RecoveryAccount {
  const RecoveryAccount({
    required this.accountId,
    required this.studentId,
    required this.name,
    required this.matricule,
    required this.classId,
    required this.className,
    required this.balance,
  });

  final String accountId;
  final String studentId;
  final String name;
  final String matricule;
  final String classId;
  final String className;
  final double balance;

  factory RecoveryAccount.fromJson(Map<String, dynamic> json) {
    final dynamic st = json['student'];
    String classId = '', className = '';
    if (st is Map && st['studentEnrollments'] is List) {
      final List<dynamic> en = st['studentEnrollments'] as List<dynamic>;
      if (en.isNotEmpty && en.first is Map) {
        final dynamic e = en.first;
        if (e['class'] is Map) {
          final dynamic cl = e['class'];
          className = _s(cl['name']);
          classId = _s(cl['id']);
        }
      }
    }
    return RecoveryAccount(
      accountId: _s(json['id']),
      studentId: st is Map ? _s(st['id']) : _s(json['studentId']),
      name: st is Map ? '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim() : '',
      matricule: st is Map ? _s(st['matricule'] ?? st['studentCode']) : '',
      classId: classId,
      className: className,
      balance: _d(json['balance']),
    );
  }
}

class RecoveryClass {
  const RecoveryClass({required this.id, required this.name});

  final String id;
  final String name;
}

/// Paramétrage de la relance automatique (GET/PATCH /finance/settings).
class RecoverySettings {
  const RecoverySettings({
    required this.autoRecoveryEnabled,
    required this.email,
    required this.helmConnect,
    required this.frequency,
    required this.time,
    required this.maxLevel,
    required this.warningDays,
    required this.urgentDays,
    required this.finalDays,
  });

  final bool autoRecoveryEnabled;
  final bool email;
  final bool helmConnect;
  final String frequency;
  final String time;
  final String maxLevel;
  final int warningDays;
  final int urgentDays;
  final int finalDays;
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository public (utilisé aussi par les modals de finance_recovery_sheets)
// ═══════════════════════════════════════════════════════════════════════════
class RecoveryRepo {
  RecoveryRepo(this._dio);

  final Dio _dio;

  Map<String, dynamic> _clean(Map<String, dynamic> q) {
    final Map<String, dynamic> out = <String, dynamic>{};
    q.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _mutate(String path, String method,
      {Map<String, dynamic>? body}) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        options: Options(method: method),
      );
      return res.data;
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      String msg = e.message ?? 'Erreur réseau';
      if (d is Map) msg = '${d['message'] ?? d['error'] ?? msg}';
      throw ApiException(message: msg);
    }
  }

  Future<Map<String, dynamic>> mutateMap(String path, String method,
          {Map<String, dynamic>? body}) async =>
      _m(await _mutate(path, method, body: body));

  // ── Lectures ──
  Future<List<RecoveryArrear>> arrears() async {
    final dynamic data = await _getRaw('/finance/collection/arrears');
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(RecoveryArrear.fromJson)
        .toList();
  }

  Future<RecoveryStats?> statistics(String yearId) async {
    final dynamic data = await _getRaw('/finance/collection/statistics',
        query: <String, dynamic>{'academicYearId': yearId});
    if (data is! Map) return null;
    return RecoveryStats.fromJson(_m(data));
  }

  Future<List<RecoveryReminder>> reminders(String yearId) async {
    final dynamic data = await _getRaw('/finance/collection/reminders',
        query: <String, dynamic>{'academicYearId': yearId});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(RecoveryReminder.fromJson)
        .toList();
  }

  Future<List<RecoveryYearOpt>> years() async {
    final dynamic data = await _getRaw('/academic-years');
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(RecoveryYearOpt.fromJson)
        .where((RecoveryYearOpt y) => y.id.isNotEmpty)
        .toList();
  }

  Future<List<RecoveryLevel>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(RecoveryLevel.fromJson)
        .where((RecoveryLevel l) => l.id.isNotEmpty && l.id != 'ALL')
        .toList();
  }

  Future<List<RecoveryClassOpt>> classes(String yearId) async {
    final dynamic data = await _getRaw('/classes',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(RecoveryClassOpt.fromJson)
        .toList();
  }

  Future<List<RecoveryAccount>> studentAccounts(String yearId) async {
    final dynamic data = await _getRaw('/finance/accounts',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(RecoveryAccount.fromJson)
        .toList();
  }

  Future<RecoverySettings?> settings() async {
    final dynamic data = await _getRaw('/finance/settings');
    if (data is! Map) return null;
    final Map<String, dynamic> node = _m(data);
    Map<String, dynamic> channels = <String, dynamic>{};
    final dynamic ch = node['autoRecoveryChannels'];
    if (ch is String && ch.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(ch);
        if (parsed is Map) {
          parsed.forEach((dynamic k, dynamic v) => channels['$k'] = v == true);
        }
      } catch (_) {
        channels = <String, dynamic>{};
      }
    } else if (ch is Map) {
      ch.forEach((dynamic k, dynamic v) => channels['$k'] = v == true);
    }
    final String frequency = '${node['autoRecoveryFrequency'] ?? ''}';
    return RecoverySettings(
      autoRecoveryEnabled: node['autoRecoveryEnabled'] == true,
      email: channels['email'] != false,
      helmConnect: channels['helm_connect'] != false,
      frequency: frequency.isEmpty ? 'DAILY' : frequency,
      time: '${node['autoRecoveryTime'] ?? '08:00'}',
      maxLevel: '${node['autoRecoveryMaxLevel'] ?? 'MISE_EN_DEMEURE'}',
      warningDays: _d(node['reminderWarningDays'] ?? 3).toInt(),
      urgentDays: _d(node['reminderUrgentDays'] ?? 7).toInt(),
      finalDays: _d(node['reminderFinalDays'] ?? 15).toInt(),
    );
  }

  // ── Écritures ──
  Future<List<RecoveryArrear>> detectArrears(String yearId) async {
    final dynamic data = await _mutate('/finance/collection/detect-arrears',
        'POST', body: <String, dynamic>{'academicYearId': yearId});
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(RecoveryArrear.fromJson)
        .toList();
  }

  Future<void> runEscalation(String yearId) => _mutate(
      '/finance/collection/run-escalation', 'POST',
      body: <String, dynamic>{'academicYearId': yearId});

  Future<void> recordPayment(String arrearId, Map<String, dynamic> body) =>
      _mutate('/finance/collection/arrears/$arrearId/payment', 'POST', body: body);

  Future<void> updateArrear(String arrearId, Map<String, dynamic> body) =>
      _mutate('/finance/collection/arrears/$arrearId', 'PATCH', body: body);

  Future<void> writeOff(String arrearId, String reason) => _mutate(
      '/finance/collection/arrears/$arrearId/write-off', 'POST',
      body: <String, dynamic>{'reason': reason});

  Future<void> deleteArrear(String arrearId) =>
      _mutate('/finance/collection/arrears/$arrearId', 'DELETE');

  Future<void> bulkDeleteArrears(List<String> ids) => _mutate(
      '/finance/collection/arrears/bulk-delete', 'POST',
      body: <String, dynamic>{'ids': ids});

  Future<Map<String, dynamic>> notify(String arrearId, List<String> channels,
          String level) async =>
      _m(await _mutate(
          '/finance/recovery-reminders/$arrearId/notify', 'POST',
          body: <String, dynamic>{'channels': channels, 'level': level}));

  /// Relance manuelle : retrouve l'arriéré de l'élève sélectionné et envoie
  /// en multi-canal (email + Helm Connect) ; fallback ancien système.
  Future<String> sendManualReminder({
    required String accountId,
    required String level,
    required List<RecoveryArrear> arrears,
  }) async {
    // 1. Récupérer le studentId depuis le StudentAccount sélectionné.
    final dynamic acc = await _getRaw('/finance/accounts/$accountId');
    final String studentId = _s(_m(acc)['studentId']);
    if (studentId.isEmpty) {
      throw ApiException(
          message:
              "Impossible de récupérer les informations de l'élève.");
    }
    // 2. Arriéré correspondant au studentId.
    RecoveryArrear? matching;
    for (final RecoveryArrear a in arrears) {
      if (a.studentId == studentId) {
        matching = a;
        break;
      }
    }
    if (matching == null) {
      // Fallback : ancien système (relance basique SMS).
      await _mutate('/finance/recovery-reminders/manual', 'POST',
          body: <String, dynamic>{
            'studentAccountId': accountId,
            'level': 'WARNING',
            'channel': 'SMS',
          });
      return '⚠️ Relance envoyée (ancien système) — aucun arriéré FeeArrear '
          "trouvé pour cet élève. Relance basique envoyée par SMS.";
    }
    final Map<String, dynamic> result = await notify(
        matching.id, <String>['email', 'helm_connect'], level);
    final Map<String, dynamic> channels = _m(result['channels']);
    final List<String> sent = <String>[];
    final List<String> failed = <String>[];
    final List<String> skipped = <String>[];
    channels.forEach((String k, dynamic v) {
      final Map<String, dynamic> node = _m(v);
      final String status = '${node['status'] ?? ''}';
      if (status == 'sent') {
        sent.add(k);
      } else if (status == 'failed') {
        failed.add(k);
      } else if (status == 'skipped') {
        skipped.add(k);
      }
    });
    final List<String> parts = <String>[];
    if (sent.isNotEmpty) parts.add('✅ Envoyé: ${sent.join(', ')}');
    if (skipped.isNotEmpty) {
      parts.add('Ignoré: ${skipped.join(', ')} (contact manquant)');
    }
    if (failed.isNotEmpty) parts.add('❌ Échec: ${failed.join(', ')}');
    if (sent.isEmpty) {
      return skipped.isNotEmpty
          ? '⚠️ Contact manquant — ${skipped.join(', ')}'
          : "❌ Échec d'envoi";
    }
    return '✅ Relance envoyée — ${parts.join(' · ')}';
  }

  Future<String> createManualArrear({
    required String studentId,
    required double amount,
    required String yearName,
    String? reason,
  }) async {
    final Map<String, dynamic> result = await mutateMap(
        '/finance/collection/arrears/manual', 'POST',
        body: <String, dynamic>{
          'studentId': studentId,
          if (yearName.isNotEmpty) 'academicYearName': yearName,
          'amount': amount,
          if (reason != null && reason.isNotEmpty) 'reason': reason,
        });
    final String createdYear = '${result['academicYearName'] ?? yearName}';
    final bool yearCreated = result['yearCreated'] == true;
    return '✅ Arriéré enregistré — ${_money(amount)} ajouté pour l\u2019année '
        '$createdYear${yearCreated ? ' (année scolaire créée automatiquement)' : ''}.';
  }

  Future<void> deleteReminder(String reminderId) =>
      _mutate('/finance/recovery-reminders/$reminderId', 'DELETE');

  Future<RecoverySettings?> saveSettings(Map<String, dynamic> body) async {
    await _mutate('/finance/settings', 'PATCH', body: body);
    return settings();
  }

  /// POST /finance/settings/run-auto-recovery → { sent, skipped, failed }.
  Future<String> runAutoRecovery() async {
    final Map<String, dynamic> data =
        await mutateMap('/finance/settings/run-auto-recovery', 'POST');
    final int sent = _d(data['sent']).toInt();
    final int skipped = _d(data['skipped']).toInt();
    final int failed = _d(data['failed']).toInt();
    return '✅ Relance exécutée — $sent relance(s) envoyée(s), '
        '$skipped ignorée(s), $failed échec(s).';
  }

  // ── Import arriérés (binaire + preview/run JSON) ──
  Future<Uint8List?> downloadArrearsTemplate(String yearId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/finance/arrears-import/template',
        queryParameters: <String, dynamic>{'academicYearId': yearId},
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 120),
        ),
      );
      final dynamic d = res.data;
      if (d is Uint8List) return d;
      if (d is List<int>) return Uint8List.fromList(d);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> importArrearsPreview(String fileDataUrl) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/arrears-import/preview',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': await _currentYearId(),
        },
        options: Options(
          sendTimeout: const Duration(seconds: 90),
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return _m(res.data);
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      throw ApiException(message: d is Map
          ? '${d['error'] ?? d['message'] ?? e.message}'
          : (e.message ?? 'Erreur réseau'));
    }
  }

  Future<Map<String, dynamic>> importArrearsRun(String fileDataUrl) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/arrears-import/run',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': await _currentYearId(),
        },
        options: Options(
          sendTimeout: const Duration(seconds: 120),
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      return _m(res.data);
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      throw ApiException(message: d is Map
          ? '${d['error'] ?? d['message'] ?? e.message}'
          : (e.message ?? 'Erreur réseau'));
    }
  }

  Future<String> _currentYearId() async {
    final dynamic cur = await _getRaw('/academic-years/current');
    final Map<String, dynamic> node =
        _m(cur is Map ? _m(cur)['year'] ?? cur : cur);
    return _s(node['id']);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Shims (types d'encapsulation pour éviter des imports redondants)
// ═══════════════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceRecoveryTab extends ConsumerStatefulWidget {
  const FinanceRecoveryTab({super.key});

  @override
  ConsumerState<FinanceRecoveryTab> createState() => _FinanceRecoveryTabState();
}

class _FinanceRecoveryTabState extends ConsumerState<FinanceRecoveryTab> {
  static const int _kPageSize = 50; // ARREARS_PAGE_SIZE du web

  late final RecoveryRepo _repo = RecoveryRepo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;
  String _yearName = '';

  // Sous-onglet actif
  String _subTab = 'dashboard';

  // Données
  List<RecoveryArrear> _arrears = const <RecoveryArrear>[];
  RecoveryStats? _stats;
  List<RecoveryReminder> _reminders = const <RecoveryReminder>[];
  List<RecoveryYearOpt> _years = const <RecoveryYearOpt>[];
  List<RecoveryLevel> _levels = const <RecoveryLevel>[];
  List<RecoveryClassOpt> _classes = const <RecoveryClassOpt>[];

  // Actions globales (busy)
  bool _detecting = false;
  bool _escalating = false;

  // Filtres arriérés
  String _yearFilterId = 'ALL';
  String _schoolLevelId = 'ALL';
  String _classId = 'ALL';
  String _levelFilter = 'ALL';
  String _search = '';

  // Vue arriérés : list | recap ; pagination
  String _arrearsView = 'list';
  int _arrearsPage = 1;
  final Set<String> _selectedIds = <String>{};
  bool _bulkDeleting = false;
  final Set<String> _expandedLevels = <String>{};
  String? _expandedArrearId;

  // Paramétrage
  RecoverySettings? _settings;
  bool _settingsSaving = false;
  bool _settingsRunning = false;

  @override
  void initState() {
    super.initState();
    _loadStatic();
  }

  Future<void> _loadStatic() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    String? yearName =
        ref.read(authControllerProvider).tenant?.academicYearName;
    if (yearId == null || yearId.isEmpty) {
      final dynamic cur = await _repo._getRaw('/academic-years/current');
      final Map<String, dynamic> node =
          _m(cur is Map ? _m(cur)['year'] ?? cur : cur);
      yearId = _s(node['id']);
      yearName = _s(node['name'] ?? node['label']);
    }
    // ⭐ 2026-12-12 — années + niveaux en PARALLÈLE (Future.wait) : avant,
    //    deux GETs séquentiels allongeaient le shimmer à chaque ouverture.
    final (List<RecoveryYearOpt> years, List<RecoveryLevel> levels) =
        await (_repo.years(), _repo.schoolLevels()).wait;
    if (!mounted) return;
    setState(() {
      _yearId = (yearId != null && yearId.isNotEmpty) ? yearId : null;
      _yearName = yearName ?? '';
      _years = years;
      _levels = levels;
      // FIX « bascule d'année globale » (web) : le filtre année suit l'année
      // du contexte au premier chargement.
      _yearFilterId = _yearId ?? 'ALL';
    });
    // Les classes et la charge principale partent immédiatement, en
    // parallèle (le tableau ne dépend pas des listes de classes).
    final Future<void> clsF = _yearId != null
        ? _repo
            .classes(_yearId!)
            .then((List<RecoveryClassOpt>? cls) {
            if (mounted) setState(() => _classes = cls ?? const <RecoveryClassOpt>[]);
          })
        : Future<void>.value();
    _load();
    await clsF;
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = false; });
    // ⭐ 2026-12-12 — les 4 requêtes indépendantes en PARALLÈLE (avant :
    //    4 awaits séquentiels = le tableau s'affichait au ralenti à chaque
    //    pull-to-refresh et après chaque mutation).
    final List<RecoveryArrear> arrears = await _repo.arrears();
    RecoveryStats? stats;
    List<RecoveryReminder> reminders = const <RecoveryReminder>[];
    RecoverySettings? settings;
    if (_yearId != null) {
      final (RecoveryStats? st, List<RecoveryReminder> rem) =
          await (_repo.statistics(_yearId!), _repo.reminders(_yearId!)).wait;
      stats = st;
      reminders = rem;
      settings = await _repo.settings();
    } else {
      settings = await _repo.settings();
    }
    if (!mounted) return;
    setState(() {
      _arrears = arrears;
      _stats = stats;
      _reminders = reminders;
      if (_settings == null && settings != null) _settings = settings;
      _loading = false;
      // Élaguer la sélection aux arriérés toujours présents (web).
      _selectedIds.removeWhere(
          (String id) => !arrears.any((RecoveryArrear a) => a.id == id));
    });
    _syncSettingsControllers();
  }

  // Contrôleurs du formulaire « Paramétrage » — synchronisés avec les
  // valeurs chargées du serveur (initialement et à chaque rechargement si
  // l'utilisateur n'a pas de saisie en cours).
  void _syncSettingsControllers() {
    final RecoverySettings? s = _settings;
    if (s == null) return;
    if (!_timeCtrl.text.isEmpty && _timeDirty) return;
    _timeCtrl.text = s.time;
    _warnCtrl.text = '${s.warningDays}';
    _urgentCtrl.text = '${s.urgentDays}';
    _finalCtrl.text = '${s.finalDays}';
    _timeDirty = false;
  }

  bool _timeDirty = false;

  // ── Filtres (logique identique au web) ──
  List<RecoveryArrear> get _filteredArrears {
    List<RecoveryArrear> result = _arrears;
    if (_yearFilterId != 'ALL') {
      result = result
          .where((RecoveryArrear a) => a.academicYearId == _yearFilterId)
          .toList();
    }
    if (_levelFilter != 'ALL') {
      result = result
          .where((RecoveryArrear a) => a.arrearsLevel == _levelFilter)
          .toList();
    }
    if (_schoolLevelId != 'ALL') {
      final RecoveryLevel sel = _levels.firstWhere(
          (RecoveryLevel l) => l.id == _schoolLevelId,
          orElse: () => _levels.first);
      result = result.where((RecoveryArrear a) {
        if (sel.code.isNotEmpty && a.levelCode == sel.code) return true;
        if (sel.schoolLevelId.isNotEmpty) {
          for (final RecoveryClassOpt c in _classes) {
            if (c.id == a.classId &&
                (c.schoolLevelId == sel.schoolLevelId ||
                    c.levelCode == sel.code)) {
              return true;
            }
          }
        }
        return a.classId.isNotEmpty &&
            _classes.any((RecoveryClassOpt c) =>
                c.id == a.classId && c.schoolLevelId == sel.schoolLevelId);
      }).toList();
    }
    if (_classId != 'ALL') {
      result = result
          .where((RecoveryArrear a) => a.classId == _classId)
          .toList();
    }
    final String q = _search.trim().toLowerCase();
    if (q.isNotEmpty) {
      result = result
          .where((RecoveryArrear a) => a.studentName.toLowerCase().contains(q))
          .toList();
    }
    return result;
  }

  // KPIs (recalculés comme le web).
  ({double totalArrears, int critical, int high, int medium, int low, int students})
      get _kpis {
    final double totalArrears = _arrears.fold<double>(
        0, (double s, RecoveryArrear a) => s + a.balanceDue);
    final int critical =
        _arrears.where((RecoveryArrear a) => a.arrearsLevel == 'CRITICAL').length;
    final int high =
        _arrears.where((RecoveryArrear a) => a.arrearsLevel == 'HIGH').length;
    final int medium =
        _arrears.where((RecoveryArrear a) => a.arrearsLevel == 'MEDIUM').length;
    final int low =
        _arrears.where((RecoveryArrear a) => a.arrearsLevel == 'LOW').length;
    final Set<String> students =
        _arrears.map((RecoveryArrear a) => a.studentId).toSet();
    return (
      totalArrears: totalArrears,
      critical: critical,
      high: high,
      medium: medium,
      low: low,
      students: students.length,
    );
  }

  List<RecoveryClassOpt> get _filterClasses {
    if (_schoolLevelId == 'ALL') return _classes;
    final RecoveryLevel sel = _levels.firstWhere(
        (RecoveryLevel l) => l.id == _schoolLevelId,
        orElse: () => _levels.first);
    return _classes
        .where((RecoveryClassOpt c) =>
            c.schoolLevelId == sel.schoolLevelId || c.levelCode == sel.code)
        .toList();
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? const Color(0xFFDC2626) : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  // ── Actions globales ──
  Future<void> _detectArrears() async {
    if (_yearId == null || _detecting) return;
    setState(() => _detecting = true);
    try {
      final List<RecoveryArrear> result = await _repo.detectArrears(_yearId!);
      if (!mounted) return;
      _toast('✅ Détection terminée — ${result.length} arriéré(s) '
          'détecté(s) ou mis à jour.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } catch (e) {
      if (mounted) _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Future<void> _runEscalation() async {
    if (_yearId == null || _escalating) return;
    setState(() => _escalating = true);
    try {
      await _repo.runEscalation(_yearId!);
      if (!mounted) return;
      _toast('✅ Escalade automatique exécutée.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } catch (e) {
      if (mounted) _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _escalating = false);
    }
  }

  Future<void> _reloadAfterMutation() async {
    await _load();
  }

  // ── Actions sur un arriéré ──
  Future<void> _sendChannel(RecoveryArrear a, String channel) async {
    try {
      final Map<String, dynamic> result =
          await _repo.notify(a.id, <String>[channel], 'PREMIERE_RELANCE');
      final Map<String, dynamic> channels = _m(result['channels']);
      final Map<String, dynamic> node = _m(channels[channel]);
      final String status = '${node['status'] ?? ''}';
      if (!mounted) return;
      if (result['error'] != null) {
        _toast('${result['error']}', error: true);
      } else if (status == 'skipped') {
        _toast('⚠️ Contact manquant — ${node['error'] ?? 'aucun contact parent '
            'pour $channel'}', error: true);
      } else if (status == 'failed') {
        _toast('❌ Échec d\u2019envoi — ${node['error'] ?? channel}', error: true);
      } else if (status == 'sent') {
        final String to = '${node['to'] ?? ''}';
        _toast('✅ Relance envoyée${to.isNotEmpty ? ' à $to' : ''} '
            '(${_channelLabel(channel)})');
      } else {
        _toast('Statut inattendu : $status', error: true);
      }
      await _reloadAfterMutation();
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } catch (e) {
      if (mounted) _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    }
  }

  String _channelLabel(String channel) {
    switch (channel) {
      case 'email':
        return 'email';
      case 'helm_connect':
        return 'Helm Connect';
      case 'sms':
        return 'SMS';
      case 'whatsapp':
        return 'WhatsApp';
      default:
        return channel;
    }
  }

  Future<void> _confirmDelete(RecoveryArrear a) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer cet arriéré ?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          '${a.studentName} · ${_money(a.balanceDue)}'
          '${a.className.isNotEmpty ? ' (${a.className})' : ''} sera supprimé.',
          style: const TextStyle(fontSize: 13, color: _kSlate600, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer',
                style: TextStyle(color: _kRed600, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteArrear(a.id);
      if (mounted) {
        _toast('✅ Arriéré supprimé — ${_money(a.balanceDue)} retiré pour '
            '${a.studentName}.');
        _selectedIds.remove(a.id);
        await _load();
      }
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    }
  }

  Future<void> _confirmBulkDelete() async {
    if (_selectedIds.isEmpty) return;
    final List<RecoveryArrear> selected = _arrears
        .where((RecoveryArrear a) => _selectedIds.contains(a.id))
        .toList();
    final double total = selected.fold<double>(
        0, (double s, RecoveryArrear a) => s + a.balanceDue);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Supprimer ${selected.length} arriéré(s) ?',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          '${_money(total)} d\u2019arriérés seront supprimés en une seule '
          'opération transactionnelle (tout ou rien).',
          style: const TextStyle(fontSize: 13, color: _kSlate600, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer la sélection',
                style: TextStyle(color: _kRed600, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _bulkDeleting = true);
    try {
      await _repo.bulkDeleteArrears(_selectedIds.toList());
      if (mounted) {
        _toast('✅ ${selected.length} arriéré(s) supprimé(s).');
        _selectedIds.clear();
        await _load();
      }
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _bulkDeleting = false);
    }
  }

  // ── Modals ──
  Future<void> _openPaymentSheet(RecoveryArrear a) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ArrearPaymentSheet(
        arrear: a,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.recordPayment(a.id, payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('✅ Encaissement enregistré — le compte élève a été '
                  'recalculé automatiquement.');
              await _reloadAfterMutation();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _openEditSheet(RecoveryArrear a) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => EditArrearSheet(
        arrear: a,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.updateArrear(a.id, payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast("✅ Arriéré modifié — compte élève resynchronisé.");
              await _reloadAfterMutation();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _openWriteOffSheet(RecoveryArrear a) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => WriteOffSheet(
        arrear: a,
        onSubmit: (String reason) async {
          try {
            await _repo.writeOff(a.id, reason);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('✅ Créance abandonnée (write-off).');
              await _reloadAfterMutation();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _openManualReminderSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ManualReminderSheet(
        repo: _repo,
        yearId: _yearId!,
        arrears: _arrears,
        onDone: () => _reloadAfterMutation(),
      ),
    );
  }

  Future<void> _openManualArrearSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ManualArrearSheet(
        repo: _repo,
        yearId: _yearId!,
        yearName: _yearName,
        onDone: () => _reloadAfterMutation(),
      ),
    );
  }

  Future<void> _openImportSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => ImportArrearsSheet(
        repo: _repo,
        yearId: _yearId!,
        onDone: () => _reloadAfterMutation(),
      ),
    );
  }

  // ── Exports Excel + PDF des arriérés filtrés (miroir web :
  //    exportArrearsToExcel + exportArrearsToPdf — RecoveryContent.tsx
  //    L1437-1453). Remplace l'ancien CSV mobile pour la parité 100 %. ──
  List<({String student, String classe, String annee, num due, num paid,
      num balance, String level, String status})> _arrearsRows() {
    return _filteredArrears
        .map((RecoveryArrear a) => (
              student: a.studentName,
              classe: a.className,
              annee: a.academicYearId.isEmpty
                  ? '—'
                  : _yearNameFor(a.academicYearId),
              due: a.totalDue,
              paid: a.totalPaid,
              balance: a.balanceDue,
              level: a.arrearsLevel,
              status: a.status,
            ))
        .toList();
  }

  // ⭐ FIX : renommé `_yearName` → `_yearNameFor` — un champ d'état
  // `String _yearName` existe déjà dans cette classe (conflit de déclaration).
  String _yearNameFor(String id) {
    for (final RecoveryYearOpt y in _years) {
      if (y.id == id) return y.name;
    }
    return id;
  }

  Future<void> _exportExcel() async {
    if (_filteredArrears.isEmpty) {
      _toast('Aucun arriéré à exporter.', error: true);
      return;
    }
    final bool ok = await FinanceExcelExports.arrears(rows: _arrearsRows());
    if (!ok) _toast('Export Excel impossible.', error: true);
  }

  Future<void> _exportPdf() async {
    if (_filteredArrears.isEmpty) {
      _toast('Aucun arriéré à exporter.', error: true);
      return;
    }
    final bool ok = await FinancePdfExports.arrears(rows: _arrearsRows());
    if (!ok) _toast('Export PDF impossible.', error: true);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Build
  // ═════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(),
            const SizedBox(height: 12),
            _buildSubTabs(),
            const SizedBox(height: 14),
            if (_loading)
              ...List<Widget>.generate(5, (int i) => const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: ShimmerBox(width: double.infinity, height: 96, radius: 14),
                  ))
            else if (_error)
              ErrorPanel(
                  message: 'Impossible de charger le recouvrement.',
                  onRetry: _load)
            else ...<Widget>[
              if (_subTab == 'dashboard') _buildDashboard(),
              if (_subTab == 'arrears') _buildArrears(),
              if (_subTab == 'reminders') _buildReminders(),
              if (_subTab == 'settings') _buildSettings(),
            ],
          ],
        ),
      ),
    );
  }

  // ── En-tête + actions globales ──
  Widget _buildHeader() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Recouvrement & Arriérés',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                color: _kSlate900),
          ),
          const SizedBox(height: 3),
          Text(
            "Pilotez le recouvrement des impayés et suivez les arriérés de "
            "l'année ${_yearName.isEmpty ? '—' : _yearName}.",
            style: const TextStyle(fontSize: 11, color: _kSlate500),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              PillButton(
                label: 'Saisir un arriéré',
                icon: Icons.add,
                onPressed: _openManualArrearSheet,
                color: _kAmber700,
                bg: Colors.white,
                border: _kAmber200,
              ),
              PillButton(
                label: 'Importer arriérés',
                icon: Icons.upload_outlined,
                onPressed: _openImportSheet,
                color: _kPurple700,
                bg: Colors.white,
                border: _kPurple200,
              ),
              PillButton(
                label: 'Relance manuelle',
                icon: Icons.send_outlined,
                onPressed: _openManualReminderSheet,
                color: _kSlate700,
                bg: Colors.white,
                border: HelmPalette.borderInput,
              ),
              PillButton(
                label: _detecting ? 'Détection...' : 'Détecter arriérés',
                icon: Icons.refresh,
                onPressed: _detecting ? null : _detectArrears,
                color: _kSlate700,
                bg: Colors.white,
                border: HelmPalette.borderInput,
              ),
              SolidButton(
                label: _escalating ? 'Escalade...' : 'Lancer escalade auto',
                icon: Icons.bolt,
                height: 40,
                onPressed: _escalating ? null : _runEscalation,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 4 sous-onglets ──
  Widget _buildSubTabs() {
    const List<({String id, String label})> tabs = <({String id, String label})>[
      (id: 'dashboard', label: 'Tableau de bord'),
      (id: 'arrears', label: 'Arriérés'),
      (id: 'reminders', label: 'Relances'),
      (id: 'settings', label: 'Paramétrage'),
    ];
    // ⭐ 2026-12-12 — Wrap à largeur naturelle au lieu de 4 Expanded
    //    égaux : plus de libellés tronqués (« Tableau de b… ») sur
    //    téléphone — miroir des chips scrollables du web.
    return HelmCard(
      padding: const EdgeInsets.all(6),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: <Widget>[
          for (int i = 0; i < tabs.length; i++)
            GestureDetector(
              onTap: () => setState(() => _subTab = tabs[i].id),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: _subTab == tabs[i].id
                      ? HelmPalette.navySite
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  tabs[i].label,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: _subTab == tabs[i].id
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: _subTab == tabs[i].id
                          ? Colors.white
                          : _kSlate600),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 1. Tableau de bord
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildDashboard() {
    final ({double totalArrears, int critical, int high, int medium, int low, int students})
        kpis = _kpis;
    final double totalCollected = _stats?.paid ?? 0;
    final double totalDue = _stats?.balanceDue ?? kpis.totalArrears;
    final double recoveryRate = _stats?.collectionRate ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // KPIs principaux (4 cartes web)
        LayoutBuilder(
          builder: (BuildContext ctx, BoxConstraints c) {
            final int cols = c.maxWidth >= 900 ? 4 : 2;
            final List<_DashKpi> kpiCards = <_DashKpi>[
              _DashKpi(
                icon: Icons.account_balance_wallet_outlined,
                iconBg: _kRose100,
                iconColor: _kRose600,
                label: 'Total arriérés',
                value: _money(kpis.totalArrears),
                sub: '${kpis.students} élève(s) concerné(s)',
              ),
              _DashKpi(
                icon: Icons.trending_down,
                iconBg: _kEmerald100,
                iconColor: _kEmerald600,
                label: 'Taux de recouvrement',
                value: '${recoveryRate.toStringAsFixed(1)}%',
                sub: _money(totalCollected),
              ),
              _DashKpi(
                icon: Icons.warning_amber_outlined,
                iconBg: _kOrange100,
                iconColor: _kOrange600,
                label: 'Arriérés critiques',
                value: '${kpis.critical}',
                sub: 'Nécessitent une action immédiate',
              ),
              _DashKpi(
                icon: Icons.people_outline,
                iconBg: _kBlue100,
                iconColor: _kBlue600,
                label: 'Élèves avec arriérés',
                value: '${kpis.students}',
                sub: 'Dont ${kpis.high} élevés + ${kpis.critical} critiques',
              ),
            ];
            return Column(
              children: <Widget>[
                for (int i = 0; i < kpiCards.length; i += cols)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: <Widget>[
                        for (int j = i;
                            j < kpiCards.length && j < i + cols;
                            j++)
                          Expanded(
                            child: Padding(
                              // ⭐ 2026-12-12 — 8 → 12 : cartes collées.
                              padding: EdgeInsets.only(left: j == i ? 0 : 12),
                              child: _dashKpiCard(kpiCards[j]),
                            ),
                          ),
                        for (int j = kpiCards.length; j < i + cols; j++)
                          const Expanded(child: SizedBox.shrink()),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        // Répartition par niveau de gravité
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Répartition des arriérés par niveau de gravité',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                    color: _kSlate900),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final int cols = c.maxWidth >= 900 ? 4 : 2;
                  return Column(
                    children: <Widget>[
                      for (int i = 0; i < _kLevelOrder.length; i += cols)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: <Widget>[
                              for (int j = i;
                                  j < _kLevelOrder.length && j < i + cols;
                                  j++)
                                Expanded(
                                  child: Padding(
                                    padding:
                                        // ⭐ 2026-12-12 — 8 → 12 : aération.
                                        EdgeInsets.only(left: j == i ? 0 : 12),
                                    child: _severityCard(_kLevelOrder[j], kpis),
                                  ),
                                ),
                              for (int j = _kLevelOrder.length; j < i + cols; j++)
                                const Expanded(child: SizedBox.shrink()),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Top 10 des arriérés les plus élevés
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.error_outline, size: 15, color: _kRose600),
                  const SizedBox(width: 7),
                  const Expanded(
                    child: Text(
                      'Top 10 des arriérés les plus élevés',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                          color: _kSlate900),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_arrears.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Aucun arriéré détecté. Lancez la détection pour identifier '
                    'les impayés.',
                    style: TextStyle(fontSize: 12, color: _kSlate500,
                        fontStyle: FontStyle.italic),
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ..._top10(),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _top10() {
    final List<RecoveryArrear> top = List<RecoveryArrear>.from(_arrears)
      ..sort((RecoveryArrear a, RecoveryArrear b) =>
          b.balanceDue.compareTo(a.balanceDue));
    final List<RecoveryArrear> sliced = top.take(10).toList();
    return <Widget>[
      for (int i = 0; i < sliced.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _topRow(sliced[i], i + 1),
        ),
    ];
  }

  Widget _topRow(RecoveryArrear a, int rank) {
    final ({String label, Color color, Color bg, Color border}) cfg =
        _kLevelConfig[a.arrearsLevel] ?? _kLevelConfig['LOW']!;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cfg.bg,
        border: Border.all(color: cfg.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(
              '$rank',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                  color: _kSlate700),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.studentName.isEmpty ? '—' : a.studentName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w800, color: _kSlate900),
                ),
                const SizedBox(height: 2),
                Text(
                  '${a.feeLabel.isEmpty ? (a.notes.isEmpty ? 'Frais' : a.notes) : a.feeLabel}'
                  ' · Dernier paiement : '
                  '${a.lastPaymentDate.isEmpty ? '—' : _fmtDate(a.lastPaymentDate)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: _kSlate500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                _money(a.balanceDue),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900,
                    color: cfg.color),
              ),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: cfg.border),
                ),
                child: Text(
                  cfg.label,
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                      color: cfg.color),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dashKpiCard(_DashKpi k) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: k.iconBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(k.icon, size: 16, color: k.iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  k.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                      color: _kSlate500, letterSpacing: 0.5),
                ),
                const SizedBox(height: 4),
                Text(
                  k.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                      color: k.iconColor),
                ),
                const SizedBox(height: 3),
                Text(
                  k.sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 9.5, color: _kSlate400),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _severityCard(String level, ({double totalArrears, int critical, int high, int medium, int low, int students}) kpis) {
    final ({String label, Color color, Color bg, Color border}) cfg =
        _kLevelConfig[level]!;
    final int count = level == 'LOW'
        ? kpis.low
        : level == 'MEDIUM'
            ? kpis.medium
            : level == 'HIGH'
                ? kpis.high
                : kpis.critical;
    final double totalLevel = _arrears
        .where((RecoveryArrear a) => a.arrearsLevel == level)
        .fold<double>(0, (double s, RecoveryArrear a) => s + a.balanceDue);
    final double pct =
        _arrears.isNotEmpty ? (count / _arrears.length) * 100 : 0;
    final Color barColor = level == 'LOW'
        ? _kBlue600
        : level == 'MEDIUM'
            ? _kAmber500
            : level == 'HIGH'
                ? _kOrange600
                : _kRose600;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cfg.bg,
        border: Border.all(color: cfg.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                cfg.label.toUpperCase(),
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                    color: cfg.color, letterSpacing: 0.5),
              ),
              Text(
                '$count',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                    color: cfg.color),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _money(totalLevel),
            style: const TextStyle(fontSize: 10.5, color: _kSlate600),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: SizedBox(
              height: 6,
              child: Stack(
                children: <Widget>[
                  Container(color: Colors.white),
                  FractionallySizedBox(
                    widthFactor: (pct / 100).clamp(0.0, 1.0),
                    child: Container(color: barColor),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${pct.toStringAsFixed(0)}% des cas',
            style: const TextStyle(fontSize: 9, color: _kSlate500),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. Arriérés
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildArrears() {
    final List<RecoveryArrear> filtered = _filteredArrears;
    final int totalPages = filtered.isEmpty
        ? 1
        : ((filtered.length / _kPageSize).ceil() < 1
            ? 1
            : (filtered.length / _kPageSize).ceil());
    final int page = _arrearsPage > totalPages ? totalPages : _arrearsPage;
    final int start = (page - 1) * _kPageSize;
    final int end = (start + _kPageSize) > filtered.length
        ? filtered.length
        : (start + _kPageSize);
    final List<RecoveryArrear> paged =
        filtered.isEmpty ? const <RecoveryArrear>[] : filtered.sublist(start, end);
    // Totaux de la liste filtrée COMPLETE (A + B = C).
    final double totalDue =
        filtered.fold<double>(0, (double s, RecoveryArrear a) => s + a.totalDue);
    final double totalPaid =
        filtered.fold<double>(0, (double s, RecoveryArrear a) => s + a.totalPaid);
    final double balanceDue =
        filtered.fold<double>(0, (double s, RecoveryArrear a) => s + a.balanceDue);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildArrearFilters(),
        const SizedBox(height: 12),
        // Sous-vue Liste | Récapitulatif
        _buildArrearViewTabs(),
        const SizedBox(height: 12),
        if (_arrearsView == 'recap') ...<Widget>[
          _buildArrearsRecap(filtered),
        ] else ...<Widget>[
          // Exports Excel + PDF (miroir des exports web RecoveryContent)
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${filtered.length} affiché(s) sur ${_arrears.length} total',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                ),
              ),
              PillButton(
                label: 'Excel',
                icon: Icons.grid_on_outlined,
                onPressed: _exportExcel,
                color: _kEmerald700,
                bg: Colors.white,
                border: _kEmerald200,
                compact: true,
              ),
              const SizedBox(width: 6),
              PillButton(
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                onPressed: _exportPdf,
                color: _kEmerald700,
                bg: Colors.white,
                border: _kEmerald200,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Barre de suppression multiple
          if (_selectedIds.isNotEmpty) ...<Widget>[
            _buildBulkBar(selectedCount: _selectedIds.length),
            const SizedBox(height: 10),
          ],
          if (paged.isEmpty)
            HelmCard(
              padding:
                  const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Column(
                children: const <Widget>[
                  Icon(Icons.inbox_outlined, size: 40, color: _kSlate400),
                  SizedBox(height: 8),
                  Text(
                    'Aucun arriéré trouvé. Lancez la détection pour identifier '
                    'les impayés.',
                    style: TextStyle(fontSize: 12, color: _kSlate500),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else ...<Widget>[
            // ⭐ 2026-12-14 — 10 px entre cartes : les fiches d'arriérés
            //    étaient collées (HelmCard sans marge).
            for (int i = 0; i < paged.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 10),
              _arrearCard(paged[i]),
            ],
            // Pied de tableau — totaux A + B = C
            const SizedBox(height: 10),
            _arrearTotals(totalDue: totalDue, totalPaid: totalPaid, balanceDue: balanceDue),
            if (totalPages > 1) ...<Widget>[
              const SizedBox(height: 10),
              _buildPager(page: page, totalPages: totalPages),
            ],
          ],
        ],
      ],
    );
  }

  // ── Filtres arriérés ──
  Widget _buildArrearFilters() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints c) {
              final bool wide = c.maxWidth >= 680;
              Widget yearField() => _dropField(
                    label: 'Année scolaire',
                    value: _yearFilterId,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Toutes les années', 'ALL'),
                      for (final RecoveryYearOpt y in _years)
                        MapEntry<String, String>(y.name, y.id),
                    ],
                    onChanged: (String v) {
                      setState(() => _yearFilterId = v);
                      setState(() => _arrearsPage = 1);
                    },
                  );
              Widget levelField() => _dropField(
                    label: 'Niveau scolaire',
                    value: _schoolLevelId,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Tous les niveaux', 'ALL'),
                      for (final RecoveryLevel l in _levels)
                        MapEntry<String, String>(l.label, l.id),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _schoolLevelId = v;
                        _classId = 'ALL';
                        _arrearsPage = 1;
                      });
                    },
                  );
              Widget classField() => _dropField(
                    label: 'Classe',
                    value: _classId,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Toutes les classes', 'ALL'),
                      for (final RecoveryClassOpt cl in _filterClasses)
                        MapEntry<String, String>(cl.name, cl.id),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _classId = v;
                        _arrearsPage = 1;
                      });
                    },
                  );
              Widget gravityField() => _dropField(
                    label: 'Niveau de gravité',
                    value: _levelFilter,
                    items: const <MapEntry<String, String>>[
                      MapEntry<String, String>('Tous', 'ALL'),
                      MapEntry<String, String>('Faible', 'LOW'),
                      MapEntry<String, String>('Moyen', 'MEDIUM'),
                      MapEntry<String, String>('Élevé', 'HIGH'),
                      MapEntry<String, String>('Critique', 'CRITICAL'),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _levelFilter = v;
                        _arrearsPage = 1;
                      });
                    },
                  );
              if (!wide) {
                return Column(
                  children: <Widget>[
                    yearField(),
                    const SizedBox(height: 8),
                    levelField(),
                    const SizedBox(height: 8),
                    classField(),
                    const SizedBox(height: 8),
                    gravityField(),
                  ],
                );
              }
              return Column(
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(child: yearField()),
                      const SizedBox(width: 8),
                      Expanded(child: levelField()),
                      const SizedBox(width: 8),
                      Expanded(child: classField()),
                    ],
                  ),
                  const SizedBox(height: 8),
                  gravityField(),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          TextField(
            onChanged: (String v) {
              setState(() {
                _search = v;
                _arrearsPage = 1;
              });
            },
            decoration: InputDecoration(
              hintText: 'Nom ou prénom...',
              prefixIcon: const Icon(Icons.search, size: 20, color: _kSlate400),
              filled: true,
              fillColor: HelmPalette.cloud,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: HelmPalette.borderInput),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kBlue600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Sous-vues (Liste | Récapitulatif) ──
  Widget _buildArrearViewTabs() {
    Widget tab(String id, String label) {
      final bool active = _arrearsView == id;
      return GestureDetector(
        onTap: () => setState(() => _arrearsView = id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                  color: active ? _kRose600 : Colors.transparent, width: 2),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? _kRose700 : _kSlate500),
          ),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: Wrap(
        spacing: 10,
        children: <Widget>[
          tab('list', 'Liste des arriérés'),
          tab('recap', 'Récapitulatif des arriérés'),
        ],
      ),
    );
  }

  // ── Barre de suppression multiple ──
  Widget _buildBulkBar({required int selectedCount}) {
    final List<RecoveryArrear> selected = _arrears
        .where((RecoveryArrear a) => _selectedIds.contains(a.id))
        .toList();
    final double total =
        selected.fold<double>(0, (double s, RecoveryArrear a) => s + a.balanceDue);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _kRose50,
        border: Border.all(color: _kRose200),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '$selectedCount arriéré(s) sélectionné(s) · ${_money(total)}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                  color: _kRose700),
            ),
          ),
          TextButton(
            onPressed: _bulkDeleting
                ? null
                : () => setState(_selectedIds.clear),
            child: const Text('Tout désélectionner',
                style: TextStyle(fontSize: 11, color: _kSlate500)),
          ),
          const SizedBox(width: 4),
          Material(
            color: _kRose600,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _bulkDeleting ? null : _confirmBulkDelete,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  _bulkDeleting
                      ? 'Suppression...'
                      : 'Supprimer ($selectedCount)',
                  style: const TextStyle(color: Colors.white, fontSize: 11.5,
                      fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte arriéré (miroir de la ligne du tableau web) ──
  Widget _arrearCard(RecoveryArrear a) {
    final ({String label, Color color, Color bg, Color border}) cfg =
        _kLevelConfig[a.arrearsLevel] ?? _kLevelConfig['LOW']!;
    final ({String label, Color color, Color bg}) status =
        _kStatusConfig[a.status] ?? _kStatusConfig['OPEN']!;
    final bool selected = _selectedIds.contains(a.id);
    final bool expanded = _expandedArrearId == a.id;
    final bool hasActiveArrear = a.balanceDue > 0;

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              GestureDetector(
                onTap: () => setState(() => selected
                    ? _selectedIds.remove(a.id)
                    : _selectedIds.add(a.id)),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: selected ? _kRose600 : Colors.white,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                        color: selected ? _kRose600 : HelmPalette.borderInput,
                        width: 1.6),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 15, color: Colors.white)
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      a.studentName.isEmpty ? (a.studentId.isEmpty ? '—' : a.studentId) : a.studentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w800, color: _kSlate900),
                    ),
                    Text(
                      '${a.className.isEmpty ? '—' : a.className} · '
                      '${a.feeLabel.isEmpty ? (a.notes.isEmpty ? 'Frais' : a.notes) : a.feeLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: _kSlate500),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: cfg.bg,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: cfg.border),
                ),
                child: Text(
                  cfg.label,
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
                      color: cfg.color),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Total dû', _money(a.totalDue),
                    color: _kSlate700),
              ),
              Expanded(
                child: _amountCell('Payé', _money(a.totalPaid),
                    color: _kEmerald700),
              ),
              Expanded(
                child: _amountCell('Solde', _money(a.balanceDue),
                    color: _kRose700, bold: true),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Dernier paiement : '
                  '${a.lastPaymentDate.isEmpty ? 'Jamais' : _fmtDate(a.lastPaymentDate)}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate400),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: status.bg,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  status.label,
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                      color: status.color),
                ),
              ),
            ],
          ),
          // Actions (email / WhatsApp grisé / Helm Connect / modifier /
          // encaisser / write-off / supprimer) — identiques au web.
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _actionChip(
                icon: Icons.mail_outline,
                color: _kBlue600,
                label: 'Email',
                tooltip: 'Envoyer relance par email',
                onTap: hasActiveArrear ? () => _sendChannel(a, 'email') : null,
              ),
              _actionChip(
                icon: Icons.chat_bubble_outline,
                color: _kSlate400,
                label: 'WhatsApp',
                tooltip: 'WhatsApp désactivé — utilisez Helm Connect',
                onTap: null, // désactivé (web : grisé)
              ),
              _actionChip(
                icon: Icons.hub_outlined,
                color: _kBlue700,
                label: 'Helm Connect',
                tooltip: 'Envoyer relance par Helm Connect',
                onTap:
                    hasActiveArrear ? () => _sendChannel(a, 'helm_connect') : null,
              ),
              _actionChip(
                icon: Icons.edit_outlined,
                color: _kIndigo700,
                label: 'Modifier',
                tooltip: "Modifier l'arriéré (correction d'erreur)",
                onTap: () => _openEditSheet(a),
              ),
              _actionChip(
                icon: Icons.payments_outlined,
                color: _kEmerald600,
                label: 'Encaisser',
                tooltip: 'Encaisser / marquer payé',
                onTap: () => _openPaymentSheet(a),
              ),
              _actionChip(
                icon: Icons.block_outlined,
                color: _kSlate500,
                label: 'Abandonner',
                tooltip: 'Abandonner la créance (write-off)',
                onTap: () => _openWriteOffSheet(a),
              ),
              _actionChip(
                icon: Icons.delete_outline,
                color: _kRose600,
                label: 'Supprimer',
                tooltip: "Supprimer l'arriéré",
                onTap: () => _confirmDelete(a),
              ),
            ],
          ),
          if (expanded) const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _actionChip({
    required IconData icon,
    required Color color,
    required String label,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    final bool disabled = onTap == null;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: disabled ? Colors.white : color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
                color: disabled ? HelmPalette.borderLight : color.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13, color: disabled ? _kSlate300 : color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: disabled ? _kSlate300 : color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Pied de tableau (A + B = C) ──
  Widget _arrearTotals({
    required double totalDue,
    required double totalPaid,
    required double balanceDue,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kSlate100,
        border: Border.all(color: HelmPalette.borderLight),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _amountCell('TOTAL DÛ (A)', _money(totalDue),
                color: _kSlate800, bold: true),
          ),
          Expanded(
            child: _amountCell('TOTAL PAYÉ (B)', _money(totalPaid),
                color: _kEmerald700, bold: true),
          ),
          Expanded(
            child: _amountCell('SOLDE (C = A − B)', _money(balanceDue),
                color: _kRose700, bold: true),
          ),
        ],
      ),
    );
  }

  // ── Pager ──
  Widget _buildPager({required int page, required int totalPages}) {
    final List<int> window = <int>[];
    for (int p = 1; p <= totalPages; p++) {
      if (p == 1 || p == totalPages || (p - page).abs() <= 2) {
        window.add(p);
      } else if (window.isNotEmpty && window.last != -1) {
        window.add(-1);
      }
    }
    return HelmCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        children: <Widget>[
          Text(
            'Page $page / $totalPages',
            style: const TextStyle(fontSize: 11, color: _kSlate500),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _pageBtn(
                Icons.chevron_left,
                enabled: page > 1,
                onTap: () => setState(() => _arrearsPage = page - 1),
              ),
              const SizedBox(width: 4),
              for (final int p in window)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: p == -1
                      ? const Text('…', style: TextStyle(color: _kSlate400))
                      : GestureDetector(
                          onTap: p == page
                              ? null
                              : () => setState(() => _arrearsPage = p),
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 30),
                            height: 30,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: p == page ? _kRose600 : _kSlate50,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: HelmPalette.borderLight),
                            ),
                            child: Text(
                              '$p',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: p == page ? Colors.white : _kSlate600),
                            ),
                          ),
                        ),
                ),
              const SizedBox(width: 4),
              _pageBtn(
                Icons.chevron_right,
                enabled: page < totalPages,
                onTap: () => setState(() => _arrearsPage = page + 1),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pageBtn(IconData icon, {required bool enabled, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? _kSlate50 : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Icon(icon, size: 16, color: enabled ? _kSlate600 : _kSlate100),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Récapitulatif des arriérés (niveau → classe dépliable — ArrearsRecapView)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildArrearsRecap(List<RecoveryArrear> arrears) {
    // Regroupement niveau → classe → total (seulement balanceDue > 0).
    final Map<String, Map<String, _RecapEntry>> byLevel =
        <String, Map<String, _RecapEntry>>{};
    final Set<String> allStudents = <String>{};
    double grandTotal = 0;
    for (final RecoveryArrear a in arrears) {
      if (a.balanceDue <= 0) continue;
      grandTotal += a.balanceDue;
      if (a.studentId.isNotEmpty) allStudents.add(a.studentId);
      final String level = _levelOfClass(a);
      final Map<String, _RecapEntry> classes =
          byLevel.putIfAbsent(level, () => <String, _RecapEntry>{});
      final _RecapEntry entry =
          classes.putIfAbsent(a.className.isEmpty ? '—' : a.className,
              () => _RecapEntry());
      entry.total += a.balanceDue;
      if (a.studentId.isNotEmpty) entry.students.add(a.studentId);
    }
    if (grandTotal <= 0 && allStudents.isEmpty && byLevel.isEmpty) {
      return HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(
          children: const <Widget>[
            Icon(Icons.inbox_outlined, size: 40, color: _kSlate400),
            SizedBox(height: 8),
            Text(
              'Aucun arriéré restant — rien à récapituler. Les élèves à jour '
              'ne figurent pas ici.',
              style: TextStyle(fontSize: 12, color: _kSlate500),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    String yearLabel = '';
    if (_yearFilterId != 'ALL') {
      for (final RecoveryYearOpt y in _years) {
        if (y.id == _yearFilterId) {
          yearLabel = y.name;
          break;
        }
      }
    }
    return HelmCard(
      padding: const EdgeInsets.all(0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: <Color>[_kRose600Grad, _kRed700]),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.error_outline, size: 18, color: Colors.white),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Récapitulatif des arriérés par niveau scolaire',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800,
                        color: Colors.white),
                  ),
                ),
                Text(
                  '${yearLabel.isEmpty ? 'Toutes années' : 'Année $yearLabel'} · '
                  '${allStudents.length} élève(s)',
                  style: const TextStyle(fontSize: 10.5, color: Colors.white),
                ),
              ],
            ),
          ),
          for (final ({String key, String label, Color color, Color bg, Color border}) levelDef
              in _kSchoolLevelOrder)
            if (byLevel.containsKey(levelDef.key) &&
                (byLevel[levelDef.key] ?? <String, _RecapEntry>{}).isNotEmpty)
              _recapLevel(levelDef, byLevel[levelDef.key]!),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'TOTAL GÉNÉRAL',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                        color: _kSlate800),
                  ),
                ),
                Text(
                  '${_money(grandTotal)} · ${allStudents.length} élève(s)',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                      color: _kRose700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _levelOfClass(RecoveryArrear a) {
    // Niveau résolu depuis la classe (relation classe → niveau), repli sur
    // le niveau de l'élève — comme le web (classLevelByClassId).
    for (final RecoveryClassOpt c in _classes) {
      if (c.id == a.classId) {
        final String code = _normalizeLevelCode(c.levelCode);
        if (code != 'AUTRE') return code;
      }
    }
    return _normalizeLevelCode(a.levelCode);
  }

  Widget _recapLevel(
      ({String key, String label, Color color, Color bg, Color border}) levelDef,
      Map<String, _RecapEntry> classes) {
    final double levelTotal =
        classes.values.fold<double>(0, (double s, _RecapEntry e) => s + e.total);
    final int levelStudents = classes.values
        .fold<int>(0, (int s, _RecapEntry e) => s + e.students.length);
    final bool expanded = _expandedLevels.contains(levelDef.key);
    final List<MapEntry<String, _RecapEntry>> sorted =
        classes.entries.toList()
          ..sort((MapEntry<String, _RecapEntry> x, MapEntry<String, _RecapEntry> y) {
            final int byTotal = y.value.total.compareTo(x.value.total);
            if (byTotal != 0) return byTotal;
            return x.key.compareTo(y.key);
          });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        GestureDetector(
          onTap: () => setState(() => expanded
              ? _expandedLevels.remove(levelDef.key)
              : _expandedLevels.add(levelDef.key)),
          child: Container(
            color: levelDef.bg,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: <Widget>[
                Icon(
                  expanded ? Icons.expand_more : Icons.chevron_right,
                  size: 16,
                  color: levelDef.color,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    levelDef.label,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900,
                        color: levelDef.color),
                  ),
                ),
                Text(
                  '$levelStudents élève(s) · ${_money(levelTotal)}',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800,
                      color: levelDef.color),
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          for (final MapEntry<String, _RecapEntry> e in sorted)
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: Color(0xFFF1F5F9))),
              ),
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 22),
                  Expanded(
                    child: Text(
                      e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w700, color: _kSlate700),
                    ),
                  ),
                  Text(
                    '${e.value.students.length} élève(s) · ${_money(e.value.total)}',
                    style: const TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w700, color: _kSlate600),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 3. Relances
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildReminders() {
    if (_reminders.isEmpty) {
      return HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(
          children: const <Widget>[
            Icon(Icons.send_outlined, size: 40, color: _kSlate400),
            SizedBox(height: 8),
            Text(
              'Aucune relance envoyée pour cette année.',
              style: TextStyle(fontSize: 12, color: _kSlate500),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final RecoveryReminder r in _reminders) _reminderCard(r),
      ],
    );
  }

  Widget _reminderCard(RecoveryReminder r) {
    final String levelLabel =
        _kReminderLevelLabels[r.reminderLevel] ?? r.reminderLevel;
    // Arriéré correspondant (studentAccountId) pour les boutons de renvoi.
    RecoveryArrear? matching;
    for (final RecoveryArrear a in _arrears) {
      if (a.studentId != '' && _reminderMatchesArrear(r, a)) {
        matching = a;
        break;
      }
    }
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  r.studentName.isEmpty ? '—' : r.studentName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13,
                      fontWeight: FontWeight.w800, color: _kSlate900),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _kSlate100,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  levelLabel,
                  style: const TextStyle(fontSize: 9,
                      fontWeight: FontWeight.w800, color: _kSlate600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Solde dû', _money(r.amountDue),
                    color: _kSlate800, bold: true),
              ),
              Expanded(
                child: _amountCell('Canal', r.sentVia.isEmpty ? '—' : r.sentVia,
                    color: _kSlate600),
              ),
              Expanded(
                child: _amountCell('Origine',
                    r.createdBySystem ? 'Auto' : 'Manuel',
                    color: r.createdBySystem ? _kSlate500 : _kBlue600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Date : ${r.sentAt.isEmpty ? '—' : _fmtDate(r.sentAt)}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                ),
              ),
              if (matching != null) ...<Widget>[
                _actionChip(
                  icon: Icons.mail_outline,
                  color: _kBlue600,
                  label: 'Email',
                  tooltip: 'Renvoyer par email',
                  onTap: () => _sendChannel(matching!, 'email'),
                ),
                const SizedBox(width: 8),
                _actionChip(
                  icon: Icons.hub_outlined,
                  color: _kBlue700,
                  label: 'Helm Connect',
                  tooltip: 'Renvoyer par Helm Connect',
                  onTap: () => _sendChannel(matching!, 'helm_connect'),
                ),
              ] else
                const Text(
                  'Aucun arriéré actif',
                  style: TextStyle(fontSize: 10.5, color: _kSlate400,
                      fontStyle: FontStyle.italic),
                ),
              const SizedBox(width: 8),
              _actionChip(
                icon: Icons.delete_outline,
                color: _kRose600,
                label: 'Supprimer',
                tooltip: 'Supprimer la relance',
                onTap: () => _confirmDeleteReminder(r),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _reminderMatchesArrear(RecoveryReminder r, RecoveryArrear a) {
    // La relance porte studentAccountId ; l'arriéré aussi (FeeArrear).
    return r.studentAccountId.isNotEmpty &&
        a.studentAccountId.isNotEmpty &&
        r.studentAccountId == a.studentAccountId;
  }

  Future<void> _confirmDeleteReminder(RecoveryReminder r) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer cette relance ?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'La relance de ${r.studentName} (${_money(r.amountDue)}, '
          '${_kReminderLevelLabels[r.reminderLevel] ?? r.reminderLevel}) sera '
          'retirée de l\u2019historique.',
          style: const TextStyle(fontSize: 13, color: _kSlate600, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer',
                style: TextStyle(color: _kRed600, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteReminder(r.id);
      if (mounted) {
        _toast('✅ Relance supprimée.');
        await _load();
      }
    } on ApiException catch (e) {
      if (mounted) _toast(e.message, error: true);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 4. Paramétrage (relance automatique)
  // ═══════════════════════════════════════════════════════════════════════════
  Widget _buildSettings() {
    final RecoverySettings? s = _settings;
    if (s == null) {
      return HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(
          children: <Widget>[
            const Icon(Icons.settings_outlined, size: 40, color: _kSlate400),
            const SizedBox(height: 8),
            const Text(
              'Paramètres de relance indisponibles.',
              style: TextStyle(fontSize: 12, color: _kSlate500),
            ),
            const SizedBox(height: 10),
            PillButton(
              label: 'Recharger',
              icon: Icons.refresh,
              onPressed: () async {
                final RecoverySettings? loaded = await _repo.settings();
                if (mounted) setState(() => _settings = loaded);
              },
              color: _kSlate700,
              bg: Colors.white,
              border: HelmPalette.borderInput,
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _kAmber100,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.bolt,
                        size: 16, color: _kAmber600),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Relance automatique',
                          style: TextStyle(fontSize: 13.5,
                              fontWeight: FontWeight.w800, color: _kSlate900),
                        ),
                        Text(
                          'Configurez la relance automatique multi-canal '
                          '(email + Helm Connect) pour tous les élèves ayant '
                          'des arriérés.',
                          style: TextStyle(fontSize: 10.5, color: _kSlate500,
                              height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  // Switch Activée/Désactivée
                  Column(
                    children: <Widget>[
                      Text(
                        s.autoRecoveryEnabled ? 'Activée' : 'Désactivée',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: s.autoRecoveryEnabled
                                ? _kEmerald600
                                : _kSlate500),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _settings = RecoverySettings(
                              autoRecoveryEnabled: !s.autoRecoveryEnabled,
                              email: s.email,
                              helmConnect: s.helmConnect,
                              frequency: s.frequency,
                              time: s.time,
                              maxLevel: s.maxLevel,
                              warningDays: s.warningDays,
                              urgentDays: s.urgentDays,
                              finalDays: s.finalDays,
                            );
                          });
                        },
                        child: Container(
                          width: 44,
                          height: 24,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: s.autoRecoveryEnabled
                                ? _kEmerald600
                                : _kSlate300,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Align(
                            alignment: s.autoRecoveryEnabled
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Canaux
              Text(
                'CANAUX DE RELANCE'.toUpperCase(),
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
                    color: _kSlate600, letterSpacing: 0.5),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  _settingsCheckbox('Email', s.email, (bool v) {
                    setState(() => _settings = _copy(s, email: v));
                  }),
                  const SizedBox(width: 16),
                  _settingsCheckbox('Helm Connect', s.helmConnect, (bool v) {
                    setState(() => _settings = _copy(s, helmConnect: v));
                  }),
                ],
              ),
              const SizedBox(height: 12),
              // Fréquence + Heure
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final bool wide = c.maxWidth >= 680;
                  Widget freqField() => _dropField(
                        label: 'Fréquence',
                        value: s.frequency,
                        items: const <MapEntry<String, String>>[
                          MapEntry<String, String>('Quotidienne', 'DAILY'),
                          MapEntry<String, String>(
                              'Hebdomadaire (lundi)', 'WEEKLY'),
                          MapEntry<String, String>(
                              'Mensuelle (1er du mois)', 'MONTHLY'),
                        ],
                        onChanged: (String v) =>
                            setState(() => _settings = _copy(s, frequency: v)),
                      );
                  Widget timeField() => _Field(
                        label: 'Heure d\u2019exécution',
                        controller: _timeCtrl,
                        hint: '08:00',
                        onChanged: (_) {
                          _timeDirty = true;
                          setState(() {});
                        },
                      );
                  if (!wide) {
                    return Column(
                      children: <Widget>[
                        freqField(),
                        const SizedBox(height: 8),
                        timeField(),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(child: freqField()),
                      const SizedBox(width: 8),
                      Expanded(child: timeField()),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              _dropField(
                label: 'Niveau de relance maximal',
                value: s.maxLevel,
                items: const <MapEntry<String, String>>[
                  MapEntry<String, String>('Première relance', 'PREMIERE_RELANCE'),
                  MapEntry<String, String>('Deuxième relance', 'DEUXIEME_RELANCE'),
                  MapEntry<String, String>('Mise en demeure', 'MISE_EN_DEMEURE'),
                ],
                onChanged: (String v) =>
                    setState(() => _settings = _copy(s, maxLevel: v)),
              ),
              const SizedBox(height: 12),
              // Jours de déclenchement
              Text(
                'JOURS DE DÉCLENCHEMENT'.toUpperCase(),
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
                    color: _kSlate600, letterSpacing: 0.5),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _Field(
                        label: 'Avertissement (J+)',
                        controller: _warnCtrl,
                        hint: '3',
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {})),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Field(
                        label: 'Urgent (J+)',
                        controller: _urgentCtrl,
                        hint: '7',
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {})),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Field(
                        label: 'Mise en demeure (J+)',
                        controller: _finalCtrl,
                        hint: '15',
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {})),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Material(
                      color: _settingsSaving ? _kSlate400 : HelmPalette.navySite,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _settingsSaving ? null : _saveSettings,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Center(
                            child: Text(
                              _settingsSaving
                                  ? 'Enregistrement...'
                                  : 'Enregistrer les paramètres',
                              style: const TextStyle(color: Colors.white,
                                  fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Material(
                      color: _settingsRunning ? _kSlate400 : _kOrange600,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _settingsRunning ? null : _runNow,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Center(
                            child: Text(
                              _settingsRunning
                                  ? 'Exécution...'
                                  : 'Exécuter maintenant',
                              style: const TextStyle(color: Colors.white,
                                  fontWeight: FontWeight.w800, fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  late final TextEditingController _timeCtrl =
      TextEditingController(text: _settings?.time ?? '08:00');
  late final TextEditingController _warnCtrl = TextEditingController(
      text: _settings == null ? '3' : '${_settings!.warningDays}');
  late final TextEditingController _urgentCtrl = TextEditingController(
      text: _settings == null ? '7' : '${_settings!.urgentDays}');
  late final TextEditingController _finalCtrl = TextEditingController(
      text: _settings == null ? '15' : '${_settings!.finalDays}');

  RecoverySettings _copy(RecoverySettings s,
      {bool? autoRecoveryEnabled, bool? email, bool? helmConnect,
      String? frequency, String? time, String? maxLevel,
      int? warningDays, int? urgentDays, int? finalDays}) {
    return RecoverySettings(
      autoRecoveryEnabled: autoRecoveryEnabled ?? s.autoRecoveryEnabled,
      email: email ?? s.email,
      helmConnect: helmConnect ?? s.helmConnect,
      frequency: frequency ?? s.frequency,
      time: time ?? s.time,
      maxLevel: maxLevel ?? s.maxLevel,
      warningDays: warningDays ?? s.warningDays,
      urgentDays: urgentDays ?? s.urgentDays,
      finalDays: finalDays ?? s.finalDays,
    );
  }

  Widget _settingsCheckbox(String label, bool value, ValueChanged<bool> onChange) {
    return GestureDetector(
      onTap: () => onChange(!value),
      child: Row(
        children: <Widget>[
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: value ? _kBlue600 : Colors.white,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                  color: value ? _kBlue600 : HelmPalette.borderInput, width: 1.5),
            ),
            child: value
                ? const Icon(Icons.check, size: 12, color: Colors.white)
                : null,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: _kSlate700),
          ),
        ],
      ),
    );
  }

  Future<void> _saveSettings() async {
    final RecoverySettings? s = _settings;
    if (s == null || _settingsSaving) return;
    setState(() => _settingsSaving = true);
    try {
      final int warn =
          int.tryParse(_warnCtrl.text) ?? s.warningDays;
      final int urgent =
          int.tryParse(_urgentCtrl.text) ?? s.urgentDays;
      final int fin =
          int.tryParse(_finalCtrl.text) ?? s.finalDays;
      final RecoverySettings? saved = await _repo.saveSettings(<String, dynamic>{
        'autoRecoveryEnabled': s.autoRecoveryEnabled,
        'autoRecoveryChannels': <String, dynamic>{
          'email': s.email,
          'helm_connect': s.helmConnect,
        },
        'autoRecoveryFrequency': s.frequency,
        'autoRecoveryTime': _timeCtrl.text.trim(),
        'autoRecoveryMaxLevel': s.maxLevel,
        'reminderWarningDays': warn,
        'reminderUrgentDays': urgent,
        'reminderFinalDays': fin,
      });
      if (mounted) {
        setState(() {
          if (saved != null) _settings = saved;
          _settingsSaving = false;
        });
        _toast('✅ Paramètres enregistrés — la relance automatique a été '
            'configurée.');
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _settingsSaving = false);
        _toast(e.message, error: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _settingsSaving = false);
        _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
      }
    }
  }

  Future<void> _runNow() async {
    if (_settingsRunning) return;
    setState(() => _settingsRunning = true);
    try {
      final String msg = await _repo.runAutoRecovery();
      if (mounted) {
        setState(() => _settingsRunning = false);
        _toast(msg);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _settingsRunning = false);
        _toast(e.message, error: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _settingsRunning = false);
        _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
      }
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Helpers UI
  // ═════════════════════════════════════════════════════════════════════════
  Widget _dropField({
    required String label,
    required String value,
    required List<MapEntry<String, String>> items,
    required ValueChanged<String> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
              color: _kSlate600, letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.keyboard_arrow_down,
                  size: 18, color: _kSlate500),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              style: const TextStyle(fontSize: 12.5, color: _kSlate900),
              items: items
                  .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.key,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged: (String? v) => onChanged(v ?? ''),
            ),
          ),
        ),
      ],
    );
  }

  Widget _amountCell(String label, String value,
      {required Color color, bool bold = false}) {
    // ⭐ 2026-12-12 — padding horizontal interne : cellules côte à côte
    //    collées (0 px) → aération sur tous les sous-onglets.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800,
                color: _kSlate400, letterSpacing: 0.5),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: bold ? FontWeight.w900 : FontWeight.w800,
                color: color),
          ),
        ],
      ),
    );
  }
}

class _DashKpi {
  const _DashKpi({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.sub,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String label;
  final String value;
  final String sub;
}

class _RecapEntry {
  final Set<String> students = <String>{};
  double total = 0;
}

String _fmtDate(String iso) {
  if (iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return '';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _todayStamp() {
  final DateTime now = DateTime.now();
  return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
}

// ── Champ de formulaire réutilisable (rappels automatiques) ────────────────

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label,
            style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700)),
        const SizedBox(height: 5),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            filled: true,
            fillColor: HelmPalette.cloud,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.borderInput),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.navy700),
            ),
          ),
        ),
      ],
    );
  }
}

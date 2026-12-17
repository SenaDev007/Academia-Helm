// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Rapports financiers » — module Finances & Économat (mobile natif).
// Réplique de `FinanceReportsContent.tsx` (web, 1 264 lignes), 4 sous-onglets :
//   • Bilan périodique    → GET /finance/reports/bilan-periodique
//                           GET /finance/reports/monthly-encaissements
//   • État des arriérés   → GET /finance/collection/arrears
//   • Journal de caisse   → GET /finance/reports/journal-caisse
//   • Comparatif & proj.  → GET /finance/reports/comparative-year
//                           GET /finance/reports/projection-tresorerie
//                           GET /finance/reports/cash-register-comparative
// Listes des filtres    → GET /finance/cash-registers?isActive=true
//                         GET /finance/accounts (classes via enrollments)
// Export comptable      → GET /finance/exports/compta/{fec|ohada|csv}
// Les routes BFF web `/api/finance/*` sont des proxy purs vers NestJS : le
// mobile appelle le NestJS direct (préfixe `/api` déjà porté par la base Dio).
// Exports : l'export comptable (FEC/OHADA/CSV) et les exports Excel/PDF côté
// client du web (Bilan périodique, Journal de caisse, État des arriérés) sont
// répliqués en natif et ENREGISTRÉS dans Téléchargements (saveToDownloads,
// ⭐ 2026-12-14 : plus de feuille de partage pour les générations) via
// finance_excel_exports.dart / finance_pdf_exports.dart.
// La courbe et le camembert recharts sont remplacés par des barres/jauges
// Containers animés (sans package), les tableaux larges par cartes empilées.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ── Formatage monétaire (identique au web : formatCurrency + « F CFA ») ────
final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

/// Compact pour l'axe des montants (web : tickFormatter 1,2M / 250k).
String _compact(num v) => v >= 1000000
    ? '${(v / 1000000).toStringAsFixed(1)}M'
    : (v >= 1000 ? '${(v / 1000).round()}k' : '${v.round()}');

/// Pourcentage court (taux de recouvrement, répartition).
String _pct(num v) {
  final double d = v.toDouble();
  return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(1);
}

// ── Couleurs Tailwind du web, recopiées à l'identique ──────────────────────
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kBlue100 = Color(0xFFDBEAFE);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue300 = Color(0xFF93C5FD);
const Color _kBlue500 = Color(0xFF3B82F6);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue700 = HelmPalette.navy700;
const Color _kBlue800 = HelmPalette.navy800;
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald200 = Color(0xFFA7F3D0);
const Color _kEmerald500 = Color(0xFF10B981);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose200 = Color(0xFFFECDD3);
const Color _kRose500 = Color(0xFFF43F5E);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose900 = Color(0xFF881337);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber500 = Color(0xFFF59E0B);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kRed600 = Color(0xFFDC2626);
const Color _kViolet50 = Color(0xFFF5F3FF);
const Color _kViolet100 = Color(0xFFEDE9FE);
const Color _kViolet200 = Color(0xFFDDD6FE);
const Color _kViolet600 = Color(0xFF7C3AED);
const Color _kViolet700 = Color(0xFF6D28D9);
const Color _kNavyLegacy = Color(0xFF0D1F6E);
const Color _kCyan500 = Color(0xFF06B6D4);
const Color _kLime500 = Color(0xFF84CC16);
const Color _kYellow500 = Color(0xFFEAB308);
const Color _kOrange500 = Color(0xFFF97316);
const Color _kRed500 = Color(0xFFEF4444);
const Color _kPink500 = Color(0xFFEC4899);
const Color _kPurple500 = Color(0xFF8B5CF6);
const Color _kGray500 = Color(0xFF6B7280);

/// Palette du camembert web (PIE_COLORS) — réutilisée pour les jauges.
const List<Color> _kPieColors = <Color>[
  _kNavyLegacy,
  _kBlue800,
  _kBlue500,
  _kCyan500,
  _kEmerald500,
  _kLime500,
  _kYellow500,
  _kOrange500,
  _kRed500,
  _kPink500,
  _kPurple500,
  _kGray500,
];

// Libellés FR (mêmes maps que le web).
const Map<String, String> _kMethodLabels = <String, String>{
  'CASH': 'Espèces',
  'MOBILE_MONEY': 'Mobile Money',
  'WIRE': 'Virement',
  'FEDAPAY': 'FedaPay',
  'BANK': 'Banque',
  'CHECK': 'Chèque',
};

const Map<String, String> _kLevelLabels = <String, String>{
  'LOW': 'Faible',
  'MEDIUM': 'Moyen',
  'HIGH': 'Élevé',
  'CRITICAL': 'Critique',
};

const Map<String, String> _kArrearStatusLabels = <String, String>{
  'OPEN': 'Ouvert',
  'PARTIALLY_PAID': 'Partiellement payé',
  'PAID': 'Soldé',
  'WRITTEN_OFF': 'Abandonné',
  'TRANSFERRED': 'Transféré',
};

const List<String> _kMonthLabels = <String>[
  'Jan', 'Fév', 'Mar', 'Avr', 'Mai', 'Jun',
  'Juil', 'Aoû', 'Sep', 'Oct', 'Nov', 'Déc',
];

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés — parse JSON tolérant (null-safe, num.tryParse)
// ═══════════════════════════════════════════════════════════════════════════

double _d(dynamic v) =>
    v is num ? v.toDouble() : (double.tryParse('${v ?? ''}') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? 0);
String _s(dynamic v, [String fb = '']) =>
    (v == null || '$v' == 'null') ? fb : '$v';
bool _b(dynamic v) => v == true;
List<dynamic> _list(dynamic v) => v is List ? v : const <dynamic>[];
Map<String, dynamic> _map(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};

/// KPI du bilan périodique (web : bilan.kpi).
class FinanceReportsKpi {
  const FinanceReportsKpi({
    required this.totalEncaissement,
    required this.totalDepenses,
    required this.soldeNet,
  });

  final double totalEncaissement;
  final double totalDepenses;
  final double soldeNet;

  factory FinanceReportsKpi.fromJson(Map<String, dynamic> json) {
    return FinanceReportsKpi(
      totalEncaissement: _d(json['totalEncaissement']),
      totalDepenses: _d(json['totalDepenses']),
      soldeNet: _d(json['soldeNet']),
    );
  }
}

/// Ligne « par classe » ou « par catégorie » du bilan.
class FinanceReportsBilanRow {
  const FinanceReportsBilanRow({
    required this.label,
    required this.total,
    required this.count,
  });

  final String label;
  final double total;
  final int count;

  factory FinanceReportsBilanRow.fromJson(Map<String, dynamic> json) {
    return FinanceReportsBilanRow(
      label: _s(json['className'] ?? json['category'], '—'),
      total: _d(json['total']),
      count: _i(json['count']),
    );
  }
}

/// Bilan périodique complet.
class FinanceReportsBilan {
  const FinanceReportsBilan({
    required this.kpi,
    required this.parClasse,
    required this.parCategorie,
  });

  final FinanceReportsKpi kpi;
  final List<FinanceReportsBilanRow> parClasse;
  final List<FinanceReportsBilanRow> parCategorie;

  factory FinanceReportsBilan.fromJson(Map<String, dynamic> json) {
    return FinanceReportsBilan(
      kpi: FinanceReportsKpi.fromJson(_map(json['kpi'])),
      parClasse: _list(json['parClasse'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceReportsBilanRow.fromJson)
          .toList(),
      parCategorie: _list(json['parCategorie'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceReportsBilanRow.fromJson)
          .toList(),
    );
  }
}

/// Point mensuel d'encaissements (web : [{month: '2025-01', total}]).
class FinanceReportsMonthlyPoint {
  const FinanceReportsMonthlyPoint({required this.month, required this.total});

  final String month;
  final double total;

  String get label {
    final List<String> parts = month.split('-');
    if (parts.length < 2) return month.isEmpty ? '—' : month;
    final int? idx = int.tryParse(parts[1]);
    if (idx == null || idx < 1 || idx > 12) return month;
    return _kMonthLabels[idx - 1];
  }

  factory FinanceReportsMonthlyPoint.fromJson(Map<String, dynamic> json) {
    return FinanceReportsMonthlyPoint(
      month: _s(json['month']),
      total: _d(json['total']),
    );
  }
}

/// Totaux du journal de caisse.
class FinanceReportsJournalTotals {
  const FinanceReportsJournalTotals({
    required this.totalIn,
    required this.totalOut,
    required this.netBalance,
    required this.count,
  });

  final double totalIn;
  final double totalOut;
  final double netBalance;
  final int count;

  factory FinanceReportsJournalTotals.fromJson(Map<String, dynamic> json) {
    return FinanceReportsJournalTotals(
      totalIn: _d(json['totalIn']),
      totalOut: _d(json['totalOut']),
      netBalance: _d(json['netBalance']),
      count: _i(json['count']),
    );
  }
}

/// Ligne du journal de caisse.
class FinanceReportsJournalRow {
  const FinanceReportsJournalRow({
    required this.id,
    required this.createdAt,
    required this.receiptNumber,
    required this.studentName,
    required this.className,
    required this.cashRegister,
    required this.amount,
    required this.type,
    required this.paymentMethod,
    required this.cashierName,
  });

  final String id;
  final String createdAt;
  final String receiptNumber;
  final String studentName;
  final String className;
  final String cashRegister;
  final double amount;
  final String type;
  final String paymentMethod;
  final String cashierName;

  bool get isReversal => type == 'REVERSAL';

  factory FinanceReportsJournalRow.fromJson(Map<String, dynamic> json) {
    final String student =
        '${_s(json['studentLastName'])} ${_s(json['studentFirstName'])}'.trim();
    final String cashier =
        '${_s(json['cashierLastName'])} ${_s(json['cashierFirstName'])}'.trim();
    return FinanceReportsJournalRow(
      id: _s(json['id']),
      createdAt: _s(json['createdAt']),
      receiptNumber: _s(json['receiptNumber'], '—'),
      studentName: student.isEmpty ? '—' : student,
      className: _s(json['className'], '—'),
      cashRegister: _s(json['cashRegisterName'] ?? json['cashRegisterCode'], '—'),
      amount: _d(json['amount']),
      type: _s(json['type']),
      paymentMethod: _s(json['paymentMethod']),
      cashierName: cashier.isEmpty ? '—' : cashier,
    );
  }
}

/// Journal de caisse complet (web : journal.totals + journal.rows).
class FinanceReportsJournal {
  const FinanceReportsJournal({
    required this.totals,
    required this.rows,
  });

  final FinanceReportsJournalTotals totals;
  final List<FinanceReportsJournalRow> rows;

  factory FinanceReportsJournal.fromJson(Map<String, dynamic> json) {
    return FinanceReportsJournal(
      totals: FinanceReportsJournalTotals.fromJson(_map(json['totals'])),
      rows: _list(json['rows'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceReportsJournalRow.fromJson)
          .toList(),
    );
  }
}

/// Arriéré d'un élève (web : getArrears).
class FinanceReportsArrear {
  const FinanceReportsArrear({
    required this.id,
    required this.studentName,
    required this.className,
    required this.yearLabel,
    required this.totalDue,
    required this.totalPaid,
    required this.balanceDue,
    required this.level,
    required this.status,
  });

  final String id;
  final String studentName;
  final String className;
  final String yearLabel;
  final double totalDue;
  final double totalPaid;
  final double balanceDue;
  final String level;
  final String status;

  bool get isSevere => level == 'CRITICAL' || level == 'HIGH';

  factory FinanceReportsArrear.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student = _map(json['student']);
    String studentName =
        '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim();
    if (studentName.isEmpty) studentName = '—';
    // Classe : studentEnrollments[0].class.name (comme le web).
    String className = '—';
    final List<dynamic> enrollments = _list(student['studentEnrollments']);
    if (enrollments.isNotEmpty) {
      final Map<String, dynamic> cls =
          _map(_map(enrollments.first)['class']);
      final String n = _s(cls['name']);
      if (n.isNotEmpty) className = n;
    }
    String yearLabel = '—';
    if (json['academicYear'] is Map<String, dynamic>) {
      yearLabel = _s(_map(json['academicYear'])['label'], '—');
    } else {
      yearLabel = _s(json['academicYearName'], '—');
    }
    return FinanceReportsArrear(
      id: _s(json['id']),
      studentName: studentName,
      className: className,
      yearLabel: yearLabel,
      totalDue: _d(json['totalDue']),
      totalPaid: _d(json['totalPaid']),
      balanceDue: _d(json['balanceDue']),
      level: _s(json['arrearsLevel']),
      status: _s(json['status']),
    );
  }
}

/// Agrégats d'une année (current / previous / deltas du comparatif N vs N-1).
class FinanceReportsYearAgg {
  const FinanceReportsYearAgg({
    required this.totalDue,
    required this.totalPaid,
    required this.totalEncaissement,
    required this.totalDepenses,
    required this.soldeNet,
    required this.tauxRecouvrement,
  });

  final double totalDue;
  final double totalPaid;
  final double totalEncaissement;
  final double totalDepenses;
  final double soldeNet;
  final double tauxRecouvrement;

  factory FinanceReportsYearAgg.fromJson(Map<String, dynamic> json) {
    return FinanceReportsYearAgg(
      totalDue: _d(json['totalDue']),
      totalPaid: _d(json['totalPaid']),
      totalEncaissement: _d(json['totalEncaissement']),
      totalDepenses: _d(json['totalDepenses']),
      soldeNet: _d(json['soldeNet']),
      tauxRecouvrement: _d(json['tauxRecouvrement']),
    );
  }
}

/// Comparatif N vs N-1 (web : comparative).
class FinanceReportsComparative {
  const FinanceReportsComparative({
    required this.currentYearLabel,
    required this.previousYearLabel,
    required this.current,
    required this.previous,
    required this.deltas,
  });

  final String currentYearLabel;
  final String previousYearLabel;
  final FinanceReportsYearAgg? current;
  final FinanceReportsYearAgg? previous;
  final FinanceReportsYearAgg? deltas;

  factory FinanceReportsComparative.fromJson(Map<String, dynamic> json) {
    return FinanceReportsComparative(
      currentYearLabel: _s(json['currentYearLabel'], 'année N'),
      previousYearLabel: _s(json['previousYearLabel'], 'N-1'),
      current: json['current'] is Map<String, dynamic>
          ? FinanceReportsYearAgg.fromJson(_map(json['current']))
          : null,
      previous: json['previous'] is Map<String, dynamic>
          ? FinanceReportsYearAgg.fromJson(_map(json['previous']))
          : null,
      deltas: json['deltas'] is Map<String, dynamic>
          ? FinanceReportsYearAgg.fromJson(_map(json['deltas']))
          : null,
    );
  }
}

/// Projection de trésorerie (web : projection).
class FinanceReportsProjection {
  const FinanceReportsProjection({
    required this.soldeActuel,
    required this.fluxNetMensuel,
    required this.projectionFinTrimestre,
    required this.projectionFinAnnee,
    required this.risqueDeficit,
  });

  final double soldeActuel;
  final double fluxNetMensuel;
  final double projectionFinTrimestre;
  final double projectionFinAnnee;
  final bool risqueDeficit;

  factory FinanceReportsProjection.fromJson(Map<String, dynamic> json) {
    return FinanceReportsProjection(
      soldeActuel: _d(json['soldeActuel']),
      fluxNetMensuel: _d(json['fluxNetMensuel']),
      projectionFinTrimestre: _d(json['projectionFinTrimestre']),
      projectionFinAnnee: _d(json['projectionFinAnnee']),
      risqueDeficit: _b(json['risqueDeficit']),
    );
  }
}

/// Ligne du comparatif multi-caisses (web : cashComparative).
class FinanceReportsCashComp {
  const FinanceReportsCashComp({
    required this.id,
    required this.code,
    required this.name,
    required this.currentBalance,
    required this.paymentTotal,
    required this.reversalTotal,
    required this.transactionCount,
    required this.isOpen,
  });

  final String id;
  final String code;
  final String name;
  final double currentBalance;
  final double paymentTotal;
  final double reversalTotal;
  final int transactionCount;
  final bool isOpen;

  factory FinanceReportsCashComp.fromJson(Map<String, dynamic> json) {
    return FinanceReportsCashComp(
      id: _s(json['id']),
      code: _s(json['code']),
      name: _s(json['name']),
      currentBalance: _d(json['currentBalance']),
      paymentTotal: _d(json['paymentTotal']),
      reversalTotal: _d(json['reversalTotal']),
      transactionCount: _i(json['transactionCount']),
      isOpen: _b(json['isOpen']),
    );
  }
}

/// Option de filtre (caisse / classe).
class FinanceReportsFilterOption {
  const FinanceReportsFilterOption({required this.id, required this.label});

  final String id;
  final String label;

  factory FinanceReportsFilterOption.fromJson(Map<String, dynamic> json) {
    return FinanceReportsFilterOption(
      id: _s(json['id']),
      label: _s(json['name'], _s(json['code'], '—')),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers que `students_repository.dart`
// (échec silencieux en lecture, erreur explicite en écriture/export).
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  /// Bilan périodique (web : getBilanPeriodique).
  Future<FinanceReportsBilan?> bilan(
    String academicYearId, {
    String? dateFrom,
    String? dateTo,
    String? classId,
    String? cashRegisterId,
  }) async {
    final dynamic data = await _getRaw(
      '/finance/reports/bilan-periodique',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'dateFrom': dateFrom,
        'dateTo': dateTo,
        'classId': classId,
        'cashRegisterId': cashRegisterId,
      },
    );
    return data is Map<String, dynamic> ? FinanceReportsBilan.fromJson(data) : null;
  }

  /// Encaissements mensuels de l'année (web : getMonthlyEncaissements).
  Future<List<FinanceReportsMonthlyPoint>?> monthly(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/monthly-encaissements',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceReportsMonthlyPoint.fromJson)
        .toList();
  }

  /// Journal de caisse (web : getJournalCaisse).
  Future<FinanceReportsJournal?> journal(
    String academicYearId, {
    String? dateFrom,
    String? dateTo,
    String? cashRegisterId,
    String? type,
  }) async {
    final dynamic data = await _getRaw(
      '/finance/reports/journal-caisse',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'dateFrom': dateFrom,
        'dateTo': dateTo,
        'cashRegisterId': cashRegisterId,
        'type': type,
      },
    );
    return data is Map<String, dynamic> ? FinanceReportsJournal.fromJson(data) : null;
  }

  /// Arriérés du tenant, toutes années confondues (web : getArrears({})).
  Future<List<FinanceReportsArrear>?> arrears() async {
    final dynamic data = await _getRaw('/finance/collection/arrears');
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceReportsArrear.fromJson)
        .toList();
  }

  /// Comparatif N vs N-1 (web : getComparativeYear).
  Future<FinanceReportsComparative?> comparative(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/comparative-year',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : FinanceReportsComparative.fromJson(data);
  }

  /// Projection de trésorerie (web : getProjectionTresorerie).
  Future<FinanceReportsProjection?> projection(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/projection-tresorerie',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : FinanceReportsProjection.fromJson(data);
  }

  /// Comparatif multi-caisses (web : getCashRegisterComparative).
  Future<List<FinanceReportsCashComp>?> cashComparative(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/cash-register-comparative',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceReportsCashComp.fromJson)
        .toList();
  }

  /// Caisses actives pour le filtre (web : getCashRegisters({isActive: true})).
  Future<List<FinanceReportsFilterOption>?> cashRegisters() async {
    final dynamic data = await _getRaw(
      '/finance/cash-registers',
      query: <String, dynamic>{'isActive': 'true'},
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceReportsFilterOption.fromJson)
        .toList();
  }

  /// Classes de l'année — extraites des comptes élèves (web :
  /// getStudentAccounts → studentEnrollments[0].class), pour ne pas appeler
  /// un endpoint inexistant (même remarque que le commentaire web).
  Future<List<FinanceReportsFilterOption>?> classes(String? academicYearId) async {
    if (academicYearId == null || academicYearId.isEmpty) {
      return const <FinanceReportsFilterOption>[];
    }
    final dynamic data = await _getRaw(
      '/finance/accounts',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    final List<dynamic> accounts = data is List
        ? data
        : (data is Map ? _list(data['data']) : const <dynamic>[]);
    final Map<String, String> byId = <String, String>{};
    for (final dynamic a in accounts) {
      final Map<String, dynamic> acc = _map(a);
      final List<dynamic> enrollments = _list(acc['studentEnrollments']);
      if (enrollments.isEmpty) continue;
      final Map<String, dynamic> cls = _map(_map(enrollments.first)['class']);
      final String id = _s(cls['id']);
      final String name = _s(cls['name']);
      if (id.isNotEmpty && name.isNotEmpty) byId[id] = name;
    }
    return byId.entries
        .map((MapEntry<String, String> e) =>
            FinanceReportsFilterOption(id: e.key, label: e.value))
        .toList();
  }

  /// Export comptable FEC / OHADA / CSV (web : fetch
  /// /api/finance/exports/compta/{format}) — renvoie les octets du fichier +
  /// le nom du Content-Disposition (téléchargement réel + partage mobile).
  Future<(Uint8List, String)?> exportCompta({
    required String format,
    required String dateFrom,
    required String dateTo,
    required String academicYearId,
  }) async {
    final Map<String, dynamic> query = <String, dynamic>{
      'dateFrom': dateFrom,
      'dateTo': dateTo,
      'academicYearId': academicYearId,
    };
    final String path = '/finance/exports/compta/$format';
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        path,
        queryParameters: query,
        options: Options(responseType: ResponseType.bytes),
      );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return null;
      final String fallback = format == 'fec'
          ? 'FEC_${dateFrom}_${dateTo}.txt'
          : (format == 'ohada'
              ? 'OHADA_${dateFrom}_${dateTo}.csv'
              : 'Export_compta_${dateFrom}_${dateTo}.csv');
      return (
        Uint8List.fromList(data),
        ExportService.fileNameFromHeaders(res.headers, fallback),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Année académique active de secours (session sans année enrichie).
  Future<String?> currentYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceReportsTab extends ConsumerStatefulWidget {
  const FinanceReportsTab({super.key});

  @override
  ConsumerState<FinanceReportsTab> createState() => _FinanceReportsTabState();
}

class _FinanceReportsTabState extends ConsumerState<FinanceReportsTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  static const List<({String id, String label, IconData icon})> _kSubTabs =
      <({String id, String label, IconData icon})>[
    (id: 'bilan', label: 'Bilan périodique', icon: Icons.bar_chart),
    (id: 'arrieres', label: 'État des arriérés', icon: Icons.inventory_2),
    (id: 'journal', label: 'Journal de caisse', icon: Icons.account_balance_wallet),
    (id: 'comparatif', label: 'Comparatif & Projections', icon: Icons.trending_up),
  ];

  String _subTab = 'bilan';
  bool _loading = true;
  bool _error = false;
  String? _yearId;

  // Filtres globaux (mêmes champs que le web).
  String _dateFrom = '';
  String _dateTo = '';
  String _classId = '';
  String _cashRegisterId = '';
  String _txType = '';
  String _arrearLevel = '';
  String _arrearStatus = '';

  // Listes des filtres.
  List<FinanceReportsFilterOption> _cashRegisters = const <FinanceReportsFilterOption>[];
  List<FinanceReportsFilterOption> _classes = const <FinanceReportsFilterOption>[];

  // Données par sous-onglet.
  FinanceReportsBilan? _bilan;
  List<FinanceReportsMonthlyPoint> _monthly = const <FinanceReportsMonthlyPoint>[];
  FinanceReportsJournal? _journal;
  List<FinanceReportsArrear> _arrears = const <FinanceReportsArrear>[];
  FinanceReportsComparative? _comparative;
  FinanceReportsProjection? _projection;
  List<FinanceReportsCashComp> _cashComp = const <FinanceReportsCashComp>[];

  String? _exporting; // 'fec' | 'ohada' | 'csv' pendant l'export comptable

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ── Chargement initial : année + listes de filtres + sous-onglet courant ──
  Future<void> _load() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    _yearId = yearId;
    // Listes de filtres — échec silencieux (web : .catch(() => [])).
    final List<FinanceReportsFilterOption>? regs = await _repo.cashRegisters();
    final List<FinanceReportsFilterOption>? cls = await _repo.classes(yearId);
    if (!mounted) return;
    setState(() {
      _cashRegisters = regs ?? const <FinanceReportsFilterOption>[];
      _classes = cls ?? const <FinanceReportsFilterOption>[];
    });
    // ⭐ 2026-12-14 — _loadSubTab se garde contre la réentrance via
    //    _loading : le tout premier chargement (initState) part avec le
    //    drapeau déjà levé → on le baisse ici pour autoriser l'appel.
    _loading = false;
    await _loadSubTab();
  }

  // ── Chargement du sous-onglet courant (web : useEffect sur subTab) ────────
  Future<void> _loadSubTab() async {
    // ⭐ 2026-12-14 — garde anti-réentrance : un rechargement lancé alors
    //    qu'une requête est déjà en vol (double tap, pull-to-refresh,
    //    « Appliquer » répété) entrelaçait les setState — la réponse d'une
    //    ANCIENNE requête écrasait les données fraîches quelques secondes
    //    après le chargement (« les données se chevauchent »). Une seule
    //    requête à la fois.
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    final String yearId = _yearId ?? '';
    if (yearId.isEmpty) {
      // Comme le web (early return sans année scolaire).
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = true;
      });
      return;
    }
    switch (_subTab) {
      case 'bilan':
        // ⭐ 2026-12-12 — bilan + graphique mensuel en PARALLÈLE.
        final (FinanceReportsBilan? b, List<FinanceReportsMonthlyPoint>? m) =
            await (
          _repo.bilan(
            yearId,
            dateFrom: _dateFrom,
            dateTo: _dateTo,
            classId: _classId,
            cashRegisterId: _cashRegisterId,
          ),
          _repo.monthly(yearId),
        ).wait;
        if (!mounted) return;
        setState(() {
          _bilan = b;
          _monthly = m ?? const <FinanceReportsMonthlyPoint>[];
          _loading = false;
          _error = b == null;
        });
        break;
      case 'journal':
        final FinanceReportsJournal? j = await _repo.journal(
          yearId,
          dateFrom: _dateFrom,
          dateTo: _dateTo,
          cashRegisterId: _cashRegisterId,
          type: _txType,
        );
        if (!mounted) return;
        setState(() {
          _journal = j;
          _loading = false;
          _error = j == null;
        });
        break;
      case 'arrieres':
        final List<FinanceReportsArrear>? a = await _repo.arrears();
        if (!mounted) return;
        setState(() {
          _arrears = a ?? const <FinanceReportsArrear>[];
          _loading = false;
          _error = a == null;
        });
        break;
      case 'comparatif':
        // ⭐ 2026-12-12 — les 3 appels indépendants en PARALLÈLE.
        final (FinanceReportsComparative? c, FinanceReportsProjection? p,
                List<FinanceReportsCashComp>? cc) =
            await (
          _repo.comparative(yearId),
          _repo.projection(yearId),
          _repo.cashComparative(yearId),
        ).wait;
        if (!mounted) return;
        setState(() {
          _comparative = c;
          _projection = p;
          _cashComp = cc ?? const <FinanceReportsCashComp>[];
          _loading = false;
          _error = c == null && p == null && cc == null;
        });
        break;
    }
  }

  void _switchTab(String id) {
    if (id == _subTab) return;
    // ⭐ 2026-12-14 — pas de bascule pendant un chargement en vol : le
    //    setState du sous-onglet et celui du résultat qui arrivait ensuite
    //    s'entrelaçaient (données d'un onglet rendues dans l'autre).
    if (_loading) return;
    setState(() => _subTab = id);
    _loadSubTab();
  }

  void _toast(String title, {String? detail, bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          detail == null || detail.isEmpty ? title : '$title — $detail',
        ),
        backgroundColor: error ? _kRed600 : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  String _yearLabel() {
    final String? label =
        ref.read(authControllerProvider).tenant?.academicYearName;
    return (label == null || label.isEmpty) ? 'non sélectionnée' : label;
  }

  String _errorMsg() {
    switch (_subTab) {
      case 'bilan':
        return 'Impossible de charger le bilan périodique.';
      case 'journal':
        return 'Impossible de charger le journal de caisse.';
      case 'arrieres':
        return 'Impossible de charger les arriérés.';
      default:
        return 'Impossible de charger le comparatif.';
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Export comptable (FEC / OHADA / CSV) — réplique du modal web : feuille
  // bas radius 20, trois options, garde-fous identiques (période requise).
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _openComptaMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ComptaMenuSheet(
        submitting: _exporting != null,
        onPick: (String format) async {
          Navigator.of(context).pop();
          await _runComptaExport(format);
        },
      ),
    );
  }

  Future<void> _runComptaExport(String format) async {
    // Garde-fous identiques au web.
    if (_yearId == null || _yearId!.isEmpty) {
      _toast('Année scolaire requise', error: true);
      return;
    }
    if (_dateFrom.isEmpty || _dateTo.isEmpty) {
      _toast('Période requise',
          detail: "Sélectionnez une date de début et de fin pour l'export comptable.",
          error: true);
      return;
    }
    setState(() => _exporting = format);
    try {
      final (Uint8List, String)? res = await _repo.exportCompta(
        format: format,
        dateFrom: _dateFrom,
        dateTo: _dateTo,
        academicYearId: _yearId!,
      );
      if (!mounted) return;
      if (res == null) {
        _toast('Erreur export comptable',
            detail: 'Le fichier est vide ou indisponible.', error: true);
        return;
      }
      // ⭐ 2026-12-14 — « Exporter » = ENREGISTRER (fichier réel dans
      //    Téléchargements, comme le navigateur web) — plus de feuille de
      //    partage pour les générations.
      final bool ok = await ExportService.saveToDownloads(
        bytes: res.$1,
        fileName: res.$2,
      );
      if (!mounted) return;
      _toast(
        ok
            ? 'Export comptable enregistré dans Téléchargements.'
            : 'Enregistrement impossible — vérifiez la mémoire du téléphone '
                'puis réessayez.',
        detail: 'Format ${_comptaLabel(format)} — ${res.$2}',
        error: !ok,
      );
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur export comptable', detail: e.message, error: true);
    } catch (_) {
      if (mounted) {
        _toast('Erreur export comptable',
            detail: 'Impossible de générer le fichier', error: true);
      }
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  String _comptaLabel(String format) {
    switch (format) {
      case 'fec':
        return 'FEC (France)';
      case 'ohada':
        return 'OHADA (Bénin)';
      default:
        return 'CSV universel';
    }
  }

  // ── Export Excel natif du sous-onglet courant (miroir reports-exports.ts) ─
  Future<void> _exportSubTabExcel() async {
    switch (_subTab) {
      case 'bilan':
        final FinanceReportsBilan? b = _bilan;
        if (b == null) {
          _toast('Aucune donnée', detail: 'Chargez le bilan périodique avant '
              'de lancer l\u2019export.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
            () async {
          final String periode =
              'Du ${_shortDate(_dateFrom)} au ${_shortDate(_dateTo)}'
              '${_dateFrom.isEmpty && _dateTo.isEmpty ? 'Année en cours' : ''}';
          return FinanceExcelExports.bilanPeriodique(
            totalEncaissement: b.kpi.totalEncaissement,
            totalDepenses: b.kpi.totalDepenses,
            soldeNet: b.kpi.soldeNet,
            parClasse: b.parClasse
                .map((FinanceReportsBilanRow r) => (
                      label: r.label,
                      total: r.total,
                      count: r.count,
                    ))
                .toList(),
            parCategorie: b.parCategorie
                .map((FinanceReportsBilanRow r) => (
                      label: r.label,
                      total: r.total,
                      count: r.count,
                    ))
                .toList(),
            periode: periode,
          );
        });
        break;
      case 'journal':
        final FinanceReportsJournal? j = _journal;
        if (j == null || j.rows.isEmpty) {
          _toast('Aucune donnée',
              detail: 'Chargez le journal de caisse avant de lancer '
                  'l\u2019export.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
            () async {
          final String periode =
              'Du ${_shortDate(_dateFrom)} au ${_shortDate(_dateTo)}'
              '${_dateFrom.isEmpty && _dateTo.isEmpty ? 'Année en cours' : ''}';
          return FinanceExcelExports.cashJournal(
            rows: j.rows
                .map((FinanceReportsJournalRow r) => (
                      date: DateTime.tryParse(r.createdAt),
                      receipt: r.receiptNumber,
                      student: r.studentName,
                      classe: r.className,
                      caisse: r.cashRegister,
                      amount: r.amount,
                      type: r.type,
                      method: _kMethodLabels[r.paymentMethod] ?? r.paymentMethod,
                      cashier: r.cashierName,
                    ))
                .toList(),
            totalIn: j.totals.totalIn,
            totalOut: j.totals.totalOut,
            netBalance: j.totals.netBalance,
            periode: periode,
          );
        });
        break;
      case 'arrieres':
        final List<FinanceReportsArrear> list = _filteredArrears;
        if (list.isEmpty) {
          _toast('Aucune donnée', detail: 'Aucun arriéré à exporter.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
            () async {
          return FinanceExcelExports.arrears(
            rows: list
                .map((FinanceReportsArrear a) => (
                      student: a.studentName,
                      classe: a.className,
                      annee: a.yearLabel,
                      due: a.totalDue,
                      paid: a.totalPaid,
                      balance: a.balanceDue,
                      level: a.level,
                      status: a.status,
                    ))
                .toList(),
          );
        });
        break;
      default:
        _toast('Export Excel',
            detail: 'Le comparatif ne dispose pas d\u2019export Excel '
                '(comme sur le portail web).');
    }
  }

  // ── Export PDF natif du sous-onglet courant (miroir reports-exports.ts) ───
  Future<void> _exportSubTabPdf() async {
    switch (_subTab) {
      case 'bilan':
        final FinanceReportsBilan? b = _bilan;
        if (b == null) {
          _toast('Aucune donnée', detail: 'Chargez le bilan périodique avant '
              'de lancer l\u2019export.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
          final String periode =
              'Du ${_shortDate(_dateFrom)} au ${_shortDate(_dateTo)}'
              '${_dateFrom.isEmpty && _dateTo.isEmpty ? 'Année en cours' : ''}';
          return FinancePdfExports.bilanPeriodique(
            totalEncaissement: b.kpi.totalEncaissement,
            totalDepenses: b.kpi.totalDepenses,
            soldeNet: b.kpi.soldeNet,
            parClasse: b.parClasse
                .map((FinanceReportsBilanRow r) => (
                      label: r.label,
                      total: r.total,
                      count: r.count,
                    ))
                .toList(),
            parCategorie: b.parCategorie
                .map((FinanceReportsBilanRow r) => (
                      label: r.label,
                      total: r.total,
                      count: r.count,
                    ))
                .toList(),
            periode: periode,
          );
        });
        break;
      case 'journal':
        final FinanceReportsJournal? j = _journal;
        if (j == null || j.rows.isEmpty) {
          _toast('Aucune donnée',
              detail: 'Chargez le journal de caisse avant de lancer '
                  'l\u2019export.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
          final String periode =
              'Du ${_shortDate(_dateFrom)} au ${_shortDate(_dateTo)}'
              '${_dateFrom.isEmpty && _dateTo.isEmpty ? 'Année en cours' : ''}';
          return FinancePdfExports.cashJournal(
            rows: j.rows
                .map((FinanceReportsJournalRow r) => (
                      date: DateTime.tryParse(r.createdAt),
                      receipt: r.receiptNumber,
                      student: r.studentName,
                      classe: r.className,
                      caisse: r.cashRegister,
                      amount: r.amount,
                      type: r.type,
                      method: _kMethodLabels[r.paymentMethod] ?? r.paymentMethod,
                      cashier: r.cashierName,
                    ))
                .toList(),
            totalIn: j.totals.totalIn,
            totalOut: j.totals.totalOut,
            netBalance: j.totals.netBalance,
            periode: periode,
          );
        });
        break;
      case 'arrieres':
        final List<FinanceReportsArrear> list = _filteredArrears;
        if (list.isEmpty) {
          _toast('Aucune donnée', detail: 'Aucun arriéré à exporter.', error: true);
          return;
        }
        await ExportService.runWithLoader(
            context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
          return FinancePdfExports.arrears(
            rows: list
                .map((FinanceReportsArrear a) => (
                      student: a.studentName,
                      classe: a.className,
                      annee: a.yearLabel,
                      due: a.totalDue,
                      paid: a.totalPaid,
                      balance: a.balanceDue,
                      level: a.level,
                      status: a.status,
                    ))
                .toList(),
          );
        });
        break;
      default:
        _toast('Export PDF',
            detail: 'Le comparatif ne dispose pas d\u2019export PDF '
                '(comme sur le portail web).');
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // UI
  // ═════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _loadSubTab,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(),
            const SizedBox(height: 12),
            _buildSubTabs(),
            const SizedBox(height: 10),
            _buildFilters(),
            const SizedBox(height: 16),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 220, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 220, radius: 16),
            ] else if (_error) ...<Widget>[
              ErrorPanel(message: _errorMsg(), onRetry: _loadSubTab),
            ] else ...<Widget>[
              ..._content(),
            ],
          ],
        ),
      ),
    );
  }

  // ── En-tête (titre + année, comme la toolbar web) ─────────────────────────
  Widget _buildHeader() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _kBlue50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _kBlue100),
            ),
            child: const Icon(Icons.bar_chart, size: 20, color: _kBlue600),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Rapports financiers',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _kSlate900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Cockpit analytique — année ${_yearLabel()}',
                  style: const TextStyle(fontSize: 12, color: _kSlate500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Sous-onglets (chips horizontales scrollables, comme le web) ───────────
  Widget _buildSubTabs() {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _kSubTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext c, int i) {
          final ({String id, String label, IconData icon}) tab = _kSubTabs[i];
          final bool active = tab.id == _subTab;
          return Material(
            color: active ? _kBlue600 : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () => _switchTab(tab.id),
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: active ? _kBlue600 : _kSlate200,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(tab.icon,
                        size: 14,
                        color: active ? Colors.white : _kSlate500),
                    const SizedBox(width: 6),
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        color: active ? Colors.white : _kSlate700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Barre de filtres dynamique selon le sous-onglet (web : renderFilters) ─
  Widget _buildFilters() {
    final bool hasDates = _dateFrom.isNotEmpty || _dateTo.isNotEmpty;
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.calendar_today, size: 15, color: _kSlate500),
              const SizedBox(width: 8),
              Expanded(
                child: _PickerField(
                  hint: 'Du',
                  value: _shortDate(_dateFrom),
                  onTap: () => _pickDate(isFrom: true),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('→', style: const TextStyle(color: _kSlate400)),
              ),
              Expanded(
                child: _PickerField(
                  hint: 'Au',
                  value: _shortDate(_dateTo),
                  onTap: () => _pickDate(isFrom: false),
                ),
              ),
              if (hasDates)
                InkWell(
                  onTap: () => setState(() {
                    _dateFrom = '';
                    _dateTo = '';
                  }),
                  borderRadius: BorderRadius.circular(99),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close, size: 14, color: _kSlate500),
                  ),
                ),
            ],
          ),
          if (_subTab == 'bilan' || _subTab == 'journal') ...<Widget>[
            const SizedBox(height: 8),
            _PickerField(
              hint: 'Toutes les caisses',
              value: _cashRegisterLabel(),
              onTap: _pickCashRegister,
            ),
          ],
          if (_subTab == 'bilan') ...<Widget>[
            const SizedBox(height: 8),
            _PickerField(
              hint: 'Toutes les classes',
              value: _classLabel(),
              onTap: _pickClass,
            ),
          ],
          if (_subTab == 'journal') ...<Widget>[
            const SizedBox(height: 8),
            _PickerField(
              hint: 'Tous types',
              value: _txTypeLabel(),
              onTap: _pickTxType,
            ),
          ],
          if (_subTab == 'arrieres') ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _PickerField(
                    hint: 'Tous niveaux',
                    value: _arrearLevelLabel(),
                    onTap: _pickArrearLevel,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _PickerField(
                    hint: 'Tous statuts',
                    value: _arrearStatusLabel(),
                    onTap: _pickArrearStatus,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          // ⭐ 2026-12-12 — Wrap à largeur naturelle : les 4 Expanded
          //    « Appliquer / Export comptable / Excel / PDF »wrappaient
          //    leur libellé sur 2 lignes (retour promoteur). Chaque
          //    bouton garde sa largeur intrinsèque — libellés sur UNE
          //    ligne, rangée aérée et scrollable horizontalement.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
            children: <Widget>[
              OutlinedButton.icon(
                  onPressed: _loadSubTab,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                    side: const BorderSide(color: _kBlue300),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.filter_list,
                      size: 16, color: _kBlue700),
                  label: const Text(
                    'Appliquer',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kBlue700,
                    ),
                  ),
                ),
              if (_subTab == 'bilan') ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                    onPressed: _exporting == null ? _openComptaMenu : null,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                      side: const BorderSide(color: _kViolet200),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: _exporting != null
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: _kViolet600),
                          )
                        : const Icon(Icons.calculate,
                            size: 16, color: _kViolet700),
                    label: const Text(
                      'Export comptable',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _kViolet700,
                      ),
                    ),
                  ),
              ],
              if (_subTab == 'bilan' || _subTab == 'journal' ||
                  _subTab == 'arrieres') ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                    onPressed: _exportSubTabExcel,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                      side: BorderSide(
                          color: _kEmerald600.withValues(alpha: 0.4)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.grid_on_outlined,
                        size: 16, color: _kEmerald700),
                    label: const Text(
                      'Exporter Excel',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _kEmerald700,
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                    onPressed: _exportSubTabPdf,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                      side: const BorderSide(color: Color(0xFFFECACA)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_outlined,
                        size: 16, color: Color(0xFFB91C1C)),
                    label: const Text(
                      'Exporter PDF',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
              ],
            ],
            ),
          ),
        ],
      ),
    );
  }

  String _cashRegisterLabel() {
    for (final FinanceReportsFilterOption o in _cashRegisters) {
      if (o.id == _cashRegisterId) return o.label;
    }
    return '';
  }

  String _classLabel() {
    for (final FinanceReportsFilterOption o in _classes) {
      if (o.id == _classId) return o.label;
    }
    return '';
  }

  String _txTypeLabel() {
    if (_txType == 'PAYMENT') return 'Paiements';
    if (_txType == 'REVERSAL') return 'Annulations';
    return '';
  }

  String _arrearLevelLabel() => _kLevelLabels[_arrearLevel] ?? '';

  String _arrearStatusLabel() => _kArrearStatusLabels[_arrearStatus] ?? '';

  // ── Sélecteurs (feuilles bas radius 20, libellés du web) ──────────────────
  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _shortDate(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FrenchCalendar(
        initial: DateTime.tryParse(isFrom ? _dateFrom : _dateTo) ??
            DateTime.now(),
      ),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _dateFrom = _isoDate(picked);
        } else {
          _dateTo = _isoDate(picked);
        }
      });
    }
  }

  Future<void> _pickCashRegister() async {
    final String? id = await _pickOption(
      title: 'Filtrer par caisse',
      current: _cashRegisterId,
      options: <OptionItem>[
        const OptionItem(value: '', label: 'Toutes les caisses'),
        ..._cashRegisters.map(
            (FinanceReportsFilterOption o) => OptionItem(value: o.id, label: o.label)),
      ],
    );
    if (id != null) setState(() => _cashRegisterId = id);
  }

  Future<void> _pickClass() async {
    final String? id = await _pickOption(
      title: 'Filtrer par classe',
      current: _classId,
      options: <OptionItem>[
        const OptionItem(value: '', label: 'Toutes les classes'),
        ..._classes.map(
            (FinanceReportsFilterOption o) => OptionItem(value: o.id, label: o.label)),
      ],
    );
    if (id != null) setState(() => _classId = id);
  }

  Future<void> _pickTxType() async {
    final String? v = await _pickOption(
      title: 'Filtrer par type',
      current: _txType,
      options: const <OptionItem>[
        OptionItem(value: '', label: 'Tous types'),
        OptionItem(value: 'PAYMENT', label: 'Paiements'),
        OptionItem(value: 'REVERSAL', label: 'Annulations'),
      ],
    );
    if (v != null) setState(() => _txType = v);
  }

  Future<void> _pickArrearLevel() async {
    final String? v = await _pickOption(
      title: 'Filtrer par niveau de gravité',
      current: _arrearLevel,
      options: const <OptionItem>[
        OptionItem(value: '', label: 'Tous niveaux'),
        OptionItem(value: 'LOW', label: 'Faible'),
        OptionItem(value: 'MEDIUM', label: 'Moyen'),
        OptionItem(value: 'HIGH', label: 'Élevé'),
        OptionItem(value: 'CRITICAL', label: 'Critique'),
      ],
    );
    if (v != null) setState(() => _arrearLevel = v);
  }

  Future<void> _pickArrearStatus() async {
    final String? v = await _pickOption(
      title: 'Filtrer par statut',
      current: _arrearStatus,
      options: const <OptionItem>[
        OptionItem(value: '', label: 'Tous statuts'),
        OptionItem(value: 'OPEN', label: 'Ouvert'),
        OptionItem(value: 'PARTIALLY_PAID', label: 'Partiellement payé'),
        OptionItem(value: 'PAID', label: 'Soldé'),
        OptionItem(value: 'WRITTEN_OFF', label: 'Abandonné'),
        OptionItem(value: 'TRANSFERRED', label: 'Transféré'),
      ],
    );
    if (v != null) setState(() => _arrearStatus = v);
  }

  Future<String?> _pickOption({
    required String title,
    required String current,
    required List<OptionItem> options,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _OptionSheet(
        title: title,
        current: current,
        options: options,
      ),
    );
  }

  // ── Contenu selon le sous-onglet ──────────────────────────────────────────
  List<Widget> _content() {
    switch (_subTab) {
      case 'bilan':
        return _bilanContent();
      case 'arrieres':
        return _arrearContent();
      case 'journal':
        return _journalContent();
      default:
        return _comparatifContent();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 1. Bilan périodique
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _bilanContent() {
    final FinanceReportsKpi k =
        _bilan?.kpi ??
            const FinanceReportsKpi(
                totalEncaissement: 0, totalDepenses: 0, soldeNet: 0);
    final List<FinanceReportsBilanRow> parClasse = _bilan?.parClasse ?? const [];
    final List<FinanceReportsBilanRow> parCategorie =
        _bilan?.parCategorie ?? const [];
    final int txCount = parClasse.fold<int>(0, (int s, FinanceReportsBilanRow c) => s + c.count);

    return <Widget>[
      FadeSlideIn(
        child: _kpiGrid(<_KpiCard>[
          _KpiCard(
            title: 'Encaissements',
            value: _money(k.totalEncaissement),
            icon: Icons.trending_up,
            bg: _kEmerald50,
            fg: _kEmerald600,
            border: _kEmerald200,
          ),
          _KpiCard(
            title: 'Dépenses',
            value: _money(k.totalDepenses),
            icon: Icons.trending_down,
            bg: _kRose50,
            fg: _kRose600,
            border: _kRose200,
          ),
          _KpiCard(
            title: 'Solde net',
            value: _money(k.soldeNet),
            icon: Icons.account_balance_wallet,
            bg: k.soldeNet >= 0 ? _kBlue50 : _kRose50,
            fg: k.soldeNet >= 0 ? _kBlue600 : _kRose600,
            border: k.soldeNet >= 0 ? _kBlue100 : _kRose200,
            sub: k.soldeNet >= 0 ? 'Excédent' : 'Déficit',
          ),
          _KpiCard(
            title: 'Transactions',
            value: '$txCount',
            icon: Icons.bar_chart,
            bg: _kAmber50,
            fg: _kAmber600,
            border: _kAmber200,
            sub: 'sur la période',
          ),
        ]),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: _monthlyChart(),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 80),
        child: _categoryChart(parCategorie),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 120),
        child: _rowsCard(
          title: 'Encaissements par classe',
          icon: Icons.layers,
          iconColor: _kBlue500,
          rows: parClasse,
          valueColor: _kEmerald700,
          unit: 'tx',
          emptyText: 'Aucune donnée pour cette période.',
        ),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 160),
        child: _rowsCard(
          title: 'Dépenses par catégorie',
          icon: Icons.trending_down,
          iconColor: _kRose500,
          rows: parCategorie,
          valueColor: _kRose700,
          unit: 'dp',
          emptyText: 'Aucune dépense sur la période.',
        ),
      ),
    ];
  }

  /// Courbe mensuelle web (recharts LineChart) → barres verticales animées
  /// sans package, mêmes données et couleur #10B981.
  Widget _monthlyChart() {
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _cardHeader(
            title: 'Évolution mensuelle des encaissements',
            icon: Icons.trending_up,
            iconColor: _kEmerald500,
            subtitle: 'Année scolaire ${_yearLabel()}',
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: _monthly.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        "Aucun encaissement sur l'année.",
                        style: TextStyle(
                            fontSize: 12.5,
                            color: _kSlate400,
                            fontStyle: FontStyle.italic),
                      ),
                    ),
                  )
                : SizedBox(
                    height: 190,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (final FinanceReportsMonthlyPoint p in _monthly)
                          Expanded(child: _monthBar(p)),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _monthBar(FinanceReportsMonthlyPoint p) {
    double max = 1;
    for (final FinanceReportsMonthlyPoint m in _monthly) {
      if (m.total > max) max = m.total;
    }
    double ratio = p.total / max;
    if (p.total <= 0 || ratio < 0.02) ratio = 0.02;
    if (ratio > 1) ratio = 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          Text(
            p.total > 0 ? _compact(p.total) : '',
            style: const TextStyle(
                fontSize: 7.5, fontWeight: FontWeight.w700, color: _kSlate500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: ratio),
                  duration: HelmMotion.slow,
                  curve: HelmMotion.ease,
                  builder: (BuildContext c, double t, _) =>
                      FractionallySizedBox(
                    heightFactor: t,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _kEmerald500,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            p.label,
            style: const TextStyle(fontSize: 8.5, color: _kSlate500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  /// Camembert web (recharts PieChart) → jauges horizontales proportionnelles
  /// avec la palette PIE_COLORS exacte et le pourcentage du tooltip.
  Widget _categoryChart(List<FinanceReportsBilanRow> rows) {
    final List<FinanceReportsBilanRow> top =
        rows.length > 8 ? rows.sublist(0, 8) : rows;
    final double total =
        top.fold<double>(0, (double s, FinanceReportsBilanRow r) => s + r.total);
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _cardHeader(
            title: 'Répartition des dépenses',
            icon: Icons.trending_down,
            iconColor: _kRose500,
            subtitle: 'Top ${top.length} catégories',
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: top.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        'Aucune dépense sur la période.',
                        style: TextStyle(
                            fontSize: 12.5,
                            color: _kSlate400,
                            fontStyle: FontStyle.italic),
                      ),
                    ),
                  )
                : Column(
                    children: <Widget>[
                      for (int i = 0; i < top.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _categoryGauge(top[i], _kPieColors[i % _kPieColors.length], total),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _categoryGauge(FinanceReportsBilanRow row, Color color, double total) {
    final double pct = total > 0 ? (row.total / total) * 100 : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                row.label,
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w700, color: _kSlate700),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // ⭐ 2026-12-14 — montant + pourcentage bornés (Flexible+
            //    FittedBox) : sans bornes, un long « 12 345 678 F CFA »
            //    débordait la ligne et peignait par-dessus le pourcentage
            //    puis le bord de la carte (« chevauchement » rapporté).
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  _money(row.total),
                  maxLines: 1,
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  '${_pct(pct)}%',
                  maxLines: 1,
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate400),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Container(
            height: 6,
            color: _kSlate100,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: total > 0 ? row.total / total : 0),
              duration: HelmMotion.slow,
              curve: HelmMotion.ease,
              builder: (BuildContext c, double t, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: t,
                child: Container(
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Tableau web (parClasse / parCategorie) → cartes empilées label/valeur.
  Widget _rowsCard({
    required String title,
    required IconData icon,
    required Color iconColor,
    required List<FinanceReportsBilanRow> rows,
    required Color valueColor,
    required String unit,
    required String emptyText,
  }) {
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _cardHeader(title: title, icon: icon, iconColor: iconColor),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Center(
                child: Text(emptyText,
                    style: const TextStyle(
                        fontSize: 12.5, color: _kSlate500)),
              ),
            )
          else
            ...List<Widget>.generate(rows.length, (int i) {
              final FinanceReportsBilanRow r = rows[i];
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        r.label,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _kSlate900),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // ⭐ 2026-12-14 — montant borné (Flexible+FittedBox) :
                    //    à côté du badge « N tx », un long montant FCFA
                    //    débordait la carte une fois les vraies données
                    //    arrivées (chevauchement rapporté).
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          _money(r.total),
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: valueColor),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: _kSlate100,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${r.count} $unit',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: _kSlate500),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. État des arriérés
  // ═════════════════════════════════════════════════════════════════════════
  List<FinanceReportsArrear> get _filteredArrears {
    List<FinanceReportsArrear> list = _arrears;
    if (_arrearLevel.isNotEmpty) {
      list = list
          .where((FinanceReportsArrear a) => a.level == _arrearLevel)
          .toList();
    }
    if (_arrearStatus.isNotEmpty) {
      list = list
          .where((FinanceReportsArrear a) => a.status == _arrearStatus)
          .toList();
    }
    return list;
  }

  List<Widget> _arrearContent() {
    final List<FinanceReportsArrear> filtered = _filteredArrears;
    final double totalDue = filtered.fold<double>(
        0, (double s, FinanceReportsArrear a) => s + a.totalDue);
    final double totalPaid = filtered.fold<double>(
        0, (double s, FinanceReportsArrear a) => s + a.totalPaid);
    final double totalBalance = filtered.fold<double>(
        0, (double s, FinanceReportsArrear a) => s + a.balanceDue);

    return <Widget>[
      FadeSlideIn(
        child: _kpiGrid(<_KpiCard>[
          _KpiCard(
            title: 'Arriérés',
            value: '${filtered.length}',
            icon: Icons.inventory_2,
            bg: _kRose50,
            fg: _kRose600,
            border: _kRose200,
            sub: 'sur ${_arrears.length} total',
          ),
          _KpiCard(
            title: 'Total dû',
            value: _money(totalDue),
            icon: Icons.warning_amber_rounded,
            bg: _kAmber50,
            fg: _kAmber600,
            border: _kAmber200,
          ),
          _KpiCard(
            title: 'Total payé',
            value: _money(totalPaid),
            icon: Icons.trending_up,
            bg: _kEmerald50,
            fg: _kEmerald600,
            border: _kEmerald200,
          ),
          _KpiCard(
            title: 'Solde restant',
            value: _money(totalBalance),
            icon: Icons.account_balance_wallet,
            bg: _kRose50,
            fg: _kRose600,
            border: _kRose200,
          ),
        ]),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Liste nominative des élèves en arriéré',
                icon: Icons.inventory_2,
                iconColor: _kRose600,
                subtitle:
                    '${filtered.length} élève(s) — filtres appliqués : niveau ${_arrearLevelLabelOrTous()}, statut ${_arrearStatusLabelOrTous()}',
              ),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 40, horizontal: 16),
                  child: Center(
                    child: Text(
                      'Aucun arriéré — excellent !',
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else ...<Widget>[
                // Le web tronque à 100 lignes (slice(0, 100)).
                ...List<Widget>.generate(
                  filtered.length > 100 ? 100 : filtered.length,
                  (int i) => _arrearRow(filtered[i], i == (filtered.length > 100 ? 99 : filtered.length - 1)),
                ),
                if (filtered.length > 100)
                  Container(
                    padding: const EdgeInsets.all(12),
                    color: _kSlate50,
                    child: Text(
                      '100 premiers résultats affichés sur ${filtered.length}. '
                      "Utilisez l'export Excel pour la liste complète.",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 10.5, color: _kSlate400),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  String _arrearLevelLabelOrTous() => _arrearLevel.isEmpty
      ? 'tous'
      : (_kLevelLabels[_arrearLevel] ?? _arrearLevel);

  String _arrearStatusLabelOrTous() => _arrearStatus.isEmpty
      ? 'tous'
      : (_kArrearStatusLabels[_arrearStatus] ?? _arrearStatus);

  Widget _arrearRow(FinanceReportsArrear a, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  a.studentName,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // ⭐ 2026-12-12 — montant borné (Flexible+FittedBox) : sans
              //    lui, un long « 12 345 678 F CFA » débordait la ligne
              //    (« chevauche » rapporté sur l'état arriéré).
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _money(a.balanceDue),
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: _kRose700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${a.className} · ${a.yearLabel}',
            style: const TextStyle(fontSize: 10.5, color: _kSlate500),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          // ⭐ 2026-12-12 — scroll horizontal : les deux montants ne
          //    débordent plus sur petits écrans.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: <Widget>[
                Text(
                  'Total dû : ${_money(a.totalDue)}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate600),
                ),
                const SizedBox(width: 10),
                Text(
                  'Payé : ${_money(a.totalPaid)}',
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _kEmerald700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              _badge(
                label: _kLevelLabels[a.level] ?? (a.level.isEmpty ? '—' : a.level),
                bg: a.isSevere ? _kRed600 : Colors.white,
                fg: a.isSevere ? Colors.white : _kSlate700,
                border: a.isSevere ? _kRed600 : _kSlate300,
              ),
              const SizedBox(width: 6),
              _badge(
                label: _kArrearStatusLabels[a.status] ??
                    (a.status.isEmpty ? '—' : a.status),
                bg: Colors.white,
                fg: _kSlate700,
                border: _kSlate300,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 3. Journal de caisse
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _journalContent() {
    final FinanceReportsJournalTotals t = _journal?.totals ??
        const FinanceReportsJournalTotals(
            totalIn: 0, totalOut: 0, netBalance: 0, count: 0);
    final List<FinanceReportsJournalRow> rows = _journal?.rows ?? const [];

    return <Widget>[
      FadeSlideIn(
        child: _kpiGrid(<_KpiCard>[
          _KpiCard(
            title: 'Transactions',
            value: '${t.count}',
            icon: Icons.bar_chart,
            bg: _kSlate100,
            fg: _kSlate700,
            border: _kSlate200,
            sub: 'sur la période',
          ),
          _KpiCard(
            title: 'Entrées',
            value: _money(t.totalIn),
            icon: Icons.trending_up,
            bg: _kEmerald50,
            fg: _kEmerald600,
            border: _kEmerald200,
          ),
          _KpiCard(
            title: 'Sorties',
            value: _money(t.totalOut),
            icon: Icons.trending_down,
            bg: _kRose50,
            fg: _kRose600,
            border: _kRose200,
          ),
          _KpiCard(
            title: 'Solde net',
            value: _money(t.netBalance),
            icon: Icons.account_balance_wallet,
            bg: t.netBalance >= 0 ? _kBlue50 : _kRose50,
            fg: t.netBalance >= 0 ? _kBlue600 : _kRose600,
            border: t.netBalance >= 0 ? _kBlue100 : _kRose200,
          ),
        ]),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Détail des opérations',
                icon: Icons.account_balance_wallet,
                iconColor: _kBlue500,
                subtitle:
                    '${rows.length} opération(s) — filtrées par caisse ${_cashRegisterFilterLabel()} et type ${_txTypeFilterLabel()}',
              ),
              if (rows.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
                  child: Center(
                    child: Text(
                      'Aucune opération sur cette période.',
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else ...<Widget>[
                ...List<Widget>.generate(
                  rows.length > 100 ? 100 : rows.length,
                  (int i) => _journalRow(rows[i],
                      i == (rows.length > 100 ? 99 : rows.length - 1)),
                ),
                if (rows.length > 100)
                  Container(
                    padding: const EdgeInsets.all(12),
                    color: _kSlate50,
                    child: Text(
                      '100 premiers résultats affichés sur ${rows.length}. '
                      "Utilisez l'export Excel pour la liste complète.",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 10.5, color: _kSlate400),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  String _cashRegisterFilterLabel() {
    if (_cashRegisterId.isEmpty) return 'toutes';
    return _cashRegisterLabel();
  }

  String _txTypeFilterLabel() => _txType.isEmpty ? 'tous' : _txTypeLabel();

  Widget _journalRow(FinanceReportsJournalRow r, bool last) {
    final String date = _shortDate(r.createdAt);
    final String method = _kMethodLabels[r.paymentMethod] ??
        (r.paymentMethod.isEmpty ? '—' : r.paymentMethod);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      r.studentName,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate900),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$date · ${r.className} · ${r.cashRegister}',
                      style: const TextStyle(
                          fontSize: 10.5, color: _kSlate500),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Reçu ${r.receiptNumber} · ${r.cashierName}',
                      style: const TextStyle(
                          fontSize: 10, color: _kSlate600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // ⭐ 2026-12-12 — Flexible + FittedBox : la colonne montant
              //    n'était PAS bornée (RenderFlex overflow = bandes
              //    jaunes/chevauchement dans « Détail des opérations »).
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${r.isReversal ? '-' : ''}${_money(r.amount)}',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: r.isReversal ? _kRose700 : _kEmerald700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    _badge(
                      label: method,
                      bg: Colors.white,
                      fg: _kSlate700,
                      border: _kSlate300,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 4. Comparatif & Projections
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _comparatifContent() {
    final FinanceReportsComparative? comp = _comparative;
    final FinanceReportsProjection? proj = _projection;
    final List<Widget> out = <Widget>[];

    out.add(
      FadeSlideIn(
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title:
                    "Comparatif ${comp?.currentYearLabel ?? 'année N'} vs ${comp?.previousYearLabel ?? 'N-1'}",
                icon: Icons.swap_horiz,
                iconColor: _kBlue500,
                subtitle: (comp?.previous == null)
                    ? 'Aucune année précédente trouvée pour comparaison.'
                    : null,
                subtitleColor: _kAmber600,
              ),
              if (comp?.current == null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 28, horizontal: 16),
                  child: Center(
                    child: Text('Aucune donnée.',
                        style: const TextStyle(
                            fontSize: 12.5, color: _kSlate400)),
                  ),
                )
              else ...<Widget>[
                _comparatifRow(
                  'Total dû',
                  comp!.current!.totalDue,
                  comp.previous?.totalDue,
                  comp.deltas?.totalDue,
                  money: true,
                  last: false,
                ),
                _comparatifRow(
                  'Total payé',
                  comp.current!.totalPaid,
                  comp.previous?.totalPaid,
                  comp.deltas?.totalPaid,
                  money: true,
                  last: false,
                ),
                _comparatifRow(
                  'Encaissements',
                  comp.current!.totalEncaissement,
                  comp.previous?.totalEncaissement,
                  comp.deltas?.totalEncaissement,
                  money: true,
                  last: false,
                ),
                _comparatifRow(
                  'Dépenses',
                  comp.current!.totalDepenses,
                  comp.previous?.totalDepenses,
                  comp.deltas?.totalDepenses,
                  money: true,
                  last: false,
                ),
                _comparatifRow(
                  'Solde net',
                  comp.current!.soldeNet,
                  comp.previous?.soldeNet,
                  comp.deltas?.soldeNet,
                  money: true,
                  last: false,
                ),
                _comparatifRow(
                  'Taux recouvrement',
                  comp.current!.tauxRecouvrement,
                  comp.previous?.tauxRecouvrement,
                  comp.deltas?.tauxRecouvrement,
                  money: false,
                  last: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (proj != null) {
      out.add(const SizedBox(height: 14));
      out.add(
        FadeSlideIn(
          delay: const Duration(milliseconds: 40),
          child: HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _cardHeader(
                  title: 'Projection de trésorerie',
                  icon: Icons.trending_up,
                  iconColor: _kEmerald500,
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: _kpiGrid(<_KpiCard>[
                    _projCard('Solde actuel', _money(proj.soldeActuel),
                        _kBlue50, _kBlue700, _kBlue200),
                    _projCard(
                        'Flux net mensuel',
                        _money(proj.fluxNetMensuel),
                        proj.fluxNetMensuel >= 0 ? _kEmerald50 : _kRose50,
                        proj.fluxNetMensuel >= 0 ? _kEmerald700 : _kRose700,
                        proj.fluxNetMensuel >= 0 ? _kEmerald200 : _kRose200),
                    _projCard(
                        'Projection fin trimestre',
                        _money(proj.projectionFinTrimestre),
                        proj.projectionFinTrimestre >= 0
                            ? _kEmerald50
                            : _kRose50,
                        proj.projectionFinTrimestre >= 0
                            ? _kEmerald700
                            : _kRose700,
                        proj.projectionFinTrimestre >= 0
                            ? _kEmerald200
                            : _kRose200),
                    _projCard(
                        'Projection fin année',
                        _money(proj.projectionFinAnnee),
                        proj.projectionFinAnnee >= 0 ? _kEmerald50 : _kRose50,
                        proj.projectionFinAnnee >= 0
                            ? _kEmerald700
                            : _kRose700,
                        proj.projectionFinAnnee >= 0
                            ? _kEmerald200
                            : _kRose200),
                  ]),
                ),
                if (proj.risqueDeficit)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _kRose50,
                      border: Border(top: BorderSide(color: _kRose200)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Icon(Icons.warning_amber_rounded,
                            size: 18, color: _kRose600),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                "Risque de déficit détecté en fin d'année",
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kRose900,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                "Au rythme actuel, la trésorerie sera négative en "
                                "fin d'année scolaire. Des mesures correctives "
                                "sont recommandées (relance recouvrement, "
                                "réduction dépenses).",
                                style: TextStyle(
                                  fontSize: 11,
                                  height: 1.4,
                                  color: _kRose700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    out.add(const SizedBox(height: 14));
    out.add(
      FadeSlideIn(
        delay: const Duration(milliseconds: 80),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Comparatif par caisse',
                icon: Icons.monetization_on,
                iconColor: _kAmber500,
              ),
              if (_cashComp.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                  child: Center(
                    child: Text('Aucune caisse active.',
                        style: const TextStyle(
                            fontSize: 12.5, color: _kSlate400)),
                  ),
                )
              else
                ...List<Widget>.generate(_cashComp.length, (int i) {
                  return _cashCompRow(_cashComp[i], i == _cashComp.length - 1);
                }),
            ],
          ),
        ),
      ),
    );

    return out;
  }

  _KpiCard _projCard(String title, String value, Color bg, Color fg, Color border) {
    return _KpiCard(
      title: title,
      value: value,
      icon: Icons.trending_up,
      bg: bg,
      fg: fg,
      border: border,
    );
  }

  /// Ligne du comparatif N vs N-1 : label, Année N, N-1, Δ (couleurs web).
  Widget _comparatifRow(
    String label,
    double current,
    double? previous,
    double? delta, {
    required bool money,
    required bool last,
  }) {
    String fmt(double v) => money ? _money(v) : '${_pct(v)}%';
    String fmtDelta(double v) => money
        ? '${v >= 0 ? '+' : ''}${_money(v)}'
        : '${v >= 0 ? '+' : ''}${_pct(v)}%';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _kSlate900),
            ),
          ),
          // ⭐ 2026-12-14 — colonne montants bornée (Flexible + FittedBox
          //    sur chaque ligne) : N vs N-1 vs Δ côte à côte débordaient
          //    dès que de longs montants FCFA arrivaient (chevauchement).
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    fmt(current),
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    previous != null ? fmt(previous) : '—',
                    maxLines: 1,
                    style: const TextStyle(fontSize: 11, color: _kSlate600),
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    previous != null
                        ? fmtDelta(delta ?? 0)
                        : '—',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: previous == null
                          ? _kSlate400
                          : ((delta ?? 0) >= 0 ? _kEmerald700 : _kRose700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cashCompRow(FinanceReportsCashComp c, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              // ⭐ 2026-12-14 — code borné (Flexible+FittedBox) : un code
              //    de caisse long débordait avant le nom (Expanded).
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    c.code,
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: _kSlate500),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  c.name,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _badge(
                label: c.isOpen ? 'Ouverte' : 'Fermée',
                bg: c.isOpen ? _kSlate900 : Colors.white,
                fg: c.isOpen ? Colors.white : _kSlate700,
                border: c.isOpen ? _kSlate900 : _kSlate300,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              // ⭐ 2026-12-14 — montants bornés : « Solde : … » était NUE
              //    (non Flexible) et écrasait « Enc. : … » à droite.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Solde : ${_money(c.currentBalance)}',
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Enc. : ${_money(c.paymentTotal)}',
                  style: const TextStyle(
                      fontSize: 10.5, color: _kEmerald700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: <Widget>[
              Flexible(
                child: Text(
                  'Annulations : ${_money(c.reversalTotal)}',
                  style: const TextStyle(fontSize: 10.5, color: _kRose700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${c.transactionCount} transaction(s)',
                    maxLines: 1,
                    style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Grille 2×2 de cartes KPI (web : grid md:grid-cols-2 lg:grid-cols-4) ──
  Widget _kpiGrid(List<_KpiCard> cards) {
    return Column(
      children: <Widget>[
        for (int i = 0; i < cards.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            // ⭐ IntrinsicHeight : Row.stretch sous hauteur non bornée
            //    (SingleChildScrollView de l'onglet) force les cartes KPI à
            //    height = ∞ en release → page blanche. Ligne bornée à la
            //    carte la plus haute (hauteurs égales préservées).
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(child: cards[i]),
                  const SizedBox(width: 10),
                  if (i + 1 < cards.length)
                    Expanded(child: cards[i + 1])
                  else
                    const Expanded(child: SizedBox()),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ── En-tête de section (comme les cards web : bandeau slate-50) ──────────
  Widget _cardHeader({
    required String title,
    required IconData icon,
    required Color iconColor,
    String? subtitle,
    Color? subtitleColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSlate50,
        border: Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _kSlate800),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (subtitle != null && subtitle.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                  fontSize: 10.5,
                  color: subtitleColor ?? _kSlate500,
                  height: 1.3),
            ),
          ],
        ],
      ),
    );
  }

  Widget _badge({
    required String label,
    required Color bg,
    required Color fg,
    required Color border,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 9.5, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte KPI (web : KpiCard — pastille colorée, titre uppercase, valeur)
// ═══════════════════════════════════════════════════════════════════════════
class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
    required this.border,
    this.sub,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;
  final Color border;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: Icon(icon, size: 16, color: fg),
          ),
          const SizedBox(height: 10),
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              color: _kSlate500,
              letterSpacing: 1.1,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              color: _kSlate900,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (sub != null && sub!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              sub!,
              style: const TextStyle(fontSize: 10, color: _kSlate500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Champ de filtre (remplace les <input type="date"> et <select> web)
// ═══════════════════════════════════════════════════════════════════════════
class _PickerField extends StatelessWidget {
  const _PickerField({
    required this.hint,
    required this.value,
    required this.onTap,
  });

  final String hint;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool empty = value.isEmpty;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kSlate200),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                empty ? hint : value,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: empty ? FontWeight.w500 : FontWeight.w700,
                  color: empty ? _kSlate400 : _kSlate900,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 15, color: _kSlate400),
          ],
        ),
      ),
    );
  }
}

// ── Option de liste déroulante ──────────────────────────────────────────────
class OptionItem {
  const OptionItem({required this.value, required this.label});
  final String value;
  final String label;
}

class _OptionSheet extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.current,
    required this.options,
  });

  final String title;
  final String current;
  final List<OptionItem> options;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.filter_list, size: 17, color: _kBlue600),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: _kSlate100),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: <Widget>[
                    for (final OptionItem o in options)
                      InkWell(
                        onTap: () => Navigator.of(context).pop(o.value),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 13),
                          decoration: BoxDecoration(
                            color: o.value == current ? _kBlue50 : Colors.white,
                            border: Border(
                              bottom: BorderSide(color: _kSlate100, width: 1),
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  o.label,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: o.value == current
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: o.value == current
                                        ? _kBlue700
                                        : _kSlate700,
                                  ),
                                ),
                              ),
                              if (o.value == current)
                                const Icon(Icons.check,
                                    size: 16, color: _kBlue600),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet « Export comptable » — réplique du modal web (violet, 3
// options FEC / OHADA / CSV + astuce OHADA en pied de feuille).
// ═══════════════════════════════════════════════════════════════════════════
class _ComptaMenuSheet extends StatelessWidget {
  const _ComptaMenuSheet({required this.submitting, required this.onPick});

  final bool submitting;
  final Future<void> Function(String format) onPick;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: <Color>[_kViolet50, Colors.white],
                ),
                border: Border(bottom: BorderSide(color: _kSlate100)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _kViolet100,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.calculate,
                        size: 20, color: _kViolet700),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Export comptable',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Importable dans Sage, Ciel, EBP, QuickBooks, Pennylane, Odoo…',
                          style: TextStyle(
                              fontSize: 10.5, color: _kSlate500, height: 1.3),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                children: <Widget>[
                  _comptaOption(
                    context: context,
                    format: 'fec',
                    title: 'FEC (France)',
                    subtitle: "Fichier d'Écritures Comptables — 18 colonnes",
                    icon: Icons.description,
                    bg: _kViolet100,
                    fg: _kViolet700,
                  ),
                  const SizedBox(height: 4),
                  _comptaOption(
                    context: context,
                    format: 'ohada',
                    title: 'OHADA (Bénin)',
                    subtitle: 'CSV SYSCOHADA séparateur ; — Sage OHADA',
                    icon: Icons.table_chart,
                    bg: _kEmerald100,
                    fg: _kEmerald700,
                  ),
                  const SizedBox(height: 4),
                  _comptaOption(
                    context: context,
                    format: 'csv',
                    title: 'CSV universel',
                    subtitle: 'Mapping libre — QuickBooks, Xero, etc.',
                    icon: Icons.download,
                    bg: _kBlue100,
                    fg: _kBlue700,
                  ),
                ],
              ),
            ),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              color: _kSlate50,
              child: const Text(
                'Astuce : mappez vos catégories de dépenses sur les comptes '
                'OHADA (Onglet Dépenses → Catégories) pour un export précis.',
                style: TextStyle(
                    fontSize: 10.5, color: _kSlate500, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _comptaOption({
    required BuildContext context,
    required String format,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color bg,
    required Color fg,
  }) {
    return InkWell(
      onTap: submitting ? null : () => onPick(format),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 16, color: fg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _kSlate800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate500, height: 1.3),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: _kSlate400),
          ],
        ),
      ),
    );
  }
}

// ── Petit style de label partagé ────────────────────────────────────────────
const TextStyle _kLabelStyle = TextStyle(
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
  color: _kSlate900,
);

// ═══════════════════════════════════════════════════════════════════════════
// Sélecteur de date FR (remplace <input type="date"> du web) — calendrier
// mensuel compact, libellés français, sans package supplémentaire.
// ═══════════════════════════════════════════════════════════════════════════
class _FrenchCalendar extends StatefulWidget {
  const _FrenchCalendar({required this.initial});

  final DateTime initial;

  @override
  State<_FrenchCalendar> createState() => _FrenchCalendarState();
}

class _FrenchCalendarState extends State<_FrenchCalendar> {
  late DateTime _month = DateTime(widget.initial.year, widget.initial.month, 1);
  late int _selectedDay = widget.initial.day;

  static const List<String> _months = <String>[
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];

  void _shift(int months) {
    setState(() {
      _month = DateTime(_month.year, _month.month + months, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final int firstWeekday = _month.weekday - 1; // lundi = 0
    final int daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      '${_months[_month.month - 1]} ${_month.year}',
                      style: _kLabelStyle.copyWith(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => _shift(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                for (final String d
                    in const <String>['L', 'M', 'M', 'J', 'V', 'S', 'D'])
                  Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _kSlate500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.15,
              children: <Widget>[
                for (int i = 0; i < firstWeekday; i++) const SizedBox(),
                for (int day = 1; day <= daysInMonth; day++)
                  Center(
                    child: InkWell(
                      onTap: () => setState(() => _selectedDay = day),
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _selectedDay == day
                              ? HelmPalette.navySite
                              : Colors.transparent,
                        ),
                        child: Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _selectedDay == day
                                ? Colors.white
                                : _kSlate900,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Annuler'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GradientButton(
                    label: 'OK',
                    height: 44,
                    onPressed: () => Navigator.of(context)
                        .pop(DateTime(_month.year, _month.month, _selectedDay)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

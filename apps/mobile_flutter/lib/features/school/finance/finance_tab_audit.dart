// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Contrôle & Audit » — module Finances & Économat (mobile natif).
// Réplique de `FinanceAuditContent.tsx` (web, 900 lignes), 5 sous-onglets :
//   • Tableau de bord        → GET /finance/reports/missed-closures?days=30
//                              GET /finance/reports/top-accountants?days=30
//                              GET /finance/audit-logs?limit=50
//   • Anomalies              → GET /finance/anomalies?limit=100&academicYearId=…
//   • Transactions suspectes → GET /finance/reports/suspicious-transactions
//                              (?days=30&minAmount=100000)
//   • Écarts caisse          → GET /finance/reports/cash-mismatches
//   • Historique audit       → GET /finance/audit-logs?limit=200
// Les routes BFF web `/api/finance/*` sont des proxy purs vers NestJS : le
// mobile appelle le NestJS direct (préfixe `/api` déjà porté par la base Dio).
// Export : le rapport Excel du web (client-side XLSX) est répliqué en natif
// via finance_excel_exports.dart (synthèse ORION, anomalies, écarts caisse,
// transactions suspectes) ; les PDF jsPDF du web n'ont pas d'équivalent
// endpoint — seul l'Excel est proposé. Les tableaux larges deviennent des
// cartes empilées label/valeur.
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ── Formatage monétaire (identique au web : formatCurrency + « F CFA ») ────
final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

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
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue500 = Color(0xFF3B82F6);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue700 = HelmPalette.navy700;
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kEmerald200 = Color(0xFFA7F3D0);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose200 = Color(0xFFFECDD3);
const Color _kRose300 = Color(0xFFFDA4AF);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber500 = Color(0xFFF59E0B);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kAmber900 = Color(0xFF78350F);
const Color _kOrange50 = Color(0xFFFFF7ED);
const Color _kOrange900 = Color(0xFF7C2D12);
const Color _kRed600 = Color(0xFFDC2626);

// Libellés FR des maps du web.
const Map<String, String> _kMethodLabels = <String, String>{
  'CASH': 'Espèces',
  'MOBILE_MONEY': 'Mobile Money',
  'WIRE': 'Virement',
  'FEDAPAY': 'FedaPay',
  'BANK': 'Banque',
  'CHECK': 'Chèque',
};

const Map<String, String> _kAnomalyTypeLabels = <String, String>{
  'MULTIPLE_CANCELLATION': 'Annulations multiples',
  'ABNORMAL_TIME_TRANSACTION': 'Transaction à heure anormale',
  'CASH_MISMATCH': 'Écart de caisse',
  'FREQUENT_ADJUSTMENT': 'Ajustements fréquents',
  'SUSPICIOUS_PARTIAL_PAYMENT': 'Paiement partiel suspect',
  'MANUAL_OVERRIDE_EXCESS': 'Excès de modifications manuelles',
};

const Map<String, String> _kSeverityLabels = <String, String>{
  'HIGH': 'Élevée',
  'MEDIUM': 'Moyenne',
  'LOW': 'Faible',
  'CRITICAL': 'Critique',
};

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés — parse JSON tolérant (null-safe)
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

/// Anomalie détectée (web : getAnomalies).
class FinanceAuditAnomaly {
  const FinanceAuditAnomaly({
    required this.id,
    required this.type,
    required this.severity,
    required this.referenceId,
    required this.detectedAt,
    required this.resolved,
  });

  final String id;
  final String type;
  final String severity;
  final String referenceId;
  final String detectedAt;
  final bool resolved;

  String get typeLabel =>
      _kAnomalyTypeLabels[type] ?? (type.isEmpty ? '—' : type);

  String get severityLabel =>
      _kSeverityLabels[severity] ?? (severity.isEmpty ? '—' : severity);

  /// Web : String(a.referenceId).slice(0, 12) + '…'
  String get referenceLabel => referenceId.isEmpty
      ? '—'
      : (referenceId.length > 12 ? '${referenceId.substring(0, 12)}…' : referenceId);

  factory FinanceAuditAnomaly.fromJson(Map<String, dynamic> json) {
    return FinanceAuditAnomaly(
      id: _s(json['id']),
      type: _s(json['type']),
      severity: _s(json['severity']),
      referenceId: _s(json['referenceId']),
      detectedAt: _s(json['detectedAt']),
      resolved: _b(json['resolved']),
    );
  }
}

/// Transaction d'une liste suspecte (annulation / nocturne / montant élevé).
class FinanceAuditTx {
  const FinanceAuditTx({
    required this.id,
    required this.createdAt,
    required this.receiptNumber,
    required this.studentName,
    required this.cashierName,
    required this.amount,
    required this.paymentMethod,
  });

  final String id;
  final String createdAt;
  final String receiptNumber;
  final String studentName;
  final String cashierName;
  final double amount;
  final String paymentMethod;

  String get methodLabel => _kMethodLabels[paymentMethod] ??
      (paymentMethod.isEmpty ? '—' : paymentMethod);

  factory FinanceAuditTx.fromJson(Map<String, dynamic> json) {
    // Le web lit studentAccount?.student pour annulations/élevés, et
    // studentLastName/studentFirstName pour les nocturnes — on tolère les deux.
    final Map<String, dynamic> saStudent =
        _map(_map(json['studentAccount'])['student']);
    String student = '${_s(saStudent['lastName'])} ${_s(saStudent['firstName'])}'
        .trim();
    if (student.isEmpty) {
      student =
          '${_s(json['studentLastName'])} ${_s(json['studentFirstName'])}'.trim();
    }
    final Map<String, dynamic> cashier = _map(json['cashier']);
    String cashierName =
        '${_s(cashier['lastName'])} ${_s(cashier['firstName'])}'.trim();
    if (cashierName.isEmpty) {
      cashierName =
          '${_s(json['cashierLastName'])} ${_s(json['cashierFirstName'])}'.trim();
    }
    return FinanceAuditTx(
      id: _s(json['id']),
      createdAt: _s(json['createdAt']),
      receiptNumber: _s(json['receiptNumber'], '—'),
      studentName: student.isEmpty ? '—' : student,
      cashierName: cashierName.isEmpty ? '—' : cashierName,
      amount: _d(json['amount']),
      paymentMethod: _s(json['paymentMethod']),
    );
  }
}

/// Statistiques globales des transactions suspectes (web : suspicious.stats).
class FinanceAuditSuspiciousStats {
  const FinanceAuditSuspiciousStats({
    required this.reversalCount,
    required this.reversalTotal,
    required this.nocturnalCount,
    required this.highValueCount,
    required this.highValueTotal,
  });

  final int reversalCount;
  final double reversalTotal;
  final int nocturnalCount;
  final int highValueCount;
  final double highValueTotal;

  factory FinanceAuditSuspiciousStats.fromJson(Map<String, dynamic> json) {
    return FinanceAuditSuspiciousStats(
      reversalCount: _i(json['reversalCount']),
      reversalTotal: _d(json['reversalTotal']),
      nocturnalCount: _i(json['nocturnalCount']),
      highValueCount: _i(json['highValueCount']),
      highValueTotal: _d(json['highValueTotal']),
    );
  }
}

/// Réponse « transactions suspectes » (web : suspicious).
class FinanceAuditSuspicious {
  const FinanceAuditSuspicious({
    required this.reversals,
    required this.nocturnal,
    required this.highValue,
    required this.stats,
  });

  final List<FinanceAuditTx> reversals;
  final List<FinanceAuditTx> nocturnal;
  final List<FinanceAuditTx> highValue;
  final FinanceAuditSuspiciousStats stats;

  factory FinanceAuditSuspicious.fromJson(Map<String, dynamic> json) {
    return FinanceAuditSuspicious(
      reversals: _list(json['reversals'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceAuditTx.fromJson)
          .toList(),
      nocturnal: _list(json['nocturnal'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceAuditTx.fromJson)
          .toList(),
      highValue: _list(json['highValue'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceAuditTx.fromJson)
          .toList(),
      stats:
          FinanceAuditSuspiciousStats.fromJson(_map(json['stats'])),
    );
  }
}

/// Écart de caisse (web : cash-mismatches).
class FinanceAuditMismatch {
  const FinanceAuditMismatch({
    required this.id,
    required this.code,
    required this.name,
    required this.theoreticalBalance,
    required this.currentBalance,
    required this.ecart,
  });

  final String id;
  final String code;
  final String name;
  final double theoreticalBalance;
  final double currentBalance;
  final double ecart;

  double get absEcart => ecart.abs();
  bool get isCritical => absEcart > 1000;
  bool get isWarning => absEcart > 100 && !isCritical;

  factory FinanceAuditMismatch.fromJson(Map<String, dynamic> json) {
    return FinanceAuditMismatch(
      id: _s(json['id']),
      code: _s(json['code']),
      name: _s(json['name']),
      theoreticalBalance: _d(json['theoreticalBalance']),
      currentBalance: _d(json['currentBalance']),
      ecart: _d(json['ecart']),
    );
  }
}

/// Clôture manquée (regroupée par caisse côté affichage).
class FinanceAuditMissedClosure {
  const FinanceAuditMissedClosure({
    required this.cashRegisterId,
    required this.cashRegisterCode,
    required this.cashRegisterName,
  });

  final String cashRegisterId;
  final String cashRegisterCode;
  final String cashRegisterName;

  factory FinanceAuditMissedClosure.fromJson(Map<String, dynamic> json) {
    return FinanceAuditMissedClosure(
      cashRegisterId: _s(json['cashRegisterId']),
      cashRegisterCode: _s(json['cashRegisterCode']),
      cashRegisterName: _s(json['cashRegisterName']),
    );
  }
}

/// Stats de clôtures manquées (web : missedClosures.stats).
class FinanceAuditClosureStats {
  const FinanceAuditClosureStats({
    required this.totalExpected,
    required this.totalMissed,
    required this.totalDone,
    required this.missRate,
  });

  final int totalExpected;
  final int totalMissed;
  final int totalDone;
  final int missRate;

  factory FinanceAuditClosureStats.fromJson(Map<String, dynamic> json) {
    return FinanceAuditClosureStats(
      totalExpected: _i(json['totalExpected']),
      totalMissed: _i(json['totalMissed']),
      totalDone: _i(json['totalDone']),
      missRate: _i(json['missRate']),
    );
  }
}

/// Réponse « clôtures manquées » (web : missedClosures).
class FinanceAuditMissedClosures {
  const FinanceAuditMissedClosures({
    required this.missed,
    required this.stats,
  });

  final List<FinanceAuditMissedClosure> missed;
  final FinanceAuditClosureStats stats;

  factory FinanceAuditMissedClosures.fromJson(Map<String, dynamic> json) {
    return FinanceAuditMissedClosures(
      missed: _list(json['missed'])
          .whereType<Map<String, dynamic>>()
          .map(FinanceAuditMissedClosure.fromJson)
          .toList(),
      stats: FinanceAuditClosureStats.fromJson(_map(json['stats'])),
    );
  }
}

/// Comptable actif (web : top-accountants).
class FinanceAuditTopAccountant {
  const FinanceAuditTopAccountant({
    required this.lastName,
    required this.firstName,
    required this.role,
    required this.transactionCount,
    required this.paymentTotal,
  });

  final String lastName;
  final String firstName;
  final String role;
  final int transactionCount;
  final double paymentTotal;

  String get name {
    final String n = '$lastName $firstName'.trim();
    return n.isEmpty ? '—' : n;
  }

  factory FinanceAuditTopAccountant.fromJson(Map<String, dynamic> json) {
    return FinanceAuditTopAccountant(
      lastName: _s(json['lastName']),
      firstName: _s(json['firstName']),
      role: _s(json['role']),
      transactionCount: _i(json['transactionCount']),
      paymentTotal: _d(json['paymentTotal']),
    );
  }
}

/// Entrée du journal d'audit (web : audit-logs).
class FinanceAuditLog {
  const FinanceAuditLog({
    required this.id,
    required this.performedAt,
    required this.entityType,
    required this.action,
    required this.performerName,
    required this.entityId,
  });

  final String id;
  final String performedAt;
  final String entityType;
  final String action;
  final String performerName;
  final String entityId;

  /// Web : String(l.entityId).slice(0, 8) + '…'
  String get entityLabel => entityId.isEmpty
      ? '—'
      : (entityId.length > 8 ? '${entityId.substring(0, 8)}…' : entityId);

  factory FinanceAuditLog.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> performer = _map(json['performer']);
    String performerName =
        '${_s(performer['lastName'])} ${_s(performer['firstName'])}'.trim();
    if (performerName.isEmpty) performerName = '—';
    return FinanceAuditLog(
      id: _s(json['id']),
      performedAt: _s(json['performedAt']),
      entityType: _s(json['entityType']),
      action: _s(json['action']),
      performerName: performerName,
      entityId: _s(json['entityId']),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers que `students_repository.dart`
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  /// Anomalies (web : getAnomalies(100, academicYearId)).
  Future<List<FinanceAuditAnomaly>?> anomalies(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/anomalies',
      query: <String, dynamic>{
        'limit': '100',
        'academicYearId': academicYearId,
      },
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceAuditAnomaly.fromJson)
        .toList();
  }

  /// Transactions suspectes (web : getSuspiciousTransactions(id,
  /// {days: 30, minAmount: 100000})).
  Future<FinanceAuditSuspicious?> suspicious(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/suspicious-transactions',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'days': '30',
        'minAmount': '100000',
      },
    );
    return data == null ? null : FinanceAuditSuspicious.fromJson(data);
  }

  /// Écarts caisse (web : getCashMismatches).
  Future<List<FinanceAuditMismatch>?> cashMismatches(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/cash-mismatches',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceAuditMismatch.fromJson)
        .toList();
  }

  /// Clôtures manquées (web : getMissedClosures(id, 30)).
  Future<FinanceAuditMissedClosures?> missedClosures(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/missed-closures',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'days': '30',
      },
    );
    return data == null ? null : FinanceAuditMissedClosures.fromJson(data);
  }

  /// Top comptables (web : getTopAccountants(id, 30)).
  Future<List<FinanceAuditTopAccountant>?> topAccountants(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/top-accountants',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'days': '30',
      },
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceAuditTopAccountant.fromJson)
        .toList();
  }

  /// Journal d'audit (web : getAuditLogs(50 | 200)).
  Future<List<FinanceAuditLog>?> auditLogs(int limit) async {
    final dynamic data = await _getRaw(
      '/finance/audit-logs',
      query: <String, dynamic>{'limit': '$limit'},
    );
    if (data == null) return null;
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(FinanceAuditLog.fromJson)
        .toList();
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
class FinanceAuditTab extends ConsumerStatefulWidget {
  const FinanceAuditTab({super.key});

  @override
  ConsumerState<FinanceAuditTab> createState() => _FinanceAuditTabState();
}

class _FinanceAuditTabState extends ConsumerState<FinanceAuditTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  static const List<({String id, String label, IconData icon})> _kSubTabs =
      <({String id, String label, IconData icon})>[
    (id: 'dashboard', label: 'Tableau de bord', icon: Icons.insights),
    (id: 'anomalies', label: 'Anomalies', icon: Icons.warning_amber_rounded),
    (id: 'suspicious', label: 'Transactions suspectes', icon: Icons.visibility),
    (id: 'ecarts', label: 'Écarts caisse', icon: Icons.account_balance_wallet),
    (id: 'audit', label: 'Historique audit', icon: Icons.verified_user),
  ];

  String _subTab = 'dashboard';
  bool _loading = true;
  bool _error = false;
  String? _yearId;

  // Données par sous-onglet.
  List<FinanceAuditAnomaly> _anomalies = const <FinanceAuditAnomaly>[];
  FinanceAuditSuspicious? _suspicious;
  List<FinanceAuditMismatch> _mismatches = const <FinanceAuditMismatch>[];
  FinanceAuditMissedClosures? _missed;
  List<FinanceAuditTopAccountant> _topAccountants =
      const <FinanceAuditTopAccountant>[];
  List<FinanceAuditLog> _auditLogs = const <FinanceAuditLog>[];

  // Filtres locaux.
  String _anomalyFilter = 'all'; // all | unresolved | resolved
  String _logFilter = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ── Chargement initial (année + sous-onglet courant) ──────────────────────
  Future<void> _load() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    _yearId = yearId;
    await _loadSubTab();
  }

  // ── Chargement du sous-onglet courant (web : useEffect sur subTab) ────────
  Future<void> _loadSubTab() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    switch (_subTab) {
      case 'dashboard':
        // Comme le web : clôtures manquées + top comptables + derniers logs.
        // ⭐ 2026-12-12 — les 3 appels en PARALLÈLE (avant : 3 awaits
        //    séquentiels → le tableau de bord « met du temps à charger »).
        final (FinanceAuditMissedClosures? mc,
                List<FinanceAuditTopAccountant>? ta,
                List<FinanceAuditLog>? al) =
            await (
          _repo.missedClosures(_yearId ?? ''),
          _repo.topAccountants(_yearId ?? ''),
          _repo.auditLogs(50),
        ).wait;
        if (!mounted) return;
        setState(() {
          _missed = mc;
          _topAccountants = ta ?? const <FinanceAuditTopAccountant>[];
          _auditLogs = al ?? const <FinanceAuditLog>[];
          _loading = false;
          _error = mc == null && ta == null && al == null;
        });
        break;
      case 'anomalies':
        final List<FinanceAuditAnomaly>? a =
            await _repo.anomalies(_yearId ?? '');
        if (!mounted) return;
        setState(() {
          _anomalies = a ?? const <FinanceAuditAnomaly>[];
          _loading = false;
          _error = a == null;
        });
        break;
      case 'suspicious':
        final FinanceAuditSuspicious? s =
            await _repo.suspicious(_yearId ?? '');
        if (!mounted) return;
        setState(() {
          _suspicious = s;
          _loading = false;
          _error = s == null;
        });
        break;
      case 'ecarts':
        final List<FinanceAuditMismatch>? m =
            await _repo.cashMismatches(_yearId ?? '');
        if (!mounted) return;
        setState(() {
          _mismatches = m ?? const <FinanceAuditMismatch>[];
          _loading = false;
          _error = m == null;
        });
        break;
      case 'audit':
        final List<FinanceAuditLog>? l = await _repo.auditLogs(200);
        if (!mounted) return;
        setState(() {
          _auditLogs = l ?? const <FinanceAuditLog>[];
          _loading = false;
          _error = l == null;
        });
        break;
    }
  }

  void _switchTab(String id) {
    if (id == _subTab) return;
    setState(() => _subTab = id);
    _loadSubTab();
  }

  String _yearLabel() {
    final String? label =
        ref.read(authControllerProvider).tenant?.academicYearName;
    return (label == null || label.isEmpty) ? 'non sélectionnée' : label;
  }

  String _errorMsg() {
    switch (_subTab) {
      case 'anomalies':
        return 'Impossible de charger les anomalies.';
      case 'suspicious':
        return 'Impossible de charger les transactions suspectes.';
      case 'ecarts':
        return 'Impossible de charger les écarts de caisse.';
      case 'audit':
        return "Impossible de charger le journal d'audit.";
      default:
        return 'Impossible de charger le tableau de bord audit.';
    }
  }

  // ── Filtres locaux ────────────────────────────────────────────────────────
  List<FinanceAuditAnomaly> get _filteredAnomalies {
    if (_anomalyFilter == 'resolved') {
      return _anomalies
          .where((FinanceAuditAnomaly a) => a.resolved)
          .toList();
    }
    if (_anomalyFilter == 'unresolved') {
      return _anomalies
          .where((FinanceAuditAnomaly a) => !a.resolved)
          .toList();
    }
    return _anomalies;
  }

  List<FinanceAuditLog> get _filteredAuditLogs {
    final String q = _logFilter.trim().toLowerCase();
    if (q.isEmpty) return _auditLogs;
    return _auditLogs
        .where((FinanceAuditLog l) =>
            l.entityType.toLowerCase().contains(q) ||
            l.action.toLowerCase().contains(q) ||
            l.performerName.toLowerCase().contains(q))
        .toList();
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

  // ── En-tête (titre + année + export Excel, comme la toolbar web) ──────────
  Widget _buildHeader() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kAmber100,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kAmber200),
                ),
                child:
                    const Icon(Icons.verified_user, size: 20, color: _kAmber700),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Contrôle & Audit financier',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Alertes ORION, anomalies, transactions suspectes — '
                      'année ${_yearLabel()}',
                      style: const TextStyle(fontSize: 12, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _exportingExcel ? null : _exportAuditExcel,
                  icon: _exportingExcel
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _kAmber700))
                      : const Icon(Icons.grid_on_outlined,
                          size: 16, color: _kAmber700),
                  label: const Text(
                    'Exporter Excel',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kAmber700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _kAmber50,
                    side: const BorderSide(color: _kAmber200),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _exportingPdf ? null : _exportAuditPdf,
                  icon: _exportingPdf
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Color(0xFFB91C1C)))
                      : const Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: Color(0xFFB91C1C)),
                  label: const Text(
                    'Exporter PDF',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFEF2F2),
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Export Excel natif (miroir exportAuditReportToExcel web) ─────────────
  // Comme le web, l'export recharge TOUTES les données audit (anomalies,
  // suspectes, écarts, clôtures manquées) puis génère les 4 feuilles.
  bool _exportingExcel = false;
  bool _exportingPdf = false;

  Future<void> _exportAuditExcel() async {
    setState(() => _exportingExcel = true);
    await ExportService.runWithLoader(
        context, 'Génération du rapport Excel…', 'Enregistré dans Téléchargements.',
        () async {
      final String yearId = _yearId ?? '';
      // ⭐ 2026-12-12 — les 4 jeux de données en PARALLÈLE.
      final (List<FinanceAuditAnomaly>? anomalies,
              FinanceAuditSuspicious? suspicious,
              List<FinanceAuditMismatch>? mismatches,
              FinanceAuditMissedClosures? missed) =
          await (
        _repo.anomalies(yearId),
        _repo.suspicious(yearId),
        _repo.cashMismatches(yearId),
        _repo.missedClosures(yearId),
      ).wait;
      if (!mounted) return false;
      final List<FinanceAuditAnomaly> listAnomalies =
          anomalies ?? const <FinanceAuditAnomaly>[];
      final List<FinanceAuditMismatch> listMismatches =
          mismatches ?? const <FinanceAuditMismatch>[];
      final FinanceAuditSuspiciousStats stats = suspicious?.stats ??
          const FinanceAuditSuspiciousStats(
            reversalCount: 0,
            reversalTotal: 0,
            nocturnalCount: 0,
            highValueCount: 0,
            highValueTotal: 0,
          );
      final FinanceAuditClosureStats closureStats = missed?.stats ??
          const FinanceAuditClosureStats(
            totalExpected: 0,
            totalMissed: 0,
            totalDone: 0,
            missRate: 0,
          );
      return FinanceExcelExports.auditReport(
        yearLabel: _yearLabel(),
        anomalyCount: listAnomalies.length,
        unresolvedAnomalies: listAnomalies
            .where((FinanceAuditAnomaly a) => !a.resolved)
            .length,
        reversalCount: stats.reversalCount,
        reversalTotal: stats.reversalTotal,
        nocturnalCount: stats.nocturnalCount,
        highValueCount: stats.highValueCount,
        highValueTotal: stats.highValueTotal,
        mismatchCount: listMismatches
            .where((FinanceAuditMismatch m) => m.absEcart > 100)
            .length,
        missedRate: closureStats.missRate,
        missedCount: closureStats.totalMissed,
        anomalies: listAnomalies
            .map((FinanceAuditAnomaly a) => (
                  type: a.typeLabel,
                  severite: a.severityLabel,
                  reference: a.referenceLabel,
                  detecteeLe: _frDate(a.detectedAt),
                  resolu: a.resolved ? 'Oui' : 'Non',
                ))
            .toList(),
        mismatches: listMismatches
            .map((FinanceAuditMismatch m) => (
                  code: m.code.isEmpty ? '—' : m.code,
                  caisse: m.name.isEmpty ? '—' : m.name,
                  theorique: m.theoreticalBalance,
                  declare: m.currentBalance,
                  ecart: m.ecart,
                  statut: m.isCritical
                      ? 'Critique'
                      : (m.isWarning ? 'À vérifier' : 'OK'),
                ))
            .toList(),
        suspicious: <(DateTime?, String, String, num, String, String, String)>[
          ...(suspicious?.reversals ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Annulation')),
          ...(suspicious?.nocturnal ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Nocturne (21h–6h)')),
          ...(suspicious?.highValue ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Montant élevé')),
        ]
            .map(((DateTime?, String, String, num, String, String, String) t) => (
                  date: t.$1,
                  receipt: t.$2,
                  student: t.$3,
                  amount: t.$4,
                  method: t.$5,
                  cashier: t.$6,
                  categorie: t.$7,
                ))
            .toList(),
      );
    });
    if (mounted) setState(() => _exportingExcel = false);
  }

  // ── Export PDF natif (miroir exportAuditReportToPdf web) ──────────────────
  // Comme l'Excel, l'export recharge TOUTES les données audit puis génère
  // les 4 sections PDF (synthèse, anomalies, écarts caisse, suspectes).
  Future<void> _exportAuditPdf() async {
    setState(() => _exportingPdf = true);
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      final String yearId = _yearId ?? '';
      // ⭐ 2026-12-12 — les 4 jeux de données en PARALLÈLE.
      final (List<FinanceAuditAnomaly>? anomalies,
              FinanceAuditSuspicious? suspicious,
              List<FinanceAuditMismatch>? mismatches,
              FinanceAuditMissedClosures? missed) =
          await (
        _repo.anomalies(yearId),
        _repo.suspicious(yearId),
        _repo.cashMismatches(yearId),
        _repo.missedClosures(yearId),
      ).wait;
      if (!mounted) return false;
      final List<FinanceAuditAnomaly> listAnomalies =
          anomalies ?? const <FinanceAuditAnomaly>[];
      final List<FinanceAuditMismatch> listMismatches =
          mismatches ?? const <FinanceAuditMismatch>[];
      final FinanceAuditSuspiciousStats stats = suspicious?.stats ??
          const FinanceAuditSuspiciousStats(
            reversalCount: 0,
            reversalTotal: 0,
            nocturnalCount: 0,
            highValueCount: 0,
            highValueTotal: 0,
          );
      final FinanceAuditClosureStats closureStats = missed?.stats ??
          const FinanceAuditClosureStats(
            totalExpected: 0,
            totalMissed: 0,
            totalDone: 0,
            missRate: 0,
          );
      return FinancePdfExports.auditReport(
        yearLabel: _yearLabel(),
        anomalyCount: listAnomalies.length,
        unresolvedAnomalies: listAnomalies
            .where((FinanceAuditAnomaly a) => !a.resolved)
            .length,
        reversalCount: stats.reversalCount,
        reversalTotal: stats.reversalTotal,
        nocturnalCount: stats.nocturnalCount,
        highValueCount: stats.highValueCount,
        highValueTotal: stats.highValueTotal,
        mismatchCount: listMismatches
            .where((FinanceAuditMismatch m) => m.absEcart > 100)
            .length,
        missedRate: closureStats.missRate,
        missedCount: closureStats.totalMissed,
        anomalies: listAnomalies
            .map((FinanceAuditAnomaly a) => (
                  type: a.typeLabel,
                  severite: a.severityLabel,
                  reference: a.referenceLabel,
                  detecteeLe: _frDate(a.detectedAt),
                  resolu: a.resolved ? 'Oui' : 'Non',
                ))
            .toList(),
        mismatches: listMismatches
            .map((FinanceAuditMismatch m) => (
                  code: m.code.isEmpty ? '—' : m.code,
                  caisse: m.name.isEmpty ? '—' : m.name,
                  theorique: m.theoreticalBalance,
                  declare: m.currentBalance,
                  ecart: m.ecart,
                  statut: m.isCritical
                      ? 'Critique'
                      : (m.isWarning ? 'À vérifier' : 'OK'),
                ))
            .toList(),
        suspicious: <(DateTime?, String, String, num, String, String, String)>[
          ...(suspicious?.reversals ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Annulation')),
          ...(suspicious?.nocturnal ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Nocturne (21h–6h)')),
          ...(suspicious?.highValue ?? const <FinanceAuditTx>[])
              .map((FinanceAuditTx t) => (
                  DateTime.tryParse(t.createdAt), t.receiptNumber,
                  t.studentName, t.amount, t.methodLabel, t.cashierName,
                  'Montant élevé')),
        ]
            .map(((DateTime?, String, String, num, String, String, String) t) => (
                  date: t.$1,
                  receipt: t.$2,
                  student: t.$3,
                  amount: t.$4,
                  method: t.$5,
                  cashier: t.$6,
                  categorie: t.$7,
                ))
            .toList(),
      );
    });
    if (mounted) setState(() => _exportingPdf = false);
  }

  static String _frDate(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso.isEmpty ? '—' : iso;
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  // ── Sous-onglets (chips horizontales scrollables — accent ambre du web) ──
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
            color: active ? _kAmber600 : Colors.white,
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
                    color: active ? _kAmber600 : _kSlate200,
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

  List<Widget> _content() {
    switch (_subTab) {
      case 'dashboard':
        return _dashboardContent();
      case 'anomalies':
        return _anomaliesContent();
      case 'suspicious':
        return _suspiciousContent();
      case 'ecarts':
        return _ecartsContent();
      default:
        return _auditContent();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 1. Tableau de bord (bannière ORION + KPIs + suspectes + top comptables)
  // ═════════════════════════════════════════════════════════════════════════
  FinanceAuditSuspiciousStats get _susStats =>
      _suspicious?.stats ??
      const FinanceAuditSuspiciousStats(
        reversalCount: 0,
        reversalTotal: 0,
        nocturnalCount: 0,
        highValueCount: 0,
        highValueTotal: 0,
      );

  List<Widget> _dashboardContent() {
    final int unresolvedCount =
        _anomalies.where((FinanceAuditAnomaly a) => !a.resolved).length;
    final int mismatchCritical = _mismatches
        .where((FinanceAuditMismatch m) => m.absEcart > 1000)
        .length;
    final FinanceAuditClosureStats stats =
        _missed?.stats ??
        const FinanceAuditClosureStats(
            totalExpected: 0, totalMissed: 0, totalDone: 0, missRate: 0);
    final List<FinanceAuditMissedClosure> missed =
        _missed?.missed ?? const <FinanceAuditMissedClosure>[];

    return <Widget>[
      // ── Bannière ORION ──
      FadeSlideIn(
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[_kAmber50, _kOrange50],
            ),
            border: Border.all(color: _kAmber200),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: _kAmber100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.verified_user,
                    size: 20, color: _kAmber700),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'ORION — Audit financier',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: _kAmber900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Synthèse des alertes des 30 derniers jours. Les '
                      'indicateurs ci-dessous sont calculés automatiquement à '
                      'partir des transactions, clôtures et écarts caisse.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: _kOrange900,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      // ── KPIs principaux ──
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: _kpiGrid(<_KpiCard>[
          _KpiCard(
            title: 'Anomalies non résolues',
            value: '$unresolvedCount',
            icon: Icons.warning_amber_rounded,
            bg: unresolvedCount > 0 ? _kRose50 : _kEmerald50,
            fg: unresolvedCount > 0 ? _kRose600 : _kEmerald600,
            border: unresolvedCount > 0 ? _kRose200 : _kEmerald200,
            sub: 'sur ${_anomalies.length} total',
            alert: unresolvedCount > 0,
          ),
          _KpiCard(
            title: 'Annulations (30j)',
            value: '${_susStats.reversalCount}',
            icon: Icons.trending_down,
            bg: _susStats.reversalCount > 5 ? _kRose50 : _kAmber50,
            fg: _susStats.reversalCount > 5 ? _kRose600 : _kAmber600,
            border: _susStats.reversalCount > 5 ? _kRose200 : _kAmber200,
            sub: '${_money(_susStats.reversalTotal)} FCFA',
          ),
          _KpiCard(
            title: 'Écarts caisse critiques',
            value: '$mismatchCritical',
            icon: Icons.account_balance_wallet,
            bg: mismatchCritical > 0 ? _kRose50 : _kEmerald50,
            fg: mismatchCritical > 0 ? _kRose600 : _kEmerald600,
            border: mismatchCritical > 0 ? _kRose200 : _kEmerald200,
            sub: mismatchCritical > 0
                ? 'vérification requise'
                : 'aucun écart > 1000 FCFA',
            alert: mismatchCritical > 0,
          ),
          _KpiCard(
            title: 'Taux clôtures manquées',
            value: '${stats.missRate}%',
            icon: Icons.schedule,
            bg: stats.missRate > 20
                ? _kRose50
                : (stats.missRate > 5 ? _kAmber50 : _kEmerald50),
            fg: stats.missRate > 20
                ? _kRose600
                : (stats.missRate > 5 ? _kAmber600 : _kEmerald600),
            border: stats.missRate > 20
                ? _kRose200
                : (stats.missRate > 5 ? _kAmber200 : _kEmerald200),
            sub: '${stats.totalMissed} manquantes',
            alert: stats.missRate > 20,
          ),
        ]),
      ),
      const SizedBox(height: 14),
      // ── Transactions suspectes (30j) ──
      FadeSlideIn(
        delay: const Duration(milliseconds: 80),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Transactions suspectes (30j)',
                icon: Icons.visibility,
                iconColor: _kRose600,
              ),
              _suspRow(
                'Annulations',
                '${_money(_susStats.reversalTotal)} FCFA',
                '${_susStats.reversalCount}',
                alert: _susStats.reversalCount > 5,
                last: false,
              ),
              _suspRow(
                'Transactions nocturnes',
                'entre 21h et 6h',
                '${_susStats.nocturnalCount}',
                alert: _susStats.nocturnalCount > 3,
                last: false,
              ),
              _suspRow(
                'Montants élevés (≥100k FCFA)',
                '${_money(_susStats.highValueTotal)} FCFA',
                '${_susStats.highValueCount}',
                alert: false,
                last: true,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      // ── Top 5 comptables actifs ──
      FadeSlideIn(
        delay: const Duration(milliseconds: 120),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Top 5 comptables actifs (30j)',
                icon: Icons.groups,
                iconColor: _kBlue500,
              ),
              if (_topAccountants.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                  child: Center(
                    child: Text(
                      'Aucune activité.',
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else
                ...List<Widget>.generate(
                  _topAccountants.length > 5 ? 5 : _topAccountants.length,
                  (int i) =>
                      _accountantRow(_topAccountants[i], i, i == 4 || i == _topAccountants.length - 1),
                ),
            ],
          ),
        ),
      ),
      // ── Clôtures manquées (résumé) ──
      if (missed.isNotEmpty) ...<Widget>[
        const SizedBox(height: 14),
        FadeSlideIn(
          delay: const Duration(milliseconds: 160),
          child: HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _cardHeader(
                  title: 'Clôtures manquées — 30 derniers jours',
                  icon: Icons.schedule,
                  iconColor: _kAmber500,
                  trailing: _badge(
                    label: '${stats.missRate}% du temps',
                    bg: stats.missRate > 20 ? _kRed600 : Colors.white,
                    fg: stats.missRate > 20 ? Colors.white : _kSlate700,
                    border: stats.missRate > 20 ? _kRed600 : _kSlate300,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${stats.totalMissed} clôture(s) manquées sur '
                        '${stats.totalExpected} attendues. Les caisses '
                        "suivantes n'ont pas été clôturées chaque jour ouvré :",
                        style: const TextStyle(
                            fontSize: 12, height: 1.4, color: _kSlate600),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          for (final MapEntry<String, int> e
                              in _groupMissed(missed).entries)
                            _badge(
                              label:
                                  '${_missedLabel(missed, e.key)} : ${e.value} jour(s)',
                              bg: _kAmber50,
                              fg: _kAmber800,
                              border: _kAmber200,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  /// Regroupement des clôtures manquées par caisse (comme le web :
  /// Array.from(new Set(...)) + comptage), en conservant l'ordre d'arrivée.
  Map<String, int> _groupMissed(List<FinanceAuditMissedClosure> missed) {
    final Map<String, int> counts = <String, int>{};
    for (final FinanceAuditMissedClosure m in missed) {
      counts[m.cashRegisterId] = (counts[m.cashRegisterId] ?? 0) + 1;
    }
    return counts;
  }

  String _missedLabel(List<FinanceAuditMissedClosure> missed, String regId) {
    for (final FinanceAuditMissedClosure m in missed) {
      if (m.cashRegisterId == regId) {
        return '${m.cashRegisterCode} — ${m.cashRegisterName}';
      }
    }
    return regId;
  }

  Widget _suspRow(String label, String detail, String value,
      {required bool alert, required bool last}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate700),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⭐ 2026-12-12 — badge borné (Flexible) : valeur longues ne
          //    débordent plus (« Audit Control chevauche »).
          Flexible(
            child: _badge(
              label: value,
              bg: alert ? _kRed600 : _kSlate50,
              fg: alert ? Colors.white : _kSlate700,
              border: alert ? _kRed600 : _kSlate200,
            ),
          ),
        ],
      ),
    );
  }

  Widget _accountantRow(FinanceAuditTopAccountant a, int index, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _kSlate200,
              shape: BoxShape.circle,
            ),
            child: Text(
              '${index + 1}',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: _kSlate700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.name,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  a.role.isEmpty ? '—' : a.role,
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⭐ 2026-12-12 — Flexible + FittedBox : la colonne montant du
          //    « Top 5 comptables actifs » n'était PAS bornée → overflow
          //    horizontal (bandes jaunes / « chevauchement » rapporté).
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  '${a.transactionCount} tx',
                  maxLines: 1,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate700),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _money(a.paymentTotal),
                    maxLines: 1,
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _kEmerald700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. Anomalies
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _anomaliesContent() {
    final int unresolved =
        _anomalies.where((FinanceAuditAnomaly a) => !a.resolved).length;
    final int resolved =
        _anomalies.where((FinanceAuditAnomaly a) => a.resolved).length;
    final List<FinanceAuditAnomaly> filtered = _filteredAnomalies;

    return <Widget>[
      FadeSlideIn(
        child: Row(
          children: <Widget>[
            Text('Filtrer :',
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600, color: _kSlate600)),
            const SizedBox(width: 8),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    _filterChip('all', 'Toutes (${_anomalies.length})'),
                    _filterChip('unresolved', 'Non résolues ($unresolved)'),
                    _filterChip('resolved', 'Résolues ($resolved)'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (filtered.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
                  child: Center(
                    child: Text(
                      'Aucune anomalie détectée.',
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else
                ...List<Widget>.generate(filtered.length, (int i) {
                  return _anomalyRow(filtered[i], i == filtered.length - 1);
                }),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _filterChip(String value, String label) {
    final bool active = _anomalyFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: active ? _kSlate900 : Colors.white,
        borderRadius: BorderRadius.circular(17),
        child: InkWell(
          onTap: () => setState(() => _anomalyFilter = value),
          borderRadius: BorderRadius.circular(17),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: active ? _kSlate900 : _kSlate200),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? Colors.white : _kSlate700,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _anomalyRow(FinanceAuditAnomaly a, bool last) {
    final bool severe = a.severity == 'HIGH' || a.severity == 'CRITICAL';
    final bool medium = a.severity == 'MEDIUM';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.typeLabel,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                ),
                const SizedBox(height: 4),
                Text(
                  'Réf. ${a.referenceLabel} · ${_fmtDateTime(a.detectedAt)}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              _badge(
                label: a.severityLabel,
                bg: severe ? _kRed600 : (medium ? _kSlate900 : Colors.white),
                fg: severe || medium ? Colors.white : _kSlate700,
                border: severe ? _kRed600 : (medium ? _kSlate900 : _kSlate300),
              ),
              const SizedBox(height: 5),
              _badge(
                label: a.resolved ? 'Résolu' : 'Non résolu',
                bg: a.resolved ? _kSlate900 : _kRed600,
                fg: Colors.white,
                border: a.resolved ? _kSlate900 : _kRed600,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 3. Transactions suspectes
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _suspiciousContent() {
    final FinanceAuditSuspicious? s = _suspicious;
    final List<FinanceAuditTx> rev = s?.reversals ?? const <FinanceAuditTx>[];
    final List<FinanceAuditTx> noc = s?.nocturnal ?? const <FinanceAuditTx>[];
    final List<FinanceAuditTx> hv = s?.highValue ?? const <FinanceAuditTx>[];
    final double revTotal =
        rev.fold<double>(0, (double acc, FinanceAuditTx r) => acc + r.amount);
    final double hvTotal =
        hv.fold<double>(0, (double acc, FinanceAuditTx r) => acc + r.amount);

    return <Widget>[
      FadeSlideIn(
        child: _kpiGrid(<_KpiCard>[
          _KpiCard(
            title: 'Annulations',
            value: '${rev.length}',
            icon: Icons.trending_down,
            bg: _kRose50,
            fg: _kRose600,
            border: _kRose200,
            sub: _money(revTotal),
          ),
          _KpiCard(
            title: 'Nocturnes (21h-6h)',
            value: '${noc.length}',
            icon: Icons.schedule,
            bg: _kAmber50,
            fg: _kAmber600,
            border: _kAmber200,
          ),
          _KpiCard(
            title: 'Montants élevés',
            value: '${hv.length}',
            icon: Icons.trending_up,
            bg: _kBlue50,
            fg: _kBlue600,
            border: _kBlue200,
            sub: _money(hvTotal),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: _txSection(
          title: 'Annulations récentes (30 jours)',
          icon: Icons.trending_down,
          headerBg: _kRose50,
          txs: rev,
          amountColor: _kRose700,
          showMethod: true,
          negative: true,
          emptyText: 'Aucune annulation.',
        ),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 80),
        child: _txSection(
          title: 'Transactions nocturnes (21h - 6h)',
          icon: Icons.schedule,
          headerBg: _kAmber50,
          txs: noc,
          amountColor: _kAmber700,
          showMethod: false,
          negative: false,
          emptyText: 'Aucune transaction nocturne.',
        ),
      ),
      const SizedBox(height: 14),
      FadeSlideIn(
        delay: const Duration(milliseconds: 120),
        child: _txSection(
          title: 'Transactions à montant élevé (≥ 100 000 FCFA)',
          icon: Icons.trending_up,
          headerBg: _kBlue50,
          txs: hv,
          amountColor: _kBlue700,
          showMethod: false,
          negative: false,
          emptyText: 'Aucune transaction élevée.',
        ),
      ),
    ];
  }

  /// Section de transactions (le web tronque chaque liste à 20 lignes).
  Widget _txSection({
    required String title,
    required IconData icon,
    required Color headerBg,
    required List<FinanceAuditTx> txs,
    required Color amountColor,
    required bool showMethod,
    required bool negative,
    required String emptyText,
  }) {
    final int limit = txs.length > 20 ? 20 : txs.length;
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: headerBg,
              border: Border(bottom: BorderSide(color: _kSlate100, width: 1)),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 15, color: amountColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate800),
                  ),
                ),
              ],
            ),
          ),
          if (txs.isEmpty)
            Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Center(
                child: Text(emptyText,
                    style: const TextStyle(
                        fontSize: 12.5, color: _kSlate400)),
              ),
            )
          else
            ...List<Widget>.generate(limit, (int i) {
              return _txRow(txs[i], amountColor, showMethod, negative,
                  i == limit - 1);
            }),
        ],
      ),
    );
  }

  Widget _txRow(FinanceAuditTx tx, Color amountColor, bool showMethod,
      bool negative, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  tx.studentName,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '${_fmtDateTime(tx.createdAt)} · ${tx.cashierName}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  'Reçu ${tx.receiptNumber}',
                  style: const TextStyle(fontSize: 10, color: _kSlate600),
                  overflow: TextOverflow.ellipsis,
                ),
                if (showMethod && tx.paymentMethod.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  _badge(
                    label: tx.methodLabel,
                    bg: Colors.white,
                    fg: _kSlate700,
                    border: _kSlate300,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⭐ 2026-12-12 — montant borné (Flexible + FittedBox).
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${negative ? '-' : ''}${_money(tx.amount)}',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  color: amountColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 4. Écarts caisse
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _ecartsContent() {
    return <Widget>[
      FadeSlideIn(
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _cardHeader(
                title: 'Comparaison solde théorique vs solde déclaré',
                icon: Icons.account_balance_wallet,
                iconColor: _kBlue500,
                subtitle:
                    "Solde théorique = solde d'ouverture + Σ(paiements) - "
                    'Σ(annulations). Un écart > 1 000 FCFA est considéré '
                    'comme critique.',
              ),
              if (_mismatches.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
                  child: Center(
                    child: Text(
                      'Aucune caisse active.',
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else
                ...List<Widget>.generate(_mismatches.length, (int i) {
                  return _mismatchRow(_mismatches[i],
                      i == _mismatches.length - 1);
                }),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _mismatchRow(FinanceAuditMismatch m, bool last) {
    final Color? rowBg =
        m.isCritical ? _kRose50 : (m.isWarning ? _kAmber50 : null);
    final Color ecartColor = m.isCritical
        ? _kRose700
        : (m.isWarning ? _kAmber700 : _kEmerald700);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: rowBg,
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${m.code.isEmpty ? '' : '${m.code} '}${m.name}',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  'Théorique : ${_money(m.theoreticalBalance)} · '
                  'Déclaré : ${_money(m.currentBalance)}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⭐ 2026-12-12 — colonne écart bornée (Flexible+FittedBox).
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _money(m.ecart),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: ecartColor,
                    ),
                  ),
                ),
              const SizedBox(height: 5),
              _badge(
                label: m.isCritical
                    ? 'CRITIQUE'
                    : (m.isWarning ? 'À vérifier' : 'OK'),
                bg: m.isCritical
                    ? _kRed600
                    : (m.isWarning ? _kSlate900 : Colors.white),
                fg: m.isCritical || m.isWarning
                    ? Colors.white
                    : _kSlate700,
                border: m.isCritical
                    ? _kRed600
                    : (m.isWarning ? _kSlate900 : _kSlate300),
              ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 5. Historique audit
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _auditContent() {
    final List<FinanceAuditLog> filtered = _filteredAuditLogs;
    final int limit = filtered.length > 100 ? 100 : filtered.length;
    return <Widget>[
      FadeSlideIn(
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) => setState(() => _logFilter = v),
                decoration: InputDecoration(
                  hintText:
                      'Rechercher (entité, action, utilisateur)…',
                  prefixIcon:
                      const Icon(Icons.search, size: 20, color: _kSlate400),
                  filled: true,
                  fillColor: HelmPalette.cloud,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: HelmPalette.navySite.withValues(alpha: 0.15),
                    ),
                  ),
                  focusedBorder: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                    borderSide: BorderSide(color: _kBlue600),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${filtered.length} entrée(s)',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _kSlate500),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      FadeSlideIn(
        delay: const Duration(milliseconds: 40),
        child: HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (filtered.isEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
                  child: Center(
                    child: Text(
                      "Aucune entrée d'audit.",
                      style: const TextStyle(
                          fontSize: 12.5, color: _kSlate400),
                    ),
                  ),
                )
              else ...<Widget>[
                ...List<Widget>.generate(limit, (int i) {
                  return _auditLogRow(filtered[i], i == limit - 1);
                }),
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

  Widget _auditLogRow(FinanceAuditLog l, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  l.entityType.isEmpty ? '—' : l.entityType,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '${_fmtDateTime(l.performedAt)} · ${l.performerName}',
                  style: const TextStyle(fontSize: 10.5, color: _kSlate700),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  'Réf. ${l.entityLabel}',
                  style: const TextStyle(fontSize: 10, color: _kSlate500),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // ⭐ 2026-12-12 — badge borné (Flexible).
          Flexible(
            child: _badge(
              label: l.action.isEmpty ? '—' : l.action,
              bg: Colors.white,
              fg: _kSlate700,
              border: _kSlate300,
            ),
          ),
        ],
      ),
    );
  }

  // ── Utilitaires UI partagés ───────────────────────────────────────────────

  /// Grille 2×2 de cartes KPI (web : grid md:grid-cols-2 lg:grid-cols-4).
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

  Widget _cardHeader({
    required String title,
    required IconData icon,
    required Color iconColor,
    String? subtitle,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _kSlate50,
        border: Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 15, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _kSlate800),
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                        fontSize: 10.5,
                        color: _kSlate500,
                        height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...<Widget>[const SizedBox(width: 8), trailing],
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

  /// Date + heure longue FR (web : toLocaleString fr-FR) sans dépendance de
  /// locale iOS/Android.
  String _fmtDateTime(String raw) {
    final DateTime? d = DateTime.tryParse(raw);
    if (d == null) return raw.isEmpty ? '—' : raw;
    final String hh = d.hour.toString().padLeft(2, '0');
    final String mm = d.minute.toString().padLeft(2, '0');
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year} à ${hh}h$mm';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte KPI (web : KpiCard) — avec bandeau « Alerte » optionnel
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
    this.alert = false,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;
  final Color border;
  final String? sub;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: alert ? _kRose300 : border),
        boxShadow: alert
            ? <BoxShadow>[
                BoxShadow(
                  color: _kRose300.withValues(alpha: 0.25),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ]
            : HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
              if (alert)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kRed600,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: const Text(
                    'Alerte',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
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
            maxLines: 2,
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

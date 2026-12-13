// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Bilan des encaissements » — module Finances & Économat (mobile).
// Réplique 1:1 de `CollectionSummaryContent.tsx` (web, route
// /app/finance/collection-summary) : TROIS sous-onglets :
//   • « Bilan des encaissements » — un élève par ligne (détail complet +
//     mode ÉDITION des montants payés pour réaligner l'année écoulée) ;
//   • « Récapitulatif » — une classe par ligne avec totaux ;
//   • « Reçu par le fondateur » — élèves marqués paiement direct fondateur
//     (couronne ambre, bouton « Marquer soldé »).
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET  /finance/collection-summary?academicYearId=&levelId=&classId=
//         &excludePromoterCaisse=&page=&limit=
//         → { installments[], students[], recap[], studentsTotal,
//            studentsTotalPages }
//  • POST /finance/collection-summary/update-student
//         { studentId, academicYearId, inscriptionPaid, reinscriptionPaid,
//           arrearPaid, tuitionInstallments }   (mode édition)
//  • GET  /finance/promoter-eligibility?academicYearId=
//  • POST /finance/promoter-eligibility/:id/settle   (marquer soldé)
//  • GET  /finance/collection-summary/import/template?academicYearId=
//  • POST /finance/collection-summary/import/preview { fileDataUrl }
//  • POST /finance/collection-summary/import/run       { fileDataUrl }
//         ⭐ 2026-12-11 — IMPORT BILAN (miroir ImportBilanModal web) :
//         formats POINT (1 feuille/classe) & SIMPLE (plat), matching flou
//         des élèves, aperçu puis création d'une FinanceTransaction par
//         élève valide (allocation FIFO sur les breakdowns).
//  • GET  /school-levels + /classes?academicYearId=  (filtres)
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../students/students_widgets.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_kNum.format(v ?? 0)} F CFA';

const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue700 = HelmPalette.navy700;
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kRed600 = Color(0xFFE11D48);
const Color _kRed700 = Color(0xFFB91C1C);
const Color _kGreen600 = Color(0xFF16A34A);
const Color _kGreen700 = Color(0xFF15803D);
const Color _kGreen100 = Color(0xFFDCFCE7);
const Color _kGreen200 = Color(0xFFBBF7D0);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber300 = Color(0xFFFCD34D);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber500 = Color(0xFFF59E0B);
const Color _kAmberGrad1 = Color(0xFFF59E0B); // from-amber-500
const Color _kAmberGrad2 = Color(0xFFD97706); // to-amber-600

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

class _CSLevel {
  const _CSLevel({required this.id, required this.label, required this.code});

  final String id;
  final String label;
  final String code;

  factory _CSLevel.fromJson(Map<String, dynamic> json) => _CSLevel(
        id: _s(json['id']),
        label: _s(json['label'] ?? json['code'] ?? json['name']),
        code: _s(json['code']),
      );
}

class _CSClass {
  const _CSClass({required this.id, required this.name, required this.levelCode});

  final String id;
  final String name;
  final String levelCode;

  factory _CSClass.fromJson(Map<String, dynamic> json) {
    final dynamic sl = json['schoolLevel'];
    return _CSClass(
      id: _s(json['id']),
      name: _s(json['name']),
      levelCode: sl is Map ? _s(sl['code']) : '',
    );
  }
}

/// Tranche de scolarité (P1..Pn) — libellé = clé de tuitionInstallments.
class _Installment {
  const _Installment({required this.id, required this.label});

  final String id;
  final String label;

  factory _Installment.fromJson(Map<String, dynamic> json) => _Installment(
        id: _s(json['id']),
        label: _s(json['label']),
      );
}

/// Ligne élève du bilan détaillé (StudentPaymentRow web).
class _SummaryStudent {
  const _SummaryStudent({
    required this.studentId,
    required this.studentName,
    required this.className,
    required this.classCode,
    required this.arrearRemaining,
    required this.scolarite,
    required this.hasPersonalization,
    required this.personalizationReduction,
    required this.inscriptionPaid,
    required this.reinscriptionPaid,
    required this.arrearPaid,
    required this.tuitionInstallments,
    required this.totalDue,
    required this.totalPaid,
    required this.reste,
  });

  final String studentId;
  final String studentName;
  final String className;
  final String classCode;
  final double arrearRemaining; // RESTANT DÜ (non payé)
  final double scolarite; // totalTuitionExpected (attendu)
  final bool hasPersonalization;
  final double personalizationReduction;
  final double inscriptionPaid;
  final double reinscriptionPaid;
  final double arrearPaid; // montant payé sur l'arriéré (buffer d'édition web)
  final Map<String, double> tuitionInstallments; // label → payé
  final double totalDue;
  final double totalPaid;
  final double reste;

  factory _SummaryStudent.fromJson(Map<String, dynamic> json) {
    final Map<String, double> inst = <String, double>{};
    final dynamic ti = json['tuitionInstallments'];
    if (ti is Map) {
      ti.forEach((dynamic k, dynamic v) {
        inst['$k'] = _d(v);
      });
    }
    return _SummaryStudent(
      studentId: _s(json['studentId']),
      studentName: _s(json['studentName']),
      className: _s(json['className']),
      classCode: _s(json['classCode']),
      arrearRemaining: _d(json['arrearRemaining']),
      scolarite: _d(json['scolarite'] ?? json['totalTuitionExpected']),
      hasPersonalization: json['hasPersonalization'] == true,
      personalizationReduction: _d(json['personalizationReduction']),
      inscriptionPaid: _d(json['inscriptionPaid']),
      reinscriptionPaid: _d(json['reinscriptionPaid']),
      arrearPaid: _d(json['arrearPaid']),
      tuitionInstallments: inst,
      totalDue: _d(json['totalDue']),
      totalPaid: _d(json['totalPaid']),
      reste: _d(json['reste']),
    );
  }
}

/// Ligne classe du récapitulatif (RecapRow web).
class _SummaryRecap {
  const _SummaryRecap({
    required this.effectif,
    required this.className,
    required this.arrieres,
    required this.inscription,
    required this.reinscription,
    required this.inscriptionPaid,
    required this.reinscriptionPaid,
    required this.scolarite,
    required this.personalizationCount,
    required this.personalizationReduction,
    required this.totalDue,
    required this.totalPaid,
    required this.totalTuitionPaid,
    required this.tuitionInstallments,
    required this.reste,
    required this.soldeParClasse,
  });

  final int effectif;
  final String className;
  final double arrieres; // RESTANT DÜ
  final double inscription; // attendu
  final double reinscription; // attendu
  final double inscriptionPaid;
  final double reinscriptionPaid;
  final double scolarite;
  final int personalizationCount;
  final double personalizationReduction;
  final double totalDue;
  final double totalPaid;
  final double totalTuitionPaid;
  final Map<String, double> tuitionInstallments;
  final double reste;
  final double soldeParClasse;

  factory _SummaryRecap.fromJson(Map<String, dynamic> json) {
    final Map<String, double> inst = <String, double>{};
    final dynamic ti = json['tuitionInstallments'];
    if (ti is Map) {
      ti.forEach((dynamic k, dynamic v) {
        inst['$k'] = _d(v);
      });
    }
    return _SummaryRecap(
      effectif: _d(json['effectif']).toInt(),
      className: _s(json['className']),
      arrieres: _d(json['arrieres']),
      inscription: _d(json['inscription']),
      reinscription: _d(json['reinscription']),
      inscriptionPaid: _d(json['inscriptionPaid']),
      reinscriptionPaid: _d(json['reinscriptionPaid']),
      scolarite: _d(json['scolarite'] ?? json['totalTuition']),
      personalizationCount: _d(json['personalizationCount']).toInt(),
      personalizationReduction: _d(json['personalizationReduction']),
      totalDue: _d(json['totalDue']),
      totalPaid: _d(json['totalPaid']),
      totalTuitionPaid: _d(json['totalTuitionPaid']),
      tuitionInstallments: inst,
      reste: _d(json['reste']),
      soldeParClasse: _d(json['soldeParClasse']),
    );
  }
}

/// Ligne « Reçu par le fondateur » (PromoterEligible).
class _PromoterRow {
  const _PromoterRow({
    required this.id,
    required this.studentName,
    required this.studentMatricule,
    required this.className,
    required this.motif,
    required this.totalDue,
    required this.advanceAmount,
    required this.remainingAmount,
    required this.expectedDate,
    required this.createdByName,
    required this.isSettled,
  });

  final String id;
  final String studentName;
  final String studentMatricule;
  final String className;
  final String motif;
  final double totalDue;
  final double advanceAmount;
  final double remainingAmount;
  final String expectedDate;
  final String createdByName;
  final bool isSettled;

  factory _PromoterRow.fromJson(Map<String, dynamic> json) => _PromoterRow(
        id: _s(json['id']),
        studentName: _s(json['studentName']),
        studentMatricule: _s(json['studentMatricule']),
        className: _s(json['className']),
        motif: _s(json['motif']),
        totalDue: _d(json['totalDue']),
        advanceAmount: _d(json['advanceAmount']),
        remainingAmount: _d(json['remainingAmount']),
        expectedDate: _s(json['expectedDate']),
        createdByName: _s(json['createdByName']),
        isSettled: json['isSettled'] == true,
      );
}

class _CSData {
  const _CSData({
    required this.installments,
    required this.students,
    required this.recap,
    required this.studentsTotal,
    required this.studentsTotalPages,
  });

  final List<_Installment> installments;
  final List<_SummaryStudent> students;
  final List<_SummaryRecap> recap;
  final int studentsTotal;
  final int studentsTotalPages;
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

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

  Future<Map<String, dynamic>?> mutate(String path, String method,
      {Map<String, dynamic>? body}) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        options: Options(method: method),
      );
      return _m(res.data);
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      String msg = e.message ?? 'Erreur réseau';
      if (d is Map) msg = '${d['message'] ?? d['error'] ?? msg}';
      throw ApiException(message: msg);
    }
  }

  /// GET /finance/collection-summary — bilans + récap + tranches (paginée).
  Future<_CSData?> summary(
    String yearId, {
    required int page,
    required int limit,
    String? levelId,
    String? classId,
    bool excludePromoterCaisse = false,
  }) async {
    final dynamic data = await _getRaw('/finance/collection-summary',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'page': '$page',
          'limit': '$limit',
          'levelId': levelId,
          'classId': classId,
          'excludePromoterCaisse': excludePromoterCaisse ? 'true' : '',
        });
    if (data == null || data is! Map) return null;
    final Map<String, dynamic> node = _m(data);
    final List<_Installment> installments = _l(node['installments'])
        .whereType<Map<String, dynamic>>()
        .map(_Installment.fromJson)
        .toList();
    final List<_SummaryStudent> students = _l(node['students'])
        .whereType<Map<String, dynamic>>()
        .map(_SummaryStudent.fromJson)
        .toList();
    final List<_SummaryRecap> recap = _l(node['recap'])
        .whereType<Map<String, dynamic>>()
        .map(_SummaryRecap.fromJson)
        .toList();
    return _CSData(
      installments: installments,
      students: students,
      recap: recap,
      studentsTotal: _d(node['studentsTotal'] ?? students.length).toInt(),
      studentsTotalPages: _d(node['studentsTotalPages'] ?? 1).toInt(),
    );
  }

  Future<List<_CSLevel>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(_CSLevel.fromJson)
        .where((_CSLevel l) => l.id.isNotEmpty && l.id != 'ALL')
        .toList();
  }

  Future<List<_CSClass>> classes(String yearId) async {
    final dynamic data = await _getRaw('/classes',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(_CSClass.fromJson)
        .toList();
  }

  /// POST /finance/collection-summary/update-student — mode édition.
  Future<void> updateStudent(Map<String, dynamic> body) =>
      mutate('/finance/collection-summary/update-student', 'POST', body: body);

  /// GET /finance/promoter-eligibility — sous-onglet « Reçu par le fondateur ».
  Future<List<_PromoterRow>> promoterEligible(String yearId) async {
    final dynamic data = await _getRaw('/finance/promoter-eligibility',
        query: <String, dynamic>{'academicYearId': yearId});
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(_PromoterRow.fromJson)
        .toList();
  }

  /// POST /finance/promoter-eligibility/:id/settle — marquer comme soldé.
  Future<void> settlePromoter(String eligibilityId) =>
      mutate('/finance/promoter-eligibility/$eligibilityId/settle', 'POST',
          body: <String, dynamic>{});

  // ── ⭐ Import Bilan (miroir ImportBilanModal.tsx) ────────────────────

  /// GET /finance/collection-summary/import/template — binaire .xlsx partagé
  /// via la feuille de partage système (miroir overrides.downloadTemplate).
  Future<Uint8List?> downloadImportTemplate(String yearId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/finance/collection-summary/import/template',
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

  /// POST /finance/collection-summary/import/preview — validation sans écriture.
  Future<Map<String, dynamic>> importBilanPreview(
      String fileDataUrl, String yearId) async {
    final Response<dynamic> res = await _dio.post<dynamic>(
      '/finance/collection-summary/import/preview',
      data: <String, dynamic>{
        'fileDataUrl': fileDataUrl,
        'academicYearId': yearId,
      },
      options: Options(
        sendTimeout: const Duration(seconds: 90),
        receiveTimeout: const Duration(seconds: 90),
      ),
    );
    return _m(res.data);
  }

  /// POST /finance/collection-summary/import/run — 1 FinanceTransaction par
  /// élève valide (allocation FIFO).
  Future<Map<String, dynamic>> importBilanRun(
      String fileDataUrl, String yearId) async {
    final Response<dynamic> res = await _dio.post<dynamic>(
      '/finance/collection-summary/import/run',
      data: <String, dynamic>{
        'fileDataUrl': fileDataUrl,
        'academicYearId': yearId,
      },
      options: Options(
        sendTimeout: const Duration(seconds: 120),
        receiveTimeout: const Duration(seconds: 180),
      ),
    );
    return _m(res.data);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceCollectionSummaryTab extends ConsumerStatefulWidget {
  const FinanceCollectionSummaryTab({super.key});

  @override
  ConsumerState<FinanceCollectionSummaryTab> createState() =>
      _FinanceCollectionSummaryTabState();
}

class _FinanceCollectionSummaryTabState
    extends ConsumerState<FinanceCollectionSummaryTab> {
  static const int _kPageSize = 50; // PAGE_SIZE du web

  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;

  // Sous-onglet actif : detail | recap | promoter
  String _subTab = 'detail';

  // Filtres
  List<_CSLevel> _levels = const <_CSLevel>[];
  List<_CSClass> _classes = const <_CSClass>[];
  String _levelId = '';
  String _classId = '';
  bool _excludePromoterCaisse = false;
  String _search = '';

  // Données
  _CSData? _data;
  int _currentPage = 1;
  int _totalPages = 1;
  int _studentsTotal = 0;

  // Mode édition (réalignement des montants de l'année écoulée)
  bool _editMode = false;
  final Map<String, _StudentEdits> _editBuffer = <String, _StudentEdits>{};
  String? _savingStudent;

  // Sous-onglet fondateur
  List<_PromoterRow> _promoterRows = const <_PromoterRow>[];
  bool _promoterLoading = false;
  final Set<String> _settlingIds = <String>{};

  @override
  void initState() {
    super.initState();
    _loadStatic();
  }

  Future<void> _loadStatic() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      final dynamic cur = await _repo._getRaw('/academic-years/current');
      final Map<String, dynamic> node =
          _m(cur is Map ? _m(cur)['year'] ?? cur : cur);
      yearId = _s(node['id']);
    }
    setState(() {
      _yearId = (yearId != null && yearId.isNotEmpty) ? yearId : null;
    });
    // ⭐ 2026-12-12 — données des listes en PARALLÈLE + le bilan principal
    //    démarre SANS attendre les listes (avant : 3 awaits séquentiels qui
    //    allongeaient visiblement le shimmer à chaque ouverture).
    final List<_CSLevel> levels = await _repo.schoolLevels();
    final Future<void> classesF = _loadClasses();
    _load();
    await classesF;
    if (!mounted) return;
    setState(() {
      _levels = levels;
    });
  }

  Future<void> _loadClasses() async {
    if (_yearId == null) return;
    setState(() => _classId = '');
    final List<_CSClass> cls = await _repo.classes(_yearId!);
    if (!mounted) return;
    setState(() => _classes = cls);
  }

  Future<void> _load() async {
    if (_yearId == null) {
      if (mounted) setState(() { _loading = false; _error = false; });
      return;
    }
    setState(() { _loading = true; _error = false; });
    final _CSData? data = await _repo.summary(
      _yearId!,
      page: _currentPage,
      limit: _kPageSize,
      levelId: _levelId,
      classId: _classId,
      excludePromoterCaisse: _excludePromoterCaisse,
    );
    if (!mounted) return;
    if (data == null) {
      setState(() { _loading = false; _error = true; });
      return;
    }
    setState(() {
      _data = data;
      _studentsTotal = data.studentsTotal;
      _totalPages = data.studentsTotalPages < 1 ? 1 : data.studentsTotalPages;
      _loading = false;
    });
  }

  Future<void> _loadPromoter() async {
    if (_yearId == null) return;
    setState(() => _promoterLoading = true);
    final List<_PromoterRow> rows = await _repo.promoterEligible(_yearId!);
    if (!mounted) return;
    setState(() {
      _promoterRows = rows;
      _promoterLoading = false;
    });
  }

  void _switchSubTab(String id) {
    setState(() => _subTab = id);
    if (id == 'promoter' && _promoterRows.isEmpty) _loadPromoter();
  }

  // ── Export Excel natif (miroir handleExportExcel de
  // CollectionSummaryContent — 2 feuilles « Bilan détaillé » + « Récapitulatif »)
  Future<void> _exportExcel() async {
    final List<_SummaryStudent> students = _filteredStudents;
    final List<_SummaryRecap> recap = _data?.recap ?? const <_SummaryRecap>[];
    if (students.isEmpty && recap.isEmpty) {
      _toast('Aucune donnée à exporter. Veuillez sélectionner une année '
          'scolaire et une classe.', error: true);
      return;
    }
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      final List<String> trancheLabels = (_data?.installments ??
              const <_Installment>[])
          .map((_Installment i) => i.label)
          .toList();
      // Totaux de synthèse — mêmes lignes que le pied de tableau web.
      final List<({String student, String classe, num arrearRemaining,
              num inscriptionPaid, num reinscriptionPaid, num scolarite,
              String personalisation, Map<String, num> tranches, num totalDue,
              num totalPaid, num reste})> detailRows = students
          .map((_SummaryStudent r) => (
                student: r.studentName,
                classe: r.className,
                arrearRemaining: r.arrearRemaining,
                inscriptionPaid: r.inscriptionPaid,
                reinscriptionPaid: r.reinscriptionPaid,
                scolarite: r.scolarite,
                personalisation: r.hasPersonalization
                    ? 'Oui (${_money(r.personalizationReduction)})'
                    : 'Non',
                tranches: r.tuitionInstallments,
                totalDue: r.totalDue,
                totalPaid: r.totalPaid,
                reste: r.reste,
              ))
          .toList();
      final List<({int effectif, String classe, num arrieres,
              num inscriptionPaid, num reinscriptionPaid, num scolarite,
              int personnalisations, num reduction, Map<String, num> tranches,
              num totalDue, num totalPaid, num reste,
              num soldeParClasse})> recapRows = recap
          .map((_SummaryRecap r) => (
                effectif: r.effectif,
                classe: r.className,
                arrieres: r.arrieres,
                inscriptionPaid: r.inscriptionPaid,
                reinscriptionPaid: r.reinscriptionPaid,
                scolarite: r.scolarite,
                personnalisations: r.personalizationCount,
                reduction: r.personalizationReduction,
                tranches: r.tuitionInstallments,
                totalDue: r.totalDue,
                totalPaid: r.totalPaid,
                reste: r.reste,
                soldeParClasse: r.soldeParClasse,
              ))
          .toList();
      return FinanceExcelExports.collectionSummary(
        students: detailRows,
        recap: recapRows,
        trancheLabels: trancheLabels,
      );
    });
  }

  // ── Export PDF natif (miroir PDF CollectionSummaryContent — 2 sections) ──
  Future<void> _exportPdf() async {
    final List<_SummaryStudent> students = _filteredStudents;
    final List<_SummaryRecap> recap = _data?.recap ?? const <_SummaryRecap>[];
    if (students.isEmpty && recap.isEmpty) {
      _toast('Aucune donnée à exporter. Veuillez sélectionner une année '
          'scolaire et une classe.', error: true);
      return;
    }
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      final List<String> trancheLabels = (_data?.installments ??
              const <_Installment>[])
          .map((_Installment i) => i.label)
          .toList();
      // Totaux de synthèse — mêmes lignes que le pied de tableau web.
      final List<({String student, String classe, num arrearRemaining,
              num inscriptionPaid, num reinscriptionPaid, num scolarite,
              String personalisation, Map<String, num> tranches, num totalDue,
              num totalPaid, num reste})> detailRows = students
          .map((_SummaryStudent r) => (
                student: r.studentName,
                classe: r.className,
                arrearRemaining: r.arrearRemaining,
                inscriptionPaid: r.inscriptionPaid,
                reinscriptionPaid: r.reinscriptionPaid,
                scolarite: r.scolarite,
                personalisation: r.hasPersonalization
                    ? 'Oui (${_money(r.personalizationReduction)})'
                    : 'Non',
                tranches: r.tuitionInstallments,
                totalDue: r.totalDue,
                totalPaid: r.totalPaid,
                reste: r.reste,
              ))
          .toList();
      final List<({int effectif, String classe, num arrieres,
              num inscriptionPaid, num reinscriptionPaid, num scolarite,
              int personnalisations, num reduction, Map<String, num> tranches,
              num totalDue, num totalPaid, num reste,
              num soldeParClasse})> recapRows = recap
          .map((_SummaryRecap r) => (
                effectif: r.effectif,
                classe: r.className,
                arrieres: r.arrieres,
                inscriptionPaid: r.inscriptionPaid,
                reinscriptionPaid: r.reinscriptionPaid,
                scolarite: r.scolarite,
                personnalisations: r.personalizationCount,
                reduction: r.personalizationReduction,
                tranches: r.tuitionInstallments,
                totalDue: r.totalDue,
                totalPaid: r.totalPaid,
                reste: r.reste,
                soldeParClasse: r.soldeParClasse,
              ))
          .toList();
      return FinancePdfExports.collectionSummary(
        students: detailRows,
        recap: recapRows,
        trancheLabels: trancheLabels,
      );
    });
  }

  // ── Mode édition ──
  void _enterEditMode() {
    _editBuffer.clear();
    for (final _SummaryStudent row in _data?.students ?? const <_SummaryStudent>[]) {
      _editBuffer[row.studentId] = _StudentEdits(
        inscriptionPaid: row.inscriptionPaid,
        reinscriptionPaid: row.reinscriptionPaid,
        arrearPaid: row.arrearPaid,
        tuitionInstallments: Map<String, double>.from(row.tuitionInstallments),
      );
    }
    setState(() => _editMode = true);
  }

  void _cancelEditMode() {
    setState(() {
      _editMode = false;
      _editBuffer.clear();
    });
  }

  Future<void> _saveStudent(_SummaryStudent row) async {
    final _StudentEdits? edits = _editBuffer[row.studentId];
    if (edits == null || _yearId == null) return;
    setState(() => _savingStudent = row.studentId);
    try {
      await _repo.updateStudent(<String, dynamic>{
        'studentId': row.studentId,
        'academicYearId': _yearId,
        'inscriptionPaid': edits.inscriptionPaid,
        'reinscriptionPaid': edits.reinscriptionPaid,
        'arrearPaid': edits.arrearPaid,
        'tuitionInstallments': edits.tuitionInstallments,
      });
      await _load();
      if (!mounted) return;
      setState(() {
        _editBuffer.remove(row.studentId);
        _savingStudent = null;
      });
      _toast('Montants enregistrés pour ${row.studentName.isEmpty ? "l\'élève" : row.studentName}.');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _savingStudent = null);
        _toast(e.message, error: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _savingStudent = null);
        _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
      }
    }
  }

  // ── Marquer soldé (fondateur) ──
  Future<void> _settlePromoter(_PromoterRow row) async {
    setState(() => _settlingIds.add(row.id));
    try {
      await _repo.settlePromoter(row.id);
      if (!mounted) return;
      setState(() {
        _promoterRows = _promoterRows
            .map((_PromoterRow r) => r.id == row.id
                ? _PromoterRow(
                    id: r.id,
                    studentName: r.studentName,
                    studentMatricule: r.studentMatricule,
                    className: r.className,
                    motif: r.motif,
                    totalDue: r.totalDue,
                    advanceAmount: r.advanceAmount,
                    remainingAmount: 0,
                    expectedDate: r.expectedDate,
                    createdByName: r.createdByName,
                    isSettled: true,
                  )
                : r)
            .toList();
        _settlingIds.remove(row.id);
      });
      _toast('${row.studentName} marqué comme soldé.');
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _settlingIds.remove(row.id));
        _toast(e.message, error: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _settlingIds.remove(row.id));
        _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
      }
    }
  }

  // ⭐ Import Bilan (miroir ImportBilanModal web) — modèle/aperçu/exécution.
  Future<void> _openImportBilan() async {
    final String? yearId = _yearId;
    if (yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ImportBilanSheet(
        repo: _repo,
        yearId: yearId,
        onDone: () => _load(),
      ),
    );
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

  // Filtres classe — miroir EN→FR du web (nursery→maternelle etc.)
  List<_CSClass> get _filteredClasses {
    if (_levelId.isEmpty) return _classes;
    final _CSLevel sel = _levels.firstWhere(
        (_CSLevel l) => l.id == _levelId,
        orElse: () => _levels.first);
    const Map<String, String> enToFr = <String, String>{
      'nursery': 'maternelle',
      'primary': 'primaire',
      'secondary': 'secondaire',
    };
    final String rawCode = sel.code.toLowerCase();
    final String code = enToFr[rawCode] ?? rawCode;
    return _classes
        .where((_CSClass c) => c.levelCode.toLowerCase() == code)
        .toList();
  }

  // Filtrage par recherche (client — nom/matricule/classe), comme le web.
  List<_SummaryStudent> get _filteredStudents {
    final List<_SummaryStudent> rows = _data?.students ?? const <_SummaryStudent>[];
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return rows;
    return rows
        .where((_SummaryStudent r) =>
            r.studentName.toLowerCase().contains(q) ||
            r.studentId.toLowerCase().contains(q) ||
            r.className.toLowerCase().contains(q) ||
            r.classCode.toLowerCase().contains(q))
        .toList();
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Build
  // ═════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: () async {
        await _load();
        if (_subTab == 'promoter') await _loadPromoter();
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(),
            const SizedBox(height: 12),
            _buildSubTabs(),
            const SizedBox(height: 12),
            if (_subTab == 'detail') _buildDetail(),
            if (_subTab == 'recap') _buildRecap(),
            if (_subTab == 'promoter') _buildPromoter(),
          ],
        ),
      ),
    );
  }

  // ── En-tête + actions (Modifier / Quitter édition) ──
  Widget _buildHeader() {
    final bool detail = _subTab == 'detail';
    final bool hasRows = (_data?.students.isNotEmpty ?? false) ||
        (_data?.recap.isNotEmpty ?? false);
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Bilan des encaissements',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                color: _kSlate900),
          ),
          const SizedBox(height: 3),
          const Text(
            'Suivi détaillé des encaissements par élève et récapitulatif par classe',
            style: TextStyle(fontSize: 11, color: _kSlate500),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              if (!_editMode)
                PillButton(
                  label: 'Exporter Excel',
                  icon: Icons.grid_on_outlined,
                  onPressed: hasRows ? _exportExcel : null,
                  color: _kGreen700,
                  bg: _kGreen100,
                  border: _kGreen200,
                ),
              if (!_editMode)
                PillButton(
                  label: 'Exporter PDF',
                  icon: Icons.picture_as_pdf_outlined,
                  onPressed: hasRows ? _exportPdf : null,
                  color: _kRed700,
                  bg: const Color(0xFFFEF2F2),
                  border: const Color(0xFFFECACA),
                ),
              if (detail && !_editMode)
                PillButton(
                  label: 'Modifier',
                  icon: Icons.edit_outlined,
                  onPressed:
                      (_yearId != null && hasRows) ? _enterEditMode : null,
                  color: _kAmber700,
                  bg: Colors.white,
                  border: _kAmber300,
                ),
              if (detail && !_editMode)
                PillButton(
                  label: 'Importer',
                  icon: Icons.upload_file_outlined,
                  onPressed: _yearId != null ? _openImportBilan : null,
                  color: _kBlue700,
                  bg: Colors.white,
                  border: HelmPalette.borderInput,
                ),
              if (detail && _editMode) ...<Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  decoration: BoxDecoration(
                    color: _kAmber50,
                    border: Border.all(color: _kAmber300),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const <Widget>[
                      Icon(Icons.warning_amber_outlined,
                          size: 14, color: _kAmber700),
                      SizedBox(width: 6),
                      Text(
                        'Mode édition actif',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w800,
                            color: _kAmber800),
                      ),
                    ],
                  ),
                ),
                PillButton(
                  label: 'Quitter édition',
                  icon: Icons.close,
                  onPressed: _cancelEditMode,
                  color: _kSlate600,
                  bg: Colors.white,
                  border: HelmPalette.borderInput,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ── Sous-onglets (Bilan | Récapitulatif | Reçu par le fondateur) ──
  Widget _buildSubTabs() {
    Widget tab(String id, String label, {IconData? icon, Color? activeColor}) {
      final bool active = _subTab == id;
      final Color color = active ? (activeColor ?? _kBlue700) : _kSlate500;
      return GestureDetector(
        onTap: () => _switchSubTab(id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                  color: active ? color : Colors.transparent, width: 2),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: color),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(bottom: 0),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: Wrap(
        spacing: 10,
        children: <Widget>[
          tab('detail', 'Bilan des encaissements'),
          tab('recap', 'Récapitulatif'),
          tab('promoter', 'Reçu par le fondateur',
              icon: Icons.workspace_premium_outlined, activeColor: _kAmber600),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Bilan des encaissements » (détail élève)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildDetail() {
    final List<_SummaryStudent> students = _filteredStudents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildFilters(),
        const SizedBox(height: 12),
        if (_loading)
          ...List<Widget>.generate(4, (int i) => const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: ShimmerBox(width: double.infinity, height: 118, radius: 14),
              ))
        else if (_error)
          ErrorPanel(message: 'Erreur lors du chargement du bilan.', onRetry: _load)
        else if (_filteredStudents.isEmpty)
          HelmCard(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            child: Column(
              children: const <Widget>[
                Icon(Icons.inbox_outlined, size: 40, color: _kSlate400),
                SizedBox(height: 8),
                Text(
                  'Aucune donnée disponible. Veuillez sélectionner une année '
                  'scolaire et une classe.',
                  style: TextStyle(fontSize: 12, color: _kSlate500),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else ...<Widget>[
          // Totaux de synthèse globaux (toutes classes) — 2 lignes web.
          _synthesisLines(),
          const SizedBox(height: 10),
          // ⭐ 2026-12-14 — 10 px entre cartes : les fiches élèves étaient
          //    collées (HelmCard sans marge).
          for (int i = 0; i < students.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 10),
            _studentCard(students[i]),
          ],
          _buildPagination(),
        ],
      ],
    );
  }

  // 2 lignes de synthèse du retour promoteur (INSCRIPTION/RÉINSCRIPTION,
  // SCOLARITÉ — attendu / payé / restant, toutes classes) — mêmes lignes que
  // l'export Excel web (summaryTotals).
  Widget _synthesisLines() {
    final List<_SummaryRecap> recap = _data?.recap ?? const <_SummaryRecap>[];
    double inscExpected = 0, inscPaid = 0;
    double scolExpected = 0, scolPaid = 0;
    for (final _SummaryRecap r in recap) {
      inscExpected += r.inscription + r.reinscription;
      inscPaid += r.inscriptionPaid + r.reinscriptionPaid;
      scolExpected += r.scolarite;
      scolPaid += r.totalTuitionPaid;
    }
    return Column(
      children: <Widget>[
        _synthesisLine(
          label: 'INSCRIPTION / RÉINSCRIPTION — TOTAL (toutes classes)',
          expected: inscExpected,
          paid: inscPaid,
        ),
        const SizedBox(height: 8),
        _synthesisLine(
          label: 'SCOLARITÉ — TOTAL (toutes tranches, toutes classes)',
          expected: scolExpected,
          paid: scolPaid,
        ),
      ],
    );
  }

  Widget _synthesisLine({
    required String label,
    required double expected,
    required double paid,
  }) {
    final double reste = expected - paid;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kBlue50,
        border: Border(top: BorderSide(color: _kBlue200)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800,
                color: _kBlue700),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Attendu', _money(expected), color: _kSlate700),
              ),
              Expanded(
                child: _amountCell('Payé', _money(paid), color: _kSlate700),
              ),
              Expanded(
                child: _amountCell('Restant',
                    _money(reste), color: reste > 0 ? _kRed600 : _kGreen600,
                    bold: true),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Filtres (niveau → classe, caisse FONDE, recherche) ──
  Widget _buildFilters() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints c) {
              final bool wide = c.maxWidth >= 680;
              Widget levelField() => _dropField(
                    label: 'Niveau scolaire',
                    value: _levelId,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Tous les niveaux', ''),
                      for (final _CSLevel l in _levels)
                        MapEntry<String, String>(l.label, l.id),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _levelId = v;
                        _classId = '';
                        _currentPage = 1;
                      });
                      _load();
                    },
                  );
              Widget classField() => _dropField(
                    label: 'Classe',
                    value: _classId,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Toutes les classes', ''),
                      for (final _CSClass cl in _filteredClasses)
                        MapEntry<String, String>(cl.name, cl.id),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _classId = v;
                        _currentPage = 1;
                      });
                      _load();
                    },
                  );
              if (!wide) {
                return Column(
                  children: <Widget>[
                    levelField(),
                    const SizedBox(height: 8),
                    classField(),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: levelField()),
                  const SizedBox(width: 8),
                  Expanded(child: classField()),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          // Toggle « exclure caisse FONDE » (isoler les stats caissiers).
          GestureDetector(
            onTap: () {
              setState(() {
                _excludePromoterCaisse = !_excludePromoterCaisse;
                _currentPage = 1;
              });
              _load();
            },
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 22,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: _excludePromoterCaisse ? _kGreen600 : _kSlate100,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Align(
                    alignment: _excludePromoterCaisse
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Exclure les paiements reçus sur la caisse FONDE '
                    '(isoler les stats caissiers)',
                    style: TextStyle(fontSize: 11.5, color: _kSlate600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            onChanged: (String v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un élève, une classe, un identifiant...',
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

  // ── Card élève du bilan détaillé ──
  Widget _studentCard(_SummaryStudent row) {
    final _StudentEdits? edits = _editMode ? _editBuffer[row.studentId] : null;
    final double inscPaid =
        edits != null ? edits.inscriptionPaid : row.inscriptionPaid;
    final double reinscPaid =
        edits != null ? edits.reinscriptionPaid : row.reinscriptionPaid;
    final double arrearPaid =
        edits != null ? edits.arrearPaid : row.arrearRemaining;
    final double tuitionPaid = edits != null
        ? edits.tuitionInstallments.values.fold<double>(0, (double s, double n) => s + n)
        : row.tuitionInstallments.values.fold<double>(0, (double s, double n) => s + n);
    // Sémantique promoteur 2026-11 : Total payé = inscription + réinscription
    // + tranches UNIQUEMENT (l'arriéré est une dette restante).
    final double displayTotalPaid = inscPaid + reinscPaid + tuitionPaid;
    final double displayReste = row.totalDue - displayTotalPaid;
    final bool saving = _savingStudent == row.studentId;

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // En-tête : élève + classe + personnalisation
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      row.studentName.isEmpty ? '—' : row.studentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w800, color: _kSlate900),
                    ),
                    if (row.className.isNotEmpty)
                      Text(
                        '${row.className}${row.classCode.isEmpty ? '' : ' · ${row.classCode}'}',
                        style: const TextStyle(fontSize: 11, color: _kSlate500),
                      ),
                  ],
                ),
              ),
              if (row.hasPersonalization)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kAmber100,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    'Pers. (${_money(row.personalizationReduction)})',
                    style: const TextStyle(fontSize: 9,
                        fontWeight: FontWeight.w800, color: _kAmber800),
                  ),
                ),
              if (_editMode && edits != null) ...<Widget>[
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: saving ? null : () => _saveStudent(row),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: saving ? _kSlate400 : _kGreen600,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Row(
                      children: <Widget>[
                        if (saving)
                          const SizedBox(
                            width: 11, height: 11,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.6, color: Colors.white),
                          )
                        else
                          const Icon(Icons.save_outlined,
                              size: 12, color: Colors.white),
                        const SizedBox(width: 5),
                        Text(
                          saving ? 'Sauvegarde' : 'Enregistrer',
                          style: const TextStyle(
                              fontSize: 10, fontWeight: FontWeight.w800,
                              color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // Bloc principal — arriéré / inscription / réinscription / scolarité
          Row(
            children: <Widget>[
              Expanded(
                child: _editMode && edits != null
                    ? _editAmountCell('Arriéré restant', edits.arrearPaid,
                        (double v) => setState(() => edits.arrearPaid = v))
                    : _amountCell('Arriéré restant',
                        arrearPaid > 0 ? _money(arrearPaid) : '—',
                        color: arrearPaid > 0 ? _kSlate700 : _kSlate400),
              ),
              Expanded(
                child: _editMode && edits != null
                    ? _editAmountCell('Inscription', edits.inscriptionPaid,
                        (double v) => setState(() => edits.inscriptionPaid = v))
                    : _amountCell('Inscription',
                        inscPaid > 0 ? _money(inscPaid) : '—',
                        color: inscPaid > 0 ? _kSlate700 : _kSlate400),
              ),
              Expanded(
                child: _editMode && edits != null
                    ? _editAmountCell(
                        'Réinscription', edits.reinscriptionPaid,
                        (double v) => setState(() => edits.reinscriptionPaid = v))
                    : _amountCell('Réinscription',
                        reinscPaid > 0 ? _money(reinscPaid) : '—',
                        color: reinscPaid > 0 ? _kSlate700 : _kSlate400),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Scolarité (attendu)',
                    row.scolarite > 0 ? _money(row.scolarite) : '—',
                    color: row.scolarite > 0 ? _kSlate800 : _kSlate400,
                    bold: true),
              ),
              Expanded(
                child: _amountCell('Total dû', _money(row.totalDue),
                    color: _kSlate800, bold: true),
              ),
              Expanded(
                child: _amountCell('Total payé', _money(displayTotalPaid),
                    color: _kSlate800, bold: true),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Reste à payer', _money(displayReste),
                    color: displayReste > 0 ? _kRed600 : _kGreen600,
                    bold: true),
              ),
              const Spacer(flex: 2),
            ],
          ),
          // Tranches de scolarité (P1..Pn) — grille adaptative.
          if (_data?.installments.isNotEmpty ?? false) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              'TRANCHES DE SCOLARITÉ'.toUpperCase(),
              style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                  color: _kSlate400, letterSpacing: 0.6),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints c) {
                final int cols = c.maxWidth >= 900
                    ? 4
                    : c.maxWidth >= 680
                        ? 3
                        : 2;
                final List<_Installment> insts = _data!.installments;
                return Column(
                  children: <Widget>[
                    for (int i = 0; i < insts.length; i += cols)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: <Widget>[
                            for (int j = i;
                                j < insts.length && j < i + cols;
                                j++)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(left: j == i ? 0 : 12),
                                  child: _installmentCell(insts[j], edits, row),
                                ),
                              ),
                            for (int j = insts.length; j < i + cols; j++)
                              const Expanded(child: SizedBox.shrink()),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // Tranche : montant payé (éditable en mode édition).
  Widget _installmentCell(_Installment inst, _StudentEdits? edits, _SummaryStudent row) {
    final double value = edits != null
        ? (edits.tuitionInstallments[inst.label] ?? 0)
        : (row.tuitionInstallments[inst.label] ?? 0);
    if (_editMode && edits != null) {
      return _editAmountCell(inst.label, value,
          (double v) => setState(() => edits.tuitionInstallments[inst.label] = v),
          compact: true);
    }
    return _amountCell(
        '${inst.label} (payé)', value > 0 ? _money(value) : '—',
        color: value > 0 ? _kEmerald700 : _kSlate400, small: true);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Récapitulatif » (une classe par ligne)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildRecap() {
    final List<_SummaryRecap> recap = _data?.recap ?? const <_SummaryRecap>[];
    if (_loading) {
      return Column(
        children: <Widget>[
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: ShimmerBox(width: double.infinity, height: 110, radius: 14),
            ),
        ],
      );
    }
    if (_error) {
      return ErrorPanel(message: 'Erreur lors du chargement du récapitulatif.',
          onRetry: _load);
    }
    if (recap.isEmpty) {
      return HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(
          children: const <Widget>[
            Icon(Icons.inbox_outlined, size: 40, color: _kSlate400),
            SizedBox(height: 8),
            Text(
              'Aucune donnée disponible pour le récapitulatif.',
              style: TextStyle(fontSize: 12, color: _kSlate500),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    // Totaux — sémantique 2026-11 du web :
    // arriérés = RESTANT DÜ ; inscription/réinscription = PAYÉS ;
    // scolarité = attendu ; solde par classe = total dû − total payé.
    int effectif = 0;
    double arrieres = 0, insc = 0, reinsc = 0, scol = 0;
    int persCount = 0;
    double persReduction = 0, totalDue = 0, totalPaid = 0, reste = 0, solde = 0;
    final Map<String, double> instTotals = <String, double>{};
    for (final _SummaryRecap r in recap) {
      effectif += r.effectif;
      arrieres += r.arrieres;
      insc += r.inscriptionPaid;
      reinsc += r.reinscriptionPaid;
      scol += r.scolarite;
      persCount += r.personalizationCount;
      persReduction += r.personalizationReduction;
      totalDue += r.totalDue;
      totalPaid += r.totalPaid;
      reste += r.reste;
      solde += r.soldeParClasse;
      r.tuitionInstallments.forEach((String k, double v) {
        instTotals[k] = (instTotals[k] ?? 0) + v;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // ⭐ 2026-12-14 — 10 px entre cartes : les cartes récapitulatives
        //    étaient collées (HelmCard sans marge).
        for (int i = 0; i < recap.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 10),
          _recapCard(recap[i]),
        ],
        // Ligne TOTAL (bandeau bleu du web).
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _kBlue50,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _kBlue200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'TOTAL',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900,
                          color: _kSlate900),
                    ),
                  ),
                  Text(
                    '$effectif élève(s)',
                    style: const TextStyle(fontSize: 11.5,
                        fontWeight: FontWeight.w800, color: _kSlate700),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _amountCell('Arriérés restants', _money(arrieres),
                        color: _kSlate700),
                  ),
                  Expanded(
                    child: _amountCell('Inscription', _money(insc),
                        color: _kSlate700),
                  ),
                  Expanded(
                    child: _amountCell('Réinscription', _money(reinsc),
                        color: _kSlate700),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _amountCell('Scolarité (attendu)', _money(scol),
                        color: _kSlate800, bold: true),
                  ),
                  Expanded(
                    child: _amountCell('Total dû', _money(totalDue),
                        color: _kSlate800, bold: true),
                  ),
                  Expanded(
                    child: _amountCell('Total payé', _money(totalPaid),
                        color: _kSlate800, bold: true),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _amountCell('Reste à payer', _money(reste),
                        color: _kRed600, bold: true),
                  ),
                  Expanded(
                    child: _amountCell('Solde par classe', _money(solde),
                        color: _kSlate800, bold: true),
                  ),
                  Expanded(
                    child: _amountCell(
                        'Personnalisations',
                        persCount > 0
                            ? '$persCount (${_money(persReduction)})'
                            : '—',
                        color: persCount > 0 ? _kAmber700 : _kSlate400),
                  ),
                ],
              ),
              // Tranches totales.
              if (_data?.installments.isNotEmpty ?? false) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  'TRANCHES — TOTAL'.toUpperCase(),
                  style: const TextStyle(fontSize: 9,
                      fontWeight: FontWeight.w800, color: _kSlate400,
                      letterSpacing: 0.6),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final _Installment inst in _data!.installments)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Text(
                          '${inst.label} : ${_money(instTotals[inst.label] ?? 0)}',
                          style: const TextStyle(fontSize: 10.5,
                              fontWeight: FontWeight.w700, color: _kSlate600),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        _synthesisLines(),
      ],
    );
  }

  // ── Card classe du récapitulatif ──
  Widget _recapCard(_SummaryRecap r) {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  r.className.isEmpty ? '—' : r.className,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5,
                      fontWeight: FontWeight.w800, color: _kSlate900),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _kSlate100,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${r.effectif} élève(s)',
                  style: const TextStyle(fontSize: 10,
                      fontWeight: FontWeight.w800, color: _kSlate600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Arriérés restants',
                    r.arrieres > 0 ? _money(r.arrieres) : '—',
                    color: r.arrieres > 0 ? _kSlate700 : _kSlate400),
              ),
              Expanded(
                child: _amountCell('Inscription (payé)',
                    r.inscriptionPaid > 0 ? _money(r.inscriptionPaid) : '—',
                    color: r.inscriptionPaid > 0 ? _kSlate700 : _kSlate400),
              ),
              Expanded(
                child: _amountCell('Réinscription (payé)',
                    r.reinscriptionPaid > 0 ? _money(r.reinscriptionPaid) : '—',
                    color: r.reinscriptionPaid > 0 ? _kSlate700 : _kSlate400),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Scolarité (attendu)',
                    r.scolarite > 0 ? _money(r.scolarite) : '—',
                    color: r.scolarite > 0 ? _kSlate800 : _kSlate400, bold: true),
              ),
              Expanded(
                child: _amountCell('Total dû', _money(r.totalDue),
                    color: _kSlate800, bold: true),
              ),
              Expanded(
                child: _amountCell('Total payé', _money(r.totalPaid),
                    color: _kSlate800, bold: true),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Reste à payer', _money(r.reste),
                    color: r.reste > 0 ? _kRed600 : _kGreen600, bold: true),
              ),
              Expanded(
                child: _amountCell('Solde par classe', _money(r.soldeParClasse),
                    color: _kSlate800, bold: true),
              ),
              Expanded(
                child: _amountCell(
                    'Personnalisations',
                    r.personalizationCount > 0
                        ? '${r.personalizationCount} élève(s) (${_money(r.personalizationReduction)})'
                        : '—',
                    color: r.personalizationCount > 0 ? _kAmber700 : _kSlate400),
              ),
            ],
          ),
          // Tranches payées par classe.
          if ((r.tuitionInstallments.isNotEmpty) &&
              r.tuitionInstallments.values.any((double v) => v > 0)) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                for (final MapEntry<String, double> e
                    in r.tuitionInstallments.entries)
                  if (e.value > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: _kSlate50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: Text(
                        '${e.key} : ${_money(e.value)}',
                        style: const TextStyle(fontSize: 10.5,
                            fontWeight: FontWeight.w700, color: _kSlate600),
                      ),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet « Reçu par le fondateur »
  // ═════════════════════════════════════════════════════════════════════════
  Widget _buildPromoter() {
    if (_promoterLoading) {
      return Column(
        children: <Widget>[
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: ShimmerBox(width: double.infinity, height: 130, radius: 14),
            ),
        ],
      );
    }
    if (_promoterRows.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _kAmber50,
          border: Border.all(color: _kAmber200),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: const <Widget>[
            Icon(Icons.workspace_premium_outlined, size: 44, color: _kAmber500),
            SizedBox(height: 10),
            Text(
              'Aucun encaissement réel du fondateur pour cette année',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                  color: _kAmber800),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 6),
            Text(
              'Seuls les élèves avec un montant réellement reçu par le fondateur '
              '(avance saisie ou paiement sur sa caisse) apparaissent ici — '
              'aucune ligne vide.',
              style: TextStyle(fontSize: 11, color: _kAmber700, height: 1.5),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Bandeau d'en-tête (gradient ambre — header web).
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: <Color>[_kAmberGrad1, _kAmberGrad2]),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.workspace_premium_outlined,
                  size: 18, color: Colors.white),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Élèves — Paiement direct au fondateur',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                      color: Colors.white),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${_promoterRows.length} élève(s)',
                  style: const TextStyle(fontSize: 10.5,
                      fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        for (final _PromoterRow row in _promoterRows) _promoterCard(row),
      ],
    );
  }

  Widget _promoterCard(_PromoterRow row) {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.workspace_premium_outlined,
                  size: 16, color: _kAmber500),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      row.studentName.isEmpty ? '—' : row.studentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w800, color: _kSlate900),
                    ),
                    if (row.studentMatricule.isNotEmpty)
                      Text(
                        row.studentMatricule,
                        style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                      ),
                  ],
                ),
              ),
              if (row.isSettled)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _kGreen100,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: _kGreen200),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const <Widget>[
                      Icon(Icons.check_circle_outline,
                          size: 11, color: _kGreen700),
                      SizedBox(width: 4),
                      Text(
                        'Soldé',
                        style: TextStyle(fontSize: 10,
                            fontWeight: FontWeight.w800, color: _kGreen700),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (row.className.isNotEmpty)
            Text(
              row.className,
              style: const TextStyle(fontSize: 11.5, color: _kSlate600),
            ),
          if (row.motif.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              row.motif,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: _kSlate700),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Total dû',
                    row.totalDue > 0 ? _money(row.totalDue) : '—',
                    color: row.totalDue > 0 ? _kRed700 : _kSlate400, bold: true),
              ),
              Expanded(
                child: _amountCell('Avance reçue',
                    row.advanceAmount > 0 ? _money(row.advanceAmount) : '—',
                    color: row.advanceAmount > 0 ? _kGreen700 : _kSlate400),
              ),
              Expanded(
                child: _amountCell(
                    'Reste à payer',
                    row.isSettled
                        ? 'Soldé'
                        : (row.remainingAmount > 0
                            ? _money(row.remainingAmount)
                            : '—'),
                    color: row.isSettled
                        ? _kGreen600
                        : (row.remainingAmount > 0 ? _kRed600 : _kSlate400),
                    bold: true),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Échéance : ${_fmtDate(row.expectedDate)}'
                  '${row.createdByName.isNotEmpty ? ' · Marqué par ${row.createdByName}' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                ),
              ),
              if (!row.isSettled)
                GestureDetector(
                  onTap: _settlingIds.contains(row.id)
                      ? null
                      : () => _settlePromoter(row),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: _settlingIds.contains(row.id)
                          ? _kSlate400
                          : _kGreen600,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      _settlingIds.contains(row.id)
                          ? 'Sauvegarde...'
                          : 'Marquer soldé',
                      style: const TextStyle(fontSize: 10,
                          fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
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
      {required Color color, bool bold = false, bool small = false}) {
    // ⭐ 2026-12-12 — padding horizontal interne : les cellules côte à côte
    //    étaient collées (0 px entre « cartes », retour promoteur « cartes
    //    trop serrées, pas d'espace ») — aération uniforme sur tous les
    //    sous-onglets (Bilan / Récapitulatif / Reçu fondateur).
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: small ? 8 : 8.5, fontWeight: FontWeight.w800,
                color: _kSlate400, letterSpacing: 0.5),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: small ? 10.5 : 11.5,
                fontWeight: bold ? FontWeight.w900 : FontWeight.w800,
                color: color),
          ),
        ],
      ),
    );
  }

  /// Cellule éditable (mode édition — input numérique ambre du web).
  Widget _editAmountCell(String label, double value, ValueChanged<double> onEdit,
      {bool compact = false}) {
    final TextEditingController ctrl =
        TextEditingController(text: value == 0 ? '' : _trimNum(value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: compact ? 8 : 8.5, fontWeight: FontWeight.w800,
              color: _kAmber700, letterSpacing: 0.5),
        ),
        const SizedBox(height: 3),
        SizedBox(
          height: compact ? 32 : 38,
          child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                color: _kSlate900),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: _kAmber300, width: 1.4),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: _kAmber600, width: 1.6),
              ),
            ),
            onChanged: (String v) =>
                onEdit(double.tryParse(v.replaceAll(',', '.')) ?? 0),
          ),
        ),
      ],
    );
  }

  // ── Pagination serveur (sous-onglet détail uniquement) ──
  Widget _buildPagination() {
    if (_totalPages <= 1) return const SizedBox.shrink();
    return HelmCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '$_studentsTotal élève(s) · page $_currentPage/$_totalPages',
              style: const TextStyle(fontSize: 11, color: _kSlate500),
            ),
          ),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: _currentPage > 1
                  ? () { setState(() => _currentPage--); _load(); }
                  : null,
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.chevron_left, size: 16, color: _kSlate600),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: _currentPage < _totalPages
                  ? () { setState(() => _currentPage++); _load(); }
                  : null,
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.chevron_right, size: 16, color: _kSlate600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Buffer d'édition d'un élève (miroir de editBuffer web).
// ═══════════════════════════════════════════════════════════════════════════
class _StudentEdits {
  _StudentEdits({
    required this.inscriptionPaid,
    required this.reinscriptionPaid,
    required this.arrearPaid,
    required this.tuitionInstallments,
  });

  double inscriptionPaid;
  double reinscriptionPaid;
  double arrearPaid;
  Map<String, double> tuitionInstallments;
}

String _fmtDate(String iso) {
  if (iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return '';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _trimNum(double v) {
  final String s = v.toStringAsFixed(2);
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ IMPORT BILAN (miroir ImportBilanModal.tsx) — formats POINT (une feuille
// par classe, tranches P1..P6) et SIMPLE (plat), matching flou des élèves,
// aperçu détaillé puis exécution : une FinanceTransaction (type=PAYMENT) par
// élève valide, allouée FIFO sur les breakdowns.
// ═══════════════════════════════════════════════════════════════════════════

/// Ligne d'aperçu (BilanImportRow — collection-summary-import.service.ts).
class _BilanImportRow {
  const _BilanImportRow({
    required this.rowIndex,
    required this.sheetName,
    required this.className,
    required this.studentName,
    required this.arrear,
    required this.fraisGeneraux,
    required this.scolaritePayee,
    required this.total,
    required this.matchStatus,
    required this.matchScore,
    required this.resolvedStudentName,
    required this.isValid,
    required this.errors,
  });

  final int rowIndex;
  final String sheetName;
  final String className;
  final String studentName;
  final double arrear;
  final double fraisGeneraux;
  final double scolaritePayee;
  final double total;
  final String matchStatus; // MATCHED | FUZZY | NOT_FOUND
  final int matchScore;
  final String resolvedStudentName;
  final bool isValid;
  final List<String> errors;

  factory _BilanImportRow.fromJson(Map<String, dynamic> j) => _BilanImportRow(
        rowIndex: j['rowIndex'] is num ? (j['rowIndex'] as num).toInt() : 0,
        sheetName: '${j['sheetName'] ?? ''}',
        className: '${j['className'] ?? ''}',
        studentName: '${j['studentName'] ?? ''}',
        arrear: _d(j['arrear']),
        fraisGeneraux: _d(j['fraisGeneraux']),
        scolaritePayee: _d(j['scolaritePayee']),
        total: _d(j['total']),
        matchStatus: '${j['matchStatus'] ?? ''}',
        matchScore:
            j['matchScore'] is num ? (j['matchScore'] as num).toInt() : 0,
        resolvedStudentName: '${j['resolvedStudentName'] ?? ''}',
        isValid: j['isValid'] == true,
        errors: (j['errors'] as List<dynamic>? ?? <dynamic>[])
            .map((dynamic e) => '$e')
            .toList(),
      );
}

class _ImportBilanSheet extends StatefulWidget {
  const _ImportBilanSheet({
    required this.repo,
    required this.yearId,
    required this.onDone,
  });

  final _Repo repo;
  final String yearId;
  final VoidCallback onDone;

  @override
  State<_ImportBilanSheet> createState() => _ImportBilanSheetState();
}

class _ImportBilanSheetState extends State<_ImportBilanSheet> {
  String _step = 'select'; // select | preview | importing | done
  bool _loading = false;
  String _fileName = '';
  String? _fileDataUrl;

  List<_BilanImportRow> _rows = const <_BilanImportRow>[];
  int _totalRows = 0, _validRows = 0, _invalidRows = 0, _matched = 0;
  String _yearMismatch = '';
  Map<String, dynamic>? _result;
  String _runError = '';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.92),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _header(),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: _body(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.upload_file_outlined,
              size: 18, color: _kBlue700),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Importer un bilan (Excel)',
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w800,
                      color: _kSlate800),
                ),
                Text(
                  'Formats POINT (1 feuille/classe) ou SIMPLE (plat)',
                  style: TextStyle(fontSize: 11, color: _kSlate500),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20, color: _kSlate500),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(
          children: <Widget>[
            const CircularProgressIndicator(color: _kBlue700),
            const SizedBox(height: 14),
            Text(
              _step == 'importing'
                  ? 'Import en cours — création des encaissements…'
                  : 'Analyse du fichier…',
              style: const TextStyle(fontSize: 12.5, color: _kSlate600),
            ),
          ],
        ),
      );
    }
    switch (_step) {
      case 'preview':
        return _previewBody();
      case 'done':
        return _doneBody();
      default:
        return _selectBody();
    }
  }

  // ── Étape 1 : modèle + fichier ──────────────────────────────────────────
  Widget _selectBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF0F9FF),
            border: Border.all(color: const Color(0xFFBAE6FD)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Deux formats reconnus automatiquement :',
                style: TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w800,
                    color: _kSlate800),
              ),
              SizedBox(height: 6),
              Text(
                '• POINT — une feuille par classe, en-têtes lignes 4-5, '
                'tranches P1..P6, ligne TOTAL par feuille ;\n'
                '• SIMPLE — tableau plat (Noms | Arriéré | Inscription | '
                'Tranches 1-6 | Total).',
                style: TextStyle(fontSize: 12, height: 1.5,
                    color: _kSlate600),
              ),
              SizedBox(height: 6),
              Text(
                'À l\u2019exécution, un encaissement est créé par élève '
                'reconnu (rapprochement flou par nom).',
                style: TextStyle(fontSize: 12, height: 1.5,
                    color: _kSlate600),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: PillButton(
                label: 'Télécharger le modèle',
                icon: Icons.download_outlined,
                onPressed: _downloadTemplate,
                color: _kBlue700,
                bg: Colors.white,
                border: HelmPalette.borderInput,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PillButton(
                label: 'Choisir un fichier',
                icon: Icons.folder_open_outlined,
                onPressed: _pickFile,
                color: _kBlue700,
                bg: Colors.white,
                border: HelmPalette.borderInput,
              ),
            ),
          ],
        ),
        if (_fileName.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              border: Border.all(color: const Color(0xFFBBF7D0)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.check_circle_outline,
                    size: 15, color: Color(0xFF15803D)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _fileName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF15803D)),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_runError.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text(_runError,
              style:
                  const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: GradientButton(
            label: 'Analyser le fichier',
            icon: Icons.search_outlined,
            onPressed: _fileDataUrl != null ? _runPreview : null,
            gradient: const LinearGradient(
              colors: <Color>[_kBlue700, Color(0xFF1E3A8A)],
            ),
          ),
        ),
      ],
    );
  }

  // ── Étape 2 : aperçu (miroir colonnes web) ──────────────────────────────
  Widget _previewBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _kpi('Lignes', '$_totalRows'),
            const SizedBox(width: 8),
            _kpi('Valides', '$_validRows',
                color: const Color(0xFF15803D)),
            const SizedBox(width: 8),
            _kpi('Invalides', '$_invalidRows',
                color: const Color(0xFFB91C1C)),
            const SizedBox(width: 8),
            _kpi('Rapprochés', '$_matched',
                color: _kBlue700),
          ],
        ),
        if (_yearMismatch.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              border: Border.all(color: const Color(0xFFFDE68A)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '⚠️ Année détectée différente de l\u2019année cible '
              '($_yearMismatch). Vérifiez le fichier avant d\u2019importer.',
              style: const TextStyle(fontSize: 12, height: 1.45,
                  color: Color(0xFF92400E)),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Aperçu des lignes ($_totalRows)',
          style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w800, color: _kSlate800),
        ),
        const SizedBox(height: 8),
        ..._rows.map(_rowTile),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: GradientButton(
            label: 'Importer maintenant ($_validRows valides)',
            icon: Icons.check_circle_outline,
            onPressed: _validRows > 0 ? _runImport : null,
            gradient: const LinearGradient(
              colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: PillButton(
            label: 'Retour',
            icon: Icons.arrow_back_outlined,
            onPressed: () => setState(() => _step = 'select'),
            color: _kSlate600,
            bg: Colors.white,
            border: HelmPalette.borderInput,
          ),
        ),
      ],
    );
  }

  Widget _kpi(String label, String value, {Color? color}) {
    final Color c = color ?? _kSlate700;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: HelmPalette.borderInput),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                    color: c)),
            Text(label,
                style: const TextStyle(fontSize: 10, color: _kSlate500)),
          ],
        ),
      ),
    );
  }

  Widget _rowTile(_BilanImportRow r) {
    final Color badgeColor = r.matchStatus == 'MATCHED'
        ? const Color(0xFF15803D)
        : r.matchStatus == 'FUZZY'
            ? const Color(0xFFB45309)
            : const Color(0xFFB91C1C);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: r.isValid ? Colors.white : const Color(0xFFFFF7ED),
        border: Border.all(
            color: r.isValid
                ? HelmPalette.borderInput
                : const Color(0xFFFED7AA)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${r.matchStatus.isEmpty ? '—' : r.matchStatus}'
                  '${r.matchScore > 0 && r.matchStatus != 'NOT_FOUND' ? ' ${r.matchScore}%' : ''}',
                  style: TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w800,
                      color: badgeColor),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  r.resolvedStudentName.isNotEmpty
                      ? '${r.studentName} → ${r.resolvedStudentName}'
                      : r.studentName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w700,
                      color: _kSlate800),
                ),
              ),
              Text(
                '#${r.rowIndex}',
                style:
                    const TextStyle(fontSize: 10.5, color: _kSlate500),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              _info('Classe', r.className.isEmpty ? r.sheetName : r.className),
              _info('Feuille', r.sheetName),
              _info('Frais gén.', _trimNum(r.fraisGeneraux)),
              _info('Scolarité', _trimNum(r.scolaritePayee)),
              _info('Arriéré', _trimNum(r.arrear)),
              _info('Total', _trimNum(r.total)),
            ],
          ),
          if (r.errors.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              r.errors.join(' · '),
              style: const TextStyle(fontSize: 11, height: 1.4,
                  color: Color(0xFFB91C1C)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _info(String label, String value) {
    return Text.rich(
      TextSpan(
        text: '$label : ',
        style: const TextStyle(fontSize: 11, color: _kSlate500),
        children: <TextSpan>[
          TextSpan(
            text: value.isEmpty ? '—' : value,
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w700,
                color: _kSlate700),
          ),
        ],
      ),
    );
  }

  // ── Étape 3 : résultat ──────────────────────────────────────────────────
  Widget _doneBody() {
    final Map<String, dynamic> r = _result ?? const <String, dynamic>{};
    final int imported = _d(r['imported'] ?? r['created']).toInt();
    final int skipped = _d(r['skipped']).toInt();
    final List<dynamic> errors =
        r['errors'] as List<dynamic>? ?? const <dynamic>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF0FDF4),
            border: Border.all(color: const Color(0xFFBBF7D0)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.check_circle, size: 18,
                      color: Color(0xFF15803D)),
                  SizedBox(width: 8),
                  Text(
                    'Import terminé',
                    style: TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800,
                        color: Color(0xFF15803D)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Encaissements créés : $imported\n'
                'Lignes ignorées : $skipped\n'
                'Erreurs : ${errors.length}',
                style: const TextStyle(fontSize: 12.5, height: 1.55,
                    color: _kSlate700),
              ),
            ],
          ),
        ),
        if (errors.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          ...errors.take(20).map((dynamic e) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• ${e is Map ? (e['error'] ?? e['message'] ?? '$e') : '$e'}',
                  style: const TextStyle(fontSize: 11.5, height: 1.4,
                      color: Color(0xFFB91C1C)),
                ),
              )),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: GradientButton(
            label: 'Terminer',
            icon: Icons.done_all_outlined,
            onPressed: () => Navigator.of(context).pop(),
            gradient: const LinearGradient(
              colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
            ),
          ),
        ),
      ],
    );
  }

  // ── Actions ─────────────────────────────────────────────────────────────
  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontSize: 12.5)),
      backgroundColor:
          error ? const Color(0xFFDC2626) : const Color(0xFF047857),
    ));
  }

  Future<void> _downloadTemplate() async {
    setState(() => _loading = true);
    final Uint8List? bytes =
        await widget.repo.downloadImportTemplate(widget.yearId);
    if (!mounted) return;
    setState(() => _loading = false);
    if (bytes == null || bytes.isEmpty) {
      _snack('Modèle indisponible pour le moment.', error: true);
      return;
    }
    // ⭐ 2026-12-14 — « Télécharger » = ENREGISTRER (fichier réel dans
    //    Téléchargements, comme le navigateur web).
    final bool ok = await ExportService.saveToDownloads(
      bytes: bytes,
      fileName: 'modele_bilan_encaissements.xlsx',
    );
    if (!mounted) return;
    _snack(ok
        ? 'Modèle enregistré dans Téléchargements.'
        : 'Enregistrement impossible — vérifiez la mémoire du téléphone '
            'puis réessayez.', error: !ok);
  }

  // Sélection du fichier (même pattern que l'import de personnalisation).
  Future<void> _pickFile() async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
      //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'xls'],
      );
      if (result.isEmpty) return;
      final PlatformFile pf = result.single;
      String? path = pf.path;
      if ((path ?? '').isEmpty) path = pf.name;
      final List<int> bytes = await pf.readAsBytes();
      if (bytes.isEmpty) {
        _snack('Fichier vide ou illisible.', error: true);
        return;
      }
      final String ext =
          (pf.extension ?? path?.split('.').last ?? 'xlsx').toLowerCase();
      final String mime = ext == 'xls'
          ? 'application/vnd.ms-excel'
          : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      if (!mounted) return;
      setState(() {
        _fileName = pf.name;
        _fileDataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      _snack('Sélection impossible : $e', error: true);
    }
  }

  Future<void> _runPreview() async {
    if (_fileDataUrl == null) return;
    setState(() => _loading = true);
    try {
      final Map<String, dynamic> json =
          await widget.repo.importBilanPreview(_fileDataUrl!, widget.yearId);
      final List<_BilanImportRow> rows = _l(json['rows'])
          .whereType<Map<String, dynamic>>()
          .map(_BilanImportRow.fromJson)
          .toList();
      final Map<String, dynamic> summary =
          json['summary'] is Map<String, dynamic>
              ? json['summary'] as Map<String, dynamic>
              : const <String, dynamic>{};
      String mismatch = '';
      final dynamic ym = json['yearMismatch'];
      if (ym is Map) {
        final List<dynamic> mm =
            ym['mismatched'] as List<dynamic>? ?? const <dynamic>[];
        if (mm.isNotEmpty) {
          mismatch = mm
              .map((dynamic e) => e is Map
                  ? '${e['sheet']} : ${e['detected']}'
                  : '$e')
              .join(', ');
        }
      }
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _totalRows = _d(json['totalRows']).toInt();
        _validRows = _d(json['validRows']).toInt();
        _invalidRows = _d(json['invalidRows']).toInt();
        _matched = _d(summary['studentsMatched']).toInt();
        _yearMismatch = mismatch;
        _step = 'preview';
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack(e.message, error: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _snack('Erreur de validation : '
          '${e.toString().replaceFirst('Exception: ', '')}',
          error: true);
    }
  }

  Future<void> _runImport() async {
    if (_fileDataUrl == null) return;
    setState(() {
      _loading = true;
      _step = 'importing';
      _runError = '';
    });
    try {
      final Map<String, dynamic> json =
          await widget.repo.importBilanRun(_fileDataUrl!, widget.yearId);
      if (!mounted) return;
      setState(() {
        _result = json;
        _step = 'done';
        _loading = false;
      });
      widget.onDone();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _step = 'select';
        _runError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _step = 'select';
        _runError = 'Erreur d\u2019import : '
            '${e.toString().replaceFirst('Exception: ', '')}';
      });
    }
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import 'students_models.dart';
import 'students_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Contrôleur du module Élèves & Scolarité — charge les statistiques et les
// données par onglet à la demande (lazy), à l'image des hooks React Query.
// Les filtres serveur (recherche, statut, niveau, classe, année) sont
// appliqués par le backend comme sur la version web ; l'état local d'UI
// (sélections, onglets de tri, arbres déployés) reste dans chaque onglet.
// ═══════════════════════════════════════════════════════════════════════════

class StudentsState {
  final bool initialLoading;
  final bool refreshing;

  /// Onglet actif — ids identiques au web (`subModules.modules`).
  final String activeTab;

  final StudentStatistics? statistics;
  final List<ClassNode>? classes;
  final List<SchoolLevelOption>? schoolLevels;
  final List<YearOption>? years;

  // ── Liste des élèves (recherche + filtres + pagination serveur) ──
  final StudentPage? studentsPage;
  final String studentsSearch;
  final String studentsStatus;
  final String studentsLevelId;
  final String studentsClassId;
  final String studentsYearId;
  final bool studentsLoading;

  // ── Admissions ──
  final List<Admission>? admissions;
  final String admissionsFilter;
  final bool admissionsLoading;

  // ── Inscriptions ──
  final List<Enrollment>? enrollments;
  final bool enrollmentsLoading;

  const StudentsState({
    required this.initialLoading,
    required this.refreshing,
    required this.activeTab,
    this.statistics,
    this.classes,
    this.schoolLevels,
    this.years,
    this.studentsPage,
    this.studentsSearch = '',
    this.studentsStatus = '',
    this.studentsLevelId = '',
    this.studentsClassId = '',
    this.studentsYearId = '',
    this.studentsLoading = false,
    this.admissions,
    this.admissionsFilter = 'ALL',
    this.admissionsLoading = false,
    this.enrollments,
    this.enrollmentsLoading = false,
  });

  const StudentsState.initial()
      : this(initialLoading: true, refreshing: false, activeTab: 'dashboard');

  StudentsState copyWith({
    bool? initialLoading,
    bool? refreshing,
    String? activeTab,
    StudentStatistics? statistics,
    List<ClassNode>? classes,
    List<SchoolLevelOption>? schoolLevels,
    List<YearOption>? years,
    StudentPage? studentsPage,
    String? studentsSearch,
    String? studentsStatus,
    String? studentsLevelId,
    String? studentsClassId,
    String? studentsYearId,
    bool? studentsLoading,
    List<Admission>? admissions,
    String? admissionsFilter,
    bool? admissionsLoading,
    List<Enrollment>? enrollments,
    bool? enrollmentsLoading,
  }) {
    return StudentsState(
      initialLoading: initialLoading ?? this.initialLoading,
      refreshing: refreshing ?? this.refreshing,
      activeTab: activeTab ?? this.activeTab,
      statistics: statistics ?? this.statistics,
      classes: classes ?? this.classes,
      schoolLevels: schoolLevels ?? this.schoolLevels,
      years: years ?? this.years,
      studentsPage: studentsPage ?? this.studentsPage,
      studentsSearch: studentsSearch ?? this.studentsSearch,
      studentsStatus: studentsStatus ?? this.studentsStatus,
      studentsLevelId: studentsLevelId ?? this.studentsLevelId,
      studentsClassId: studentsClassId ?? this.studentsClassId,
      studentsYearId: studentsYearId ?? this.studentsYearId,
      studentsLoading: studentsLoading ?? this.studentsLoading,
      admissions: admissions ?? this.admissions,
      admissionsFilter: admissionsFilter ?? this.admissionsFilter,
      admissionsLoading: admissionsLoading ?? this.admissionsLoading,
      enrollments: enrollments ?? this.enrollments,
      enrollmentsLoading: enrollmentsLoading ?? this.enrollmentsLoading,
    );
  }
}

/// Les 12 onglets du web — labels exacts (`StudentsModulePage.tsx`).
const List<({String id, String fr, String en})> kStudentsTabs =
    <({String id, String fr, String en})>[
  (id: 'dashboard', fr: 'Tableau de Bord', en: 'Dashboard'),
  (id: 'admissions', fr: 'Admissions', en: 'Admissions'),
  (id: 'enrollments', fr: 'Inscriptions', en: 'Enrollment'),
  (id: 'assignments', fr: 'Affectations & Mouvements', en: 'Assignments & Movements'),
  (id: 'class-lists', fr: 'Liste des Élèves', en: 'Student Lists'),
  (id: 'movements', fr: 'Sorties & Abandons', en: 'Withdrawals & Dropouts'),
  (id: 'cards', fr: 'Cartes Scolaires', en: 'Student Cards'),
  (id: 'dossiers', fr: 'Dossiers Élèves', en: 'Student Files'),
  (id: 'families', fr: 'Familles', en: 'Families'),
  (id: 'transfers', fr: 'Transferts & Mobilité', en: 'Transfers & Mobility'),
  (id: 'certificates', fr: 'Certificats de Scolarité', en: 'Enrollment Certificates'),
  (id: 'educmaster', fr: 'Educmaster', en: 'Educmaster'),
];

/// Onglets déjà portés — les 12 onglets du web sont répliqués.
const Set<String> kStudentsPortedTabs = <String>{
  'dashboard', 'admissions', 'enrollments', 'class-lists', 'movements',
  'assignments', 'cards', 'dossiers', 'families', 'transfers',
  'certificates', 'educmaster',
};

class StudentsController extends StateNotifier<StudentsState> {
  StudentsController(this._repo, this._ref) : super(const StudentsState.initial()) {
    _bootstrap();
  }

  final StudentsRepository _repo;
  final Ref _ref;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  StudentsRepository get repo => _repo;

  Future<String?> _yearId() async {
    // ⭐ 2026-12-12 — CONTEXTE GLOBAL « année scolaire » (miroir
    //    AcademicYearContext web) : année active résolue au login, header
    //    x-academic-year-id injecté. Repli : année enrichie du tenant, puis
    //    GET /academic-years/current (endpoint API réparé).
    final AcademicYearState ys =
        await _ref.read(academicYearProvider.notifier).ensureResolved();
    final String? global = ys.yearId;
    if (global != null && global.isNotEmpty) return global;
    final String? enriched = _ref.read(authControllerProvider).tenant?.academicYearId;
    if (enriched != null && enriched.isNotEmpty) return enriched;
    // Secours : GET /academic-years/current (comme le tableau de pilotage).
    return _repo.activeYearId();
  }

  Future<void> _bootstrap() async {
    final String? yearId = await _yearId();
    if (_disposed) return;
    if (yearId == null || yearId.isEmpty) {
      state = state.copyWith(initialLoading: false);
      return;
    }
    // ⭐ 2026-12-12 (retour promoteur — « les données prennent quelques
    //    secondes pour charger ») — TOUT en parallèle : stats + classes +
    //    données de l'onglet actif (avant : 2 vagues séquentielles).
    await Future.wait(<Future<dynamic>>[
      () async {
        final List<dynamic> res = await Future.wait(<Future<dynamic>>[
          _repo.statistics(yearId),
          _repo.allClasses(yearId),
        ]);
        if (_disposed) return;
        state = state.copyWith(
          initialLoading: false,
          statistics: res[0] as StudentStatistics?,
          classes: res[1] as List<ClassNode>?,
          studentsYearId: state.studentsYearId.isEmpty ? '' : state.studentsYearId,
        );
      }(),
      () async {
        await loadTab(state.activeTab);
      }(),
    ]);
    if (_disposed) return;
    state = state.copyWith(initialLoading: false);
  }

  /// Année du contexte (avec secours), utilisée par les onglets pour leurs
  /// mutations. Exposée publique : les modals d'écriture en ont besoin.
  Future<String?> currentYearId() => _yearId();

  /// Changement d'onglet — charge les données à la demande (une fois).
  Future<void> selectTab(String tabId) async {
    if (state.activeTab == tabId) return;
    state = state.copyWith(activeTab: tabId);
    await loadTab(tabId);
  }

  Future<void> loadTab(String tabId) async {
    if (!kStudentsPortedTabs.contains(tabId)) return;
    switch (tabId) {
      case 'admissions':
        await _loadAdmissions();
        break;
      case 'enrollments':
        await _loadEnrollments();
        break;
      case 'class-lists':
        // Arbre par classe physique : mêmes sources que le web (all-classes
        // déjà chargées au bootstrap + enrollments pour la liste officielle).
        await _loadEnrollments();
        break;
      case 'movements':
        await loadStudents(reset: true, enrollmentScope: 'ALL');
        break;
      default:
        break;
    }
  }

  Future<void> _loadAdmissions({bool force = false}) async {
    if (!force && state.admissions != null && !state.admissionsLoading) return;
    state = state.copyWith(admissionsLoading: true);
    final String? yearId = await _yearId();
    if (yearId == null) {
      state = state.copyWith(admissionsLoading: false, admissions: const <Admission>[]);
      return;
    }
    final List<Admission>? list = await _repo.admissions(yearId);
    if (_disposed) return;
    state = state.copyWith(
        admissionsLoading: false,
        admissions: list ?? const <Admission>[]);
  }

  Future<void> _loadEnrollments({bool force = false}) async {
    if (!force && state.enrollments != null && !state.enrollmentsLoading) return;
    state = state.copyWith(enrollmentsLoading: true);
    final String? yearId = await _yearId();
    if (yearId == null) {
      state = state.copyWith(enrollmentsLoading: false, enrollments: const <Enrollment>[]);
      return;
    }
    final List<Enrollment>? list = await _repo.enrollments(yearId);
    if (_disposed) return;
    state = state.copyWith(
        enrollmentsLoading: false,
        enrollments: list ?? const <Enrollment>[]);
  }

  // ── Rechargements explicites (après mutation) ──

  Future<void> reloadStatistics() async {
    final String? yearId = await _yearId();
    if (yearId == null || _disposed) return;
    final StudentStatistics? stats = await _repo.statistics(yearId);
    if (_disposed) return;
    state = state.copyWith(statistics: stats);
  }

  Future<void> reloadAdmissions() async {
    await _loadAdmissions(force: true);
    await reloadStatistics();
  }

  Future<void> reloadEnrollments() async {
    await _loadEnrollments(force: true);
    await reloadStatistics();
  }

  Future<void> reloadStudents() async {
    await loadStudents(reset: true);
    await reloadStatistics();
  }

  Future<void> reloadAll() async {
    await _bootstrap();
  }

  /// Liste paginée des élèves — recherche/status/niveau/classe côté serveur
  /// (mêmes filtres que le web : schoolLevelId, classId, status, search,
  /// enrollmentScope).
  Future<void> loadStudents({
    bool reset = false,
    String? enrollmentScope,
    String? status,
    String? levelId,
    String? classId,
    String? yearId,
    int page = 1,
  }) async {
    state = state.copyWith(studentsLoading: true);
    final String? effectiveYear = yearId ?? await _yearId();
    if (effectiveYear == null) {
      state = state.copyWith(studentsLoading: false);
      return;
    }
    final StudentPage? p = await _repo.students(
      academicYearId: effectiveYear,
      page: page,
      limit: 50,
      status: status ?? state.studentsStatus,
      search: state.studentsSearch,
      classId: classId ?? state.studentsClassId,
      schoolLevelId: levelId ?? state.studentsLevelId,
      enrollmentScope: enrollmentScope ??
          (state.activeTab == 'movements' ? 'ALL' : null),
    );
    if (_disposed) return;
    state = state.copyWith(
      studentsLoading: false,
      studentsPage: p,
      studentsStatus: status ?? state.studentsStatus,
      studentsLevelId: levelId ?? state.studentsLevelId,
      studentsClassId: classId ?? state.studentsClassId,
    );
  }

  Future<void> searchStudents(String query) async {
    state = state.copyWith(studentsSearch: query);
    await loadStudents(page: 1);
  }

  Future<void> filterStudentsByStatus(String status) async {
    state = state.copyWith(studentsStatus: status);
    await loadStudents(page: 1);
  }

  Future<void> filterStudentsByLevel(String levelId) async {
    state = state.copyWith(studentsLevelId: levelId, studentsClassId: '');
    await loadStudents(page: 1, levelId: levelId, classId: '');
  }

  Future<void> filterStudentsByClass(String classId) async {
    state = state.copyWith(studentsClassId: classId);
    await loadStudents(page: 1, classId: classId);
  }

  Future<void> filterStudentsByYear(String yearId) async {
    state = state.copyWith(studentsYearId: yearId);
    await loadStudents(page: 1, yearId: yearId);
  }

  void filterAdmissions(String filter) {
    state = state.copyWith(admissionsFilter: filter);
  }

  /// Rechargement EXPLICITE (pull-to-refresh) — contourne le cache GET
  /// local (ApiClient.bypassCache) pour ramener de la donnée fraîche.
  Future<void> refresh() async {
    ApiClient.bypassCache = true;
    try {
      await _bootstrap();
    } finally {
      ApiClient.bypassCache = false;
    }
  }
}

final StateNotifierProvider<StudentsController, StudentsState>
    studentsModuleProvider =
    StateNotifierProvider<StudentsController, StudentsState>((Ref ref) {
  final StudentsRepository repo =
      StudentsRepository(ref.watch(apiClientProvider).dio);
  return StudentsController(repo, ref);
});

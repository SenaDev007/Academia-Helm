import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import 'students_models.dart';
import 'students_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Contrôleur du module Élèves & Scolarité — charge les statistiques et les
// données par onglet à la demande (lazy), à l'image des hooks React Query.
// ═══════════════════════════════════════════════════════════════════════════

class StudentsState {
  final bool initialLoading;
  final bool refreshing;

  /// Onglet actif — ids identiques au web (`subModules.modules`).
  final String activeTab;

  final StudentStatistics? statistics;
  final List<ClassOption>? classes;

  // ── Liste des élèves (recherche + pagination serveur) ──
  final StudentPage? studentsPage;
  final String studentsSearch;
  final String studentsStatus;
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
    this.studentsPage,
    this.studentsSearch = '',
    this.studentsStatus = '',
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
    List<ClassOption>? classes,
    StudentPage? studentsPage,
    String? studentsSearch,
    String? studentsStatus,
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
      studentsPage: studentsPage ?? this.studentsPage,
      studentsSearch: studentsSearch ?? this.studentsSearch,
      studentsStatus: studentsStatus ?? this.studentsStatus,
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
const List<({String id, String label})> kStudentsTabs = <({String id, String label})>[
  (id: 'dashboard', label: 'Tableau de Bord'),
  (id: 'admissions', label: 'Admissions'),
  (id: 'enrollments', label: 'Inscriptions'),
  (id: 'assignments', label: 'Affectations & Mouvements'),
  (id: 'class-lists', label: 'Liste des Élèves'),
  (id: 'movements', label: 'Sorties & Abandons'),
  (id: 'cards', label: 'Cartes Scolaires'),
  (id: 'dossiers', label: 'Dossiers Élèves'),
  (id: 'families', label: 'Familles'),
  (id: 'transfers', label: 'Transferts & Mobilité'),
  (id: 'certificates', label: 'Certificats de Scolarité'),
  (id: 'educmaster', label: 'Educmaster'),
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

  Future<String?> _yearId() async {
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
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      _repo.statistics(yearId),
      _repo.allClasses(yearId),
    ]);
    if (_disposed) return;
    state = state.copyWith(
      initialLoading: false,
      statistics: res[0] as StudentStatistics?,
      classes: res[1] as List<ClassOption>?,
    );
    // Données du Tableau de Bord prêtes → charge l'onglet actif.
    await loadTab(state.activeTab);
  }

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
        await loadStudents(reset: true);
        break;
      case 'movements':
        await loadStudents(reset: true, enrollmentScope: 'ALL', status: 'ACTIVE');
        break;
      default:
        break;
    }
  }

  Future<void> _loadAdmissions() async {
    if (state.admissions != null && !state.admissionsLoading) return;
    state = state.copyWith(admissionsLoading: true);
    final String? yearId = await _yearId();
    if (yearId == null) {
      state = state.copyWith(admissionsLoading: false, admissions: const <Admission>[]);
      return;
    }
    final List<Admission>? list = await _repo.admissions(yearId);
    if (_disposed) return;
    state = state.copyWith(admissionsLoading: false, admissions: list ?? const <Admission>[]);
  }

  Future<void> _loadEnrollments() async {
    if (state.enrollments != null && !state.enrollmentsLoading) return;
    state = state.copyWith(enrollmentsLoading: true);
    final String? yearId = await _yearId();
    if (yearId == null) {
      state = state.copyWith(enrollmentsLoading: false, enrollments: const <Enrollment>[]);
      return;
    }
    final List<Enrollment>? list = await _repo.enrollments(yearId);
    if (_disposed) return;
    state = state.copyWith(enrollmentsLoading: false, enrollments: list ?? const <Enrollment>[]);
  }

  /// Liste paginée des élèves — recherche/status/classId côté serveur.
  Future<void> loadStudents({
    bool reset = false,
    String? enrollmentScope,
    String? status,
    int page = 1,
  }) async {
    state = state.copyWith(studentsLoading: true);
    final String? yearId = await _yearId();
    if (yearId == null) {
      state = state.copyWith(studentsLoading: false);
      return;
    }
    final StudentPage? p = await _repo.students(
      academicYearId: yearId,
      page: page,
      limit: 50,
      status: status ?? state.studentsStatus,
      search: state.studentsSearch,
      enrollmentScope: enrollmentScope ?? (state.activeTab == 'movements' ? 'ALL' : null),
    );
    if (_disposed) return;
    state = state.copyWith(
      studentsLoading: false,
      studentsPage: p,
      studentsStatus: status ?? state.studentsStatus,
    );
    if (reset) {
      // reset non utilisé pour l'instant — garde la compat pagination.
    }
  }

  Future<void> searchStudents(String query) async {
    state = state.copyWith(studentsSearch: query);
    await loadStudents(page: 1);
  }

  Future<void> filterStudentsByStatus(String status) async {
    state = state.copyWith(studentsStatus: status);
    await loadStudents(page: 1);
  }

  void filterAdmissions(String filter) {
    state = state.copyWith(admissionsFilter: filter);
  }

  Future<void> refresh() => _bootstrap();
}

final StateNotifierProvider<StudentsController, StudentsState>
    studentsModuleProvider =
    StateNotifierProvider<StudentsController, StudentsState>((Ref ref) {
  final StudentsRepository repo =
      StudentsRepository(ref.watch(apiClientProvider).dio);
  return StudentsController(repo, ref);
});

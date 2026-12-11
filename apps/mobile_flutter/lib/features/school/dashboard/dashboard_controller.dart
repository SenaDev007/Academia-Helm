import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/session_store.dart';
import 'dashboard_models.dart';
import 'dashboard_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Contrôleur du Tableau de pilotage — orchestre les 10 sources de données
// du dashboard web PilotageDashboardV2, en parallèle, avec dégradation
// gracieuse par section (comme les hooks React Query du web).
// ═══════════════════════════════════════════════════════════════════════════

class DashboardState {
  /// Premier chargement : la page affiche des squelettes.
  final bool initialLoading;

  /// Rafraîchissement utilisateur : les données restent visibles.
  final bool refreshing;

  /// Aucune année scolaire résoluble → panneau ambre (comme le web).
  final bool noAcademicYear;

  final String? academicYearId;
  final String? academicYearName;

  final ConsolidatedReport? consolidated;
  final StudentsStatistics? studentsStats;
  final FinanceKpis? financeKpis;
  final TodayRevenue? todayRevenue;
  final OverviewData? overview;
  final HROverviewData? hrOverview;
  final AgeDistributionData? ageDistribution;
  final GradeAnalyticsData? gradeAnalytics;
  final TuitionPersonalizationsData? tuition;
  final List<DashboardAlert>? orionAlerts;

  const DashboardState({
    required this.initialLoading,
    required this.refreshing,
    required this.noAcademicYear,
    this.academicYearId,
    this.academicYearName,
    this.consolidated,
    this.studentsStats,
    this.financeKpis,
    this.todayRevenue,
    this.overview,
    this.hrOverview,
    this.ageDistribution,
    this.gradeAnalytics,
    this.tuition,
    this.orionAlerts,
  });

  const DashboardState.initial()
      : this(
          initialLoading: true,
          refreshing: false,
          noAcademicYear: false,
        );

  DashboardState copyWith({
    bool? initialLoading,
    bool? refreshing,
    bool? noAcademicYear,
    String? academicYearId,
    String? academicYearName,
    bool clearYear = false,
    ConsolidatedReport? consolidated,
    StudentsStatistics? studentsStats,
    FinanceKpis? financeKpis,
    TodayRevenue? todayRevenue,
    OverviewData? overview,
    HROverviewData? hrOverview,
    AgeDistributionData? ageDistribution,
    GradeAnalyticsData? gradeAnalytics,
    TuitionPersonalizationsData? tuition,
    List<DashboardAlert>? orionAlerts,
  }) {
    return DashboardState(
      initialLoading: initialLoading ?? this.initialLoading,
      refreshing: refreshing ?? this.refreshing,
      noAcademicYear: noAcademicYear ?? this.noAcademicYear,
      academicYearId: clearYear ? null : (academicYearId ?? this.academicYearId),
      academicYearName:
          clearYear ? null : (academicYearName ?? this.academicYearName),
      consolidated: consolidated ?? this.consolidated,
      studentsStats: studentsStats ?? this.studentsStats,
      financeKpis: financeKpis ?? this.financeKpis,
      todayRevenue: todayRevenue ?? this.todayRevenue,
      overview: overview ?? this.overview,
      hrOverview: hrOverview ?? this.hrOverview,
      ageDistribution: ageDistribution ?? this.ageDistribution,
      gradeAnalytics: gradeAnalytics ?? this.gradeAnalytics,
      tuition: tuition ?? this.tuition,
      orionAlerts: orionAlerts ?? this.orionAlerts,
    );
  }
}

class DashboardController extends StateNotifier<DashboardState> {
  DashboardController(this._repo, this._ref) : super(const DashboardState.initial()) {
    load();
  }

  final DashboardRepository _repo;
  final Ref _ref;

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Chargement complet — appelé à l'ouverture et via « Actualiser ».
  Future<void> load() async {
    final TenantModel? tenant = _ref.read(authControllerProvider).tenant;
    if (tenant == null || tenant.id.isEmpty) {
      state = state.copyWith(initialLoading: false, noAcademicYear: true, clearYear: true);
      return;
    }

    // ── Résolution de l'année académique ──
    // ⭐ 2026-12-12 — CONTEXTE GLOBAL « année scolaire » (miroir
    //    AcademicYearContext web) : année active du tenant résolue au login
    //    (sel + réseau /settings/academic-years) et injectée dans toutes
    //    les requêtes (header x-academic-year-id). Priorité au contexte
    //    global, repli sur l'année enrichie du tenant (select-tenant),
    //    puis sur GET /academic-years/current (endpoint API réparé).
    final AcademicYearState ys =
        await _ref.read(academicYearProvider.notifier).ensureResolved();
    String? yearId = ys.yearId ?? tenant.academicYearId;
    String? yearName = ys.yearName ?? tenant.academicYearName;
    if (yearId == null || yearId.isEmpty) {
      final ActiveYear? active = await _repo.activeYear();
      yearId = active?.id;
      yearName = active?.name ?? yearName;
    }
    if (_disposed) return;

    if (yearId == null || yearId.isEmpty) {
      state = state.copyWith(
        initialLoading: false,
        noAcademicYear: true,
        clearYear: true,
        academicYearName: yearName,
      );
      return;
    }

    state = state.copyWith(
      initialLoading: state.consolidated == null,
      refreshing: state.consolidated != null,
      noAcademicYear: false,
      academicYearId: yearId,
      academicYearName: yearName,
    );

    // ── Les 9 requêtes partent en parallèle, comme le web (React Query) ──
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      _repo.consolidatedReport(yearId),
      _repo.studentsStatistics(yearId),
      _repo.financeKpis(yearId),
      _repo.todayRevenue(),
      _repo.overview(yearId),
      _repo.hrOverview(tenant.id, yearId),
      _repo.ageDistribution(tenant.id, yearId),
      _repo.gradeAnalytics(tenant.id, yearId),
      _repo.tuitionPersonalizations(yearId),
      _repo.orionAlerts(yearId),
    ]);
    if (_disposed) return;

    state = state.copyWith(
      initialLoading: false,
      refreshing: false,
      noAcademicYear: false,
      academicYearId: yearId,
      academicYearName: yearName,
      consolidated: results[0] as ConsolidatedReport?,
      studentsStats: results[1] as StudentsStatistics?,
      financeKpis: results[2] as FinanceKpis?,
      todayRevenue: results[3] as TodayRevenue?,
      overview: results[4] as OverviewData?,
      hrOverview: results[5] as HROverviewData?,
      ageDistribution: results[6] as AgeDistributionData?,
      gradeAnalytics: results[7] as GradeAnalyticsData?,
      tuition: results[8] as TuitionPersonalizationsData?,
      orionAlerts: results[9] as List<DashboardAlert>?,
    );
  }

  /// Bouton « Actualiser » — relance tout en gardant les données visibles.
  Future<void> refresh() => load();
}

/// Provider famille par tenant — recréé à l'entrée dans une école.
final StateNotifierProvider<DashboardController, DashboardState>
    pilotageDashboardProvider = StateNotifierProvider<
        DashboardController, DashboardState>((Ref ref) {
  final SessionStore store = ref.watch(sessionStoreProvider);
  final DashboardRepository repo = DashboardRepository(
    ref.watch(apiClientProvider).dio,
    store,
  );
  return DashboardController(repo, ref);
});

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

    // ── ⭐ 2026-12-12 — CHARGEMENT PROGRESSIF (retour promoteur : « les
    //    données prennent quelques secondes avant de s'afficher, si ça
    //    pouvait être plus fluide ») : les 10 requêtes partent EN
    //    PARALLÈLE (comme les 10 hooks React Query du web) mais chaque
    //    section se peint DÈS SA PROPRE RÉPONSE — plus d'attente du plus
    //    lent avant d'afficher quoi que ce soit. La bannière « chargement »
    //    reste tant qu'au moins une requête est en vol.
    int pending = 0;
    void begin() {
      pending++;
    }

    void end() {
      pending--;
      if (!_disposed && pending <= 0) {
        state = state.copyWith(initialLoading: false, refreshing: false);
      }
    }

    Future<void> run(Future<dynamic> job, void Function(dynamic) assign) async {
      begin();
      try {
        // ⭐ 2026-12-13 (retour promoteur : « tout le reste de la page est
        //    grise, ça n'affiche plus rien ») — un endpoint qui répond en
        //    plusieurs minutes maintenait les squelettes gris pendant tout
        //    ce temps. Timeout dur de 20 s par section : au-delà, la section
        //    s'affiche vide/comme terminée et la page cesse de « charger ».
        final dynamic value = await job.timeout(const Duration(seconds: 20));
        if (!_disposed) assign(value);
      } catch (_) {
        // Échec silencieux ou timeout — la section s'affiche vide
        // (stratégie du web).
      } finally {
        end();
      }
    }

    // Les requêtes démarrent toutes immédiatement (l'await est à
    // l'intérieur de run, pas séquentiel ici).
    run(_repo.consolidatedReport(yearId),
        (dynamic v) => state = state.copyWith(consolidated: v as ConsolidatedReport?));
    run(_repo.studentsStatistics(yearId),
        (dynamic v) => state = state.copyWith(studentsStats: v as StudentsStatistics?));
    run(_repo.financeKpis(yearId),
        (dynamic v) => state = state.copyWith(financeKpis: v as FinanceKpis?));
    run(_repo.todayRevenue(),
        (dynamic v) => state = state.copyWith(todayRevenue: v as TodayRevenue?));
    run(_repo.overview(yearId),
        (dynamic v) => state = state.copyWith(overview: v as OverviewData?));
    run(_repo.hrOverview(tenant.id, yearId),
        (dynamic v) => state = state.copyWith(hrOverview: v as HROverviewData?));
    run(_repo.ageDistribution(tenant.id, yearId),
        (dynamic v) => state = state.copyWith(ageDistribution: v as AgeDistributionData?));
    run(_repo.gradeAnalytics(tenant.id, yearId),
        (dynamic v) => state = state.copyWith(gradeAnalytics: v as GradeAnalyticsData?));
    run(_repo.tuitionPersonalizations(yearId),
        (dynamic v) => state = state.copyWith(tuition: v as TuitionPersonalizationsData?));
    run(_repo.orionAlerts(yearId),
        (dynamic v) => state = state.copyWith(orionAlerts: v as List<DashboardAlert>?));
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

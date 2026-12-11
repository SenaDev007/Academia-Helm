import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';
import 'exams_tab_analytics.dart';
import 'exams_tab_audit.dart';
import 'exams_tab_bulletins.dart';
import 'exams_tab_dashboard.dart';
import 'exams_tab_distinction.dart';
import 'exams_tab_educmaster_import.dart';
import 'exams_tab_evaluations.dart';
import 'exams_tab_grades.dart';
import 'exams_tab_national.dart';
import 'exams_tab_proc_verbal.dart';
import 'exams_tab_promotion.dart';
import 'exams_tab_recap.dart';
import 'exams_tab_registre.dart';
// ⭐ 2026-12-12 — Rattrapage absence/maladie (onglet après Déverrouillage)
import 'exams_tab_retakes.dart';
import 'exams_tab_settings.dart';
import 'exams_tab_unlock.dart';
import 'exams_tab_validation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens, Notes & Bulletins — réplique de `sub-modules.ts` (web).
//
// En-tête : « Examens, Notes & Bulletins » — « Évaluations, saisie,
// validation, bulletins et promotions » + 4 KPIs d'en-tête mappés depuis
// GET /institutional-exams/dashboard/kpi (totalEvaluations, pendingValidation,
// missingGradesCount, completionRate).
// 16 onglets avec les labels exacts du web ; chaque onglet est autonome et
// charge ses propres données (mêmes endpoints NestJS que le web).
// ═══════════════════════════════════════════════════════════════════════════

/// Les 16 onglets du web — labels exacts (`sub-modules.ts`).
const List<({String id, String label})> kExamsTabs = <({String id, String label})>[
  (id: 'dashboard', label: 'Tableau de bord'),
  (id: 'evaluations', label: 'Évaluations'),
  (id: 'grades', label: 'Saisie des notes'),
  (id: 'validation', label: 'Validation'),
  (id: 'unlock-requests', label: 'Déverrouillage'),
  // ⭐ 2026-12-12 — Rattrapage absence/maladie : JUSTE APRÈS Déverrouillage
  // (demande promoteur) — même organisation que la Saisie des notes ; seuls
  // les élèves ABSENT/SICK y apparaissent ; validation directe sans demande
  // de déverrouillage, verrouillage ensuite (administration seule) ; note
  // reportée automatiquement dans registre/bulletins.
  (id: 'retakes', label: 'Rattrapage'),
  (id: 'registre', label: 'Registre des notes'),
  (id: 'term-recap', label: 'Récapitulatif trimestriel'),
  (id: 'bulletins', label: 'Bulletins'),
  (id: 'educmaster-import', label: 'Importation Educmaster'),
  (id: 'distinction', label: 'Distinction'),
  (id: 'proc-verbal', label: 'Procès-verbal'),
  (id: 'promotion', label: 'Promotion & Redoublement'),
  (id: 'analytics', label: 'Statistiques'),
  (id: 'national-exams', label: 'Examens nationaux'),
  (id: 'audit', label: 'Audit'),
  (id: 'settings', label: 'Paramètres'),
];

class ExamsModuleScreen extends ConsumerStatefulWidget {
  const ExamsModuleScreen({super.key});

  @override
  ConsumerState<ExamsModuleScreen> createState() => _ExamsModuleScreenState();
}

class _ExamsModuleScreenState extends ConsumerState<ExamsModuleScreen> {
  String _activeTab = 'dashboard';

  // ── KPIs d'en-tête (GET /institutional-exams/dashboard/kpi) ──
  bool _kpiLoading = true;
  num? _totalEvaluations;
  num? _pendingValidation;
  num? _missingGrades;
  num? _completionRate;

  @override
  void initState() {
    super.initState();
    _loadKpis();
  }

  Future<void> _loadKpis() async {
    setState(() => _kpiLoading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() => _kpiLoading = false);
        return;
      }
      final ExamsRepository repo =
          ExamsRepository(ref.read(apiClientProvider).dio);
      final Map<String, dynamic>? kpi = await repo.dashboardKpi(year);
      if (!mounted) return;
      setState(() {
        _totalEvaluations = kpi?['totalEvaluations'] as num?;
        _pendingValidation = kpi?['pendingValidation'] as num?;
        _missingGrades = kpi?['missingGradesCount'] as num?;
        _completionRate = kpi?['completionRate'] as num?;
        _kpiLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _kpiLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête du module (comme le web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Examens, Notes & Bulletins',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Évaluations, saisie, validation, bulletins et promotions',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── KPIs d'en-tête (mapping exact du web) ──
        _HeaderKpis(
          loading: _kpiLoading,
          totalEvaluations: _totalEvaluations,
          pendingValidation: _pendingValidation,
          missingGrades: _missingGrades,
          completionRate: _completionRate,
        ),
        const SizedBox(height: 12),

        // ── Barre d'onglets scrollable (labels exacts web) ──
        _TabBar(
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(
          child: _TabContent(
            active: _activeTab,
            onKpiRefresh: _loadKpis,
            onNavigate: (String id) => setState(() => _activeTab = id),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// KPIs d'en-tête — mêmes libellés et mapping que le dashboard web.
// ─────────────────────────────────────────────────────────────────────────────
class _HeaderKpis extends StatelessWidget {
  const _HeaderKpis({
    required this.loading,
    this.totalEvaluations,
    this.pendingValidation,
    this.missingGrades,
    this.completionRate,
  });

  final bool loading;
  final num? totalEvaluations;
  final num? pendingValidation;
  final num? missingGrades;
  final num? completionRate;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: ShimmerBox(width: double.infinity, height: 64, radius: 14),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Évaluations',
                  value: '${totalEvaluations ?? 0}',
                  icon: Icons.calendar_month,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'À valider',
                  value: '${pendingValidation ?? 0}',
                  icon: Icons.hourglass_top,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Notes manquantes',
                  value: '${missingGrades ?? 0}',
                  icon: Icons.edit_note,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'Complétion',
                  value: '${_fmtRate(completionRate)}%',
                  icon: Icons.verified_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _fmtRate(num? v) {
    if (v == null) return '0';
    // completionRate peut être 0..1 ou 0..100 selon le backend.
    final num n = v <= 1 ? v * 100 : v;
    return n % 1 == 0 ? '${n.toInt()}' : n.toStringAsFixed(1);
  }
}

class _HeaderKpi extends StatelessWidget {
  const _HeaderKpi({
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: fg.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement (style module Finances).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends StatelessWidget {
  const _TabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kExamsTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label}) tab = kExamsTabs[i];
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Center(
                  child: Text(
                    tab.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: isActive ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Aiguillage des onglets.
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({
    required this.active,
    required this.onKpiRefresh,
    this.onNavigate,
  });

  final String active;
  final VoidCallback onKpiRefresh;
  final ValueChanged<String>? onNavigate;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'dashboard':
        return ExamsDashboardTab(onNavigate: onNavigate);
      case 'evaluations':
        return const ExamsEvaluationsTab();
      case 'grades':
        return const ExamsGradesTab();
      case 'validation':
        return const ExamsValidationTab();
      case 'unlock-requests':
        return const ExamsUnlockTab();
      case 'retakes':
        return const ExamsRetakesTab();
      case 'registre':
        return const ExamsRegistreTab();
      case 'term-recap':
        return const ExamsRecapTab();
      case 'bulletins':
        return const ExamsBulletinsTab();
      case 'educmaster-import':
        return const ExamsEducmasterImportTab();
      case 'distinction':
        return const ExamsDistinctionTab();
      case 'proc-verbal':
        return const ExamsProcVerbalTab();
      case 'promotion':
        return const ExamsPromotionTab();
      case 'analytics':
        return const ExamsAnalyticsTab();
      case 'national-exams':
        return const ExamsNationalTab();
      case 'audit':
        return const ExamsAuditTab();
      case 'settings':
        return const ExamsSettingsTab();
      default:
        return const ExamsDashboardTab();
    }
  }
}

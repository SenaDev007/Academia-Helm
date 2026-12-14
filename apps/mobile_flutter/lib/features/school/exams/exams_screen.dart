import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'exams_scope.dart';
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
// Module Examens, Notes & Bulletins — transposition Flutter du layout web
// `src/app/app/exams/layout.tsx` (V10 — standard bilingue).
//
// ⭐ FLUX EXACT DU WEB (exigence promoteur 2026-12-12) :
//   1. Clic sur « Examens » dans la sidebar → ÉTAPE 1 : SÉLECTEUR DE NIVEAU
//      SCOLAIRE (cartes FR + miroirs EN, badge linguistique, description du
//      barème) — la piste linguistique est DÉDUITE du niveau
//      (NURSERY/PRIMARY → EN, MATERNELLE/PRIMAIRE/SECONDAIRE → FR) ;
//   2. Sélection d'un niveau → bandeau de portée (ScopeBar) + onglets du
//      module dans la langue du niveau ;
//   3. Tous les onglets consomment la MÊME portée (examScopeProvider) → les
//      données sont STRICTEMENT séparées : maternelle ne montre QUE
//      maternelle, nursery QUE nursery, secondaire QUE secondaire, etc.
//
// Visibilité des onglets (miroir useExamSubModules web) :
//   • « Récapitulatif trimestriel » → piste ANGLOPHONE uniquement ;
//   • « Examens nationaux » → FR + PRIMAIRE/SECONDAIRE uniquement ;
//   • « Promotion & Redoublement » et « Distinction » → masqués en piste EN ;
//   • libellés EN pour les niveaux anglophones (SUB_MODULE_LABELS_EN web).
// ═══════════════════════════════════════════════════════════════════════════

/// Les 17 onglets du web — ids + libellés FR exacts (`sub-modules.ts`).
/// Les libellés affichés suivent la piste (examLabels EN) et certains onglets
/// sont filtrés selon le niveau (voir _visibleTabs).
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

/// Libellés EN des onglets (miroir SUB_MODULE_LABELS_EN web).
/// ⭐ 2026-12-15 — 'retakes' : « Make-up Exams » (même terminologie que la
///    fiche RetakeSheet — « rattrapage » n'a pas ce sens en anglais scolaire).
const Map<String, String> kExamsTabsLabelsEN = <String, String>{
  'dashboard': 'Dashboard',
  'evaluations': 'Assessments',
  'grades': 'Grading',
  'validation': 'Validation',
  'unlock-requests': 'Unlock Requests',
  'retakes': 'Make-up Exams',
  'registre': 'Grades Register',
  'term-recap': 'Termly Recap',
  'bulletins': 'Report Cards',
  'educmaster-import': 'EduMaster Import',
  'distinction': 'Distinction',
  'proc-verbal': 'Proceedings',
  'promotion': 'Promotion',
  'analytics': 'Statistics',
  'national-exams': 'National Exams',
  'audit': 'Audit',
  'settings': 'Settings',
};

/// Filtre des onglets selon la piste linguistique — miroir EXACT de
/// useExamSubModules web :
///   • term-recap → EN uniquement (First CA + Second CA + Exam = /100) ;
///   • national-exams → FR + PRIMAIRE/SECONDAIRE uniquement (CEP/BEPC/Bac/CAP
///     ne concernent pas Maternelle ni les pistes anglophones) ;
///   • promotion + distinction → masqués en EN (2026-10-06 web) ;
///   • educmaster-import → masqué en EN (2026-12-15 — la plateforme nationale
///     Educ Master / MEMP ne concerne que le système francophone).
List<({String id, String label})> _visibleTabs(ExamScope scope) {
  final bool isEN = scope.isEN;
  final String upper = scope.levelCode.toUpperCase();
  final bool nationalVisible =
      !isEN && (upper == 'PRIMAIRE' || upper == 'SECONDAIRE');
  return kExamsTabs.where((({String id, String label}) m) {
    if (m.id == 'term-recap') return isEN;
    if (m.id == 'national-exams') return nationalVisible;
    if (m.id == 'promotion' && isEN) return false;
    if (m.id == 'distinction' && isEN) return false;
    if (m.id == 'educmaster-import' && isEN) return false;
    return true;
  }).map((({String id, String label}) m) {
    final String? en = isEN ? kExamsTabsLabelsEN[m.id] : null;
    return (id: m.id, label: en ?? m.label);
  }).toList();
}

class ExamsModuleScreen extends ConsumerStatefulWidget {
  const ExamsModuleScreen({super.key});

  @override
  ConsumerState<ExamsModuleScreen> createState() => _ExamsModuleScreenState();
}

class _ExamsModuleScreenState extends ConsumerState<ExamsModuleScreen> {
  String _activeTab = 'dashboard';

  void _changeLevel() async {
    await ref.read(examScopeProvider.notifier).clearScope();
    if (mounted) setState(() => _activeTab = 'dashboard');
  }

  @override
  Widget build(BuildContext context) {
    final ExamScopeState st = ref.watch(examScopeProvider);
    final ExamScope? scope = st.scope;

    // ── ÉTAPE 1 : sélection du niveau scolaire (miroir web step === 'level').
    if (scope == null) {
      return const ExamLevelSelector();
    }

    // ── ÉTAPE 2 : module complet dans la portée sélectionnée.
    final List<({String id, String label})> tabs = _visibleTabs(scope);
    // Garde-fou : si l'onglet actif est filtré pour ce niveau (ex. onglet
    // « Récapitulatif trimestriel » puis bascule vers un niveau FR), revenir
    // au tableau de bord.
    if (!tabs.any((({String id, String label}) t) => t.id == _activeTab)) {
      _activeTab = 'dashboard';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Bandeau de portée (Niveau actif · Système · Changer de niveau) ──
        ExamScopeBar(onChangeLevel: _changeLevel),
        const SizedBox(height: 6),

        // ── Barre d'onglets scrollable (libellés dans la langue du niveau) ──
        _TabBar(
          active: _activeTab,
          tabs: tabs,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 8),

        // ── Contenu (chaque onglet consomme examScopeProvider lui-même) ──
        Expanded(
          child: _TabContent(
            active: _activeTab,
            onNavigate: (String id) => setState(() => _activeTab = id),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement (style module Finances).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.active,
    required this.tabs,
    required this.onSelect,
  });

  final String active;
  final List<({String id, String label})> tabs;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label}) tab = tabs[i];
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
    this.onNavigate,
  });

  final String active;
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

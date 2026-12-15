import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart' show FadeSlideIn;
import 'pedagogy_shared.dart';
import 'pedagogy_tab_annual_planning.dart';
import 'pedagogy_tab_dashboard.dart';
import 'pedagogy_tab_materials.dart';
import 'pedagogy_tab_space.dart';
import 'pedagogy_tab_subjects.dart';
import 'pedagogy_tab_teachers.dart';
import 'pedagogy_tab_timetables.dart';
import 'pedagogy_tab_validation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Organisation Pédagogique — réplique de `pedagogy-tabs.tsx` (web).
//
// En-tête : « Organisation Pédagogique » — « Structure, matières, EDT,
// planification et validation des documents pédagogiques ».
// 10 onglets avec les labels exacts du web (piste FR + 2 onglets piste EN) ;
// l'onglet « Gestion de salle » masqué côté web (hidden: true) n'est pas
// repris. Chaque onglet est autonome et charge ses propres données (mêmes
// endpoints NestJS que le web).
// ═══════════════════════════════════════════════════════════════════════════

/// Les 10 onglets du web — labels exacts (`pedagogy-tabs.tsx`, hors hidden).
const List<({String id, String label})> kPedagogyTabs =
    <({String id, String label})>[
  (id: 'dashboard', label: 'Dashboard'),
  (id: 'subjects', label: 'Matières & programmes'),
  (id: 'teachers-academic', label: 'Enseignants & Affectations'),
  (id: 'timetables', label: 'Emploi du temps'),
  (id: 'annual-planning', label: 'Planification annuelle'),
  (id: 'pedagogical-materials', label: 'Matériel Pédagogique'),
  (id: 'teacher-space', label: 'Espace Pédagogie'),
  (id: 'director-space', label: 'Validation Direction'),
  (id: 'teacher-space-en', label: 'Pedagogical Space'),
  (id: 'director-space-en', label: 'Director Validation'),
];

class PedagogyModuleScreen extends ConsumerStatefulWidget {
  const PedagogyModuleScreen({super.key, this.initialTab});

  final String? initialTab;

  @override
  ConsumerState<PedagogyModuleScreen> createState() => _PedagogyModuleScreenState();
}

class _PedagogyModuleScreenState extends ConsumerState<PedagogyModuleScreen> {
  String _activeTab = 'dashboard';
  // ⭐ 2026-12-15 (retour promoteur) — les 2 onglets piste EN (« Pedagogical
  //    Space » / « Director Validation ») n'apparaissent que pour les écoles
  //    BILINGUES (mode activé dans Paramètres → Option bilingue). Même règle
  //    que le web (getVisiblePedagogyTabs opts.bilingualEnabled).
  bool _bilingual = true; // fail-open : on affiche tant que le check n'a pas répondu

  @override
  void initState() {
    super.initState();
    final String? t = widget.initialTab;
    if (t != null && kPedagogyTabs.any((({String id, String label}) e) => e.id == t)) {
      _activeTab = t;
    }
    _checkBilingual();
  }

  Future<void> _checkBilingual() async {
    final bool enabled = await pedaBilingualEnabled(ref);
    if (!mounted) return;
    setState(() => _bilingual = enabled);
    // Onglet actif devenu invisible (école non bilingue) → retour Dashboard.
    if (!_bilingual &&
        (_activeTab == 'teacher-space-en' || _activeTab == 'director-space-en')) {
      _activeTab = 'dashboard';
    }
  }

  /// Onglets visibles — miroir `getVisiblePedagogyTabs` web : l'onglet
  /// « Planification annuelle » (maternellePrimaireOnly) est masqué pour un
  /// compte restreint au SEUL secondaire sans accès global (⭐ 2026-12-11
  /// parité 1:1 — le web le masquait, le mobile l'affichait toujours).
  /// ⭐ 2026-12-15 — les onglets piste EN sont réservés aux écoles bilingues.
  List<({String id, String label})> _visibleTabs() {
    final bool hideMatPri = pedaHideMatPrimaireOnly(ref);
    return kPedagogyTabs
        .where((({String id, String label}) t) =>
            !(t.id == 'annual-planning' && hideMatPri) &&
            !(hideEnTabs && (t.id == 'teacher-space-en' || t.id == 'director-space-en')))
        .toList();
  }

  bool get hideEnTabs => !_bilingual;

  @override
  Widget build(BuildContext context) {
    final String role = ref.watch(authControllerProvider).user?.role ?? '';
    final bool isTeacher = role.trim().toUpperCase().startsWith('TEACHER');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête du module (comme le web) — motion d'entrée ──
        FadeSlideIn(
          child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Organisation Pédagogique',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                isTeacher
                    ? 'Espace pédagogique enseignant — classes, cahiers, fiches'
                    : 'Structure, matières, EDT, planification et validation',
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
          ),
        ),
        const SizedBox(height: 12),

        // ── Barre d'onglets scrollable (labels exacts web + filtrage niveau) ──
        _TabBar(
          tabs: _visibleTabs(),
          active: _visibleTabs().any((({String id, String label}) t) => t.id == _activeTab)
              ? _activeTab
              : 'dashboard',
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(child: _TabContent(active: _activeTab, onSelectTab: (String id) => setState(() => _activeTab = id))),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement (style module RH).
// ⭐ 2026-12-11 — la liste d'onglets est passée par l'écran (filtrage niveau
//    secondaire-only, miroir getVisiblePedagogyTabs web).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends StatelessWidget {
  const _TabBar({required this.tabs, required this.active, required this.onSelect});

  final List<({String id, String label})> tabs;
  final String active;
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
// Aiguillage des onglets. Les 2 onglets de la piste anglophone
// (teacher-space-en / director-space-en) partagent les mêmes endpoints et
// workspaces que la piste FR (référence unique, comme le web).
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.active, required this.onSelectTab});

  final String active;
  final ValueChanged<String> onSelectTab;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'dashboard':
        return PedagogyDashboardTab(
          onNavigateTab: onSelectTab,
        );
      case 'subjects':
        return const PedagogySubjectsTab();
      case 'teachers-academic':
        return const PedagogyTeachersTab();
      case 'timetables':
        return const PedagogyTimetablesTab();
      case 'annual-planning':
        return const PedagogyAnnualPlanningTab();
      case 'pedagogical-materials':
        return const PedagogyMaterialsTab();
      case 'teacher-space':
        return const PedagogySpaceTab();
      case 'teacher-space-en':
        return const PedagogySpaceTab(isEnglishTrack: true);
      case 'director-space':
        return const PedagogyValidationTab();
      case 'director-space-en':
        return const PedagogyValidationTab(isEnglishTrack: true);
      default:
        return const PedagogyDashboardTab();
    }
  }
}

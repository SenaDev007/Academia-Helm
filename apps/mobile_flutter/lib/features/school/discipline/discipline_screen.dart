import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart' show FadeSlideIn;
import 'discipline_repository.dart';
import 'discipline_sheets.dart';
import 'discipline_shared.dart';
import 'discipline_tab_conduct.dart';
import 'discipline_tab_rules.dart';
import 'discipline_tab_sanctions.dart';
import 'package:flutter/foundation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — réplique de `DisciplineWorkspace.tsx` (web).
//
// En-tête : « Discipline & Vie Scolaire » — « Sanctions, compteur de conduite
// et présences — organisé par niveau et par classe ».
// 3 onglets avec les labels exacts du web : Sanctions, Compteur de conduite,
// Barème des fautes. Chaque onglet est autonome et charge ses propres données
// (mêmes endpoints NestJS que le web).
// CRUD complet sur mobile, comme le web : rangée d'actions sous le sous-titre
// (Wrap, replie sur 2 lignes si écran étroit) — « Paramètres conduite »
// (PUT settings), « Nouvelle sanction » (POST sanctions) toujours visibles,
// « Nouvelle règle » (POST rules) uniquement sur l'onglet Barème. Après un
// succès, l'onglet actif est rafraîchi via [_reloadSignal] (ValueNotifier<int>
// écouté par chaque onglet). L'annulation de sanction (DELETE + motif) et
// l'édition / suppression de règle (PUT isActive:false) vivent dans les
// onglets eux-mêmes, via les sheets de discipline_sheets.dart.
// ═══════════════════════════════════════════════════════════════════════════

/// Les 3 onglets du web — labels exacts (`DisciplineWorkspace.tsx`).
const List<({String id, String label})> kDisciplineTabs =
    <({String id, String label})>[
  (id: 'sanctions', label: 'Sanctions'),
  (id: 'conduct', label: 'Compteur de conduite'),
  (id: 'rules', label: 'Barème des fautes'),
];

class DisciplineModuleScreen extends ConsumerStatefulWidget {
  const DisciplineModuleScreen({super.key, this.initialTab});

  final String? initialTab;

  @override
  ConsumerState<DisciplineModuleScreen> createState() =>
      _DisciplineModuleScreenState();
}

class _DisciplineModuleScreenState
    extends ConsumerState<DisciplineModuleScreen> {
  String _activeTab = 'sanctions';
  bool _busy = false;

  /// Signal de rafraîchissement : incrémenté après le succès d'un sheet
  /// ouvert depuis l'en-tête ; chaque onglet écoute le signal et recharge
  /// ses données (même effet que `loadData()` du web).
  final ValueNotifier<int> _reloadSignal = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    final String? t = widget.initialTab;
    if (t != null &&
        kDisciplineTabs.any((({String id, String label}) e) => e.id == t)) {
      _activeTab = t;
    }
  }

  @override
  void dispose() {
    _reloadSignal.dispose();
    super.dispose();
  }

  // ── Actions de l'en-tête (même comportement que les boutons web) ──

  /// « Nouvelle sanction » : charge classes triées + barème, ouvre le
  /// SanctionSheet, puis rafraîchit l'onglet actif en cas de succès.
  Future<void> _openNewSanction() async {
    final String? yearId = discAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      discShowSnack(
        context,
        message:
            "Aucune année académique active — impossible de créer une sanction.",
        ok: false,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final DisciplineRepository repo =
          DisciplineRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.secondaryClasses(yearId),
        repo.rules(yearId),
      ]);
      final List<DiscClass> classes =
          discSortClassesPedagogically<DiscClass>(
              results[0] as List<DiscClass>, (DiscClass c) => c.name);
      final List<DiscRule> rules = results[1] as List<DiscRule>;
      if (!mounted) return;
      final bool? saved = await discShowModalSheet<bool>(
        context,
        SanctionSheet(repo: repo, yearId: yearId, classes: classes, rules: rules),
      );
      if (saved == true) _reloadSignal.value++;
    } catch (_) {
      if (mounted) {
        discShowSnack(
          context,
          message:
              "Impossible de préparer le formulaire — vérifiez la connexion puis réessayez.",
          ok: false,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// « Paramètres conduite » : charge les réglages actuels, ouvre le
  /// ConductSettingsSheet, puis rafraîchit l'onglet actif en cas de succès.
  Future<void> _openConductSettings() async {
    final String? yearId = discAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      discShowSnack(
        context,
        message: "Aucune année académique active — paramètres indisponibles.",
        ok: false,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final DisciplineRepository repo =
          DisciplineRepository(ref.read(apiClientProvider).dio);
      final DiscConductSettings settings = await repo.conductSettings(yearId);
      if (!mounted) return;
      final bool? saved = await discShowModalSheet<bool>(
        context,
        ConductSettingsSheet(repo: repo, yearId: yearId, settings: settings),
      );
      if (saved == true) _reloadSignal.value++;
    } catch (_) {
      if (mounted) {
        discShowSnack(
          context,
          message:
              "Impossible de charger les paramètres — vérifiez la connexion puis réessayez.",
          ok: false,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// « Nouvelle règle » (onglet Barème uniquement) : ouvre le RuleSheet,
  /// puis rafraîchit l'onglet actif en cas de succès.
  Future<void> _openNewRule() async {
    final String? yearId = discAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) {
      discShowSnack(
        context,
        message:
            "Aucune année académique active — impossible de créer une règle.",
        ok: false,
      );
      return;
    }
    final DisciplineRepository repo =
        DisciplineRepository(ref.read(apiClientProvider).dio);
    final bool? saved = await discShowModalSheet<bool>(
      context,
      RuleSheet(repo: repo, yearId: yearId),
    );
    if (saved == true) _reloadSignal.value++;
  }

  @override
  Widget build(BuildContext context) {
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
                'Discipline & Vie Scolaire',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Sanctions, compteur de conduite et présences — organisé par '
                'niveau et par classe',
                style: TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
          ),
        ),

        // ── Rangée d'actions (Wrap : replie sur 2 lignes si étroit) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: <Widget>[
              _DiscHeaderAction(
                icon: Icons.tune_outlined,
                label: 'Paramètres conduite',
                onTap: _busy ? null : _openConductSettings,
              ),
              _DiscHeaderAction(
                icon: Icons.gavel_outlined,
                label: 'Nouvelle sanction',
                onTap: _busy ? null : _openNewSanction,
              ),
              if (_activeTab == 'rules')
                _DiscHeaderAction(
                  icon: Icons.rule_outlined,
                  label: 'Nouvelle règle',
                  onTap: _busy ? null : _openNewRule,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Barre d'onglets (labels exacts web) ──
        _TabBar(
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(
          child: _TabContent(active: _activeTab, reloadSignal: _reloadSignal),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton d'action de l'en-tête — pilule blanche bordée navy (style chips),
// repli harmonieux dans le Wrap sur smartphone.
// ─────────────────────────────────────────────────────────────────────────────
class _DiscHeaderAction extends StatelessWidget {
  const _DiscHeaderAction({
    required this.icon,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null;
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(19),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: HelmPalette.navySite.withValues(alpha: enabled ? 0.35 : 0.15),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: enabled ? HelmPalette.navy700 : HelmPalette.graphite500,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color:
                      enabled ? HelmPalette.graphite700 : HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement.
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
        itemCount: kDisciplineTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label}) tab = kDisciplineTabs[i];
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
// Aiguillage des onglets — ⭐ FIX « les données disparaissent après quelques
// secondes » (retour promoteur 2026-12-12) : les 3 onglets vivent dans un
// IndexedStack, leurs états ne sont PLUS détruits/reconstruits à chaque
// changement d'onglet (avant : le switch recréait l'onglet → _loading=true →
// squelette GRIS pendant le re-fetch → « la page devient grise, on ne voit
// plus rien »). Les données chargées restent affichées en permanence ; le
// signal de rechargement atteint toujours les trois onglets.
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.active, required this.reloadSignal});

  final String active;
  final ValueListenable<int> reloadSignal;

  @override
  Widget build(BuildContext context) {
    int idx = kDisciplineTabs
        .indexWhere((({String id, String label}) t) => t.id == active);
    if (idx < 0) idx = 0;
    return IndexedStack(
      index: idx,
      children: <Widget>[
        DisciplineSanctionsTab(reloadSignal: reloadSignal),
        DisciplineConductTab(reloadSignal: reloadSignal),
        DisciplineRulesTab(reloadSignal: reloadSignal),
      ],
    );
  }
}

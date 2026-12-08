import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'discipline_tab_conduct.dart';
import 'discipline_tab_rules.dart';
import 'discipline_tab_sanctions.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — réplique de `DisciplineWorkspace.tsx` (web).
//
// En-tête : « Discipline & Vie Scolaire » — « Sanctions, compteur de conduite
// et présences — organisé par niveau et par classe ».
// 3 onglets avec les labels exacts du web : Sanctions, Compteur de conduite,
// Barème des fautes. Chaque onglet est autonome et charge ses propres données
// (mêmes endpoints NestJS que le web). La création/annulation de sanctions et
// l'édition des règles restent sur le web (référence unique).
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

class _DisciplineModuleScreenState extends ConsumerState<DisciplineModuleScreen> {
  String _activeTab = 'sanctions';

  @override
  void initState() {
    super.initState();
    final String? t = widget.initialTab;
    if (t != null && kDisciplineTabs.any((({String id, String label}) e) => e.id == t)) {
      _activeTab = t;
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
        const SizedBox(height: 12),

        // ── Barre d'onglets (labels exacts web) ──
        _TabBar(
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(child: _TabContent(active: _activeTab)),
      ],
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
// Aiguillage des onglets.
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.active});

  final String active;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'sanctions':
        return const DisciplineSanctionsTab();
      case 'conduct':
        return const DisciplineConductTab();
      case 'rules':
        return const DisciplineRulesTab();
      default:
        return const DisciplineSanctionsTab();
    }
  }
}

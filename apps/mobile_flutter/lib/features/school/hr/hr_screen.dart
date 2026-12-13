import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'hr_tab_administration.dart';
import 'hr_tab_allowances.dart';
import 'hr_tab_attendance.dart';
import 'hr_tab_collaborators.dart';
import 'hr_tab_cnss.dart';
import 'hr_tab_leaves.dart';
import 'hr_tab_overview.dart';
import 'hr_tab_payroll.dart';
import 'hr_tab_recruiter.dart';
import 'hr_tab_recruitment.dart';
import 'hr_tab_reporting.dart';
import 'hr_tab_settings.dart';
import '../../../core/i18n/helm_l10n.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Personnel, RH & Paie — réplique de `hr-tabs.ts` (web).
//
// En-tête : « Personnel, RH & Paie » — « Staff, contrats, paie, CNSS ».
// ⭐ 2026-12-13 (retour promoteur) : les 4 KPIs d'en-tête sont SUPPRIMÉS —
//    ils s'affichaient au-dessus des onglets SUR TOUS LES ONGLETS et
//    prenaient la moitié de l'écran mobile. Parité web : le web ne passe
//    AUCUN kpis au header RH (aucune page ne fournit `kpis` à HRShell) et
//    l'onglet « Tableau de bord » (HrOverviewTab) affiche déjà les mêmes
//    4 stats (mapping exact HROverview.tsx). Chaque onglet occupe TOUTE
//    la page.
// 12 onglets avec les labels exacts du web ; chaque onglet est autonome et
// charge ses propres données (mêmes endpoints NestJS que le web).
// ═══════════════════════════════════════════════════════════════════════════

/// Les 12 onglets du web — labels exacts (`hr-tabs.ts`).
const List<({String id, String fr, String en})> kHrTabs =
    <({String id, String fr, String en})>[
  (id: 'overview', fr: 'Tableau de bord', en: 'Dashboard'),
  (id: 'recruiter-settings', fr: 'Recruteur', en: 'Recruiter'),
  (id: 'administration', fr: 'Administration', en: 'Administration'),
  (id: 'recruitment', fr: 'Recrutement', en: 'Recruitment'),
  (id: 'collaborators', fr: 'Collaborateurs', en: 'Staff'),
  (id: 'leaves', fr: 'Congés & Absences', en: 'Leave & Absences'),
  (id: 'attendance', fr: 'Présences', en: 'Attendance'),
  (id: 'allowances', fr: 'Indemnités', en: 'Allowances'),
  (id: 'payroll', fr: 'Paie', en: 'Payroll'),
  (id: 'cnss', fr: 'CNSS & Cotisations', en: 'CNSS & Contributions'),
  (id: 'reporting', fr: 'Rapports', en: 'Reports'),
  (id: 'settings', fr: 'Paramètres', en: 'Settings'),
];

class HrModuleScreen extends ConsumerStatefulWidget {
  const HrModuleScreen({super.key});

  @override
  ConsumerState<HrModuleScreen> createState() => _HrModuleScreenState();
}

class _HrModuleScreenState extends ConsumerState<HrModuleScreen> {
  String _activeTab = 'overview';

  @override
  Widget build(BuildContext context) {
    final HelmL l = helmL(ref.watch(helmIsEnglishProvider));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête du module (comme le web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                l('Personnel, RH & Paie', 'Staff, HR & Payroll'),
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                l('Staff, contrats, paie, CNSS', 'Staff, contracts, payroll, CNSS'),
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── Barre d'onglets scrollable (labels exacts web) ──
        // ⭐ 2026-12-13 : plus de bloc KPI au-dessus des onglets — chaque
        //    onglet (dont « Tableau de bord ») occupe toute la page.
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
// Barre d'onglets — chips scrollables horizontalement (style module Examens).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends ConsumerWidget {
  const _TabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kHrTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String fr, String en}) tab = kHrTabs[i];
        final String label = helmL(ref.watch(helmIsEnglishProvider))(tab.fr, tab.en);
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
                    label,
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
      case 'overview':
        return const HrOverviewTab();
      case 'recruiter-settings':
        return const HrRecruiterTab();
      case 'administration':
        return const HrAdministrationTab();
      case 'recruitment':
        return const HrRecruitmentTab();
      case 'collaborators':
        return const HrCollaboratorsTab();
      case 'leaves':
        return const HrLeavesTab();
      case 'attendance':
        return const HrAttendanceTab();
      case 'allowances':
        return const HrAllowancesTab();
      case 'payroll':
        return const HrPayrollTab();
      case 'cnss':
        return const HrCnssTab();
      case 'reporting':
        return const HrReportingTab();
      case 'settings':
        return const HrSettingsTab();
      default:
        return const HrOverviewTab();
    }
  }
}

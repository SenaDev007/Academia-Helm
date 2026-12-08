import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_controller.dart';
import 'students_models.dart';
import 'students_tab_assignments.dart';
import 'students_tab_cards.dart';
import 'students_tab_certificates.dart';
import 'students_tab_dossiers.dart';
import 'students_tab_educmaster.dart';
import 'students_tab_families.dart';
import 'students_tab_transfers.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Élèves & Scolarité — réplique de `StudentsModulePage.tsx` (web).
//
// En-tête : « Gestion des Élèves & Scolarité » — « Admission, inscription,
// dossiers élèves et organisation des classes ».
// 12 onglets avec les labels exacts du web ; les 5 onglets cœur sont
// fonctionnels (Tableau de Bord, Admissions, Inscriptions, Liste des Élèves,
// Sorties & Abandons), les suivants suivent le calendrier de portage.
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kDate = DateFormat('dd/MM/yyyy');
final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kDate.format(d);
}

/// Badges statut d'inscription — mapping exact du web (§2.3 du module).
const Map<String, ({String label, Color bg, Color fg})> kEnrollmentBadges =
    <String, ({String label, Color bg, Color fg})>{
  'ACTIVE': (label: 'Inscrit', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ADMITTED': (label: 'Admis', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'PRE_REGISTERED': (label: 'Pré-inscrit', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'RE_ENROLLED': (label: 'Réinscrit', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'PROMOTED': (label: 'Promu', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'PENDING': (label: 'En attente', bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412)),
  'TRANSFERRED': (label: 'Transféré', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'WITHDRAWN': (label: 'Abandon', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'ARCHIVED': (label: 'Archivé', bg: Color(0xFFE2E8F0), fg: Color(0xFF334155)),
  'EXCLUDED': (label: 'Exclu', bg: Color(0xFFFEE2E2), fg: Color(0xFF991B1B)),
};

/// Badges statut d'admission — mapping exact du web (§2.2).
const Map<String, ({String label, Color bg, Color fg})> kAdmissionBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PENDING': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'SUBMITTED': (label: 'Soumis', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'UNDER_REVIEW': (label: 'En examen', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ACCEPTED': (label: 'Accepté', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Refusé', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'WAITLISTED': (label: 'Liste attente', bg: Color(0xFFEDE9FE), fg: Color(0xFF5B21B6)),
  'DOCS_MISSING': (label: 'Docs manquants', bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412)),
  'CONVERTED': (label: 'Inscrit', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'CANCELLED': (label: 'Annulé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

class StudentsModuleScreen extends ConsumerStatefulWidget {
  const StudentsModuleScreen({super.key});

  @override
  ConsumerState<StudentsModuleScreen> createState() => _StudentsModuleScreenState();
}

class _StudentsModuleScreenState extends ConsumerState<StudentsModuleScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);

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
                'Gestion des Élèves & Scolarité',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Admission, inscription, dossiers élèves et organisation des classes',
                style: TextStyle(
                  fontSize: 11.5,
                  color: HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Barre d'onglets scrollable (labels exacts web) ──
        _TabBar(active: st.activeTab, onSelect: ctrl.selectTab),
        const SizedBox(height: 12),

        // ── Contenu ──
        Expanded(
          child: st.initialLoading
              ? const _LoadingView()
              : RefreshIndicator(
                  color: HelmPalette.navySite,
                  onRefresh: () => ctrl.refresh(),
                  child: _TabContent(
                    state: st,
                    searchCtrl: _searchCtrl,
                  ),
                ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement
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
        itemCount: kStudentsTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label}) tab = kStudentsTabs[i];
          final bool isActive = tab.id == active;
          final bool ported = kStudentsPortedTabs.contains(tab.id);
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
                        : (ported
                            ? HelmPalette.navySite.withValues(alpha: 0.25)
                            : HelmPalette.borderLight),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                        color: isActive ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                    if (!ported) ...<Widget>[
                      const SizedBox(width: 5),
                      Icon(Icons.hourglass_empty,
                          size: 11,
                          color: isActive
                              ? HelmPalette.goldSite
                              : HelmPalette.borderInput),
                    ],
                  ],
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
// Aiguillage du contenu
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.state, required this.searchCtrl});

  final StudentsState state;
  final TextEditingController searchCtrl;

  @override
  Widget build(BuildContext context) {
    switch (state.activeTab) {
      case 'dashboard':
        return _DashboardTab(state: state);
      case 'admissions':
        return _AdmissionsTab(state: state);
      case 'enrollments':
        return _EnrollmentsTab(state: state);
      case 'class-lists':
        return _ClassListsTab(state: state, searchCtrl: searchCtrl);
      case 'movements':
        return _MovementsTab(state: state);
      case 'assignments':
        return const StudentsAssignmentsTab();
      case 'cards':
        return const StudentsCardsTab();
      case 'dossiers':
        return const StudentsDossiersTab();
      case 'families':
        return const StudentsFamiliesTab();
      case 'transfers':
        return const StudentsTransfersTab();
      case 'certificates':
        return const StudentsCertificatesTab();
      case 'educmaster':
        return const StudentsEducmasterTab();
      default:
        final String label = kStudentsTabs
            .firstWhere((({String id, String label}) t) => t.id == state.activeTab,
                orElse: () => (id: '', label: 'Module'))
            .label;
        return _ComingSoonTab(label: label);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Écran de chargement
// ─────────────────────────────────────────────────────────────────────────────
class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        for (int i = 0; i < 5; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: ShimmerBox(width: double.infinity, height: 84, radius: 14),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 1 — Tableau de Bord (StudentsModuleDashboard.tsx)
// ─────────────────────────────────────────────────────────────────────────────
class _DashboardTab extends StatelessWidget {
  const _DashboardTab({required this.state});

  final StudentsState state;

  @override
  Widget build(BuildContext context) {
    final StudentStatistics? s = state.statistics;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        const Text(
          'Vue d\u2019ensemble',
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
        const SizedBox(height: 10),
        if (s == null)
          const ShimmerBox(width: double.infinity, height: 160, radius: 14)
        else ...<Widget>[
          // ── 5 KPI cards (ordre et couleurs web) ──
          _KpiGrid(cards: <_KpiData>[
            _KpiData('Élèves inscrits', s.active,
                const Color(0xFF059669), const Color(0xFFECFDF5)),
            _KpiData('Pré-inscrits', s.preRegistered,
                const Color(0xFF2563EB), const Color(0xFFEFF6FF)),
            _KpiData('Adm. acceptées', s.admissionsAccepted,
                const Color(0xFFD97706), const Color(0xFFFFFBEB)),
            _KpiData('Adm. en attente', s.admissionsPending,
                const Color(0xFFEA580C), const Color(0xFFFFF7ED)),
            _KpiData('Archivés', s.archived,
                const Color(0xFF64748B), const Color(0xFFF8FAFC)),
          ]),
          const SizedBox(height: 16),

          // ── Répartition par statut (dynamique) ──
          if (s.byStatus.isNotEmpty) ...<Widget>[
            const _SectionTitle('Répartition par statut'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: s.byStatus.map((StatusCount sc) {
                final ({String label, Color bg, Color fg})? badge =
                    kEnrollmentBadges[sc.status];
                final String label = badge?.label ??
                    (sc.status.isEmpty ? 'Autre' : sc.status);
                final Color fg = badge?.fg ?? HelmPalette.graphite700;
                final Color bg = badge?.bg ?? const Color(0xFFF1F5F9);
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$label : ${_kNum.format(sc.count)}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
          ],

          // ── Sous-modules (5 cartes métier du web) ──
          const _SectionTitle('Sous-modules'),
          const SizedBox(height: 10),
          ..._subModules(),
        ],
      ],
    );
  }

  List<Widget> _subModules() {
    const List<({String label, String desc, IconData icon, Color c})> subs =
        <({String label, String desc, IconData icon, Color c})>[
      (
        label: 'Admissions & cycle de vie',
        desc: 'Dossiers, décisions, conversion',
        icon: Icons.how_to_reg_outlined,
        c: Color(0xFF2563EB),
      ),
      (
        label: 'Identité & Dossiers',
        desc: 'Identité, NPI, responsables',
        icon: Icons.badge_outlined,
        c: Color(0xFF7E22CE),
      ),
      (
        label: 'Historique & Mouvements',
        desc: 'Affectations, transferts, sorties',
        icon: Icons.swap_horiz,
        c: Color(0xFF0891B2),
      ),
      (
        label: 'Documents & Conformité',
        desc: 'Cartes scolaires, certificats',
        icon: Icons.credit_card,
        c: Color(0xFFD97706),
      ),
      (
        label: 'Interopérabilité nationale',
        desc: 'Exports EDUCMASTER',
        icon: Icons.public,
        c: Color(0xFF059669),
      ),
    ];
    return subs
        .map((({String label, String desc, IconData icon, Color c}) sub) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: sub.c.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(sub.icon, size: 16, color: sub.c),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        sub.label,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        sub.desc,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        })
        .toList();
  }
}

class _KpiData {
  const _KpiData(this.label, this.value, this.color, this.bg);
  final String label;
  final int value;
  final Color color;
  final Color bg;
}

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.cards});

  final List<_KpiData> cards;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.5,
      children: cards.map((_KpiData c) {
        return Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.color.withValues(alpha: 0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Flexible(
                child: Text(
                  c.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: c.color.withValues(alpha: 0.9),
                  ),
                ),
              ),
              const Spacer(),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _kNum.format(c.value),
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: c.color,
                    letterSpacing: -0.5,
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(width: 3, height: 14, color: HelmPalette.navy700),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 2 — Admissions (AdmissionsContent.tsx)
// ─────────────────────────────────────────────────────────────────────────────
class _AdmissionsTab extends ConsumerWidget {
  const _AdmissionsTab({required this.state});

  final StudentsState state;

  static const List<({String id, String label, Set<String> statuses})>
      _filters = <({String id, String label, Set<String> statuses})>[
    (id: 'ALL', label: 'Tous', statuses: <String>{}),
    (id: 'PENDING', label: 'Brouillons', statuses: <String>{'PENDING'}),
    (id: 'SUBMITTED', label: 'Soumis', statuses: <String>{'SUBMITTED'}),
    (id: 'UNDER_REVIEW', label: 'En examen', statuses: <String>{'UNDER_REVIEW'}),
    (id: 'ACCEPTED', label: 'Acceptés', statuses: <String>{'ACCEPTED'}),
    (id: 'CONVERTED', label: 'Inscrits', statuses: <String>{'CONVERTED'}),
    (id: 'REJECTED', label: 'Refusés', statuses: <String>{'REJECTED'}),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Admission>? all = state.admissions;
    final List<Admission> list = all ?? const <Admission>[];

    final ({String id, String label, Set<String> statuses}) filter =
        _filters.firstWhere(
      (({String id, String label, Set<String> statuses}) f) => f.id == state.admissionsFilter,
      orElse: () => _filters.first,
    );
    final List<Admission> filtered = filter.statuses.isEmpty
        ? list
        : list.where((Admission a) => filter.statuses.contains(a.status)).toList();

    final int pending = list
        .where((Admission a) =>
            a.status == 'PENDING' || a.status == 'SUBMITTED' || a.status == 'UNDER_REVIEW')
        .length;
    final int accepted =
        list.where((Admission a) => a.status == 'ACCEPTED' || a.status == 'CONVERTED').length;
    final double conversion =
        list.isEmpty ? 0 : (accepted / list.length) * 100;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _MiniStat('Total Demandes', list.length, const Color(0xFF1D4ED8), const Color(0xFFEFF6FF)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniStat('En Attente', pending, const Color(0xFF92400E), const Color(0xFFFEF3C7)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: _MiniStat('Acceptés', accepted, const Color(0xFF166534), const Color(0xFFDCFCE7)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MiniStat('Taux de Conversion', conversion.round(),
                  HelmPalette.navy700, const Color(0xFFE0E7FF),
                  suffix: '%'),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Filtres chips ──
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _filters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (BuildContext context, int i) {
              final bool active = _filters[i].id == state.admissionsFilter;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(17),
                child: InkWell(
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .filterAdmissions(_filters[i].id),
                  borderRadius: BorderRadius.circular(17),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 7),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.borderLight,
                      ),
                    ),
                    child: Text(
                      _filters[i].label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        color: active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        if (state.admissionsLoading && all == null)
          const ShimmerBox(width: double.infinity, height: 220, radius: 14)
        else if (filtered.isEmpty)
          const _EmptyState(message: 'Aucun dossier d\u2019admission')
        else
          for (final Admission a in filtered)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _AdmissionCard(admission: a),
            ),
      ],
    );
  }
}

class _AdmissionCard extends StatelessWidget {
  const _AdmissionCard({required this.admission});

  final Admission admission;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge =
        kAdmissionBadges[admission.status];
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _initials(admission.fullName),
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      admission.fullName,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      admission.admissionNumber ?? 'Dossier sans numéro',
                      style: const TextStyle(
                        fontSize: 10,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: badge?.bg ?? const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badge?.label ?? admission.status,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: badge?.fg ?? HelmPalette.graphite700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: admission.isNewStudent
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  admission.isNewStudent ? 'Nouvel élève' : 'Ancien élève',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: admission.isNewStudent
                        ? const Color(0xFF166534)
                        : const Color(0xFF92400E),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (admission.requestedClassName != null)
                Flexible(
                  child: Text(
                    'Classe demandée : ${admission.requestedClassName}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      color: HelmPalette.graphite500,
                    ),
                  ),
                ),
              const Spacer(),
              Text(
                _fmtDate(admission.applicationDate),
                style: const TextStyle(
                  fontSize: 9.5,
                  color: HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _initials(String name) {
    final List<String> parts =
        name.split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
    final String a = parts.isNotEmpty ? parts[0][0] : '';
    final String b = parts.length > 1 ? parts[parts.length - 1][0] : '';
    return (a + b).toUpperCase();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 3 — Inscriptions (EnrollmentsContent.tsx) : 5 stats + arbre classe
// ─────────────────────────────────────────────────────────────────────────────
class _EnrollmentsTab extends StatelessWidget {
  const _EnrollmentsTab({required this.state});

  final StudentsState state;

  @override
  Widget build(BuildContext context) {
    final List<Enrollment>? all = state.enrollments;
    final List<Enrollment> list = all ?? const <Enrollment>[];

    int countType(String t) =>
        list.where((Enrollment e) => e.enrollmentType == t).length;
    final int pending = list
        .where((Enrollment e) => e.status == 'PENDING' || e.status == 'PRE_REGISTERED')
        .length;

    // Groupement par classe officielle (comme le web mode=official).
    final Map<String, List<Enrollment>> byClass =
        <String, List<Enrollment>>{};
    for (final Enrollment e in list) {
      final String key = e.officialClassName ?? e.className ?? 'Non affectés';
      byClass.putIfAbsent(key, () => <Enrollment>[]).add(e);
    }
    final List<String> keys = byClass.keys.toList()..sort();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _MiniStat('Inscrits', state.statistics?.active ?? 0,
                const Color(0xFF166534), const Color(0xFFDCFCE7))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Nouveaux', countType('NEW'),
                const Color(0xFF1D4ED8), const Color(0xFFEFF6FF))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Réinscrits', countType('RE_ENROLLMENT'),
                const Color(0xFF3730A3), const Color(0xFFE0E7FF))),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(child: _MiniStat('En attente', pending,
                const Color(0xFF9A3412), const Color(0xFFFFEDD5))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Total', list.length,
                HelmPalette.navy700, const Color(0xFFEFF6FF))),
            const SizedBox(width: 6),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        const SizedBox(height: 14),
        if (state.enrollmentsLoading && all == null)
          const ShimmerBox(width: double.infinity, height: 260, radius: 14)
        else if (list.isEmpty)
          const _EmptyState(message: 'Aucune inscription enregistrée')
        else
          for (final String key in keys)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _EnrollmentClassGroup(
                className: key,
                items: byClass[key]!,
              ),
            ),
      ],
    );
  }
}

class _EnrollmentClassGroup extends StatelessWidget {
  const _EnrollmentClassGroup({required this.className, required this.items});

  final String className;
  final List<Enrollment> items;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding:
                const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.05),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.class_outlined,
                    size: 15, color: HelmPalette.navySite),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    className,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
                Text(
                  '${items.length} élève(s)',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: <Widget>[
                for (final Enrollment e in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: _EnrollmentRow(enrollment: e),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EnrollmentRow extends StatelessWidget {
  const _EnrollmentRow({required this.enrollment});

  final Enrollment enrollment;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge =
        kEnrollmentBadges[enrollment.status];
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                enrollment.studentName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.navy900,
                ),
              ),
              Text(
                enrollment.matricule ?? enrollment.studentCode ?? 'Sans matricule',
                style: const TextStyle(
                  fontSize: 9.5,
                  color: HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
        if (enrollment.enrollmentType != null) ...<Widget>[
          const SizedBox(width: 6),
          Text(
            _typeLabel(enrollment.enrollmentType!),
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: HelmPalette.graphite500,
            ),
          ),
        ],
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: badge?.bg ?? const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            badge?.label ?? enrollment.status,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: badge?.fg ?? HelmPalette.graphite700,
            ),
          ),
        ),
      ],
    );
  }

  String _typeLabel(String t) {
    switch (t) {
      case 'NEW':
        return 'Nouveau';
      case 'RE_ENROLLMENT':
        return 'Réinscription';
      case 'PROMOTED':
        return 'Promu';
      case 'DIRECT':
        return 'Direct';
      case 'REINTEGRATED':
        return 'Réintégré';
      default:
        return t;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 5 — Liste des Élèves (StudentClassListsContent.tsx)
// ─────────────────────────────────────────────────────────────────────────────
class _ClassListsTab extends ConsumerStatefulWidget {
  const _ClassListsTab({required this.state, required this.searchCtrl});

  final StudentsState state;
  final TextEditingController searchCtrl;

  @override
  ConsumerState<_ClassListsTab> createState() => _ClassListsTabState();
}

class _ClassListsTabState extends ConsumerState<_ClassListsTab> {
  String _lastQuery = '';

  void _onSearch(String q) {
    _lastQuery = q;
    // Debounce 300 ms comme le web.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (!mounted || _lastQuery != q) return;
      ref.read(studentsModuleProvider.notifier).searchStudents(q);
    });
  }

  @override
  Widget build(BuildContext context) {
    final StudentsState st = widget.state;
    final StudentPage? page = st.studentsPage;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: TextField(
            controller: widget.searchCtrl,
            onChanged: _onSearch,
            decoration: const InputDecoration(
              icon: Icon(Icons.search, size: 18, color: HelmPalette.graphite500),
              hintText: 'Rechercher un élève par nom ou matricule...',
              hintStyle: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(vertical: 13),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (page != null)
          Text(
            '${_kNum.format(page.total)} élève(s) trouvé(s) • page ${page.page}/${page.totalPages}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: HelmPalette.graphite500,
            ),
          ),
        const SizedBox(height: 10),
        if (st.studentsLoading && page == null)
          const ShimmerBox(width: double.infinity, height: 240, radius: 14)
        else if (page == null || page.data.isEmpty)
          const _EmptyState(message: 'Aucun élève trouvé')
        else ...<Widget>[
          for (final StudentListItem s in page.data)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _StudentRow(student: s),
            ),
          if (page.totalPages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                _PageButton(
                  icon: Icons.chevron_left,
                  enabled: page.page > 1,
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .loadStudents(page: page.page - 1),
                ),
                const SizedBox(width: 10),
                Text(
                  '${page.page} / ${page.totalPages}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(width: 10),
                _PageButton(
                  icon: Icons.chevron_right,
                  enabled: page.page < page.totalPages,
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .loadStudents(page: page.page + 1),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({required this.student});

  final StudentListItem student;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge =
        kEnrollmentBadges[student.enrollmentStatus] ??
        kEnrollmentBadges[student.status];
    return HelmCard(
      padding: const EdgeInsets.all(11),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  HelmPalette.navySite.withValues(alpha: 0.10),
                  HelmPalette.navySite.withValues(alpha: 0.05),
                ],
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              _initials(student.fullName),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: HelmPalette.navySite,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  student.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${student.code} • ${student.className ?? student.levelLabel ?? 'Non affecté'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    color: HelmPalette.graphite500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badge?.bg ?? const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              badge?.label ?? student.status,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                color: badge?.fg ?? HelmPalette.graphite700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _initials(String name) {
    final List<String> parts =
        name.split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
    final String a = parts.isNotEmpty ? parts[0][0] : '';
    final String b = parts.length > 1 ? parts[parts.length - 1][0] : '';
    return (a + b).toUpperCase();
  }
}

class _PageButton extends StatelessWidget {
  const _PageButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? Colors.white : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 36,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: enabled ? HelmPalette.borderInput : HelmPalette.borderLight,
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: enabled ? HelmPalette.navySite : HelmPalette.borderInput,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 6 — Sorties & Abandons (StudentMovementsContent.tsx)
// ─────────────────────────────────────────────────────────────────────────────
class _MovementsTab extends ConsumerStatefulWidget {
  const _MovementsTab({required this.state});

  final StudentsState state;

  @override
  ConsumerState<_MovementsTab> createState() => _MovementsTabState();
}

class _MovementsTabState extends ConsumerState<_MovementsTab> {
  String? _status;

  static const List<({String value, String label})> _statuses =
      <({String value, String label})>[
    (value: '', label: 'Tous les statuts'),
    (value: 'ACTIVE', label: 'Actifs'),
    (value: 'WITHDRAWN', label: 'Abandons'),
    (value: 'ARCHIVED', label: 'Archivés'),
    (value: 'TRANSFERRED', label: 'Transférés'),
  ];

  @override
  Widget build(BuildContext context) {
    final StudentsState st = widget.state;
    final StudentStatistics? s = st.statistics;
    final StudentPage? page = st.studentsPage;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _MiniStat('Total', s?.total ?? 0,
                HelmPalette.navy700, const Color(0xFFEFF6FF))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Actifs', s?.active ?? 0,
                const Color(0xFF166534), const Color(0xFFDCFCE7))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Abandons', s?.withdrawn ?? 0,
                const Color(0xFF9F1239), const Color(0xFFFFE4E6))),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(child: _MiniStat('Archivés', s?.archived ?? 0,
                const Color(0xFF475569), const Color(0xFFF1F5F9))),
            const SizedBox(width: 6),
            Expanded(child: _MiniStat('Transférés', (s?.byStatus ?? const <StatusCount>[])
                .where((StatusCount x) => x.status == 'TRANSFERRED')
                .fold<int>(0, (int a, StatusCount b) => a + b.count),
                const Color(0xFF6D28D9), const Color(0xFFEDE9FE))),
            const SizedBox(width: 6),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        const SizedBox(height: 14),

        // ── Filtre statut (sélecteur de la web) ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _status ?? '',
              isExpanded: true,
              icon: const Icon(Icons.expand_more,
                  size: 18, color: HelmPalette.graphite500),
              borderRadius: BorderRadius.circular(12),
              items: _statuses
                  .map((({String value, String label}) x) => DropdownMenuItem<String>(
                        value: x.value,
                        child: Text(
                          x.label,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ))
                  .toList(),
              onChanged: (String? v) {
                setState(() => _status = v ?? '');
                ref
                    .read(studentsModuleProvider.notifier)
                    .filterStudentsByStatus(v ?? '');
              },
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (st.studentsLoading && page == null)
          const ShimmerBox(width: double.infinity, height: 240, radius: 14)
        else if (page == null || page.data.isEmpty)
          const _EmptyState(message: 'Aucun élève pour ce statut')
        else ...<Widget>[
          for (final StudentListItem s2 in page.data)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _StudentRow(student: s2),
            ),
          if (page.totalPages > 1)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                _PageButton(
                  icon: Icons.chevron_left,
                  enabled: page.page > 1,
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .loadStudents(page: page.page - 1),
                ),
                const SizedBox(width: 10),
                Text(
                  '${page.page} / ${page.totalPages}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(width: 10),
                _PageButton(
                  icon: Icons.chevron_right,
                  enabled: page.page < page.totalPages,
                  onTap: () => ref
                      .read(studentsModuleProvider.notifier)
                      .loadStudents(page: page.page + 1),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Composants partagés
// ─────────────────────────────────────────────────────────────────────────────
class _MiniStat extends StatelessWidget {
  const _MiniStat(this.label, this.value, this.color, this.bg, {this.suffix});

  final String label;
  final int value;
  final Color color;
  final Color bg;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: color.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              suffix == null
                  ? _kNum.format(value)
                  : '${_kNum.format(value)}$suffix',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: color,
                letterSpacing: -0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.folder_open_outlined,
              size: 32, color: HelmPalette.borderInput),
          const SizedBox(height: 10),
          Text(
            message,
            style: const TextStyle(
              fontSize: 12,
              color: HelmPalette.graphite500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Espace réservé des onglets en attente de portage.
class _ComingSoonTab extends StatelessWidget {
  const _ComingSoonTab({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        FadeSlideIn(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HelmPalette.borderLight),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: HelmPalette.gold500.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Icon(Icons.hourglass_top,
                      size: 22, color: Color(0xFF9A6E00)),
                ),
                const SizedBox(height: 12),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: HelmPalette.gold500.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'Portage en cours — onglet suivant',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF9A6E00),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Cet onglet sera répliqué onglet par onglet depuis la '
                  'version web (référence unique), avec les mêmes '
                  'fonctionnalités et les mêmes endpoints.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: HelmPalette.graphite500,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ── Animation d'entrée (fade+slide) utilisée ci-dessus ──
// Réutilise FadeSlideIn des widgets partagés.

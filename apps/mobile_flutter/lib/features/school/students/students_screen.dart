import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_controller.dart';
import 'students_repository.dart';
import 'students_models.dart';
import 'students_tab_admissions.dart';
import 'students_tab_assignments.dart';
import 'students_tab_cards.dart';
import 'students_tab_certificates.dart';
import 'students_tab_classlists.dart';
import 'students_tab_dossiers.dart';
import 'students_tab_educmaster.dart';
import 'students_tab_enrollments.dart';
import 'students_tab_families.dart';
import 'students_tab_movements.dart';
import 'students_tab_transfers.dart';
import 'students_widgets.dart';
import '../../../core/i18n/helm_l10n.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Élèves & Scolarité — réplique de `StudentsModulePage.tsx` (web).
//
// En-tête : « Gestion des Élèves & Scolarité ». 12 onglets aux labels exacts
// du web, tous fonctionnels :
//   • Dashboard      : KPIs, répartition, Actions rapides (créer élève,
//                      import CSV, export EDUCMASTER), sous-modules cliquables
//                      et sous-titre année•niveau comme le web.
//   • Admissions     : workflow complet + lots + documents/entretiens +
//                      paramétrage admissions publiques.
//   • Inscriptions   : arbre officiel, wizard d'inscription, actions par
//                      ligne, réinscriptions.
//   • Liste élèves   : arbre classes physiques + exports + bulk-setup.
//   • Sorties        : filtres serveur + actions abandon/archive/réintégration.
//   • 7 onglets externes répliqués dans leurs fichiers dédiés.
// ═══════════════════════════════════════════════════════════════════════════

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
                l('Gestion des Élèves & Scolarité', 'Students & Enrollment Management'),
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                l('Admission, inscription, dossiers élèves et organisation des classes',
                    'Admission, enrollment, student files and class organization'),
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
                    onOpenCreate: () => _openCreateStudent(),
                    onOpenImport: () => _openImport(),
                  ),
                ),
        ),
      ],
    );
  }

  // ── Actions rapides du dashboard ──

  Future<void> _openCreateStudent() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    final Map<String, dynamic>? result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _CreateStudentSheet(yearId: yearId),
    );
    if (result == null || !mounted) return;
    final Map<String, dynamic> payload =
        result['payload'] as Map<String, dynamic>;
    final String? err = await ctrl.repo.createStudent(payload);
    if (!mounted) return;
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(context, 'Élève créé');
    await ctrl.reloadStudents();
    await ctrl.reloadStatistics();
  }

  Future<void> _openImport() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) return;
    final ({int success, int failed})? result =
        await showModalBottomSheet<({int success, int failed})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _CsvImportSheet(yearId: yearId),
    );
    if (result == null || !mounted) return;
    showSuccess(
        context,
        'Import terminé : ${result.success} ligne(s) réussie(s), '
        '${result.failed} en échec.');
    await ctrl.reloadStudents();
    await ctrl.reloadStatistics();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement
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
        itemCount: kStudentsTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String fr, String en}) tab = kStudentsTabs[i];
        final String label = helmL(ref.watch(helmIsEnglishProvider))(tab.fr, tab.en);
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
                      label,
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
  const _TabContent({
    required this.state,
    required this.searchCtrl,
    required this.onOpenCreate,
    required this.onOpenImport,
  });

  final StudentsState state;
  final TextEditingController searchCtrl;
  final VoidCallback onOpenCreate;
  final VoidCallback onOpenImport;

  @override
  Widget build(BuildContext context) {
    switch (state.activeTab) {
      case 'dashboard':
        return _DashboardTab(
          onOpenCreate: onOpenCreate,
          onOpenImport: onOpenImport,
        );
      case 'admissions':
        return const StudentsAdmissionsTab();
      case 'enrollments':
        return const StudentsEnrollmentsTab();
      case 'class-lists':
        return const StudentsClassListsTab();
      case 'movements':
        return const StudentsMovementsTab();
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
        return const EmptyState(message: 'Onglet inconnu');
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

class _DashboardTab extends ConsumerWidget {
  const _DashboardTab({required this.onOpenCreate, required this.onOpenImport});

  final VoidCallback onOpenCreate;
  final VoidCallback onOpenImport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentStatistics? s = st.statistics;
    final TenantModel? tenant = ref.watch(authControllerProvider).tenant;
    final String yearName = tenant?.academicYearName ?? '';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        // En-tête « Vue d'ensemble » + année • niveau (comme le web)
        Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: HelmPalette.navy600.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.dashboard_outlined,
                  size: 16, color: HelmPalette.navy600),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Vue d\u2019ensemble',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  if (yearName.isNotEmpty)
                    Text(
                      '$yearName • Tous les niveaux du périmètre',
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
        const SizedBox(height: 10),
        if (s == null)
          const ShimmerBox(width: double.infinity, height: 160, radius: 14)
        else ...<Widget>[
          // ── 5 KPI cards (ordre et couleurs web) ──
          _KpiGrid(cards: <_KpiData>[
            _KpiData('Élèves inscrits', s.active,
                const Color(0xFF059669), const Color(0xFFECFDF5)),
            _KpiData('Pré-inscrits', s.preRegistered,
                HelmPalette.navy600, const Color(0xFFEFF6FF)),
            _KpiData('Adm. acceptées', s.admissionsAccepted,
                const Color(0xFFD97706), const Color(0xFFFFFBEB)),
            _KpiData('Adm. en attente', s.admissionsPending,
                const Color(0xFFEA580C), const Color(0xFFFFF7ED)),
            _KpiData('Archivés', s.archived,
                const Color(0xFF64748B), const Color(0xFFF8FAFC)),
          ]),
          const SizedBox(height: 16),

          // ── Répartition par statut (cartes dynamiques du web) ──
          if (s.byStatus.isNotEmpty) ...<Widget>[
            const SectionTitle('Répartition par statut'),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints c) {
                final int cols = c.maxWidth >= 900
                    ? 4
                    : c.maxWidth >= 680
                        ? 3
                        : 2;
                final List<StatusCount> statuses = s.byStatus;
                return Column(
                  children: <Widget>[
                    for (int i = 0; i < statuses.length; i += cols)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: <Widget>[
                            for (int j = i;
                                j < statuses.length && j < i + cols;
                                j++)
                              Expanded(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                      left: j == i ? 0 : 6),
                                  child: _StatusCard(sc: statuses[j]),
                                ),
                              ),
                            // Complète la dernière ligne pour l'alignement.
                            for (int j = statuses.length;
                                j < i + cols;
                                j++)
                              const Expanded(child: SizedBox.shrink()),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
          ],

          // ── Actions rapides (3 boutons du web) ──
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionTitle('Actions rapides'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    SolidButton(
                      label: 'Créer un nouvel élève',
                      icon: Icons.add,
                      height: 40,
                      onPressed: onOpenCreate,
                    ),
                    PillButton(
                      label: 'Import',
                      icon: Icons.upload_outlined,
                      onPressed: onOpenImport,
                      color: HelmPalette.graphite700,
                      bg: Colors.white,
                      border: HelmPalette.borderInput,
                    ),
                    PillButton(
                      label: 'Export EDUCMASTER',
                      icon: Icons.download_outlined,
                      onPressed: () => ctrl.selectTab('educmaster'),
                      color: HelmPalette.graphite700,
                      bg: Colors.white,
                      border: HelmPalette.borderInput,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Sous-modules (cartes cliquables comme le web) ──
          HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Icon(Icons.menu_book_outlined,
                              size: 15, color: HelmPalette.navy600),
                          const SizedBox(width: 7),
                          const SectionTitle('Sous-modules'),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Cliquez pour accéder à chaque domaine du module '
                        'Élèves & Scolarité',
                        style: TextStyle(
                          fontSize: 10,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: <Widget>[
                      for (final _SubModule sub in _subModules())
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: HelmCard(
                            padding: const EdgeInsets.all(12),
                            borderColor: HelmPalette.borderLight,
                            onTap: () => ctrl.selectTab(sub.tabId),
                            child: Row(
                              children: <Widget>[
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: sub.color.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color:
                                            sub.color.withValues(alpha: 0.25)),
                                  ),
                                  child: Icon(sub.icon, size: 16, color: sub.color),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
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
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          color: HelmPalette.graphite500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right,
                                    size: 17, color: HelmPalette.graphite500),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// Sous-modules — cartes web (id onglet cible inclus, comme SUB_MODULES).
  List<_SubModule> _subModules() => const <_SubModule>[
        _SubModule(
          tabId: 'admissions',
          label: 'Admissions & cycle de vie',
          desc: 'Pré-inscription, admission, réinscription, affectation classe, transfert',
          icon: Icons.how_to_reg_outlined,
          color: HelmPalette.navy600,
        ),
        _SubModule(
          tabId: 'dossiers',
          label: 'Identité & Dossiers',
          desc: 'Tableau des élèves, dossier, parents, contacts',
          icon: Icons.badge_outlined,
          color: Color(0xFF7E22CE),
        ),
        _SubModule(
          tabId: 'movements',
          label: 'Historique & Mouvements',
          desc: 'Traçabilité, dossier académique consolidé',
          icon: Icons.history,
          color: Color(0xFF64748B),
        ),
        _SubModule(
          tabId: 'cards',
          label: 'Documents & Conformité',
          desc: 'Carte scolaire, QR, certificats, conformité',
          icon: Icons.credit_card,
          color: Color(0xFF7C3AED),
        ),
        _SubModule(
          tabId: 'educmaster',
          label: 'Interopérabilité nationale',
          desc: 'Export EDUCMASTER, format officiel, logs',
          icon: Icons.share_outlined,
          color: Color(0xFFD97706),
        ),
      ];
}

class _SubModule {
  const _SubModule({
    required this.tabId,
    required this.label,
    required this.desc,
    required this.icon,
    required this.color,
  });

  final String tabId;
  final String label;
  final String desc;
  final IconData icon;
  final Color color;
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.sc});

  final StatusCount sc;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge =
        kEnrollmentBadges[sc.status];
    final String label = badge?.label ?? (sc.status.isEmpty ? 'Autre' : sc.status);
    final Color fg = badge?.fg ?? HelmPalette.graphite700;
    final Color bg = badge?.bg ?? const Color(0xFFF1F5F9);
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite500,
                  ),
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    kNum.format(sc.count),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: fg,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.groups_outlined, size: 15, color: fg),
          ),
        ],
      ),
    );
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
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints c) {
        final int cols = c.maxWidth >= 900
            ? 5
            : c.maxWidth >= 680
                ? 3
                : 2;
        return Column(
          children: <Widget>[
            for (int i = 0; i < cards.length; i += cols)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    for (int j = i;
                        j < cards.length && j < i + cols;
                        j++)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(left: j == i ? 0 : 8),
                          child: _KpiCard(c: cards[j]),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.c});

  final _KpiData c;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 78,
      padding: const EdgeInsets.all(12),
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
              kNum.format(c.value),
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: c.color,
                letterSpacing: -0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modal « Créer un nouvel élève » — FormModal de la shell web (7 champs)
// ─────────────────────────────────────────────────────────────────────────────

class _CreateStudentSheet extends StatefulWidget {
  const _CreateStudentSheet({required this.yearId});

  final String yearId;

  @override
  State<_CreateStudentSheet> createState() => _CreateStudentSheetState();
}

class _CreateStudentSheetState extends State<_CreateStudentSheet> {
  final TextEditingController _lastName = TextEditingController();
  final TextEditingController _firstName = TextEditingController();
  final TextEditingController _birthDate = TextEditingController();
  final TextEditingController _nationality = TextEditingController();
  final TextEditingController _npi = TextEditingController();
  String _gender = '';
  String _language = 'FR';
  String _levelId = '';
  List<ClassNode> _levels = const <ClassNode>[];
  List<SchoolLevelOption> _schoolLevels = const <SchoolLevelOption>[];
  String? _error;
  bool _loadingLevels = true;

  @override
  void initState() {
    super.initState();
    _loadLevels();
  }

  @override
  void dispose() {
    _lastName.dispose();
    _firstName.dispose();
    _birthDate.dispose();
    _nationality.dispose();
    _npi.dispose();
    super.dispose();
  }

  Future<void> _loadLevels() async {
    final StudentsRepository repo = StudentsRepository(
        ProviderScope.containerOf(context).read(apiClientProvider).dio);
    final List<SchoolLevelOption>? levels = await repo.schoolLevels();
    if (!mounted) return;
    setState(() {
      _schoolLevels = levels ?? const <SchoolLevelOption>[];
      _loadingLevels = false;
    });
  }

  Future<void> _submit() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Nom et Prénom sont obligatoires.');
      return;
    }
    if (_levelId.isEmpty) {
      setState(() =>
          _error = 'Le niveau scolaire est obligatoire (FK school_levels).');
      return;
    }
    // Date → ISO (le web envoie YYYY-MM-DD ou ISO).
    String? iso;
    if (_birthDate.text.trim().isNotEmpty) {
      final DateTime? d = DateTime.tryParse(
          _birthDate.text.trim().split('/').reversed.join('-'));
      iso = d?.toIso8601String().substring(0, 10);
    }
    if (mounted) {
      Navigator.of(context).pop(<String, dynamic>{
        'payload': <String, dynamic>{
          'lastName': _lastName.text.trim(),
          'firstName': _firstName.text.trim(),
          if (iso != null) 'dateOfBirth': iso,
          if (_gender.isNotEmpty) 'gender': _gender,
          if (_nationality.text.trim().isNotEmpty)
            'nationality': _nationality.text.trim(),
          if (_npi.text.trim().isNotEmpty) 'npi': _npi.text.trim(),
          'primaryLanguage': _language,
          'academicYearId': widget.yearId,
          'schoolLevelId': _levelId,
        },
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.88,
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border:
                    Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Créer un nouvel élève',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                        const Text(
                            'Remplissez les informations pour créer un nouvel élève',
                            style: TextStyle(
                                fontSize: 11, color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (_error != null) ...<Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFECDD3)),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF9F1239))),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
                      children: <Widget>[
                        Expanded(child: HelmField(
                            label: 'Nom *',
                            controller: _lastName,
                            hint: 'Nom de famille')),
                        const SizedBox(width: 10),
                        Expanded(child: HelmField(
                            label: 'Prénom *',
                            controller: _firstName,
                            hint: 'Prénom')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: HelmField(
                            label: 'Date de naissance',
                            controller: _birthDate,
                            hint: 'JJ/MM/AAAA',
                            readOnly: true,
                            onTap: () async {
                              final DateTime? picked = await showDatePicker(
                                context: context,
                                initialDate: DateTime(2012, 9, 1),
                                firstDate: DateTime(1990),
                                lastDate: DateTime.now(),
                                locale: const Locale('fr', 'FR'),
                              );
                              if (picked != null) {
                                _birthDate.text =
                                    DateFormat('dd/MM/yyyy').format(picked);
                                setState(() {});
                              }
                            },
                            suffixIcon: const Icon(Icons.calendar_today,
                                size: 15, color: HelmPalette.graphite500),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: HelmSelect(
                            label: 'Genre',
                            value: _gender,
                            items: const <({String value, String label})>[
                              (value: '', label: 'Sélectionner'),
                              (value: 'M', label: 'Masculin'),
                              (value: 'F', label: 'Féminin'),
                            ],
                            onChanged: (String? v) =>
                                setState(() => _gender = v ?? ''),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_loadingLevels)
                      const Center(
                          child: Padding(
                              padding: EdgeInsets.all(12),
                              child: CircularProgressIndicator(strokeWidth: 2)))
                    else
                      HelmSelect(
                        label: 'Niveau scolaire *',
                        value: _levelId,
                        items: <({String value, String label})>[
                          (value: '', label: '— Sélectionner —'),
                          ..._schoolLevels
                              .map((SchoolLevelOption l) =>
                                  (value: l.id, label: l.label))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            setState(() => _levelId = v ?? ''),
                      ),
                    const SizedBox(height: 10),
                    HelmField(
                        label: 'Nationalité',
                        controller: _nationality,
                        hint: 'Ex : Béninoise'),
                    const SizedBox(height: 10),
                    HelmField(
                        label: 'NPI (Numéro d\u2019Identification Personnel)',
                        controller: _npi),
                    const SizedBox(height: 10),
                    HelmSelect(
                      label: 'Langue principale',
                      value: _language,
                      items: const <({String value, String label})>[
                        (value: 'FR', label: 'Français'),
                        (value: 'EN', label: 'Anglais'),
                      ],
                      onChanged: (String? v) =>
                          setState(() => _language = v ?? 'FR'),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border:
                    Border(top: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: PillButton(
                      label: 'Annuler',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SolidButton(
                      label: 'Créer',
                      onPressed: _submit,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modal « Import de masse » — FormModal CSV de la shell web
// ─────────────────────────────────────────────────────────────────────────────

class _CsvImportSheet extends StatefulWidget {
  const _CsvImportSheet({required this.yearId});

  final String yearId;

  @override
  State<_CsvImportSheet> createState() => _CsvImportSheetState();
}

class _CsvImportSheetState extends State<_CsvImportSheet> {
  final TextEditingController _text = TextEditingController();
  bool _importing = false;
  String _levelId = '';
  List<SchoolLevelOption> _schoolLevels = const <SchoolLevelOption>[];
  bool _loadingLevels = true;
  int _success = 0;
  int _failed = 0;

  @override
  void initState() {
    super.initState();
    _loadLevels();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadLevels() async {
    final StudentsRepository repo = StudentsRepository(
        ProviderScope.containerOf(context).read(apiClientProvider).dio);
    final List<SchoolLevelOption>? levels = await repo.schoolLevels();
    if (!mounted) return;
    setState(() {
      _schoolLevels = levels ?? const <SchoolLevelOption>[];
      _loadingLevels = false;
    });
  }

  Future<void> _runImport() async {
    final List<String> lines = _text.text
        .split('\n')
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .toList();
    if (lines.length <= 1) return;
    if (_levelId.isEmpty) {
      setState(() => _failed = -1); // -1 = erreur niveau
      return;
    }
    setState(() {
      _importing = true;
      _success = 0;
      _failed = 0;
    });
    final StudentsRepository repo = StudentsRepository(
        ProviderScope.containerOf(context).read(apiClientProvider).dio);
    final List<String> rows = lines.sublist(1); // skip header
    for (final String raw in rows) {
      final List<String> parts =
          raw.split(RegExp(r'[;,]')).map((String p) => p.trim()).toList();
      final String? lastName = parts.isNotEmpty ? parts[0] : null;
      final String? firstName = parts.length > 1 ? parts[1] : null;
      final String? dateRaw = parts.length > 2 ? parts[2] : null;
      if (lastName == null ||
          firstName == null ||
          lastName.isEmpty ||
          firstName.isEmpty) {
        setState(() => _failed++);
        continue;
      }
      String? dateOfBirth;
      if (dateRaw != null && dateRaw.isNotEmpty) {
        final RegExpMatch? m =
            RegExp(r'^(\d{2})[\/\-](\d{2})[\/\-](\d{4})$').firstMatch(dateRaw);
        if (m != null) {
          dateOfBirth = '${m.group(3)}-${m.group(2)}-${m.group(1)}';
        }
      }
      final String? err = await repo.createStudent(<String, dynamic>{
        'firstName': firstName,
        'lastName': lastName,
        if (dateOfBirth != null) 'dateOfBirth': dateOfBirth,
        'academicYearId': widget.yearId,
        'schoolLevelId': _levelId,
      });
      setState(() {
        if (err == null) {
          _success++;
        } else {
          _failed++;
        }
      });
    }
    setState(() => _importing = false);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border:
                    Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Import de masse d\u2019élèves',
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                        Text(
                            'Collez un CSV simple (Nom,Prénom,DateNaissance '
                            'JJ/MM/AAAA optionnelle).',
                            style: TextStyle(
                                fontSize: 11, color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (_loadingLevels)
                      const Center(
                          child: Padding(
                              padding: EdgeInsets.all(12),
                              child: CircularProgressIndicator(strokeWidth: 2)))
                    else
                      HelmSelect(
                        label: 'Niveau scolaire *',
                        value: _levelId,
                        items: <({String value, String label})>[
                          (value: '', label: '— Sélectionner —'),
                          ..._schoolLevels
                              .map((SchoolLevelOption l) =>
                                  (value: l.id, label: l.label))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            setState(() => _levelId = v ?? ''),
                      ),
                    const SizedBox(height: 12),
                    const Text(
                      'FORMAT ATTENDU (SÉPARATEUR POINT-VIRGULE OU VIRGULE) AVEC EN-TÊTE :',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 4),
                    const Text('Nom,Prénom,DateNaissance',
                        style: TextStyle(
                            fontSize: 11.5, fontFamily: 'monospace')),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _text,
                      maxLines: 10,
                      style: const TextStyle(
                          fontSize: 11, fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        hintText: 'Nom,Prénom,DateNaissance\n'
                            'DUPONT,Jean,12/09/2012\nDOE,Jane,01/01/2013',
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide:
                              const BorderSide(color: HelmPalette.borderInput),
                        ),
                      ),
                    ),
                    if (_success > 0 || _failed > 0) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        'Import terminé : ${kNum.format(_success)} ligne(s) '
                        'réussie(s), ${kNum.format(_failed)} en échec.',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                    if (_failed == -1)
                      const Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Text('Sélectionnez un niveau scolaire.',
                            style: TextStyle(
                                fontSize: 12, color: Color(0xFF9F1239))),
                      ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border:
                    Border(top: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: PillButton(
                      label: 'Annuler',
                      onPressed: _importing
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SolidButton(
                      label: 'Importer',
                      isLoading: _importing,
                      onPressed: (_importing || _text.text.trim().isEmpty)
                          ? null
                          : _runImport,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

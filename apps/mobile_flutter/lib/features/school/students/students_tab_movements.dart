import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_controller.dart';
import 'students_models.dart';
import 'students_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Sorties & Abandons » — réplique de StudentMovementsContent.tsx.
//
//  • 5 stats globales (compteurs SQL du backend /students/statistics).
//  • Filtres serveur : recherche, statut, année, niveau, classe + reset.
//  • PDF Abandons (classe sélectionnée / global par niveau) — pattern
//    « lien copiable » établi de l'app mobile.
//  • Tableau web-conforme : Élève | Matricule | Classe | Statut | Actions.
//  • Actions par statut : Abandonner / Archiver (actif) et Réintégrer
//    (abandon/archivé) via les modals à motif du web.
// ═══════════════════════════════════════════════════════════════════════════

class StudentsMovementsTab extends ConsumerStatefulWidget {
  const StudentsMovementsTab({super.key});

  @override
  ConsumerState<StudentsMovementsTab> createState() =>
      _StudentsMovementsTabState();
}

class _StudentsMovementsTabState extends ConsumerState<StudentsMovementsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<SchoolLevelOption>? _levels;
  List<YearOption>? _years;

  static const List<({String value, String label})> _statuses =
      <({String value, String label})>[
    (value: '', label: 'Tous les statuts'),
    (value: 'ACTIVE', label: 'Actifs'),
    (value: 'WITHDRAWN', label: 'Abandons'),
    (value: 'ARCHIVED', label: 'Archivés'),
    (value: 'TRANSFERRED', label: 'Transférés'),
  ];

  @override
  void initState() {
    super.initState();
    _loadFilterSources();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFilterSources() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      ctrl.repo.schoolLevels(),
      ctrl.repo.academicYears(),
    ]);
    if (!mounted) return;
    setState(() {
      _levels = res[0] as List<SchoolLevelOption>?;
      _years = res[1] as List<YearOption>?;
    });
  }

  void _onSearch(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      ref.read(studentsModuleProvider.notifier).searchStudents(q);
    });
  }

  bool get _hasFilters {
    final StudentsState st = ref.read(studentsModuleProvider);
    return st.studentsStatus.isNotEmpty ||
        st.studentsLevelId.isNotEmpty ||
        st.studentsClassId.isNotEmpty ||
        st.studentsYearId.isNotEmpty ||
        st.studentsSearch.isNotEmpty;
  }

  Future<void> _resetFilters() async {
    _searchCtrl.clear();
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    ctrl.state = ctrl.state.copyWith(
      studentsSearch: '',
      studentsStatus: '',
      studentsLevelId: '',
      studentsClassId: '',
      studentsYearId: '',
    );
    await ctrl.loadStudents(page: 1);
  }

  // ── PDF Abandons (classe / global) — même protocole que le web ──

  /// ⭐ 2026-12-12 (indépendance Vercel) — téléchargement AUTHENTIFIÉ via
  /// l'ApiClient (API Railway directe) + enregistrement dans Téléchargements
  /// publics (ExportService.downloadAndShare → saveToDownloads), au lieu d'un
  /// lien Vercel copiable exigeant la session web.
  Future<void> _downloadAbandonsPdf(
      String title, String path, String fallbackName, String yearId,
      {String? code}) async {
    await ExportService.runWithLoader(
      context,
      'Génération du PDF…',
      'Enregistré dans Téléchargements.',
      () => ExportService.downloadAndShare(
        context,
        ref,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: path,
        query: <String, dynamic>{
          'academicYearId': yearId,
          'status': 'WITHDRAWN',
          // PDF de liste de classe (abandons) : comptage physique.
          if (path.contains('/class-list/')) 'mode': 'physical',
          if (code != null && code.isNotEmpty) 'code': code,
        },
        fallbackFileName: fallbackName,
        shareText: title,
      ),
    );
  }

  void _exportClassPdf(String classId, String yearId) {
    _downloadAbandonsPdf(
      'PDF Abandons — classe sélectionnée',
      '/students/class-list/$classId/pdf',
      'Abandons_Classe_$classId.pdf',
      yearId,
    );
  }

  /// PDF global — le web génère un PDF par niveau ; sans niveau sélectionné
  /// on propose le choix du niveau (même résultat, un lien par niveau).
  void _exportGlobalPdf(String yearId, String? selectedLevelId) {
    final List<SchoolLevelOption> levels = _levels ?? const <SchoolLevelOption>[];
    final SchoolLevelOption? selected = selectedLevelId == null
        ? null
        : levels.where((SchoolLevelOption l) => l.id == selectedLevelId).firstOrNull;
    if (selected != null) {
      _downloadAbandonsPdf(
        'PDF Abandons — ${selected.label}',
        '/students/export/all-classes-pdf',
        'Abandons_${selected.code ?? selected.label}.pdf',
        yearId,
        code: selected.code ?? selected.label.toUpperCase(),
      );
      return;
    }
    if (levels.isEmpty) {
      showError(context, 'Aucun niveau scolaire disponible pour l\'export.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('PDF Abandons — choisir un niveau',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900)),
              const SizedBox(height: 6),
              const Text(
                'Comme sur le web, un PDF d\'abandons est généré par niveau.',
                style: TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              for (final SchoolLevelOption l in levels)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: HelmCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 11),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _downloadAbandonsPdf(
                        'PDF Abandons — ${l.label}',
                        '/students/export/all-classes-pdf',
                        'Abandons_${l.code ?? l.label}.pdf',
                        yearId,
                        code: l.code ?? l.label.toUpperCase(),
                      );
                    },
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.picture_as_pdf_outlined,
                            size: 17, color: Color(0xFFBE123C)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(l.label,
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900)),
                        ),
                        const Icon(Icons.chevron_right,
                            size: 16, color: HelmPalette.graphite500),
                      ],
                    ),
                  ),
                ),
            ],
          ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Actions (modals à motif du web) ──

  Future<void> _openAction(StudentListItem student, String type) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    final (String title, String hint) = switch (type) {
      'withdraw' => (
          'Marquer comme abandon',
          'Ex : Déménagement, changement d\'école...'
        ),
      'archive' => ('Archiver l\'élève', 'Ex : Fin d\'année scolaire...'),
      _ => ('Réintégrer l\'élève', ''),
    };
    final String? reason = await _reasonDialog(title, hint,
        needsReason: type != 'reactivate');
    if (reason == null || !mounted) return;
    final String? err = switch (type) {
      'withdraw' => await ctrl.repo.withdrawStudent(
          studentId: student.id,
          academicYearId: yearId,
          exitReason: reason.isEmpty ? 'Abandon' : reason),
      'archive' => await ctrl.repo.archiveStudent(
          student.id, reason.isEmpty ? 'Archive demandée' : reason),
      _ => await ctrl.repo.reintegrateStudent(
          studentId: student.id,
          academicYearId: yearId,
          schoolLevelId: student.schoolLevelId),
    };
    if (!mounted) return;
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(context, switch (type) {
      'withdraw' => '${student.fullName} marqué comme abandon',
      'archive' => '${student.fullName} archivé',
      _ => '${student.fullName} réintégré',
    });
    await ctrl.reloadStudents();
  }

  Future<String?> _reasonDialog(String title, String hint,
      {required bool needsReason}) async {
    final TextEditingController ctrl = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title,
            style:
                const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (needsReason) ...<Widget>[
              Text(
                title.contains('abandon')
                    ? 'Motif de l\'abandon'
                    : 'Motif de l\'archivage',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: ctrl,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: hint,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: HelmPalette.borderInput),
                  ),
                ),
              ),
            ] else
              const Text(
                'L\'élève sera réintégré avec le statut ACTIF. Il retrouvera '
                'l\'accès à tous les services.',
                style: TextStyle(fontSize: 13, height: 1.5),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: title.contains('Réintégrer')
                  ? const Color(0xFF059669)
                  : const Color(0xFFDC2626),
            ),
            child: Text(title.contains('Réintégrer') ? 'Réintégrer' : 'Confirmer',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return null;
    return needsReason ? ctrl.text.trim() : '';
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Rendu
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final StudentStatistics? s = st.statistics;
    final StudentPage? page = st.studentsPage;
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String currentYear = st.studentsYearId;
    // ⭐ 2026-12-12 (retour promoteur) — tri client alphabétique : nom puis
    //    prénom (insensible à la casse), sur les champs BRUTS lastName /
    //    firstName (l'affichage transforme en NOM MAJUSCULE — on ne trie pas
    //    sur le libellé formaté). Copie : l'état du contrôleur reste inchangé.
    final List<StudentListItem> sortedStudents =
        List<StudentListItem>.from(page?.data ?? const <StudentListItem>[])
          ..sort((StudentListItem a, StudentListItem b) {
            final int cmp = a.lastName
                .toLowerCase()
                .compareTo(b.lastName.toLowerCase());
            if (cmp != 0) return cmp;
            return a.firstName
                .toLowerCase()
                .compareTo(b.firstName.toLowerCase());
          });

    final int transferred =
        (s?.byStatus ?? const <StatusCount>[])
            .where((StatusCount x) => x.status == 'TRANSFERRED')
            .fold<int>(0, (int a, StatusCount b) => a + b.count);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: <Widget>[
        // ── Stats globales (vrais compteurs backend) ──
        LayoutBuilder(
          builder: (BuildContext ctx, BoxConstraints c) {
            final int perRow = c.maxWidth >= 680 ? 5 : 3;
            final List<Widget> cards = <Widget>[
              Expanded(
                child: MiniStat(
                    'Total', kNum.format(s?.total ?? 0), HelmPalette.navy700,
                    const Color(0xFFEFF6FF)),
              ),
              Expanded(
                child: MiniStat('Actifs', kNum.format(s?.active ?? 0),
                    const Color(0xFF166534), const Color(0xFFDCFCE7)),
              ),
              Expanded(
                child: MiniStat('Abandons', kNum.format(s?.withdrawn ?? 0),
                    const Color(0xFF9F1239), const Color(0xFFFFE4E6)),
              ),
              Expanded(
                child: MiniStat('Archivés', kNum.format(s?.archived ?? 0),
                    const Color(0xFF92400E), const Color(0xFFFFFBEB)),
              ),
              Expanded(
                child: MiniStat('Transférés', kNum.format(transferred),
                    const Color(0xFF6D28D9), const Color(0xFFEDE9FE)),
              ),
            ];
            final List<List<Widget>> chunks = <List<Widget>>[];
            for (int i = 0; i < cards.length; i += perRow) {
              chunks.add(cards.sublist(
                  i, (i + perRow) > cards.length ? cards.length : i + perRow));
            }
            return Column(
              children: <Widget>[
                for (final List<Widget> row in chunks)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        for (int j = 0; j < row.length; j++) ...<Widget>[
                          if (j > 0) const SizedBox(width: 8),
                          row[j],
                        ],
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),

        // ── Toolbar filtres (bg blanc, comme le web) ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(Icons.filter_list,
                      size: 15, color: HelmPalette.graphite500),
                  const SizedBox(width: 6),
                  const Text('FILTRES',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: HelmPalette.graphite500)),
                ],
              ),
              const SizedBox(height: 9),
              SearchField(
                controller: _searchCtrl,
                hint: 'Rechercher un élève...',
                onChanged: _onSearch,
              ),
              const SizedBox(height: 9),
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final bool wide = c.maxWidth >= 680;
                  final List<Widget> selects = <Widget>[
                    Expanded(
                      child: HelmSelect(
                        label: 'Statut',
                        value: st.studentsStatus,
                        items: _statuses,
                        onChanged: (String? v) => ctrl.filterStudentsByStatus(v ?? ''),
                      ),
                    ),
                    Expanded(
                      child: HelmSelect(
                        label: 'Année scolaire',
                        value: st.studentsYearId,
                        items: <({String value, String label})>[
                          (value: '', label: 'Année courante du contexte'),
                          ...(_years ?? const <YearOption>[])
                              .map((YearOption y) =>
                                  (value: y.id, label: y.name))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            ctrl.filterStudentsByYear(v ?? ''),
                      ),
                    ),
                    Expanded(
                      child: HelmSelect(
                        label: 'Niveau',
                        value: st.studentsLevelId,
                        items: <({String value, String label})>[
                          (value: '', label: 'Tous les niveaux'),
                          ...(_levels ?? const <SchoolLevelOption>[])
                              .map((SchoolLevelOption l) =>
                                  (value: l.id, label: l.label))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            ctrl.filterStudentsByLevel(v ?? ''),
                      ),
                    ),
                    Expanded(
                      child: HelmSelect(
                        label: 'Classe',
                        value: st.studentsClassId,
                        enabled: st.studentsLevelId.isNotEmpty,
                        items: <({String value, String label})>[
                          (value: '', label: 'Toutes les classes'),
                          ...(st.classes ?? const <ClassNode>[])
                              .where((ClassNode cl) =>
                                  st.studentsLevelId.isEmpty ||
                                  cl.levelId == st.studentsLevelId)
                              .map((ClassNode cl) =>
                                  (value: cl.id, label: cl.name))
                              .toList(),
                        ],
                        onChanged: (String? v) =>
                            ctrl.filterStudentsByClass(v ?? ''),
                      ),
                    ),
                  ];
                  return Column(
                    children: <Widget>[
                      for (int i = 0; i < selects.length; i += (wide ? 2 : 1))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 9),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              for (int j = i;
                                  j < selects.length &&
                                      j < i + (wide ? 2 : 1);
                                  j++) ...<Widget>[
                                if (j > i) const SizedBox(width: 8),
                                selects[j],
                              ],
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  if (_hasFilters)
                    PillButton(
                      label: 'Réinitialiser',
                      icon: Icons.close,
                      compact: true,
                      color: HelmPalette.graphite700,
                      bg: const Color(0xFFF1F5F9),
                      border: HelmPalette.borderInput,
                      onPressed: _resetFilters,
                    ),
                  if (st.studentsClassId.isNotEmpty && currentYear.isNotEmpty)
                    PillButton(
                      label: 'PDF Abandons (classe)',
                      icon: Icons.picture_as_pdf_outlined,
                      compact: true,
                      color: const Color(0xFFBE123C),
                      bg: const Color(0xFFFFF1F2),
                      border: const Color(0xFFFECDD3),
                      onPressed: () =>
                          _exportClassPdf(st.studentsClassId, currentYear),
                    ),
                  if (currentYear.isNotEmpty)
                    PillButton(
                      label: 'PDF Abandons (global)',
                      icon: Icons.picture_as_pdf_outlined,
                      compact: true,
                      color: HelmPalette.graphite700,
                      bg: const Color(0xFFF8FAFC),
                      border: HelmPalette.borderInput,
                      onPressed: () =>
                          _exportGlobalPdf(currentYear, st.studentsLevelId),
                    ),
                  Text(
                    '${kNum.format(page?.total ?? 0)} élève(s) · page '
                    '${page?.page ?? 1}/${page?.totalPages ?? 1}',
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.borderInput),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Tableau (Élève | Matricule | Classe | Statut | Actions) ──
        if (st.studentsLoading && page == null)
          const ShimmerBox(width: double.infinity, height: 240, radius: 14)
        else
          WebTable(
            emptyMessage: 'Aucun élève trouvé avec ces filtres',
            columns: const <HelmColumn>[
              HelmColumn('Élève'),
              HelmColumn('Matricule'),
              HelmColumn('Classe'),
              HelmColumn('Statut'),
              HelmColumn('Actions'),
            ],
            rows: <HelmRowData>[
              for (final StudentListItem student in sortedStudents)
                HelmRowData(
                  onTap: student.status == 'ACTIVE' && student.isActive
                      ? () => _openAction(student, 'withdraw')
                      : null,
                  cells: <Widget>[
                    Row(
                      children: <Widget>[
                        InitialsAvatar(name: student.fullName, size: 34),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${helmFormatLastName(student.lastName)} ${helmFormatFirstName(student.firstName)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900,
                                ),
                              ),
                              if (student.dateOfBirth != null &&
                                  student.dateOfBirth!.isNotEmpty)
                                Text(
                                  'Né(e) le ${fmtDate(student.dateOfBirth)}',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    color: HelmPalette.graphite500,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Text(
                      student.matricule ?? student.studentCode,
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: HelmPalette.graphite700,
                      ),
                    ),
                    student.className != null && student.className!.isNotEmpty
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              student.className!,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite700,
                              ),
                            ),
                          )
                        : const Text('Non affecté',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontStyle: FontStyle.italic,
                                color: HelmPalette.borderInput)),
                    statusBadge(student.status),
                    _actionButtons(student),
                  ],
                ),
            ],
          ),
        const SizedBox(height: 12),
        if (page != null)
          PagerBar(
            page: page.page,
            totalPages: page.totalPages,
            total: page.total,
            onPrev: () => ctrl.loadStudents(page: page.page - 1),
            onNext: () => ctrl.loadStudents(page: page.page + 1),
          ),
      ],
    );
  }

  Widget _actionButtons(StudentListItem student) {
    final bool active = student.status == 'ACTIVE' && student.isActive;
    final bool reintegrable =
        student.status == 'WITHDRAWN' || student.status == 'ARCHIVED';
    if (!active && !reintegrable) {
      return const Text('—', style: TextStyle(color: HelmPalette.graphite500));
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        if (active) ...<Widget>[
          PillButton(
            label: 'Abandonner',
            icon: Icons.logout,
            compact: true,
            color: const Color(0xFFBE123C),
            bg: const Color(0xFFFFF1F2),
            border: const Color(0xFFFECDD3),
            onPressed: () => _openAction(student, 'withdraw'),
          ),
          PillButton(
            label: 'Archiver',
            icon: Icons.inventory_2_outlined,
            compact: true,
            color: HelmPalette.graphite700,
            bg: const Color(0xFFF8FAFC),
            border: HelmPalette.borderInput,
            onPressed: () => _openAction(student, 'archive'),
          ),
        ],
        if (reintegrable)
          PillButton(
            label: 'Réintégrer',
            icon: Icons.restart_alt,
            compact: true,
            color: const Color(0xFF047857),
            bg: const Color(0xFFECFDF5),
            border: const Color(0xFFA7F3D0),
            onPressed: () => _openAction(student, 'reactivate'),
          ),
      ],
    );
  }
}

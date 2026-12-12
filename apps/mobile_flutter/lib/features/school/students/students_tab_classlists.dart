import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import 'students_controller.dart';
import 'students_models.dart';
import 'students_widgets.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Liste des Élèves » — réplique de StudentClassListsContent.tsx.
//
// Affiche les élèves par classe PHYSIQUE (ex : CE1-A) — le complément de
// l'onglet Inscriptions qui groupe par classe OFFICIELLE. Mêmes règles que
// les exports EducMaster : statuts d'inscription officiels et exclusions
// (abandon / transfert / exclusion / archivé).
//
//  • Arborescence niveau → classe physique → table N°|Nom et Prénom(s)|
//    Matricule|Sexe|Statut — colonnes exactes du web.
//  • Section « Non affectés » avec la colonne « Classe officielle ».
//  • Excel global / PDF global (mode physical) + PDF/Excel par classe.
//  • Bouton « Générer matricules » (bulk-setup) et import CSV de masse.
// ═══════════════════════════════════════════════════════════════════════════

const Set<String> _kOfficialListStatuses = <String>{
  'ACTIVE', 'ADMITTED', 'RE_ENROLLED', 'PROMOTED', 'ENROLLED', 'VALIDATED',
};
const Set<String> _kExcludedStudentStatuses = <String>{
  'WITHDRAWN', 'TRANSFERRED', 'EXCLUDED', 'ARCHIVED',
};

bool _isOfficiallyEnrolled(Enrollment e) =>
    _kOfficialListStatuses.contains(e.status) &&
    !_kExcludedStudentStatuses.contains(e.studentStatus);

class StudentsClassListsTab extends ConsumerStatefulWidget {
  const StudentsClassListsTab({super.key});

  @override
  ConsumerState<StudentsClassListsTab> createState() =>
      _StudentsClassListsTabState();
}

class _StudentsClassListsTabState extends ConsumerState<StudentsClassListsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expandedLevels = <String>{};
  final Set<String> _expandedClasses = <String>{};
  bool _bulkSetupLoading = false;
  String _pdfGeneratingClassId = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Exports réels (téléchargement binaire authentifié → Téléchargements) ──
  Future<void> _downloadExport(
    String path,
    Map<String, dynamic> query,
    String fallbackFileName,
    String shareText,
  ) async {
    await ExportService.runWithLoader(
        context, 'Génération du fichier…', 'Enregistré dans Téléchargements.',
        () async {
      final Response<List<int>> res =
          await ref.read(apiClientProvider).dio.get<List<int>>(
                path,
                queryParameters: query,
                options: Options(responseType: ResponseType.bytes),
              );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return false;
      // ⭐ 2026-12-13 (parité web) — « Télécharger » = fichier SAUVEGARDÉ dans
      //    le dossier Téléchargements public du téléphone (plus de feuille de
      //    partage interprétée comme un échec de téléchargement).
      return ExportService.saveToDownloads(
        bytes: Uint8List.fromList(data),
        fileName: ExportService.fileNameFromHeaders(res.headers, fallbackFileName),
        shareText: shareText,
      );
    });
  }

  // GET /students/export/global-physical-excel — une feuille par section.
  void _exportGlobalExcel(String yearId) => _downloadExport(
        '/students/export/global-physical-excel',
        <String, dynamic>{'academicYearId': yearId},
        'ToutesSections.xlsx',
        'Excel global — toutes les sections',
      );

  // GET /students/export/global-physical-pdf — page-break par section.
  void _exportGlobalPdf(String yearId) => _downloadExport(
        '/students/export/global-physical-pdf',
        <String, dynamic>{'academicYearId': yearId},
        'Listes_ToutesSections.pdf',
        'PDF global — toutes les sections',
      );

  // GET /students/class-list/:id/pdf/stored — PDF stocké en base.
  void _viewClassPdf(String classId, String yearId) => _downloadExport(
        '/students/class-list/$classId/pdf/stored',
        <String, dynamic>{'academicYearId': yearId, 'mode': 'physical'},
        'Liste_de_classe.pdf',
        'Liste de classe (PDF stocké)',
      );

  // GET /students/export/physical-class-excel — Excel de la section.
  void _exportClassExcel(String classId, String yearId) => _downloadExport(
        '/students/export/physical-class-excel',
        <String, dynamic>{'academicYearId': yearId, 'classId': classId},
        'Liste_de_section.xlsx',
        'Excel de la section',
      );

  // GET /students/export/class-excel — Excel de la classe OFFICIELLE
  // (BFF web : GET /api/students/export/class-excel
  //  ?academicYearId=…&classId=… — students.service.ts :1690).
  void _exportOfficialClassExcel(String classId, String yearId) =>
      _downloadExport(
        '/students/export/class-excel',
        <String, dynamic>{'academicYearId': yearId, 'classId': classId},
        'Liste_de_classe.xlsx',
        'Excel de la classe officielle',
      );

  // ── Générer le PDF d'une classe (POST generate, comme le web) ──

  Future<void> _generateClassPdf(String classId, String yearId) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    setState(() => _pdfGeneratingClassId = classId);
    final String? err = await ctrl.repo.generateClassListPdf(
        classId: classId, academicYearId: yearId, mode: 'physical');
    if (!mounted) return;
    setState(() => _pdfGeneratingClassId = '');
    if (err != null) {
      showError(context, 'Erreur PDF : $err');
      return;
    }
    showSuccess(context, 'PDF généré et enregistré');
  }

  // ── Zap « Générer matricules » (bulk-setup) ──

  Future<void> _bulkSetup() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    final bool ok = await confirmDialog(
      context,
      title: 'Générer les matricules',
      message: 'Générer les matricules, comptes financiers et admissions pour '
          'TOUS les élèves sans matricule ? Cela peut prendre quelques minutes.',
      confirmLabel: 'Générer',
      confirmColor: const Color(0xFFB45309),
      icon: Icons.bolt,
    );
    if (!ok || !mounted) return;
    setState(() => _bulkSetupLoading = true);
    final String? err = await ctrl.repo.bulkSetup(yearId);
    if (!mounted) return;
    setState(() => _bulkSetupLoading = false);
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(context, 'Génération terminée');
    await ctrl.reloadEnrollments();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Rendu
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    // ⭐ 2026-12-12 (retour promoteur) — ordre alphabétique : nom puis prénom
    //    (insensible à la casse). Le GET /students/enrollments renvoie les
    //    inscriptions par date d'inscription décroissante ; on trie UNE fois
    //    à la source (copie — l'état du contrôleur reste inchangé) pour la
    //    table des sections ET la liste « Non affectés ».
    final List<Enrollment> all =
        List<Enrollment>.from(st.enrollments ?? const <Enrollment>[])
          ..sort((Enrollment a, Enrollment b) {
            final int cmp = a.studentLastName
                .toLowerCase()
                .compareTo(b.studentLastName.toLowerCase());
            if (cmp != 0) return cmp;
            return a.studentFirstName
                .toLowerCase()
                .compareTo(b.studentFirstName.toLowerCase());
          });
    final List<ClassNode> classes = st.classes ?? const <ClassNode>[];
    final String query = _searchCtrl.text.trim().toLowerCase();

    final List<Enrollment> official =
        all.where(_isOfficiallyEnrolled).toList();

    // Arborescence niveau → classe physique → élèves (comme le web).
    // Tri : les levels extraits des classes, ordre alphabétique.
    final Map<String, String> levelNames = <String, String>{};
    final Map<String, List<ClassNode>> classesByLevel = <String, List<ClassNode>>{};
    for (final ClassNode cl in classes) {
      final String levelId = cl.levelId ?? '';
      levelNames[levelId] = cl.levelLabel ?? 'Niveau';
      classesByLevel.putIfAbsent(levelId, () => <ClassNode>[]).add(cl);
    }
    final List<String> levelIds = classesByLevel.keys.toList()
      ..sort((String a, String b) => (levelNames[a] ?? '')
          .toLowerCase()
          .compareTo((levelNames[b] ?? '').toLowerCase()));

    // Non affectés : inscriptions officielles sans classe physique.
    final List<Enrollment> unassigned = official
        .where((Enrollment e) => e.classId == null || e.classId!.isEmpty)
        .toList();

    bool match(String s) => s.toLowerCase().contains(query);

    Widget classTable(List<Enrollment> students) {
      final List<Enrollment> filtered = query.isEmpty
          ? students
          : students
              .where((Enrollment e) =>
                  match(e.studentName) ||
                  match(e.matricule ?? e.studentCode ?? ''))
              .toList();
      if (filtered.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: Text('Aucun élève',
                style: TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500)),
          ),
        );
      }
      return WebTable(
        emptyMessage: 'Aucun élève',
        columns: const <HelmColumn>[
          HelmColumn('N°', numeric: true),
          HelmColumn('Nom et Prénom(s)'),
          HelmColumn('Matricule'),
          HelmColumn('Sexe'),
          HelmColumn('Statut'),
        ],
        rows: <HelmRowData>[
          for (int i = 0; i < filtered.length; i++)
            HelmRowData(
              cells: <Widget>[
                SizedBox(
                  width: 30,
                  child: Text('${i + 1}',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite700)),
                ),
                Text(
                  filtered[i].studentName,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navy900),
                ),
                Text(
                  filtered[i].matricule ??
                      filtered[i].studentCode ??
                      '—',
                  style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: HelmPalette.graphite700),
                ),
                Text(
                  filtered[i].genderLabel,
                  style: const TextStyle(
                      fontSize: 11.5, color: HelmPalette.graphite700),
                ),
                statusBadge(filtered[i].status),
              ],
            ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: <Widget>[
        // ── Toolbar : recherche + exports + zap ──
        SearchField(
          controller: _searchCtrl,
          hint: 'Rechercher un élève par nom ou matricule...',
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 9),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            PillButton(
              label: 'Excel global',
              icon: Icons.grid_on_outlined,
              compact: true,
              color: const Color(0xFF047857),
              bg: const Color(0xFFECFDF5),
              border: const Color(0xFFA7F3D0),
              onPressed: () async {
                final String? yearId =
                    await ctrl.currentYearId();
                if (yearId != null) _exportGlobalExcel(yearId);
              },
            ),
            PillButton(
              label: 'PDF global',
              icon: Icons.picture_as_pdf_outlined,
              compact: true,
              color: const Color(0xFFBE123C),
              bg: const Color(0xFFFFF1F2),
              border: const Color(0xFFFECDD3),
              onPressed: () async {
                final String? yearId =
                    await ctrl.currentYearId();
                if (yearId != null) _exportGlobalPdf(yearId);
              },
            ),
            PillButton(
              label: _bulkSetupLoading ? 'Génération...' : 'Générer matricules',
              icon: Icons.bolt,
              compact: true,
              color: const Color(0xFFB45309),
              bg: const Color(0xFFFFFBEB),
              border: const Color(0xFFFDE68A),
              isLoading: _bulkSetupLoading,
              onPressed: _bulkSetupLoading ? null : _bulkSetup,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Arborescence ──
        if (st.enrollmentsLoading && st.enrollments == null)
          const ShimmerBox(width: double.infinity, height: 260, radius: 14)
        else if (classes.isEmpty)
          const EmptyState(
            icon: Icons.warning_amber_rounded,
            message: 'Aucune classe physique trouvée pour ce contexte.\n'
                'Les sections physiques sont créées dans l\'onglet '
                '« Affectations & Mouvements » à partir des classes officielles.',
          )
        else
          for (final String levelId in levelIds)
            _LevelBlock(
              levelId: levelId,
              levelName: levelNames[levelId] ?? 'Niveau',
              expanded: _expandedLevels.contains(levelId) || query.isNotEmpty,
              onToggle: () => setState(() =>
                  _expandedLevels.contains(levelId)
                      ? _expandedLevels.remove(levelId)
                      : _expandedLevels.add(levelId)),
              classes: classesByLevel[levelId]!,
              official: official,
              expandedClasses: _expandedClasses,
              query: query,
              onToggleClass: (String id) => setState(() =>
                  _expandedClasses.contains(id)
                      ? _expandedClasses.remove(id)
                      : _expandedClasses.add(id)),
              pdfGeneratingClassId: _pdfGeneratingClassId,
              onGeneratePdf: _generateClassPdf,
              onViewPdf: _viewClassPdf,
              onExportExcel: _exportClassExcel,
              onExportOfficialExcel: _exportOfficialClassExcel,
              classTableBuilder: classTable,
            ),

        // ── Section « Non affectés » (comme le web) ──
        if (unassigned.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          SectionTitle('Non affectés — aucune section physique'),
          const SizedBox(height: 9),
          WebTable(
            emptyMessage: 'Aucun élève',
            columns: const <HelmColumn>[
              HelmColumn('N°', numeric: true),
              HelmColumn('Nom et Prénom(s)'),
              HelmColumn('Matricule'),
              HelmColumn('Classe officielle'),
              HelmColumn('Sexe'),
              HelmColumn('Statut'),
            ],
            rows: <HelmRowData>[
              for (final Enrollment e in unassigned)
                if (query.isEmpty ||
                    match(e.studentName) ||
                    match(e.matricule ?? e.studentCode ?? ''))
                  HelmRowData(
                    cells: <Widget>[
                      Text('${unassigned.indexOf(e) + 1}',
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700)),
                      Text(e.studentName,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.navy900)),
                      Text(e.matricule ?? e.studentCode ?? '—',
                          style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: HelmPalette.graphite700)),
                      Text(e.officialClassName ?? '—',
                          style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite700)),
                      Text(e.genderLabel,
                          style: const TextStyle(
                              fontSize: 11.5,
                              color: HelmPalette.graphite700)),
                      statusBadge(e.status),
                    ],
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bloc niveau → classes
// ─────────────────────────────────────────────────────────────────────────────

class _LevelBlock extends StatelessWidget {
  const _LevelBlock({
    required this.levelId,
    required this.levelName,
    required this.expanded,
    required this.onToggle,
    required this.classes,
    required this.official,
    required this.expandedClasses,
    required this.query,
    required this.onToggleClass,
    required this.pdfGeneratingClassId,
    required this.onGeneratePdf,
    required this.onViewPdf,
    required this.onExportExcel,
    required this.onExportOfficialExcel,
    required this.classTableBuilder,
  });

  final String levelId;
  final String levelName;
  final bool expanded;
  final VoidCallback onToggle;
  final List<ClassNode> classes;
  final List<Enrollment> official;
  final Set<String> expandedClasses;
  final String query;
  final ValueChanged<String> onToggleClass;
  final String pdfGeneratingClassId;
  final Future<void> Function(String classId, String yearId) onGeneratePdf;
  final void Function(String classId, String yearId) onViewPdf;
  final void Function(String classId, String yearId) onExportExcel;
  final void Function(String classId, String yearId) onExportOfficialExcel;
  final Widget Function(List<Enrollment> students) classTableBuilder;

  Color get _levelAccent {
    final String n = levelName.toUpperCase();
    if (n.contains('MAT')) return const Color(0xFFF59E0B);
    if (n.contains('PRIM')) return const Color(0xFF059669);
    if (n.contains('SEC') || n.contains('COLL') || n.contains('LYC')) {
      return HelmPalette.navy600;
    }
    return HelmPalette.navySite;
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> classWidgets = <Widget>[];
    if (expanded) {
      for (final ClassNode cl in classes) {
        final List<Enrollment> students = official
            .where((Enrollment e) => e.classId == cl.id)
            .toList();
        final bool classOpen =
            expandedClasses.contains(cl.id) || query.isNotEmpty;
        classWidgets.add(Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              // En-tête classe : nom + classe officielle + compteur + actions PDF/Excel
              InkWell(
                onTap: () => onToggleClass(cl.id),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(12)),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        classOpen
                            ? Icons.keyboard_arrow_down
                            : Icons.keyboard_arrow_right,
                        size: 18,
                        color: HelmPalette.graphite500,
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.class_outlined,
                          size: 15, color: _levelAccent),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          cl.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ),
                      if (cl.officialClassName != null &&
                          cl.officialClassName!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text('↳ ${cl.officialClassName}',
                              style: const TextStyle(
                                  fontSize: 9.5,
                                  fontStyle: FontStyle.italic,
                                  color: HelmPalette.graphite500)),
                        ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: _levelAccent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${students.length}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: _levelAccent,
                          ),
                        ),
                      ),
                      const Spacer(),
                      _ClassActions(
                        classId: cl.id,
                        studentsCount: students.length,
                        generating: pdfGeneratingClassId == cl.id,
                        onGeneratePdf: onGeneratePdf,
                        onViewPdf: onViewPdf,
                        onExportExcel: onExportExcel,
                        onExportOfficialExcel: onExportOfficialExcel,
                      ),
                    ],
                  ),
                ),
              ),
              if (classOpen)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: classTableBuilder(students),
                ),
            ],
          ),
        ));
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          Material(
            color: _levelAccent.withValues(alpha: 0.05),
            child: InkWell(
              onTap: onToggle,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: <Widget>[
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
                      size: 20,
                      color: HelmPalette.graphite500,
                    ),
                    const SizedBox(width: 7),
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: _levelAccent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.school_outlined,
                          size: 15, color: _levelAccent),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        levelName,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                    Text(
                      '${classes.length} classe(s)',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...classWidgets,
        ],
      ),
    );
  }
}

class _ClassActions extends StatelessWidget {
  const _ClassActions({
    required this.classId,
    required this.studentsCount,
    required this.generating,
    required this.onGeneratePdf,
    required this.onViewPdf,
    required this.onExportExcel,
    required this.onExportOfficialExcel,
  });

  final String classId;
  final int studentsCount;
  final bool generating;
  final Future<void> Function(String, String) onGeneratePdf;
  final void Function(String, String) onViewPdf;
  final void Function(String, String) onExportExcel;
  final void Function(String, String) onExportOfficialExcel;

  @override
  Widget build(BuildContext context) {
    Widget buildBtn(IconData icon, String tip, VoidCallback? onTap,
        {Color color = HelmPalette.navySite}) {
      return IconButton(
        onPressed: onTap,
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, size: 16, color: color),
      );
    }

    return Builder(builder: (BuildContext ctx) {
      // L'année vient du controller — lue à l'affichage via le contexte parent.
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          buildBtn(
              generating
                  ? Icons.hourglass_top
                  : Icons.picture_as_pdf_outlined,
              'Générer la liste de classe (PDF)',
              studentsCount == 0 || generating
                  ? null
                  : () async {
                      final String? yearId =
                          await ProviderScope.containerOf(ctx)
                              .read(studentsModuleProvider.notifier)
                              .currentYearId();
                      if (yearId != null && ctx.mounted) {
                        await onGeneratePdf(classId, yearId);
                      }
                    },
              color: const Color(0xFFBE123C)),
          buildBtn(
            Icons.visibility_outlined,
            'Visualiser la liste de classe',
            studentsCount == 0
                ? null
                : () async {
                    final String? yearId = await ProviderScope.containerOf(ctx)
                        .read(studentsModuleProvider.notifier)
                        .currentYearId();
                    if (yearId != null && ctx.mounted) {
                      onViewPdf(classId, yearId);
                    }
                  },
            color: HelmPalette.navy600,
          ),
          buildBtn(
            Icons.grid_on_outlined,
            'Générer le fichier Excel de cette section',
            studentsCount == 0
                ? null
                : () async {
                    final String? yearId = await ProviderScope.containerOf(ctx)
                        .read(studentsModuleProvider.notifier)
                        .currentYearId();
                    if (yearId != null && ctx.mounted) {
                      onExportExcel(classId, yearId);
                    }
                  },
            color: const Color(0xFF047857),
          ),
          buildBtn(
            Icons.table_chart_outlined,
            'Générer le fichier Excel de la classe officielle',
            studentsCount == 0
                ? null
                : () async {
                    final String? yearId = await ProviderScope.containerOf(ctx)
                        .read(studentsModuleProvider.notifier)
                        .currentYearId();
                    if (yearId != null && ctx.mounted) {
                      onExportOfficialExcel(classId, yearId);
                    }
                  },
            color: const Color(0xFF047857),
          ),
        ],
      );
    });
  }
}

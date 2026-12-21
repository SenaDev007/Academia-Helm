import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../finance/finance_accounts_focus_page.dart';
import 'students_controller.dart';
import 'students_repository.dart';
import 'students_models.dart';
import 'students_tab_import.dart';
import 'students_widgets.dart';


/// ⭐ 2026-12-09 (retour promoteur) — recadrage CENTRÉ au format officiel de
/// photo d'identité : 3:4 portrait, sortie 450×600 px. Parité avec le wizard
/// web (StudentEnrollmentForm.capturePhoto + ratio 3/4 du helper media).
/// Implémentation dart:ui pure — AUCUNE nouvelle dépendance (pas de
/// image_cropper) ; fallback tolérant : si le décodage/recadrage échoue,
/// on renvoie la data URL d'origine (comportement historique).
Future<String> cropToIdPhotoFormat(String dataUrl) async {
  try {
    if (!dataUrl.startsWith('data:')) return dataUrl;
    final Uint8List bytes = base64Decode(dataUrl.split(',').last);
    final ui.Codec codec = await ui.instantiateImageCodec(bytes);
    final ui.FrameInfo frame = await codec.getNextFrame();
    final ui.Image src = frame.image;
    const int targetW = 450;
    const int targetH = 600;
    const double targetRatio = targetW / targetH;
    int sx = 0;
    int sy = 0;
    int sw = src.width;
    int sh = src.height;
    final double srcRatio = src.width / src.height;
    if ((srcRatio - targetRatio).abs() > 0.01) {
      if (srcRatio > targetRatio) {
        sw = (src.height * targetRatio).round();
        sx = (src.width - sw) ~/ 2;
      } else {
        sh = (src.width / targetRatio).round();
        sy = (src.height - sh) ~/ 2;
      }
    }
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    canvas.drawImageRect(
      src,
      Rect.fromLTWH(sx.toDouble(), sy.toDouble(), sw.toDouble(), sh.toDouble()),
      Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
      Paint(),
    );
    final ui.Image out = await recorder.endRecording().toImage(targetW, targetH);
    final ByteData? bd = await out.toByteData(format: ui.ImageByteFormat.png);
    src.dispose();
    out.dispose();
    if (bd == null) return dataUrl;
    return 'data:image/png;base64,${base64Encode(bd.buffer.asUint8List())}';
  } catch (_) {
    return dataUrl; // fallback : photo non recadrée (jamais bloquant)
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Inscriptions » — réplique de EnrollmentsContent.tsx.
//
//  • 5 stats (Inscrits, Nouveaux, Réinscrits, En attente, Total).
//  • Toolbar : recherche, Excel global, PDF global, Importer (Excel wizard),
//    Réinscription lot, Nouvelle inscription (wizard complet
//    preRegister → admit → guardians, avec étape Photo).
//  • Arborescence NIVEAU → CLASSE OFFICIELLE → table N°|Nom et Prénom(s)|
//    Matricule|Sexe|Type|Statut|Actions (colonnes web) + section non affectés.
//  • Actions par ligne : Valider, Éditer/Compléter, Générer matricule,
//    Réinscrire, bascule Nouveau↔Ancien, Régime & Finance (navigation croisée
//    vers Comptes élèves avec pré-sélection de l'élève), Supprimer
//    (PRE_REGISTERED/ADMITTED).
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kIsoDate = DateFormat('yyyy-MM-dd');

String _typeLabel(String? t) => switch (t) {
      'NEW' => 'Nouveau',
      'REPEAT' => 'Ancien',
      'RE_ENROLLMENT' => 'Réinscription',
      'PROMOTED' => 'Promu',
      'PROMOTION' => 'Promu',
      'DIRECT' => 'Direct',
      'REINTEGRATED' => 'Réintégré',
      'TRANSFER' => 'Transféré',
      null => '—',
      _ => t,
    };

class StudentsEnrollmentsTab extends ConsumerStatefulWidget {
  const StudentsEnrollmentsTab({super.key});

  @override
  ConsumerState<StudentsEnrollmentsTab> createState() =>
      _StudentsEnrollmentsTabState();
}

class _StudentsEnrollmentsTabState extends ConsumerState<StudentsEnrollmentsTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _expandedLevels = <String>{};
  final Set<String> _expandedClasses = <String>{};
  final Set<String> _bulkSelection = <String>{};
  bool _busy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleBulk(String studentId) {
    setState(() => _bulkSelection.contains(studentId)
        ? _bulkSelection.remove(studentId)
        : _bulkSelection.add(studentId));
  }

  void _selectAllVisible(List<Enrollment> visible) {
    setState(() {
      final bool allSelected =
          visible.isNotEmpty && visible.every((Enrollment e) => _bulkSelection.contains(e.studentId));
      if (allSelected) {
        _bulkSelection.clear();
      } else {
        for (final Enrollment e in visible) {
          if (e.studentId.isNotEmpty) _bulkSelection.add(e.studentId);
        }
      }
    });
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

  // GET /students/export/global-excel — une feuille par classe officielle.
  Future<void> _exportGlobalExcel(String yearId) => _downloadExport(
        '/students/export/global-excel',
        <String, dynamic>{'academicYearId': yearId},
        'ToutesClasses.xlsx',
        'Excel global — toutes les classes officielles',
      );

  // GET /students/export/global-pdf — page-break par classe officielle.
  Future<void> _exportGlobalPdf(String yearId) => _downloadExport(
        '/students/export/global-pdf',
        <String, dynamic>{'academicYearId': yearId},
        'Listes_ToutesClasses.pdf',
        'PDF global — toutes les classes officielles',
      );

  // ── Actions ──

  Future<void> _run(Future<String?> Function() action, String success,
      {bool reloadStudentsToo = false}) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    setState(() => _busy = true);
    final String? err = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      showError(context, err);
      return;
    }
    showSuccess(context, success);
    await ctrl.reloadEnrollments();
    if (reloadStudentsToo) await ctrl.reloadStudents();
  }

  Future<void> _validate(Enrollment e) => _run(
      () => ref
          .read(studentsModuleProvider.notifier)
          .repo
          .batchUpdateStatus(<String>[e.studentId], 'ACTIVE'),
      'Inscription validée');

  Future<void> _generateMatricule(Enrollment e) => _run(
      () => ref
          .read(studentsModuleProvider.notifier)
          .repo
          .generateMatricule(e.studentId),
      'Matricule généré');

  Future<void> _deleteStudent(Enrollment e) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Supprimer l\'élève',
      message:
          'Supprimer définitivement « ${e.studentName} » et toutes ses données '
          'liées ? Seuls les élèves pré-inscrits/admis sans paiements peuvent '
          'être supprimés.',
      confirmLabel: 'Supprimer',
      confirmColor: const Color(0xFFDC2626),
      icon: Icons.delete_outline,
    );
    if (!ok || !mounted) return;
    await _run(
        () => ref
            .read(studentsModuleProvider.notifier)
            .repo
            .deleteStudent(e.studentId),
        'Élève supprimé');
  }

  // ── Modals ──

  Future<void> _openReEnroll(Enrollment e) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentsState st = ref.read(studentsModuleProvider);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    // Classes officielles dédupliquées depuis l'arbre all-classes.
    final List<({String id, String label})> classes =
        <({String id, String label})>[];
    for (final ClassNode cl in st.classes ?? const <ClassNode>[]) {
      if (cl.officialClassId != null &&
          !classes.any((({String id, String label}) c) => c.id == cl.officialClassId)) {
        classes.add((id: cl.officialClassId!, label: cl.officialClassName ?? cl.name));
      }
    }
    final String? classId = await _pickClassDialog(
        'Réinscrire ${e.studentName}',
        'Choisissez la classe pour la réinscription.',
        classes,
        e.officialClassName);
    if (classId == null || !mounted) return;
    final String schoolLevelId = e.schoolLevelId ?? '';
    await _run(
        () => ctrl.repo.reEnroll(
            studentId: e.studentId,
            academicYearId: yearId,
            schoolLevelId: schoolLevelId,
            classId: classId),
        '${e.studentName} réinscrit');
  }

  Future<void> _openBulkReEnroll() async {
    if (_bulkSelection.isEmpty) return;
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentsState st = ref.read(studentsModuleProvider);
    final String? fromYear = await ctrl.currentYearId();
    if (fromYear == null || !mounted) return;
    final List<YearOption>? years = await ctrl.repo.academicYears();
    final List<YearOption> targets =
        (years ?? const <YearOption>[]).where((YearOption y) => y.id != fromYear).toList();
    if (!mounted) return;
    if (targets.isEmpty) {
      showError(context, 'Aucune année cible disponible — créez d\'abord la '
          'nouvelle année scolaire dans Paramètres.');
      return;
    }
    final String? toYear = await _pickYearDialog(targets);
    if (toYear == null || !mounted) return;
    final String schoolLevelId =
        (st.classes ?? const <ClassNode>[]).map((ClassNode c) => c.levelId ?? '').firstWhere(
              (String id) => id.isNotEmpty,
              orElse: () => '',
            );
    await _run(
        () => ctrl.repo.batchPromote(
            studentIds: _bulkSelection.toList(),
            fromAcademicYearId: fromYear,
            toAcademicYearId: toYear,
            schoolLevelId: schoolLevelId),
        '${_bulkSelection.length} élève(s) réinscrit(s)');
    setState(_bulkSelection.clear);
  }

  /// ⭐ 2026-12-21 — ÉDITION via le MÊME WIZARD 5 étapes que la création
  ///    (miroir exact du web « Éditer / Compléter l'inscription » :
  ///    StudentEnrollmentForm + initialData). Le promoteur peut modifier à
  ///    une étape, cliquer « Terminer à cette étape » et finir là — plus
  ///    d'AlertDialog aux champs partiels.
  Future<void> _openEdit(Enrollment e) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentsState st = ref.read(studentsModuleProvider);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) return;
    final String? err = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _EnrollmentWizardSheet(
        yearId: yearId,
        levels: st.schoolLevels ?? const <SchoolLevelOption>[],
        classes: st.classes ?? const <ClassNode>[],
        initial: e,
      ),
    );
    if (err == null || !mounted) return;
    if (err.isNotEmpty) {
      showError(context, err);
      return;
    }
    showSuccess(context, 'Inscription mise à jour');
    await ctrl.reloadEnrollments();
    await ctrl.reloadStatistics();
  }

  Future<void> _openCreateWizard() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentsState st = ref.read(studentsModuleProvider);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    final String? err = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _EnrollmentWizardSheet(
        yearId: yearId,
        levels: st.schoolLevels ?? const <SchoolLevelOption>[],
        classes: st.classes ?? const <ClassNode>[],
      ),
    );
    if (err == null || !mounted) return;
    if (err.isNotEmpty) {
      showError(context, err);
      return;
    }
    showSuccess(context, 'Inscription créée — matricule et compte financier générés');
    await ctrl.reloadEnrollments();
    await ctrl.reloadStatistics();
  }

  /// Wizard « Importer » — réplique mobile d'ImportElevesModal.tsx :
  /// template Excel selon les classes sélectionnées, preview serveur avec
  /// rapprochement anti-doublons, puis import réel (élèves + comptes).
  Future<void> _openImportWizard() async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final StudentsState st = ref.read(studentsModuleProvider);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) {
      if (mounted) showError(context, 'Année académique introuvable');
      return;
    }
    // Nom de l'année courante (encarts preview « pour l'année … »).
    final String yearName = st.years
            ?.where((YearOption y) => y.id == yearId)
            .map((YearOption y) => y.name)
            .firstOrNull ??
        '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => StudentsImportSheet(
        yearId: yearId,
        yearName: yearName,
        onSuccess: () async {
          await ctrl.reloadEnrollments();
          await ctrl.reloadStatistics();
        },
      ),
    );
  }

  /// « Régime & Finance » — navigation croisée inter-modules (miroir du
  /// `router.push('/app/finance/accounts?studentId=…')` web) : ouvre le
  /// module Finances sur l'onglet Comptes élèves avec pré-sélection du
  /// compte de l'élève (détail + transactions + encaissement).
  void _openFinanceForStudent(Enrollment e) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) =>
            FinanceAccountsFocusPage(studentId: e.studentId),
      ),
    );
  }

  // ── Petits dialogs de sélection ──

  Future<String?> _pickClassDialog(String title, String subtitle,
      List<({String id, String label})> classes, String? initial) async {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 340,
          // ⭐ P4 — liste potentiellement longue : hauteur plafonnée + scroll
          //    pour garder les actions toujours accessibles.
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.5,
            ),
            child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(subtitle,
                  style: const TextStyle(
                      fontSize: 12, color: HelmPalette.graphite500)),
              const SizedBox(height: 12),
              if (classes.isEmpty)
                const Text('Aucune classe officielle disponible.',
                    style: TextStyle(fontSize: 12.5)),
              for (final ({String id, String label}) c in classes)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.class_outlined,
                      size: 17,
                      color: c.id == initial
                          ? HelmPalette.navy600
                          : HelmPalette.graphite500),
                  title: Text(c.label,
                      style: const TextStyle(fontSize: 13)),
                  onTap: () => Navigator.of(ctx).pop(c.id),
                ),
            ],
          ),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler')),
        ],
      ),
    );
  }

  Future<String?> _pickYearDialog(List<YearOption> years) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Année cible de la réinscription',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final YearOption y in years)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.event_repeat,
                      size: 17, color: HelmPalette.navy600),
                  title: Text(y.name, style: const TextStyle(fontSize: 13)),
                  onTap: () => Navigator.of(ctx).pop(y.id),
                ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler')),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Rendu
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final StudentsState st = ref.watch(studentsModuleProvider);
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final List<Enrollment> all = st.enrollments ?? const <Enrollment>[];
    final StudentStatistics? s = st.statistics;
    final String query = _searchCtrl.text.trim().toLowerCase();

    int countType(String t) =>
        all.where((Enrollment e) => e.enrollmentType == t).length;
    final int pending = all
        .where((Enrollment e) =>
            e.status == 'PENDING' || e.status == 'PRE_REGISTERED')
        .length;

    // Arborescence NIVEAU → CLASSE OFFICIELLE → élèves (mode official web).
    final Map<String, Map<String, List<Enrollment>>> tree =
        <String, Map<String, List<Enrollment>>>{};
    for (final Enrollment e in all) {
      final String level = (e.levelLabel != null && e.levelLabel!.isNotEmpty)
          ? e.levelLabel!
          : 'Autres niveaux';
      final String key = e.officialClassName ?? e.className ?? 'Non affectés';
      tree.putIfAbsent(level, () => <String, List<Enrollment>>{})
          .putIfAbsent(key, () => <Enrollment>[])
          .add(e);
    }
    // ⭐ 2026-12-12 (retour promoteur) — ordre alphabétique dans chaque bloc
    //    classe officielle : nom puis prénom (insensible à la casse).
    for (final Map<String, List<Enrollment>> classes in tree.values) {
      for (final List<Enrollment> list in classes.values) {
        list.sort((Enrollment a, Enrollment b) {
          final int cmp = a.studentLastName
              .toLowerCase()
              .compareTo(b.studentLastName.toLowerCase());
          if (cmp != 0) return cmp;
          return a.studentFirstName
              .toLowerCase()
              .compareTo(b.studentFirstName.toLowerCase());
        });
      }
    }
    final List<String> levelKeys = tree.keys.toList()
      ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));

    bool match(String v) => v.toLowerCase().contains(query);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: <Widget>[
        // ── 5 stats (ordre/couleurs web) ──
        Row(
          children: <Widget>[
            Expanded(child: miniStatNum(
                'Inscrits', s?.active ?? 0, const Color(0xFF166534), const Color(0xFFDCFCE7))),
            const SizedBox(width: 6),
            Expanded(child: miniStatNum('Nouveaux', countType('NEW'),
                HelmPalette.navy700, const Color(0xFFEFF6FF))),
            const SizedBox(width: 6),
            Expanded(child: miniStatNum('Réinscrits', countType('RE_ENROLLMENT'),
                const Color(0xFF3730A3), const Color(0xFFE0E7FF))),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(child: miniStatNum('En attente', pending,
                const Color(0xFF9A3412), const Color(0xFFFFEDD5))),
            const SizedBox(width: 6),
            Expanded(child: miniStatNum('Total', all.length,
                HelmPalette.navy700, const Color(0xFFEFF6FF))),
            const SizedBox(width: 6),
            const Expanded(child: SizedBox.shrink()),
          ],
        ),
        const SizedBox(height: 12),

        // ── Toolbar ──
        SearchField(
          controller: _searchCtrl,
          hint: 'Rechercher un élève ou matricule...',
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
                final String? yearId = await ctrl.currentYearId();
                if (yearId != null && mounted) {
                  await _exportGlobalExcel(yearId);
                }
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
                final String? yearId = await ctrl.currentYearId();
                if (yearId != null && mounted) {
                  await _exportGlobalPdf(yearId);
                }
              },
            ),
            PillButton(
              label: 'Importer',
              icon: Icons.upload_file_outlined,
              compact: true,
              color: const Color(0xFF6D28D9),
              bg: const Color(0xFFF5F3FF),
              border: const Color(0xFFDDD6FE),
              onPressed: _openImportWizard,
            ),
            PillButton(
              label: 'Réinscription lot',
              icon: Icons.restart_alt,
              compact: true,
              color: const Color(0xFF4338CA),
              bg: const Color(0xFFEEF2FF),
              border: const Color(0xFFC7D2FE),
              onPressed:
                  _bulkSelection.isEmpty ? null : _openBulkReEnroll,
            ),
            SolidButton(
              label: 'Nouvelle',
              icon: Icons.person_add_alt,
              height: 34,
              onPressed: _openCreateWizard,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Barre d'actions multiples ──
        if (_bulkSelection.isNotEmpty) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('${_bulkSelection.length} sélectionnée(s)',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900)),
                PillButton(
                  label: 'Tout désélectionner',
                  compact: true,
                  color: HelmPalette.navy700,
                  bg: Colors.white,
                  border: const Color(0xFFBFDBFE),
                  onPressed: () => setState(_bulkSelection.clear),
                ),
                PillButton(
                  label: 'Marquer anciens',
                  icon: Icons.refresh,
                  compact: true,
                  color: const Color(0xFF92400E),
                  bg: const Color(0xFFFFFBEB),
                  border: const Color(0xFFFDE68A),
                  onPressed: _busy
                      ? null
                      : () => _bulkUpdateType('REPEAT'),
                ),
                PillButton(
                  label: 'Marquer nouveaux',
                  icon: Icons.person_add_alt,
                  compact: true,
                  color: HelmPalette.navy700,
                  bg: const Color(0xFFEFF6FF),
                  border: const Color(0xFFBFDBFE),
                  onPressed: _busy
                      ? null
                      : () => _bulkUpdateType('NEW'),
                ),
                PillButton(
                  label: 'Supprimer',
                  icon: Icons.delete_outline,
                  compact: true,
                  color: const Color(0xFFBE123C),
                  bg: const Color(0xFFFFF1F2),
                  border: const Color(0xFFFECDD3),
                  onPressed: _busy ? null : _bulkDelete,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // ── Arborescence NIVEAU → CLASSE OFFICIELLE ──
        if (st.enrollmentsLoading && st.enrollments == null)
          const ShimmerBox(width: double.infinity, height: 260, radius: 14)
        else if (all.isEmpty)
          const EmptyState(message: 'Aucune inscription enregistrée')
        else
          for (final String level in levelKeys)
            _LevelGroup(
              levelName: level,
              expanded: _expandedLevels.contains(level) || query.isNotEmpty,
              onToggle: () => setState(() =>
                  _expandedLevels.contains(level)
                      ? _expandedLevels.remove(level)
                      : _expandedLevels.add(level)),
              classBlocks: <Widget>[
                for (final String key in (tree[level] ?? <String, List<Enrollment>>{})
                    .keys
                    .toList()
                  ..sort())
                  _OfficialClassBlock(
                    className: key,
                    students: query.isEmpty
                        ? tree[level]![key]!
                        : tree[level]![key]!
                            .where((Enrollment e) =>
                                match(e.studentName) ||
                                match(e.matricule ?? e.studentCode ?? ''))
                            .toList(),
                    expanded:
                        _expandedClasses.contains(key) || query.isNotEmpty,
                    onToggle: () => setState(() =>
                        _expandedClasses.contains(key)
                            ? _expandedClasses.remove(key)
                            : _expandedClasses.add(key)),
                    bulkSelection: _bulkSelection,
                    onToggleBulk: _toggleBulk,
                    busy: _busy,
                    onValidate: _validate,
                    onEdit: _openEdit,
                    onMatricule: _generateMatricule,
                    onReEnroll: _openReEnroll,
                    onToggleType: (Enrollment e) async {
                      final StudentsController c =
                          ref.read(studentsModuleProvider.notifier);
                      final String? yearId = await c.currentYearId();
                      if (yearId == null || !mounted) return;
                      await _run(
                          () => c.repo.updateEnrollmentType(
                              studentId: e.studentId,
                              academicYearId: yearId,
                              enrollmentType: e.enrollmentType == 'NEW'
                                  ? 'REPEAT'
                                  : 'NEW'),
                          'Type mis à jour — régime recalculé');
                    },
                    onFinance: _openFinanceForStudent,
                    onDelete: _deleteStudent,
                  ),
              ],
            ),
      ],
    );
  }

  Future<void> _bulkUpdateType(String type) async {
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    final String? yearId = await ctrl.currentYearId();
    if (yearId == null || !mounted) return;
    int done = 0;
    for (final String studentId in _bulkSelection) {
      final String? err = await ctrl.repo.updateEnrollmentType(
          studentId: studentId, academicYearId: yearId, enrollmentType: type);
      if (err == null) done++;
    }
    if (!mounted) return;
    showSuccess(context, '$done élève(s) marqué(s) '
        '${type == 'REPEAT' ? 'anciens' : 'nouveaux'} — régimes recalculés');
    await ctrl.reloadEnrollments();
  }

  Future<void> _bulkDelete() async {
    final bool ok = await confirmDialog(
      context,
      title: 'Supprimer les élèves sélectionnés',
      message:
          'Supprimer définitivement ${_bulkSelection.length} élève(s) ? Seuls '
          'les élèves sans paiements peuvent être supprimés.',
      confirmLabel: 'Supprimer',
      confirmColor: const Color(0xFFDC2626),
      icon: Icons.delete_outline,
    );
    if (!ok || !mounted) return;
    final StudentsController ctrl = ref.read(studentsModuleProvider.notifier);
    int done = 0;
    for (final String studentId in _bulkSelection) {
      final String? err = await ctrl.repo.deleteStudent(studentId);
      if (err == null) done++;
    }
    if (!mounted) return;
    showSuccess(context, '$done élève(s) supprimé(s)');
    setState(_bulkSelection.clear);
    await ctrl.reloadEnrollments();
    await ctrl.reloadStatistics();
  }
}

class _LevelGroup extends StatelessWidget {
  const _LevelGroup({
    required this.levelName,
    required this.expanded,
    required this.onToggle,
    required this.classBlocks,
  });

  final String levelName;
  final bool expanded;
  final VoidCallback onToggle;
  final List<Widget> classBlocks;

  @override
  Widget build(BuildContext context) {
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
            color: HelmPalette.navySite.withValues(alpha: 0.04),
            child: InkWell(
              onTap: onToggle,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
                    const Icon(Icons.school_outlined,
                        size: 16, color: HelmPalette.navySite),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        levelName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: Column(children: classBlocks),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bloc classe officielle avec table + actions
// ─────────────────────────────────────────────────────────────────────────────

class _OfficialClassBlock extends StatelessWidget {
  const _OfficialClassBlock({
    required this.className,
    required this.students,
    required this.expanded,
    required this.onToggle,
    required this.bulkSelection,
    required this.onToggleBulk,
    required this.busy,
    required this.onValidate,
    required this.onEdit,
    required this.onMatricule,
    required this.onReEnroll,
    required this.onToggleType,
    required this.onFinance,
    required this.onDelete,
  });

  final String className;
  final List<Enrollment> students;
  final bool expanded;
  final VoidCallback onToggle;
  final Set<String> bulkSelection;
  final ValueChanged<String> onToggleBulk;
  final bool busy;
  final Future<void> Function(Enrollment) onValidate;
  final Future<void> Function(Enrollment) onEdit;
  final Future<void> Function(Enrollment) onMatricule;
  final Future<void> Function(Enrollment) onReEnroll;
  final Future<void> Function(Enrollment) onToggleType;
  final void Function(Enrollment) onFinance;
  final Future<void> Function(Enrollment) onDelete;

  @override
  Widget build(BuildContext context) {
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
          InkWell(
            onTap: onToggle,
            child: Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.05),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_right,
                    size: 19,
                    color: HelmPalette.graphite500,
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.class_outlined,
                      size: 15, color: HelmPalette.navySite),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      className,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${students.length} élève(s)',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.all(10),
              child: WebTable(
                emptyMessage: 'Aucun élève',
                columns: const <HelmColumn>[
                  HelmColumn('N°', numeric: true),
                  HelmColumn('Nom et Prénom(s)'),
                  HelmColumn('Matricule'),
                  HelmColumn('Sexe'),
                  HelmColumn('Type'),
                  HelmColumn('Statut'),
                  HelmColumn('Date'),
                  HelmColumn('Actions'),
                ],
                rows: <HelmRowData>[
                  for (int i = 0; i < students.length; i++)
                    HelmRowData(
                      cells: <Widget>[
                        Row(
                          children: <Widget>[
                            SizedBox(
                              width: 26,
                              child: Text('${i + 1}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: HelmPalette.graphite700)),
                            ),
                            Checkbox(
                              value: bulkSelection
                                  .contains(students[i].studentId),
                              onChanged: (_) =>
                                  onToggleBulk(students[i].studentId),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        // ⭐ Nom centré dans sa colonne, comme Matricule,
                        //    Sexe, Date… (retour promoteur).
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              students[i].studentName,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900),
                            ),
                            if ((students[i].matricule ?? students[i].studentCode ?? '')
                                .isEmpty)
                              const Text('— matricule non généré —',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 9,
                                      fontFamily: 'monospace',
                                      color: HelmPalette.borderInput)),
                          ],
                        ),
                        Text(
                          students[i].matricule ??
                              students[i].studentCode ??
                              '—',
                          style: const TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: HelmPalette.graphite700),
                        ),
                        Text(students[i].genderLabel,
                            style: const TextStyle(
                                fontSize: 11.5,
                                color: HelmPalette.graphite700)),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            _typeLabel(students[i].enrollmentType),
                            style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite700),
                          ),
                        ),
                        statusBadge(students[i].status),
                        Text(
                          fmtDate(students[i].enrollmentDate),
                          style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite700),
                        ),
                        _RowActions(
                          e: students[i],
                          busy: busy,
                          onValidate: onValidate,
                          onEdit: onEdit,
                          onMatricule: onMatricule,
                          onReEnroll: onReEnroll,
                          onToggleType: onToggleType,
                          onFinance: onFinance,
                          onDelete: onDelete,
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RowActions extends StatelessWidget {
  const _RowActions({
    required this.e,
    required this.busy,
    required this.onValidate,
    required this.onEdit,
    required this.onMatricule,
    required this.onReEnroll,
    required this.onToggleType,
    required this.onFinance,
    required this.onDelete,
  });

  final Enrollment e;
  final bool busy;
  final Future<void> Function(Enrollment) onValidate;
  final Future<void> Function(Enrollment) onEdit;
  final Future<void> Function(Enrollment) onMatricule;
  final Future<void> Function(Enrollment) onReEnroll;
  final Future<void> Function(Enrollment) onToggleType;
  final void Function(Enrollment) onFinance;
  final Future<void> Function(Enrollment) onDelete;

  Widget _btn(IconData icon, String tip, Color color, VoidCallback? onTap) {
    return IconButton(
      onPressed: busy ? null : onTap,
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon, size: 17, color: color),
      padding: const EdgeInsets.all(3),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool validable = e.status == 'PENDING' ||
        e.status == 'PRE_REGISTERED' ||
        e.status == 'ADMITTED';
    final bool noMatricule =
        (e.matricule ?? '').isEmpty && (e.studentCode ?? '').isEmpty;
    final bool deletable =
        e.status == 'PRE_REGISTERED' || e.status == 'ADMITTED';
    // ⭐ 2026-12-12 (retour promoteur) — les actions tiennent sur UNE ligne,
    //    centrées dans la colonne, comme le web (w-44 whitespace-nowrap).
    //    Le tableau scrolle déjà horizontalement : pas de Wrap multi-lignes.
    //    Gap 2 entre les boutons (ex-spacing du Wrap, icônes compactes 30x30).
    return SizedBox(
      width: 232,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (validable) ...<Widget>[
              _btn(Icons.check_circle_outline, 'Valider', const Color(0xFF059669),
                  () => onValidate(e)),
              const SizedBox(width: 2),
            ],
            _btn(Icons.edit_outlined, 'Éditer / Compléter', const Color(0xFFD97706),
                () => onEdit(e)),
            const SizedBox(width: 2),
            if (noMatricule) ...<Widget>[
              _btn(Icons.badge_outlined, 'Générer le matricule',
                  HelmPalette.navy600, () => onMatricule(e)),
              const SizedBox(width: 2),
            ],
            _btn(Icons.restart_alt, 'Réinscrire', const Color(0xFF4F46E5),
                () => onReEnroll(e)),
            const SizedBox(width: 2),
            _btn(
              e.enrollmentType == 'NEW'
                  ? Icons.refresh
                  : Icons.person_add_alt,
              e.enrollmentType == 'NEW'
                  ? 'Marquer comme ancien élève (frais de réinscription)'
                  : 'Marquer comme nouvel élève (frais d\u2019inscription)',
              e.enrollmentType == 'NEW'
                  ? const Color(0xFFD97706)
                  : HelmPalette.navy600,
              () => onToggleType(e),
            ),
            const SizedBox(width: 2),
            // « Régime & Finance » — navigation croisée vers Comptes élèves
            // (/app/finance/accounts?studentId=…) avec pré-sélection du compte.
            _btn(Icons.account_balance_wallet_outlined, 'Régime & Finance',
                const Color(0xFF059669), () => onFinance(e)),
            if (deletable) ...<Widget>[
              const SizedBox(width: 2),
              _btn(Icons.delete_outline, 'Supprimer définitivement',
                  const Color(0xFFDC2626), () => onDelete(e)),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Wizard « Nouvelle inscription / Édition » — 5 étapes mobiles
// (identité → photo → responsables → affectation → récap), miroir exact du
// StudentEnrollmentForm.tsx (web). La photo est prise à la caméra ou choisie
// dans la galerie (image_picker, JPEG compressé), puis uploadée en arrière-plan
// via POST /students/:id/upload-photo — la persistance student_photos est
// identique au web. Chaîne backend : preRegister → admit → guardians (PLAT).
// ─────────────────────────────────────────────────────────────────────────────

/// Brouillon d'un responsable légal dans le wizard.
/// ⭐ Mode édition : `guardianId`/`studentGuardianId` non vides = responsable
///    EXISTANT (PUT + relation), vides = responsable à créer (POST plat).
class _GuardianDraft {
  // Identifiants backend (mode édition) — '' pour un nouveau responsable.
  final String guardianId; // guardian.id — PUT /students/:sid/guardians/:gid
  final String studentGuardianId; // junction id — relation PUT / DELETE
  final bool isPrimary;

  final TextEditingController firstName = TextEditingController();
  final TextEditingController lastName = TextEditingController();
  final TextEditingController phone = TextEditingController();
  final TextEditingController email = TextEditingController();
  final TextEditingController address = TextEditingController();
  String relationship = 'GUARDIAN';

  _GuardianDraft({
    this.guardianId = '',
    this.studentGuardianId = '',
    this.isPrimary = false,
  });

  /// Responsable déjà persisté (PUT relation / DELETE) vs nouveau (POST).
  bool get isExisting =>
      guardianId.isNotEmpty && studentGuardianId.isNotEmpty;

  bool get complete =>
      firstName.text.trim().isNotEmpty && lastName.text.trim().isNotEmpty;

  /// ⭐ Préremplissage depuis l'inscription existante (mode édition) —
  ///    miroir du initialData web (guardians.map(g => ({...g}))).
  factory _GuardianDraft.fromEnrollment(EnrollmentGuardian g) {
    final _GuardianDraft d = _GuardianDraft(
      guardianId: g.id,
      studentGuardianId: g.studentGuardianId,
      isPrimary: g.isPrimary,
    );
    d.firstName.text = g.firstName;
    d.lastName.text = g.lastName;
    d.phone.text = g.phone;
    d.email.text = g.email;
    d.address.text = g.address;
    d.relationship = g.relationship;
    return d;
  }

  void dispose() {
    firstName.dispose();
    lastName.dispose();
    phone.dispose();
    email.dispose();
    address.dispose();
  }
}

class _EnrollmentWizardSheet extends StatefulWidget {
  const _EnrollmentWizardSheet({
    required this.yearId,
    required this.levels,
    required this.classes,
    this.initial,
  });

  final String yearId;
  final List<SchoolLevelOption> levels;
  final List<ClassNode> classes;

  /// ⭐ Non-null = mode ÉDITION (miroir du FormModal web « Éditer / Compléter
  ///    l'inscription ») : identité complète préremplie, responsables
  ///    existants (PUT/DELETE), classe officielle modifiable, et bouton vert
  ///    « Terminer à cette étape » disponible depuis N'IMPORTE quelle étape —
  ///    le promoteur peut corriger un seul champ et finir là, sans reparcourir
  ///    les étapes suivantes (comportement web du 23/11/2026).
  final Enrollment? initial;

  @override
  State<_EnrollmentWizardSheet> createState() => _EnrollmentWizardSheetState();
}

class _EnrollmentWizardSheetState extends State<_EnrollmentWizardSheet> {
  int _step = 1;
  bool _submitting = false;
  String? _error;

  bool get _isEdit => widget.initial != null;
  Enrollment get _edit => widget.initial!;

  // Identité
  final TextEditingController _firstName = TextEditingController();
  final TextEditingController _lastName = TextEditingController();
  final TextEditingController _birthDate = TextEditingController();
  final TextEditingController _placeOfBirth = TextEditingController();
  final TextEditingController _nationality = TextEditingController();
  final TextEditingController _npi = TextEditingController();
  final TextEditingController _educMaster = TextEditingController();
  final TextEditingController _address = TextEditingController();
  String _gender = '';
  String _enrollmentType = 'NEW';

  // Photo (étape 2 du wizard web) — data URL base64 JPEG compressé.
  String? _photoDataUrl;
  // ⭐ Mode édition : photo EXISTANTE (URL réseau) — 3 cas web (supprimée /
  //    nouvelle / inchangée) gérés dans _submitEdit.
  String? _initialPhotoUrl;
  bool _photoBusy = false;
  final ImagePicker _imagePicker = ImagePicker();

  // Responsables
  final List<_GuardianDraft> _guardians = <_GuardianDraft>[_GuardianDraft()];
  bool _createParentAccounts = true;

  // Affectation
  String _levelId = '';
  String _classId = '';

  @override
  void initState() {
    super.initState();
    final Enrollment? init = widget.initial;
    if (init != null) {
      // ⭐ Mode ÉDITION — préremplissage complet (miroir initialData web).
      _firstName.text = init.studentFirstName;
      _lastName.text = init.studentLastName;
      // ISO → JJ/MM/AAAA pour le picker _pickDate.
      final String iso = init.dateOfBirth ?? '';
      if (iso.isNotEmpty) {
        final DateTime? d = DateTime.tryParse(iso);
        if (d != null) _birthDate.text = _kIsoDate.format(d);
      }
      _placeOfBirth.text = init.placeOfBirth ?? '';
      _nationality.text = init.nationality ?? '';
      _npi.text = init.npi ?? '';
      _educMaster.text = init.educMasterMatricule ?? '';
      _address.text = init.address ?? '';
      _gender = init.gender ?? '';
      _enrollmentType = init.enrollmentType ?? 'NEW';
      _initialPhotoUrl = init.photoUrl ?? '';
      // Responsables existants (PUT/DELETE) — liste vide conservée telle quelle.
      _guardians
        ..clear()
        ..addAll(init.guardians.map(_GuardianDraft.fromEnrollment));
      if (_guardians.isEmpty) _guardians.add(_GuardianDraft());
      // Classe OFFICIELLE préremplie ; le NIVEAU est dérivé du nœud de classe
      // (niveau VÉRIDIQUE de la classe — pas de l'enrôlement, cf. fix 147).
      _classId = init.officialClassId ?? '';
      if (_classId.isNotEmpty) {
        for (final ClassNode cl in widget.classes) {
          if (cl.officialClassId == _classId) {
            _levelId = cl.levelId ?? init.enrollmentSchoolLevelId ?? init.schoolLevelId ?? '';
            break;
          }
        }
      }
      if (_levelId.isEmpty) {
        _levelId =
            init.enrollmentSchoolLevelId ?? init.schoolLevelId ?? '';
      }
    }
  }

  static const List<({int num, String label})> _steps = <({int num, String label})>[
    (num: 1, label: 'Identité'),
    (num: 2, label: 'Photo'),
    (num: 3, label: 'Responsables'),
    (num: 4, label: 'Classe'),
    (num: 5, label: 'Récapitulatif'),
  ];

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _birthDate.dispose();
    _placeOfBirth.dispose();
    _nationality.dispose();
    _npi.dispose();
    _educMaster.dispose();
    _address.dispose();
    for (final _GuardianDraft g in _guardians) {
      g.dispose();
    }
    super.dispose();
  }

  List<({String id, String label})> get _officialClasses {
    final List<({String id, String label})> out = <({String id, String label})>[];
    for (final ClassNode cl in widget.classes) {
      if (cl.officialClassId == null) continue;
      if (_levelId.isNotEmpty &&
          (cl.levelLabel ?? '').toUpperCase() !=
              (widget.levels
                      .where((SchoolLevelOption l) => l.id == _levelId)
                      .map((SchoolLevelOption l) => l.label)
                      .firstOrNull ??
                  '')
              .toUpperCase()) {
        continue;
      }
      if (!out.any((({String id, String label}) c) => c.id == cl.officialClassId)) {
        out.add((id: cl.officialClassId!, label: cl.officialClassName ?? cl.name));
      }
    }
    return out;
  }

  bool _validateStep1() {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Prénom et Nom sont obligatoires.');
      return false;
    }
    if (_birthDate.text.trim().isNotEmpty) {
      try {
        _kIsoDate.parse(_birthDate.text.trim());
      } catch (_) {
        setState(() => _error = 'Date de naissance invalide (JJ/MM/AAAA).');
        return false;
      }
    }
    setState(() => _error = null);
    return true;
  }

  /// Étape 2 — Photo : optionnelle (le web n'impose pas de photo pour
  /// créer l'élève rapidement).
  bool _validateStep2() => true;

  bool _validateStep3() {
    final bool allComplete = _guardians.every((_GuardianDraft g) => g.complete);
    if (!allComplete) {
      setState(() =>
          _error = 'Chaque responsable doit avoir un prénom ET un nom complets '
              '(sinon supprimez la ligne).');
      return false;
    }
    setState(() => _error = null);
    return true;
  }

  bool _validateStep4() {
    if (_levelId.isEmpty) {
      setState(() =>
          _error = 'Le niveau scolaire est obligatoire (FK school_levels).');
      return false;
    }
    setState(() => _error = null);
    return true;
  }

  // ── Photo : caméra ou galerie (image_picker, JPEG ≤ 600 px, qualité 80) ──
  Future<void> _pickPhoto(ImageSource source) async {
    setState(() => _photoBusy = true);
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: source,
        maxWidth: 600,
        imageQuality: 80,
      );
      if (file == null) {
        if (mounted) setState(() => _photoBusy = false);
        return;
      }
      final List<int> bytes = await file.readAsBytes();
      // ⭐ 2026-12-09 — format officiel de photo d'identité : 3:4 (450×600)
      final String dataUrl = await cropToIdPhotoFormat(
          'data:image/jpeg;base64,${base64Encode(bytes)}');
      if (!mounted) return;
      setState(() {
        _photoDataUrl = dataUrl;
        _photoBusy = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _photoBusy = false;
          _error = 'Impossible d\u2019accéder à la caméra/galerie : $e';
        });
      }
    }
  }

  Future<void> _submit() async {
    if (!_validateStep1() ||
        !_validateStep3() ||
        !_validateStep4()) {
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final StudentsRepository repo =
          ProviderScope.containerOf(context)
              .read(studentsModuleProvider.notifier)
              .repo;
      final String isoBirth = _birthDate.text.trim().isEmpty
          ? ''
          : _kIsoDate.parse(_birthDate.text.trim()).toIso8601String();
      // Anti-doublon (même barrière que le web) — CRÉATION seulement.
      final ({bool strong, List<Map<String, dynamic>> duplicates})? dup =
          await repo.checkIdentityDuplicate(
        firstName: helmFormatFirstName(_firstName.text),
        lastName: helmFormatLastName(_lastName.text),
        dateOfBirth: isoBirth.isEmpty ? null : isoBirth,
        academicYearId: widget.yearId,
      );
      if (dup != null && dup.strong && dup.duplicates.isNotEmpty) {
        final Map<String, dynamic> d = dup.duplicates.first;
        if (mounted) {
          Navigator.of(context).pop(
            'Inscription refusée : « ${d['lastName']} ${d['firstName']} » existe '
            'déjà${d['matricule'] != null ? ' (matricule ${d['matricule']})' : ''}. '
            'Utilisez sa fiche existante (réinscription / changement de classe).',
          );
        }
        return;
      }

      // 1. Pré-inscrire (payload web exact) — noms normalisés AVANT envoi.
      final Map<String, dynamic>? student = await repo.preRegister(
        <String, dynamic>{
          'academicYearId': widget.yearId,
          'schoolLevelId': _levelId,
          'firstName': helmFormatFirstName(_firstName.text),
          'lastName': helmFormatLastName(_lastName.text),
          if (isoBirth.isNotEmpty) 'dateOfBirth': isoBirth,
          if (_gender.isNotEmpty) 'gender': _gender,
          if (_nationality.text.trim().isNotEmpty)
            'nationality': _nationality.text.trim(),
          if (_placeOfBirth.text.trim().isNotEmpty)
            'placeOfBirth': _placeOfBirth.text.trim(),
          if (_npi.text.trim().isNotEmpty) 'npi': _npi.text.trim(),
          if (_address.text.trim().isNotEmpty)
            'address': _address.text.trim(),
          if (_educMaster.text.trim().isNotEmpty)
            'educMasterMatricule': _educMaster.text.trim(),
          if (_classId.isNotEmpty) 'academicClassId': _classId,
          'enrollmentType': _enrollmentType,
        },
      );
      if (student == null) {
        if (mounted) {
          Navigator.of(context).pop('Pré-inscription échouée — vérifiez la '
              'connexion et le niveau sélectionné.');
        }
        return;
      }
      final String studentId = '${student['id']}';

      // 2. Admettre (matricule + compte financier).
      await repo.admit(<String, dynamic>{
        'studentId': studentId,
        'academicYearId': widget.yearId,
        'schoolLevelId': _levelId,
      });

      // 3. Responsables (POST plat par responsable + compte parent).
      for (final _GuardianDraft g in _guardians) {
        if (!g.complete) continue;
        await repo.addGuardian(<String, dynamic>{
          'studentId': studentId,
          'firstName': helmFormatFirstName(g.firstName.text),
          'lastName': helmFormatLastName(g.lastName.text),
          'relationship': g.relationship,
          if (g.phone.text.trim().isNotEmpty) 'phone': g.phone.text.trim(),
          if (g.email.text.trim().isNotEmpty) 'email': g.email.text.trim(),
          if (g.address.text.trim().isNotEmpty)
            'address': g.address.text.trim(),
          'isPrimary': g == _guardians.first,
          'createAccount': _createParentAccounts,
          'sendCredentials': _createParentAccounts,
        });
      }

      // 4. Photo d'identité — upload en ARRIÈRE-PLAN (ne bloque pas la fin de
      //    l'inscription), exactement comme le web (uploadPhoto séparé →
      //    persistance student_photos) ; le reste de la chaîne est déjà
      //    terminé, un échec réseau n'annule pas l'inscription.
      final String? photo = _photoDataUrl;
      if (photo != null && photo.isNotEmpty) {
        unawaited(repo.uploadPhoto(studentId, photo).then((String? err) {
          if (err != null && mounted) {
            showError(context,
                'Inscription créée, mais l\u2019upload de la photo a échoué '
                '($err). Vous pourrez la joindre depuis la fiche élève.');
          }
        }));
      }

      if (mounted) Navigator.of(context).pop('');
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Erreur : ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    }
  }

  /// ⭐ SOUMISSION ÉDITION (miroir exact du onSubmit web de
  ///    EnrollmentsContent.tsx, appelable DEPUIS TOUTE étape via le bouton
  ///    vert « Terminer à cette étape ») :
  ///    1. PUT /students/:id (identité whitelistée, PAS de photoUrl) ;
  ///    2. photo — 3 cas web (supprimée → DELETE / nouvelle data URL → POST /
  ///       inchangée → rien) ;
  ///    3. repair-enrollment idempotent (classe officielle, matricule,
  ///       statut, compte financier) AVEC academicClassId + enrollmentType ;
  ///    4. responsables — PUT existants (guardian + relation), POST nouveaux,
  ///       DELETE retirés ;
  ///    Aucun anti-doublon (comme le web en édition).
  Future<void> _submitEdit() async {
    if (!_validateStep1() ||
        !_validateStep3() ||
        !_validateStep4()) {
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final StudentsRepository repo =
          ProviderScope.containerOf(context)
              .read(studentsModuleProvider.notifier)
              .repo;
      final String studentId = _edit.studentId;

      // 1. Identité — payload whitelisté identique au web (UpdateStudentPrismaDto
      //    forbidNonWhitelisted=true : PAS de photoUrl, PAS de matricule).
      final String? errIdentity = await repo.updateStudent(studentId,
          <String, dynamic>{
            'firstName': helmFormatFirstName(_firstName.text),
            'lastName': helmFormatLastName(_lastName.text),
            if (_birthDate.text.trim().isNotEmpty)
              'dateOfBirth':
                  _kIsoDate.parse(_birthDate.text.trim()).toIso8601String(),
            if (_gender.isNotEmpty) 'gender': _gender,
            if (_nationality.text.trim().isNotEmpty)
              'nationality': _nationality.text.trim(),
            if (_placeOfBirth.text.trim().isNotEmpty)
              'placeOfBirth': _placeOfBirth.text.trim(),
            if (_npi.text.trim().isNotEmpty) 'npi': _npi.text.trim(),
            if (_address.text.trim().isNotEmpty)
              'address': _address.text.trim(),
          });
      if (errIdentity != null) throw Exception(errIdentity);

      // 2. Photo — 3 cas web.
      final String initialPhoto = _initialPhotoUrl ?? '';
      final String? newPhoto = _photoDataUrl;
      if (newPhoto == null && initialPhoto.isNotEmpty) {
        // Cas 1 — supprimée via le bouton ✕ de l'étape Photo.
        final String? errPhoto = await repo.deletePhoto(studentId);
        if (errPhoto != null) {
          throw Exception('Échec de la suppression de la photo : $errPhoto');
        }
      } else if (newPhoto != null && newPhoto.isNotEmpty) {
        // Cas 2 — nouvelle photo (data URL) → upload.
        final String? errPhoto = await repo.uploadPhoto(studentId, newPhoto);
        if (errPhoto != null) {
          throw Exception('Échec de l\u2019upload de la photo : $errPhoto');
        }
      } // Cas 3 — inchangée → rien.

      // 3. Repair-enrollment idempotent — appelle TOUJOURS (comme le web) :
      //    met à jour la classe officielle, ré-affecte la section physique,
      //    complète matricule/statut/compte financier si manquants.
      final String repairLevelId = _levelId.isNotEmpty
          ? _levelId
          : (_edit.enrollmentSchoolLevelId ?? _edit.schoolLevelId ?? '');
      final String? errRepair = await repo.repairEnrollment(
        studentId: studentId,
        academicYearId: widget.yearId,
        schoolLevelId: repairLevelId,
        academicClassId: _classId,
        enrollmentType: _enrollmentType,
      );
      if (errRepair != null) throw Exception(errRepair);

      // 4. Responsables — sync complète (PUT / POST / DELETE, miroir web).
      final Set<String> keptStudentGuardianIds = <String>{};
      for (final _GuardianDraft g in _guardians) {
        if (!g.complete) continue;
        if (g.isExisting) {
          keptStudentGuardianIds.add(g.studentGuardianId);
          final String? errUpd = await repo.updateGuardian(
            studentId: studentId,
            guardianId: g.guardianId,
            body: <String, dynamic>{
              'firstName': g.firstName.text,
              'lastName': g.lastName.text,
              'phone': g.phone.text.trim(),
              'email': g.email.text.trim(),
              'address': g.address.text.trim(),
            },
          );
          if (errUpd != null) throw Exception('Responsable : $errUpd');
          final String? errRel = await repo.updateGuardianRelation(
            studentId: studentId,
            studentGuardianId: g.studentGuardianId,
            relationship: g.relationship,
            isPrimary: g.isPrimary || g == _guardians.first,
          );
          if (errRel != null) throw Exception('Relation responsable : $errRel');
        } else {
          // Nouveau responsable — POST plat (SANS création de compte parent :
          // en édition, les comptes se créent dans Familles → Création de
          // compte, règle web « showParentAccountStep={false} »).
          final String? errNew = await repo.addGuardian(<String, dynamic>{
            'studentId': studentId,
            'firstName': helmFormatFirstName(g.firstName.text),
            'lastName': helmFormatLastName(g.lastName.text),
            'relationship': g.relationship,
            if (g.phone.text.trim().isNotEmpty) 'phone': g.phone.text.trim(),
            if (g.email.text.trim().isNotEmpty) 'email': g.email.text.trim(),
            if (g.address.text.trim().isNotEmpty)
              'address': g.address.text.trim(),
            'isPrimary': g == _guardians.first,
            'createAccount': false,
            'sendCredentials': false,
          });
          if (errNew != null) throw Exception('Responsable : $errNew');
        }
      }
      // Responsables retirés de la liste → DELETE (miroir web).
      for (final EnrollmentGuardian old in _edit.guardians) {
        if (keptStudentGuardianIds.contains(old.studentGuardianId)) continue;
        await repo.deleteGuardian(
            studentId: studentId, studentGuardianId: old.studentGuardianId);
      }

      if (mounted) Navigator.of(context).pop('');
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Erreur : ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    }
  }

  Future<void> _pickDate(TextEditingController ctrl) async {
    final DateTime initial =
        DateTime.tryParse(ctrl.text.split('/').reversed.join('-')) ??
            DateTime(2012, 9, 1);
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1990),
      lastDate: DateTime.now(),
      locale: const Locale('fr', 'FR'),
    );
    if (picked != null) {
      ctrl.text = _kIsoDate.format(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.92 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            // En-tête + stepper
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Column(
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                            _isEdit
                                ? 'Éditer / Compléter l\'inscription'
                                : 'Nouvelle inscription',
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                  if (_isEdit)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '${_edit.studentName} — '
                        '${_edit.matricule ?? _edit.studentCode ?? 'sans matricule'}',
                        style: const TextStyle(
                            fontSize: 10.5, color: HelmPalette.graphite500),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      for (final ({int num, String label}) s in _steps)
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              Container(
                                height: 26,
                                width: 26,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _step >= s.num
                                      ? HelmPalette.navy600
                                      : const Color(0xFFE2E8F0),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${s.num}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: _step >= s.num
                                        ? Colors.white
                                        : HelmPalette.graphite500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(s.label,
                                  style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: _step == s.num
                                          ? HelmPalette.navy600
                                          : HelmPalette.graphite500)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            // Corps
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // ⭐ Mode ÉDITION — bannière web « Terminer à cette étape »
                    //    (StudentEnrollmentForm.tsx 609-618) : le promoteur peut
                    //    corriger à l'étape de son choix et finir là.
                    if (_isEdit) ...<Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFBBF7D0)),
                        ),
                        child: const Text(
                          'Mode modification : corrigez ce que vous voulez, à '
                          'l\u2019étape de votre choix, puis cliquez sur '
                          '« Terminer à cette étape » — inutile de poursuivre '
                          'les étapes suivantes.',
                          style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF166534),
                              height: 1.45),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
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
                                fontSize: 11.5,
                                color: Color(0xFF9F1239),
                                height: 1.4)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_step == 1) ..._buildStep1(),
                    if (_step == 2) ..._buildPhotoStep(),
                    if (_step == 3) ..._buildStep2(),
                    if (_step == 4) ..._buildStep3(),
                    if (_step == 5) ..._buildStep4(),
                  ],
                ),
              ),
            ),
            // Pied : navigation — en ÉDITION, bouton vert web
            // « Terminer à cette étape » valant soumission depuis toute étape.
            Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border:
                    Border(top: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: _isEdit
                  ? Row(
                      children: <Widget>[
                        Expanded(
                          child: PillButton(
                            label: _step == 1 ? 'Annuler' : '← Retour',
                            onPressed: _submitting
                                ? null
                                : () {
                                    if (_step == 1) {
                                      Navigator.of(context).pop();
                                    } else {
                                      setState(() => _step--);
                                    }
                                  },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: SolidButton(
                            label: _submitting
                                ? 'Enregistrement...'
                                : 'Terminer à cette étape',
                            icon: Icons.check,
                            isLoading: _submitting,
                            onPressed: _submitting ? null : _submitEdit,
                          ),
                        ),
                        if (_step < 5) ...<Widget>[
                          const SizedBox(width: 8),
                          Expanded(
                            child: PillButton(
                              label: 'Continuer ›',
                              onPressed: _submitting
                                  ? null
                                  : () {
                                      final bool ok = switch (_step) {
                                        1 => _validateStep1(),
                                        2 => _validateStep2(),
                                        3 => _validateStep3(),
                                        4 => _validateStep4(),
                                        _ => true,
                                      };
                                      if (ok) setState(() => _step++);
                                    },
                            ),
                          ),
                        ],
                      ],
                    )
                  : Row(
                      children: <Widget>[
                        Expanded(
                          child: PillButton(
                            label: _step == 1 ? 'Annuler' : '← Retour',
                            onPressed: () {
                              if (_step == 1) {
                                Navigator.of(context).pop();
                              } else {
                                setState(() => _step--);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SolidButton(
                            label: _step == 5
                                ? (_submitting
                                    ? 'Inscription...'
                                    : 'Finaliser l\'inscription')
                                : 'Continuer',
                            icon: _step == 5 ? Icons.check : null,
                            isLoading: _submitting,
                            onPressed: _submitting
                                ? null
                                : () {
                                    final bool ok = switch (_step) {
                                      1 => _validateStep1(),
                                      2 => _validateStep2(),
                                      3 => _validateStep3(),
                                      4 => _validateStep4(),
                                      _ => true,
                                    };
                                    if (!ok) return;
                                    if (_step == 5) {
                                      _submit();
                                    } else {
                                      setState(() => _step++);
                                    }
                                  },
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

  /// Étape 2 — Photo (miroir de l'étape 2 du StudentEnrollmentForm web) :
  /// aperçu circulaire, prise caméra, choix galerie, suppression (✕).
  /// La photo est optionnelle — « Aucune photo et caméra inactive : proposer
  /// upload + caméra » comme le web.
  /// ⭐ Mode ÉDITION : la photo EXISTANTE (URL réseau) s'affiche et reste
  ///    retirable (cas 1 web) ; une nouvelle prise devient data URL (cas 2).
  List<Widget> _buildPhotoStep() {
    final String existing = _initialPhotoUrl ?? '';
    final bool hasNew = _photoDataUrl != null;
    final bool hasExistingUrl = existing.isNotEmpty && !hasNew;
    return <Widget>[
        Center(
          child: Column(
            children: <Widget>[
              const SizedBox(height: 8),
              if (_photoBusy)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (hasNew) ...<Widget>[
                // Aperçu photo si déjà prise + bouton suppression (✕ web).
                Stack(
                  alignment: Alignment.topRight,
                  children: <Widget>[
                    Container(
                      height: 132,
                      width: 132,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: const Color(0xFFBFDBFE), width: 4),
                        image: DecorationImage(
                          image:
                              MemoryImage(base64Decode(_photoDataUrl!.split(',').last)),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Retirer la photo',
                      onPressed: () => setState(() => _photoDataUrl = null),
                      icon: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFDC2626),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.close,
                            size: 14, color: Colors.white),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Photo enregistrée — elle apparaîtra sur la carte '
                    'scolaire et le dossier élève.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500)),
              ] else if (hasExistingUrl) ...<Widget>[
                // ⭐ ÉDITION — photo existante (URL réseau) : aperçu + ✕ pour
                //    la supprimer (cas 1 web « photo impossible à supprimer »).
                Stack(
                  alignment: Alignment.topRight,
                  children: <Widget>[
                    Container(
                      height: 132,
                      width: 132,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: const Color(0xFFBFDBFE), width: 4),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.network(
                        existing,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                            Icons.person_outline,
                            size: 52,
                            color: HelmPalette.borderInput),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Supprimer la photo',
                      onPressed: () => setState(() => _initialPhotoUrl = ''),
                      icon: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFDC2626),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.close,
                            size: 14, color: Colors.white),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Photo actuelle — remplacez-la (caméra/galerie) '
                    'ou retirez-la.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500)),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SolidButton(
                        label: 'Remplacer',
                        icon: Icons.photo_camera_outlined,
                        height: 40,
                        onPressed: () => _pickPhoto(ImageSource.camera),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PillButton(
                        label: 'Depuis la galerie',
                        icon: Icons.photo_library_outlined,
                        onPressed: () => _pickPhoto(ImageSource.gallery),
                      ),
                    ),
                  ],
                ),
              ] else ...<Widget>[
                // Pas de photo : proposer caméra + galerie.
                Container(
                  height: 132,
                  width: 132,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFFF1F5F9),
                  ),
                  child: const Icon(Icons.person_outline,
                      size: 52, color: HelmPalette.borderInput),
                ),
                const SizedBox(height: 14),
                const Text('Photo d\u2019identité (optionnelle)',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700)),
                const SizedBox(height: 4),
                const Text(
                    'PNG ou JPG — cadrage face, fond uni de préférence. '
                    'Recadrée et compressée automatiquement (≤ 600 px).',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500)),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SolidButton(
                        label: 'Prendre une photo',
                        icon: Icons.photo_camera_outlined,
                        height: 40,
                        onPressed: () => _pickPhoto(ImageSource.camera),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PillButton(
                        label: 'Depuis la galerie',
                        icon: Icons.photo_library_outlined,
                        onPressed: () => _pickPhoto(ImageSource.gallery),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                'La photo est envoyée via l\u2019endpoint dédié '
                '(upload-photo) après la création de l\u2019élève — un échec '
                'réseau n\u2019annule pas l\u2019inscription.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 9.5, height: 1.45,
                    color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
      ];
  }

  List<Widget> _buildStep1() => <Widget>[
        Row(
          children: <Widget>[
            Expanded(
                child: HelmField(
                    label: 'Prénom *',
                    controller: _firstName,
                    hint: 'Prénom de l\'élève')),
            const SizedBox(width: 10),
            Expanded(
                child: HelmField(
                    label: 'Nom *',
                    controller: _lastName,
                    hint: 'Nom de l\'élève')),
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
                onTap: () => _pickDate(_birthDate),
                suffixIcon: const Icon(Icons.calendar_today,
                    size: 16, color: HelmPalette.graphite500),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: HelmSelect(
                label: 'Genre',
                value: _gender,
                items: const <({String value, String label})>[
                  (value: '', label: '— Sélectionner —'),
                  (value: 'M', label: 'Masculin'),
                  (value: 'F', label: 'Féminin'),
                ],
                onChanged: (String? v) => setState(() => _gender = v ?? ''),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
                child: HelmField(
                    label: 'Lieu de naissance',
                    controller: _placeOfBirth,
                    hint: 'Ex : Cotonou')),
            const SizedBox(width: 10),
            Expanded(
                child: HelmField(
                    label: 'Nationalité',
                    controller: _nationality,
                    hint: 'Ex : Béninoise')),
          ],
        ),
        const SizedBox(height: 10),
        HelmField(
            label: 'NPI',
            controller: _npi,
            hint: 'Numéro d\'Identification Personnel'),
        const SizedBox(height: 10),
        HelmField(
            label: 'N° Educmaster',
            controller: _educMaster,
            hint: 'Requis pour l\'export des 6e'),
        const SizedBox(height: 10),
        HelmField(
            label: 'Adresse', controller: _address, hint: 'Ex : Cotonou, Akpakpa'),
        const SizedBox(height: 10),
        HelmSelect(
          label: 'Type d\'inscription',
          value: _enrollmentType,
          items: const <({String value, String label})>[
            (value: 'NEW', label: 'Nouvel élève (frais d\'INSCRIPTION)'),
            (value: 'REPEAT', label: 'Ancien élève (frais de RÉINSCRIPTION)'),
          ],
          onChanged: (String? v) => setState(() => _enrollmentType = v ?? 'NEW'),
        ),
      ];

  List<Widget> _buildStep2() => <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: SectionTitle('Responsables légaux'),
            ),
            PillButton(
              label: 'Ajouter',
              icon: Icons.add,
              compact: true,
              onPressed: () => setState(() => _guardians.add(_GuardianDraft())),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < _guardians.length; i++) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      i == 0
                          ? 'Responsable principal'
                          : 'Responsable ${i + 1}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700),
                    ),
                    const Spacer(),
                    if (_guardians.length > 1)
                      IconButton(
                        onPressed: () =>
                            setState(() => _guardians.removeAt(i)),
                        icon: const Icon(Icons.delete_outline,
                            size: 17, color: Color(0xFFDC2626)),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(
                        child: HelmField(
                            label: 'Prénom *',
                            controller: _guardians[i].firstName)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: HelmField(
                            label: 'Nom *',
                            controller: _guardians[i].lastName)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                        child: HelmField(
                            label: 'Téléphone',
                            controller: _guardians[i].phone,
                            keyboardType: TextInputType.phone)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: HelmField(
                            label: 'Email',
                            controller: _guardians[i].email,
                            keyboardType: TextInputType.emailAddress)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                        child: HelmField(
                            label: 'Adresse',
                            controller: _guardians[i].address)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HelmSelect(
                        label: 'Relation',
                        value: _guardians[i].relationship,
                        // ⭐ Les fiches existantes peuvent porter une valeur web
                        //    (ex: PÈRE/MÈRE) hors de la liste standard — ajoutée
                        //    dynamiquement pour préserver la donnée à l'affichage.
                        items: <({String value, String label})>[
                          const (value: 'GUARDIAN', label: 'Tuteur'),
                          const (value: 'FATHER', label: 'Père'),
                          const (value: 'MOTHER', label: 'Mère'),
                          const (value: 'OTHER', label: 'Autre'),
                          if (_guardians[i].relationship.isNotEmpty &&
                              !_guardians[i].relationship.startsWith('GUARDIAN') &&
                              _guardians[i].relationship != 'FATHER' &&
                              _guardians[i].relationship != 'MOTHER' &&
                              _guardians[i].relationship != 'OTHER')
                            (
                              value: _guardians[i].relationship,
                              label: _guardians[i].relationship,
                            ),
                        ],
                        onChanged: (String? v) =>
                            setState(() => _guardians[i].relationship = v ?? 'GUARDIAN'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (!_isEdit)
          CheckboxListTile(
            value: _createParentAccounts,
            onChanged: (bool? v) =>
                setState(() => _createParentAccounts = v ?? true),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text(
                'Créer les comptes parents et envoyer les identifiants',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
            subtitle: const Text(
                'Identifiants envoyés par email et Helm Connect ; rattrapable '
                'dans Familles → Création de compte.',
                style: TextStyle(fontSize: 10.5, height: 1.4)),
          )
        else
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Modifiez librement les responsables : les comptes parents '
              'existants ne sont pas touchés ; un responsable sans compte peut '
              'en recevoir un dans Familles → Création de compte.',
              style: TextStyle(fontSize: 10.5, height: 1.4,
                  color: HelmPalette.graphite500),
            ),
          ),
      ];

  List<Widget> _buildStep3() => <Widget>[
        HelmSelect(
          label: 'Niveau scolaire *',
          value: _levelId,
          items: <({String value, String label})>[
            (value: '', label: '— Sélectionner —'),
            ...widget.levels
                .map((SchoolLevelOption l) => (value: l.id, label: l.label))
                .toList(),
          ],
          onChanged: (String? v) =>
              setState(() {
                _levelId = v ?? '';
                _classId = '';
              }),
        ),
        const SizedBox(height: 10),
        HelmSelect(
          label: 'Classe officielle',
          value: _classId,
          enabled: _levelId.isNotEmpty,
          items: <({String value, String label})>[
            (value: '', label: _levelId.isEmpty ? 'Choisissez un niveau' : '— Aucune —'),
            ..._officialClasses
                .map((({String id, String label}) c) =>
                    (value: c.id, label: c.label))
                .toList(),
          ],
          onChanged: (String? v) => setState(() => _classId = v ?? ''),
        ),
        const SizedBox(height: 10),
        const Text(
          'La classe officielle détermine l\'affectation d\'admission '
          '(AcademicClass) — modifiable ensuite via Affectations & Mouvements.',
          style: TextStyle(fontSize: 10.5, height: 1.4,
              color: HelmPalette.graphite500),
        ),
      ];

  List<Widget> _buildStep4() {
    final String levelLabel = widget.levels
        .where((SchoolLevelOption l) => l.id == _levelId)
        .map((SchoolLevelOption l) => l.label)
        .firstOrNull ?? '—';
    final String classLabel = _officialClasses
        .where((({String id, String label}) c) => c.id == _classId)
        .map((({String id, String label}) c) => c.label)
        .firstOrNull ?? 'Aucune';
    return <Widget>[
      const SectionTitle('Récapitulatif'),
      const SizedBox(height: 10),
      HelmCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _recapRow('Élève',
                '${helmFormatLastName(_lastName.text)} ${helmFormatFirstName(_firstName.text)}'),
            _recapRow('Naissance',
                '${_birthDate.text} ${_placeOfBirth.text.isNotEmpty ? ' à ${_placeOfBirth.text}' : ''}'),
            _recapRow('Genre', _gender.isEmpty ? '—' : (_gender == 'M' ? 'Masculin' : 'Féminin')),
            _recapRow('NPI', _npi.text.isEmpty ? '—' : _npi.text),
            _recapRow('Photo', _photoDataUrl == null ? 'Non fournie' : 'Jointe'),
            _recapRow('Type',
                _enrollmentType == 'NEW' ? 'Nouvel élève' : 'Ancien élève'),
            _recapRow('Niveau', levelLabel),
            _recapRow('Classe', classLabel),
            _recapRow('Responsables',
                '${_guardians.where((_GuardianDraft g) => g.complete).length} complété(s) · '
                'comptes parents : ${_createParentAccounts ? 'oui' : 'non'}'),
          ],
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'La finalisation exécute la même chaîne que le web : '
        'pré-inscription → admission (matricule + compte financier) → '
        'responsables + comptes parents.',
        style: TextStyle(
            fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
      ),
    ];
  }

  Widget _recapRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 108,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 12.5, color: HelmPalette.navy900)),
            ),
          ],
        ),
      );
}

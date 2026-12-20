import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import 'students_models.dart';
import 'students_repository.dart';
import 'students_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Import Excel en masse d'élèves — réplique fidèle d'ImportElevesModal.tsx
// (module Élèves → onglet Inscriptions → bouton « Importer »).
//
// Workflow identique au web :
//   1. L'école choisit les classes à importer (une feuille par classe), puis
//      télécharge le template Excel multi-feuilles (GET /students/import/
//      template?classIds=…&academicYearId=…) — partagé via la feuille de
//      partage Android (« Enregistrer », WhatsApp, email…).
//   2. Remplissage du template hors ligne (une ligne par élève).
//   3. Upload du fichier .xlsx/.xls → PREVIEW serveur avec validation et
//      rapprochement intelligent anti-doublons (POST /students/import/preview).
//   4. Import réel (POST /students/import/run) → Student + StudentEnrollment
//      + StudentAccount, avec répartition des actions (créés, mis à jour,
//      changements de classe, réinscriptions).
//
// Onglet « feutrine » : 4 étapes (upload → preview → importing → done),
// mêmes textes, mêmes encarts d'instructions et mêmes couleurs que le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Nom du fichier template téléchargeable (identique au web).
const String kImportTemplateFileName = 'template-import-eleves-academia-helm.xlsx';

const String _kXlsxMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const String _kXlsMime = 'application/vnd.ms-excel';

class StudentsImportSheet extends ConsumerStatefulWidget {
  const StudentsImportSheet({
    super.key,
    required this.yearId,
    required this.yearName,
    required this.onSuccess,
  });

  final String yearId;
  final String yearName;
  final Future<void> Function() onSuccess;

  @override
  ConsumerState<StudentsImportSheet> createState() =>
      _StudentsImportSheetState();
}

class _StudentsImportSheetState extends ConsumerState<StudentsImportSheet> {
  late final StudentsRepository _repo;

  // Étape courante (upload → preview → importing → done), comme le web.
  String _step = 'upload';
  bool _loading = false;

  // Fichier sélectionné (.xlsx / .xls).
  String? _fileName;
  int? _fileSize;
  String? _fileDataUrl;
  String? _fileMime;

  // Sélecteur de classes du template.
  List<ImportClassOption> _templateClasses = const <ImportClassOption>[];
  bool _classesLoading = true;
  String? _classesError;
  final Set<String> _selectedClassIds = <String>{};

  // Preview + résultat.
  ImportPreviewResult? _preview;
  ImportRunResult? _runResult;

  @override
  void initState() {
    super.initState();
    _repo = StudentsRepository(ref.read(apiClientProvider).dio);
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    setState(() {
      _classesLoading = true;
      _classesError = null;
    });
    final List<ImportClassOption>? classes =
        await _repo.importClasses(widget.yearId);
    if (!mounted) return;
    setState(() {
      _templateClasses = classes ?? const <ImportClassOption>[];
      _classesLoading = false;
      _classesError = classes == null
          ? 'Erreur lors du chargement des classes'
          : null;
      _selectedClassIds.clear();
    });
  }

  // ── Groupement par niveau (ordre du backend) ──
  List<({String levelName, List<ImportClassOption> classes})>
      get _classesByLevel {
    final Map<String, List<ImportClassOption>> map =
        <String, List<ImportClassOption>>{};
    for (final ImportClassOption c in _templateClasses) {
      final String key = (c.levelName != null && c.levelName!.isNotEmpty)
          ? c.levelName!
          : 'Autres classes';
      map.putIfAbsent(key, () => <ImportClassOption>[]).add(c);
    }
    final List<({String levelName, List<ImportClassOption> classes})> out =
        <({String levelName, List<ImportClassOption> classes})>[];
    final List<String> keys = map.keys.toList()
      ..sort((String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final String k in keys) {
      out.add((levelName: k, classes: map[k]!));
    }
    return out;
  }

  void _toggleClass(String classId) {
    setState(() {
      if (_selectedClassIds.contains(classId)) {
        _selectedClassIds.remove(classId);
      } else {
        _selectedClassIds.add(classId);
      }
    });
  }

  void _toggleLevel(List<ImportClassOption> classes) {
    final bool allSelected =
        classes.every((ImportClassOption c) => _selectedClassIds.contains(c.id));
    setState(() {
      for (final ImportClassOption c in classes) {
        if (allSelected) {
          _selectedClassIds.remove(c.id);
        } else {
          _selectedClassIds.add(c.id);
        }
      }
    });
  }

  void _selectAll() {
    setState(() {
      _selectedClassIds
        ..clear()
        ..addAll(_templateClasses.map((ImportClassOption c) => c.id));
    });
  }

  void _clearAll() => setState(_selectedClassIds.clear);

  // ── Télécharger le template (selon les classes sélectionnées) ──
  Future<void> _downloadTemplate() async {
    if (_templateClasses.isNotEmpty && _selectedClassIds.isEmpty) {
      showError(context,
          'Sélectionnez au moins une classe — cochez les classes pour '
          'lesquelles vous voulez importer des élèves, puis téléchargez le '
          'template.');
      return;
    }
    setState(() => _loading = true);
    final List<String> ids = _selectedClassIds.toList();
    final Uint8List? bytes = await _safeTemplate(ids);
    if (!mounted) return;
    setState(() => _loading = false);
    if (bytes == null || bytes.isEmpty) {
      showError(context, 'Erreur téléchargement template');
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$kImportTemplateFileName');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(
        <XFile>[XFile(file.path, mimeType: _kXlsxMime)],
        text: 'Template d\u2019import des élèves — Academia Helm',
        subject: kImportTemplateFileName,
      );
      if (!mounted) return;
      final String desc = ids.isNotEmpty
          ? 'Template avec ${ids.length} feuille(s). Remplissez-le, puis importez-le.'
          : 'Remplissez-le avec vos élèves, puis importez-le.';
      showSuccess(context, 'Template téléchargé — $desc');
    } catch (e) {
      if (mounted) {
        showError(context, 'Impossible de préparer le fichier : $e');
      }
    }
  }

  Future<Uint8List?> _safeTemplate(List<String> ids) async {
    try {
      return await _repo.downloadImportTemplate(
        academicYearId: widget.yearId,
        classIds: ids,
      );
    } catch (_) {
      return null;
    }
  }

  // ── Sélection du fichier Excel ──
  Future<void> _pickFile() async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
      //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'xls'],
      );
      if (result.isEmpty) return;
      final PlatformFile pf = result.single;
      String? path = pf.path;
      if ((path ?? '').isEmpty) path = pf.name;
      final List<int> bytes = await pf.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) showError(context, 'Fichier vide ou illisible.');
        return;
      }
      final String ext = (pf.extension ?? path?.split('.').last ?? 'xlsx')
          .toLowerCase();
      final String mime = ext == 'xls' ? _kXlsMime : _kXlsxMime;
      if (!mounted) return;
      setState(() {
        _fileName = pf.name;
        _fileSize = bytes.length;
        _fileMime = mime;
        _fileDataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      if (mounted) showError(context, 'Sélection impossible : $e');
    }
  }

  void _resetFile() {
    setState(() {
      _fileName = null;
      _fileSize = null;
      _fileMime = null;
      _fileDataUrl = null;
    });
  }

  // ── Étape 2 : preview ──
  Future<void> _runPreview() async {
    if (_fileDataUrl == null) return;
    setState(() {
      _loading = true;
    });
    try {
      final dynamic raw =
          await _repo.importPreview(_fileDataUrl!, widget.yearId);
      final Map<String, dynamic>? json = _unwrap(raw);
      if (json == null) {
        throw Exception('Réponse inattendue du serveur');
      }
      final ImportPreviewResult result = ImportPreviewResult.fromJson(json);
      if (!mounted) return;
      setState(() {
        _preview = result;
        _step = 'preview';
        _loading = false;
      });
      if (result.invalidRows > 0) {
        showSuccess(context,
            'Validation terminée : ${result.validRows} ligne(s) valide(s), '
            '${result.invalidRows} ligne(s) avec erreur(s).');
      } else {
        showSuccess(context,
            'Validation réussie : ${result.validRows} élève(s) prêt(s) à être '
            'importés.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showError(context,
          'Erreur validation : ${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  // ── Étape 3 : import réel ──
  Future<void> _runImport() async {
    if (_fileDataUrl == null || _preview == null) return;
    setState(() {
      _step = 'importing';
      _loading = true;
    });
    try {
      final dynamic raw = await _repo.importRun(_fileDataUrl!, widget.yearId);
      final Map<String, dynamic>? json = _unwrap(raw);
      if (json == null) {
        throw Exception('Réponse inattendue du serveur');
      }
      final ImportRunResult result = ImportRunResult.fromJson(json);
      if (!mounted) return;
      setState(() {
        _runResult = result;
        _step = 'done';
        _loading = false;
      });
      await widget.onSuccess();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = 'preview';
        _loading = false;
      });
      showError(context,
          'Erreur import : ${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.94 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            // ── En-tête (dégradé indigo→bleu comme le web) ──
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: <Color>[Color(0xFF4F46E5), HelmPalette.navy600],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    height: 38,
                    width: 38,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(Icons.groups_outlined,
                        size: 21, color: Colors.white),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Import en masse d\u2019élèves',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        Text(
                            'Importez votre liste d\u2019élèves depuis un fichier Excel',
                            style: TextStyle(
                                fontSize: 10.5, color: Color(0xFFDBE4FF))),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _close,
                    icon: const Icon(Icons.close, size: 20,
                        color: Colors.white),
                  ),
                ],
              ),
            ),
            // ── Corps ──
            Expanded(
              child: _step == 'upload'
                  ? _buildUploadStep()
                  : _step == 'preview'
                      ? _buildPreviewStep()
                      : _step == 'importing'
                          ? _buildImportingStep()
                          : _buildDoneStep(),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Étape 1 — upload : sélecteur de classes + template + fichier + instructions
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildUploadStep() {
    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── Template Excel multi-feuilles + sélecteur de classes ──
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            height: 36,
                            width: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFFE0E7FF),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.table_chart_outlined,
                                size: 19, color: Color(0xFF4338CA)),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text('Template Excel multi-feuilles',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: HelmPalette.graphite700)),
                                Text(
                                    'Choisissez les classes à importer — une '
                                    'feuille par classe sélectionnée',
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: HelmPalette.graphite500)),
                              ],
                            ),
                          ),
                          PillButton(
                            label: 'Télécharger',
                            icon: Icons.download_outlined,
                            compact: true,
                            color: const Color(0xFF4338CA),
                            bg: Colors.white,
                            border: const Color(0xFFA5B4FC),
                            isLoading: _loading,
                            onPressed:
                                (_classesLoading ||
                                        (_templateClasses.isNotEmpty &&
                                            _selectedClassIds.isEmpty))
                                    ? null
                                    : _downloadTemplate,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_classesLoading)
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else if (_classesError != null)
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(_classesError!,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFFB91C1C))),
                            ),
                            IconButton(
                              onPressed: _loadClasses,
                              icon: const Icon(Icons.refresh, size: 18),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        )
                      else if (_templateClasses.isEmpty) ...<Widget>[
                        const Text(
                          'Aucune classe configurée pour cette année — le '
                          'template sera générique (niveau à saisir).',
                          style: TextStyle(
                              fontSize: 10.5,
                              color: HelmPalette.graphite500),
                        ),
                      ] else ...<Widget>[
                        Row(
                          children: <Widget>[
                            TextButton(
                              onPressed: _selectAll,
                              style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6),
                                  minimumSize: Size.zero,
                                  textStyle: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700)),
                              child: const Text('Tout sélectionner'),
                            ),
                            const Text('|',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: HelmPalette.borderInput)),
                            TextButton(
                              onPressed: _clearAll,
                              style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6),
                                  minimumSize: Size.zero,
                                  textStyle: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700)),
                              child: const Text('Tout désélectionner'),
                            ),
                            const Spacer(),
                            Text(
                                '${_selectedClassIds.length}/${_templateClasses.length} classe(s)',
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF4338CA))),
                          ],
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: ConstrainedBox(
                            constraints:
                                const BoxConstraints(maxHeight: 240),
                            child: ListView(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              children: <Widget>[
                                for (final ({
                                        String levelName,
                                        List<ImportClassOption> classes
                                      }) group in _classesByLevel)
                                  _LevelGroup(
                                    levelName: group.levelName,
                                    classes: group.classes,
                                    selected: _selectedClassIds,
                                    onToggleLevel: () =>
                                        _toggleLevel(group.classes),
                                    onToggleClass: _toggleClass,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (_selectedClassIds.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: const BoxDecoration(
                              color: Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.vertical(
                                  bottom: Radius.circular(10)),
                            ),
                            child: const Text(
                              'Sélectionnez au moins une classe pour activer '
                              'le téléchargement du template.',
                              style: TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF92400E)),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── Zone de sélection du fichier ──
                InkWell(
                  onTap: _pickFile,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 26),
                    decoration: BoxDecoration(
                      color: _fileName == null
                          ? Colors.white
                          : const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _fileName == null
                            ? HelmPalette.borderInput
                            : const Color(0xFF86EFAC),
                        width: _fileName == null ? 1.2 : 1.6,
                      ),
                    ),
                    child: Column(
                      children: <Widget>[
                        Icon(
                          _fileName == null
                              ? Icons.upload_file_outlined
                              : Icons.check_circle_outline,
                          size: 34,
                          color: _fileName == null
                              ? HelmPalette.graphite500
                              : const Color(0xFF10B981),
                        ),
                        const SizedBox(height: 8),
                        if (_fileName != null) ...<Widget>[
                          Text(_fileName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite700)),
                          const SizedBox(height: 3),
                          Text(
                              '${((_fileSize ?? 0) / 1024).toStringAsFixed(1)} Ko · $_fileMime',
                              style: const TextStyle(
                                  fontSize: 10,
                                  color: HelmPalette.graphite500)),
                        ] else ...<Widget>[
                          const Text(
                              'Toucher pour sélectionner un fichier Excel',
                              style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.graphite700)),
                          const SizedBox(height: 3),
                          const Text('Formats acceptés : .xlsx, .xls',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500)),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_fileName != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _resetFile,
                      child: const Text('Retirer ce fichier',
                          style: TextStyle(fontSize: 11)),
                    ),
                  ),
                const SizedBox(height: 6),

                // ── Instructions (textes exacts du web) ──
                _infoPanel(
                  bg: const Color(0xFFF8FAFC),
                  border: HelmPalette.borderLight,
                  titleColor: HelmPalette.graphite700,
                  textColor: HelmPalette.graphite500,
                  title: 'Instructions',
                  icon: Icons.list_alt_outlined,
                  items: const <String>[
                    '1. Choisissez les classes pour lesquelles vous voulez '
                        'importer des élèves, puis téléchargez le template — '
                        'une feuille par classe sélectionnée',
                    '2. Remplissez chaque feuille avec les élèves de la classe '
                        'correspondante (supprimez les lignes d\u2019exemple)',
                    '3. Indiquez « Nouvel élève » ou « Ancien élève » pour '
                        'chaque élève',
                    '4. Le niveau scolaire et la classe sont déduits '
                        'automatiquement du nom de la feuille — ne les '
                        'saisissez pas',
                    '5. Colonnes obligatoires : Prénom, Nom, Date de '
                        'naissance, Sexe, Type d\u2019élève',
                    '6. Uploadez le fichier rempli et vérifiez le preview (les '
                        'feuilles de classes non sélectionnées restent '
                        'importables si présentes dans le fichier)',
                    '7. Confirmez l\u2019import — les élèves et leurs comptes '
                        'financiers sont créés automatiquement',
                  ],
                ),
                const SizedBox(height: 10),

                // ── Import intelligent (anti-doublons) ──
                _infoPanel(
                  bg: const Color(0xFFECFDF5),
                  border: const Color(0xFFA7F3D0),
                  titleColor: const Color(0xFF065F46),
                  textColor: const Color(0xFF047857),
                  title: 'Import intelligent — aucun doublon',
                  icon: Icons.how_to_reg_outlined,
                  items: const <String>[
                    'Un élève déjà présent dans votre base est automatiquement '
                        'mis à jour (informations complétées, matricule '
                        'conservé) — jamais dupliqué',
                    'Si l\u2019élève est importé dans une autre classe que la '
                        'sienne, sa classe est changée automatiquement '
                        '(changement tracé dans son parcours)',
                    'Un élève figurant deux fois dans le fichier est signalé '
                        'comme doublon — corrigez le fichier, une seule '
                        'occurrence est conservée',
                    'La date de naissance (ou le téléphone du parent) permet '
                        'de reconnaître vos anciens élèves avec certitude',
                  ],
                ),
              ],
            ),
          ),
        ),
        // ── Pied : Valider le fichier ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            border: Border(top: BorderSide(color: HelmPalette.borderLight)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: PillButton(
                  label: 'Annuler',
                  onPressed: _close,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SolidButton(
                  label: 'Valider le fichier',
                  icon: Icons.arrow_forward,
                  isLoading: _loading,
                  onPressed: _fileDataUrl == null || _loading
                      ? null
                      : _runPreview,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Étape 2 — preview : stats, répartition, tableau, encarts d'avertissement
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildPreviewStep() {
    final ImportPreviewResult p = _preview!;
    final List<ImportPreviewRow> shown = p.rows.length > 100
        ? p.rows.sublist(0, 100)
        : p.rows;
    final List<ImportPreviewRow> warnRows = p.rows
        .where((ImportPreviewRow r) =>
            r.isValid &&
            ((r.match?.warnings.isNotEmpty ?? false) ||
                r.warnings.isNotEmpty))
        .toList();

    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── 4 stats (Total / Valides / Erreurs / À importer) ──
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final bool wide = c.maxWidth >= 680;
                    final List<Widget> cards = <Widget>[
                      _statCard('${p.totalRows}', 'Total lignes',
                          const Color(0xFF1E293B), const Color(0xFFF1F5F9)),
                      _statCard('${p.validRows}', 'Valides',
                          const Color(0xFF047857), const Color(0xFFECFDF5)),
                      _statCard('${p.invalidRows}', 'Erreurs',
                          const Color(0xFFBE123C), const Color(0xFFFFF1F2)),
                      _statCard(
                          '${p.newStudents + p.oldStudents}',
                          'À importer',
                          HelmPalette.navy700,
                          const Color(0xFFEFF6FF)),
                    ];
                    if (wide) {
                      return Row(
                        children: <Widget>[
                          for (int i = 0; i < cards.length; i++) ...<Widget>[
                            Expanded(child: cards[i]),
                            if (i < cards.length - 1)
                              const SizedBox(width: 8),
                          ],
                        ],
                      );
                    }
                    return Column(
                      children: <Widget>[
                        Row(children: <Widget>[
                          Expanded(child: cards[0]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[1]),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: <Widget>[
                          Expanded(child: cards[2]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[3]),
                        ]),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),

                // ── Répartition des actions prévues ──
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final bool wide = c.maxWidth >= 680;
                    final List<Widget> cards = <Widget>[
                      _actionCard(
                          '${p.created}',
                          'Nouveaux élèves à créer',
                          Icons.how_to_reg_outlined,
                          const Color(0xFF047857),
                          const Color(0xFFECFDF5),
                          const Color(0xFFA7F3D0)),
                      _actionCard(
                          '${p.updatedInfo}',
                          'Existants — à mettre à jour',
                          Icons.autorenew,
                          HelmPalette.navy700,
                          const Color(0xFFEFF6FF),
                          const Color(0xFFBFDBFE)),
                      _actionCard(
                          '${p.movedClass}',
                          'Changements de classe',
                          Icons.swap_horiz,
                          const Color(0xFFB45309),
                          const Color(0xFFFFFBEB),
                          const Color(0xFFFDE68A)),
                      _actionCard(
                          '${p.reenrolled}',
                          'Réinscriptions (autre année)',
                          Icons.groups_outlined,
                          const Color(0xFF4338CA),
                          const Color(0xFFEEF2FF),
                          const Color(0xFFC7D2FE)),
                    ];
                    if (wide) {
                      return Row(
                        children: <Widget>[
                          for (int i = 0; i < cards.length; i++) ...<Widget>[
                            Expanded(child: cards[i]),
                            if (i < cards.length - 1)
                              const SizedBox(width: 8),
                          ],
                        ],
                      );
                    }
                    return Column(
                      children: <Widget>[
                        Row(children: <Widget>[
                          Expanded(child: cards[0]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[1]),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: <Widget>[
                          Expanded(child: cards[2]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[3]),
                        ]),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),

                // ── Nouveaux / anciens (frais inscription vs réinscription) ──
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _actionCard(
                          '${p.newStudents} nouvel(s) élève(s)',
                          'Paieront les frais d\u2019inscription',
                          Icons.check_circle_outline,
                          const Color(0xFF047857),
                          const Color(0xFFECFDF5),
                          const Color(0xFFA7F3D0)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _actionCard(
                          '${p.oldStudents} ancien(s) élève(s)',
                          'Paieront les frais de réinscription',
                          Icons.groups_outlined,
                          const Color(0xFFB45309),
                          const Color(0xFFFFFBEB),
                          const Color(0xFFFDE68A)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // ── Tableau preview (WebTable : tablette = table aérée,
                //    smartphone = cartes « Libellé : valeur ») ──
                WebTable(
                  columns: const <HelmColumn>[
                    HelmColumn('#', numeric: true),
                    HelmColumn('Élève'),
                    HelmColumn('Classe'),
                    HelmColumn('Type'),
                    HelmColumn('Base de données'),
                    HelmColumn('Statut'),
                  ],
                  rows: <HelmRowData>[
                    for (final ImportPreviewRow r in shown)
                      HelmRowData(cells: <Widget>[
                        Text('${r.rowIndex}',
                            style: const TextStyle(
                                fontSize: 11,
                                color: HelmPalette.graphite500)),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(r.fullName,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: r.isValid
                                        ? HelmPalette.graphite700
                                        : const Color(0xFF9F1239))),
                            if ((r.match?.existingMatricule ?? '')
                                .isNotEmpty)
                              Text(
                                  'Matricule : ${r.match!.existingMatricule}',
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      color: HelmPalette.graphite500)),
                          ],
                        ),
                        Text(
                            (r.schoolLevelName.isEmpty
                                    ? ''
                                    : '${r.schoolLevelName} — ')
                                + r.className,
                            style: const TextStyle(
                                fontSize: 11,
                                color: HelmPalette.graphite500)),
                        _typeBadge(r.isNewStudent),
                        _matchCell(r),
                        _statusCell(r),
                      ]),
                  ],
                  emptyMessage: 'Aucune ligne détectée dans le fichier',
                ),
                if (p.rows.length > 100)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      border: Border(
                          top: BorderSide(color: HelmPalette.borderLight)),
                    ),
                    child: Text(
                      '100 premières lignes affichées sur ${p.rows.length}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500),
                    ),
                  ),
                const SizedBox(height: 10),

                if (p.invalidRows > 0)
                  _banner(
                    color: const Color(0xFFFFFBEB),
                    border: const Color(0xFFFDE68A),
                    iconColor: const Color(0xFFB45309),
                    icon: Icons.warning_amber_outlined,
                    child: Text(
                      '${p.invalidRows} ligne(s) avec erreur(s). Les lignes '
                      'invalides seront ignorées lors de l\u2019import. Vous '
                      'pouvez corriger le fichier et le ré-uploader, ou '
                      'importer uniquement les lignes valides.',
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF92400E), height: 1.45),
                    ),
                  ),
                if (p.skippedSheets.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  _banner(
                    color: const Color(0xFFFFF1F2),
                    border: const Color(0xFFFECDD3),
                    iconColor: const Color(0xFFBE123C),
                    icon: Icons.report_outlined,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${p.skippedSheets.length} feuille(s) ignorée(s) — '
                          'leur nom ne correspond à aucune classe configurée '
                          'pour l\u2019année ${widget.yearName}.',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF9F1239)),
                        ),
                        const SizedBox(height: 4),
                        Text(p.skippedSheets.join(', '),
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF9F1239))),
                        const SizedBox(height: 4),
                        const Text(
                          'Les élèves de ces feuilles ne seront PAS importés. '
                          'Vérifiez que le nom de la feuille est identique à '
                          'la classe (Paramètres > Classes), et qu\u2019elle '
                          'est bien configurée pour l\u2019année en cours.',
                          style: TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF9F1239),
                              height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
                if (warnRows.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  _banner(
                    color: const Color(0xFFF0F9FF),
                    border: const Color(0xFFBAE6FD),
                    iconColor: const Color(0xFF0369A1),
                    icon: Icons.info_outline,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${warnRows.length} élève(s) avec un élément à '
                          'vérifier (rapprochement à confirmer, homonymes non '
                          'fusionnables, date de naissance à compléter…) :',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0C4A6E)),
                        ),
                        const SizedBox(height: 4),
                        for (final ImportPreviewRow r in warnRows.take(5))
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              '— ${r.fullName} : '
                              '${[...r.match?.warnings ?? const <String>[], ...r.warnings].join(' ')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF0C4A6E)),
                            ),
                          ),
                        if (warnRows.length > 5)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                                '… et ${warnRows.length - 5} autre(s)',
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Color(0xFF0C4A6E))),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        // ── Pied : Retour + Importer N élève(s) ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            border: Border(top: BorderSide(color: HelmPalette.borderLight)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: PillButton(
                  label: '← Retour',
                  onPressed: () => setState(() => _step = 'upload'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SolidButton(
                  label: _importButtonLabel(p),
                  icon: Icons.check_circle_outline,
                  color: const Color(0xFF059669),
                  isLoading: _loading,
                  onPressed: p.validRows == 0 || _loading ? null : _runImport,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Étape 3 — importing (spinner, textes exacts du web)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildImportingStep() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          const CircularProgressIndicator(color: Color(0xFF4F46E5)),
          const SizedBox(height: 18),
          const Text('Import en cours...',
              style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700)),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 28),
            child: Text(
              'Création des nouveaux élèves, mise à jour des élèves reconnus, '
              'inscriptions et comptes financiers',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11.5, color: HelmPalette.graphite500, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Étape 4 — done : récapitulatif + détail par élève + échecs
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildDoneStep() {
    final ImportRunResult r = _runResult!;
    final List<ImportRunRow> messages = r.results
        .where((ImportRunRow x) => x.success && (x.message ?? '').isNotEmpty)
        .toList();
    final List<ImportRunRow> failures =
        r.results.where((ImportRunRow x) => !x.success).toList();

    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Center(
                  child: Column(
                    children: <Widget>[
                      Icon(
                        r.hasFailures
                            ? Icons.warning_amber_outlined
                            : Icons.check_circle_outline,
                        size: 52,
                        color: r.hasFailures
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFF10B981),
                      ),
                      const SizedBox(height: 10),
                      const Text('Import terminé',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900)),
                      const SizedBox(height: 4),
                      Text(
                        '${r.succeeded} élève(s) traité(s) avec succès'
                        '${r.failed > 0 ? ', ${r.failed} échec(s)' : ''}',
                        style: const TextStyle(
                            fontSize: 12, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── Répartition des actions effectuées ──
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final bool wide = c.maxWidth >= 680;
                    final List<Widget> cards = <Widget>[
                      _statCard('${r.created}', 'Nouveaux élèves créés',
                          const Color(0xFF047857), const Color(0xFFECFDF5)),
                      _statCard('${r.updatedInfo}', 'Existants mis à jour',
                          HelmPalette.navy700, const Color(0xFFEFF6FF)),
                      _statCard('${r.movedClass}', 'Changements de classe',
                          const Color(0xFFB45309), const Color(0xFFFFFBEB)),
                      _statCard('${r.reenrolled}', 'Réinscriptions',
                          const Color(0xFF4338CA), const Color(0xFFEEF2FF)),
                    ];
                    if (wide) {
                      return Row(
                        children: <Widget>[
                          for (int i = 0; i < cards.length; i++) ...<Widget>[
                            Expanded(child: cards[i]),
                            if (i < cards.length - 1)
                              const SizedBox(width: 8),
                          ],
                        ],
                      );
                    }
                    return Column(
                      children: <Widget>[
                        Row(children: <Widget>[
                          Expanded(child: cards[0]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[1]),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: <Widget>[
                          Expanded(child: cards[2]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[3]),
                        ]),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),

                // ── Ce que le système a fait ──
                if (messages.isNotEmpty)
                  _resultPanel(
                    header: 'Ce que le système a fait',
                    headerColor: HelmPalette.graphite700,
                    headerBg: const Color(0xFFF8FAFC),
                    children: <Widget>[
                      for (final ImportRunRow x in messages.take(200))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              SizedBox(
                                width: 128,
                                child: Text(x.studentName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: HelmPalette.graphite700)),
                              ),
                              Expanded(
                                child: Text(x.message ?? '',
                                    style: const TextStyle(
                                        fontSize: 10.5,
                                        color: HelmPalette.graphite500)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                if (messages.isNotEmpty) const SizedBox(height: 12),

                // ── Détails des échecs ──
                if (failures.isNotEmpty)
                  _resultPanel(
                    header: 'Détails des échecs',
                    headerColor: const Color(0xFF9F1239),
                    headerBg: const Color(0xFFFFF1F2),
                    children: <Widget>[
                      for (final ImportRunRow x in failures)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('Ligne ${x.rowIndex}',
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      color: HelmPalette.graphite500)),
                              const SizedBox(width: 10),
                              SizedBox(
                                width: 118,
                                child: Text(x.studentName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: HelmPalette.graphite700)),
                              ),
                              Expanded(
                                child: Text(x.error ?? '',
                                    style: const TextStyle(
                                        fontSize: 10.5,
                                        color: Color(0xFF9F1239))),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            border: Border(top: BorderSide(color: HelmPalette.borderLight)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: SolidButton(
                  label: 'Terminer',
                  icon: Icons.check,
                  color: const Color(0xFF059669),
                  onPressed: _close,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Petits blocs UI
  // ─────────────────────────────────────────────────────────────────────────

  Widget _statCard(String value, String label, Color fg, Color bg) =>
      Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: fg.withValues(alpha: 0.25)),
        ),
        child: Column(
          children: <Widget>[
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value,
                  style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: fg,
                      letterSpacing: -0.4)),
            ),
            const SizedBox(height: 2),
            Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500)),
          ],
        ),
      );

  Widget _actionCard(String value, String label, IconData icon, Color fg,
          Color bg, Color border) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: border),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: fg,
                          height: 1.15)),
                  Text(label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9,
                          color: HelmPalette.graphite500,
                          height: 1.2)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _infoPanel({
    required Color bg,
    required Color border,
    required Color titleColor,
    required Color textColor,
    required String title,
    required IconData icon,
    required List<String> items,
  }) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, size: 14, color: titleColor),
                const SizedBox(width: 6),
                Text(title.toUpperCase(),
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: titleColor)),
              ],
            ),
            const SizedBox(height: 7),
            for (final String item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(item,
                    style: TextStyle(fontSize: 10.5, height: 1.45, color: textColor)),
              ),
          ],
        ),
      );

  Widget _banner({
    required Color color,
    required Color border,
    required Color iconColor,
    required IconData icon,
    required Widget child,
  }) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, size: 16, color: iconColor),
            const SizedBox(width: 9),
            Expanded(child: child),
          ],
        ),
      );

  Widget _resultPanel({
    required String header,
    required Color headerColor,
    required Color headerBg,
    required List<Widget> children,
  }) =>
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              color: headerBg,
              child: Text(header,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: headerColor)),
            ),
            Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ),
      );

  Widget _typeBadge(bool? isNew) {
    if (isNew == true) {
      return _badge('Nouvel', const Color(0xFFECFDF5), const Color(0xFF047857));
    }
    if (isNew == false) {
      return _badge('Ancien', const Color(0xFFFFFBEB), const Color(0xFFB45309));
    }
    return const Text('—',
        style: TextStyle(fontSize: 11, color: HelmPalette.graphite500));
  }

  Widget _matchCell(ImportPreviewRow r) {
    final ImportPreviewMatch? m = r.match;
    Widget badge;
    if (m == null) {
      badge = _badge('Nouveau', const Color(0xFFECFDF5), const Color(0xFF047857));
    } else if (m.action == 'MOVE_CLASS') {
      final String label = (m.existingClassName ?? '').isNotEmpty
          ? 'Changement de classe : ${m.existingClassName} → ${r.className}'
          : 'Changement de classe';
      badge = _badge(label, const Color(0xFFFFFBEB), const Color(0xFFB45309));
    } else if (m.action == 'REENROLL') {
      badge = _badge('Existant — à réinscrire', const Color(0xFFEEF2FF),
          const Color(0xFF4338CA));
    } else {
      badge = _badge('Existant — à mettre à jour', const Color(0xFFEFF6FF),
          HelmPalette.navy700);
    }
    final List<String> notes = <String>[
      if (m?.confidence == 'NAME')
        'rapprochement par le nom seul — à vérifier',
      if (m?.confidence == 'PHONE')
        'reconnu par le téléphone du parent',
      if (m == null && r.warnings.isNotEmpty) r.warnings.first,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        badge,
        for (final String note in notes)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(note,
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500)),
          ),
      ],
    );
  }

  Widget _statusCell(ImportPreviewRow r) {
    if (r.isValid) {
      return Row(
        children: <Widget>[
          const Icon(Icons.check_circle_outline,
              size: 13, color: Color(0xFF059669)),
          const SizedBox(width: 4),
          const Text('OK',
              style: TextStyle(fontSize: 11, color: Color(0xFF059669))),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Icon(Icons.error_outline,
            size: 13, color: Color(0xFFBE123C)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(r.errors.join('; '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5, color: Color(0xFFBE123C))),
        ),
      ],
    );
  }

  Widget _badge(String label, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w800, color: fg)),
      );

  String _importButtonLabel(ImportPreviewResult p) {
    final int total = p.validRows;
    final int created = p.created;
    if (created == total) return 'Importer $total élève(s)';
    if (created == 0) return 'Mettre à jour $total élève(s)';
    return 'Importer / mettre à jour $total élève(s)';
  }

  Map<String, dynamic>? _unwrap(dynamic raw) {
    if (raw is Map<String, dynamic>) {
      if (raw['data'] is Map<String, dynamic>) {
        return raw['data'] as Map<String, dynamic>;
      }
      return raw;
    }
    return null;
  }
}

/// Groupe de classes d'un niveau — en-tête coche/décoche tout le niveau.
class _LevelGroup extends StatelessWidget {
  const _LevelGroup({
    required this.levelName,
    required this.classes,
    required this.selected,
    required this.onToggleLevel,
    required this.onToggleClass,
  });

  final String levelName;
  final List<ImportClassOption> classes;
  final Set<String> selected;
  final VoidCallback onToggleLevel;
  final void Function(String classId) onToggleClass;

  @override
  Widget build(BuildContext context) {
    final bool allSelected =
        classes.every((ImportClassOption c) => selected.contains(c.id));
    return Column(
      children: <Widget>[
        InkWell(
          onTap: onToggleLevel,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            color: const Color(0xFFF8FAFC),
            child: Row(
              children: <Widget>[
                Icon(
                  allSelected
                      ? Icons.check_box_outlined
                      : Icons.check_box_outline_blank,
                  size: 14,
                  color: allSelected
                      ? const Color(0xFF4338CA)
                      : HelmPalette.graphite500,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(levelName.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: HelmPalette.graphite700)),
                ),
                Text('(${classes.length})',
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500)),
              ],
            ),
          ),
        ),
        for (final ImportClassOption c in classes)
          InkWell(
            onTap: () => onToggleClass(c.id),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: <Widget>[
                  Icon(
                    selected.contains(c.id)
                        ? Icons.check_box_outlined
                        : Icons.check_box_outline_blank,
                    size: 14,
                    color: selected.contains(c.id)
                        ? const Color(0xFF4338CA)
                        : HelmPalette.borderInput,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(c.name,
                        style: const TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite700)),
                  ),
                  if ((c.code ?? '').isNotEmpty)
                    Text(c.code!,
                        style: const TextStyle(
                            fontSize: 9.5, color: HelmPalette.graphite500)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

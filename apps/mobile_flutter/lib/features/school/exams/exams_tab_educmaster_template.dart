import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Importation Educmaster », MODE TEMPLATE (défaut).
// Réplique 1:1 du flux web EducMasterImportWorkspace :
//   1. TEMPLATE — l'utilisateur télécharge le template officiel depuis
//      EduMaster (élèves déjà présents, petits/secondaire identiques) puis
//      l'uploade ici. Le système l'analyse (matricule | nom | prénoms).
//   2. VALIDATION DES ÉLÈVES — comparaison INDULGENTE (accents / casse /
//      espaces / matricule / distance de nom) avec la liste de la classe.
//      RIEN ne bloque : pour chaque élève l'utilisateur tranche :
//        • Valider (associer à un élève de notre base) ;
//        • Ignorer ce nom (≠ supprimer : la ligne reste dans le fichier,
//          notes VIDES) ;
//        • « Le nom est-il bien écrit côté EduMaster ? »
//            Oui → corriger NOTRE base (orthographe EduMaster) ;
//            Non (mal écrit mais EduMaster l'exige) → conserver tel quel.
//   3. TÉLÉCHARGEMENT — c'est EXACTEMENT le fichier uploadé qui est rempli
//      (ordre EduMaster rigoureusement conservé, une écriture par feuille +
//      ligne d'origine). Le matricule EduMaster de chaque élève validé est
//      enregistré dans notre base (Student.educMasterMatricule).
//
// Endpoints backend NestJS (identiques au web, JSON + base64, PAS multipart) :
//   • POST /exams/educ-master/parse  {fileBase64, fileName, classId, academicYearId}
//   • POST /exams/educ-master/match  {classId, academicYearId, excelStudents}
//   • POST /exams/educ-master/fill   {fileBase64, fileName, classId,
//        academicYearId, periodId, level, studentMapping, rowMapping,
//        nameCorrections} → xlsx binaire + en-tête X-Educ-Master-Summary
// ═══════════════════════════════════════════════════════════════════════════

/// Étapes du flux template (miroir web : upload → mapping → download).
enum _TplStep { upload, validation, download }

/// Décision de l'utilisateur pour chaque ligne du template (miroir web).
class _RowDecision {
  _RowDecision.match(String this.ourId)
      : action = 'match',
        nameChoice = 'keep_as_is';

  _RowDecision.ignore()
      : action = 'ignore',
        ourId = null,
        nameChoice = null;

  String action; // 'match' | 'ignore'
  String? ourId;
  String? nameChoice; // 'educmaster_correct' | 'keep_as_is'
}

/// Élève du template EduMaster (une occurrence par feuille matière).
class _TplExcelStudent {
  const _TplExcelStudent({
    required this.row,
    required this.sheetName,
    required this.matricule,
    required this.nom,
    required this.prenoms,
    required this.occurrences,
  });

  final int row;
  final String sheetName;
  final String matricule;
  final String nom;
  final String prenoms;
  final List<({String sheetName, int row})> occurrences;

  static _TplExcelStudent? fromJson(Map<String, dynamic> j) {
    final String sheet = '${j['sheetName'] ?? ''}';
    final String nom = '${j['nom'] ?? ''}';
    if (sheet.isEmpty && nom.isEmpty) return null;
    final int row = (j['row'] is num) ? (j['row'] as num).toInt() : 0;
    final List<({String sheetName, int row})> occ = <({String sheetName, int row})>[];
    final dynamic rawOcc = j['occurrences'];
    if (rawOcc is List) {
      for (final dynamic o in rawOcc) {
        if (o is Map) {
          occ.add((
            sheetName: '${o['sheetName'] ?? sheet}',
            row: o['row'] is num ? (o['row'] as num).toInt() : row,
          ));
        }
      }
    }
    if (occ.isEmpty) occ.add((sheetName: sheet, row: row));
    return _TplExcelStudent(
      row: row,
      sheetName: sheet,
      matricule: '${j['matricule'] ?? ''}'.replaceAll("'", ''),
      nom: nom,
      prenoms: '${j['prenoms'] ?? ''}',
      occurrences: occ,
    );
  }
}

/// Élève de notre base (réponse du /match).
class _TplOurStudent {
  const _TplOurStudent({
    required this.id,
    required this.matricule,
    required this.fullName,
    required this.lastName,
    required this.firstName,
  });

  final String id;
  final String matricule;
  final String fullName;
  final String lastName;
  final String firstName;

  static _TplOurStudent? fromJson(Map<String, dynamic> j) {
    final String id = '${j['id'] ?? ''}';
    if (id.isEmpty) return null;
    return _TplOurStudent(
      id: id,
      matricule: '${j['matricule'] ?? ''}',
      fullName: '${j['fullName'] ?? ''}',
      lastName: '${j['lastName'] ?? ''}',
      firstName: '${j['firstName'] ?? ''}',
    );
  }
}

/// Résultat de correspondance d'une ligne du template.
class _TplMatchResult {
  const _TplMatchResult({
    required this.excel,
    required this.our,
    required this.confidence,
    required this.reason,
  });

  final _TplExcelStudent excel;
  final _TplOurStudent? our;
  final double confidence;
  final String reason;

  static _TplMatchResult? fromJson(Map<String, dynamic> j) {
    final dynamic rawExcel = j['excel'];
    if (rawExcel is! Map<String, dynamic>) return null;
    final _TplExcelStudent? excel = _TplExcelStudent.fromJson(rawExcel);
    if (excel == null) return null;
    final dynamic rawOur = j['our'];
    final _TplOurStudent? our =
        rawOur is Map<String, dynamic> ? _TplOurStudent.fromJson(rawOur) : null;
    return _TplMatchResult(
      excel: excel,
      our: our,
      confidence: (j['confidence'] is num) ? (j['confidence'] as num).toDouble() : 0,
      reason: '${j['reason'] ?? ''}',
    );
  }

  /// Clé de décision — identité EXACTE feuille+ligne (miroir web).
  String get key => '${excel.sheetName}|${excel.row}';
}

/// Résumé du remplissage (en-tête X-Educ-Master-Summary, miroir web).
class _FillSummary {
  const _FillSummary({
    required this.filledStudents,
    required this.ignoredStudents,
    required this.nameCorrectionsApplied,
    required this.educmasterMatriculesUpdated,
    required this.correctionsDetail,
  });

  final int filledStudents;
  final int ignoredStudents;
  final int nameCorrectionsApplied;
  final int educmasterMatriculesUpdated;
  final List<({String ancienNom, String nouveauNom})> correctionsDetail;

  static _FillSummary fromJson(Map<String, dynamic> j) {
    final List<({String ancienNom, String nouveauNom})> details =
        <({String ancienNom, String nouveauNom})>[];
    final dynamic raw = j['correctionsDetail'];
    if (raw is List) {
      for (final dynamic d in raw) {
        if (d is Map) {
          details.add((
            ancienNom: '${d['ancienNom'] ?? ''}',
            nouveauNom: '${d['nouveauNom'] ?? ''}',
          ));
        }
      }
    }
    int numOf(dynamic v) => (v is num) ? v.toInt() : 0;
    return _FillSummary(
      filledStudents: numOf(j['filledStudents']),
      ignoredStudents: numOf(j['ignoredStudents']),
      nameCorrectionsApplied: numOf(j['nameCorrectionsApplied']),
      educmasterMatriculesUpdated: numOf(j['educmasterMatriculesUpdated']),
      correctionsDetail: details,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widget principal — injecté dans l'onglet « Importation Educmaster ».
// ═══════════════════════════════════════════════════════════════════════════

class ExamsEducmasterTemplateFlow extends ConsumerStatefulWidget {
  const ExamsEducmasterTemplateFlow({
    super.key,
    required this.yearId,
    required this.level,
    required this.classes,
    required this.periods,
    required this.periodId,
    required this.onPeriodChanged,
  });

  final String yearId;
  final String level; // PRIMAIRE / SECONDAIRE (maternelle bloqué par le parent)
  final List<Map<String, dynamic>> classes;
  final List<ExamPeriod> periods;
  final String? periodId;
  final ValueChanged<String> onPeriodChanged;

  @override
  ConsumerState<ExamsEducmasterTemplateFlow> createState() =>
      _ExamsEducmasterTemplateFlowState();
}

class _ExamsEducmasterTemplateFlowState
    extends ConsumerState<ExamsEducmasterTemplateFlow> {
  _TplRepository? _repo;

  _TplStep _step = _TplStep.upload;
  bool _busy = false;
  String? _error;

  // Étape 1 — fichier + classe
  String _clsId = '';
  String _fileName = '';
  int _fileSize = 0;
  String _fileBase64 = '';

  // Étape 2 — correspondances + décisions
  List<_TplMatchResult> _matches = const <_TplMatchResult>[];
  List<_TplOurStudent> _ourStudents = const <_TplOurStudent>[];
  final Map<String, _RowDecision> _decisions = <String, _RowDecision>{};

  // Étape 3 — résultat
  Uint8List? _fillBytes;
  String _fillFileName = '';
  _FillSummary? _summary;

  bool get _isSecondaire => widget.level.toUpperCase() == 'SECONDAIRE';

  // ⭐ 2026-12-14 — Domaine EduMaster selon le niveau (miroir web, demande
  //    direction) : maternelle/primaire → emp.educmaster.bj ; secondaire →
  //    secondaire.educmaster.bj. Affiché dans les instructions de l'étape 1
  //    et dans la zone d'upload.
  String get _educMasterHost => _isSecondaire
      ? 'secondaire.educmaster.bj'
      : 'emp.educmaster.bj';

  // ── Comparaison indulgente (miroir normName web) : accents, casse,
  //    apostrophes/tirets et espaces multiples ignorés. ──
  static const String _accents =
      'àáâãäçèéêëìíîïñòóôõöùúûüýÿÀÁÂÃÄÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝ';
  static const String _plain =
      'aaaaaceeeeiiiinooooouuuuyyAAAAACEEEEIIIINOOOOOUUUUY';

  static String _stripAccents(String s) {
    final StringBuffer out = StringBuffer();
    for (final int rune in s.runes) {
      final String ch = String.fromCharCode(rune);
      final int idx = _accents.indexOf(ch);
      out.write(idx >= 0 ? _plain[idx] : ch);
    }
    return out.toString();
  }

  static String _normName(String s) {
    final String t = _stripAccents(s.toLowerCase())
        .replaceAll("'", ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t;
  }

  bool _namesDiffer(_TplMatchResult m) {
    final _TplOurStudent? our = m.our;
    if (our == null) return false;
    return _normName(m.excel.nom) != _normName(our.lastName) ||
        _normName(m.excel.prenoms) != _normName(our.firstName);
  }

  // ── Statistiques (miroir web) ──
  int get _validatedCount => _matches
      .where((_TplMatchResult m) =>
          _decisions[m.key]?.action == 'match' &&
          (_decisions[m.key]?.ourId ?? '').isNotEmpty)
      .length;
  int get _ignoredCount =>
      _matches.where((_TplMatchResult m) => _decisions[m.key]?.action == 'ignore').length;
  int get _correctionsCount => _matches
      .where((_TplMatchResult m) =>
          _decisions[m.key]?.nameChoice == 'educmaster_correct' &&
          _namesDiffer(m))
      .length;

  _TplRepository _ensureRepo() {
    _repo ??= _TplRepository(ref.read(apiClientProvider).dio);
    return _repo!;
  }

  void _toast(String message, {bool ok = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
      duration: const Duration(seconds: 4),
    ));
  }

  // ════════════════════════════════════════════════════════════════════════
  // Étape 1 — sélection du fichier + analyse (parse → match)
  // ════════════════════════════════════════════════════════════════════════

  Future<void> _pickFile() async {
    // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
    //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
    //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
    List<PlatformFile> result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'xls'],
      );
    } catch (_) {
      // Certains OEM / anciens pickers lèvent sur FileType.custom → repli
      // FileType.any (le serveur valide lui-même le format du classeur).
      try {
        result = await FilePicker.pickFiles(
          type: FileType.any,
        );
      } catch (e) {
        _toast('Sélection impossible : $e', ok: false);
        return;
      }
    }
    // Annulation utilisateur → aucun toast d'erreur (retour silencieux).
    if (result.isEmpty) return;
    final PlatformFile pf = result.single;
    final List<int> bytes = await pf.readAsBytes();
    if (bytes.isEmpty) {
      _toast('Fichier vide ou illisible.', ok: false);
      return;
    }
    if (!mounted) return;
    setState(() {
      _fileName = pf.name;
      _fileSize = bytes.length;
      _fileBase64 = base64Encode(bytes);
      _error = null;
    });
  }

  Future<void> _analyze() async {
    if (_clsId.isEmpty || _fileBase64.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final _TplRepository repo = _ensureRepo();
      final Map<String, dynamic> parsed = await repo.parse(
        fileBase64: _fileBase64,
        fileName: _fileName,
        classId: _clsId,
        academicYearId: widget.yearId,
      );
      // ⭐ FIX (EXAMS-A) — dépliement IDENTIQUE au web (top-level `students`
      // — EducMasterImportWorkspace parseUploadedFile : response.data
      // .students) ; repli tolérant sur un éventuel enveloppe {data:{…}}
      // ajouté par un proxy, sans jamais masquer une liste vide réelle.
      final List<dynamic> rawStudents =
          (parsed['students'] as List<dynamic>?) ??
              ((parsed['data'] as Map<String, dynamic>?)?['students']
                      as List<dynamic>?) ??
              const <dynamic>[];
      if (rawStudents.isEmpty) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error =
              "Aucun élève détecté dans ce fichier — vérifiez qu'il s'agit bien "
              'du template EduMaster (colonnes Matricule | Nom | Prénoms).';
        });
        return;
      }
      // Les étudiants BRUTS du parse sont renvoyés tels quels au /match.
      final Map<String, dynamic> matched = await repo.match(
        classId: _clsId,
        academicYearId: widget.yearId,
        excelStudents: rawStudents,
      );
      // ⭐ FIX (EXAMS-A) — dépliement IDENTIQUE au web (top-level `matches` /
      // `ourStudents` — EducMasterImportWorkspace matchStudents :
      // response.data.matches), repli tolérant sur un éventuel enveloppe
      // {data:{…}} sans jamais masquer une liste vide réelle.
      Map<String, dynamic>? nested;
      final dynamic md = matched['data'];
      if (md is Map<String, dynamic>) nested = md;
      final List<_TplMatchResult> matches =
          (((matched['matches'] ?? nested?['matches']) as List<dynamic>?) ??
                  const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .map(_TplMatchResult.fromJson)
              .whereType<_TplMatchResult>()
              .toList();
      final List<_TplOurStudent> ours =
          (((matched['ourStudents'] ?? nested?['ourStudents']) as List<dynamic>?) ??
                  const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .map(_TplOurStudent.fromJson)
              .whereType<_TplOurStudent>()
              .toList();
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _ourStudents = ours;
        // ⭐ Décisions initiales INDULGENTES — rien ne bloque (miroir web) :
        //    correspondance trouvée → validée par défaut ; sinon ignorée.
        _decisions
          ..clear()
          ..addEntries(matches.map((_TplMatchResult m) => MapEntry<String, _RowDecision>(
              m.key,
              m.our != null
                  ? _RowDecision.match(m.our!.id)
                  : _RowDecision.ignore())));
        _step = _TplStep.validation;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _TplRepository.messageOf(e);
      });
    }
  }

  // ════════════════════════════════════════════════════════════════════════
  // Étape 3 — remplissage du fichier uploadé (fichier original EXACT)
  // ════════════════════════════════════════════════════════════════════════

  Future<void> _fill() async {
    if (_validatedCount == 0) {
      _toast('Validez au moins un élève avant de remplir le template.', ok: false);
      return;
    }
    final String? periodId = widget.periodId;
    if (periodId == null || periodId.isEmpty) {
      _toast('Sélectionnez le trimestre concerné.', ok: false);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // ── Construction de la charge (miroir web exact) ──
      final Map<String, String> studentMapping = <String, String>{};
      final List<Map<String, dynamic>> rowMapping = <Map<String, dynamic>>[];
      final List<Map<String, dynamic>> nameCorrections = <Map<String, dynamic>>[];

      for (final _TplMatchResult m in _matches) {
        final _RowDecision? d = _decisions[m.key];
        if (d == null || d.action != 'match' || (d.ourId ?? '').isEmpty) {
          continue; // ignoré → ligne laissée VIDES dans le fichier
        }
        // Le fichier EduMaster garde SON nom — on ne change que la cible.
        studentMapping[m.excel.matricule.isNotEmpty
            ? m.excel.matricule
            : '${m.excel.nom}|${m.excel.prenoms}'] = d.ourId!;
        final List<({String sheetName, int row})> occs =
            m.excel.occurrences.isNotEmpty
                ? m.excel.occurrences
                : <({String sheetName, int row})>[
                    (sheetName: m.excel.sheetName, row: m.excel.row)
                  ];
        for (final ({String sheetName, int row}) occ in occs) {
          rowMapping.add(<String, dynamic>{
            'sheetName': occ.sheetName,
            'row': occ.row,
            'matricule': m.excel.matricule,
            'studentId': d.ourId!,
          });
        }
        if (d.nameChoice == 'educmaster_correct' && _namesDiffer(m)) {
          nameCorrections.add(<String, dynamic>{
            'studentId': d.ourId!,
            'nom': m.excel.nom,
            'prenoms': m.excel.prenoms,
          });
        }
      }

      final (Uint8List, Map<String, String>) res = await _ensureRepo().fill(
        fileBase64: _fileBase64,
        fileName: _fileName,
        classId: _clsId,
        academicYearId: widget.yearId,
        periodId: periodId,
        level: _isSecondaire ? 'SECONDAIRE' : 'PRIMAIRE',
        studentMapping: studentMapping,
        rowMapping: rowMapping,
        nameCorrections: nameCorrections,
      );
      final Map<String, String> summaryRaw = res.$2;
      _FillSummary? summary;
      final String? rawHeader = summaryRaw['x-educ-master-summary'] ??
          summaryRaw['X-Educ-Master-Summary'];
      if (rawHeader != null && rawHeader.isNotEmpty) {
        try {
          final dynamic decoded = jsonDecode(Uri.decodeFull(rawHeader));
          if (decoded is Map<String, dynamic>) summary = _FillSummary.fromJson(decoded);
        } catch (_) {/* résumé optionnel */}
      }
      if (!mounted) return;
      final String safeName =
          _fileName.replaceAll(RegExp(r'\.xlsx$', caseSensitive: false), '').replaceAll(RegExp(r'[^\w\-]'), '_');
      setState(() {
        _fillBytes = res.$1;
        _fillFileName = '${safeName}_rempli.xlsx';
        _summary = summary;
        _step = _TplStep.download;
        _busy = false;
      });
      _toast('Template rempli — ${_summary?.filledStudents ?? _validatedCount} '
          'élève(s), ordre EduMaster conservé.');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _TplRepository.messageOf(e);
      });
    }
  }

  Future<void> _shareFilled() async {
    final Uint8List? bytes = _fillBytes;
    if (bytes == null || bytes.isEmpty) return;
    await ExportService.shareBytes(
      bytes: bytes,
      fileName: _fillFileName,
      text: 'Importation Educmaster — template rempli (ordre EduMaster conservé)',
    );
  }

  void _resetAll() {
    setState(() {
      _step = _TplStep.upload;
      _error = null;
      _fileName = '';
      _fileSize = 0;
      _fileBase64 = '';
      _matches = const <_TplMatchResult>[];
      _ourStudents = const <_TplOurStudent>[];
      _decisions.clear();
      _fillBytes = null;
      _fillFileName = '';
      _summary = null;
    });
  }

  // ════════════════════════════════════════════════════════════════════════
  // UI
  // ════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _StepIndicator(step: _step),
        const SizedBox(height: 10),
        if (_error != null) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.error_outline, size: 16, color: Color(0xFFB91C1C)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF991B1B), height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        switch (_step) {
          _TplStep.upload => _uploadStep(),
          _TplStep.validation => _validationStep(),
          _TplStep.download => _downloadStep(),
        },
      ],
    );
  }

  // ── Étape 1 : template ──
  Widget _uploadStep() {
    final List<Map<String, dynamic>> classes = widget.classes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // Trimestre — requis par le remplissage, tous niveaux.
        if (widget.periods.isNotEmpty) ...<Widget>[
          FilterRow(
            label: 'Trimestre',
            options: widget.periods,
            selectedId: widget.periodId,
            idOf: (dynamic p) => (p as ExamPeriod).id,
            labelOf: (dynamic p) => (p as ExamPeriod).name,
            onSelect: (String id) => widget.onPeriodChanged(id),
          ),
          const SizedBox(height: 10),
        ],
        // Classe — le système vérifie la liste des élèves de CETTE classe.
        if (classes.isEmpty)
          const EmptyState(
            message: 'Aucune classe disponible pour ce niveau.',
            icon: Icons.school_outlined,
          )
        else ...<Widget>[
          const Text(
            'CLASSE',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite500,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _clsId.isEmpty
                    ? HelmPalette.borderLight
                    : HelmPalette.navySite.withValues(alpha: 0.35),
                width: _clsId.isEmpty ? 1 : 1.6,
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _clsId.isEmpty ? null : _clsId,
                isExpanded: true,
                icon: const Icon(Icons.expand_more,
                    size: 20, color: HelmPalette.graphite500),
                hint: const Text(
                  'Sélectionnez la classe du template…',
                  style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500),
                ),
                items: classes.map((Map<String, dynamic> c) {
                  final String id = '${c['id']}';
                  final dynamic count = c['studentCount'];
                  final String sub =
                      count is num ? ' · ${count.toInt()} élève${count > 1 ? 's' : ''}' : '';
                  return DropdownMenuItem<String>(
                    value: id,
                    child: Text(
                      '${c['name'] ?? 'Classe'}$sub',
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600,
                          color: HelmPalette.graphite700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
                onChanged: (String? v) => setState(() => _clsId = v ?? ''),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        // Zone d'upload du template officiel.
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _busy ? null : _pickFile,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _fileBase64.isEmpty
                      ? HelmPalette.navySite.withValues(alpha: 0.30)
                      : const Color(0xFF86EFAC),
                  width: 1.6,
                ),
                color: _fileBase64.isEmpty
                    ? const Color(0xFFF8FAFC)
                    : const Color(0xFFF0FDF4),
              ),
              child: Column(
                children: <Widget>[
                  Icon(_fileBase64.isEmpty ? Icons.upload_file : Icons.check_circle,
                      size: 26,
                      color: _fileBase64.isEmpty
                          ? HelmPalette.navySite
                          : const Color(0xFF059669)),
                  const SizedBox(height: 8),
                  Text(
                    _fileBase64.isEmpty
                        ? 'Touchez pour choisir le template EduMaster (.xlsx)'
                        : _fileName,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _fileBase64.isEmpty
                          ? HelmPalette.graphite700
                          : const Color(0xFF047857),
                    ),
                  ),
                  if (_fileBase64.isEmpty) ...<Widget>[
                    const SizedBox(height: 3),
                    Text(
                      'Template EduMaster téléchargé depuis $_educMasterHost',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                  if (_fileBase64.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 3),
                    Text(
                      '${(_fileSize / 1024).toStringAsFixed(0)} Ko — fichier original, '
                      'utilisé tel quel pour le remplissage',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Changer de fichier',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: _busy ? 'Analyse du template…' : 'Analyser le template',
          icon: _busy ? null : Icons.manage_search,
          onPressed: (_clsId.isEmpty || _fileBase64.isEmpty || _busy)
              ? null
              : _analyze,
        ),
        if (!_busy) ..._templateRulesCard(),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: CenterLoader(),
          ),
      ],
    );
  }

  List<Widget> _templateRulesCard() {
    return <Widget>[
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.info_outline, size: 14, color: Color(0xFF1D4ED8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Téléchargez le template depuis $_educMasterHost (il '
                    'contient déjà les élèves et leurs matricules), puis '
                    'uploadez-le ici. Le système vérifie la liste des élèves '
                    'de la classe : les différences de noms ne bloquent '
                    'JAMAIS, vous tranchez élève par élève.',
                    style: const TextStyle(
                        fontSize: 10, color: Color(0xFF1E40AF), height: 1.45),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.rule_outlined, size: 14, color: HelmPalette.graphite500),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Le fichier EduMaster n\'est jamais modifié : c\'est lui qui '
                    'est rempli et retéléchargé (ordre des élèves identique). '
                    '« Ignorer ce nom » ne supprime rien — la ligne reste avec '
                    'des notes vides. Les matricules EduMaster validés sont '
                    'enregistrés dans notre base.',
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500, height: 1.45),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  // ── Étape 2 : validation des élèves ──
  Widget _validationStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _StatsCard(
          validated: _validatedCount,
          corrections: _correctionsCount,
          ignored: _ignoredCount,
          total: _matches.length,
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.info_outline, size: 14, color: Color(0xFF1D4ED8)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ordre EduMaster conservé. Pour chaque nom : validez la '
                  'correspondance, corrigez notre base si EduMaster est bien '
                  'écrit, ou ignorez (notes vides, nom conservé dans le fichier).',
                  style: TextStyle(
                      fontSize: 10, color: Color(0xFF1E40AF), height: 1.45),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ...List<Widget>.generate(_matches.length, (int i) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _StudentMatchCard(
              match: _matches[i],
              decision: _decisions[_matches[i].key],
              ourStudents: _ourStudents,
              index: i,
              namesDiffer: _namesDiffer(_matches[i]),
              onDecision: (_RowDecision d) =>
                  setState(() => _decisions[_matches[i].key] = d),
            ),
          );
        }),
        const SizedBox(height: 4),
        GradientButton(
          label: _busy
              ? 'Remplissage du template…'
              : 'Remplir le template ($_validatedCount élève${_validatedCount > 1 ? 's' : ''} validé${_validatedCount > 1 ? 's' : ''})',
          icon: _busy ? null : Icons.task_alt,
          onPressed: (_busy || _validatedCount == 0) ? null : _fill,
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: CenterLoader(),
          ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: _busy ? null : _resetAll,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.arrow_back, size: 14, color: HelmPalette.graphite500),
                SizedBox(width: 6),
                Text('Revenir au choix du fichier',
                    style: TextStyle(
                        fontSize: 12, color: HelmPalette.graphite500)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── Étape 3 : téléchargement ──
  Widget _downloadStep() {
    final _FillSummary? s = _summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFA7F3D0)),
          ),
          child: Column(
            children: <Widget>[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[Color(0xFFECFDF5), Color(0xFFF0FDFA)],
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD1FAE5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.task_alt,
                          size: 20, color: Color(0xFF059669)),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Template EduMaster rempli',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Fichier original — ordre EduMaster conservé',
                            style: TextStyle(
                                fontSize: 10, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: <Widget>[
                    _SummaryRow(
                        label: 'Élèves remplis (notes écrites)',
                        value: s?.filledStudents ?? _validatedCount),
                    _SummaryRow(
                        label: 'Noms ignorés (notes vides, lignes conservées)',
                        value: s?.ignoredStudents ?? _ignoredCount),
                    _SummaryRow(
                        label: 'Noms corrigés dans notre base',
                        value: s?.nameCorrectionsApplied ?? _correctionsCount),
                    _SummaryRow(
                        label: 'Matricules EduMaster enregistrés',
                        value: s?.educmasterMatriculesUpdated ?? _validatedCount,
                        divider: false),
                    if (s != null && s.correctionsDetail.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Corrections appliquées à notre base :',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...List<Widget>.generate(
                        s.correctionsDetail.length > 6 ? 6 : s.correctionsDetail.length,
                        (int i) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            children: <Widget>[
                              const Icon(Icons.drive_file_rename_outline,
                                  size: 13, color: Color(0xFFB45309)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${s.correctionsDetail[i].ancienNom}  →  '
                                  '${s.correctionsDetail[i].nouveauNom}',
                                  style: const TextStyle(
                                      fontSize: 10,
                                      color: HelmPalette.graphite500),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (s.correctionsDetail.length > 6)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '+ ${s.correctionsDetail.length - 6} autre(s)…',
                              style: const TextStyle(
                                  fontSize: 10, color: HelmPalette.graphite500),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: 'Partager le fichier rempli',
          icon: Icons.share_outlined,
          onPressed: _shareFilled,
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Fichier : $_fillFileName — envoyez-le via WhatsApp / e-mail puis '
            'importez-le dans Edu Master (ordre et noms EduMaster identiques).',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500, height: 1.4),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: _resetAll,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.refresh, size: 15, color: HelmPalette.navySite),
                SizedBox(width: 6),
                Text('Refaire un import',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navySite)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets privés
// ═══════════════════════════════════════════════════════════════════════════

/// Indicateur d'étapes (miroir web : 1. Template / 2. Validation / 3. Téléch.).
class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.step});

  final _TplStep step;

  @override
  Widget build(BuildContext context) {
    final int current = switch (step) {
      _TplStep.upload => 1,
      _TplStep.validation => 2,
      _TplStep.download => 3,
    };
    const List<String> labels = <String>[
      'Template',
      'Validation des élèves',
      'Téléchargement',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: List<Widget>.generate(labels.length, (int i) {
          final int n = i + 1;
          final bool done = n < current;
          final bool active = n == current;
          return Expanded(
            child: Row(
              children: <Widget>[
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active
                        ? HelmPalette.navySite
                        : done
                            ? const Color(0xFF059669)
                            : Colors.white,
                    border: Border.all(
                      color: active
                          ? HelmPalette.navySite
                          : done
                              ? const Color(0xFF059669)
                              : HelmPalette.borderLight,
                      width: 1.6,
                    ),
                  ),
                  child: Center(
                    child: done
                        ? const Icon(Icons.check, size: 13, color: Colors.white)
                        : Text(
                            '$n',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: active ? Colors.white : HelmPalette.graphite500,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      color: active
                          ? HelmPalette.navySite
                          : done
                              ? const Color(0xFF047857)
                              : HelmPalette.graphite500,
                    ),
                  ),
                ),
                if (i < labels.length - 1)
                  Container(
                    width: 14,
                    height: 1.6,
                    margin: const EdgeInsets.only(right: 6),
                    color: done ? const Color(0xFF059669) : HelmPalette.borderLight,
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

/// Compteurs de l'étape validation (miroir des compteurs web).
class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.validated,
    required this.corrections,
    required this.ignored,
    required this.total,
  });

  final int validated;
  final int corrections;
  final int ignored;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: <Widget>[
          _chip('$validated', 'Validés', const Color(0xFF047857), const Color(0xFFECFDF5)),
          _chip('$corrections', 'Corrections', const Color(0xFFB45309), const Color(0xFFFFFBEB)),
          _chip('$ignored', 'Ignorés', const Color(0xFFB91C1C), const Color(0xFFFEF2F2)),
          _chip('$total', 'Total', HelmPalette.navySite, const Color(0xFFEFF6FF)),
        ],
      ),
    );
  }

  Widget _chip(String value, String label, Color fg, Color bg) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w800, color: fg)),
            Text(label,
                style: TextStyle(fontSize: 8.5, color: fg.withValues(alpha: 0.85))),
          ],
        ),
      ),
    );
  }
}

/// Carte d'arbitrage d'un élève du template (miroir de la ligne web).
class _StudentMatchCard extends StatelessWidget {
  const _StudentMatchCard({
    required this.match,
    required this.decision,
    required this.ourStudents,
    required this.index,
    required this.namesDiffer,
    required this.onDecision,
  });

  final _TplMatchResult match;
  final _RowDecision? decision;
  final List<_TplOurStudent> ourStudents;
  final int index;
  final bool namesDiffer;
  final ValueChanged<_RowDecision> onDecision;

  @override
  Widget build(BuildContext context) {
    final _TplExcelStudent e = match.excel;
    final _RowDecision d = decision ?? _RowDecision.ignore();
    final bool matched = d.action == 'match' && (d.ourId ?? '').isNotEmpty;
    _TplOurStudent? chosen;
    if (matched) {
      for (final _TplOurStudent s in ourStudents) {
        if (s.id == d.ourId) {
          chosen = s;
          break;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: matched
              ? const Color(0xFFA7F3D0)
              : (decision?.action == 'ignore'
                  ? const Color(0xFFFECACA)
                  : const Color(0xFFE2E8F0)),
          width: matched ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 22,
                height: 22,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: HelmPalette.navySite.withValues(alpha: 0.08),
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${e.nom} ${e.prenoms}'.trim(),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      <String>[
                        if (e.matricule.isNotEmpty) 'Mat. ${e.matricule}',
                        if (e.sheetName.isNotEmpty)
                          '${e.sheetName} · ligne ${e.row}',
                      ].join('  ·  '),
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              _ConfidenceBadge(
                  confidence: match.confidence, reason: match.reason),
            ],
          ),
          if (!matched && match.our == null) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.help_outline,
                    size: 13, color: Color(0xFFB45309)),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Aucun élève de notre base ne correspond — associez-le '
                    'manuellement ou ignorez ce nom.',
                    style: TextStyle(
                        fontSize: 9.5, color: Color(0xFF92400E), height: 1.35),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          _StudentPicker(
            value: matched ? d.ourId : null,
            ourStudents: ourStudents,
            onChanged: (String? ourId) {
              if (ourId == null || ourId.isEmpty) {
                onDecision(_RowDecision.ignore());
              } else {
                onDecision(_RowDecision.match(ourId));
              }
            },
          ),
          if (matched && namesDiffer) ...<Widget>[
            const SizedBox(height: 8),
            _NameDiffQuestion(
              excelName: '${e.nom} ${e.prenoms}'.trim(),
              ourName: chosen != null
                  ? '${chosen.lastName} ${chosen.firstName}'.trim()
                  : '',
              choice: d.nameChoice,
              onChoice: (String c) =>
                  onDecision(_RowDecision.match(d.ourId!)..nameChoice = c),
            ),
          ],
        ],
      ),
    );
  }
}

/// Menu « associer à un élève de notre base » (+ option ignorer).
class _StudentPicker extends StatelessWidget {
  const _StudentPicker({
    required this.value,
    required this.ourStudents,
    required this.onChanged,
  });

  final String? value;
  final List<_TplOurStudent> ourStudents;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          icon: const Icon(Icons.expand_more,
              size: 18, color: HelmPalette.graphite500),
          hint: const Text(
            '— Ignorer ce nom (notes vides) —',
            style: TextStyle(fontSize: 11.5, color: Color(0xFFB91C1C)),
            overflow: TextOverflow.ellipsis,
          ),
          items: <DropdownMenuItem<String>>[
            DropdownMenuItem<String>(
              value: '',
              child: Row(
                children: <Widget>[
                  const Icon(Icons.block, size: 14, color: Color(0xFFB91C1C)),
                  const SizedBox(width: 7),
                  const Text(
                    'Ignorer ce nom (notes vides)',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFFB91C1C)),
                  ),
                ],
              ),
            ),
            ...ourStudents.map((_TplOurStudent s) {
              return DropdownMenuItem<String>(
                value: s.id,
                child: Text(
                  s.matricule.isNotEmpty
                      ? '${s.fullName}  (mat. ${s.matricule})'
                      : s.fullName,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: HelmPalette.graphite700),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
          ],
          onChanged: (String? v) {
            if (v == null) return;
            onChanged(v.isEmpty ? null : v);
          },
        ),
      ),
    );
  }
}

/// Question « Le nom est-il bien écrit côté EduMaster ? » (miroir web).
class _NameDiffQuestion extends StatelessWidget {
  const _NameDiffQuestion({
    required this.excelName,
    required this.ourName,
    required this.choice,
    required this.onChoice,
  });

  final String excelName;
  final String ourName;
  final String? choice;
  final ValueChanged<String> onChoice;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.compare_arrows, size: 14, color: Color(0xFFB45309)),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Noms différents — le nom est-il bien écrit côté EduMaster ?',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Text(
              'EduMaster : « $excelName »  ·  Notre base : « $ourName »',
              style: const TextStyle(
                  fontSize: 9.5, color: Color(0xFF92400E), height: 1.3),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _choiceButton(
                  label: 'Oui — corriger notre base',
                  selected: choice == 'educmaster_correct',
                  onTap: () => onChoice('educmaster_correct'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _choiceButton(
                  label: 'Non — conserver tel quel',
                  selected: choice == 'keep_as_is',
                  onTap: () => onChoice('keep_as_is'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _choiceButton({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? const Color(0xFFB45309) : Colors.white,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected ? const Color(0xFFB45309) : const Color(0xFFFDE68A),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              height: 1.25,
              color: selected ? Colors.white : const Color(0xFF92400E),
            ),
          ),
        ),
      ),
    );
  }
}

/// Badge de confiance (miroir web : exact / fort / probable / faible / aucun).
class _ConfidenceBadge extends StatelessWidget {
  const _ConfidenceBadge({required this.confidence, required this.reason});

  final double confidence;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color fg;
    final Color bg;
    if (confidence >= 0.95) {
      label = 'Match exact';
      fg = const Color(0xFF047857);
      bg = const Color(0xFFECFDF5);
    } else if (confidence >= 0.85) {
      label = 'Match fort';
      fg = const Color(0xFF047857);
      bg = const Color(0xFFECFDF5);
    } else if (confidence >= 0.7) {
      label = 'Match probable';
      fg = const Color(0xFFB45309);
      bg = const Color(0xFFFFFBEB);
    } else if (confidence >= 0.6) {
      label = 'Match faible';
      fg = const Color(0xFFB45309);
      bg = const Color(0xFFFFFBEB);
    } else {
      label = 'Aucun match';
      fg = const Color(0xFFB91C1C);
      bg = const Color(0xFFFEF2F2);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

/// Ligne du récapitulatif final.
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.divider = true,
  });

  final String label;
  final int value;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500),
              ),
            ),
            Text(
              '$value',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.navy900,
              ),
            ),
          ],
        ),
        if (divider)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 7),
            child: Divider(height: 1, color: Color(0xFFE2E8F0)),
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — endpoints template EduMaster (identiques au web).
// JSON + base64 (PAS de multipart), binaire pour le remplissage.
// ═══════════════════════════════════════════════════════════════════════════

class _TplRepository {
  _TplRepository(this._dio);

  final Dio _dio;

  static const Duration _send = Duration(seconds: 120);
  static const Duration _recv = Duration(seconds: 180);

  // POST /exams/educ-master/parse — analyse du template uploadé.
  Future<Map<String, dynamic>> parse({
    required String fileBase64,
    required String fileName,
    required String classId,
    required String academicYearId,
  }) async {
    final Response<dynamic> res = await _dio.post<dynamic>(
      '/exams/educ-master/parse',
      data: <String, dynamic>{
        'fileBase64': fileBase64,
        'fileName': fileName,
        'classId': classId,
        'academicYearId': academicYearId,
      },
      options: Options(
        sendTimeout: _send,
        receiveTimeout: _recv,
        // ⭐ Ne JAMAIS mettre ce POST en file hors-ligne (payload volumineux,
        //    résultat immédiat — un replay différée n'aurait aucun sens).
        extra: <String, dynamic>{'noOutbox': true},
      ),
    );
    return (res.data as Map<String, dynamic>?) ?? const <String, dynamic>{};
  }

  // POST /exams/educ-master/match — comparaison indulgente avec notre base.
  Future<Map<String, dynamic>> match({
    required String classId,
    required String academicYearId,
    required List<dynamic> excelStudents,
  }) async {
    final Response<dynamic> res = await _dio.post<dynamic>(
      '/exams/educ-master/match',
      data: <String, dynamic>{
        'classId': classId,
        'academicYearId': academicYearId,
        'excelStudents': excelStudents,
      },
      options: Options(
        sendTimeout: _send,
        receiveTimeout: _recv,
        extra: <String, dynamic>{'noOutbox': true},
      ),
    );
    return (res.data as Map<String, dynamic>?) ?? const <String, dynamic>{};
  }

  // POST /exams/educ-master/fill — remplissage du fichier ORIGINAL (binaire).
  Future<(Uint8List, Map<String, String>)> fill({
    required String fileBase64,
    required String fileName,
    required String classId,
    required String academicYearId,
    required String periodId,
    required String level,
    required Map<String, String> studentMapping,
    required List<Map<String, dynamic>> rowMapping,
    required List<Map<String, dynamic>> nameCorrections,
  }) async {
    final Response<List<int>> res = await _dio.post<List<int>>(
      '/exams/educ-master/fill',
      data: <String, dynamic>{
        'fileBase64': fileBase64,
        'fileName': fileName,
        'classId': classId,
        'academicYearId': academicYearId,
        'periodId': periodId,
        'level': level,
        'studentMapping': studentMapping,
        'rowMapping': rowMapping,
        'nameCorrections': nameCorrections,
      },
      options: Options(
        responseType: ResponseType.bytes,
        sendTimeout: _send,
        receiveTimeout: _recv,
        // ⭐ Le fill CORRIGE la base (noms + matricules) → jamais rejoué
        //    silencieusement hors ligne.
        extra: <String, dynamic>{'noOutbox': true},
      ),
    );
    final List<int>? data = res.data;
    if (data == null || data.isEmpty) {
      throw StateError('Réponse vide du serveur.');
    }
    final Map<String, String> headers = <String, String>{};
    res.headers.map.forEach((String k, List<String> v) {
      if (v.isNotEmpty) headers[k.toLowerCase()] = v.first;
    });
    return (Uint8List.fromList(data), headers);
  }

  // ── Messages d'erreur lisibles (miroir de l'unwrapping blob web) ──
  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      dynamic payload = data;
      if (data is Uint8List || data is List<int>) {
        try {
          payload = jsonDecode(utf8.decode(data as List<int>));
        } catch (_) {/* pas du JSON */}
      }
      if (payload is Map) {
        final dynamic msg = payload['message'] ?? payload['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      final int? status = e.response?.statusCode;
      if (status != null && status >= 400) {
        return 'Erreur serveur ($status) — vérifiez le fichier puis réessayez.';
      }
      return 'Erreur réseau — vérifiez la connexion puis réessayez.';
    }
    if (e is StateError) return e.message;
    return 'Une erreur inattendue est survenue.';
  }
}

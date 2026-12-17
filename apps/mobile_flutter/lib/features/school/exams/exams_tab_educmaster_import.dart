import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';
import 'exams_tab_educmaster_template.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Importation Educmaster » (après « Bulletins »).
// Réplique 1:1 de l'onglet web EducMasterNotesExport (web-app) — les DEUX
// clients consomment les MÊMES endpoints backend NestJS → fichiers Excel
// 100 % identiques web / mobile.
//
// L'interface s'adapte au niveau scolaire sélectionné :
//   • MATERNELLE — informations des classes maternelles (import des notes
//     non applicable : système qualitatif TS/S/PS).
//   • PRIMAIRE — cartes des classes ; au clic, une modale demande le type
//     d'évaluation (formative = évaluation mensuelle 1 du 1er trimestre ;
//     sommative 1/2/3 = évaluations certificatives des trimestres 1/2/3) puis
//     génère « note-evaluation-<type>-<classe>.xlsx » (feuille « Notes -
//     <classe> » : Note obtenue = CM, Note perfectionnement = CP).
//   • SECONDAIRE — sélecteur de trimestre (T1/T2/T3) + cartes des classes ;
//     au clic, génère « notes-<trimestre>-<classe>.xlsx » : une feuille par
//     matière (Matricule | Nom | Prénoms | Moy. interro | Devoir 1 | Devoir 2)
//     + feuille Conduite, exactement comme le template officiel et comme
//     l'onglet Bulletin (moyennes INT1+INT2 / DS1 / DS2 / conduite ledger).
//
// Endpoints (identiques au web via le proxy BFF) :
//   • GET /exams/educ-master/notes-export/secondaire?academicYearId=&classId=&periodId=
//   • GET /exams/educ-master/notes-export/primaire?academicYearId=&classId=&kind=
//   • GET /school-levels, GET /classes (paginé), GET /settings/academic-years/:id/periods
// ═══════════════════════════════════════════════════════════════════════════

class ExamsEducmasterImportTab extends ConsumerStatefulWidget {
  const ExamsEducmasterImportTab({super.key});

  @override
  ConsumerState<ExamsEducmasterImportTab> createState() =>
      _ExamsEducmasterImportTabState();
}

class _ExamsEducmasterImportTabState
    extends ConsumerState<ExamsEducmasterImportTab> {
  _EduNotesRepository? _repo;

  /// ⭐ FIX 2026-12-15 — loaders ÉPROUVÉS du module (niveaux/classes/
  ///    trimestres, pagination parallèle, erreurs non avalées) — voir _load.
  ExamsRepository? _examsRepo;

  bool _loading = true;
  String? _error;
  String _yearId = '';

  List<_EduLevelOption> _levels = const <_EduLevelOption>[];
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _periodId;

  /// Niveau affiché : MATERNELLE / PRIMAIRE / SECONDAIRE (adaptatif, comme le web).
  String _selectedLevel = '';

  String _busyClassId = '';
  String? _lastExport;

  /// ⭐ FIX (EXAMS-A) — erreur de génération directe affichée dans un
  /// panneau persistant (message EXACT du serveur) au lieu d'un simple toast.
  String? _exportError;

  /// Mode du flux (miroir de la page web educmaster-import) :
  ///  • 'template' (DÉFAUT, recommandé) — remplissage du template EduMaster
  ///    téléchargé (élèves + matricules déjà présents), avec validation des
  ///    noms et arbitrage par élève ;
  ///  • 'direct' (avancé) — génération directe des fichiers depuis la
  ///    plateforme (ancien flux, conservé).
  String _mode = 'template';

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  /// ⭐ Niveau = portée du module (ÉTAPE 1) — miroir web educmaster-import :
  ///    « l'interface s'adapte au niveau sélectionné ». Les miroirs EN
  ///    (Nursery/Primary) suivent leur niveau FR source.
  String _levelCodeFromScope(ExamScope? scope, List<_EduLevelOption> levels) {
    if (scope == null) return _defaultLevelCode(levels);
    switch (scope.levelCode.toUpperCase()) {
      case 'MATERNELLE':
      case 'NURSERY':
        return 'MATERNELLE';
      case 'PRIMAIRE':
      case 'PRIMARY':
        return 'PRIMAIRE';
      case 'SECONDAIRE':
        return 'SECONDAIRE';
      default:
        return _defaultLevelCode(levels);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      String year = examsAcademicYearId(ref) ?? '';
      if (year.isEmpty) {
        year = await _ensureRepo().activeYearId() ?? '';
      }
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error =
              'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _yearId = year;
      // ⭐ FIX « onglet EducMaster gris / sans données » (retour promoteur
      //    2026-12-15) — l'ANCIEN chargement passait par un dépôt LOCAL
      //    (_EduNotesRepository) dont _getRaw AVALAIT toutes les erreurs
      //    (return null) avec une pagination SÉQUENTIELLE jusqu'à 25 pages :
      //    la moindre 403/404/ralentissement réseau laissait l'onglet GRIS
      //    sans aucune donnée ni message. Désormais les MÊMES loaders éprouvés
      //    que les autres onglets du module (ExamsRepository — pagination
      //    parallèle, timeouts bornés) alimentent niveaux / classes /
      //    trimestres ; l'erreur réseau sort et s'affiche (panneau + bouton
      //    réessayer) au lieu d'un écran vide.
      final ExamsRepository repo =
          _examsRepo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      // ⭐ 2026-12-16 (PARITÉ WEB) — schoolLevelId explicite (comptes
      //    restreints multi-niveaux : sinon 400 avalée → faux vide).
      final ExamScope? scope = examScopeOf(ref);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        repo.schoolLevels(),
        repo.classes(year, schoolLevelId: scope?.levelId),
        repo.periods(year),
      ]).timeout(const Duration(seconds: 60));
      if (!mounted) return;
      final List<Map<String, dynamic>> levelRows =
          (res[0] as List<Map<String, dynamic>>?) ?? const <Map<String, dynamic>>[];
      final List<Map<String, dynamic>> classes =
          (res[1] as List<Map<String, dynamic>>?) ?? const <Map<String, dynamic>>[];
      final List<ExamPeriod> periods =
          (res[2] as List<ExamPeriod>?) ?? const <ExamPeriod>[];
      final List<_EduLevelOption> levels = levelRows
          .map(_EduLevelOption.fromJson)
          .whereType<_EduLevelOption>()
          .toList();
      // ⭐ Niveau imposé par la portée du module (ÉTAPE 1) + classes
      //    isolées niveau + piste (miroir filterClassesForLevel web).
      //    (2026-12-16 — réutilise `scope` déjà déclaré ligne 147 : la
      //    seconde déclaration cassait la compilation release.)
      final List<Map<String, dynamic>> levelClasses = scope != null && scope.levelId.isNotEmpty
          ? filterClassesForLevel(classes, scope.levelId, scope.language)
          : classes;
      sortClassesPedagogically(levelClasses, isEN: scope?.isEN ?? false);
      setState(() {
        _levels = levels;
        _classes = levelClasses;
        _periods = periods;
        if (_periodId == null && _periods.isNotEmpty) {
          _periodId = _periods.first.id;
        }
        _selectedLevel = _levelCodeFromScope(scope, levels);
        _loading = false;
        if (levels.isEmpty && classes.isEmpty) {
          _error =
              'Impossible de charger les données — vérifiez la connexion puis réessayez.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  _EduNotesRepository _ensureRepo() {
    _repo ??= _EduNotesRepository(ref.read(apiClientProvider).dio);
    return _repo!;
  }

  String _defaultLevelCode(List<_EduLevelOption> levels) {
    const List<String> order = <String>['MATERNELLE', 'PRIMAIRE', 'SECONDAIRE'];
    for (final String code in order) {
      for (final _EduLevelOption l in levels) {
        if (l.code.toUpperCase() == code) return code;
      }
    }
    return levels.isNotEmpty ? levels.first.code.toUpperCase() : 'PRIMAIRE';
  }

  // ── Classes du niveau sélectionné (adaptation par niveau, comme le web) ──
  List<Map<String, dynamic>> get _filteredClasses {
    if (_selectedLevel.isEmpty) return _classes;
    final String target = _selectedLevel.toUpperCase();
    // Id du niveau sélectionné (source /school-levels) — les classes peuvent
    // porter schoolLevelId (plat), schoolLevel.id (imbriqué) ou uniquement
    // schoolLevel.code : on matche TOUTES les formes (miroir web
    // filterClassesForLevel qui accepte les deux premières).
    String? selectedLevelId;
    for (final _EduLevelOption l in _levels) {
      if (l.code.toUpperCase() == target) {
        selectedLevelId = l.id;
        break;
      }
    }
    final List<Map<String, dynamic>> strict = _classes.where((Map<String, dynamic> c) {
      final dynamic lvl = c['schoolLevel'];
      final String code = (lvl is Map
              ? '${(lvl as Map)['code'] ?? ''}'
              : '${c['schoolLevelCode'] ?? ''}')
          .toUpperCase();
      final String lvlId = (lvl is Map
              ? '${(lvl as Map)['id'] ?? ''}'
              : '${c['schoolLevelId'] ?? ''}');
      if (code == target) return true;
      return selectedLevelId != null &&
          selectedLevelId.isNotEmpty &&
          lvlId == selectedLevelId;
    }).toList();
    if (strict.isNotEmpty) return strict;
    // ⭐ FIX « onglet gris / aucune classe » (retour promoteur 2026-12-15) :
    //    _classes vient DÉJÀ de filterClassesForLevel (niveau + piste du
    //    module). Si la forme du payload schoolLevel ne matche aucune des
    //    formes attendues (code/id), on AFFICHE QUAND MÊME les classes du
    //    module au lieu d'un espace vide — l'école voit ses données comme
    //    sur le web.
    return _classes;
  }

  void _toast(String message, {bool ok = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
  }

  String get _nowStamp {
    final DateTime now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(now.day)}/${two(now.month)}/${now.year} ${two(now.hour)}:${two(now.minute)}';
  }

  // ── Export SECONDAIRE : une classe + un trimestre ──
  Future<void> _exportSecondaire(Map<String, dynamic> cls) async {
    final String classId = '${cls['id']}';
    final String className = '${cls['name'] ?? 'Classe'}';
    final String? periodId = _periodId;
    if (_yearId.isEmpty) {
      _toast('Veuillez sélectionner une année scolaire', ok: false);
      return;
    }
    if (periodId == null || periodId.isEmpty) {
      _toast('Veuillez sélectionner un trimestre', ok: false);
      return;
    }
    setState(() => _busyClassId = classId);
    await ExportService.runWithLoader(
        context, 'Génération du fichier Excel…', 'Fichier enregistré dans Téléchargements.', () async {
      final (Uint8List, String)? res = await _ensureRepo().exportSecondaire(
        academicYearId: _yearId,
        classId: classId,
        periodId: periodId,
        fallbackFilename:
            'notes-trimestre-${_slug(className)}.xlsx',
      );
      if (res == null) {
        // ⭐ FIX (EXAMS-A) — message EXACT du serveur (panneau + toast).
        final String serverMsg =
            _ensureRepo().lastError ?? 'Échec de la génération.';
        if (mounted) setState(() => _exportError = '$className : $serverMsg');
        _toast(serverMsg, ok: false);
        return false;
      }
      if (!mounted) return false;
      setState(() {
        _lastExport = '$className — $_nowStamp';
        _exportError = null; // succès → purge du panneau d'erreur
      });
      _toast('Fichier généré : ${res.$2}');
      return ExportService.shareBytes(
        bytes: res.$1,
        fileName: res.$2,
        text: 'Importation Educmaster — notes $className',
      );
    });
    if (!mounted) return;
    setState(() => _busyClassId = '');
  }

  // ── Export PRIMAIRE : une classe + un type d'évaluation ──
  Future<void> _exportPrimaire(
      Map<String, dynamic> cls, _PrimaireKind kind) async {
    final String classId = '${cls['id']}';
    final String className = '${cls['name'] ?? 'Classe'}';
    if (_yearId.isEmpty) {
      _toast('Veuillez sélectionner une année scolaire', ok: false);
      return;
    }
    setState(() => _busyClassId = classId);
    await ExportService.runWithLoader(
        context, 'Génération du fichier Excel…', 'Fichier enregistré dans Téléchargements.', () async {
      final (Uint8List, String)? res = await _ensureRepo().exportPrimaire(
        academicYearId: _yearId,
        classId: classId,
        kind: kind.apiValue,
        fallbackFilename:
            'note-evaluation-${kind.apiValue}-${_slug(className)}.xlsx',
      );
      if (res == null) {
        // ⭐ FIX (EXAMS-A) — message EXACT du serveur (panneau + toast).
        final String serverMsg =
            _ensureRepo().lastError ??
                'Échec de la génération — vérifiez que l\'évaluation '
                    '${kind.label} est validée pour cette classe.';
        if (mounted) setState(() => _exportError = '$className : $serverMsg');
        _toast(serverMsg, ok: false);
        return false;
      }
      if (!mounted) return false;
      setState(() {
        _lastExport = '$className · ${kind.label} — $_nowStamp';
        _exportError = null; // succès → purge du panneau d'erreur
      });
      _toast('Fichier généré : ${res.$2}');
      return ExportService.shareBytes(
        bytes: res.$1,
        fileName: res.$2,
        text: 'Importation Educmaster — notes $className (${kind.label})',
      );
    });
    if (!mounted) return;
    setState(() => _busyClassId = '');
  }

  /// « Générer les 4 fichiers » d'une classe primaire (les 3 trimestres +
  /// la formative), l'un après l'autre.
  Future<void> _exportPrimaireAll(Map<String, dynamic> cls) async {
    for (final _PrimaireKind kind in _PrimaireKind.values) {
      await _exportPrimaire(cls, kind);
    }
  }

  /// Modale primaire : choix de l'évaluation (réplique de la Dialog web).
  Future<void> _openPrimaireModal(Map<String, dynamic> cls) async {
    final String className = '${cls['name'] ?? 'Classe'}';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) {
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.86,
            ),
            child: SingleChildScrollView(
              child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.grid_on_outlined,
                        size: 18, color: HelmPalette.emeraldDeep),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Importation Educmaster — $className',
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sélectionnez l\'évaluation dont les notes (CM / CP) doivent '
                  'être exportées.',
                  style: TextStyle(
                      fontSize: 11, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                ..._PrimaireKind.values.map((_PrimaireKind kind) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            _exportPrimaire(cls, kind);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: HelmPalette.borderLight),
                            ),
                            child: Row(
                              children: <Widget>[
                                const Icon(Icons.download_outlined,
                                    size: 16, color: HelmPalette.emeraldDeep),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        kind.label,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: HelmPalette.graphite700),
                                      ),
                                      Text(
                                        kind.equivalence,
                                        style: const TextStyle(
                                            fontSize: 10,
                                            color: HelmPalette.graphite500),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )),
                const SizedBox(height: 2),
                Material(
                  color: HelmPalette.emeraldDeep,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      _exportPrimaireAll(cls);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      alignment: Alignment.center,
                      child: const Text(
                        'Générer les 4 fichiers (les 3 trimestres + formative)',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Format exact du template officiel — feuille « Notes - $className », '
                  'Note obtenue (CM) et Note perfectionnement (CP) par matière.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
              ),
            ),
          ),
        );
      },
    );
  }

  static String _slug(String name) {
    final String accents =
        'àáâãäçèéêëìíîïñòóôõöùúûüýÿÀÁÂÃÄÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝ';
    final String plain =
        'aaaaaceeeeiiiinooooouuuuyyAAAAACEEEEIIIINOOOOOUUUUY';
    final StringBuffer out = StringBuffer();
    for (final int rune in name.runes) {
      final String ch = String.fromCharCode(rune);
      final int idx = accents.indexOf(ch);
      out.write(idx >= 0 ? plain[idx] : ch);
    }
    return out
        .toString()
        .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }

  // ════════════════════════════════════════════════════════════════════════
  // UI
  // ════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      // ⭐ FIX « page grise et blanche » : chargement explicite (spinner +
      //    libellé), miroir des autres onglets du module.
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 24),
        children: <Widget>[
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 14),
          const Center(
            child: Text(
              'Chargement de l\u2019importation Educ Master…',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(height: 20),
          const ShimmerBox(width: double.infinity, height: 84, radius: 14),
          const SizedBox(height: 12),
          for (int i = 0; i < 3; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: ShimmerBox(width: double.infinity, height: 76, radius: 14),
            ),
        ],
      );
    }
    if (_error != null && _levels.isEmpty && _classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── En-tête (réplique du header web) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 20),
            child: _HeaderCard(lastExport: _lastExport),
          ),
          const SizedBox(height: 10),

          // ⭐ FIX (EXAMS-A) — panneau d'erreur persistant : message EXACT du
          //    serveur pour toute génération directe échouée (au lieu d'un
          //    toast éphémère générique). Se ferme au bouton ou au succès.
          if (_exportError != null) ...<Widget>[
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
                      _exportError!,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF991B1B), height: 1.4),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _exportError = null),
                    child: const Icon(Icons.close, size: 15, color: Color(0xFFB91C1C)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          // ── Bascule de mode (miroir de la page web educmaster-import) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 30),
            child: _ModeSwitch(
              mode: _mode,
              onChanged: (String m) => setState(() => _mode = m),
            ),
          ),
          const SizedBox(height: 8),

          // ── Sélecteur de niveau (l'interface s'adapte au niveau) ──
          if (_levels.isNotEmpty)
            FadeSlideIn(
              delay: const Duration(milliseconds: 40),
              child: FilterRow(
                label: 'Niveau',
                options: _levels,
                selectedId: _selectedLevel,
                idOf: (dynamic l) => (l as _EduLevelOption).code.toUpperCase(),
                labelOf: (dynamic l) => (l as _EduLevelOption).label,
                onSelect: (String id) => setState(() => _selectedLevel = id),
              ),
            ),
          const SizedBox(height: 8),

          // ── Contenu selon le mode ──
          if (_mode == 'template')
            ..._templateSection()
          else ...<Widget>[
            if (_isMaternelleView) ..._maternelleSection(),
            if (_isPrimaireView) ..._primaireSection(),
            if (_isSecondaireView) ..._secondaireSection(),
          ],

          const SizedBox(height: 12),

          // ── Rappel matricules EduMaster (comme le web) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 140),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Icon(Icons.info_outline,
                      size: 16, color: HelmPalette.graphite500),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'La colonne « Matricule » des fichiers contient le numéro '
                      'EduMaster de chaque élève (saisi lors de l\'inscription). '
                      'Les élèves sans numéro figurent avec un matricule vide — '
                      'complétez-le dans le module Élèves avant l\'import côté '
                      'Educ Master.',
                      style: TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool get _isMaternelleView => _selectedLevel == 'MATERNELLE';
  bool get _isPrimaireView => _selectedLevel == 'PRIMAIRE';
  bool get _isSecondaireView => _selectedLevel == 'SECONDAIRE';

  // ── Mode TEMPLATE (défaut) : remplissage du fichier EduMaster téléchargé,
  //    validation des élèves + arbitrage des noms, ordre EduMaster conservé. ──
  List<Widget> _templateSection() {
    // Miroir web : l'importation Educ Master n'existe pas pour la maternelle.
    if (_isMaternelleView) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFDE68A)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const <Widget>[
              Icon(Icons.info_outline, size: 16, color: Color(0xFFB45309)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Importation Educmaster non disponible pour la maternelle : '
                  'Educ Master n\'importe pas de notes chiffrées à ce niveau '
                  '(évaluations qualitatives TS / S / PS). Basculez sur les '
                  'niveaux primaire ou secondaire.',
                  style: TextStyle(
                      fontSize: 10.5, color: Color(0xFF92400E), height: 1.45),
                ),
              ),
            ],
          ),
        ),
      ];
    }
    if (_yearId.isEmpty) {
      return const <Widget>[
        EmptyState(
          message:
              'Sélectionnez une année scolaire pour utiliser ce flux.',
          icon: Icons.event_note_outlined,
        ),
      ];
    }
    // Le niveau sélectionné filtre les classes proposées ; le flux reçoit
    // déjà la liste filtrée + les trimestres du parent.
    return <Widget>[
      ExamsEducmasterTemplateFlow(
        key: ValueKey<String>('tpl-$_selectedLevel-$_yearId'),
        yearId: _yearId,
        level: _selectedLevel.isEmpty ? 'PRIMAIRE' : _selectedLevel,
        classes: _filteredClasses,
        periods: _periods,
        periodId: _periodId,
        onPeriodChanged: (String id) => setState(() => _periodId = id),
      ),
    ];
  }

  // ── Section MATERNELLE : info + classes en lecture seule ──
  List<Widget> _maternelleSection() {
    final List<Map<String, dynamic>> classes = _filteredClasses;
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFDE68A)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Icon(Icons.info_outline, size: 16, color: Color(0xFFB45309)),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Importation des notes non applicable au niveau maternel : '
                'Educ Master n\'importe pas de notes chiffrées pour la maternelle '
                '(évaluations qualitatives TS / S / PS). Les fichiers d\'importation '
                'des notes concernent les niveaux primaire et secondaire.',
                style: TextStyle(
                    fontSize: 10.5, color: Color(0xFF92400E), height: 1.45),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (classes.isEmpty)
        const EmptyState(
          message: 'Aucune classe de maternelle disponible.',
          icon: Icons.child_care_outlined,
        )
      else
        ...List<Widget>.generate(classes.length, (int i) {
          final Map<String, dynamic> c = classes[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FadeSlideIn(
              delay: Duration(milliseconds: 50 * (i < 8 ? i : 8)),
              child: _InfoClassCard(
                className: '${c['name'] ?? 'Classe'}',
                subtitle: _classSubtitle(c),
              ),
            ),
          );
        }),
    ];
  }

  // ── Section PRIMAIRE : cartes classes (clic → modale évaluation) ──
  List<Widget> _primaireSection() {
    final List<Map<String, dynamic>> classes = _filteredClasses;
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFBFDBFE)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Icon(Icons.touch_app_outlined,
                size: 16, color: Color(0xFF1D4ED8)),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Touchez une classe : une modale demande le type d\'évaluation — '
                'formative (évaluation mensuelle 1 du 1er trimestre) ou sommative '
                '1 / 2 / 3 (évaluations certificatives des trimestres 1 / 2 / 3) — '
                'puis génère le fichier « Notes - classe » avec les notes CM '
                '(Note obtenue) et CP (Note perfectionnement) par matière.',
                style: TextStyle(
                    fontSize: 10.5, color: Color(0xFF1E40AF), height: 1.45),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (classes.isEmpty)
        const EmptyState(
          message: 'Aucune classe de primaire disponible.',
          icon: Icons.school_outlined,
        )
      else
        ...List<Widget>.generate(classes.length, (int i) {
          final Map<String, dynamic> c = classes[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FadeSlideIn(
              delay: Duration(milliseconds: 50 * (i < 8 ? i : 8)),
              child: _ExportClassCard(
                className: '${c['name'] ?? 'Classe'}',
                subtitle: _classSubtitle(c),
                busy: _busyClassId == '${c['id']}',
                // ⭐ FIX (EXAMS-A) — plus d'opacité grise sur TOUTES les
                //    cartes pendant un export : seule la carte occupée est
                //    verrouillée (guard onTap ci-dessous) ; les autres
                //    restent pleinement cliquables (page plus jamais « grise »).
                disabled: false,
                onTap: _busyClassId.isNotEmpty
                    ? () {}
                    : () => _openPrimaireModal(c),
                hint: 'Touchez pour choisir l\'évaluation',
              ),
            ),
          );
        }),
    ];
  }

  // ── Section SECONDAIRE : trimestre + cartes classes ──
  List<Widget> _secondaireSection() {
    final List<Map<String, dynamic>> classes = _filteredClasses;
    return <Widget>[
      FilterRow(
        label: 'Trimestre',
        options: _periods,
        selectedId: _periodId,
        idOf: (dynamic p) => (p as ExamPeriod).id,
        labelOf: (dynamic p) => (p as ExamPeriod).name,
        onSelect: (String id) => setState(() => _periodId = id),
      ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFBFDBFE)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Icon(Icons.touch_app_outlined,
                size: 16, color: Color(0xFF1D4ED8)),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Choisissez le trimestre puis touchez une classe : le système '
                'récupère les élèves (ordre alphabétique) avec leur moyenne '
                'd\'interrogations, les devoirs surveillés 1 et 2 par matière '
                '(une feuille Excel par matière) ainsi que la conduite, exactement '
                'comme dans l\'onglet Bulletin.',
                style: TextStyle(
                    fontSize: 10.5, color: Color(0xFF1E40AF), height: 1.45),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      if (classes.isEmpty)
        const EmptyState(
          message: 'Aucune classe de secondaire disponible.',
          icon: Icons.school_outlined,
        )
      else
        ...List<Widget>.generate(classes.length, (int i) {
          final Map<String, dynamic> c = classes[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FadeSlideIn(
              delay: Duration(milliseconds: 50 * (i < 8 ? i : 8)),
              child: _ExportClassCard(
                className: '${c['name'] ?? 'Classe'}',
                subtitle: _classSubtitle(c),
                busy: _busyClassId == '${c['id']}',
                // ⭐ FIX (EXAMS-A) — voir plus haut : plus d'assombrissement
                //    global pendant un export, simple guard onTap.
                disabled: false,
                onTap: _busyClassId.isNotEmpty
                    ? () {}
                    : () => _exportSecondaire(c),
                hint: 'Fichier : notes-<trimestre>-<classe>.xlsx',
              ),
            ),
          );
        }),
    ];
  }

  String _classSubtitle(Map<String, dynamic> c) {
    final dynamic count = c['studentCount'];
    if (count is num) return '${count.toInt()} élève${count > 1 ? 's' : ''}';
    return 'Classe physique';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Les 4 évaluations du primaire (équivalences exactes, comme la modale web).
// ═══════════════════════════════════════════════════════════════════════════

enum _PrimaireKind {
  formative(
    apiValue: 'formative',
    label: 'Évaluation formative',
    equivalence: 'Évaluation mensuelle 1 du 1er trimestre',
  ),
  sommative1(
    apiValue: 'sommative1',
    label: 'Évaluation sommative 1',
    equivalence: 'Évaluation certificative du 1er trimestre',
  ),
  sommative2(
    apiValue: 'sommative2',
    label: 'Évaluation sommative 2',
    equivalence: 'Évaluation certificative du 2e trimestre',
  ),
  sommative3(
    apiValue: 'sommative3',
    label: 'Évaluation sommative 3',
    equivalence: 'Évaluation certificative du 3e trimestre',
  );

  const _PrimaireKind({
    required this.apiValue,
    required this.label,
    required this.equivalence,
  });

  final String apiValue;
  final String label;
  final String equivalence;
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets privés
// ═══════════════════════════════════════════════════════════════════════════

/// En-tête dégradé (réplique du header web emerald).
class _HeaderCard extends StatelessWidget {
  const _HeaderCard({this.lastExport});

  final String? lastExport;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        color: Colors.white,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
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
                  child: const Icon(Icons.grid_on_outlined,
                      size: 20, color: Color(0xFF059669)),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Importation Educmaster — Notes des élèves',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Fichiers Excel d\'importation des notes pour Educ Master (MEMP)',
                        style: TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF10B981),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          if (lastExport != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(
                color: Color(0xFFECFDF5),
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(13)),
              ),
              child: Text(
                'Dernier fichier généré : $lastExport',
                style: const TextStyle(
                    fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF047857)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bascule de mode — miroir de la page web educmaster-import :
/// « Remplir le template EduMaster » (défaut, recommandé) /
/// « Génération directe » (avancé).
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final String mode; // 'template' | 'direct'
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    // ⭐ IntrinsicHeight obligatoire : Row.stretch sous hauteur non bornée
    //    (ListView de l'onglet) force les cartes à height = ∞ en release →
    //    page blanche infinie. Borne la ligne à la carte la plus haute.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: _modeCard(
              selected: mode == 'template',
              icon: Icons.upload_file,
              title: 'Remplir le template',
              subtitle: 'Template EduMaster téléchargé (élèves + matricules)',
              badge: 'Recommandé',
              onTap: () => onChanged('template'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _modeCard(
              selected: mode == 'direct',
              icon: Icons.bolt_outlined,
              title: 'Génération directe',
              subtitle: 'Avancé — fichiers générés par la plateforme',
              badge: null,
              onTap: () => onChanged('direct'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeCard({
    required bool selected,
    required IconData icon,
    required String title,
    required String subtitle,
    required String? badge,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? const Color(0xFFF0F6FF) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? HelmPalette.navySite
                  : HelmPalette.borderLight,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon,
                      size: 16,
                      color: selected
                          ? HelmPalette.navySite
                          : HelmPalette.graphite500),
                  const Spacer(),
                  if (selected)
                    const Icon(Icons.check_circle,
                        size: 14, color: HelmPalette.navySite),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                title,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: selected
                      ? HelmPalette.navySite
                      : HelmPalette.graphite700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: const TextStyle(
                    fontSize: 9,
                    color: HelmPalette.graphite500,
                    height: 1.3),
              ),
              if (badge != null) ...<Widget>[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: HelmPalette.goldSite.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF8A5A00),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Carte classe EXPORTABLE (primaire / secondaire).
class _ExportClassCard extends StatelessWidget {
  const _ExportClassCard({
    required this.className,
    required this.subtitle,
    required this.busy,
    required this.disabled,
    required this.onTap,
    this.hint,
  });

  final String className;
  final String subtitle;
  final bool busy;
  final bool disabled;
  final VoidCallback onTap;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: disabled && !busy ? 0.6 : 1,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: disabled ? null : onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F5E9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.grid_on_outlined,
                      size: 20, color: Color(0xFF217346)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        className,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hint ?? subtitle,
                        style: const TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  const Icon(Icons.download_outlined,
                      size: 18, color: Color(0xFF217346)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Carte classe INFO (maternelle — non cliquable).
class _InfoClassCard extends StatelessWidget {
  const _InfoClassCard({required this.className, required this.subtitle});

  final String className;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.child_care_outlined,
                size: 18, color: Color(0xFFB45309)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  className,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints que le web (proxy BFF côté web,
// backend NestJS direct côté mobile → fichiers 100 % identiques).
// ═══════════════════════════════════════════════════════════════════════════

class _EduLevelOption {
  const _EduLevelOption({required this.id, required this.code, required this.label});

  final String id;
  final String code;
  final String label;

  static _EduLevelOption? fromJson(Map<String, dynamic> j) {
    final String id = '${j['id'] ?? ''}';
    final String code = '${j['code'] ?? ''}'.toUpperCase();
    if (id.isEmpty || code.isEmpty || code == 'ALL') return null;
    // Filtre web : l.id !== 'ALL' && l.isActive (sélecteur de niveau du module
    // Examen). Les niveaux désactivés ne proposent pas d'onglet.
    if (j['isActive'] == false) return null;
    final String name = '${j['name'] ?? j['label'] ?? code}';
    // Libellés cohérents avec le web (Niveau Maternel / Primaire / Secondaire).
    final Map<String, String> labels = <String, String>{
      'MATERNELLE': 'Maternelle',
      'NURSERY': 'Nursery',
      'PRIMAIRE': 'Primaire',
      'PRIMARY': 'Primary',
      'SECONDAIRE': 'Secondaire',
    };
    return _EduLevelOption(id: id, code: code, label: labels[code] ?? name);
  }
}

class _EduNotesRepository {
  _EduNotesRepository(Dio dio) : _dio = dio;

  Dio? _dio;

  /// ⭐ FIX (EXAMS-A) — dernier message d'erreur serveur (null si succès) :
  /// l'ancien _export avalait TOUTE erreur → toast générique « Échec de la
  /// génération » sans la cause réelle (400 période manquante, 404
  /// évaluation non validée, 500, réseau…). Le panneau d'erreur de l'onglet
  /// affiche désormais ce message exact (miroir BFF web : JSON {message}).
  String? lastError;

  void attach(Dio dio) {
    _dio = dio;
  }

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('EduNotesRepository: Dio non attaché');
    }
    return d;
  }

  bool get _hasDio => _dio != null;

  // GET /school-levels — niveaux scolaires actifs du tenant (comme le web).
  Future<List<_EduLevelOption>?> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_EduLevelOption.fromJson)
        .whereType<_EduLevelOption>()
        .toList();
  }

  /// Classes du tenant — GET /classes paginé (le payload inclut schoolLevel,
  /// nécessaire à l'adaptation par niveau), fallback /all-classes comme le web.
  Future<List<Map<String, dynamic>>?> classesAll(String yearId) async {
    // 1. GET /classes?limit=100&page=1..5 (academicYearId)
    try {
      final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
      for (int page = 1; page <= 5; page++) {
        final dynamic data = await _getRaw('/classes', query: <String, dynamic>{
          'academicYearId': yearId,
          'limit': '100',
          'page': '$page',
        });
        final List<Map<String, dynamic>> rows = _asMapRows(data);
        out.addAll(rows);
        if (rows.length < 100) break;
      }
      if (out.isNotEmpty) return out;
    } catch (_) {
      // → fallback ci-dessous
    }
    // 2. Fallback /classes paginé (miroir du BFF web /api/all-classes —
    //    cette route n'existe pas dans NestJS, on pagine /classes).
    try {
      final List<Map<String, dynamic>> paged = <Map<String, dynamic>>[];
      final Set<String> seen = <String>{};
      for (int page = 1; page <= 20; page++) {
        final dynamic data = await _getRaw('/classes',
            query: <String, dynamic>{
              'academicYearId': yearId,
              'limit': '100',
              'page': '$page',
            });
        final List<Map<String, dynamic>> rows = _asMapRows(data);
        for (final Map<String, dynamic> c in rows) {
          final String cid = c['id']?.toString() ?? '';
          if (cid.isNotEmpty && seen.add(cid)) paged.add(c);
        }
        if (rows.length < 100) break;
      }
      if (paged.isNotEmpty) return paged;
    } catch (_) {
      // Rien — la tab affichera l'état vide.
    }
    return const <Map<String, dynamic>>[];
  }

  // GET /settings/academic-years/:id/periods — trimestres (comme Bulletins).
  Future<List<ExamPeriod>?> periods(String yearId) async {
    final dynamic data =
        await _getRaw('/settings/academic-years/$yearId/periods');
    final List<dynamic> rows = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
    return rows
        .whereType<Map<String, dynamic>>()
        .map(ExamPeriod.fromJson)
        .where((ExamPeriod p) => p.id.isNotEmpty)
        .toList();
  }

  // GET /exams/educ-master/notes-export/secondaire — Excel binaire.
  Future<(Uint8List, String)?> exportSecondaire({
    required String academicYearId,
    required String classId,
    required String periodId,
    required String fallbackFilename,
  }) =>
      _export(
        '/exams/educ-master/notes-export/secondaire',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'classId': classId,
          'periodId': periodId,
        },
        fallbackFilename: fallbackFilename,
      );

  // GET /exams/educ-master/notes-export/primaire — Excel binaire.
  Future<(Uint8List, String)?> exportPrimaire({
    required String academicYearId,
    required String classId,
    required String kind,
    required String fallbackFilename,
  }) =>
      _export(
        '/exams/educ-master/notes-export/primaire',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'classId': classId,
          'kind': kind,
        },
        fallbackFilename: fallbackFilename,
      );

  // Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  /// GET binaire — renvoie les octets du fichier + le nom du
  /// Content-Disposition (fallback générique).
  /// ⭐ FIX (EXAMS-A) — l'erreur n'est plus avalée : `lastError` porte le
  /// message EXACT du backend (JSON {message|error} ou HTTP) pour le
  /// panneau d'erreur de l'onglet ; retour null = échec.
  Future<(Uint8List, String)?> _export(
    String path, {
    required Map<String, dynamic> query,
    required String fallbackFilename,
  }) async {
    lastError = null;
    try {
      final Response<List<int>> res = await dio.get<List<int>>(
        path,
        queryParameters: _clean(query),
        options: Options(responseType: ResponseType.bytes),
      );
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) {
        lastError = 'Réponse vide du serveur.';
        return null;
      }
      return (
        Uint8List.fromList(data),
        ExportService.fileNameFromHeaders(res.headers, fallbackFilename),
      );
    } catch (e) {
      lastError = messageOf(e);
      return null; // échec → panneau d'erreur + toast gérés par l'UI
    }
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    if (!_hasDio) return null;
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  List<Map<String, dynamic>> _asMapRows(dynamic data) {
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? (data['data'] as List<dynamic>? ??
                data['items'] as List<dynamic>? ??
                const <dynamic>[])
            : const <dynamic>[]);
    return list.whereType<Map<String, dynamic>>().toList();
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

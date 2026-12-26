import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/auth/user_scope.dart';
import '../../../core/export/export_service.dart';
import '../../../core/notifications/whatsapp_link.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import '../../../shared/widgets/official_icons.dart'; // ⭐ icônes officielles WhatsApp/Gmail/SMS/HelmConnect (miroir web)
import 'exams_repository.dart';
import 'exams_bulletin_docs.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';
import 'exams_tab_bulletins_admin.dart';
import 'exams_tab_bulletins_moyennes.dart';
import 'exams_whatsapp_group_send.dart'; // ⭐ LOT 226 — dialog progression envoi groupé

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Bulletins » (validation + envoi).
// ⭐ 2026-12-18 (I2 — retour promoteur) : FIN DU WORKFLOW MULTI-ÉTAPES —
//    plus de « signé directeur → attribué enseignant → signé enseignant →
//    renvoyé directeur ». Workflow en 3 états, PAR CLASSE :
//      Brouillon → Prêt à être envoyé aux parents → Envoyés aux parents.
//    Bouton UNIQUE « Prêt à être envoyé aux parents » (director-sign SANS
//    signature dessinée requise) : les signatures enseignant + directeur
//    enregistrées (Paramètres → Ma signature) sont récupérées et appliquées
//    automatiquement ; les boutons WhatsApp s'activent dès que la classe
//    est prête.
// Actions réelles :
//   • POST /institutional-exams/bulletins/class/:id/generate
//   • POST /institutional-exams/bulletins/class/:id/director-sign
//   • POST /institutional-exams/bulletins/class/:id/send-to-parents
// ═══════════════════════════════════════════════════════════════════════════

class ExamsBulletinsTab extends ConsumerStatefulWidget {
  const ExamsBulletinsTab({super.key});

  @override
  ConsumerState<ExamsBulletinsTab> createState() => _ExamsBulletinsTabState();
}

class _ExamsBulletinsTabState extends ConsumerState<ExamsBulletinsTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;

  // ⭐ Parité web — SOUS-ONGLETS du module Bulletins (bulletins/page.tsx) :
  //    Bulletin d'évaluation | Bulletin trimestriel et annuel (masqué EN) |
  //    Critères d'envoi | Bulletins reçus (enseignant uniquement).
  int _subTab = 0;
  bool get _isTeacher => ref.read(userScopeProvider)?.isTeacher ?? false;
  bool get _isEn =>
      (ref.read(userScopeProvider)?.locale ?? 'fr').toUpperCase() == 'EN';

  /// ⭐ FIX 2026-12-12 — parité piste anglophone : la piste suit la CLASSE
  ///    (miroir web languageForLevel : NURSERY/PRIMARY → EN, sinon class
  ///    language, sinon piste du profil). Les comptes bilingues (allTracks)
  ///    génèrent ainsi le Report Book EN pour les classes EN — comme le web.
  String _langForClass(String classId) {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == classId) {
        final List<String> codes = <String>[
          '${c['levelCode'] ?? ''}',
          '${c['level'] ?? ''}',
          '${c['cycle'] ?? ''}',
        ]
            .map((String s) => s.trim().toUpperCase())
            .where((String s) => s.isNotEmpty)
            .toList();
        for (final String code in codes) {
          if (code == 'NURSERY' || code == 'PRIMARY') return 'EN';
        }
        final String lang =
            '${c['language'] ?? c['langue'] ?? ''}'.toUpperCase();
        if (lang == 'EN' ||
            lang.contains('ENGLISH') ||
            lang.contains('ANGLAIS') ||
            lang.contains('ANGLOPHONE')) {
          return 'EN';
        }
        if (lang == 'FR' || lang.contains('FRANCAIS') || lang.contains('FRANCOPHONE')) {
          return 'FR';
        }
        break;
      }
    }
    return _isEn ? 'EN' : 'FR';
  }

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _periodId;

  Map<String, BulletinWorkflow> _workflows = const <String, BulletinWorkflow>{};
  final Set<String> _busy = <String>{};
  /// Signature enregistrée du directeur connecté (peut être null).
  String? _savedSignature;

  // ⭐ 2026-12-24 — conduite (coefficient 1) des bulletins secondaires :
  //    studentId → note /20 (conduct_ledger du module Vie Scolaire, endpoint
  //    batch /discipline/conduct/students-batch — miroir web useEffect
  //    injection __conduct__). Affichée dans le bulletin trimestriel consolidé
  //    + bulletin d'évaluation secondaire et comptée dans la moyenne (coef 1).
  Map<String, num?> _docConduct = const <String, num?>{};

  /// Conduite batchée de la classe — silencieux si l'école n'utilise pas le
  /// module Vie Scolaire (réponse vide/404 → aucune ligne « Conduite »,
  /// même comportement que le web .catch(() => {})).
  Future<Map<String, num?>> _loadConductBatch(
      String classId, String periodId, String yearId) async {
    try {
      final Response<dynamic> res = await ref
          .read(apiClientProvider)
          .dio
          .get<dynamic>('/discipline/conduct/students-batch',
              queryParameters: <String, dynamic>{
            'classId': classId,
            'periodId': periodId,
            'academicYearId': yearId,
          });
      final dynamic data = res.data;
      if (data is! List) return const <String, num?>{};
      final Map<String, num?> out = <String, num?>{};
      for (final dynamic row in data) {
        if (row is! Map) continue;
        final dynamic sid = row['studentId'];
        if (sid == null || '$sid'.isEmpty) continue;
        final dynamic score = row['conductScore'];
        out['$sid'] = score is num ? score : null;
      }
      return out;
    } catch (_) {
      return const <String, num?>{};
    }
  }

  // ⭐ 2026-12-14 — BULLETIN D'ÉVALUATION À L'ÉCRAN (parité web sous-onglet
  //    « Bulletin d'évaluation » : Trimestre + Classe → documents par élève).
  //    L'ancien rendu montrait uniquement les cartes d'actions workflow —
  //    « on ne voit pas les bulletins » (retour direction).
  String? _classId;
  bool _docLoading = false;
  String? _docError;
  List<ExamEvaluation> _docEvals = const <ExamEvaluation>[];
  Map<String, List<Map<String, dynamic>>> _docSheets =
      const <String, List<Map<String, dynamic>>>{};
  List<Map<String, dynamic>> _docStudents = const <Map<String, dynamic>>[];
  List<ClassSubject> _docSubjects = const <ClassSubject>[];

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  Future<void> _load() async {
    final ExamScope? scope = examScopeOf(ref);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? year = (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year, schoolLevelId: scope?.levelId),
        _repo!.periods(year),
      ]);
      if (!mounted) return;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web)
      // — les bulletins d'un niveau ne couvrent QUE les classes de CE niveau.
      final List<Map<String, dynamic>> levelClasses = filterClassesForLevel(
        res[0] as List<Map<String, dynamic>>,
        scope?.levelId,
        scope?.language,
      );
      sortClassesPedagogically(levelClasses, isEN: scope?.isEN ?? false);
      setState(() {
        _classes = levelClasses;
        _periods = res[1] as List<ExamPeriod>;
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        // ⭐ Bulletin d'évaluation : classe présélectionnée (parité web).
        if (_classId == null && _classes.isNotEmpty) {
          _classId = '${_classes.first['id']}';
        }
        _loading = false;
        if (_classes.isEmpty && _periods.isEmpty) {
          _error = 'Impossible de charger les bulletins — vérifiez la connexion puis réessayez.';
        }
      });
      await _loadWorkflows();
      await _loadSavedSignature();
      if (_subTab == 0) await _loadBulletinDocs();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _loadWorkflows() async {
    final String? periodId = _periodId;
    if (periodId == null || _repo == null) return;
    final ExamsRepository repo = _repo!;
    // Chargement parallèle des workflows (une requête par classe, comme le web).
    final List<Map<String, dynamic>?> statuses = await Future.wait(
      _classes.map((Map<String, dynamic> c) =>
          repo.workflowStatus('${c['id']}', periodId)),
    );
    if (!mounted) return;
    final Map<String, BulletinWorkflow> out = <String, BulletinWorkflow>{};
    for (int i = 0; i < _classes.length; i++) {
      final Map<String, dynamic> c = _classes[i];
      final Map<String, dynamic>? st = statuses[i];
      if (st == null) continue;
      out['${c['id']}'] = BulletinWorkflow.fromJson(
        st,
        classId: '${c['id']}',
        className: '${c['name'] ?? 'Classe'}',
      );
    }
    setState(() => _workflows = out);
  }

  /// Signature enregistrée du directeur (même endpoint que le web).
  Future<void> _loadSavedSignature() async {
    try {
      final Response<dynamic> res = await ref
          .read(apiClientProvider)
          .dio
          .get<dynamic>('/hr/director-signature');
      final dynamic data = res.data;
      if (data is Map<String, dynamic> && data['signatureDataUrl'] is String) {
        if (!mounted) return;
        setState(() => _savedSignature = data['signatureDataUrl'] as String);
      }
    } catch (_) {
      // Pas de signature enregistrée — l'utilisateur devra en créer une côté web.
    }
  }

  Future<void> _action(BulletinWorkflow wf, String action) async {
    final ExamsRepository repo = _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String periodId = _periodId!;
    setState(() => _busy.add(wf.classId));
    bool ok = false;
    String msg = '';
    try {
      if (action == 'generate') {
        ok = await repo.generateBulletins(wf.classId, periodId);
        msg = ok ? 'Bulletins générés — signez-les pour les activer.' : 'Génération impossible.';
      } else if (action == 'ready') {
        // ⭐ 2026-12-18 (I2) — BOUTON UNIQUE « Prêt à être envoyé aux
        //    parents » : signature NON requise (la signature de direction
        //    enregistrée — si présente — est envoyée, sinon le serveur la
        //    récupère automatiquement ; le moteur PDF la résout aussi
        //    dynamiquement). La signature du titulaire est apposée côté
        //    serveur. Une fois prêt, les boutons WhatsApp s'activent.
        ok = await repo.directorSignBulletins(
            wf.classId, periodId, _savedSignature ?? '');
        msg = ok
            ? 'Bulletins prêts à être envoyés aux parents — signatures '
                'enseignant et directeur appliquées automatiquement, envoi '
                'WhatsApp activé.'
            : 'Validation impossible — vérifiez la connexion puis réessayez.';
      } else if (action == 'send') {
        ok = await repo.sendBulletinsToParents(wf.classId, periodId);
        msg = ok
            ? 'Envoi terminé — les bulletins des élèves en règle sont partis aux parents.'
            : 'Envoi impossible — vérifiez la connexion puis réessayez.';
      } else if (action == 'whatsapp') {
        setState(() => _busy.remove(wf.classId));
        await _openWhatsAppSheet(wf);
        return;
      }
    } finally {
      if (mounted) setState(() => _busy.remove(wf.classId));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
    if (ok) {
      await _loadWorkflows();
    }
  }

  /// ⭐ 2026-12-26 — Résolution du TYPE d'évaluation avant tout envoi/génération
  ///    (fin de l'anomalie « envoi groupé EC → parents reçoivent EM2 » :
  ///    l'ancien corps passait `evaluationTypeId: null` → l'hydratation serveur
  ///    rendait la fiche la PLUS RÉCENTE de la période — EM2 générée après
  ///    EC — au lieu de l'évaluation voulue). Types distincts des évaluations
  ///    VALIDÉES chargées à l'écran : 1 ⇒ utilisée directement ; plusieurs ⇒
  ///    dialog de choix (annulable ⇒ l'appelant abandonne) ; 0 ⇒ null,auto
  ///    (comportement historique — le backend échoue honnêtement si rien n'est
  ///    servable). Miroir de la sélection de type du web (onglet Bulletins).
  Future<({String? id, String name})?> _pickEvaluationType() async {
    final Map<String, ({String name, String code})> typesById =
        <String, ({String name, String code})>{};
    for (final ExamEvaluation ev in _docEvals) {
      final String id = ev.evaluationTypeId ?? '';
      if (id.isEmpty || typesById.containsKey(id)) continue;
      final String rawName = (ev.evaluationTypeName ?? '').trim();
      typesById[id] = (
        name: rawName.isNotEmpty
            ? rawName
            : ((ev.evaluationTypeCode ?? '').trim().isNotEmpty
                ? ev.evaluationTypeCode!.trim()
                : 'Évaluation'),
        code: ev.evaluationTypeCode ?? '',
      );
    }
    if (typesById.isEmpty) return (id: null, name: '');
    if (typesById.length == 1) {
      final MapEntry<String, ({String name, String code})> only =
          typesById.entries.first;
      return (id: only.key, name: only.value.name);
    }
    final MapEntry<String, ({String name, String code})>? picked =
        await showDialog<MapEntry<String, ({String name, String code})>>(
      context: context,
      builder: (BuildContext dlgCtx) => SimpleDialog(
        title: const Text(
          'Quelle évaluation envoyer ?',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        children: typesById.entries
            .map((MapEntry<String, ({String name, String code})> e) =>
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(dlgCtx, e),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(e.value.name,
                        style: const TextStyle(fontSize: 13)),
                  ),
                ))
            .toList(),
      ),
    );
    if (picked == null) return null; // annulé par l'utilisateur
    return (id: picked.key, name: picked.value.name);
  }

  /// ⭐ Parité web 2026-12-11 — « Toute la classe » (bouton du workspace web) :
  ///    boucle POST /bulletins/generate-pdf sur chaque élève (même hydratation
  ///    serveur que whatsapp-link).
  ///    ⭐ 2026-12-13 (EXAMS-C) — plus AUCUNE feuille de partage : chaque PDF
  ///    temporaire est enregistré dans Téléchargements PUBLIC via
  ///    ExportService.saveGeneratedFiles — snackbar « N bulletin(s)
  ///    enregistré(s) dans Téléchargements. » (retour promoteur : le partage
  ///    système était interprété comme « le téléchargement ne se fait pas »).
  ///    ⭐ 2026-12-26 — type d'évaluation résolu avant la boucle (sinon les
  ///    PDF « Toute la classe » rendaient la fiche la plus récente).
  Future<void> _generateAllPdf(
      BulletinWorkflow wf, List<Map<String, dynamic>> students) async {
    if (students.isEmpty) return;
    final ({String? id, String name})? pickedType = await _pickEvaluationType();
    if (pickedType == null) return; // annulé
    if (!mounted) return;
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    ExportService.showExportLoader(context,
        'Génération des PDF de la classe ${wf.className}…');
    final List<String> paths = <String>[];
    for (final Map<String, dynamic> st in students) {
      final Uint8List? bytes = await repo.bulletinGeneratePdf(<String, dynamic>{
        'studentId': '${st['id']}',
        'periodId': _periodId,
        // ⭐ Piste de la CLASSE (parité web) — pas du profil.
        'scopeLang': _langForClass(wf.classId),
        // ⭐ 2026-12-26 — type explicite (fin de l'anomalie EM2 au lieu d'EC).
        'evaluationTypeId': pickedType.id,
      });
      if (bytes == null || bytes.isEmpty) continue;
      final String name = '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'
          .trim()
          .replaceAll(' ', '_');
      final bool ok = await ExportService.saveBytesOnly(
        bytes: bytes,
        fileName: 'bulletin_${name.isEmpty ? 'eleve' : name}_$_periodId.pdf',
      );
      if (ok) paths.add('bulletin_${name.isEmpty ? 'eleve' : name}_$_periodId.pdf');
    }
    // ⭐ 2026-12-13 (EXAMS-C) — enregistrement dans Téléchargements (comptage
    //    honnête : saved = fichiers réellement écrits).
    final int saved = await ExportService.saveGeneratedFiles(paths);
    if (!mounted) return;
    ExportService.hideExportLoader(context);
    final String failMsg = repo.lastBulletinError ??
        "Aucun bulletin généré — lancez d'abord « Générer les bulletins ».";
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(paths.isEmpty
          ? failMsg
          : '$saved bulletin(s) enregistré(s) dans Téléchargements.'),
      backgroundColor: paths.isEmpty ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// ⭐ Parité web (LOT 225 + 226) — « Envoi groupé WhatsApp (API) » : POST
  ///    /bulletins/whatsapp-send-cloud-group — le backend vérifie les
  ///    numéros WhatsApp des parents (pré-check contacts Meta), écarte les
  ///    élèves sans numéro et envoie de façon groupée ; quota insuffisant →
  ///    refus explicite. ⭐ LOT 226 — dialog de PROGRESSION (barre +
  ///    pourcentage en temps réel) puis bilan final « X numéros non WhatsApp
  ///    / Y bulletins réellement envoyés » (miroir web).
  ///    ⭐ 2026-12-26 — type d'évaluation résolu AVANT l'envoi (fin de
  ///    l'anomalie « EC demandée, EM2 envoyée » : evaluationTypeId null →
  ///    l'hydratation servait la fiche la plus récente de la période).
  Future<void> _cloudGroupSend(BulletinWorkflow wf) async {
    if (_busy.contains(wf.classId)) return;
    final ({String? id, String name})? pickedType = await _pickEvaluationType();
    if (pickedType == null) return; // annulé par l'utilisateur
    if (!mounted) return;
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    setState(() => _busy.add(wf.classId));
    try {
      await showWhatsAppGroupSendProgress(
        context,
        start: () => repo.bulletinWhatsAppSendCloudGroup(<String, dynamic>{
          'classId': wf.classId,
          'periodId': _periodId,
          // ⭐ 2026-12-26 — type explicite : le backend ne sert plus JAMAIS la
          //    fiche d'une autre évaluation (fix API même jour).
          'evaluationTypeId': pickedType.id,
          'periodName': _periods
              .cast<ExamPeriod?>()
              .firstWhere((ExamPeriod? p) => p != null && p.id == _periodId,
                  orElse: () => null)
              ?.name ??
              '',
          'evaluationTypeName': pickedType.name,
          'className': wf.className,
          'academicYearName': '',
          // ⭐ Piste de la CLASSE (parité web).
          'language': _langForClass(wf.classId),
          // ⭐ LOT 226 — libellé du job (modal de progression).
          'label': 'Bulletins d\'évaluation',
        }),
        poll: (String jobId) =>
            repo.bulletinWhatsAppSendCloudGroupProgress(jobId),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(wf.classId));
    }
  }

  /// ⭐ Feuille « WhatsApp par élève » — parité web (bouton WhatsApp de chaque
  ///    bulletin) : le backend construit le message « Bonjour Monsieur/Madame »
  ///    + PDF archivé et renvoie le lien wa.me pré-rempli.
  Future<void> _openWhatsAppSheet(BulletinWorkflow wf) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String? year = (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
    final String periodId = _periodId!;
    if (year == null || year.isEmpty) return;
    // ⭐ 2026-12-26 — type d'évaluation résolu avant l'ouverture de la feuille
    //    : chaque envoi unitaire (wa.me / aperçu / PDF) porte le type choisi —
    //    même garantie que l'envoi groupé (fin de l'anomalie EM2 vs EC).
    final ({String? id, String name})? pickedType = await _pickEvaluationType();
    if (pickedType == null) return; // annulé par l'utilisateur
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => FutureBuilder<List<Map<String, dynamic>>>(
        future: repo.studentsOfClass(wf.classId, year),
        builder: (BuildContext bctx, AsyncSnapshot<List<Map<String, dynamic>>> snap) {
          final List<Map<String, dynamic>> students =
              snap.data ?? const <Map<String, dynamic>>[];
          return Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(bctx).size.height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    // ⭐ 2026-12-13 (EXAMS-C) — icône WhatsApp OFFICIELLE (miroir
                    //    web OfficialIcons) — fin de la bulle générique Material.
                    OfficialIcons.whatsapp(size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Envoyer par WhatsApp — ${wf.className}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                    // ⭐ Parité web 2026-12-11 — boutons « Toute la classe »
                    //    (web : génère le PDF de CHAQUE élève en boucle) et
                    //    « Envoi groupé WhatsApp (API) » (LOT 225 — envoi
                    //    direct Cloud API aux parents configurés). Le mobile
                    //    génère tous les bulletins puis ouvre UNE feuille de
                    //    partage avec tous les fichiers.
                    TextButton.icon(
                      onPressed: () => _generateAllPdf(wf, students),
                      icon: const Icon(Icons.print_outlined, size: 14),
                      label: const Text('Toute la classe',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(width: 4),
                    TextButton.icon(
                      onPressed: _busy.contains(wf.classId)
                          ? null
                          : () => _cloudGroupSend(wf),
                      icon: const Icon(Icons.cloud_upload_outlined, size: 14),
                      label: const Text('Envoi groupé (API)',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: snap.connectionState == ConnectionState.waiting
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : students.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: EmptyState(
                                message: 'Aucun élève trouvé dans cette classe.',
                                icon: Icons.person_off_outlined,
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: students.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (BuildContext itemCtx, int idx) {
                                final Map<String, dynamic> st = students[idx];
                                return _StudentWhatsappRow(
                                  key: ValueKey<String>('${st['id']}'),
                                  student: st,
                                  periodId: periodId,
                                  scopeLang: _langForClass(wf.classId),
                                  repo: repo,
                                  // ⭐ 2026-12-26 — type d'évaluation résolu
                                  //    (fin de l'anomalie EM2 au lieu d'EC).
                                  evalTypeId: pickedType.id,
                                  evalTypeName: pickedType.name,
                                );
                              },
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ── Sous-onglet « Critères d'envoi » : vue dédiée (pas de filtres) ──
    if (_subTab == 2) {
      return Column(
        children: <Widget>[
          _SubTabBar(
            subTab: _subTab,
            isEn: _isEn,
            isTeacher: _isTeacher,
            onSelect: (int i) => setState(() => _subTab = i),
          ),
          const Expanded(child: ExamsSendingCriteriaView()),
        ],
      );
    }
    // ── Sous-onglet « Bulletins reçus » (enseignant) ──
    if (_subTab == 3) {
      final String year = examsAcademicYearId(ref) ?? '';
      return Column(
        children: <Widget>[
          _SubTabBar(
            subTab: _subTab,
            isEn: _isEn,
            isTeacher: _isTeacher,
            onSelect: (int i) => setState(() => _subTab = i),
          ),
          Expanded(child: ExamsReceivedBulletinsView(year: year)),
        ],
      );
    }
    // ── Sous-onglet « Bulletin trimestriel et annuel » ──
    if (_subTab == 1) {
      final String year = examsAcademicYearId(ref) ?? '';
      return Column(
        children: <Widget>[
          _SubTabBar(
            subTab: _subTab,
            isEn: _isEn,
            isTeacher: _isTeacher,
            onSelect: (int i) => setState(() => _subTab = i),
          ),
          Expanded(
            child: _loading && _classes.isEmpty && _periods.isEmpty
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: const <Widget>[
                      ShimmerBox(width: double.infinity, height: 44, radius: 14),
                      SizedBox(height: 12),
                      ShimmerBox(width: double.infinity, height: 160, radius: 16),
                    ],
                  )
                : year.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(16),
                        children: const <Widget>[
                          EmptyState(
                            message:
                                'Aucune année académique active — veuillez '
                                'sélectionner une année scolaire.',
                            icon: Icons.event_busy_outlined,
                          ),
                        ],
                      )
                    : ExamsMoyennesView(
                        key: ValueKey<String>('moyennes-$year'),
                        year: year,
                        classes: _classes,
                        periods: _periods,
                      ),
          ),
        ],
      );
    }
    return Column(
      children: <Widget>[
        _SubTabBar(
          subTab: _subTab,
          isEn: _isEn,
          isTeacher: _isTeacher,
          onSelect: (int i) => setState(() => _subTab = i),
        ),
        if (_error != null && _classes.isEmpty && _periods.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: ErrorPanel(message: _error!, onRetry: _load),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: FilterRow(
            label: 'Période',
            options: _periods,
            selectedId: _periodId,
            idOf: (dynamic p) => (p as ExamPeriod).id,
            labelOf: (dynamic p) =>
                translatePeriodName((p as ExamPeriod).name, examScopeOf(ref)?.language),
            onSelect: (String id) {
              setState(() => _periodId = id);
              _loadWorkflows();
              if (_subTab == 0) _loadBulletinDocs();
            },
          ),
        ),
        // ⭐ 2026-12-14 — sélecteur de CLASSE (parité web Bulletin d'évaluation :
        //    Trimestre + Classe → documents par élève à l'écran).
        if (_subTab == 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: FilterRow(
              label: 'Classe',
              options: _classes,
              selectedId: _classId,
              idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
              labelOf: (dynamic c) =>
                  '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
              onSelect: (String id) {
                setState(() => _classId = id);
                _loadBulletinDocs();
              },
            ),
          ),
        const SizedBox(height: 4),
        if (_savedSignature != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.verified, size: 15, color: Color(0xFF047857)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Votre signature de directeur enregistrée sera utilisée automatiquement.',
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF065F46)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Expanded(
          // ⭐ 2026-12-14 — sous-onglet 0 : DOCUMENTS des bulletins à l'écran
          //    (les cartes d'actions workflow restent accessibles via la
          //    carte de classe sous les documents).
          child: _subTab == 0 ? _buildBulletinDocs() : _buildList(),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune classe disponible pour générer les bulletins.',
            icon: Icons.school_outlined,
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        itemCount: _classes.length,
        itemBuilder: (BuildContext context, int i) {
          final Map<String, dynamic> c = _classes[i];
          final String classId = '${c['id']}';
          final BulletinWorkflow? wf = _workflows[classId];
          return _BulletinClassCard(
            className: '${c['name'] ?? 'Classe'}',
            workflow: wf,
            busy: _busy.contains(classId),
            onAction: (String a) {
              if (wf == null) return;
              _action(wf, a);
            },
          );
        },
      ),
    );
  }
  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ 2026-12-14 — DOCUMENTS « Bulletin d'évaluation » à l'écran (parité web
  //    bulletins/page.tsx : évaluations VALIDATED → grilles batchées →
  //    bulletin par élève). Résout « on ne voit pas les bulletins » (retour
  //    direction) : documents PDF-style affichés sous les actions workflow.
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _loadBulletinDocs() async {
    final String? classId = _classId;
    final String? periodId = _periodId;
    if (_repo == null || classId == null || periodId == null) {
      if (!mounted) return;
      setState(() {
        _docEvals = const <ExamEvaluation>[];
        _docSheets = const <String, List<Map<String, dynamic>>>{};
        _docStudents = const <Map<String, dynamic>>[];
        _docSubjects = const <ClassSubject>[];
      });
      return;
    }
    setState(() {
      _docLoading = true;
      _docError = null;
    });
    try {
      final String? year =
          (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        if (!mounted) return;
        setState(() {
          _docLoading = false;
          _docError = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      final ExamScope? scope = examScopeOf(ref);
      // Évaluations VALIDÉES de la classe pour le trimestre (miroir web
      // loadBulletins : getEvaluations({ classId, status: 'VALIDATED' })).
      final List<ExamEvaluation> evals = await _repo!
          .evaluations(year,
              classId: classId,
              periodId: periodId,
              status: 'VALIDATED',
              schoolLevelId: scope?.levelId,
              language: scope?.language)
          .timeout(const Duration(seconds: 45));
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classSubjects(year),
        _repo!.studentsOfClass(classId, year),
      ]).timeout(const Duration(seconds: 45));
      final Map<String, List<Map<String, dynamic>>>? sheets = await _repo!
          .gradingSheetsRaw(evals
              .map((ExamEvaluation e) => e.id)
              .where((String id) => id.isNotEmpty)
              .toList())
          .timeout(const Duration(seconds: 45));
      if (!mounted) return;
      // ⭐ FIX 2026-12-15 — Résolution classe physique → classe OFFICIELLE
      //    (miroir web) : les class_subjects vivent sur la classe officielle
      //    (academicClassId) — la comparaison directe avec l'id physique ne
      //    matchait JAMAIS (coefficients de matières introuvables).
      String? officialId;
      for (final Map<String, dynamic> c in _classes) {
        if ('${c['id']}' == classId) {
          final String? off = c['officialClassId']?.toString();
          officialId = (off != null && off.isNotEmpty) ? off : null;
          break;
        }
      }
      setState(() {
        _docEvals = evals;
        _docSheets = sheets ?? const <String, List<Map<String, dynamic>>>{};
        _docStudents = res[1] as List<Map<String, dynamic>>;
        // ⭐ FIX FUITE 2026-12-15 — cartes matières de la PISTE active
        //    uniquement (l'école bilingue pose aussi les cartes EN sur la
        //    même classe officielle FR).
        final bool enScope = (scope?.language ?? 'FR').toUpperCase() == 'EN';
        _docSubjects = (res[0] as List<ClassSubject>)
            .where((ClassSubject s) =>
                s.classId == officialId || s.classId == classId)
            .where((ClassSubject s) {
              final String? lang = s.language?.toUpperCase();
              if (enScope) return lang == 'EN';
              return lang == null || lang.isEmpty || lang == 'FR';
            })
            .toList();
        _docLoading = false;
        if (sheets == null && evals.isNotEmpty) {
          _docError = 'Impossible de charger les notes des bulletins — réessayez.';
        }
      });
      // ⭐ 2026-12-24 — conduite (coef 1) : uniquement SECONDAIRE FR (miroir
      //    web : l'injection __conduct__ ne vaut que pour les bulletins
      //    secondaires FR — maternelle/primaire/EN n'ont pas de conduite).
      //    Hors setState ci-dessus : un échec réseau ne doit pas masquer les
      //    notes déjà chargées (conduite absente = tableau sans la ligne).
      final bool secFr = (scope?.levelCode ?? '').toUpperCase() == 'SECONDAIRE' &&
          !enScope;
      if (secFr && mounted) {
        final Map<String, num?> conduct =
            await _loadConductBatch(classId, periodId, year);
        if (mounted) setState(() => _docConduct = conduct);
      } else if (mounted) {
        _docConduct = const <String, num?>{};
      }
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _docLoading = false;
          _docError = 'Chargement trop long — vérifiez la connexion puis réessayez.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _docLoading = false;
          _docError = 'Erreur de chargement : $e';
        });
      }
    }
  }

  /// Nom affiché d'un élève — replis successifs (parité web StudentNameCell).
  String _docStudentName(Map<String, dynamic> s) {
    final String full = '${s['fullName'] ?? ''}'.trim();
    if (full.isNotEmpty) return full;
    return '${s['lastName'] ?? ''} ${s['firstName'] ?? ''}'.trim();
  }

  /// Roster agrégé pour les documents : élève × évaluation → note,
  /// moyenne, rang, effectif classé, réussite (seuil 10/20, miroir web).
  List<_BulletinDocStudent> _buildDocRoster() {
    final Map<String, Map<String, Map<String, dynamic>>> byStudent =
        <String, Map<String, Map<String, dynamic>>>{};
    for (final ExamEvaluation ev in _docEvals) {
      for (final Map<String, dynamic> g
          in _docSheets[ev.id] ?? const <Map<String, dynamic>>[]) {
        final String sid = '${g['studentId'] ?? ''}';
        if (sid.isEmpty) continue;
        byStudent.putIfAbsent(sid, () => <String, Map<String, dynamic>>{})[ev.id] = g;
      }
    }
    // Ordre des matières = ordre du gabarit de la classe (class-subjects),
    // repli : ordre d'arrivée des évaluations.
    int subjectRank(ExamEvaluation e) {
      final int i = _docSubjects
          .indexWhere((ClassSubject s) => s.subjectId == e.subjectId);
      return i < 0 ? 999 : i;
    }

    final List<ExamEvaluation> ordered = _docEvals.toList()
      ..sort((ExamEvaluation a, ExamEvaluation b) =>
          subjectRank(a).compareTo(subjectRank(b)));

    // Élèves notés uniquement (les bulletins naissent des notes validées).
    final List<_BulletinDocStudent> out = <_BulletinDocStudent>[];
    for (final String sid in byStudent.keys) {
      final Map<String, Map<String, dynamic>> sheet = byStudent[sid]!;
      Map<String, dynamic>? stRow;
      for (final Map<String, dynamic> s in _docStudents) {
        if ('${s['id'] ?? ''}' == sid) {
          stRow = s;
          break;
        }
      }
      final List<({ExamEvaluation ev, Map<String, dynamic>? row})> rows =
          <({ExamEvaluation ev, Map<String, dynamic>? row})>[];
      num sum = 0;
      int count = 0;
      for (final ExamEvaluation ev in ordered) {
        final Map<String, dynamic>? row = sheet[ev.id];
        rows.add((ev: ev, row: row));
        if (row == null || row['isAbsent'] == true) continue;
        final num? val = _docNumericScore(row);
        if (val != null) {
          sum += val;
          count++;
        }
      }
      out.add(_BulletinDocStudent(
        id: sid,
        name: stRow != null ? _docStudentName(stRow) : _sheetStudentName(sheet),
        matricule: stRow?['matricule']?.toString() ??
            _firstSheetField(sheet, 'matricule'),
        gender: stRow?['gender']?.toString() ??
            _firstSheetField(sheet, 'gender'),
        rows: rows,
        moyenne: count > 0 ? sum / count : -1,
        presentCount: count,
      ));
    }
    // Rang (moyenne décroissante) + moyenne de classe + % réussite (≥10/20).
    final List<_BulletinDocStudent> ranked = out
        .where((_BulletinDocStudent s) => s.moyenne >= 0)
        .toList()
      ..sort((_BulletinDocStudent a, _BulletinDocStudent b) =>
          b.moyenne.compareTo(a.moyenne));
    final Map<String, int> rankById = <String, int>{};
    for (int i = 0; i < ranked.length; i++) {
      rankById[ranked[i].id] = i + 1;
    }
    final num classSum = ranked.fold<num>(0, (num s, _BulletinDocStudent x) => s + x.moyenne);
    final num classAvg = ranked.isNotEmpty ? classSum / ranked.length : -1;
    final int success = ranked.where((_BulletinDocStudent s) => s.moyenne >= 10).length;
    for (final _BulletinDocStudent s in out) {
      s.rank = rankById[s.id] ?? 0;
      s.rankedCount = ranked.length;
      s.classAverage = classAvg;
      s.successRate =
          ranked.isNotEmpty ? (success * 100 / ranked.length).round() : 0;
    }
    out.sort((_BulletinDocStudent a, _BulletinDocStudent b) {
      if (a.rank == 0 && b.rank == 0) return a.name.compareTo(b.name);
      if (a.rank == 0) return 1;
      if (b.rank == 0) return -1;
      return a.rank.compareTo(b.rank);
    });
    return out;
  }

  /// Valeur numérique saisie d'une grille (score brut, repli CM+CP primaire).
  num? _docNumericScore(Map<String, dynamic> row) {
    final dynamic score = row['score'];
    if (score is num) return score;
    final dynamic cm = row['cm'];
    final dynamic cp = row['cp'];
    if (cm is num || cp is num) {
      return (cm is num ? cm : 0) + (cp is num ? cp : 0);
    }
    return null;
  }

  String _sheetStudentName(Map<String, Map<String, dynamic>> sheet) {
    for (final Map<String, dynamic> g in sheet.values) {
      final String n = '${g['studentName'] ?? g['fullName'] ?? ''}'.trim();
      if (n.isNotEmpty) return n;
    }
    return 'Élève';
  }

  String? _firstSheetField(
      Map<String, Map<String, dynamic>> sheet, String key) {
    for (final Map<String, dynamic> g in sheet.values) {
      final dynamic v = g[key];
      if (v != null && '$v'.trim().isNotEmpty) return '$v';
    }
    return null;
  }

  Widget _buildBulletinDocs() {
    if (_docLoading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 220, radius: 16),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 220, radius: 16),
        ],
      );
    }
    if (_docError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _docError!, onRetry: _loadBulletinDocs),
        ],
      );
    }
    if (_classId == null) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: const <Widget>[
          EmptyState(
            message:
                'Sélectionnez une classe pour afficher les bulletins d\u2019évaluation.',
            icon: Icons.school_outlined,
          ),
        ],
      );
    }
    if (_docEvals.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          EmptyState(
            message: 'Aucune évaluation validée pour cette classe et ce '
                'trimestre — les bulletins d\u2019évaluation apparaissent dès '
                'que les notes sont validées par la direction.',
            icon: Icons.description_outlined,
          ),
        ],
      );
    }
    // Carte workflow de la classe sélectionnée (Générer/Signer/Activer/Envoyer).
    Map<String, dynamic> cls =
        <String, dynamic>{'id': _classId, 'name': 'Classe'};
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) {
        cls = c;
        break;
      }
    }
    final BulletinWorkflow? wf = _workflows[_classId];
    final ExamScope? scope = examScopeOf(ref);
    String periodLabel = '';
    for (final ExamPeriod p in _periods) {
      if (p.id == _periodId) {
        periodLabel = translatePeriodName(p.name, scope?.language);
        break;
      }
    }
    // ⭐ 2026-12-17 (retour promoteur « année scolaire dupliquée ») — le
    //    préfixe « Année scolaire » du label DB est retiré : le bandeau
    //    contexte (« Année: … ») et l'info header (« Année scolaire : … »)
    //    ne doivent JAMAIS afficher « Année scolaire Année scolaire 2026-2027 ».
    final String yearLabel = bulletinNormalizeYearLabel(
      ref.read(academicYearProvider).yearName ??
          ref.read(authControllerProvider).tenant?.academicYearName ??
          '',
    );
    return RefreshIndicator(
      onRefresh: _loadBulletinDocs,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          _BulletinClassCard(
            className: '${cls['name'] ?? 'Classe'}',
            workflow: wf,
            busy: _busy.contains(_classId),
            onAction: (String a) {
              if (wf == null) return;
              _action(wf, a);
            },
          ),
          const SizedBox(height: 12),
          // ⭐ 2026-12-14 — RENDUS PAR NIVEAU RIGOUREUSEMENT identiques au web
          //    (routing BulletinTwoPage) : maternelle TS/S/PS par coches,
          //    primaire CM/CP + Total /20 + seuils, secondaire consolidé
          //    INT1/INT2/DS1/DS2 (+ coef) ou par évaluation, report card EN
          //    /100 (1st CA + 2nd CA + Exam) — voir exams_bulletin_docs.dart.
          ExamBulletinDocsView(
            input: BulletinDocsInput(
              evals: _docEvals,
              sheets: _docSheets,
              students: _docStudents,
              subjects: _docSubjects,
              levelCode: scope?.levelCode ?? '',
              language: scope?.language ?? 'FR',
              periodLabel: periodLabel,
              yearLabel: yearLabel,
              className: '${cls['name'] ?? 'Classe'}',
              conductScores: _docConduct,
            ),
          ),
        ],
      ),
    );
  }
}

/// Élève agrégé pour le document bulletin (notes × matières + récap).
class _BulletinDocStudent {
  final String id;
  final String name;
  final String? matricule;
  final String? gender;
  final List<({ExamEvaluation ev, Map<String, dynamic>? row})> rows;
  /// Moyenne générale — -1 si aucune note numérique.
  final num moyenne;
  final int presentCount;
  int rank = 0;
  int rankedCount = 0;
  num classAverage = -1;
  int successRate = 0;

  _BulletinDocStudent({
    required this.id,
    required this.name,
    required this.matricule,
    required this.gender,
    required this.rows,
    required this.moyenne,
    required this.presentCount,
  });
}

/// Carte document « Bulletin d'évaluation » — rendu PDF-style à l'écran,
/// miroir du BulletinTwoPage web : en-tête identité, table matières
/// (note + appréciation), récapitulatif (moyenne / rang / classe / réussite),
/// signatures. 2026-12-14.
class _BulletinDocCard extends StatelessWidget {
  const _BulletinDocCard({required this.student, required this.periodLabel});

  final _BulletinDocStudent student;
  final String periodLabel;

  String _noteText(Map<String, dynamic>? row, ExamEvaluation ev) {
    if (row == null) return '—';
    if (row['isAbsent'] == true) {
      return '${row['absenceType'] ?? 'ABSENT'}' == 'SICK' ? 'M' : 'ABS';
    }
    final String? code = row['qualitativeCode']?.toString();
    if (code != null && code.trim().isNotEmpty) return code;
    final num? val = row['score'] is num
        ? row['score'] as num
        : _sumCmCp(row);
    if (val == null) return '—';
    final String v =
        val % 1 == 0 ? '${val.toInt()}' : val.toStringAsFixed(1);
    return '$v';
  }

  num? _sumCmCp(Map<String, dynamic> row) {
    final dynamic cm = row['cm'];
    final dynamic cp = row['cp'];
    if (cm is num || cp is num) return (cm is num ? cm : 0) + (cp is num ? cp : 0);
    return null;
  }

  String _appreciation(Map<String, dynamic>? row, ExamEvaluation ev) {
    if (row == null || row['isAbsent'] == true) return '—';
    final num? raw = row['score'] is num
        ? row['score'] as num
        : _sumCmCp(row);
    if (raw == null) return '—';
    final num max = ev.maxScore > 0 ? ev.maxScore : 20;
    final double ratio = raw * 20 / max;
    if (ratio >= 16) return 'Excellent';
    if (ratio >= 14) return 'Très bien';
    if (ratio >= 12) return 'Bien';
    if (ratio >= 10) return 'Assez bien';
    if (ratio >= 8) return 'Passable';
    return 'Insuffisant';
  }

  String _fmt(num v) =>
      v % 1 == 0 ? '${v.toInt()}' : v.toStringAsFixed(1).replaceAll('.', ',');

  @override
  Widget build(BuildContext context) {
    final bool hasAvg = student.moyenne >= 0;
    // ⭐ PINCH-TO-ZOOM local du bulletin (ZoomableTable) — la carte entière
    //    (titre + tableau + signatures) se zoome comme un document.
    return ZoomableTable(
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E293B), width: 1.4),
        boxShadow: HelmPalette.cardShadow,
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Text(
              'BULLETIN D\u2019ÉVALUATION',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.4,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(height: 3),
          Center(
            child: Text(
              '${student.matricule != null && student.matricule!.isNotEmpty ? 'Matricule ${student.matricule} · ' : ''}$periodLabel',
              style: const TextStyle(fontSize: 9.5, color: Color(0xFF64748B)),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              const Icon(Icons.person_outline, size: 15, color: Color(0xFF0F172A)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  student.name,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w800),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (student.gender != null && student.gender!.isNotEmpty)
                Text(
                  student.gender == 'F' ? 'Fille' : 'Garçon',
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          // ── Table matières (miroir web : note + appréciation) ──
          Table(
            border: TableBorder.all(color: const Color(0xFFCBD5E1), width: 0.8),
            columnWidths: const <int, TableColumnWidth>{
              0: FlexColumnWidth(5),
              1: FlexColumnWidth(2),
              2: FlexColumnWidth(3.4),
            },
            children: <TableRow>[
              TableRow(
                decoration: const BoxDecoration(color: Color(0xFFF1F5F9)),
                children: <Widget>[
                  _cell('Matière', header: true),
                  _cell('Note', header: true, center: true),
                  _cell('Appréciation', header: true, center: true),
                ],
              ),
              for (final ({ExamEvaluation ev, Map<String, dynamic>? row}) r
                  in student.rows)
                TableRow(
                  children: <Widget>[
                    _cell('${r.ev.subjectName ?? 'Matière'}',
                        bold: true),
                    _cell(_noteText(r.row, r.ev),
                        center: true,
                        color: _noteColor(r.row),
                        bold: true),
                    _cell(_appreciation(r.row, r.ev), center: true, size: 9.5),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 10),
          // ── Récapitulatif (miroir web : moyenne / rang / classe / réussite) ──
          Row(
            children: <Widget>[
              Expanded(child: _recap('Moyenne générale',
                  hasAvg ? '${_fmt(student.moyenne)}' : '—', emphasized: true)),
              const SizedBox(width: 8),
              Expanded(child: _recap('Rang',
                  student.rank > 0
                      ? '${student.rank}/${student.rankedCount}'
                      : '—')),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(child: _recap('Moyenne de la classe',
                  student.classAverage >= 0 ? _fmt(student.classAverage) : '—')),
              const SizedBox(width: 8),
              Expanded(child: _recap('Réussite (≥ 10)',
                  '${student.successRate} %')),
            ],
          ),
          const SizedBox(height: 10),
          // ── Signatures ──
          Row(
            children: <Widget>[
              Expanded(child: _signature('Signature du Professeur')),
              const SizedBox(width: 10),
              Expanded(child: _signature('Signature de la Direction')),
            ],
          ),
        ],
      ),
      ),
    );
  }

  Color _noteColor(Map<String, dynamic>? row) {
    if (row == null) return const Color(0xFF64748B);
    if (row['isAbsent'] == true) return const Color(0xFFB91C1C);
    final num? val = row['score'] is num
        ? row['score'] as num
        : _sumCmCp(row);
    if (val == null) return const Color(0xFF64748B);
    return val >= 10 ? const Color(0xFF166534) : const Color(0xFFB91C1C);
  }

  Widget _cell(String text,
      {bool header = false, bool center = false, bool bold = false,
       double size = 10.5, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: Text(
        text,
        textAlign: center ? TextAlign.center : TextAlign.left,
        style: TextStyle(
          fontSize: header ? 9.5 : size,
          fontWeight: header || bold ? FontWeight.w800 : FontWeight.w600,
          color: header
              ? const Color(0xFF0F172A)
              : (color ?? const Color(0xFF1E293B)),
        ),
      ),
    );
  }

  Widget _recap(String label, String value, {bool emphasized = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: emphasized ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
            color: emphasized ? const Color(0xFFBFDBFE) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: emphasized ? 16 : 13,
              fontWeight: FontWeight.w900,
              color:
                  emphasized ? const Color(0xFF1D4ED8) : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _signature(String label) {
    return Container(
      height: 46,
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 9, color: Color(0xFF94A3B8)),
      ),
    );
  }
}

class _StudentWhatsappRow extends ConsumerStatefulWidget {
  const _StudentWhatsappRow({
    super.key,
    required this.student,
    required this.periodId,
    required this.scopeLang,
    required this.repo,
    this.evalTypeId,
    this.evalTypeName,
  });

  final Map<String, dynamic> student;
  final String periodId;
  final String scopeLang;
  final ExamsRepository repo;
  /// ⭐ 2026-12-26 — type d'évaluation résolu à l'ouverture de la feuille
  ///    (null = automatique) : aperçu, PDF, wa.me et API servent TOUJOURS la
  ///    fiche de CETTE évaluation — jamais la plus récente de la période.
  final String? evalTypeId;
  final String? evalTypeName;

  @override
  ConsumerState<_StudentWhatsappRow> createState() => _StudentWhatsappRowState();
}

class _StudentWhatsappRowState extends ConsumerState<_StudentWhatsappRow> {
  bool _sending = false;
  bool _previewBusy = false;
  bool _saveBusy = false;

  /// Nom de fichier partagé Aperçu / Enregistrement :
  /// « bulletin_<Nom>_<periodId>.pdf ».
  String get _fileName {
    final String name =
        '${widget.student['lastName'] ?? ''} ${widget.student['firstName'] ?? ''}'
            .trim()
            .replaceAll(' ', '_');
    return 'bulletin_${name.isEmpty ? 'eleve' : name}_${widget.periodId}.pdf';
  }

  /// Génération des octets du bulletin (POST /bulletins/generate-pdf,
  /// corps minimal { studentId, periodId, scopeLang } — hydratation serveur
  /// depuis la ReportCard persistée, PDF Puppeteer identique au web).
  /// ⭐ 2026-12-26 — + evaluationTypeId (type résolu à l'ouverture de la
  ///    feuille : l'hydratation sert LA fiche de CETTE évaluation).
  Future<Uint8List?> _fetchPdf() => widget.repo.bulletinGeneratePdf(<String, dynamic>{
        'studentId': '${widget.student['id']}',
        'periodId': widget.periodId,
        'scopeLang': widget.scopeLang.toUpperCase() == 'EN' ? 'EN' : 'FR',
        'evaluationTypeId': widget.evalTypeId,
      });

  /// ⭐ 2026-12-13 (EXAMS-C) — APERÇU avant envoi (retour promoteur : « au
  ///    niveau de la version web, on voit le bulletin avant de pouvoir
  ///    envoyer ») : ouvre le visualiseur PDF central (rendu raster, bouton
  ///    « Enregistrer »), sans aucune feuille de partage.
  Future<void> _preview() async {
    setState(() => _previewBusy = true);
    final Uint8List? bytes = await _fetchPdf();
    if (!mounted) return;
    setState(() => _previewBusy = false);
    if (bytes == null || bytes.isEmpty) {
      // ⭐ FIX 2026-12-15 — la VRAIE cause serveur est affichée (notes non
      //    validées, réseau…) au lieu d'un échec silencieux.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          widget.repo.lastBulletinError ??
              "Génération impossible — vérifiez que les notes de l'évaluation "
              'sont validées (module Examens → Validation), puis réessayez.',
        ),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await ExportService.viewPdfBytes(
      context: context,
      bytes: bytes,
      fileName: _fileName,
    );
  }

  /// ⭐ 2026-12-13 (EXAMS-C) — « Enregistrer PDF » : le bulletin part dans le
  ///    dossier Téléchargements PUBLIC du téléphone (ExportService.
  ///    saveToDownloads) — l'ANCIEN bouton « PDF » ouvrait la feuille de
  ///    partage système, interprétée par le promoteur comme un échec de
  ///    téléchargement.
  Future<void> _savePdf() async {
    setState(() => _saveBusy = true);
    final Uint8List? bytes = await _fetchPdf();
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      setState(() => _saveBusy = false);
      // ⭐ FIX 2026-12-15 — cause serveur exacte dans le snackbar.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          widget.repo.lastBulletinError ??
              "Génération impossible — vérifiez que les notes de l'évaluation "
              'sont validées (module Examens → Validation), puis réessayez.',
        ),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final bool ok = await ExportService.saveToDownloads(
      bytes: bytes,
      fileName: _fileName,
    );
    if (!mounted) return;
    setState(() => _saveBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Enregistré dans Téléchargements.'
          : 'Enregistrement impossible — vérifiez la mémoire du téléphone '
              'puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final Map<String, dynamic>? data = await widget.repo.bulletinWhatsAppLink(<String, dynamic>{
      'studentId': '${widget.student['id']}',
      'periodId': widget.periodId,
      'scopeLang': widget.scopeLang.toUpperCase() == 'EN' ? 'EN' : 'FR',
      // ⭐ 2026-12-26 — type explicite (fin de l'anomalie EM2 au lieu d'EC).
      'evaluationTypeId': widget.evalTypeId,
    });
    if (!mounted) return;
    setState(() => _sending = false);
    final String? url = data?['url'] as String?;
    final bool hasPhone = data?['hasPhone'] == true;
    final String parent = (data?['parentName'] as String?) ?? 'le parent';

    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          widget.repo.lastBulletinError ??
              "Génération impossible — vérifiez que les notes de l'évaluation "
              'sont validées (module Examens → Validation), puis réessayez.',
        ),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (!hasPhone || url == null || url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          '$parent — aucun numéro de téléphone WhatsApp n\'est renseigné pour '
          'le tuteur. Ajoutez-le dans Élèves et scolarité > Familles.',
        ),
        backgroundColor: HelmPalette.amber,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
      return;
    }
    final bool opened = await openExternalLink(url);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
        opened
            ? 'WhatsApp ouvert — message prêt pour $parent, cliquez sur '
                '« Envoyer » pour transmettre le bulletin (lien PDF inclus).'
            : 'Impossible d\'ouvrir WhatsApp sur cet appareil.',
      ),
      backgroundColor: opened ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ));
  }

  /// ⭐ CDC YEHI OR Tech §5/§10 — envoi DIRECT du bulletin par l'API officielle
  ///    WhatsApp Cloud de Meta (miroir handleWhatsAppCloud web) : le parent
  ///    reçoit la notification SANS manipulation manuelle.
  ///    ⭐ 2026-12-13 (EXAMS-C) — conservé au niveau CLASSE (bouton « Envoi
  ///    groupé (API) » de la feuille, endpoint whatsapp-send-cloud-group) :
  ///    l'action par élève de la rangée devient [Aperçu · Enregistrer PDF ·
  ///    WhatsApp] (miroir web, demande promoteur).

  @override
  Widget build(BuildContext context) {
    final String name =
        '${widget.student['firstName'] ?? ''} ${widget.student['lastName'] ?? ''}'
            .trim();
    final String matricule = '${widget.student['matricule'] ?? widget.student['studentCode'] ?? ''}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name.isEmpty ? 'Élève' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                  ),
                ),
                if (matricule.isNotEmpty && matricule != 'null')
                  Text(
                    matricule,
                    style: const TextStyle(
                      fontSize: 9,
                      fontFamily: 'monospace',
                      color: HelmPalette.graphite500,
                    ),
                  ),
              ],
            ),
          ),
          // ── ⭐ 2026-12-13 (EXAMS-C) — actions de la rangée : [Aperçu ·
          //    Enregistrer PDF · WhatsApp] (miroir web). L'ANCIEN bouton
          //    « PDF » générait puis ouvrait la feuille de partage système :
          //    l'aperçu passe par le visualiseur central, l'enregistrement par
          //    saveToDownloads — plus AUCUNE feuille de partage nue.
          Tooltip(
            message: 'Aperçu du bulletin avant envoi',
            child: Material(
              color: _previewBusy
                  ? HelmPalette.navySite.withValues(alpha: 0.12)
                  : Colors.white,
              borderRadius: BorderRadius.circular(HelmRadius.button),
              child: InkWell(
                borderRadius: BorderRadius.circular(HelmRadius.button),
                onTap: _previewBusy ? null : _preview,
                child: Container(
                  width: 34,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(HelmRadius.button),
                    border: Border.all(color: HelmPalette.borderInput),
                  ),
                  child: _previewBusy
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.visibility_outlined,
                          size: 15, color: HelmPalette.navySite),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: _saveBusy
                ? HelmPalette.navySite.withValues(alpha: 0.4)
                : HelmPalette.navySite,
            borderRadius: BorderRadius.circular(HelmRadius.button),
            child: InkWell(
              borderRadius: BorderRadius.circular(HelmRadius.button),
              onTap: _saveBusy ? null : _savePdf,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: _saveBusy
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Row(
                        children: <Widget>[
                          Icon(Icons.download_outlined,
                              size: 13, color: Colors.white),
                          SizedBox(width: 5),
                          Text(
                            'Enregistrer PDF',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: _sending
                ? HelmPalette.emerald.withValues(alpha: 0.4)
                : const Color(0xFF16A34A),
            borderRadius: BorderRadius.circular(HelmRadius.button),
            child: InkWell(
              borderRadius: BorderRadius.circular(HelmRadius.button),
              onTap: _sending ? null : _send,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: _sending
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : Row(
                        children: <Widget>[
                          // ⭐ 2026-12-13 (EXAMS-C) — logo WhatsApp OFFICIEL
                          //    (miroir web OfficialIcons) en filigrane blanc.
                          OfficialIcons.whatsapp(size: 13, fill: Colors.white),
                          const SizedBox(width: 5),
                          const Text(
                            'WhatsApp',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BulletinClassCard extends StatelessWidget {
  const _BulletinClassCard({
    required this.className,
    required this.workflow,
    required this.busy,
    required this.onAction,
  });

  final String className;
  final BulletinWorkflow? workflow;
  final bool busy;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    final BulletinWorkflow? wf = workflow;
    final String status = wf?.currentStatus ?? 'NONE';
    final ({String label, Color bg, Color fg}) badge =
        kWorkflowBadges[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));

    // ⭐ 2026-12-18 (I2) — boutons selon le workflow simplifié en 3 états
    //    (même logique que le WorkflowBar web) : Brouillon → Prêt → Envoyé.
    final List<(String, String, IconData, bool)> actions = <(String, String, IconData, bool)>[];
    if (wf == null || wf.total == 0 || status == 'NONE' || status == 'DRAFT') {
      actions.add(('generate', 'Générer les bulletins', Icons.description, true));
    }
    // ⭐ FIX 2026-12-19 (retour promoteur — « je ne vois pas le bouton Prêt à
    //    être envoyé aux parents » + « les envois restent toujours actifs ») :
    //    · le bouton UNIQUE apparaît dès que la classe a des bulletins non
    //      encore marqués PARENT_SENT (NONE / DRAFT / READY / BLOCKED) —
    //      plus seulement en DRAFT ; l'action director-sign est idempotente ;
    //    · « Envoyer aux parents » reste disponible quand des bulletins sont
    //      encore bloqués/brouillons (même règle que le web PARENT_SENT + BLOCKED).
    if (wf != null && wf.total > 0 && status != 'PARENT_SENT') {
      actions.add(('ready', 'Prêt à être envoyé aux parents', Icons.verified, true));
    }
    if (status == 'READY' || status == 'BLOCKED' ||
        (status == 'PARENT_SENT' && (wf?.blocked ?? 0) > 0)) {
      actions.add(('send', 'Envoyer aux parents', Icons.outgoing_mail, true));
    }
    // ⭐ FIX 2026-12-19 — WhatsApp par élève TOUJOURS disponible dès que la
    //    classe a des bulletins (fin du verrou « wf.ready > 0 » : les envois
    //    doivent rester actifs, même après PARENT_SENT pour renvoyer à un
    //    parent manqué).
    final bool hasWhatsapp = wf != null && wf.total > 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  className,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              StatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg),
            ],
          ),
          const SizedBox(height: 8),
          if (wf != null && wf.total > 0)
            Text(
              '${wf.total} bulletin(s) : ${wf.ready} prêt(s) · '
              '${wf.parentSent} envoyé(s) · ${wf.blocked} bloqué(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500, height: 1.35),
            )
          else
            const Text(
              'Aucun bulletin pour cette période — générez-les pour lancer le workflow.',
              style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          if (actions.isNotEmpty || hasWhatsapp) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final (String, String, IconData, bool) a in actions)
                  MiniActionButton(
                    label: a.$2,
                    icon: a.$3,
                    filled: a.$4,
                    onPressed: busy ? null : () => onAction(a.$1),
                  ),
                // ⭐ 2026-12-13 (EXAMS-C) — bouton « WhatsApp par élève » avec
                //    l'icône officielle (même gabarit que MiniActionButton).
                if (hasWhatsapp)
                  _WhatsappMiniButton(
                    onPressed: busy ? null : () => onAction('whatsapp'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// ⭐ 2026-12-13 (EXAMS-C) — Bouton « WhatsApp par élève » avec le logo
/// WhatsApp OFFICIEL (OfficialIcons.whatsapp — miroir du composant web
/// OfficialIcons.tsx), même gabarit que MiniActionButton (rayon 10, padding,
/// bordure teintée) : la couleur reste le vert WhatsApp officiel.
class _WhatsappMiniButton extends StatelessWidget {
  const _WhatsappMiniButton({required this.onPressed});

  final VoidCallback? onPressed;

  static const Color _kWaGreen = Color(0xFF16A34A);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _kWaGreen.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              OfficialIcons.whatsapp(size: 13),
              const SizedBox(width: 5),
              const Text(
                'WhatsApp par élève',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: _kWaGreen,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barre de sous-onglets Bulletins — labels web exacts :
/// « Bulletin d'évaluation » | « Bulletin trimestriel et annuel » (masqué EN)
/// | « Critères d'envoi » | « Bulletins reçus » (enseignant uniquement).
/// Style web : soulignement bleu sur l'onglet actif (border-b-2 blue-600).
class _SubTabBar extends StatelessWidget {
  const _SubTabBar({
    required this.subTab,
    required this.isEn,
    required this.isTeacher,
    required this.onSelect,
  });

  final int subTab;
  final bool isEn;
  final bool isTeacher;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final List<({int index, String label, IconData icon})> tabs =
        <({int index, String label, IconData icon})>[
      (index: 0, label: "Bulletin d'évaluation", icon: Icons.description_outlined),
      // ⭐ Sous-onglet masqué pour la piste anglophone (EN n'utilise que
      //    « Report Cards »), miroir web.
      if (!isEn)
        (index: 1, label: 'Bulletin trimestriel et annuel', icon: Icons.calculate_outlined),
      (index: 2, label: "Critères d'envoi", icon: Icons.settings_outlined),
      if (isTeacher)
        (index: 3, label: 'Bulletins reçus', icon: Icons.mail_outline),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (final ({int index, String label, IconData icon}) t in tabs)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelect(t.index),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            width: 2,
                            color: subTab == t.index
                                ? const Color(0xFF2563EB)
                                : Colors.transparent,
                          ),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            t.icon,
                            size: 14,
                            color: subTab == t.index
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF64748B),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            t.label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: subTab == t.index
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: subTab == t.index
                                  ? const Color(0xFF1D4ED8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/user_scope.dart';
import '../../../core/export/export_service.dart';
import '../../../core/notifications/whatsapp_link.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Bulletins » (workflow de validation).
// Réplique du WorkflowBar web, PAR CLASSE :
//   Brouillon → Signé Directeur → Chez l'enseignant → Signé Enseignant →
//   Renvoyé au directeur → Envoyés aux parents.
// Actions réelles :
//   • POST /institutional-exams/bulletins/class/:id/generate
//   • POST /institutional-exams/bulletins/class/:id/director-sign
//     ⭐ utilise la signature enregistrée du directeur (module Paramètres
//        web /hr/director-signature) — plus besoin de la redessiner
//   • POST /institutional-exams/bulletins/class/:id/activate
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

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _periodId;

  Map<String, BulletinWorkflow> _workflows = const <String, BulletinWorkflow>{};
  final Set<String> _busy = <String>{};
  /// Signature enregistrée du directeur connecté (peut être null).
  String? _savedSignature;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year),
        _repo!.periods(year),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = res[0] as List<Map<String, dynamic>>;
        _periods = res[1] as List<ExamPeriod>;
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _loading = false;
        if (_classes.isEmpty && _periods.isEmpty) {
          _error = 'Impossible de charger les bulletins — vérifiez la connexion puis réessayez.';
        }
      });
      await _loadWorkflows();
      await _loadSavedSignature();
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
      } else if (action == 'sign') {
        if (_savedSignature == null) {
          setState(() => _busy.remove(wf.classId));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
              'Aucune signature de directeur enregistrée — créez-la dans '
              'Paramètres (UI web) → « Ma signature de directeur », elle sera '
              'alors utilisée automatiquement ici.',
            ),
            backgroundColor: HelmPalette.amber,
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 5),
          ));
          return;
        }
        ok = await repo.directorSignBulletins(wf.classId, periodId, _savedSignature!);
        msg = ok
            ? 'Bulletins signés avec votre signature enregistrée — activez-les pour les enseignants.'
            : 'Signature impossible.';
      } else if (action == 'activate') {
        ok = await repo.activateBulletins(wf.classId, periodId);
        msg = ok ? 'Bulletins activés — distribués aux enseignants titulaires.' : 'Activation impossible.';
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

  /// ⭐ Parité web 2026-12-11 — « Toute la classe » (bouton du workspace web) :
  ///    boucle POST /bulletins/generate-pdf sur chaque élève (même hydratation
  ///    serveur que whatsapp-link), puis UNE feuille de partage avec tous les
  ///    PDF (le web télécharge fichier par fichier dans le navigateur).
  Future<void> _generateAllPdf(
      BulletinWorkflow wf, List<Map<String, dynamic>> students) async {
    if (students.isEmpty) return;
    ExportService.showExportLoader(context,
        'Génération des PDF de la classe ${wf.className}…');
    final List<String> paths = <String>[];
    for (final Map<String, dynamic> st in students) {
      final Uint8List? bytes = await (_repo ??
              ExamsRepository(ref.read(apiClientProvider).dio))
          .bulletinGeneratePdf(<String, dynamic>{
        'studentId': '${st['id']}',
        'periodId': _periodId,
        'scopeLang':
            (ref.read(userScopeProvider)?.locale ?? 'fr').toUpperCase() == 'EN'
                ? 'EN'
                : 'FR',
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
    if (!mounted) return;
    ExportService.hideExportLoader(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(paths.isEmpty
          ? "Aucun bulletin généré — lancez d'abord « Générer les bulletins »."
          : '${paths.length} bulletin(s) généré(s) — sélectionnez l\'application '
              'de partage dans la fenêtre suivante.'),
      backgroundColor: paths.isEmpty ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
    ));
    if (paths.isNotEmpty) await ExportService.shareGeneratedFiles(paths);
  }

  /// ⭐ Feuille « WhatsApp par élève » — parité web (bouton WhatsApp de chaque
  ///    bulletin) : le backend construit le message « Bonjour Monsieur/Madame »
  ///    + PDF archivé et renvoie le lien wa.me pré-rempli.
  Future<void> _openWhatsAppSheet(BulletinWorkflow wf) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String? year = examsAcademicYearId(ref);
    final String periodId = _periodId!;
    if (year == null || year.isEmpty) return;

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
                    const Icon(Icons.chat_bubble_outline,
                        size: 18, color: Color(0xFF16A34A)),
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
                    // ⭐ Parité web 2026-12-11 — bouton « Toute la classe »
                    //    (web : génère le PDF de CHAQUE élève en boucle). Le
                    //    mobile génère tous les bulletins puis ouvre UNE
                    //    feuille de partage avec tous les fichiers.
                    TextButton.icon(
                      onPressed: () => _generateAllPdf(wf, students),
                      icon: const Icon(Icons.print_outlined, size: 14),
                      label: const Text('Toute la classe',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Le message professionnel (« Bonjour Monsieur/Madame ») et le '
                  'lien du PDF visé sont préparés par le serveur — WhatsApp '
                  "s'ouvre pré-rempli, cliquez sur « Envoyer ».",
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500,
                    height: 1.35,
                  ),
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
                                  scopeLang:
                                      ref.read(userScopeProvider)?.locale ?? 'fr',
                                  repo: repo,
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
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 44, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 160, radius: 16),
        ],
      );
    }
    if (_error != null && _classes.isEmpty && _periods.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: FilterRow(
            label: 'Période',
            options: _periods,
            selectedId: _periodId,
            idOf: (dynamic p) => (p as ExamPeriod).id,
            labelOf: (dynamic p) => (p as ExamPeriod).name,
            onSelect: (String id) {
              setState(() => _periodId = id);
              _loadWorkflows();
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
        Expanded(child: _buildList()),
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
}

class _StudentWhatsappRow extends ConsumerStatefulWidget {
  const _StudentWhatsappRow({
    super.key,
    required this.student,
    required this.periodId,
    required this.scopeLang,
    required this.repo,
  });

  final Map<String, dynamic> student;
  final String periodId;
  final String scopeLang;
  final ExamsRepository repo;

  @override
  ConsumerState<_StudentWhatsappRow> createState() => _StudentWhatsappRowState();
}

class _StudentWhatsappRowState extends ConsumerState<_StudentWhatsappRow> {
  bool _sending = false;
  bool _pdfBusy = false;

  /// ⭐ Parité web 2026-12-11 — bouton « Générer PDF » de la fiche bulletin
  ///    (chaque élève, même bouton que le web) : POST /bulletins/generate-pdf
  ///    avec le corps minimal { studentId, periodId, scopeLang } — hydratation
  ///    serveur depuis la ReportCard persistée, PDF Puppeteer identique au
  ///    web, partagé via la feuille système (ExportService).
  Future<void> _generatePdf() async {
    setState(() => _pdfBusy = true);
    final Uint8List? bytes = await widget.repo.bulletinGeneratePdf(<String, dynamic>{
      'studentId': '${widget.student['id']}',
      'periodId': widget.periodId,
      'scopeLang': widget.scopeLang.toUpperCase() == 'EN' ? 'EN' : 'FR',
    });
    if (!mounted) return;
    setState(() => _pdfBusy = false);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
          "Génération impossible — générez d'abord les bulletins de la classe "
          '(module Examens → Bulletins), puis réessayez.',
        ),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final String name =
        '${widget.student['lastName'] ?? ''} ${widget.student['firstName'] ?? ''}'
            .trim()
            .replaceAll(' ', '_');
    await ExportService.shareBytes(
      bytes: bytes,
      fileName: 'bulletin_${name.isEmpty ? 'eleve' : name}_${widget.periodId}.pdf',
      text: 'Bulletin — partagé depuis Academia Helm',
    );
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final Map<String, dynamic>? data = await widget.repo.bulletinWhatsAppLink(<String, dynamic>{
      'studentId': '${widget.student['id']}',
      'periodId': widget.periodId,
      'scopeLang': widget.scopeLang.toUpperCase() == 'EN' ? 'EN' : 'FR',
    });
    if (!mounted) return;
    setState(() => _sending = false);
    final String? url = data?['url'] as String?;
    final bool hasPhone = data?['hasPhone'] == true;
    final String parent = (data?['parentName'] as String?) ?? 'le parent';

    if (data == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
          'Génération impossible — générez d\'abord les bulletins de la classe '
          '(module Examens → Bulletins), puis réessayez.',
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
          Material(
            color: _pdfBusy
                ? HelmPalette.navySite.withValues(alpha: 0.4)
                : HelmPalette.navySite,
            borderRadius: BorderRadius.circular(HelmRadius.button),
            child: InkWell(
              borderRadius: BorderRadius.circular(HelmRadius.button),
              onTap: _pdfBusy ? null : _generatePdf,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: _pdfBusy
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
                          Icon(Icons.picture_as_pdf_outlined,
                              size: 13, color: Colors.white),
                          SizedBox(width: 5),
                          Text(
                            'PDF',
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
                    : const Row(
                        children: <Widget>[
                          Icon(Icons.chat_bubble_outline,
                              size: 13, color: Colors.white),
                          SizedBox(width: 5),
                          Text(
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

    // Boutons d'action selon le statut — même logique que le WorkflowBar web.
    final List<(String, String, IconData, bool)> actions = <(String, String, IconData, bool)>[];
    if (wf == null || wf.total == 0 || status == 'NONE' || status == 'DRAFT') {
      actions.add(('generate', 'Générer les bulletins', Icons.description, true));
    }
    if (status == 'DRAFT') {
      actions.add(('sign', 'Signer (Directeur)', Icons.app_registration, true));
    }
    if (status == 'DIRECTOR_SIGNED') {
      actions.add(('activate', 'Activer — Distribuer aux enseignants', Icons.send, true));
    }
    if (status == 'TEACHER_SIGNED' || status == 'TEACHER_RETURNED') {
      actions.add(('send', 'Envoyer aux parents', Icons.outgoing_mail, true));
    }
    // ⭐ WhatsApp par élève — dès que des bulletins existent (parité web).
    if (wf != null && wf.total > 0 && status != 'NONE' && status != 'DRAFT') {
      actions.add(('whatsapp', 'WhatsApp par élève', Icons.chat_bubble_outline, false));
    }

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
              '${wf.total} bulletin(s) : ${wf.directorSigned} signés · '
              '${wf.teacherDistributed} chez enseignant · ${wf.teacherSigned} signés prof · '
              '${wf.parentSent} envoyés · ${wf.blocked} bloqués',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500, height: 1.35),
            )
          else
            const Text(
              'Aucun bulletin pour cette période — générez-les pour lancer le workflow.',
              style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          if (actions.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: actions
                  .map(((String, String, IconData, bool) a) => MiniActionButton(
                        label: a.$2,
                        icon: a.$3,
                        filled: a.$4,
                        onPressed: busy ? null : () => onAction(a.$1),
                      ))
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }
}

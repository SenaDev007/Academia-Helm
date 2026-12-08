import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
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

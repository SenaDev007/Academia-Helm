import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Validation ».
// Réplique de la page Validation web : les évaluations SOUMISES
// (SUBMITTED) attendent la validation de la direction.
//   • GET  /institutional-exams/evaluations?status=SUBMITTED (scopé niveau+piste)
//   • PATCH /institutional-exams/evaluations/:id/validate
//   • POST  /institutional-exams/evaluations/:id/cancel { reason }
// Une fois VALIDATED, les notes apparaissent au registre et aux bulletins.
// ⭐ ISOLATION : requête scopée schoolLevelId + language (piste déduite du
//    niveau sélectionné à l'ÉTAPE 1 du module) — maternelle ne voit QUE
//    maternelle, nursery QUE nursery, etc.
// ═══════════════════════════════════════════════════════════════════════════

class ExamsValidationTab extends ConsumerStatefulWidget {
  const ExamsValidationTab({super.key});

  @override
  ConsumerState<ExamsValidationTab> createState() => _ExamsValidationTabState();
}

class _ExamsValidationTabState extends ConsumerState<ExamsValidationTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<ExamEvaluation> _pending = const <ExamEvaluation>[];
  final Set<String> _busy = <String>{};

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
    if (scope == null || scope.levelId.isEmpty) {
      setState(() => _loading = false);
      return;
    }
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
      // ⭐ SCOPÉ niveau + piste (miroir getPendingValidations web).
      final List<ExamEvaluation> rows = await _repo!.evaluations(year,
          status: 'SUBMITTED',
          schoolLevelId: scope.levelId,
          language: scope.language);
      if (!mounted) return;
      setState(() {
        _pending = rows;
        _loading = false;
        if (rows.isEmpty) {
          // Peut être un échec réseau silencieux OU réellement vide.
          _error = null;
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

  Future<void> _act(ExamEvaluation ev, String action) async {
    final ExamsRepository repo = _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    if (action == 'cancel') {
      final String? reason = await _promptReason();
      if (reason == null || !mounted) return;
      setState(() => _busy.add(ev.id));
      final bool ok = await repo.cancelEvaluation(ev.id, reason);
      if (!mounted) return;
      setState(() => _busy.remove(ev.id));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'Évaluation annulée.' : 'Annulation impossible.'),
        backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      if (ok) await _load();
      return;
    }
    setState(() => _busy.add(ev.id));
    final bool ok = await repo.validateEvaluation(ev.id);
    if (!mounted) return;
    setState(() => _busy.remove(ev.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Évaluation validée — les notes sont désormais visibles au registre des notes et aux bulletins.'
          : 'Validation impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _load();
  }

  Future<String?> _promptReason() async {
    final TextEditingController ctrl = TextEditingController();
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Motif du renvoi', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Ex : notes incomplètes, barème non conforme…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Retour')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Confirmer', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    return (reason == null || reason.isEmpty) ? null : reason;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 88, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(
            title: 'Évaluations soumises — à valider',
            trailing: Text(
              '${_pending.length}',
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite500),
            ),
          ),
          if (_pending.isEmpty)
            const EmptyState(
              message:
                  'Aucune évaluation en attente de validation — tout est déjà traité pour cette année.',
              icon: Icons.verified_outlined,
            )
          else
            ..._pending.map((ExamEvaluation ev) {
              final bool busy = _busy.contains(ev.id);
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
                            ev.displayTitle,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                        evalStatusBadge(ev.status),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${ev.className == null ? 'Classe' : translateClassName(ev.className)} · ${ev.subjectName ?? 'Matière'} · '
                      '${ev.evaluationTypeName ?? 'Évaluation'} · barème /${ev.maxScore % 1 == 0 ? ev.maxScore.toInt() : ev.maxScore}',
                      style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        MiniActionButton(
                          label: 'Valider les notes',
                          icon: Icons.check_circle,
                          color: HelmPalette.emeraldDeep,
                          filled: true,
                          onPressed: busy ? null : () => _act(ev, 'validate'),
                        ),
                        const SizedBox(width: 8),
                        MiniActionButton(
                          label: 'Renvoyer (annuler)',
                          icon: Icons.close,
                          color: HelmPalette.crimson500,
                          onPressed: busy ? null : () => _act(ev, 'cancel'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

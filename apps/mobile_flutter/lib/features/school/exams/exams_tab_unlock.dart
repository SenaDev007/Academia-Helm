import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Déverrouillage ».
// Réplique de la page UnlockRequests web : demandes de déverrouillage de
// saisie émises par les enseignants (évaluation verrouillée / corrigée).
//   • GET    /institutional-exams/unlock-requests
//   • PATCH  /institutional-exams/unlock-requests/:id/approve
//   • PATCH  /institutional-exams/unlock-requests/:id/reject   (motif obligatoire)
//
// ⭐ 2026-12-10 — Corrections du flux demandé par la direction :
//   1. approve/reject passent en PATCH (l'ancien POST recevait un 404 —
//      le directeur ne pouvait rien traiter depuis le mobile).
//   2. Le rejet exige un motif (backend : reviewComment ≥ 5 caractères) —
//      boîte de dialogue de saisie obligatoire.
//   3. Cartes enrichies : demandeur, matière, période, élèves concernés —
//      parité avec la page web.
//   4. Rafraîchissement automatique toutes les 30 s : une demande envoyée
//      par un enseignant apparaît ici sans manipulation manuelle.
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kDate = DateFormat('dd/MM/yyyy HH:mm');

class ExamsUnlockTab extends ConsumerStatefulWidget {
  const ExamsUnlockTab({super.key});

  @override
  ConsumerState<ExamsUnlockTab> createState() => _ExamsUnlockTabState();
}

class _ExamsUnlockTabState extends ConsumerState<ExamsUnlockTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  List<UnlockRequest> _requests = const <UnlockRequest>[];
  final Set<String> _busy = <String>{};
  Timer? _autoRefresh;

  @override
  void initState() {
    super.initState();
    _load();
    // ⭐ Auto-refresh 30 s — la demande d'un enseignant arrive ici « en direct ».
    _autoRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_loading && _busy.isEmpty) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _autoRefresh?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<UnlockRequest> rows = await _repo!.unlockRequests(year);
      if (!mounted) return;
      setState(() {
        _requests = rows;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Approbation directe — réouvre la saisie pour l'enseignant.
  Future<void> _approve(UnlockRequest r) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    setState(() => _busy.add(r.id));
    final bool ok = await repo.approveUnlock(r.id);
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Demande approuvée — l\u2019enseignant peut maintenant corriger ses notes.'
          : 'Action impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _load();
  }

  /// Rejet — motif OBLIGATOIRE (backend : reviewComment ≥ 5 caractères).
  Future<void> _reject(UnlockRequest r) async {
    final String? comment = await _askRejectReason(r);
    if (comment == null) return; // annulé
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    setState(() => _busy.add(r.id));
    final bool ok = await repo.rejectUnlock(r.id, comment: comment);
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Demande rejetée — l\u2019enseignant verra votre motif.'
          : 'Action impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _load();
  }

  Future<String?> _askRejectReason(UnlockRequest r) {
    final TextEditingController ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Motif du rejet',
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Indiquez à l\u2019enseignant pourquoi la demande de '
              'déverrouillage « ${r.evaluationTitle ?? 'Évaluation'} » '
              'est rejetée (minimum 5 caractères).',
              style: const TextStyle(
                  fontSize: 12,
                  color: HelmPalette.graphite700,
                  height: 1.45),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLines: 3,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Ex : Les notes sont cohérentes, aucune '
                    'correction nécessaire…',
                hintStyle: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler',
                style: TextStyle(color: HelmPalette.graphite700)),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: ctrl,
            builder: (BuildContext _, TextEditingValue v, Widget? __) {
              final bool valid = v.text.trim().length >= 5;
              return TextButton(
                onPressed: valid
                    ? () => Navigator.of(ctx).pop(v.text.trim())
                    : null,
                child: Text('Rejeter la demande',
                    style: TextStyle(
                        color: valid
                            ? HelmPalette.crimson500
                            : HelmPalette.borderInput,
                        fontWeight: FontWeight.w800)),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 92, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final List<UnlockRequest> pending = _requests
        .where((UnlockRequest r) => r.status.toUpperCase() == 'PENDING')
        .toList();
    final List<UnlockRequest> done = _requests
        .where((UnlockRequest r) => r.status.toUpperCase() != 'PENDING')
        .toList();

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const SectionHeader(title: 'Demandes en attente'),
          if (pending.isEmpty)
            const EmptyState(
              message: 'Aucune demande de déverrouillage en attente.',
              icon: Icons.lock_open_outlined,
            )
          else
            ...pending.map(_RequestCard),
          if (done.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            const SectionHeader(title: 'Historique'),
            ...done.map(_HistoryCard),
          ],
        ],
      ),
    );
  }

  Widget _RequestCard(UnlockRequest r) {
    final bool busy = _busy.contains(r.id);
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
                  r.evaluationTypeName ?? r.evaluationTitle ?? 'Évaluation',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              const StatusBadge(
                label: 'En attente',
                bg: Color(0xFFFEF3C7),
                fg: Color(0xFF92400E),
              ),
            ],
          ),
          if (r.className != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                <String>[
                  if (r.className != null) r.className!,
                  if (r.subjectName != null) r.subjectName!,
                  if (r.periodName != null) r.periodName!,
                ].join(' · '),
                style: const TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500),
              ),
            ),
          if (r.requestedByName != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.person_outline,
                      size: 12, color: HelmPalette.graphite500),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Demandé par ${r.requestedByName}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10, color: HelmPalette.graphite500),
                    ),
                  ),
                ],
              ),
            ),
          if (r.studentNames != null && r.studentNames!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                'Élèves : ${r.studentNames}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500),
              ),
            ),
          if (r.reason != null && r.reason!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                r.reason!,
                style: const TextStyle(
                  fontSize: 11,
                  color: HelmPalette.graphite700,
                  fontStyle: FontStyle.italic,
                  height: 1.35,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              MiniActionButton(
                label: 'Approuver',
                icon: Icons.check,
                color: HelmPalette.emeraldDeep,
                filled: true,
                onPressed: busy ? null : () => _approve(r),
              ),
              const SizedBox(width: 8),
              MiniActionButton(
                label: 'Rejeter',
                icon: Icons.close,
                color: HelmPalette.crimson500,
                onPressed: busy ? null : () => _reject(r),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _HistoryCard(UnlockRequest r) {
    final bool approved = r.status.toUpperCase() == 'APPROVED';
    DateTime? d = DateTime.tryParse(r.createdAt);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            approved ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 16,
            color: approved ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  r.evaluationTypeName ?? r.evaluationTitle ?? 'Évaluation',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  '${r.className ?? ''}'
                  '${r.requestedByName != null ? ' · ${r.requestedByName}' : ''}'
                  '${d != null ? ' · ${_kDate.format(d)}' : ''}',
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (r.reviewComment != null && r.reviewComment!.isNotEmpty)
                  Text(
                    'Réponse : ${r.reviewComment}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5,
                        color: HelmPalette.graphite500,
                        fontStyle: FontStyle.italic),
                  ),
              ],
            ),
          ),
          StatusBadge(
            label: approved ? 'Approuvée' : 'Rejetée',
            bg: approved ? const Color(0xFFDCFCE7) : const Color(0xFFFFE4E6),
            fg: approved ? const Color(0xFF166534) : const Color(0xFF9F1239),
          ),
        ],
      ),
    );
  }
}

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
//   • GET  /institutional-exams/unlock-requests
//   • POST /institutional-exams/unlock-requests/:id/approve
//   • POST /institutional-exams/unlock-requests/:id/reject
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() => _loading = false);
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

  Future<void> _act(UnlockRequest r, bool approve) async {
    final ExamsRepository repo = _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    setState(() => _busy.add(r.id));
    final bool ok = approve ? await repo.approveUnlock(r.id) : await repo.rejectUnlock(r.id);
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (approve ? 'Demande approuvée — la saisie est réouverte.' : 'Demande rejetée.')
          : 'Action impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _load();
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
    final List<UnlockRequest> pending =
        _requests.where((UnlockRequest r) => r.status.toUpperCase() == 'PENDING').toList();
    final List<UnlockRequest> done =
        _requests.where((UnlockRequest r) => r.status.toUpperCase() != 'PENDING').toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(title: 'Demandes en attente'),
          if (pending.isEmpty)
            const EmptyState(
              message: 'Aucune demande de déverrouillage en attente.',
              icon: Icons.lock_open_outlined,
            )
          else
            ...pending.map(_RequestCard.new),
          if (done.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            SectionHeader(title: 'Historique'),
            ...done.map(_HistoryCard.new),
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
                  r.evaluationTitle ?? 'Évaluation',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              StatusBadge(
                label: 'En attente',
                bg: const Color(0xFFFEF3C7),
                fg: const Color(0xFF92400E),
              ),
            ],
          ),
          if (r.className != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                r.className!,
                style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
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
                onPressed: busy ? null : () => _act(r, true),
              ),
              const SizedBox(width: 8),
              MiniActionButton(
                label: 'Rejeter',
                icon: Icons.close,
                color: HelmPalette.crimson500,
                onPressed: busy ? null : () => _act(r, false),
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
                  r.evaluationTitle ?? 'Évaluation',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                Text(
                  '${r.className ?? ''}${d != null ? ' · ${_kDate.format(d)}' : ''}',
                  style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Validation Direction »
// (ControlWorkspace.tsx → DirectorPedagogyControl.tsx web).
//   • GET /pedagogy-space/director/pending-cahier-journals
//   • GET /pedagogy-space/director/pending-fiches
//   • GET /pedagogy-space/director/pending-registers
//   • GET /pedagogy-space/director/pending-evaluations
//   • GET /pedagogy-space/director/pending-cahier-textes
//   • GET /pedagogy-space/director/pedagogy-dashboard (compteurs d'en-tête)
// Filtres statut (En attente / Validés / Rejetés) — mapping exact du web.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyValidationTab extends ConsumerStatefulWidget {
  const PedagogyValidationTab({super.key, this.isEnglishTrack = false});

  /// Piste anglophone (`/app/pedagogy/control-en`) — mêmes endpoints.
  final bool isEnglishTrack;

  @override
  ConsumerState<PedagogyValidationTab> createState() =>
      _PedagogyValidationTabState();
}

class _PedagogyValidationTabState extends ConsumerState<PedagogyValidationTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  PedaDirectorCounts _counts = const PedaDirectorCounts.zero();
  List<PedaPendingDoc> _docs = const <PedaPendingDoc>[];
  String _status = 'SUBMITTED';
  String _kind = '';

  /// Catégories de documents (paths `pending-<kind>` du backend).
  static const List<(String, String)> _kinds = <(String, String)>[
    ('', 'Tous les documents'),
    ('cahier-journals', 'Cahier journal'),
    ('fiches', 'Fiches pédagogiques'),
    ('registers', 'Registres d\u2019appel'),
    ('evaluations', 'Évaluations mensuelles'),
    ('cahier-textes', 'Cahiers de textes'),
  ];

  static const List<(String, String)> _statuses = <(String, String)>[
    ('SUBMITTED', 'En attente'),
    ('VALIDATED', 'Validés'),
    ('REJECTED', 'Rejetés'),
    ('ALL', 'Tous les statuts'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final PedagogyRepository repo = _repo!;
      final List<String> kinds = _kind.isEmpty
          ? _kinds.skip(1).map(((String, String) e) => e.$1).toList()
          : <String>[_kind];
      final List<List<PedaPendingDoc>> lists = await Future.wait(
        kinds.map((String k) =>
            repo.pendingDocs(yearId, k, status: _status)).toList(),
      );
      final Map<String, dynamic>? dash = await repo.directorPedagogyDashboard(yearId);
      if (!mounted) return;
      setState(() {
        _counts = dash is Map<String, dynamic>
            ? PedaDirectorCounts.fromJson(dash)
            : const PedaDirectorCounts.zero();
        _docs = lists.expand((List<PedaPendingDoc> l) => l).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final bool en = widget.isEnglishTrack;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Compteurs d'en-tête (mapping exact du dashboard direction) ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: en ? 'Pending' : 'En attente',
                  value: '${_counts.totalPending}',
                  sub: en ? 'Documents to review' : 'Documents à contrôler',
                  icon: Icons.pending_actions_outlined,
                  bg: const Color(0xFFDBEAFE),
                  fg: const Color(0xFF1E40AF),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: en ? 'Validated' : 'Validés',
                  value: '${_counts.totalValidated}',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFDCFCE7),
                  fg: const Color(0xFF166534),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: en ? 'Rejected' : 'Rejetés',
                  value: '${_counts.totalRejected}',
                  icon: Icons.cancel_outlined,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Filtre statut (mapping exact du web) ──
          PedaFilterRow(
            label: en ? 'STATUS' : 'STATUT',
            options: en
                ? const <(String, String)>[
                    ('SUBMITTED', 'Pending'),
                    ('VALIDATED', 'Validated'),
                    ('REJECTED', 'Rejected'),
                    ('ALL', 'All'),
                  ]
                : _statuses,
            selectedId: _status,
            onSelect: (String id) {
              setState(() => _status = id);
              _load();
            },
          ),
          const SizedBox(height: 10),

          // ── Filtre type de document ──
          PedaFilterRow(
            label: en ? 'DOCUMENT TYPE' : 'TYPE DE DOCUMENT',
            options: _kinds,
            selectedId: _kind,
            onSelect: (String id) {
              setState(() => _kind = id);
              _load();
            },
          ),
          const SizedBox(height: 14),

          // ── Liste des documents ──
          PedaSectionHeader(
              title: en ? 'Documents' : 'Documents pédagogiques',
              trailing: PedaStatusBadge(
                label: '${_docs.length}',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (_docs.isEmpty)
            PedaEmptyState(
              message: en
                  ? 'No document for this filter — teacher submissions appear '
                      'here for review.'
                  : 'Aucun document pour ce filtre — les documents soumis par '
                      'les enseignants apparaissent ici pour contrôle.',
              icon: Icons.fact_check_outlined,
            )
          else
            ..._docs.take(30).map(_PendingDocTile.new),
        ],
      ),
    );
  }
}

/// Tuile document soumis — type, titre, enseignant, classe, statut, date.
class _PendingDocTile extends StatelessWidget {
  const _PendingDocTile(this.doc);

  final PedaPendingDoc doc;

  @override
  Widget build(BuildContext context) {
    final bool pending = doc.status == 'SUBMITTED';
    final bool rejected = doc.status == 'REJECTED';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: pending
              ? const Color(0xFF1E40AF).withValues(alpha: 0.35)
              : rejected
                  ? const Color(0xFF9F1239).withValues(alpha: 0.35)
                  : const Color(0xFF166534).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  doc.title ?? kPedaDocTypeLabels[doc.type] ?? 'Document',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              pedaBadge(kPedaDocStatusBadges, doc.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            kPedaDocTypeLabels[doc.type] ?? doc.type,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1D4ED8),
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${doc.teacherName ?? '—'}'
            '${doc.className != null ? ' · ${doc.className}' : ''}'
            '${doc.levelName != null ? ' · ${doc.levelName}' : ''}'
            ' · ${pedaDate(doc.submittedAt)}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

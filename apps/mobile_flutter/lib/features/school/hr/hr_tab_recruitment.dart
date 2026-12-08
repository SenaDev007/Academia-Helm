import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recrutement » (RecruitmentWorkspace web).
// Pipeline : offres d'emploi (GET /hr/recruitment/jobs), candidats
// (GET /hr/recruitment/candidates), entretiens (GET /hr/recruitment/interviews).
// ═══════════════════════════════════════════════════════════════════════════

class HrRecruitmentTab extends ConsumerStatefulWidget {
  const HrRecruitmentTab({super.key});

  @override
  ConsumerState<HrRecruitmentTab> createState() => _HrRecruitmentTabState();
}

class _HrRecruitmentTabState extends ConsumerState<HrRecruitmentTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrRecruitmentItem> _jobs = const <HrRecruitmentItem>[];
  List<HrRecruitmentItem> _candidates = const <HrRecruitmentItem>[];
  List<HrRecruitmentItem> _interviews = const <HrRecruitmentItem>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrRecruitmentItem> jobs =
          await _repo!.recruitmentJobs(tenantId);
      final List<HrRecruitmentItem> candidates =
          await _repo!.recruitmentCandidates(tenantId);
      final List<HrRecruitmentItem> interviews =
          await _repo!.recruitmentInterviews(tenantId);
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _candidates = candidates;
        _interviews = interviews;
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
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Compteurs pipeline ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Offres ouvertes',
                  value:
                      '${_jobs.where((HrRecruitmentItem j) => j.status.toUpperCase() == 'OPEN').length}',
                  icon: Icons.work_outline,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Candidats',
                  value: '${_candidates.length}',
                  icon: Icons.person_search_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Entretiens',
                  value: '${_interviews.length}',
                  icon: Icons.forum_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Offres d'emploi ──
          HrSectionHeader(title: 'Offres d\u2019emploi'),
          if (_jobs.isEmpty)
            const HrEmptyState(
              message: 'Aucune offre d\u2019emploi publiée pour l\u2019instant.',
              icon: Icons.work_off_outlined,
            )
          else
            ..._jobs.take(10).map(_JobTile.new),
          const SizedBox(height: 14),

          // ── Candidats ──
          HrSectionHeader(title: 'Candidats'),
          if (_candidates.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune candidature reçue — les candidatures issues du portail '
                  'carrière apparaissent ici.',
              icon: Icons.person_off_outlined,
            )
          else
            ..._candidates.take(10).map(_CandidateTile.new),
          const SizedBox(height: 14),

          // ── Entretiens ──
          HrSectionHeader(title: 'Entretiens programmés'),
          if (_interviews.isEmpty)
            const HrEmptyState(
              message: 'Aucun entretien programmé.',
              icon: Icons.event_busy_outlined,
            )
          else
            ..._interviews.take(10).map(_InterviewTile.new),
        ],
      ),
    );
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile(this.job);

  final HrRecruitmentItem job;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.work_outline,
                size: 15, color: Color(0xFF1D4ED8)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  job.title ?? 'Offre d\u2019emploi',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (job.position != null)
                  Text(
                    job.position!,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          hrBadge(kRecruitmentStatusBadges, job.status.toUpperCase()),
        ],
      ),
    );
  }
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile(this.c);

  final HrRecruitmentItem c;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              color: Color(0xFFFEF3C7),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_outline,
                size: 15, color: Color(0xFFB45309)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  c.staffName ?? c.title ?? 'Candidat',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (c.position != null)
                  Text(
                    'Poste visé : ${c.position}',
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          hrBadge(kRecruitmentStatusBadges, c.status.toUpperCase()),
        ],
      ),
    );
  }
}

class _InterviewTile extends StatelessWidget {
  const _InterviewTile(this.i);

  final HrRecruitmentItem i;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.forum_outlined,
                size: 15, color: Color(0xFF047857)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  i.staffName ?? i.title ?? 'Entretien',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (i.createdAt != null)
                  Text(
                    hrDate(i.createdAt),
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          hrBadge(kRecruitmentStatusBadges, i.status.toUpperCase()),
        ],
      ),
    );
  }
}

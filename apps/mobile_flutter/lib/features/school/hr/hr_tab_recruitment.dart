import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recrutement » (RecruitmentWorkspace web).
//   • GET    /hr/recruitment/jobs | candidates | interviews | applications
//   • POST   /hr/recruitment/jobs              — publier une offre
//   • PUT    /hr/recruitment/jobs/:id[/deactivate|/republish] + DELETE
//   • PUT    /hr/recruitment/applications/:id/status — pipeline candidatures
//   • POST   /hr/recruitment/interviews        — programmer un entretien
//   • DELETE /hr/recruitment/interviews/:id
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
  List<HrApplicationItem> _applications = const <HrApplicationItem>[];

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
      final List<HrApplicationItem> applications =
          await _repo!.recruitmentApplications(tenantId);
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _candidates = candidates;
        _interviews = interviews;
        _applications = applications;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _fail(Object e) {
    if (mounted) {
      hrToast(context,
          e is ApiException ? e.message : 'L\'opération a échoué. Réessayez.',
          error: true);
    }
  }

  // ── Offres ──
  Future<void> _openJobSheet({HrRecruitmentItem? job}) async {
    await hrShowSheet(
      context,
      builder: (_) => _JobFormSheet(
        job: job,
        onSubmit: (Map<String, dynamic> payload) async {
          if (job == null) {
            await _repo!.createJob(payload);
            if (mounted) hrToast(context, 'Offre d\u2019emploi publiée.');
          } else {
            await _repo!.updateJob(job.id, payload);
            if (mounted) hrToast(context, 'Offre mise à jour.');
          }
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  Future<void> _jobLifecycle(HrRecruitmentItem job, {required bool republish}) async {
    if (republish) {
      try {
        await _repo!.republishJob(job.id);
        if (mounted) hrToast(context, 'Offre republiée.');
        _load();
      } on ApiException catch (e) {
        _fail(e);
      } catch (e) {
        _fail(e);
      }
      return;
    }
    final bool ok = await hrConfirm(
      context,
      title: 'Clôturer l\u2019offre',
      message: '« ${job.title ?? 'Offre'} » ne sera plus visible sur le portail '
          'carrière. Vous pourrez la republier plus tard.',
      confirmLabel: 'Clôturer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deactivateJob(job.id);
      if (mounted) hrToast(context, 'Offre clôturée.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _deleteJob(HrRecruitmentItem job) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer l\u2019offre',
      message: '« ${job.title ?? 'Offre'} » sera supprimée définitivement.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteJob(job.id);
      if (mounted) hrToast(context, 'Offre supprimée.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Candidatures : changement de statut (+ note de review) ──
  Future<void> _openStatusSheet(HrApplicationItem app) async {
    await hrShowSheet(
      context,
      builder: (_) => _ApplicationStatusSheet(
        application: app,
        onSubmit: (String status, String? review) async {
          await _repo!.updateApplicationStatus(app.id, status: status, review: review);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Candidature mise à jour : $status.');
          _load();
        },
      ),
    );
  }

  // ── Entretiens ──
  Future<void> _openInterviewSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _InterviewFormSheet(
        candidates: _candidates,
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createInterview(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Entretien programmé.');
          _load();
        },
      ),
    );
  }

  Future<void> _deleteInterview(HrRecruitmentItem i) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer l\u2019entretien',
      message: 'L\'entretien ${i.staffName ?? i.title ?? ''} sera annulé.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteInterview(i.id);
      if (mounted) hrToast(context, 'Entretien supprimé.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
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
                      '${_jobs.where((HrRecruitmentItem j) => j.status.toUpperCase() == 'OPEN' || j.status.toUpperCase() == 'PUBLIÉE').length}',
                  icon: Icons.work_outline,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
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

          // ── Actions ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Publier une offre',
                    icon: Icons.work_outline,
                    height: 44,
                    onPressed: () => _openJobSheet(),
                  ),
                ),
                const SizedBox(width: 8),
                _OutlinedAction(
                  label: 'Programmer un entretien',
                  icon: Icons.event_outlined,
                  onTap: _openInterviewSheet,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Offres d'emploi ──
          HrSectionHeader(title: 'Offres d\u2019emploi'),
          if (_jobs.isEmpty)
            const HrEmptyState(
              message: 'Aucune offre d\u2019emploi publiée — publiez la première '
                  'avec « Publier une offre ».',
              icon: Icons.work_off_outlined,
            )
          else
            for (int i = 0; i < _jobs.length && i < 10; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _JobTile(
                  job: _jobs[i],
                  onEdit: () => _openJobSheet(job: _jobs[i]),
                  onDeactivate: () => _jobLifecycle(_jobs[i], republish: false),
                  onRepublish: () => _jobLifecycle(_jobs[i], republish: true),
                  onDelete: () => _deleteJob(_jobs[i]),
                ),
              ),
          const SizedBox(height: 14),

          // ── Candidatures (pipeline) ──
          HrSectionHeader(title: 'Candidatures'),
          if (_applications.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune candidature reçue — les candidatures issues du portail '
                  'carrière apparaissent ici.',
              icon: Icons.person_off_outlined,
            )
          else
            for (int i = 0; i < _applications.length && i < 10; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _ApplicationTile(
                  app: _applications[i],
                  onStatus: () => _openStatusSheet(_applications[i]),
                ),
              ),
          const SizedBox(height: 14),

          // ── Entretiens programmés ──
          HrSectionHeader(title: 'Entretiens programmés'),
          if (_interviews.isEmpty)
            const HrEmptyState(
              message: 'Aucun entretien programmé — programmez-en un avec '
                  '« Programmer un entretien ».',
              icon: Icons.event_busy_outlined,
            )
          else
            for (int i = 0; i < _interviews.length && i < 10; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _InterviewTile(
                  i: _interviews[i],
                  onDelete: () => _deleteInterview(_interviews[i]),
                ),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton contour (actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _OutlinedAction extends StatelessWidget {
  const _OutlinedAction({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile offre d'emploi (publiée / clôturée / supprimée / éditée).
// ─────────────────────────────────────────────────────────────────────────────
class _JobTile extends StatelessWidget {
  const _JobTile({
    required this.job,
    required this.onEdit,
    required this.onDeactivate,
    required this.onRepublish,
    required this.onDelete,
  });

  final HrRecruitmentItem job;
  final VoidCallback onEdit;
  final VoidCallback onDeactivate;
  final VoidCallback onRepublish;
  final VoidCallback onDelete;

  bool get _isOpen {
    final String s = job.status.toUpperCase();
    return s == 'OPEN' || s == 'PUBLIÉE' || s == 'BROUILLON';
  }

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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.work_outline,
                size: 15, color: HelmPalette.navy700),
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
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Modifier',
                        icon: Icons.edit_outlined,
                        onTap: onEdit),
                    if (_isOpen)
                      HrActionChip(
                          label: 'Clôturer',
                          icon: Icons.lock_outline,
                          danger: true,
                          onTap: onDeactivate)
                    else
                      HrActionChip(
                          label: 'Republier',
                          icon: Icons.campaign_outlined,
                          onTap: onRepublish),
                    HrActionChip(
                        label: 'Supprimer',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: onDelete),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kRecruitmentStatusBadges, job.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile candidature — statut pipeline changeable (PUT applications/:id/status).
// ─────────────────────────────────────────────────────────────────────────────
class _ApplicationTile extends StatelessWidget {
  const _ApplicationTile({required this.app, required this.onStatus});

  final HrApplicationItem app;
  final VoidCallback onStatus;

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
        crossAxisAlignment: CrossAxisAlignment.start,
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
                  app.candidateName ?? 'Candidat',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (app.jobTitle != null)
                  Text(
                    'Poste visé : ${app.jobTitle}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                if (app.review != null && app.review!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      app.review!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontStyle: FontStyle.italic,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                HrActionChip(
                    label: 'Changer le statut',
                    icon: Icons.tune_outlined,
                    onTap: onStatus),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kApplicationStatusBadges, app.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile entretien (suppression).
// ─────────────────────────────────────────────────────────────────────────────
class _InterviewTile extends StatelessWidget {
  const _InterviewTile({required this.i, required this.onDelete});

  final HrRecruitmentItem i;
  final VoidCallback onDelete;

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
        crossAxisAlignment: CrossAxisAlignment.start,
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
                const SizedBox(height: 6),
                HrActionChip(
                    label: 'Annuler',
                    icon: Icons.delete_outline,
                    danger: true,
                    onTap: onDelete),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kRecruitmentStatusBadges, i.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « offre d'emploi » (Create/UpdateJobDto).
// ─────────────────────────────────────────────────────────────────────────────
class _JobFormSheet extends StatefulWidget {
  const _JobFormSheet({required this.onSubmit, this.job});

  final HrRecruitmentItem? job;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_JobFormSheet> createState() => _JobFormSheetState();
}

class _JobFormSheetState extends State<_JobFormSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.job?.title ?? '');
  late final TextEditingController _department =
      TextEditingController(text: widget.job?.position ?? '');
  late final TextEditingController _description = TextEditingController();
  String _contractType = 'CDI';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'L\u2019intitulé du poste est obligatoire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final String? description =
        _description.text.trim().isEmpty ? null : _description.text.trim();
    try {
      await widget.onSubmit(<String, dynamic>{
        'title': _title.text.trim(),
        'department': _department.text.trim().isEmpty ? null : _department.text.trim(),
        // En édition, on n'écrase la description que si elle a été resaisie
        // (le champ démarre vide — la valeur serveur est conservée sinon).
        if (widget.job == null || description != null) 'description': description,
        'contractType': _contractType,
        if (widget.job == null) 'status': 'PUBLIÉE',
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\u2019enregistrement de l\u2019offre.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.job == null ? 'Publier une offre d\u2019emploi' : 'Modifier l\u2019offre',
      subtitle: 'L\u2019offre est visible sur le portail carrière publique',
      submitLabel: widget.job == null ? 'Publier l\u2019offre' : 'Enregistrer',
      submitIcon: Icons.campaign_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrField(label: 'Intitulé du poste', controller: _title, hint: 'Ex. : Enseignant des matières scientifiques'),
        HrField(label: 'Département', controller: _department, hint: 'Ex. : Secondaire'),
        HrSelectField(
          label: 'Type de contrat',
          value: _contractType,
          options: const <(String, String)>[
            ('CDI', 'CDI'),
            ('CDD', 'CDD'),
            ('VACATAIRE', 'Vacataire'),
            ('STAGE', 'Stage'),
            ('CONSULTANT', 'Consultant'),
            ('PRESTATION', 'Prestation de service'),
          ],
          onChanged: (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrField(
          label: 'Description / missions',
          controller: _description,
          maxLines: 4,
          hint: 'Missions principales, profil recherché…',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « statut de candidature » (UpdateApplicationStatusDto).
// ─────────────────────────────────────────────────────────────────────────────
class _ApplicationStatusSheet extends StatefulWidget {
  const _ApplicationStatusSheet({required this.application, required this.onSubmit});

  final HrApplicationItem application;
  final Future<void> Function(String status, String? review) onSubmit;

  @override
  State<_ApplicationStatusSheet> createState() => _ApplicationStatusSheetState();
}

class _ApplicationStatusSheetState extends State<_ApplicationStatusSheet> {
  String _status = 'EN_COURS';
  final TextEditingController _review = TextEditingController();
  bool _loading = false;
  String? _error;

  static const List<(String, String)> _statuses = <(String, String)>[
    ('NOUVEAU', 'Nouveau'),
    ('EN_COURS', 'En cours d\u2019examen'),
    ('ENTRETIEN', 'Entretien'),
    ('TEST', 'Test'),
    ('ÉLIGIBLE', 'Éligible (préparer le contrat)'),
    ('EMBAUCHÉ', 'Embauché'),
    ('REJETÉ', 'Rejeté'),
  ];

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.onSubmit(
        _status,
        _review.text.trim().isEmpty ? null : _review.text.trim(),
      );
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la mise à jour.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Statut de la candidature',
      subtitle:
          '${widget.application.candidateName ?? 'Candidat'} · ${widget.application.jobTitle ?? '—'}',
      submitLabel: 'Enregistrer le statut',
      submitIcon: Icons.tune_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Nouveau statut',
          value: _status,
          options: _statuses,
          onChanged: (String? v) => setState(() => _status = v ?? 'EN_COURS'),
        ),
        HrField(
          label: 'Note interne',
          controller: _review,
          maxLines: 3,
          hint: 'Appréciation, prochaine étape… (facultatif)',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « entretien » (CreateInterviewDto).
// ─────────────────────────────────────────────────────────────────────────────
class _InterviewFormSheet extends StatefulWidget {
  const _InterviewFormSheet({required this.candidates, required this.onSubmit});

  final List<HrRecruitmentItem> candidates;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_InterviewFormSheet> createState() => _InterviewFormSheetState();
}

class _InterviewFormSheetState extends State<_InterviewFormSheet> {
  String? _candidateId;
  String _type = 'RH';
  final TextEditingController _date = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _time = TextEditingController(text: '10:00');
  final TextEditingController _evaluator = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_candidateId == null || _candidateId!.isEmpty) {
      setState(() => _error = 'Sélectionnez le candidat.');
      return;
    }
    if (_evaluator.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez l\u2019évaluateur.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'candidateId': _candidateId,
        'type': _type,
        'date': _date.text.trim(),
        'time': _time.text.trim(),
        'format': 'PRÉSENTIEL',
        'evaluator': _evaluator.text.trim(),
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la programmation de l\u2019entretien.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Programmer un entretien',
      subtitle: 'Le candidat est notifié par e-mail (comme le web)',
      submitLabel: 'Programmer',
      submitIcon: Icons.event_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Candidat',
          value: _candidateId,
          options: widget.candidates
              .map((HrRecruitmentItem c) => (c.id, c.staffName ?? c.title ?? 'Candidat'))
              .toList(),
          onChanged: (String? v) => setState(() => _candidateId = v),
        ),
        HrSelectField(
          label: 'Type d\u2019entretien',
          value: _type,
          options: const <(String, String)>[
            ('RH', 'Ressources humaines'),
            ('TECHNIQUE', 'Technique'),
            ('DIRECTION', 'Direction'),
            ('PEDAGOGIQUE', 'Pédagogique'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'RH'),
        ),
        HrDateField(label: 'Date', controller: _date),
        HrField(label: 'Heure', controller: _time, hint: 'HH:mm'),
        HrField(label: 'Évaluateur', controller: _evaluator, hint: 'Nom de l\u2019évaluateur'),
      ],
    );
  }
}

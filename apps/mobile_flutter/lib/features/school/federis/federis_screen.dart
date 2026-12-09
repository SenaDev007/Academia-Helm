import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'federis_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module « Patronats & Examens fédérés » — réplique de SchoolPatronatsPage
// + SchoolSupervisorsTab (web, Academia Federis).
//   Onglet 1 « Rattachements » : validation/refus/suspension des demandes de
//     rattachement des patronats (CEP, BEPC, Baccalauréat, CAP).
//   Onglet 2 « Surveillants » : demandes reçues (sélection + envoi des
//     enseignants) et affectations reçues (centre, salle, poste) avec
//     notification des enseignants.
// ═══════════════════════════════════════════════════════════════════════════

class FederisModuleScreen extends ConsumerStatefulWidget {
  const FederisModuleScreen({super.key});

  @override
  ConsumerState<FederisModuleScreen> createState() => _FederisModuleScreenState();
}

class _FederisModuleScreenState extends ConsumerState<FederisModuleScreen> {
  FederisRepository? _repo;
  String _tab = 'rattachements'; // rattachements | surveillants

  // Onglet 1
  List<FedPatronatLink> _links = const <FedPatronatLink>[];
  int _pendingCount = 0;
  bool _loading = true;
  String? _busyId;
  // Motif refus / suspension
  FedPatronatLink? _reasonTarget;
  String _reasonAction = 'reject'; // reject | suspend
  final TextEditingController _reason = TextEditingController();

  // Onglet 2
  FedSupervisorsOverview? _overview;
  bool _loadingSup = false;
  // Sélection d'enseignants
  FedSchoolRequest? _selectionTarget;
  List<FedTeacher> _teachers = const <FedTeacher>[];
  final Set<String> _selectedTeachers = <String>{};
  bool _teachersLoading = false;
  String _teacherSearch = '';
  bool _submitting = false;
  String? _busyAssignmentId;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= FederisRepository(ref.read(apiClientProvider).dio);
    final FederisRepository repo = _repo!;
    if (_tab == 'rattachements') {
      final ({List<FedPatronatLink> patronats, int pendingCount}) data =
          await repo.patronats();
      if (!mounted) return;
      setState(() {
        _links = data.patronats;
        _pendingCount = data.pendingCount;
        _loading = false;
      });
    } else {
      if (!silent) setState(() => _loadingSup = true);
      final FedSupervisorsOverview? overview = await repo.supervisors();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _loadingSup = false;
        _loading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _approve(FedPatronatLink link) async {
    setState(() => _busyId = link.id);
    final String? message = await _repo!.approve(link.id);
    if (!mounted) return;
    setState(() => _busyId = null);
    _snack(message ?? 'Validation impossible.');
    _load(silent: true);
  }

  Future<void> _submitReason() async {
    final FedPatronatLink? target = _reasonTarget;
    if (target == null) return;
    setState(() => _busyId = target.id);
    final String? message = _reasonAction == 'reject'
        ? await _repo!.reject(target.id, _reason.text.trim())
        : await _repo!.suspend(target.id, _reason.text.trim());
    if (!mounted) return;
    setState(() {
      _busyId = null;
      _reasonTarget = null;
    });
    _reason.clear();
    _snack(message ?? 'Action impossible.');
    _load(silent: true);
  }

  Future<void> _openSelection(FedSchoolRequest request) async {
    setState(() {
      _selectionTarget = request;
      _teachersLoading = true;
      _teacherSearch = '';
      _selectedTeachers
        ..clear()
        ..addAll(request.mySubmissionTeacherIds);
    });
    final List<FedTeacher> list = await _repo!.teachers();
    if (!mounted) return;
    setState(() {
      _teachers = list;
      _teachersLoading = false;
    });
  }

  Future<void> _submitSelection() async {
    final FedSchoolRequest? target = _selectionTarget;
    if (target == null || _selectedTeachers.isEmpty) return;
    setState(() => _submitting = true);
    final String? message = await _repo!
        .submitTeachers(target.id, _selectedTeachers.toList());
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _selectionTarget = null;
      _tab = 'surveillants';
    });
    _snack(message ?? 'Envoi impossible.');
    _load(silent: true);
  }

  Future<void> _notify(FedAssignment assignment) async {
    setState(() => _busyAssignmentId = assignment.id);
    final String? message = await _repo!.notifyTeacher(assignment.id);
    if (!mounted) return;
    setState(() => _busyAssignmentId = null);
    _snack(message ?? 'Notification impossible.');
    _load(silent: true);
  }

  Future<void> _notifyAll() async {
    setState(() => _busyAssignmentId = 'all');
    final String? message = await _repo!.notifyAll();
    if (!mounted) return;
    setState(() => _busyAssignmentId = null);
    _snack(message ?? 'Notifications impossibles.');
    _load(silent: true);
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (textes exacts du web) ──
        Container(
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.hub_outlined,
                    size: 20, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Patronats & Examens fédérés',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Les patronats scolaires (Academia Federis) vous demandent '
                      'le rattachement de votre établissement pour organiser les '
                      'examens nationaux — CEP, BEPC, Baccalauréat et CAP.',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500,
                        height: 1.35,
                      ),
                    ),
                    if (_pendingCount > 0) ...<Widget>[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$_pendingCount en attente de validation',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets (labels exacts du web) ──
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: <Widget>[
              _FedTab(
                label: 'Rattachements',
                count: _pendingCount > 0 ? _pendingCount : null,
                active: _tab == 'rattachements',
                onTap: () {
                  setState(() => _tab = 'rattachements');
                  _load(silent: true);
                },
              ),
              const SizedBox(width: 8),
              _FedTab(
                label: 'Surveillants / Correction',
                active: _tab == 'surveillants',
                onTap: () {
                  setState(() => _tab = 'surveillants');
                  _load(silent: true);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _tab == 'rattachements'
              ? _RattachementsTab(this)
              : _SurveillantsTab(this),
        ),

        // ── Modale motif (refus / suspension) ──
        if (_reasonTarget != null) _ReasonModal(this),

        // ── Modale sélection enseignants ──
        if (_selectionTarget != null) _TeacherSelectionModal(this),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 1 — Rattachements.
// ─────────────────────────────────────────────────────────────────────────────
class _RattachementsTab extends StatelessWidget {
  const _RattachementsTab(this.parent);

  final _FederisModuleScreenState parent;

  @override
  Widget build(BuildContext context) {
    if (parent._loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 86, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: () => parent._load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          if (parent._links.isEmpty)
            const FedEmptyState(
              message:
                  'Aucune demande de rattachement. Lorsqu’un patronat sollicitera '
                  'le rattachement de votre établissement, la demande apparaîtra '
                  'ici pour validation.',
            )
          else
            ...parent._links.map((FedPatronatLink x) => _LinkCard(parent, x)),
        ],
      ),
    );
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard(this.parent, this.link);

  final _FederisModuleScreenState parent;
  final FedPatronatLink link;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CircleAvatar(
                radius: 16,
                backgroundColor: const Color(0xFFEFF6FF),
                child: Text(
                  link.name.isNotEmpty ? link.name[0].toUpperCase() : 'P',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  link.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              FedStatusBadge(status: link.status, label: link.statusLabel),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${link.isNational ? 'Patronat national' : 'Patronat territorial'}'
            '${link.territoryName != null ? ' — ${link.territoryName}' : ''}'
            '${link.country != null ? ' • ${link.country}' : ''}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          Text(
            'Demande du ${fedDate(link.requestedAt)}'
            '${link.academicYear != null ? ' • ${link.academicYear}' : ''}'
            '${link.email != null ? ' • ${link.email}' : ''}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (link.status == 'JOINED') ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '${link.candidatesCount} candidat(s) inscrit(s) via ce patronat',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Color(0xFF16A34A),
              ),
            ),
          ],
          if (link.status == 'SUSPENDED' && link.suspendedReason != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              'Motif : ${link.suspendedReason}',
              style: const TextStyle(
                  fontSize: 10, color: HelmPalette.graphite500),
            ),
          ],
          if (link.status == 'PENDING' || link.status == 'JOINED') ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                if (link.status == 'PENDING') ...<Widget>[
                  Expanded(
                    child: FedActionButton(
                      label: parent._busyId == link.id ? '…' : 'Valider',
                      bg: HelmPalette.navySite,
                      fg: Colors.white,
                      onTap: parent._busyId == link.id
                          ? null
                          : () => parent._approve(link),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FedActionButton(
                      label: 'Refuser',
                      bg: const Color(0xFFFEF2F2),
                      fg: const Color(0xFFB91C1C),
                      onTap: () {
                        parent._reasonTarget = link;
                        parent._reasonAction = 'reject';
                        parent.setState(() {});
                      },
                    ),
                  ),
                ] else ...<Widget>[
                  Expanded(
                    child: FedActionButton(
                      label: 'Suspendre',
                      bg: const Color(0xFFF1F5F9),
                      fg: const Color(0xFF475569),
                      onTap: () {
                        parent._reasonTarget = link;
                        parent._reasonAction = 'suspend';
                        parent.setState(() {});
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 2 — Surveillants : demandes reçues + affectations reçues.
// ─────────────────────────────────────────────────────────────────────────────
class _SurveillantsTab extends StatelessWidget {
  const _SurveillantsTab(this.parent);

  final _FederisModuleScreenState parent;

  @override
  Widget build(BuildContext context) {
    if (parent._loadingSup) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 76, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final FedSupervisorsOverview? ov = parent._overview;
    final List<FedSchoolRequest> requests =
        ov?.requests ?? const <FedSchoolRequest>[];
    final List<FedAssignment> assignments =
        ov?.assignments ?? const <FedAssignment>[];
    return RefreshIndicator(
      onRefresh: () => parent._load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          FedSectionHeader(
              title: 'Demandes de surveillants (${requests.length})'),
          if (requests.isEmpty)
            const FedEmptyState(
              message:
                  'Aucune demande de surveillants pour le moment. Les demandes '
                  'des patronats apparaîtront ici.',
            )
          else
            ...requests.map((FedSchoolRequest x) => _RequestCard(parent, x)),

          const SizedBox(height: 16),
          FedSectionHeader(
              title: 'Affectations reçues (${assignments.length})'),
          if (assignments.isNotEmpty) ...<Widget>[
            FedActionButton(
              label: parent._busyAssignmentId == 'all'
                  ? '…'
                  : 'Notifier tous les enseignants',
              bg: const Color(0xFFEFF6FF),
              fg: HelmPalette.navy700,
              onTap: parent._busyAssignmentId == 'all'
                  ? null
                  : parent._notifyAll,
            ),
            const SizedBox(height: 8),
          ],
          if (assignments.isEmpty)
            const FedEmptyState(
              message:
                  'En attente d’affectation par le patronat — centre, salle et '
                  'poste apparaîtront ici.',
            )
          else
            ...assignments.map((FedAssignment x) => _AssignmentCard(parent, x)),
        ],
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard(this.parent, this.request);

  final _FederisModuleScreenState parent;
  final FedSchoolRequest request;

  @override
  Widget build(BuildContext context) {
    final bool alreadySent = request.mySubmissionTeacherIds.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  request.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (request.examLabel != null)
                FedStatusBadge(
                    status: '', label: request.examLabel!),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${request.patronatName}'
            '${request.deadline != null ? ' • échéance ${fedDate(request.deadline)}' : ''}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (request.message != null) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              request.message!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          const SizedBox(height: 8),
          FedActionButton(
            label: alreadySent
                ? 'Modifier la liste envoyée (${request.mySubmissionTeacherIds.length})'
                : 'Sélectionner et envoyer des enseignants',
            bg: HelmPalette.navySite,
            fg: Colors.white,
            onTap: () => parent._openSelection(request),
          ),
        ],
      ),
    );
  }
}

class _AssignmentCard extends StatelessWidget {
  const _AssignmentCard(this.parent, this.assignment);

  final _FederisModuleScreenState parent;
  final FedAssignment assignment;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  assignment.teacherName.isEmpty
                      ? 'Enseignant'
                      : assignment.teacherName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (assignment.notified)
                const FedStatusBadge(status: 'JOINED', label: 'Notifié')
              else
                const FedStatusBadge(
                    status: 'PENDING', label: 'À notifier'),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${assignment.examName} • ${assignment.centerName}'
            '${assignment.roomName != null ? ' • Salle ${assignment.roomName}' : ''}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          if (assignment.postLabel != null)
            Text('Poste : ${assignment.postLabel}',
                style: const TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500)),
          Text('Date : ${fedDate(assignment.assignedDate)}',
              style: const TextStyle(
                  fontSize: 10, color: HelmPalette.graphite500)),
          if (!assignment.notified) ...<Widget>[
            const SizedBox(height: 8),
            FedActionButton(
              label: parent._busyAssignmentId == assignment.id
                  ? '…'
                  : 'Notifier cet enseignant',
              bg: const Color(0xFFECFDF5),
              fg: const Color(0xFF047857),
              onTap: parent._busyAssignmentId == assignment.id
                  ? null
                  : () => parent._notify(assignment),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modales + widgets partagés.
// ─────────────────────────────────────────────────────────────────────────────

class _ReasonModal extends StatelessWidget {
  const _ReasonModal(this.parent);

  final _FederisModuleScreenState parent;

  @override
  Widget build(BuildContext context) {
    final bool reject = parent._reasonAction == 'reject';
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            onTap: () => parent.setState(() => parent._reasonTarget = null),
            child: Container(color: Colors.black.withValues(alpha: 0.4)),
          ),
        ),
        Center(
          child: Container(
            margin: const EdgeInsets.all(20),
            padding: const EdgeInsets.all(16),
            constraints: const BoxConstraints(maxWidth: 420),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  reject ? 'Refuser la demande' : 'Suspendre le rattachement',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  reject
                      ? 'La demande du patronat « ${parent._reasonTarget!.name} » sera refusée.'
                      : 'Le patronat « ${parent._reasonTarget!.name} » perdra l’accès aux données de votre établissement.',
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: HelmPalette.graphite500,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: parent._reason,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: 'Motif (optionnel, conservé à des fins de traçabilité)',
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FedActionButton(
                        label: 'Annuler',
                        bg: const Color(0xFFF1F5F9),
                        fg: const Color(0xFF475569),
                        onTap: () =>
                            parent.setState(() => parent._reasonTarget = null),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FedActionButton(
                        label: reject ? 'Refuser' : 'Suspendre',
                        bg: reject
                            ? const Color(0xFFDC2626)
                            : HelmPalette.navySite,
                        fg: Colors.white,
                        onTap: () => parent._submitReason(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TeacherSelectionModal extends StatelessWidget {
  const _TeacherSelectionModal(this.parent);

  final _FederisModuleScreenState parent;

  @override
  Widget build(BuildContext context) {
    final List<FedTeacher> filtered = parent._teacherSearch.trim().isEmpty
        ? parent._teachers
        : parent._teachers
            .where((FedTeacher t) =>
                '${t.fullName} ${t.matricule ?? ''} ${t.subject ?? ''}'
                    .toLowerCase()
                    .contains(parent._teacherSearch.trim().toLowerCase()))
            .toList();
    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            onTap: () => parent.setState(() => parent._selectionTarget = null),
            child: Container(color: Colors.black.withValues(alpha: 0.4)),
          ),
        ),
        Center(
          child: Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.all(14),
            constraints: const BoxConstraints(maxWidth: 480),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: SizedBox(
              height: 480,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Sélection des enseignants — ${parent._selectionTarget!.patronatName}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${parent._selectedTeachers.length} sélectionné(s) — la liste officielle sera envoyée au patronat.',
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    onChanged: (String v) =>
                        parent.setState(() => parent._teacherSearch = v),
                    decoration: InputDecoration(
                      hintText: 'Rechercher un enseignant…',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: HelmPalette.borderLight),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: HelmPalette.borderLight),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: parent._teachersLoading
                        ? ListView(
                            children: <Widget>[
                              for (int i = 0; i < 6; i++) ...<Widget>[
                                const ShimmerBox(
                                    width: double.infinity,
                                    height: 44,
                                    radius: 10),
                                const SizedBox(height: 6),
                              ],
                            ],
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (BuildContext context, int i) {
                              final FedTeacher t = filtered[i];
                              final bool selected =
                                  parent._selectedTeachers.contains(t.id);
                              return CheckboxListTile(
                                value: selected,
                                dense: true,
                                onChanged: (bool? v) =>
                                    parent.setState(() {
                                  if (v == true) {
                                    parent._selectedTeachers.add(t.id);
                                  } else {
                                    parent._selectedTeachers.remove(t.id);
                                  }
                                }),
                                title: Text(
                                  t.fullName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                                subtitle: Text(
                                  [t.subject, t.matricule]
                                      .whereType<String>()
                                      .join(' • '),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      color: HelmPalette.graphite500),
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FedActionButton(
                          label: 'Annuler',
                          bg: const Color(0xFFF1F5F9),
                          fg: const Color(0xFF475569),
                          onTap: () => parent
                              .setState(() => parent._selectionTarget = null),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FedActionButton(
                          label: parent._submitting
                              ? '…'
                              : 'Envoyer (${parent._selectedTeachers.length})',
                          bg: parent._selectedTeachers.isEmpty
                              ? HelmPalette.borderInput
                              : HelmPalette.navySite,
                          fg: Colors.white,
                          onTap: parent._selectedTeachers.isEmpty ||
                                  parent._submitting
                              ? null
                              : () => parent._submitSelection(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Onglet du module — chip arrondi avec compteur optionnel.
class _FedTab extends StatelessWidget {
  const _FedTab({
    required this.label,
    required this.active,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(19),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(19),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: active
                  ? HelmPalette.navySite
                  : HelmPalette.navySite.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
              if (count != null) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF92400E),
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

/// Badge statut federis (PENDING/JOINED/REJECTED/SUSPENDED — couleurs web).
class FedStatusBadge extends StatelessWidget {
  const FedStatusBadge({super.key, required this.status, required this.label});

  final String status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color fg}) style = switch (status) {
      'PENDING' => (bg: const Color(0xFFFEF3C7), fg: const Color(0xFF92400E)),
      'JOINED' => (bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534)),
      'REJECTED' => (bg: const Color(0xFFFFE4E6), fg: const Color(0xFF9F1239)),
      'SUSPENDED' => (bg: const Color(0xFFE2E8F0), fg: const Color(0xFF475569)),
      _ => (bg: const Color(0xFFEFF6FF), fg: HelmPalette.navy700),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w900,
          color: style.fg,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// Bouton d'action plein-largeur du module.
class FedActionButton extends StatelessWidget {
  const FedActionButton({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final String label;
  final Color bg;
  final Color fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 34,
          alignment: Alignment.center,
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: fg,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ),
    );
  }
}

/// En-tête de section federis.
class FedSectionHeader extends StatelessWidget {
  const FedSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w900,
          color: HelmPalette.graphite500,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

/// État vide federis.
class FedEmptyState extends StatelessWidget {
  const FedEmptyState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11.5,
          color: HelmPalette.graphite500,
          height: 1.45,
        ),
      ),
    );
  }
}

/// Date FR courte (yyyy-MM-dd → dd/MM/yyyy).
String fedDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

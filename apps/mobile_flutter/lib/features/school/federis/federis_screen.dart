import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'federis_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module « Patronats & Examens fédérés » (portail école Helm, /app/federis)
// — réplique EXACTE de SchoolPatronatsPage + SchoolSupervisorsTab (web).
//
//   Onglet 1 « Rattachements » : validation / refus (motif) / suspension
//     des demandes de rattachement des patronats (CEP, BEPC, Bac, CAP).
//
//   Onglet 2 « Gestion des surveillants / Correction » — 3 sous-onglets :
//     • Demandes reçues        : notes circulaires en LETTRE PROFESSIONNELLE
//                               (parser + modale lettre, bouton copier),
//                               sélection des enseignants (modale recherche).
//     • Enseignants envoyés    : liste nominative par demande, statut de
//                               chacun (en attente / affecté — poste, centre,
//                               salle) — rapprochement teacherId puis identité.
//     • Affectations reçues    : transmission à l'UI enseignant, bouton par
//                               enseignant OU « Notifier les N » ; renvoi
//                               possible (notification déjà envoyée).
//
//   Fraîcheur des données (miroir web 2026-09-30) : rechargement silencieux
//   au changement de sous-onglet, au retour au premier plan et toutes les
//   45 s — les affectations du patronat arrivent à tout moment.
// ═══════════════════════════════════════════════════════════════════════════

class FederisModuleScreen extends ConsumerStatefulWidget {
  const FederisModuleScreen({super.key});

  @override
  ConsumerState<FederisModuleScreen> createState() => _FederisModuleScreenState();
}

class _FederisModuleScreenState extends ConsumerState<FederisModuleScreen>
    with WidgetsBindingObserver {
  FederisRepository? _repo;
  // Onglet principal : rattachements | surveillants
  int _mainTab = 0;

  // ── Onglet 1 : Rattachements ──
  List<FedPatronatLink> _links = const <FedPatronatLink>[];
  int _pendingCount = 0;
  bool _loading = true;
  String? _busyId;
  FedPatronatLink? _reasonTarget;
  String _reasonAction = 'reject'; // reject | suspend
  final TextEditingController _reason = TextEditingController();

  // ── Onglet 2 : Gestion des surveillants / Correction ──
  FedSupervisorsOverview? _overview;
  bool _loadingSup = false;
  int _subTab = 0; // 0 = demandes, 1 = envoyés, 2 = affectations
  String? _busyAssignmentId;

  // ── Sélection des enseignants (modale) ──
  FedSchoolRequest? _selectionTarget;
  List<FedTeacher> _teachers = const <FedTeacher>[];
  final Set<String> _selectedTeachers = <String>{};
  bool _teachersLoading = false;
  String _teacherSearch = '';
  bool _submitting = false;

  // ── Fraîcheur des données (miroir web : focus + visibilitychange + 45 s) ──
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 45), (Timer _) {
      if (mounted) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _reason.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Retour au premier plan = focus/visibilitychange du web.
    if (state == AppLifecycleState.resumed) _load(silent: true);
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    _repo ??= FederisRepository(ref.read(apiClientProvider).dio);
    final FederisRepository repo = _repo!;
    if (_mainTab == 0) {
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

  // ── Vue dérivée (miroir web) ──────────────────────────────────────────────

  /// Demandes ouvertes sans liste envoyée — compteur « en attente ».
  List<FedSchoolRequest> get _openRequests =>
      (_overview?.requests ?? const <FedSchoolRequest>[])
          .where((FedSchoolRequest r) => r.isOpen && !r.hasSubmission)
          .toList();

  /// Affectations pas encore transmises à l'enseignant.
  List<FedAssignment> get _pendingAssignments =>
      (_overview?.assignments ?? const <FedAssignment>[])
          .where((FedAssignment a) => !a.notified)
          .toList();

  /// Demandes avec liste d'enseignants déjà envoyée (sous-onglet « envoyés »).
  List<FedSchoolRequest> get _submittedRequests =>
      (_overview?.requests ?? const <FedSchoolRequest>[])
          .where((FedSchoolRequest r) => r.hasSubmission)
          .toList();

  int get _totalSubmittedTeachers => _submittedRequests.fold<int>(
      0, (int s, FedSchoolRequest r) => s + r.teachersCount);

  int get _assignmentsCount =>
      (_overview?.assignments ?? const <FedAssignment>[]).length;

  /// Clé d'identité normalisée (casse, accents, espaces) — miroir personKey.
  String _personKey(String? firstName, String? lastName) {
    String norm(String? v) {
      String s = (v ?? '').toLowerCase();
      s = s
          .replaceAllMapped(
              RegExp('[àáâäãåçéèêëìíîïñòóôöõùúûüýÿ]'), (Match m) {
        const Map<String, String> map = <String, String>{
          'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
          'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i',
          'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o',
          'ô': 'o', 'ö': 'o', 'õ': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u',
          'ü': 'u', 'ý': 'y', 'ÿ': 'y',
        };
        return map[m.group(0)] ?? m.group(0)!;
      });
      return s.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    return '${norm(firstName)}|${norm(lastName)}';
  }

  /// Rapprochement enseignant envoyé ↔ affectation reçue : par teacherId
  /// (fiable) PUIS par identité de secours (miroir assignmentLookup web).
  FedAssignment? _findAssignment(
    String requestId,
    String? teacherId,
    String? firstName,
    String? lastName,
  ) {
    final List<FedAssignment> all =
        _overview?.assignments ?? const <FedAssignment>[];
    if (teacherId != null && teacherId.isNotEmpty) {
      for (final FedAssignment a in all) {
        if (a.requestId == requestId && a.teacherId == teacherId) return a;
      }
    }
    final String key = '$requestId::${_personKey(firstName, lastName)}';
    for (final FedAssignment a in all) {
      if (a.requestId == null) continue;
      if ('$requestId::${_personKey(a.firstName, a.lastName)}' == key) return a;
    }
    return null;
  }

  // ── Actions onglet 1 ──────────────────────────────────────────────────────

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
    Navigator.of(context, rootNavigator: true).pop(); // ferme la feuille motif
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

  // ── Actions onglet 2 ──────────────────────────────────────────────────────

  Future<void> _openSelection(FedSchoolRequest request) async {
    setState(() {
      _selectionTarget = request;
      _teacherSearch = '';
      _selectedTeachers
        ..clear()
        ..addAll(request.mySubmissionTeacherIds);
      _teachers = const <FedTeacher>[];
      _teachersLoading = true;
    });
    // Chargement des enseignants PUIS ouverture de la feuille de sélection.
    final List<FedTeacher> list = await _repo!.teachers();
    if (!mounted) return;
    setState(() {
      _teachers = list;
      _teachersLoading = false;
    });
    _showSelectionSheet();
  }

  Future<void> _submitSelection() async {
    final FedSchoolRequest? target = _selectionTarget;
    if (target == null || _selectedTeachers.isEmpty) return;
    setState(() => _submitting = true);
    final ({String? message, int teachersCount}) result =
        await _repo!.submitTeachers(target.id, _selectedTeachers.toList());
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // ferme la feuille
    setState(() {
      _submitting = false;
      _selectionTarget = null;
      _subTab = 1; // bascule « Enseignants envoyés » — miroir web
      _mainTab = 1;
    });
    _snack(result.message ??
        'Liste envoyée au patronat ${target.patronatName}.');
    _load(silent: true);
  }

  Future<void> _notify(FedAssignment assignment) async {
    setState(() => _busyAssignmentId = assignment.id);
    final ({String? message, bool notified, String teacherName}) result =
        await _repo!.notifyTeacher(assignment.id);
    if (!mounted) return;
    setState(() => _busyAssignmentId = null);
    _snack(result.message ?? 'Notification impossible.');
    _load(silent: true);
  }

  Future<void> _notifyAll() async {
    setState(() => _busyAssignmentId = 'all');
    final ({String? message, int notified, int withoutAccount}) result =
        await _repo!.notifyAll();
    if (!mounted) return;
    setState(() => _busyAssignmentId = null);
    _snack(result.message ?? 'Notifications impossibles.');
    _load(silent: true);
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ═════════════════════════════════════════════════════════════════════════
  // BUILD
  // ═════════════════════════════════════════════════════════════════════════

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
                  color: const Color(0xFF1E3A8A),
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
                      'examens nationaux — CEP, BEPC, Baccalauréat et CAP. '
                      "Validez ou refusez chaque demande : votre accord conditionne "
                      "l'inscription de vos élèves.",
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              if (_pendingCount > 0)
                Container(
                  margin: const EdgeInsets.only(left: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text('$_pendingCount',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFB45309))),
                      const Text('EN ATTENTE',
                          style: TextStyle(
                              fontSize: 7,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFD97706))),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets du module (labels exacts du web) ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _SegmentedTabs(
            items: <({String label, int? count})>[
              (label: 'Rattachements', count: _pendingCount > 0 ? _pendingCount : null),
              (label: 'Gestion des surveillants / Correction', count: null),
            ],
            activeIndex: _mainTab,
            onTap: (int i) {
              setState(() => _mainTab = i);
              _load(silent: true);
            },
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _mainTab == 0 ? _buildRattachements() : _buildSurveillants(),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ONGLET 1 — RATTACHEMENTS
  // ═════════════════════════════════════════════════════════════════════════

  Widget _buildRattachements() {
    if (_loading) {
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
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          if (_links.isEmpty)
            const FedEmptyState(
              title: 'Aucune demande de rattachement',
              message:
                  "Lorsqu'un patronat sollicitera le rattachement de votre "
                  'établissement, la demande apparaîtra ici pour validation.',
            )
          else
            ..._links.map((FedPatronatLink x) => _LinkCard(this, x)),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ONGLET 2 — GESTION DES SURVEILLANTS / CORRECTION
  // ═════════════════════════════════════════════════════════════════════════

  Widget _buildSurveillants() {
    if (_loadingSup) {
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
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ── En-tête de section (textes exacts du web) ──
          Container(
            padding: const EdgeInsets.all(14),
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
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Icon(Icons.school_outlined,
                          size: 18, color: Colors.white),
                    ),
                    const SizedBox(width: 9),
                    const Expanded(
                      child: Text(
                        'Gestion des surveillants / Correction',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Les patronats scolaires (Academia Federis) sollicitent vos '
                  "enseignants pour l'organisation des examens nationaux : "
                  'surveillance des épreuves, correction des copies et '
                  'secrétariat (saisie des notes). Lisez la note circulaire, '
                  'sélectionnez vos enseignants, suivez vos envois puis '
                  'transmettez les affectations dans leur interface.',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500,
                    height: 1.4,
                  ),
                ),
                if (_openRequests.isNotEmpty ||
                    _pendingAssignments.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      if (_openRequests.isNotEmpty) ...<Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            border:
                                Border.all(color: const Color(0xFFFDE68A)),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            children: <Widget>[
                              Text('${_openRequests.length}',
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFB45309))),
                              const Text('DEMANDE(S) EN ATTENTE',
                                  style: TextStyle(
                                      fontSize: 6.5,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFFD97706))),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      if (_pendingAssignments.isNotEmpty)
                        Expanded(
                          child: FedActionButton(
                            label: _busyAssignmentId == 'all'
                                ? 'Envoi…'
                                : 'Notifier les ${_pendingAssignments.length} '
                                    'enseignant(s)',
                            bg: const Color(0xFF1E3A8A),
                            fg: Colors.white,
                            onTap: _busyAssignmentId == 'all'
                                ? null
                                : _notifyAll,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── SOUS-ONGLETS (miroir web) ──
          _SegmentedTabs(
            items: <({String label, int? count})>[
              (label: 'Demandes reçues', count: null),
              (
                label: 'Enseignants envoyés',
                count: _totalSubmittedTeachers > 0
                    ? _totalSubmittedTeachers
                    : null,
              ),
              (
                label: 'Affectations reçues',
                count: _assignmentsCount > 0 ? _assignmentsCount : null,
              ),
            ],
            activeIndex: _subTab,
            onTap: (int i) {
              setState(() => _subTab = i);
              _load(silent: true); // miroir web : rechargement silencieux
            },
          ),
          const SizedBox(height: 12),

          // ── Contenu du sous-onglet ──
          if (_subTab == 0) _buildDemandes(),
          if (_subTab == 1) _buildEnvoyes(),
          if (_subTab == 2) _buildAffectations(),
        ],
      ),
    );
  }

  // ── Sous-onglet 1 : DEMANDES REÇUES ──

  Widget _buildDemandes() {
    final List<FedSchoolRequest> requests =
        _overview?.requests ?? const <FedSchoolRequest>[];
    if (requests.isEmpty) {
      return const FedEmptyState(
        title: 'Aucune demande de surveillants',
        message:
            "Lorsqu'un patronat sollicitera vos enseignants comme "
            'surveillants, la demande apparaîtra ici.',
      );
    }
    return Column(
      children: requests
          .map((FedSchoolRequest r) => _RequestCard(this, r))
          .toList(),
    );
  }

  // ── Sous-onglet 2 : ENSEIGNANTS ENVOYÉS ──

  Widget _buildEnvoyes() {
    if (_submittedRequests.isEmpty) {
      return const FedEmptyState(
        title: 'Aucune liste envoyée pour le moment',
        message:
            'Sélectionnez vos enseignants depuis une demande ouverte — '
            'vous suivrez ici leur statut en attendant les affectations '
            'du patronat.',
      );
    }
    return Column(
      children: _submittedRequests
          .map((FedSchoolRequest r) => _SubmittedRequestCard(this, r))
          .toList(),
    );
  }

  // ── Sous-onglet 3 : AFFECTATIONS REÇUES ──

  Widget _buildAffectations() {
    final List<FedAssignment> assignments =
        _overview?.assignments ?? const <FedAssignment>[];
    if (assignments.isEmpty) {
      return const FedEmptyState(
        title: 'Aucune affectation pour le moment',
        message:
            'Dès que le patronat valide la répartition de vos enseignants '
            'entre les postes (surveillance, correction, secrétariat), '
            'leurs affectations apparaîtront ici.',
      );
    }
    return Column(
      children: assignments
          .map((FedAssignment a) => _AssignmentCard(this, a))
          .toList(),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // FEUILLES MODALES (miroir des modales web)
  // ═════════════════════════════════════════════════════════════════════════

  /// Modale motif (refus / suspension) — textes web exacts.
  void _showReasonSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            18, 18, 18, 18 + MediaQuery.of(ctx).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _reasonAction == 'reject'
                  ? 'Refuser la demande'
                  : 'Suspendre le rattachement',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _reasonAction == 'reject'
                  ? 'La demande du patronat « ${_reasonTarget!.name} » sera refusée.'
                  : 'Le patronat « ${_reasonTarget!.name} » perdra l\u2019accès aux '
                      'données de votre établissement.',
              style: const TextStyle(
                fontSize: 11,
                height: 1.4,
                color: HelmPalette.graphite500,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _reason,
              maxLines: 3,
              decoration: InputDecoration(
                hintText:
                    'Motif (optionnel, conservé à des fins de traçabilité)',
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
                    onTap: () => Navigator.of(ctx).pop(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FedActionButton(
                    label: _busyId != null
                        ? '…'
                        : (_reasonAction == 'reject' ? 'Refuser' : 'Suspendre'),
                    bg: _reasonAction == 'reject'
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF1E3A8A),
                    fg: Colors.white,
                    onTap: _busyId != null ? null : _submitReason,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Modale sélection des enseignants — textes web exacts.
  void _showSelectionSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        maxChildSize: 0.95,
        builder: (BuildContext bctx, ScrollController scroll) => StatefulBuilder(
          builder: (BuildContext bctx, void Function(void Function()) sheetSet) {
            final String q = _teacherSearch.trim().toLowerCase();
            final List<FedTeacher> filtered = q.isEmpty
                ? _teachers
                : _teachers
                    .where((FedTeacher t) =>
                        '${t.firstName} ${t.lastName} ${t.matricule ?? ''} '
                                '${t.subject ?? ''}'
                            .toLowerCase()
                            .contains(q))
                    .toList();
            return Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Sélection des enseignants à présenter',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${_selectionTarget!.patronatName} — ${_selectionTarget!.title}'
                        '${_selectionTarget!.examLabel != null ? ' (${_selectionTarget!.examLabel})' : ''}. '
                        'Les enseignants sélectionnés seront présentés au '
                        'patronat, qui les répartira entre la surveillance des '
                        'épreuves, la correction des copies et le secrétariat '
                        '(saisie des notes).',
                        style: const TextStyle(
                          fontSize: 10.5,
                          height: 1.4,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        onChanged: (String v) {
                          _teacherSearch = v;
                          sheetSet(() {});
                        },
                        decoration: InputDecoration(
                          hintText:
                              'Rechercher un enseignant (nom, matricule, matière)…',
                          prefixIcon:
                              const Icon(Icons.search, size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: HelmPalette.borderLight),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide:
                                BorderSide(color: HelmPalette.borderLight),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${_selectedTeachers.length} sélectionné(s) sur '
                        '${_teachers.length} enseignant(s) actifs',
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF9CA3AF),
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _teachersLoading
                      ? ListView(
                          controller: scroll,
                          padding: const EdgeInsets.all(18),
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
                      : filtered.isEmpty
                          ? Center(
                              child: Text(
                                _teachers.isEmpty
                                    ? 'Aucun enseignant actif trouvé dans votre base.'
                                    : 'Aucun résultat pour cette recherche.',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF9CA3AF),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scroll,
                              padding:
                                  const EdgeInsets.fromLTRB(18, 4, 18, 8),
                              itemCount: filtered.length,
                              itemBuilder: (BuildContext bctx, int i) {
                                final FedTeacher t = filtered[i];
                                final bool checked =
                                    _selectedTeachers.contains(t.id);
                                final String line = <String?>[
                                  t.subject,
                                  t.matricule,
                                  t.phone,
                                  t.email,
                                ]
                                    .whereType<String>()
                                    .where((String s) => s.isNotEmpty)
                                    .join(' · ');
                                return Container(
                                  decoration: BoxDecoration(
                                    color: checked
                                        ? const Color(0xFFF5F8FF)
                                        : Colors.white,
                                    border: Border(
                                      bottom: BorderSide(
                                          color: Colors.grey.shade100),
                                    ),
                                  ),
                                  child: CheckboxListTile(
                                    value: checked,
                                    dense: true,
                                    activeColor: const Color(0xFF1E3A8A),
                                    onChanged: (bool? v) {
                                      sheetSet(() {
                                        if (v == true) {
                                          _selectedTeachers.add(t.id);
                                        } else {
                                          _selectedTeachers.remove(t.id);
                                        }
                                      });
                                    },
                                    title: Text(
                                      '${t.firstName} ${t.lastName}',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: HelmPalette.graphite900,
                                      ),
                                    ),
                                    subtitle: Text(
                                      line.isEmpty ? '—' : line,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 9.5,
                                        color: Color(0xFF9CA3AF),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: FedActionButton(
                          label: 'Annuler',
                          bg: const Color(0xFFF1F5F9),
                          fg: const Color(0xFF475569),
                          onTap: () => Navigator.of(ctx).pop(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FedActionButton(
                          label: _submitting
                              ? 'Envoi…'
                              : 'Envoyer la liste (${_selectedTeachers.length}) '
                                  'au patronat',
                          bg: _selectedTeachers.isEmpty || _submitting
                              ? HelmPalette.borderInput
                              : const Color(0xFF1E3A8A),
                          fg: Colors.white,
                          onTap: _selectedTeachers.isEmpty || _submitting
                              ? null
                              : _submitSelection,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Modale lettre professionnelle (note circulaire) — miroir
  /// CircularNoteLetterModal du web.
  void _showNoteLetter(FedSchoolRequest request) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => _NoteLetterSheet(request: request),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte rattachement (onglet 1) — miroir du rendu web.
// ─────────────────────────────────────────────────────────────────────────────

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
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  link.name.isNotEmpty ? link.name[0].toUpperCase() : 'P',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
              ),
              const SizedBox(width: 12),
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
                fontSize: 10, color: Color(0xFF9CA3AF), fontWeight: FontWeight.w700),
          ),
          Text(
            '${link.email ?? '—'}'
            '${link.phone != null ? ' • ${link.phone}' : ''}'
            ' • Demande du ${fedDate(link.requestedAt)}'
            '${link.academicYear != null ? ' • ${link.academicYear}' : ''}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10, color: Color(0xFF9CA3AF), fontWeight: FontWeight.w700),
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
                  fontSize: 10, color: Color(0xFF6B7280)),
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
                      bg: const Color(0xFF1E3A8A),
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
                        parent._showReasonSheet();
                      },
                    ),
                  ),
                ] else ...<Widget>[
                  Expanded(
                    child: FedActionButton(
                      label: 'Suspendre',
                      bg: const Color(0xFFF9FAFB),
                      fg: const Color(0xFF4B5563),
                      onTap: () {
                        parent._reasonTarget = link;
                        parent._reasonAction = 'suspend';
                        parent._showReasonSheet();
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
// Carte demande (sous-onglet « Demandes reçues »).
// ─────────────────────────────────────────────────────────────────────────────

class _RequestCard extends StatelessWidget {
  const _RequestCard(this.parent, this.request);

  final _FederisModuleScreenState parent;
  final FedSchoolRequest request;

  @override
  Widget build(BuildContext context) {
    final String excerpt = circularNoteExcerpt(request.message, 180);
    final bool longNote = (request.message ?? '').length > 180;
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
          // Titre + statut + liste envoyée
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  request.title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              FedStatusBadge(
                status: request.isOpen ? 'PENDING' : 'SUSPENDED',
                label: request.isOpen ? 'Ouverte' : 'Clôturée',
              ),
            ],
          ),
          if (request.hasSubmission) ...<Widget>[
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                const Spacer(),
                FedStatusBadge(
                  status: 'JOINED',
                  label:
                      'Liste envoyée — ${request.teachersCount} enseignant(s)',
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${request.patronatName}'
            '${request.examLabel != null ? ' • ${request.examLabel}' : ''}'
            ' • Reçue le ${fedDate(request.createdAt)}'
            '${request.deadline != null ? ' • Répondre avant le ${fedDate(request.deadline)}' : ''}',
            style: const TextStyle(
                fontSize: 9.5,
                color: Color(0xFF9CA3AF),
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2),
          ),
          if (request.message != null && request.message!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '$excerpt${longNote ? '…' : ''}',
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.45,
                fontStyle: FontStyle.italic,
                color: Color(0xFF6B7280),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (request.message != null && request.message!.isNotEmpty) ...<Widget>[
                Expanded(
                  child: FedActionButton(
                    label: 'Lire la note circulaire',
                    bg: const Color(0xFFEFF6FF),
                    fg: const Color(0xFF1E3A8A),
                    onTap: () => parent._showNoteLetter(request),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (request.isOpen)
                Expanded(
                  child: FedActionButton(
                    label: request.hasSubmission
                        ? 'Modifier la sélection'
                        : 'Sélectionner mes enseignants',
                    bg: request.hasSubmission
                        ? const Color(0xFFF9FAFB)
                        : const Color(0xFF1E3A8A),
                    fg: request.hasSubmission
                        ? const Color(0xFF374151)
                        : Colors.white,
                    onTap: () => parent._openSelection(request),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte demande avec liste envoyée (sous-onglet « Enseignants envoyés »).
// ─────────────────────────────────────────────────────────────────────────────

class _SubmittedRequestCard extends StatelessWidget {
  const _SubmittedRequestCard(this.parent, this.request);

  final _FederisModuleScreenState parent;
  final FedSchoolRequest request;

  @override
  Widget build(BuildContext context) {
    final List<FedSubmittedTeacher> sent = request.teachers;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // En-tête de la demande
          Container(
            padding: const EdgeInsets.all(12),
            color: const Color(0xFFF9FAFB),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        request.title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${request.patronatName}'
                        '${request.examLabel != null ? ' • ${request.examLabel}' : ''}'
                        ' • Liste envoyée le ${fedDate(request.submittedAt)}',
                        style: const TextStyle(
                            fontSize: 9,
                            color: Color(0xFF9CA3AF),
                            fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${request.teachersCount} enseignant(s) présenté(s)',
                    style: const TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF1E40AF),
                    ),
                  ),
                ),
                if (request.isOpen) ...<Widget>[
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () => parent._openSelection(request),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Modifier',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF4B5563),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Liste nominative des enseignants envoyés
          if (sent.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Text(
                '${request.teachersCount} enseignant(s) envoyé(s) — détail '
                'nominatif indisponible (envoi antérieur).',
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF9CA3AF)),
              ),
            )
          else
            ...sent.map((FedSubmittedTeacher t) {
              final FedAssignment? assignment = parent._findAssignment(
                  request.id, t.id, t.firstName, t.lastName);
              return _SentTeacherRow(teacher: t, assignment: assignment);
            }),
        ],
      ),
    );
  }
}

/// Ligne enseignant envoyé — statut : affecté (poste, centre, salle) ou
/// « En attente d'affectation par le patronat ».
class _SentTeacherRow extends StatelessWidget {
  const _SentTeacherRow({required this.teacher, this.assignment});

  final FedSubmittedTeacher teacher;
  final FedAssignment? assignment;

  @override
  Widget build(BuildContext context) {
    // Promotion impossible sur champ public → variable locale.
    final FedAssignment? assignment = this.assignment;
    final String initials =
        '${teacher.firstName.isNotEmpty ? teacher.firstName[0] : ''}'
        '${teacher.lastName.isNotEmpty ? teacher.lastName[0] : ''}';
    final String detailLine = <String?>[
      teacher.subject,
      teacher.matricule,
      teacher.phone,
    ]
        .whereType<String>()
        .where((String s) => s.isNotEmpty)
        .join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF9FAFB))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: assignment != null
                  ? const Color(0xFFF0FDF4)
                  : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Text(
              initials.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: assignment != null
                    ? const Color(0xFF15803D)
                    : const Color(0xFFB45309),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${teacher.firstName} ${teacher.lastName}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  detailLine.isEmpty ? '—' : detailLine,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: Color(0xFF9CA3AF)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          // Statut : affecté OU en attente
          if (assignment != null)
            Flexible(child: _AssignmentStatusChips(assignment: assignment))
          else
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                border: Border.all(color: const Color(0xFFFDE68A)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                "En attente d'affectation par le patronat",
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFB45309),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Chips de statut d'affectation (poste + centre/salle + notifié).
class _AssignmentStatusChips extends StatelessWidget {
  const _AssignmentStatusChips({required this.assignment, this.compact = false});

  final FedAssignment assignment;
  final bool compact;

  String get _postLabel {
    if (assignment.post == 'CORRECTION') {
      return compact ? 'Correction des épreuves' : 'Affecté — Correction des épreuves';
    }
    if (assignment.post == 'SECRETARIAT') {
      return compact
          ? 'Secrétariat — saisie des notes'
          : 'Affecté — Secrétariat (saisie des notes)';
    }
    return compact ? 'Surveillance' : 'Affecté — Surveillance';
  }

  Color get _postBg {
    if (assignment.post == 'CORRECTION') return const Color(0xFFE0E7FF);
    if (assignment.post == 'SECRETARIAT') return const Color(0xFFCCFBF1);
    return const Color(0xFFDBEAFE);
  }

  Color get _postFg {
    if (assignment.post == 'CORRECTION') return const Color(0xFF4338CA);
    if (assignment.post == 'SECRETARIAT') return const Color(0xFF0F766E);
    return const Color(0xFF1E40AF);
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 4,
      runSpacing: 4,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: _postBg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            _postLabel,
            style: TextStyle(
                fontSize: 8, fontWeight: FontWeight.w900, color: _postFg),
          ),
        ),
        if (!compact && assignment.centerName != null)
          Text(
            '${assignment.centerName}'
            '${assignment.roomName != null ? ' • ${assignment.roomName}' : ''}',
            style: const TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF6B7280)),
          ),
        if (assignment.notified)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(5),
            ),
            child: const Text(
              'Notifié',
              style: TextStyle(
                  fontSize: 8, fontWeight: FontWeight.w900,
                  color: Color(0xFF15803D)),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte affectation (sous-onglet « Affectations reçues »).
// ─────────────────────────────────────────────────────────────────────────────

class _AssignmentCard extends StatelessWidget {
  const _AssignmentCard(this.parent, this.assignment);

  final _FederisModuleScreenState parent;
  final FedAssignment assignment;

  @override
  Widget build(BuildContext context) {
    final bool isCorrection = assignment.post == 'CORRECTION';
    final bool isSecretariat = assignment.post == 'SECRETARIAT';
    final Color avatarBg = isCorrection
        ? const Color(0xFFEEF2FF)
        : isSecretariat
            ? const Color(0xFFF0FDFA)
            : const Color(0xFFEFF6FF);
    final Color avatarFg = isCorrection
        ? const Color(0xFF4338CA)
        : isSecretariat
            ? const Color(0xFF0F766E)
            : const Color(0xFF1E3A8A);
    final String initials =
        '${(assignment.firstName ?? '').isNotEmpty ? assignment.firstName![0] : ''}'
        '${(assignment.lastName ?? '').isNotEmpty ? assignment.lastName![0] : ''}';

    // Ligne méta — miroir web exact :
    // examen (code) • centre — adresse (surveillance) • salle • affecté le
    final String examPart = assignment.examName != null
        ? '${assignment.examName}'
            '${assignment.examCode != null ? ' (${assignment.examCode})' : ''}'
        : 'Examen';
    final StringBuffer metaBuf = StringBuffer()
      ..write(examPart);
    if (isCorrection || isSecretariat) {
      metaBuf.write(' • Affectation confirmée par le patronat');
    } else if (assignment.centerName != null) {
      metaBuf.write(' • Centre : ${assignment.centerName}'
          '${assignment.centerAddress != null ? ' — ${assignment.centerAddress}' : ''}');
    }
    if (!isCorrection && !isSecretariat && assignment.roomName != null) {
      metaBuf.write(' • Salle : ${assignment.roomName}');
    }
    metaBuf.write(' • Affecté le ${fedDate(assignment.assignedDate)}');
    final String meta = metaBuf.toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: avatarBg,
              borderRadius: BorderRadius.circular(11),
            ),
            alignment: Alignment.center,
            child: Text(
              initials.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: avatarFg,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  assignment.teacherName,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 4),
                _AssignmentStatusChips(assignment: assignment, compact: true),
                const SizedBox(height: 4),
                Text(
                  meta,
                  style: const TextStyle(
                    fontSize: 9,
                    color: Color(0xFF9CA3AF),
                    fontWeight: FontWeight.w700,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Transmission à l'UI enseignant — toujours affiché (renvoi possible)
          Column(
            children: <Widget>[
              SizedBox(
                width: 110,
                child: FedActionButton(
                  label: parent._busyAssignmentId == assignment.id
                      ? '…'
                      : (assignment.notified
                          ? 'Renvoyer la notification'
                          : 'Notifier l\u2019enseignant'),
                  bg: assignment.notified
                      ? const Color(0xFFF9FAFB)
                      : const Color(0xFF1E3A8A),
                  fg: assignment.notified
                      ? const Color(0xFF6B7280)
                      : Colors.white,
                  onTap: parent._busyAssignmentId == assignment.id
                      ? null
                      : () => parent._notify(assignment),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « lettre professionnelle » — miroir CircularNoteLetterModal.
// ─────────────────────────────────────────────────────────────────────────────

class _NoteLetterSheet extends StatefulWidget {
  const _NoteLetterSheet({required this.request});

  final FedSchoolRequest request;

  @override
  State<_NoteLetterSheet> createState() => _NoteLetterSheetState();
}

class _NoteLetterSheetState extends State<_NoteLetterSheet> {
  bool _copied = false;

  Future<void> _copyNote() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.request.message ?? ''));
      if (!mounted) return;
      setState(() => _copied = true);
      Future<void>.delayed(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _copied = false);
      });
    } catch (_) {
      // presse-papiers indisponible — non bloquant
    }
  }

  @override
  Widget build(BuildContext context) {
    final FedSchoolRequest request = widget.request;
    final FedParsedNote parsed = parseCircularNote(request.message);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.92 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
        children: <Widget>[
          // Barre d'action
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFF3F4F6))),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Note circulaire — ${request.patronatName}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${request.examLabel ?? 'Examen national'} • '
                        'Reçue le ${fedDate(request.createdAt)}'
                        '${request.deadline != null ? ' • Répondre avant le ${fedDate(request.deadline)}' : ''}',
                        style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF9CA3AF)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _copyNote,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _copied ? 'Copiée ✓' : 'Copier le texte',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF4B5563),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E3A8A),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Fermer',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ── La lettre — papier administratif structuré ──
          Expanded(
            child: Container(
              color: const Color(0xFFF9FAFB),
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: <Widget>[
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        // En-tête émetteur / destinataire / date
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const Text(
                                    'ACADEMIA FEDERIS',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 2.4,
                                      color: Color(0xFF1E3A8A),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    request.patronatName,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.graphite900,
                                    ),
                                  ),
                                  const Text(
                                    'Organisation des examens nationaux',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF6B7280),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: <Widget>[
                                Text(
                                  request.title,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Color(0xFF6B7280),
                                  ),
                                ),
                                const Text(
                                  "Aux Chefs d'établissement rattachés",
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Color(0xFF6B7280),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Le ${fedLongDate(request.createdAt)}',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Color(0xFF9CA3AF),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        Container(
                          margin: const EdgeInsets.symmetric(vertical: 12),
                          height: 1,
                          color: const Color(0xFFE5E7EB),
                        ),

                        // Référence + Objet
                        Text(
                          'Réf. ${request.id.isNotEmpty ? request.id.substring(0, request.id.length > 8 ? 8 : request.id.length).toUpperCase() : ''}'
                          '${request.examLabel != null ? ' — ${request.examLabel}' : ''}',
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.6,
                            color: Color(0xFF9CA3AF),
                          ),
                        ),
                        if (parsed.object != null && parsed.object!.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          Text.rich(
                            TextSpan(
                              children: <InlineSpan>[
                                const TextSpan(
                                  text: 'Objet : ',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                                TextSpan(
                                  text: parsed.object,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),

                        // Corps : appel + sections structurées
                        if (parsed.salutation != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              parsed.salutation!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite700,
                              ),
                            ),
                          ),
                        for (int i = 0; i < parsed.sections.length; i++) ...<Widget>[
                          if (parsed.sections[i].title != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8, bottom: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    parsed.sections[i].title!,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.1,
                                      color: Color(0xFF1E3A8A),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Container(height: 1, color: const Color(0xFFDBEAFE)),
                                ],
                              ),
                            ),
                          for (final FedNoteBlock block in parsed.sections[i].blocks)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _NoteBlockText(block: block),
                            ),
                        ],

                        // Formule de clôture
                        if (parsed.closing != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              parsed.closing!,
                              style: const TextStyle(
                                fontSize: 11.5,
                                height: 1.5,
                                color: HelmPalette.graphite700,
                              ),
                            ),
                          ),

                        // Signature
                        Container(
                          margin: const EdgeInsets.only(top: 20),
                          padding: const EdgeInsets.only(top: 14),
                          decoration: const BoxDecoration(
                            border:
                                Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                          ),
                          alignment: Alignment.centerRight,
                          child: parsed.signature != null
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: <Widget>[
                                    Text(
                                      parsed.signature!.forLabel,
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        fontStyle: FontStyle.italic,
                                        color: Color(0xFF374151),
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      parsed.signature!.role,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: HelmPalette.graphite900,
                                      ),
                                    ),
                                    if (parsed.signature!.name.isNotEmpty)
                                      Text(
                                        parsed.signature!.name.toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                          color: Color(0xFF1E3A8A),
                                        ),
                                      ),
                                  ],
                                )
                              : const Text(
                                  'Le Patronat du département',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontStyle: FontStyle.italic,
                                    color: Color(0xFF374151),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// Bloc de corps de lettre : paragraphe justifié / puce « — » / numéroté.
class _NoteBlockText extends StatelessWidget {
  const _NoteBlockText({required this.block});

  final FedNoteBlock block;

  @override
  Widget build(BuildContext context) {
    const TextStyle body = TextStyle(
      fontSize: 11.5,
      height: 1.5,
      color: HelmPalette.graphite700,
    );
    if (block.type == 'bullet') {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(right: 8),
            child: Text(
              '—',
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1E3A8A)),
            ),
          ),
          Expanded(child: Text(block.text, style: body)),
        ],
      );
    }
    if (block.type == 'numbered') {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              '${block.index}.',
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1E3A8A)),
            ),
          ),
          Expanded(child: Text(block.text, style: body)),
        ],
      );
    }
    return Text(block.text, style: body, textAlign: TextAlign.justify);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets partagés du module.
// ─────────────────────────────────────────────────────────────────────────────

/// Contrôle à segments (onglets) — rendu identique au web
/// (`flex gap-1 bg-gray-100 p-1 rounded-xl` + segment blanc actif).
class _SegmentedTabs extends StatelessWidget {
  const _SegmentedTabs({
    required this.items,
    required this.activeIndex,
    required this.onTap,
  });

  final List<({String label, int? count})> items;
  final int activeIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (int i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(
                    right: i == items.length - 1 ? 0 : 4),
                child: Material(
                  color: i == activeIndex ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  elevation: i == activeIndex ? 1 : 0,
                  child: InkWell(
                    onTap: () => onTap(i),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            items[i].label,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: i == activeIndex
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: i == activeIndex
                                  ? const Color(0xFF1E3A8A)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                          if (items[i].count != null) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${items[i].count}',
                                style: const TextStyle(
                                  fontSize: 8.5,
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
                ),
              ),
          ],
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
      'REJECTED' => (bg: const Color(0xFFFEE2E2), fg: const Color(0xFFB91C1C)),
      'SUSPENDED' => (bg: const Color(0xFFE5E7EB), fg: const Color(0xFF4B5563)),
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
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10,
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

/// État vide federis (titre + sous-texte, textes exacts du web).
class FedEmptyState extends StatelessWidget {
  const FedEmptyState({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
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
      child: Column(
        children: <Widget>[
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Color(0xFF9CA3AF),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 10.5,
              color: Color(0xFF9CA3AF),
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Parser note circulaire — port exact de circular-note-parser.ts (web).
// Transforme le message brut en structure de rendu « lettre professionnelle » :
// objet, appel, sections titrées, listes à puces / numérotées, clôture,
// bloc signature. Une note libre reste une lettre simple (paragraphes).
// ─────────────────────────────────────────────────────────────────────────────

class FedNoteBlock {
  final String type; // para | bullet | numbered
  final String text;
  final String? index;

  const FedNoteBlock(this.type, this.text, [this.index]);
}

class FedNoteSection {
  final String? title;
  final List<FedNoteBlock> blocks;

  const FedNoteSection(this.title, this.blocks);
}

class FedNoteSignature {
  final String forLabel;
  final String role;
  final String name;

  const FedNoteSignature(this.forLabel, this.role, this.name);
}

class FedParsedNote {
  String? object;
  String? salutation;
  List<FedNoteSection> sections = <FedNoteSection>[];
  String? closing;
  FedNoteSignature? signature;
}

/// Une ligne est-elle un TITRE DE SECTION en capitales ?
bool _isSectionTitle(String line) {
  final String t = line.trim();
  if (t.length < 4 || t.length > 90) return false;
  if (RegExp(r'^[—•\-–]\s').hasMatch(t)) return false;
  if (RegExp(r'^\d+\s*[.)]\s').hasMatch(t)) return false;
  final String letters = t.replaceAll(RegExp('[^A-Za-zÀ-ÿ]'), '');
  if (letters.length < 3) return false;
  final bool hasLower = RegExp('[a-zà-ÿ]').hasMatch(letters);
  final bool isUpperLike = !hasLower && letters == letters.toUpperCase();
  return isUpperLike && t != 'NOTE CIRCULAIRE';
}

/// Analyse une note circulaire brute en structure de rendu lettre.
FedParsedNote parseCircularNote(String? rawMessage) {
  final List<String> lines =
      (rawMessage ?? '').split(RegExp(r'\r?\n')).map((String l) {
    // trimEnd — sans couper le contenu utile
    return l.replaceFirst(RegExp(r'\s+$'), '');
  }).toList();

  final FedParsedNote result = FedParsedNote();

  // ── Bloc signature : « Pour le Patronat…, » / « Le Coordinateur… » / nom
  int sigStart = -1;
  for (int i = 0; i < lines.length; i++) {
    if (RegExp(r'^pour\s+le\s+patronat', caseSensitive: false)
        .hasMatch(lines[i].trim())) {
      sigStart = i;
      break;
    }
  }
  List<String> bodyLines = lines;
  if (sigStart >= 0) {
    final List<String> sigLines = lines
        .sublist(sigStart)
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .toList();
    bodyLines = lines.sublist(0, sigStart);
    final String forLabel = sigLines.isNotEmpty ? sigLines[0] : '';
    String roleLine = '';
    for (int i = 1; i < sigLines.length; i++) {
      if (RegExp(r'^(le|la)\s+', caseSensitive: false).hasMatch(sigLines[i])) {
        roleLine = sigLines[i];
        break;
      }
    }
    String name = '';
    final List<String> nameCandidates = <String>[];
    for (int i = 1; i < sigLines.length; i++) {
      if (sigLines[i] != roleLine) nameCandidates.add(sigLines[i]);
    }
    if (nameCandidates.isNotEmpty) name = nameCandidates.last;
    result.signature = FedNoteSignature(
      forLabel,
      roleLine.replaceAll(RegExp(r',$'), ''),
      name,
    );
  }

  // ── Parcours du corps
  final List<FedNoteSection> sections = <FedNoteSection>[];
  List<FedNoteBlock> blocks = <FedNoteBlock>[];
  String? currentTitle;

  void flush() {
    if (currentTitle != null || blocks.isNotEmpty) {
      sections.add(FedNoteSection(currentTitle, List<FedNoteBlock>.from(blocks)));
    }
    blocks = <FedNoteBlock>[];
    currentTitle = null;
  }

  for (final String raw in bodyLines) {
    final String line = raw.trim();
    if (line.isEmpty) continue;

    // En-tête du document
    if (RegExp(r'^NOTE\s+CIRCULAIRE$', caseSensitive: false).hasMatch(line)) {
      continue;
    }

    // Objet
    if (RegExp(r'^objet\s*:', caseSensitive: false).hasMatch(line)) {
      result.object = line
          .replaceFirst(RegExp(r'^objet\s*:\s*', caseSensitive: false), '')
          .trim();
      continue;
    }

    // Appel (premier paragraphe « À Mesdames… » / « Madame… »)
    if (result.salutation == null &&
        RegExp(r'^(à\s+mesdames|mesdames|à\s+monsieur|monsieur|madame)\b',
                caseSensitive: false)
            .hasMatch(line) &&
        line.length < 120) {
      result.salutation = line;
      continue;
    }

    // Titre de section en capitales
    if (_isSectionTitle(line)) {
      flush();
      currentTitle = line.trim();
      continue;
    }

    // Puce « — … »
    final RegExpMatch? bullet =
        RegExp(r'^[—–-]\s+(.*)$').firstMatch(line);
    if (bullet != null) {
      blocks.add(FedNoteBlock('bullet', bullet.group(1)!.trim()));
      continue;
    }

    // Liste numérotée « 1. … » / « 2) … »
    final RegExpMatch? numbered =
        RegExp(r'^(\d+)\s*[.)]\s+(.*)$').firstMatch(line);
    if (numbered != null) {
      blocks.add(FedNoteBlock('numbered', numbered.group(2)!.trim(),
          numbered.group(1)));
      continue;
    }

    // Paragraphe
    blocks.add(FedNoteBlock('para', line));
  }
  flush();
  result.sections = sections;

  // ── Clôture : dernier paragraphe non vide du corps (hors listes)
  String? lastPara;
  for (final FedNoteSection s in result.sections) {
    for (final FedNoteBlock b in s.blocks) {
      if (b.type == 'para') lastPara = b.text;
    }
  }
  if (lastPara != null &&
      RegExp(r'remercie|compte\s+sur|vous\s+remercies|collaboration',
              caseSensitive: false)
          .hasMatch(lastPara)) {
    result.closing = lastPara;
    // Retrait du paragraphe de clôture des sections + nettoyage
    for (final FedNoteSection s in result.sections) {
      s.blocks.removeWhere(
          (FedNoteBlock b) => b.type == 'para' && b.text == lastPara);
    }
    result.sections = result.sections
        .where((FedNoteSection s) => s.title != null || s.blocks.isNotEmpty)
        .toList();
  }

  return result;
}

/// Extrait les N premiers caractères du corps d'une note (aperçu),
/// sans couper au milieu d'un mot — port de circularNoteExcerpt.
String circularNoteExcerpt(String? rawMessage, [int max = 160]) {
  final String t = (rawMessage ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.length <= max) return t;
  final String cut = t.substring(0, max);
  final int lastSpace = cut.lastIndexOf(' ');
  return '${cut.substring(0, lastSpace > max * 0.6 ? lastSpace : max)}…';
}

/// Date FR courte (yyyy-MM-dd → dd/MM/yyyy).
String fedDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

/// Date FR longue (miroir frLongDate web) : « 11 décembre 2026 ».
String fedLongDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  const List<String> months = <String>[
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];
  final int monthIndex = (int.tryParse(m.group(2)!) ?? 1) - 1;
  final String day = m.group(3)!;
  final String dayNum = day.startsWith('0') ? day.substring(1) : day;
  return '$dayNum ${months[monthIndex]} ${m.group(1)}';
}

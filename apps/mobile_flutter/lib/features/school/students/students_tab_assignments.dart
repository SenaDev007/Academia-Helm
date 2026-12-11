import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Affectations & Mouvements » — réplique 1:1 du web
// (StudentAffectationsMouvementsContent.tsx + AffectationVersClassePhysique.tsx
//  + StudentAssignmentsContent.tsx + ChangementDeSerie.tsx + HistoriqueAffectations.tsx).
//
// Workflow « classe officielle vs classe physique » :
//   1. Affectation vers classe physique  → POST /students/assign-physical-class
//   2. Changement de classe              → POST /students/change-class
//   3. Changement de série               → POST /students/change-series
//   4. Historique                        → GET /students/class-transfers-history
// ═══════════════════════════════════════════════════════════════════════════

class StudentsAssignmentsTab extends ConsumerStatefulWidget {
  const StudentsAssignmentsTab({super.key});

  @override
  ConsumerState<StudentsAssignmentsTab> createState() =>
      _StudentsAssignmentsTabState();
}

class _StudentsAssignmentsTabState extends ConsumerState<StudentsAssignmentsTab> {
  final _AssignmentsRepository _repo =
      _AssignmentsRepository(null); // dio injecté au initState via provider
  final TextEditingController _assignSearchCtrl = TextEditingController();
  final TextEditingController _classSearchCtrl = TextEditingController();
  final TextEditingController _seriesSearchCtrl = TextEditingController();
  final TextEditingController _historySearchCtrl = TextEditingController();
  final TextEditingController _seriesReasonCtrl = TextEditingController();

  // ── Sous-onglets (labels exacts du web) ──
  static const List<({String id, String label, String desc})> _subTabs =
      <({String id, String label, String desc})>[
    (
      id: 'assign-physical',
      label: 'Affectation physique',
      desc: 'Répartir les élèves admis/inscrits (classe officielle) vers les sections physiques (CE1-A, CE1-B…)',
    ),
    (
      id: 'change-class',
      label: 'Changement de classe',
      desc: 'Déplacer des élèves d\u2019une section physique à une autre (même niveau)',
    ),
    (
      id: 'change-series',
      label: 'Changement de série',
      desc: 'Changer la série officielle d\u2019un élève (série A → série D, etc.)',
    ),
    (
      id: 'history',
      label: 'Historique',
      desc: 'Consulter tous les mouvements (affectations, changements de classe/série)',
    ),
  ];

  String _subTab = 'assign-physical';

  // ── Données ──
  bool _loading = true;
  String? _error;
  String _yearId = '';
  List<_NoPhysEnrollment> _withoutClass = const <_NoPhysEnrollment>[];
  List<_PhysClass> _physClasses = const <_PhysClass>[];
  List<_OfficialClass> _officialClasses = const <_OfficialClass>[];
  List<_Enr> _enrollments = const <_Enr>[];
  List<_TransferHistory> _history = const <_TransferHistory>[];

  // ── Sélection : affectation physique ──
  final Set<String> _selectedEnrIds = <String>{};
  String _targetClassId = '';
  String _filterOfficialClassId = '';

  // ── Sélection : changement de classe ──
  String _fromClassId = '';
  String _toClassId = '';
  final Set<String> _selectedStudentIds = <String>{};

  // ── Sélection : changement de série ──
  String _seriesStudentId = '';
  String _targetSeriesId = '';
  String _filterSeriesClassId = '';
  List<_SeriesInfo> _availableSeries = const <_SeriesInfo>[];

  // ── Filtre : historique ──
  String _historyType = '';

  // ── Actions en cours ──
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  @override
  void dispose() {
    _assignSearchCtrl.dispose();
    _classSearchCtrl.dispose();
    _seriesSearchCtrl.dispose();
    _historySearchCtrl.dispose();
    _seriesReasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? enriched = ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      if (year.isEmpty) {
        year = await _repo.activeYearId() ?? '';
      }
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _yearId = year;
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.studentsWithoutPhysicalClass(year),
        _repo.physicalClasses(year),
        _repo.officialClasses(year),
        _repo.classEnrollments(year),
        _repo.history(year),
      ]);
      if (!mounted) return;
      setState(() {
        _withoutClass = res[0] as List<_NoPhysEnrollment>;
        _physClasses = res[1] as List<_PhysClass>;
        _officialClasses = res[2] as List<_OfficialClass>;
        _enrollments = res[3] as List<_Enr>;
        _history = res[4] as List<_TransferHistory>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _AssignmentsRepository.messageOf(e);
      });
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Action 1 — Affecter les élèves sélectionnés vers la classe physique cible
  // (POST /students/assign-physical-class, un appel par élève, comme le web)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _assignPhysical() async {
    if (_yearId.isEmpty || _targetClassId.isEmpty || _selectedEnrIds.isEmpty) return;
    setState(() => _busy = true);
    final String targetName =
        _physClasses.where((_PhysClass c) => c.id == _targetClassId).map((_PhysClass c) => c.name).firstOrNull ?? '';
    int ok = 0;
    int fail = 0;
    for (final String enrId in _selectedEnrIds) {
      final _NoPhysEnrollment? enr =
          _withoutClass.where((_NoPhysEnrollment e) => e.id == enrId).firstOrNull;
      if (enr == null) {
        fail++;
        continue;
      }
      final ({bool ok, String error}) r = await _repo.assignPhysical(
        studentId: enr.studentId,
        academicYearId: _yearId,
        physicalClassId: _targetClassId,
      );
      if (r.ok) {
        ok++;
      } else {
        fail++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedEnrIds.clear();
      _targetClassId = '';
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(fail == 0
          ? 'Affectation réussie — $ok élève(s) affecté(s) vers la classe physique « $targetName ».'
          : 'Affectation partielle — $ok réussi(s), $fail échec(s).'),
      backgroundColor: fail == 0 ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
    _load();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Action 2 — Réinitialiser toutes les affectations physiques de l'année
  // (POST /students/reset-physical-assignments — classes officielles préservées)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _resetAssignments() async {
    if (_yearId.isEmpty) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Réinitialiser les affectations',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: const Text(
          'Cette action va DÉSAFFECTER tous les élèves de leur classe physique actuelle. '
          'Les classes officielles seront PRÉSERVÉES — seules les affectations aux sections '
          'physiques (CE1-A, CE1-B…) seront réinitialisées. Vous pourrez ensuite réaffecter '
          'manuellement les élèves. Voulez-vous continuer ?',
          style: TextStyle(fontSize: 12.5, height: 1.45, color: HelmPalette.graphite700),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: HelmPalette.crimson600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Réinitialiser'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    final ({bool ok, String error}) r = await _repo.resetAssignments(_yearId);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r.ok
          ? 'Affectations réinitialisées — vous pouvez maintenant réaffecter manuellement les élèves.'
          : 'Échec de la réinitialisation : ${r.error}'),
      backgroundColor: r.ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
    if (r.ok) _load();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Action 3 — Transférer les élèves sélectionnés vers la classe d'arrivée
  // (POST /students/change-class, un appel par élève, comme le web)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _changeClass() async {
    if (_fromClassId == _toClassId) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('La classe de départ et d\u2019arrivée doivent être différentes.'),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    if (_yearId.isEmpty || _toClassId.isEmpty || _selectedStudentIds.isEmpty) return;
    setState(() => _busy = true);
    final String fromName = _physClassName(_fromClassId);
    final String toName = _physClassName(_toClassId);
    int ok = 0;
    int fail = 0;
    for (final String studentId in _selectedStudentIds) {
      final ({bool ok, String error}) r = await _repo.changeClass(
        studentId: studentId,
        academicYearId: _yearId,
        newClassId: _toClassId,
      );
      if (r.ok) {
        ok++;
      } else {
        fail++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedStudentIds.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(fail == 0
          ? 'Transfert réussi — $ok élève(s) transféré(s) de « $fromName » vers « $toName ».'
          : 'Transfert partiel — $ok réussi(s), $fail échec(s).'),
      backgroundColor: fail == 0 ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
    _load();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Action 4 — Changer la série officielle d'un élève
  // (POST /students/change-series {studentId, academicYearId, newSeriesId, reason?})
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _changeSeries() async {
    final _Enr? enr =
        _enrollments.where((_Enr e) => e.studentId == _seriesStudentId).firstOrNull;
    if (enr == null || _targetSeriesId.isEmpty) return;
    if (_targetSeriesId == enr.seriesId) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('L\u2019élève est déjà dans cette série.'),
        backgroundColor: HelmPalette.graphite700,
      ));
      return;
    }
    setState(() => _busy = true);
    final ({bool ok, String error}) r = await _repo.changeSeries(
      studentId: enr.studentId,
      academicYearId: _yearId,
      newSeriesId: _targetSeriesId,
      reason: _seriesReasonCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final _SeriesInfo? ns = _availableSeries
        .where((_SeriesInfo s) => s.id == _targetSeriesId)
        .firstOrNull;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r.ok
          ? 'Série changée — ${enr.studentName} est maintenant en série « ${ns?.name ?? ns?.code ?? _targetSeriesId} ».'
          : 'Échec du changement de série : ${r.error}'),
      backgroundColor: r.ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
    if (r.ok) {
      _seriesReasonCtrl.clear();
      setState(() {
        _seriesStudentId = '';
        _targetSeriesId = '';
        _availableSeries = const <_SeriesInfo>[];
      });
      _load();
    }
  }

  String _physClassName(String id) =>
      _physClasses.where((_PhysClass c) => c.id == id).map((_PhysClass c) => c.name).firstOrNull ?? '';

  // ── Listes filtrées ──
  List<_NoPhysEnrollment> get _assignFiltered {
    List<_NoPhysEnrollment> list = _withoutClass;
    if (_filterOfficialClassId.isNotEmpty) {
      list = list
          .where((_NoPhysEnrollment s) => s.academicClassId == _filterOfficialClassId)
          .toList();
    }
    final String q = _assignSearchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((_NoPhysEnrollment s) =>
              '${s.firstName} ${s.lastName}'.toLowerCase().contains(q) ||
              s.matricule.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  List<_Enr> get _fromClassStudents {
    if (_fromClassId.isEmpty) return const <_Enr>[];
    List<_Enr> list =
        _enrollments.where((_Enr e) => e.classId == _fromClassId).toList()
          ..sort((_Enr a, _Enr b) => a.studentName.compareTo(b.studentName));
    final String q = _classSearchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((_Enr e) =>
              e.studentName.toLowerCase().contains(q) || e.matricule.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  int get _toClassCount => _toClassId.isEmpty
      ? 0
      : _enrollments.where((_Enr e) => e.classId == _toClassId).length;

  List<_Enr> get _seriesCandidates {
    List<_Enr> list = _enrollments
        // Le changement de série ne concerne QUE les élèves du Secondaire
        // avec une classe officielle (comme le web).
        .where((_Enr e) =>
            e.academicClassId.isNotEmpty &&
            (e.levelCode == 'SECONDAIRE' || e.levelCode == 'SECONDARY' || e.levelCode == 'SECOND'))
        .toList();
    if (_filterSeriesClassId.isNotEmpty) {
      list = list.where((_Enr e) => e.classId == _filterSeriesClassId).toList();
    }
    final String q = _seriesSearchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((_Enr e) =>
              e.studentName.toLowerCase().contains(q) || e.matricule.toLowerCase().contains(q))
          .toList();
    }
    return list..sort((_Enr a, _Enr b) => a.studentName.compareTo(b.studentName));
  }

  List<_TransferHistory> get _historyFiltered {
    List<_TransferHistory> list = _history;
    if (_historyType.isNotEmpty) {
      list = list.where((_TransferHistory t) => t.transferType == _historyType).toList();
    }
    final String q = _historySearchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((_TransferHistory t) =>
              t.studentName.toLowerCase().contains(q) || t.matricule.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  Map<String, int> get _historyStats {
    final Map<String, int> s = <String, int>{
      'INITIAL_ASSIGNMENT': 0,
      'CLASS_CHANGE': 0,
      'SERIES_CHANGE': 0,
      'PROMOTION': 0,
    };
    for (final _TransferHistory t in _history) {
      s[t.transferType] = (s[t.transferType] ?? 0) + 1;
    }
    return s;
  }

  // Charge les séries disponibles pour l'élève sélectionné (niveau ↔ séries
  // distinctes des AcademicClass du même niveau — même logique que le web).
  Future<void> _loadSeriesFor(_Enr enr) async {
    setState(() {
      _availableSeries = const <_SeriesInfo>[];
      _targetSeriesId = '';
    });
    final List<_AcClass> all = await _repo.allAcademicClasses();
    if (!mounted) return;
    final String levelId = enr.academicLevelId;
    final Map<String, _SeriesInfo> map = <String, _SeriesInfo>{};
    for (final _AcClass c in all) {
      if (levelId.isNotEmpty && c.levelId != levelId) continue;
      final _SeriesInfo? s = c.series;
      if (s != null && !map.containsKey(s.id)) map[s.id] = s;
    }
    final List<_SeriesInfo> list = map.values.toList()
      ..sort((_SeriesInfo a, _SeriesInfo b) => a.name.compareTo(b.name));
    setState(() => _availableSeries = list);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 84, radius: 14),
            ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Sous-onglets (chips, style onglets du module) ──
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _subTabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (BuildContext context, int i) {
                final bool active = _subTabs[i].id == _subTab;
                return Material(
                  color: active ? HelmPalette.navySite : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    onTap: () => setState(() => _subTab = _subTabs[i].id),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: active ? HelmPalette.navySite : HelmPalette.borderLight,
                        ),
                      ),
                      child: Text(
                        _subTabs[i].label,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          color: active ? Colors.white : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          // Description du sous-onglet courant (bandeau italique du web)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: HelmPalette.cloud,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(
              _subTabs.firstWhere((({String id, String label, String desc}) t) => t.id == _subTab).desc,
              style: const TextStyle(
                fontSize: 11,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500,
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_subTab == 'assign-physical') ..._buildAssignPhysical(),
          if (_subTab == 'change-class') ..._buildChangeClass(),
          if (_subTab == 'change-series') ..._buildChangeSeries(),
          if (_subTab == 'history') ..._buildHistory(),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 1 — Affectation vers classe physique
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _buildAssignPhysical() {
    final List<_NoPhysEnrollment> filtered = _assignFiltered;
    final bool allSelected =
        filtered.isNotEmpty && filtered.every((_NoPhysEnrollment s) => _selectedEnrIds.contains(s.id));
    return <Widget>[
      FadeSlideIn(
        delay: Duration.zero,
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('À affecter', _withoutClass.length, const Color(0xFFD97706), const Color(0xFFFFFBEB), Icons.how_to_reg_outlined)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Sélectionnés', _selectedEnrIds.length, const Color(0xFF059669), const Color(0xFFECFDF5), Icons.check_circle_outline)),
          ],
        ),
      ),
      const SizedBox(height: 8),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('Filtrés', filtered.length, HelmPalette.navy600, const Color(0xFFEFF6FF), Icons.filter_list)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Classes physiques', _physClasses.length, const Color(0xFF4F46E5), const Color(0xFFEEF2FF), Icons.domain_outlined)),
          ],
        ),
      ),
      const SizedBox(height: 14),

      // ── Toolbar : titre + réinitialiser ──
      HelmCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.how_to_reg_outlined, size: 15, color: HelmPalette.navy600),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Affectation vers classe physique',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700),
                  ),
                ),
                _AmberButton(
                  label: 'Réinitialiser',
                  icon: Icons.restart_alt,
                  loading: _busy,
                  onPressed: _resetAssignments,
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Sélectionnez les élèves (admis en classe officielle), puis choisissez la section physique cible.',
              style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 10),
            _DropdownField(
              label: 'Filtrer par classe officielle',
              value: _filterOfficialClassId,
              hint: 'Toutes les classes officielles',
              items: _officialClasses
                  .map((_OfficialClass c) => (value: c.id, label: c.displayLabel))
                  .toList(),
              onChanged: (String v) => setState(() => _filterOfficialClassId = v),
            ),
            const SizedBox(height: 10),
            _DropdownField(
              label: 'Classe physique cible',
              value: _targetClassId,
              hint: '— Sélectionner —',
              items: _physClasses
                  .map((_PhysClass c) => (value: c.id, label: c.displayLabel))
                  .toList(),
              onChanged: (String v) => setState(() => _targetClassId = v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),

      // ── Liste des élèves sans classe physique ──
      HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.how_to_reg_outlined, size: 13, color: Color(0xFFD97706)),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'Élèves sans classe physique',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: HelmPalette.graphite700),
                    ),
                  ),
                  if (filtered.isNotEmpty)
                    GestureDetector(
                      onTap: () => setState(() {
                        if (allSelected) {
                          _selectedEnrIds.clear();
                        } else {
                          _selectedEnrIds
                            ..clear()
                            ..addAll(filtered.map((_NoPhysEnrollment s) => s.id));
                        }
                      }),
                      child: Text(
                        allSelected ? 'Tout désélectionner' : 'Tout sélectionner',
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.navy600),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: TextField(
                controller: _assignSearchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: _searchDecoration('Rechercher un élève...'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: <Widget>[
                    const Icon(Icons.check_circle_outline, size: 34, color: Color(0xFF6EE7B7)),
                    const SizedBox(height: 8),
                    const Text(
                      'Tous les élèves ont été affectés à une classe physique',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Aucun élève en attente d\u2019affectation. Utilisez « Réinitialiser les affectations » pour refaire la répartition.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              )
            else
              ...List<Widget>.generate(filtered.length, (int i) {
                final _NoPhysEnrollment s = filtered[i];
                final bool selected = _selectedEnrIds.contains(s.id);
                return FadeSlideIn(
                  delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                  child: InkWell(
                    onTap: () => setState(() {
                      if (selected) {
                        _selectedEnrIds.remove(s.id);
                      } else {
                        _selectedEnrIds.add(s.id);
                      }
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFFFFFBEB) : Colors.transparent,
                        border: Border(bottom: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.6))),
                      ),
                      child: Row(
                        children: <Widget>[
                          SizedBox(
                            width: 20,
                            height: 20,
                            child: Checkbox(
                              value: selected,
                              activeColor: const Color(0xFFF59E0B),
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              onChanged: (bool? v) => setState(() {
                                if (v == true) {
                                  _selectedEnrIds.add(s.id);
                                } else {
                                  _selectedEnrIds.remove(s.id);
                                }
                              }),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: Color(0xFFF1F5F9),
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              s.initials,
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: HelmPalette.graphite500),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  s.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                                ),
                                Text(
                                  s.matricule.isEmpty ? '—' : s.matricule,
                                  style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                                ),
                              ],
                            ),
                          ),
                          if (s.officialClassName != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: Text(
                                s.officialClassName!,
                                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: HelmPalette.navy700),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            if (filtered.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  '${filtered.length} élève(s) · ${_selectedEnrIds.length} sélectionné(s)',
                  style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
              ),
          ],
        ),
      ),

      // ── Récapitulatif + confirmation (bannière bleue du web) ──
      if (_targetClassId.isNotEmpty && _selectedEnrIds.isNotEmpty) ...<Widget>[
        const SizedBox(height: 10),
        FadeSlideIn(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_selectedEnrIds.length} élève(s) seront affectés vers la classe physique ${_physClassName(_targetClassId)}',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HelmPalette.navy800),
                ),
                const SizedBox(height: 10),
                GradientButton(
                  label: 'Confirmer l\u2019affectation',
                  icon: Icons.check_circle_outline,
                  loading: _busy,
                  onPressed: _assignPhysical,
                  height: 44,
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 2 — Changement de classe
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _buildChangeClass() {
    final List<_PhysClass> sortedClasses = _sortedPhysClasses();
    final List<_Enr> students = _fromClassStudents;
    final bool allSelected =
        students.isNotEmpty && students.every((_Enr e) => _selectedStudentIds.contains(e.studentId));
    return <Widget>[
      FadeSlideIn(
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('Classes', sortedClasses.length, HelmPalette.navy600, const Color(0xFFEFF6FF), Icons.share)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Élèves affectés', _enrollments.length, const Color(0xFF059669), const Color(0xFFECFDF5), Icons.groups)),
          ],
        ),
      ),
      const SizedBox(height: 8),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('Classe départ', students.length, const Color(0xFFD97706), const Color(0xFFFFFBEB), Icons.logout)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Classe arrivée', _toClassCount, const Color(0xFF4F46E5), const Color(0xFFEEF2FF), Icons.login)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      HelmCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Row(
              children: <Widget>[
                Icon(Icons.swap_horiz, size: 15, color: HelmPalette.navy600),
                SizedBox(width: 6),
                Text('Changement de classe',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Sélectionnez une classe de départ, choisissez les élèves à transférer, puis sélectionnez la classe d\u2019arrivée.',
              style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 10),
            _DropdownField(
              label: 'Classe de départ',
              value: _fromClassId,
              hint: '— Sélectionner —',
              items: sortedClasses.map((_PhysClass c) => (value: c.id, label: c.displayLabel)).toList(),
              onChanged: (String v) => setState(() {
                _fromClassId = v;
                _selectedStudentIds.clear();
              }),
            ),
            const SizedBox(height: 10),
            _DropdownField(
              label: 'Classe d\u2019arrivée',
              value: _toClassId,
              hint: '— Sélectionner —',
              items: sortedClasses.map((_PhysClass c) => (value: c.id, label: c.displayLabel)).toList(),
              onChanged: (String v) => setState(() => _toClassId = v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (_fromClassId.isEmpty)
        const HelmCard(
          child: Center(
            child: Text(
              'Choisissez d\u2019abord une classe de départ pour afficher ses élèves.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
            ),
          ),
        )
      else
        HelmCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Élèves de ${_physClassName(_fromClassId)}',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: HelmPalette.graphite700),
                      ),
                    ),
                    if (students.isNotEmpty)
                      GestureDetector(
                        onTap: () => setState(() {
                          if (allSelected) {
                            _selectedStudentIds.clear();
                          } else {
                            _selectedStudentIds
                              ..clear()
                              ..addAll(students.map((_Enr e) => e.studentId));
                          }
                        }),
                        child: Text(
                          allSelected ? 'Tout désélectionner' : 'Tout sélectionner',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.navy600),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: TextField(
                  controller: _classSearchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: _searchDecoration('Rechercher un élève...'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
              if (students.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(18),
                  child: Text(
                    'Aucun élève dans cette classe.',
                    style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                  ),
                )
              else
                ...List<Widget>.generate(students.length, (int i) {
                  final _Enr e = students[i];
                  final bool selected = _selectedStudentIds.contains(e.studentId);
                  return FadeSlideIn(
                    delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                    child: InkWell(
                      onTap: () => setState(() {
                        if (selected) {
                          _selectedStudentIds.remove(e.studentId);
                        } else {
                          _selectedStudentIds.add(e.studentId);
                        }
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: selected ? const Color(0xFFEFF6FF) : Colors.transparent,
                          border: Border(bottom: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.6))),
                        ),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: Checkbox(
                                value: selected,
                                activeColor: HelmPalette.navy600,
                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                onChanged: (bool? v) => setState(() {
                                  if (v == true) {
                                    _selectedStudentIds.add(e.studentId);
                                  } else {
                                    _selectedStudentIds.remove(e.studentId);
                                  }
                                }),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(color: Color(0xFFF1F5F9), shape: BoxShape.circle),
                              child: Text(
                                e.initials,
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: HelmPalette.graphite500),
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    e.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                                  ),
                                  Text(
                                    e.matricule.isEmpty ? '—' : e.matricule,
                                    style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      if (_fromClassId.isNotEmpty && _toClassId.isNotEmpty && _selectedStudentIds.isNotEmpty) ...<Widget>[
        const SizedBox(height: 10),
        FadeSlideIn(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_selectedStudentIds.length} élève(s) seront transférés de « ${_physClassName(_fromClassId)} » vers « ${_physClassName(_toClassId)} » (${_toClassCount} élève(s) déjà présent(s)).',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: HelmPalette.navy800),
                ),
                const SizedBox(height: 10),
                GradientButton(
                  label: 'Transférer →',
                  icon: Icons.arrow_forward,
                  loading: _busy,
                  onPressed: _changeClass,
                  height: 44,
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  List<_PhysClass> _sortedPhysClasses() {
    final List<_PhysClass> list = List<_PhysClass>.from(_physClasses);
    list.sort((_PhysClass a, _PhysClass b) {
      final int oa = _levelOrder(a.levelCode);
      final int ob = _levelOrder(b.levelCode);
      if (oa != ob) return oa - ob;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 3 — Changement de série
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _buildChangeSeries() {
    final List<_Enr> candidates = _seriesCandidates;
    final _Enr? selected =
        candidates.where((_Enr e) => e.studentId == _seriesStudentId).firstOrNull;
    final String currentSeriesLabel = selected == null
        ? '—'
        : (selected.seriesId.isEmpty
            ? '— Aucune série —'
            : '${selected.seriesName}${selected.seriesCode.isNotEmpty ? ' (${selected.seriesCode})' : ''}');
    return <Widget>[
      FadeSlideIn(
        child: HelmCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.refresh, size: 15, color: HelmPalette.navy600),
                  SizedBox(width: 6),
                  Text('Changement de série officielle',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Le changement de série ne concerne que les élèves du Secondaire disposant d\u2019une classe officielle.',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              _DropdownField(
                label: 'Filtrer par classe physique',
                value: _filterSeriesClassId,
                hint: 'Toutes les classes',
                items: _sortedPhysClasses().map((_PhysClass c) => (value: c.id, label: c.displayLabel)).toList(),
                onChanged: (String v) => setState(() => _filterSeriesClassId = v),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 10),
      HelmCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: TextField(
                controller: _seriesSearchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: _searchDecoration('Rechercher un élève...'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
            if (candidates.isEmpty)
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text(
                  'Aucun élève du Secondaire avec classe officielle trouvé.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                ),
              )
            else
              ...List<Widget>.generate(candidates.length, (int i) {
                final _Enr e = candidates[i];
                final bool selected = e.studentId == _seriesStudentId;
                return FadeSlideIn(
                  delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                  child: InkWell(
                    onTap: () {
                      setState(() => _seriesStudentId = e.studentId);
                      _loadSeriesFor(e);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFFEFF6FF) : Colors.transparent,
                        border: Border(bottom: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.6))),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            selected ? Icons.radio_button_checked : Icons.radio_button_off,
                            size: 18,
                            color: selected ? HelmPalette.navy600 : HelmPalette.borderInput,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  e.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                                ),
                                Text(
                                  'Classe : ${e.className ?? '—'} · Série : ${e.seriesId.isEmpty ? '—' : e.seriesName}',
                                  style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            e.matricule.isEmpty ? '—' : e.matricule,
                            style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
      const SizedBox(height: 10),
      FadeSlideIn(
        child: HelmCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text('Série actuelle', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: HelmPalette.graphite500)),
                  ),
                  Text(
                    currentSeriesLabel,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _DropdownField(
                label: 'Nouvelle série',
                value: _targetSeriesId,
                hint: selected == null ? 'Sélectionnez d\u2019abord un élève' : '— Choisir une série —',
                items: _availableSeries
                    .map((_SeriesInfo s) => (value: s.id, label: '${s.name}${s.code.isNotEmpty ? ' (${s.code})' : ''}'))
                    .toList(),
                onChanged: selected == null
                    ? null
                    : (String v) => setState(() => _targetSeriesId = v),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _seriesReasonCtrl,
                decoration: _inputDecoration('Motif (optionnel)', 'Ex : réorientation, changement de spécialité...'),
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              GradientButton(
                label: 'Changer la série',
                icon: Icons.swap_horiz,
                loading: _busy,
                onPressed: (_seriesStudentId.isNotEmpty && _targetSeriesId.isNotEmpty) ? _changeSeries : null,
                height: 44,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 4 — Historique des affectations (HistoriqueAffectations.tsx)
  // ═════════════════════════════════════════════════════════════════════════
  List<Widget> _buildHistory() {
    final Map<String, int> stats = _historyStats;
    final List<_TransferHistory> filtered = _historyFiltered;
    return <Widget>[
      FadeSlideIn(
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('Affect. initiales', stats['INITIAL_ASSIGNMENT'] ?? 0, const Color(0xFF059669), const Color(0xFFECFDF5), Icons.history)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Chgt. de classe', stats['CLASS_CHANGE'] ?? 0, HelmPalette.navy600, const Color(0xFFEFF6FF), Icons.history)),
          ],
        ),
      ),
      const SizedBox(height: 8),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        child: Row(
          children: <Widget>[
            Expanded(child: _StatCard('Chgt. de série', stats['SERIES_CHANGE'] ?? 0, const Color(0xFF7E22CE), const Color(0xFFF5F3FF), Icons.history)),
            const SizedBox(width: 8),
            Expanded(child: _StatCard('Promotions', stats['PROMOTION'] ?? 0, const Color(0xFFB45309), const Color(0xFFFFFBEB), Icons.history)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      HelmCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Row(
              children: <Widget>[
                Icon(Icons.history, size: 15, color: HelmPalette.graphite700),
                SizedBox(width: 6),
                Text('Historique des mouvements',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _historySearchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: _searchDecoration('Rechercher un élève...'),
              style: const TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            _DropdownField(
              label: 'Type de mouvement',
              value: _historyType,
              hint: 'Tous les types',
              items: const <({String value, String label})>[
                (value: 'INITIAL_ASSIGNMENT', label: 'Affectations initiales'),
                (value: 'CLASS_CHANGE', label: 'Changements de classe'),
                (value: 'SERIES_CHANGE', label: 'Changements de série'),
                (value: 'PROMOTION', label: 'Promotions'),
              ],
              onChanged: (String v) => setState(() => _historyType = v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (filtered.isEmpty)
        const HelmCard(
          child: Padding(
            padding: EdgeInsets.all(18),
            child: Column(
              children: <Widget>[
                Icon(Icons.history, size: 34, color: Color(0xFFCBD5E1)),
                SizedBox(height: 8),
                Text(
                  'Aucun mouvement enregistré',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
                ),
                SizedBox(height: 3),
                Text(
                  'Les affectations et changements de classe/série apparaîtront ici une fois effectués.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        )
      else
        ...List<Widget>.generate(filtered.length, (int i) {
          final _TransferHistory t = filtered[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FadeSlideIn(
              delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
              child: HelmCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.calendar_month, size: 13, color: HelmPalette.graphite500),
                        const SizedBox(width: 5),
                        Text(
                          _fmtDate(t.transferDate),
                          style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: t.typeBadge.bg,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: t.typeBadge.bg),
                          ),
                          child: Text(
                            t.typeBadge.label,
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: t.typeBadge.fg),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t.displayName,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                    ),
                    Text(
                      t.matricule.isEmpty ? '—' : t.matricule,
                      style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text('De', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: HelmPalette.graphite500)),
                              Text(
                                t.fromLabel,
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite700),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.arrow_forward, size: 14, color: HelmPalette.graphite500),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text('Vers', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: HelmPalette.graphite500)),
                              Text(
                                t.toLabel,
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (t.reason.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        'Motif : ${t.reason}',
                        style: const TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }),
      if (filtered.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${filtered.length} mouvement(s) affiché(s) sur ${_history.length} total',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
        ),
    ];
  }

  // ── Décorations partagées ──
  InputDecoration _searchDecoration(String hint) => InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search, size: 16, color: HelmPalette.graphite500),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );

  InputDecoration _inputDecoration(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: HelmPalette.graphite500),
        hintStyle: const TextStyle(fontSize: 11, color: HelmPalette.borderInput),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers _getRaw/_get/_clean que students_repository
// + helpers POST pour les mutations (erreurs remontées, non silencieuses).
// ═══════════════════════════════════════════════════════════════════════════
class _AssignmentsRepository {
  _AssignmentsRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository des affectations');
    }
    return d;
  }

  // GET /students/students-without-physical-class?academicYearId=...
  Future<List<_NoPhysEnrollment>> studentsWithoutPhysicalClass(String yearId) async {
    final dynamic data = await _getRaw(
      '/students/students-without-physical-class',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    final List<dynamic> list = _asList(data);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_NoPhysEnrollment.fromJson)
        .toList();
  }

  // GET /classes?academicYearId=… paginé (miroir BFF web /api/all-classes —
  // cette route n'existe pas dans NestJS, on pagine /classes directement).
  Future<List<_PhysClass>> physicalClasses(String yearId) async {
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'limit': '100',
          'page': '$page',
        },
      );
      final List<dynamic> part = _asList(data);
      for (final dynamic c in part) {
        final String cid = c is Map ? (c['id']?.toString() ?? '') : '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list.whereType<Map<String, dynamic>>().map(_PhysClass.fromJson).toList();
  }

  // GET /academic-classes?isActive=true&academicYearId=... (classes officielles)
  Future<List<_OfficialClass>> officialClasses(String yearId) async {
    final dynamic data = await _getRaw(
      '/academic-classes',
      query: <String, dynamic>{'isActive': 'true', 'academicYearId': yearId},
    );
    final List<dynamic> list = _asList(data);
    return list.whereType<Map<String, dynamic>>().map(_OfficialClass.fromJson).toList();
  }

  // GET /academic-classes?isActive=true (toutes — pour les séries)
  Future<List<_AcClass>> allAcademicClasses() async {
    final dynamic data = await _getRaw(
      '/academic-classes',
      query: <String, dynamic>{'isActive': 'true'},
    );
    final List<dynamic> list = _asList(data);
    return list.whereType<Map<String, dynamic>>().map(_AcClass.fromJson).toList();
  }

  // GET /students/enrollments?academicYearId=...
  Future<List<_Enr>> classEnrollments(String yearId) async {
    final dynamic data = await _getRaw(
      '/students/enrollments',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    final List<dynamic> list = _asList(data);
    return list.whereType<Map<String, dynamic>>().map(_Enr.fromJson).toList();
  }

  // GET /students/class-transfers-history?academicYearId=...
  Future<List<_TransferHistory>> history(String yearId) async {
    final dynamic data = await _getRaw(
      '/students/class-transfers-history',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    final List<dynamic> list = _asList(data);
    return list.whereType<Map<String, dynamic>>().map(_TransferHistory.fromJson).toList();
  }

  // POST /students/assign-physical-class {studentId, academicYearId, physicalClassId}
  Future<({bool ok, String error})> assignPhysical({
    required String studentId,
    required String academicYearId,
    required String physicalClassId,
  }) =>
      _post('/students/assign-physical-class', <String, dynamic>{
        'studentId': studentId,
        'academicYearId': academicYearId,
        'physicalClassId': physicalClassId,
      });

  // POST /students/reset-physical-assignments {academicYearId}
  Future<({bool ok, String error})> resetAssignments(String academicYearId) =>
      _post('/students/reset-physical-assignments', <String, dynamic>{
        'academicYearId': academicYearId,
      });

  // POST /students/change-class {studentId, academicYearId, newClassId}
  Future<({bool ok, String error})> changeClass({
    required String studentId,
    required String academicYearId,
    required String newClassId,
  }) =>
      _post('/students/change-class', <String, dynamic>{
        'studentId': studentId,
        'academicYearId': academicYearId,
        'newClassId': newClassId,
      });

  // POST /students/change-series {studentId, academicYearId, newSeriesId, reason?}
  Future<({bool ok, String error})> changeSeries({
    required String studentId,
    required String academicYearId,
    required String newSeriesId,
    String? reason,
  }) =>
      _post('/students/change-series', <String, dynamic>{
        'studentId': studentId,
        'academicYearId': academicYearId,
        'newSeriesId': newSeriesId,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      });

  // Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null; // silencieux par appel, comme le web (section vide)
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  /// POST non silencieux : retourne (ok, error) — utilisé pour les mutations.
  Future<({bool ok, String error})> _post(String path, Map<String, dynamic> body) async {
    try {
      await dio.post<dynamic>(path, data: body);
      return (ok: true, error: '');
    } catch (e) {
      return (ok: false, error: messageOf(e));
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  List<dynamic> _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final dynamic d = data['data'];
      if (d is List) return d;
    }
    return const <dynamic>[];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing tolérant — mêmes règles que students_models.dart)
// ═══════════════════════════════════════════════════════════════════════════

/// Inscription d'un élève SANS classe physique (GET students-without-physical-class).
class _NoPhysEnrollment {
  final String id; // id de l'inscription (enrollment)
  final String studentId;
  final String firstName;
  final String lastName;
  final String matricule;
  final String? academicClassId;
  final String? officialClassName;

  const _NoPhysEnrollment({
    required this.id,
    required this.studentId,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    this.academicClassId,
    this.officialClassName,
  });

  String get displayName => '${lastName.toUpperCase()} ${_cap(firstName)}';
  String get initials {
    final String a = lastName.isNotEmpty ? lastName[0] : '?';
    final String b = firstName.isNotEmpty ? firstName[0] : '';
    return (a + b).toUpperCase();
  }

  factory _NoPhysEnrollment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> ac = json['academicClass'] is Map<String, dynamic>
        ? json['academicClass'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return _NoPhysEnrollment(
      id: _s(json['id']) ?? '',
      studentId: _s(student['id']) ?? _s(json['studentId']) ?? '',
      firstName: _s(student['firstName']) ?? '',
      lastName: _s(student['lastName']) ?? '',
      matricule: _s(student['matricule']) ?? _s(student['studentCode']) ?? '',
      academicClassId: _s(ac['id'] ?? json['academicClassId']),
      officialClassName: _s(ac['name']),
    );
  }
}

/// Classe physique (GET /all-classes) — avec classe officielle rattachée.
class _PhysClass {
  final String id;
  final String name;
  final String? levelName;
  final String? levelCode;
  final String? officialClassId;
  final int? capacity;

  const _PhysClass({
    required this.id,
    required this.name,
    this.levelName,
    this.levelCode,
    this.officialClassId,
    this.capacity,
  });

  String get displayLabel =>
      '${levelName != null && levelName!.isNotEmpty ? '$levelName · ' : ''}$name';

  factory _PhysClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : (json['level'] is Map<String, dynamic> ? json['level'] as Map<String, dynamic> : const <String, dynamic>{});
    return _PhysClass(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? '',
      levelName: _s(level['name'] ?? level['label']),
      levelCode: _s(level['code']),
      officialClassId: _s(json['officialClassId']),
      capacity: _i(json['capacity']),
    );
  }
}

/// Classe officielle AcademicClass (GET /academic-classes).
class _OfficialClass {
  final String id;
  final String name;
  final String? levelName;

  const _OfficialClass({required this.id, required this.name, this.levelName});

  String get displayLabel =>
      '${levelName != null && levelName!.isNotEmpty ? '$levelName · ' : ''}$name';

  factory _OfficialClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['level'] is Map<String, dynamic>
        ? json['level'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return _OfficialClass(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? '',
      levelName: _s(level['name'] ?? level['label']),
    );
  }
}

/// Série (extraite des AcademicClass — {id, name, code}).
class _SeriesInfo {
  final String id;
  final String name;
  final String code;
  const _SeriesInfo({required this.id, required this.name, required this.code});

  factory _SeriesInfo.fromJson(Map<String, dynamic> json) => _SeriesInfo(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? '',
        code: _s(json['code']) ?? '',
      );
}

/// AcademicClass complète (pour déduire les séries du même niveau).
class _AcClass {
  final String id;
  final String levelId;
  final _SeriesInfo? series;

  const _AcClass({required this.id, required this.levelId, this.series});

  factory _AcClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['level'] is Map<String, dynamic>
        ? json['level'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final dynamic s = json['series'];
    return _AcClass(
      id: _s(json['id']) ?? '',
      levelId: _s(level['id'] ?? json['levelId']) ?? '',
      series: s is Map<String, dynamic> ? _SeriesInfo.fromJson(s) : null,
    );
  }
}

/// Inscription d'un élève (GET /students/enrollments) — pour changement de
/// classe et de série (classe physique + classe officielle + série + niveau).
class _Enr {
  final String id;
  final String studentId;
  final String firstName;
  final String lastName;
  final String matricule;
  final String classId;
  final String? className;
  final String levelCode;
  final String academicClassId;
  final String academicLevelId;
  final String seriesId;
  final String seriesName;
  final String seriesCode;

  const _Enr({
    required this.id,
    required this.studentId,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.classId,
    this.className,
    required this.levelCode,
    required this.academicClassId,
    required this.academicLevelId,
    required this.seriesId,
    required this.seriesName,
    required this.seriesCode,
  });

  String get displayName => '${lastName.toUpperCase()} ${_cap(firstName)}';
  String get studentName => '$lastName $firstName'.trim();
  String get initials {
    final String a = lastName.isNotEmpty ? lastName[0] : '?';
    final String b = firstName.isNotEmpty ? firstName[0] : '';
    return (a + b).toUpperCase();
  }

  factory _Enr.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> clsLevel = cls['schoolLevel'] is Map<String, dynamic>
        ? cls['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> ac = json['academicClass'] is Map<String, dynamic>
        ? json['academicClass'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> acLevel = ac['level'] is Map<String, dynamic>
        ? ac['level'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final dynamic s = ac['series'];
    final Map<String, dynamic> series =
        s is Map<String, dynamic> ? s : const <String, dynamic>{};
    return _Enr(
      id: _s(json['id']) ?? '',
      studentId: _s(student['id']) ?? '',
      firstName: _s(student['firstName']) ?? '',
      lastName: _s(student['lastName']) ?? '',
      matricule: _s(student['matricule']) ?? _s(student['studentCode']) ?? '',
      classId: _s(cls['id'] ?? json['classId']) ?? '',
      className: _s(cls['name']),
      levelCode: (_s(clsLevel['code']) ?? '').toUpperCase(),
      academicClassId: _s(ac['id'] ?? json['academicClassId']) ?? '',
      academicLevelId: _s(acLevel['id'] ?? ac['levelId']) ?? '',
      seriesId: _s(series['id']) ?? '',
      seriesName: _s(series['name']) ?? '',
      seriesCode: _s(series['code']) ?? '',
    );
  }
}

/// Mouvement d'affectation (GET /students/class-transfers-history).
class _TransferHistory {
  final String id;
  final String studentName;
  final String matricule;
  final String? fromClassName;
  final String? toClassName;
  final String fromSeriesId;
  final String toSeriesId;
  final String transferDate;
  final String reason;
  final String transferType;

  const _TransferHistory({
    required this.id,
    required this.studentName,
    required this.matricule,
    this.fromClassName,
    this.toClassName,
    required this.fromSeriesId,
    required this.toSeriesId,
    required this.transferDate,
    required this.reason,
    required this.transferType,
  });

  String get displayName => studentName;

  String get fromLabel =>
      fromClassName ?? (fromSeriesId.isNotEmpty ? 'Série ${_short(fromSeriesId)}' : '—');
  String get toLabel =>
      toClassName ?? (toSeriesId.isNotEmpty ? 'Série ${_short(toSeriesId)}' : '—');

  static String _short(String id) => id.length > 8 ? '${id.substring(0, 8)}…' : id;

  ({String label, Color bg, Color fg}) get typeBadge {
    switch (transferType) {
      case 'INITIAL_ASSIGNMENT':
        return (label: 'Affectation initiale', bg: const Color(0xFFECFDF5), fg: const Color(0xFF047857));
      case 'CLASS_CHANGE':
        return (label: 'Changement de classe', bg: const Color(0xFFEFF6FF), fg: HelmPalette.navy700);
      case 'SERIES_CHANGE':
        return (label: 'Changement de série', bg: const Color(0xFFF5F3FF), fg: const Color(0xFF7E22CE));
      case 'PROMOTION':
        return (label: 'Promotion', bg: const Color(0xFFFFFBEB), fg: const Color(0xFFB45309));
      default:
        return (label: transferType.isEmpty ? 'Mouvement' : transferType,
            bg: const Color(0xFFF8FAFC),
            fg: const Color(0xFF334155));
    }
  }

  factory _TransferHistory.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> from = json['fromClass'] is Map<String, dynamic>
        ? json['fromClass'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> to = json['toClass'] is Map<String, dynamic>
        ? json['toClass'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final String last = _s(student['lastName']) ?? '';
    final String first = _s(student['firstName']) ?? '';
    return _TransferHistory(
      id: _s(json['id']) ?? '',
      studentName: '${last.toUpperCase()} ${_cap(first)}'.trim(),
      matricule: _s(student['matricule']) ?? _s(student['studentCode']) ?? '',
      fromClassName: _s(from['name']),
      toClassName: _s(to['name']),
      fromSeriesId: _s(json['fromSeriesId']) ?? '',
      toSeriesId: _s(json['toSeriesId']) ?? '',
      transferDate: _s(json['transferDate']) ?? '',
      reason: _s(json['reason']) ?? '',
      transferType: _s(json['transferType']) ?? '',
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets privés réutilisables (style du module Élèves)
// ═══════════════════════════════════════════════════════════════════════════

class _StatCard extends StatelessWidget {
  const _StatCard(this.label, this.value, this.color, this.bg, this.icon);

  final String label;
  final int value;
  final Color color;
  final Color bg;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700, color: color.withValues(alpha: 0.85), letterSpacing: 0.4),
                ),
                Text(
                  '$value',
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: color, letterSpacing: -0.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AmberButton extends StatelessWidget {
  const _AmberButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFFFBEB),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: loading ? null : onPressed,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: const Color(0xFFFDE68A)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              loading
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.8, color: Color(0xFFB45309)),
                    )
                  : Icon(icon, size: 13, color: const Color(0xFFB45309)),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Select stylisé — bordure ronde navySite 15 % (décoration des champs du projet).
class _DropdownField extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String value;
  final String hint;
  final List<({String value, String label})> items;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: HelmPalette.graphite500, letterSpacing: 0.4),
        ),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value.isEmpty ? null : value,
              isExpanded: true,
              icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: HelmPalette.graphite500),
              hint: Text(hint, style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(
                  value: '',
                  child: Text(hint, style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
                ),
                ...items.map((({String value, String label}) it) => DropdownMenuItem<String>(
                      value: it.value,
                      child: Text(
                        it.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
                      ),
                    )),
              ],
              onChanged: onChanged == null
                  ? null
                  : (String? v) {
                      if (v != null) onChanged!(v);
                    },
            ),
          ),
        ),
      ],
    );
  }
}

// ── Helpers de parsing / formatage (copies locales, comme exigé) ──
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

int? _i(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

String _cap(String v) =>
    v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1).toLowerCase()}';

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

// Ordre pédagogique des niveaux (Maternelle < Primaire < Secondaire) — web.
int _levelOrder(String? code) {
  switch ((code ?? '').toUpperCase()) {
    case 'MATERNELLE':
    case 'MAT':
      return 1;
    case 'PRIMAIRE':
    case 'PRIMARY':
      return 2;
    case 'SECONDAIRE':
    case 'SECONDARY':
    case 'SECOND':
      return 3;
    default:
      return 99;
  }
}

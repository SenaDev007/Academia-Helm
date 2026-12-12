import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_promo_repository.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Examens nationaux » (Academia Federis).
// Miroir EXACT du flux web (national-exams/page.tsx) :
//   • GET /federis/school/national-exams — éligibilité : sessions
//     (CEP / BEPC / Baccalauréat / CAP) disponibles + patronats rattachés
//   • GET /federis/school/national-exams/:type/candidates — candidats
//     groupés par série (Bac, hasSeries) ou par classe, sélection
//     précochée (selected), statut de soumission + destinataires
//   • Sélection par cases à cocher (élève / groupe entier) puis
//     « Soumettre la sélection » → POST /federis/school/national-exams/
//     :type/submit avec le body EXACT du web {studentIds: [...]} →
//     snackbar + rechargement (statut sélection à jour)
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String label, IconData icon, Color color})> kNationalExamTypes =
    <String, ({String label, IconData icon, Color color})>{
  'CEP': (label: 'CEP', icon: Icons.school, color: HelmPalette.navy700),
  'BEPC': (label: 'BEPC', icon: Icons.menu_book, color: Color(0xFF047857)),
  'BAC': (label: 'Baccalauréat', icon: Icons.workspace_premium, color: Color(0xFFB45309)),
  'CAP': (label: 'CAP', icon: Icons.construction, color: Color(0xFF9333EA)),
};

/// Session d'examen national (élargissement de NationalExam : éligibilité web).
class _NatExam {
  final String type;
  final String label;
  final String? fullLabel;
  final bool available;
  final int studentCount;
  final Map<String, dynamic>? submission;

  const _NatExam({
    required this.type,
    required this.label,
    this.fullLabel,
    required this.available,
    required this.studentCount,
    this.submission,
  });

  factory _NatExam.fromMap(Map<String, dynamic> m) => _NatExam(
        type: '${m['type'] ?? m['examType'] ?? ''}',
        label: '${m['label'] ?? m['type'] ?? ''}',
        fullLabel: m['fullLabel']?.toString(),
        available: m['available'] != false,
        studentCount: promoIntOf(m['studentCount']) ?? 0,
        submission: m['submission'] is Map<String, dynamic>
            ? m['submission'] as Map<String, dynamic>
            : null,
      );
}

class ExamsNationalTab extends ConsumerStatefulWidget {
  const ExamsNationalTab({super.key});

  @override
  ConsumerState<ExamsNationalTab> createState() => _ExamsNationalTabState();
}

class _ExamsNationalTabState extends ConsumerState<ExamsNationalTab> {
  ExamsRepository? _repo;
  ExamsPromoRepository? _promo;

  bool _loading = true;
  String? _error;
  List<_NatExam> _exams = const <_NatExam>[];
  List<String> _patronats = const <String>[];
  String? _yearLabel;
  String? _selectedType;

  bool _candidatesLoading = false;
  bool _hasSeries = false;
  List<Map<String, dynamic>> _students = const <Map<String, dynamic>>[];
  List<({String key, String label, int count})> _groups =
      const <({String key, String label, int count})>[];
  Map<String, dynamic>? _submission;
  List<String> _targetNames = const <String>[];
  Set<String> _selected = <String>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  // ── Chargement (éligibilité — web loadEligibility) ─────────────────────────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _promo ??= ExamsPromoRepository(ref.read(apiClientProvider).dio);
    _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? eligibility = await _promo!.nationalEligibility();
      if (!mounted) return;
      if (eligibility == null) {
        // Repli : liste simple (ancien affichage préservé).
        final List<NationalExam> exams = await _repo!.nationalExams();
        if (!mounted) return;
        setState(() {
          _exams = exams
              .map((NationalExam n) => _NatExam(
                    type: n.type,
                    label: n.label ?? n.type,
                    fullLabel: n.label,
                    available: true,
                    studentCount: n.candidatesCount,
                  ))
              .toList();
          _patronats = const <String>[];
          _yearLabel = null;
          _loading = false;
          if (exams.isEmpty) _error = null;
        });
        return;
      }
      final List<Map<String, dynamic>> examRows =
          (eligibility['exams'] as List<dynamic>? ?? const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .toList();
      final List<String> patronatNames =
          (eligibility['patronats'] as List<dynamic>? ?? const <dynamic>[])
              .whereType<Map<String, dynamic>>()
              .map((Map<String, dynamic> p) => '${p['name'] ?? ''}')
              .where((String n) => n.isNotEmpty)
              .toList();
      final Map<String, dynamic>? ay =
          eligibility['academicYear'] is Map<String, dynamic>
              ? eligibility['academicYear'] as Map<String, dynamic>
              : null;
      setState(() {
        _exams = examRows
            .map(_NatExam.fromMap)
            .where((_NatExam e) => e.type.isNotEmpty)
            .toList();
        _patronats = patronatNames;
        _yearLabel = ay == null
            ? null
            : ('${ay['label'] ?? ay['name'] ?? ''}'.isEmpty
                ? null
                : '${ay['label'] ?? ay['name']}');
        _loading = false;
      });
      // Auto-sélection du premier examen disponible (web exact).
      if (_selectedType == null) {
        for (final _NatExam e in _exams) {
          if (e.available) {
            await _openCandidates(e.type);
            return;
          }
        }
      } else if (_exams.any((_NatExam e) => e.type == _selectedType)) {
        await _openCandidates(_selectedType!);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  // ── Candidats (web loadCandidates) ─────────────────────────────────────────

  String _groupKeyOf(Map<String, dynamic> s, bool hasSeries) => hasSeries
      ? '${s['series'] ?? 'NON PRECISEE'}'
      : '${s['className'] ?? 'NON ASSIGNEE'}';

  String _groupLabelOf(String key, bool hasSeries) => hasSeries
      ? (key == 'NON PRECISEE' ? 'Série non précisée' : 'Série $key')
      : (key == 'NON ASSIGNEE' ? 'Classe non assignée' : key);

  Future<void> _openCandidates(String type) async {
    setState(() {
      _selectedType = type;
      _candidatesLoading = true;
      _students = const <Map<String, dynamic>>[];
      _groups = const <({String key, String label, int count})>[];
      _selected = <String>{};
      _submission = null;
      _targetNames = const <String>[];
      _hasSeries = false;
    });
    final Map<String, dynamic>? data = await _promo!.nationalCandidates(type);
    if (!mounted) return;
    if (data == null) {
      setState(() => _candidatesLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Impossible de charger la liste des élèves.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final List<Map<String, dynamic>> students =
        (data['students'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final bool hasSeries = data['hasSeries'] == true;

    // Groupes [{key,label,count}] — null-safe (accepte id / series).
    final List<({String key, String label, int count})> groups =
        <({String key, String label, int count})>[];
    final List<Map<String, dynamic>> groupRows =
        (data['groups'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    for (final Map<String, dynamic> g in groupRows) {
      final String key = '${g['key'] ?? g['id'] ?? g['series'] ?? ''}';
      if (key.isEmpty) continue;
      groups.add((
        key: key,
        label: '${g['label'] ?? _groupLabelOf(key, hasSeries)}',
        count: promoIntOf(g['count']) ?? 0,
      ));
    }
    // Repli : dérivation locale identique au backend (par série si hasSeries,
    // sinon par classe) si la réponse n'apporte pas de groupes.
    if (groups.isEmpty && students.isNotEmpty) {
      final Map<String, int> counts = <String, int>{};
      for (final Map<String, dynamic> s in students) {
        final String key = _groupKeyOf(s, hasSeries);
        counts[key] = (counts[key] ?? 0) + 1;
      }
      final List<String> keys = counts.keys.toList()..sort((String a, String b) => a.compareTo(b));
      for (final String key in keys) {
        groups.add((key: key, label: _groupLabelOf(key, hasSeries), count: counts[key] ?? 0));
      }
    }

    // Sélection précochée (web : students.filter(s => s.selected)).
    final Set<String> preselected = <String>{};
    for (final Map<String, dynamic> s in students) {
      if (s['selected'] == true) preselected.add('${s['id']}');
    }
    final List<String> targets =
        (data['patronatTargets'] as List<dynamic>? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> t) => '${t['name'] ?? ''}')
            .where((String n) => n.isNotEmpty)
            .toList();

    setState(() {
      _hasSeries = hasSeries;
      _students = students;
      _groups = groups;
      _submission = data['submission'] is Map<String, dynamic>
          ? data['submission'] as Map<String, dynamic>
          : null;
      _targetNames = targets;
      _selected = preselected;
      _candidatesLoading = false;
    });
  }

  // ── Sélection (web toggleStudent / toggleGroup) ────────────────────────────

  void _toggleStudent(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  void _toggleGroup(List<String> ids) {
    final bool allSelected = ids.every((String id) => _selected.contains(id));
    setState(() {
      for (final String id in ids) {
        if (allSelected) {
          _selected.remove(id);
        } else {
          _selected.add(id);
        }
      }
    });
  }

  List<Map<String, dynamic>> _studentsOf(String key) => _students
      .where((Map<String, dynamic> s) => _groupKeyOf(s, _hasSeries) == key)
      .toList();

  // ── Soumission officielle (web confirmSend — body {studentIds: [...]}) ─────

  Future<void> _submitSelection() async {
    final String? type = _selectedType;
    if (type == null || _selected.isEmpty || _submitting) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Soumettre la sélection',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: Text(
          'Envoyer ${_selected.length} candidat(s) pour ${_examLabelOf(type)} '
          'au patronat ?\n\nLa liste envoyée engage l\u2019établissement auprès du patronat.',
          style: const TextStyle(
              fontSize: 12.5, color: HelmPalette.graphite700, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: HelmPalette.graphite700)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirmer l\u2019envoi',
                style: TextStyle(
                    color: HelmPalette.navySite, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _submitting = true);
    final List<Map<String, dynamic>> selection = _students
        .where((Map<String, dynamic> s) => _selected.contains('${s['id']}'))
        .toList();
    final bool ok = await _promo!.nationalSubmit(type, selection);
    if (!mounted) return;
    setState(() => _submitting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '${selection.length} candidat(s) envoyé(s) au patronat '
              '(${_examLabelOf(type)}).'
          : 'Échec de l\u2019envoi au patronat — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ));
    if (ok) {
      await _load();
    }
  }

  String _examLabelOf(String type) {
    for (final _NatExam e in _exams) {
      if (e.type == type) {
        return type == 'BAC'
            ? 'Baccalauréat'
            : (type == 'CAP' ? 'CAP (filières techniques)' : e.label);
      }
    }
    return type;
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 74, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    if (_error != null && _exams.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    // Web : seuls les examens disponibles sont affichés (repli : tous).
    final List<_NatExam> shown = _exams.any((_NatExam e) => e.available)
        ? _exams.where((_NatExam e) => e.available).toList()
        : _exams;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(title: 'Sessions fédérées (Academia Federis)'),
          if (_yearLabel != null || _patronats.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
                boxShadow: HelmPalette.cardShadow,
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.account_balance_outlined,
                        size: 17, color: HelmPalette.navySite),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (_yearLabel != null)
                          Text(
                            'Année scolaire : ${_yearLabel!}',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900),
                          ),
                        Text(
                          _patronats.isEmpty
                              ? 'Aucun patronat rattaché — validez un rattachement'
                              : 'Patronats : ${_patronats.join(', ')}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: _patronats.isEmpty
                                ? HelmPalette.amber
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (shown.isEmpty)
            const EmptyState(
              message:
                  'Aucune session d\u2019examen national pour cette école — les '
                  'patronats fédérés créent les sessions (CEP, BEPC, Bac, CAP) '
                  'puis l\u2019école y rattache ses candidats.',
              icon: Icons.public,
            )
          else
            ...shown.map(_ExamCard),
          const SizedBox(height: 14),
          if (_selectedType != null) ...<Widget>[
            SectionHeader(title: 'Candidats — ${_examLabelOf(_selectedType!)}'),
            if (_candidatesLoading)
              const CenterLoader(message: 'Chargement des candidats…')
            else if (_students.isEmpty)
              const EmptyState(
                message: 'Aucun candidat enregistré pour ce type — les classes '
                    'concernées (CM2, 3ème, Terminale…) y sont rattachées via '
                    'Patronats & Examens fédérés.',
                icon: Icons.groups,
              )
            else ...<Widget>[
              // ── KPIs sélection + statut de soumission ──
              Row(
                children: <Widget>[
                  Expanded(
                    child: StatCard(
                      label: 'Candidats',
                      value: '${_students.length}',
                      icon: Icons.groups,
                      bg: const Color(0xFFEFF6FF),
                      fg: HelmPalette.navy700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatCard(
                      label: 'Sélectionnés',
                      value: '${_selected.length}',
                      icon: Icons.checklist,
                      bg: const Color(0xFFDCFCE7),
                      fg: const Color(0xFF166534),
                    ),
                  ),
                ],
              ),
              if (_submission != null) ...<Widget>[
                const SizedBox(height: 8),
                _SubmissionBanner(submission: _submission!),
              ],
              if (_targetNames.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  'Destinataires : ${_targetNames.join(', ')}',
                  style: const TextStyle(
                      fontSize: 10.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite500),
                ),
              ],
              const SizedBox(height: 12),
              // ── Groupes (série pour le Bac, classe sinon) + sélection ──
              for (final ({String key, String label, int count}) g in _groups) ...<Widget>[
                _GroupHeader(
                  label: g.label,
                  count: g.count,
                  allSelected: _studentsOf(g.key)
                      .every((Map<String, dynamic> s) => _selected.contains('${s['id']}')),
                  anySelected: _studentsOf(g.key)
                      .any((Map<String, dynamic> s) => _selected.contains('${s['id']}')),
                  onToggle: () {
                    final List<String> ids = _studentsOf(g.key)
                        .map((Map<String, dynamic> s) => '${s['id']}')
                        .toList();
                    if (ids.isNotEmpty) _toggleGroup(ids);
                  },
                ),
                for (final Map<String, dynamic> s in _studentsOf(g.key))
                  _CandidateTile(
                    student: s,
                    selected: _selected.contains('${s['id']}'),
                    onToggle: () => _toggleStudent('${s['id']}'),
                  ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 4),
              GradientButton(
                label: _submitting
                    ? 'Envoi en cours…'
                    : 'Soumettre la sélection (${_selected.length})',
                icon: Icons.send,
                loading: _submitting,
                onPressed:
                    (_selected.isEmpty || _submitting) ? null : _submitSelection,
              ),
              const SizedBox(height: 6),
              const Text(
                'La liste envoyée engage l\u2019établissement auprès du patronat.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _ExamCard(_NatExam e) {
    final ({String label, IconData icon, Color color})? meta =
        kNationalExamTypes[e.type.toUpperCase()];
    final Color color = meta?.color ?? HelmPalette.navySite;
    final bool active = e.type == _selectedType;
    final String subtitle = e.studentCount > 0
        ? '${e.studentCount} élève(s) éligible(s)'
        : (e.fullLabel != null && e.fullLabel != e.type ? e.fullLabel! : e.label);
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: active ? HelmPalette.navySite.withValues(alpha: 0.04) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active ? color.withValues(alpha: 0.45) : HelmPalette.navySite.withValues(alpha: 0.10),
        ),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(meta?.icon ?? Icons.public, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  meta?.label ?? e.label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          MiniActionButton(
            label: active ? 'Ouvrir' : 'Candidats',
            icon: Icons.groups,
            filled: active,
            onPressed: () => _openCandidates(e.type),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bandeau de soumission existante (web : submission {status,count,submittedAt}).
// ─────────────────────────────────────────────────────────────────────────────
class _SubmissionBanner extends StatelessWidget {
  const _SubmissionBanner({required this.submission});

  final Map<String, dynamic> submission;

  @override
  Widget build(BuildContext context) {
    final String status = '${submission['status'] ?? ''}';
    final int count = promoIntOf(submission['count']) ?? 0;
    final String submittedAt = '${submission['submittedAt'] ?? ''}';
    final bool submitted = status == 'SUBMITTED';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: submitted ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: submitted
              ? const Color(0xFF166534).withValues(alpha: 0.30)
              : HelmPalette.amber.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            submitted ? Icons.check_circle_outline : Icons.edit_note,
            size: 15,
            color: submitted ? const Color(0xFF166534) : const Color(0xFF92400E),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Soumission ${submitted ? 'officielle' : 'en brouillon'} — '
              '$count candidat(s)${submittedAt.isNotEmpty && submittedAt != 'null' ? ' · $submittedAt' : ''}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: submitted ? const Color(0xFF166534) : const Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// En-tête de groupe (série ou classe) — case « tout sélectionner ».
// ─────────────────────────────────────────────────────────────────────────────
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.label,
    required this.count,
    required this.allSelected,
    required this.anySelected,
    required this.onToggle,
  });

  final String label;
  final int count;
  final bool allSelected;
  final bool anySelected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: HelmPalette.mist,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: <Widget>[
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                allSelected
                    ? Icons.check_box
                    : (anySelected ? Icons.indeterminate_check_box : Icons.check_box_outline_blank),
                size: 17,
                color: allSelected || anySelected ? HelmPalette.navySite : HelmPalette.graphite500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$label · $count élève(s)',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite700,
              ),
            ),
          ),
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                allSelected ? 'Tout retirer' : 'Tout sélectionner',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navySite,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Rangée candidat — case à cocher, nom, matricule, série/classe et statut
// patronat (TRANSMITTED / WITHDRAWN — même données que le web).
// ─────────────────────────────────────────────────────────────────────────────
class _CandidateTile extends StatelessWidget {
  const _CandidateTile({
    required this.student,
    required this.selected,
    required this.onToggle,
  });

  final Map<String, dynamic> student;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final String name = '${student['fullName'] ?? student['name'] ?? 'Candidat'}';
    final String matricule = '${student['matricule'] ?? ''}';
    final String series = '${student['series'] ?? ''}';
    final String className = '${student['className'] ?? ''}';
    final String patronatStatus = '${student['patronatStatus'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFFEFF6FF) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected
              ? HelmPalette.navySite.withValues(alpha: 0.35)
              : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        children: <Widget>[
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                selected ? Icons.check_box : Icons.check_box_outline_blank,
                size: 18,
                color: selected ? HelmPalette.navySite : HelmPalette.graphite500,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? HelmPalette.navy900 : HelmPalette.graphite900,
                  ),
                ),
                if (matricule.isNotEmpty && matricule != 'null')
                  Text(
                    matricule,
                    style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (series.isNotEmpty && series != 'null')
            StatusBadge(
              label: 'Série $series',
              bg: HelmPalette.mist,
              fg: HelmPalette.graphite700,
            )
          else if (className.isNotEmpty && className != 'null')
            StatusBadge(
              label: className,
              bg: HelmPalette.mist,
              fg: HelmPalette.graphite700,
            ),
          if (patronatStatus == 'TRANSMITTED' || patronatStatus == 'WITHDRAWN') ...<Widget>[
            const SizedBox(width: 6),
            StatusBadge(
              label: patronatStatus == 'TRANSMITTED' ? 'Transmis' : 'Retiré',
              bg: patronatStatus == 'TRANSMITTED'
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFFFE4E6),
              fg: patronatStatus == 'TRANSMITTED'
                  ? const Color(0xFF166534)
                  : const Color(0xFF9F1239),
            ),
          ],
        ],
      ),
    );
  }
}

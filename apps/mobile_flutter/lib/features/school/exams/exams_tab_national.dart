import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Examens nationaux » (Academia Federis).
// Miroir de la page web : CEP / BEPC / Baccalauréat / CAP — candidats
// présentés par l'école aux patronats.
//   • GET /federis/school/national-exams          (sessions fédérées)
//   • GET /federis/school/national-exams/:type/candidates
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String label, IconData icon, Color color})> kNationalExamTypes =
    <String, ({String label, IconData icon, Color color})>{
  'CEP': (label: 'CEP', icon: Icons.school, color: Color(0xFF1D4ED8)),
  'BEPC': (label: 'BEPC', icon: Icons.menu_book, color: Color(0xFF047857)),
  'BAC': (label: 'Baccalauréat', icon: Icons.workspace_premium, color: Color(0xFFB45309)),
  'CAP': (label: 'CAP', icon: Icons.construction, color: Color(0xFF9333EA)),
};

class ExamsNationalTab extends ConsumerStatefulWidget {
  const ExamsNationalTab({super.key});

  @override
  ConsumerState<ExamsNationalTab> createState() => _ExamsNationalTabState();
}

class _ExamsNationalTabState extends ConsumerState<ExamsNationalTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<NationalExam> _exams = const <NationalExam>[];
  String? _selectedType;
  List<Map<String, dynamic>> _candidates = const <Map<String, dynamic>>[];
  bool _candidatesLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _candidates = const <Map<String, dynamic>>[];
    });
    try {
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<NationalExam> exams = await _repo!.nationalExams();
      if (!mounted) return;
      setState(() {
        _exams = exams;
        _loading = false;
        if (exams.isEmpty) {
          // Peut être vide (aucune session fédérée) ou un échec réseau.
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

  Future<void> _openCandidates(String type) async {
    setState(() {
      _selectedType = type;
      _candidatesLoading = true;
      _candidates = const <Map<String, dynamic>>[];
    });
    final List<Map<String, dynamic>> rows =
        await (_repo ?? ExamsRepository(ref.read(apiClientProvider).dio))
            .nationalCandidates(type);
    if (!mounted) return;
    setState(() {
      _candidates = rows;
      _candidatesLoading = false;
    });
  }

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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(title: 'Sessions fédérées (Academia Federis)'),
          if (_exams.isEmpty)
            const EmptyState(
              message:
                  'Aucune session d\u2019examen national pour cette école — les '
                  'patronats fédérés créent les sessions (CEP, BEPC, Bac, CAP) '
                  'puis l\u2019école y rattache ses candidats.',
              icon: Icons.public,
            )
          else
            ..._exams.map(_ExamCard.new),
          const SizedBox(height: 14),
          if (_selectedType != null) ...<Widget>[
            SectionHeader(title: 'Candidats — $_selectedType'),
            if (_candidatesLoading)
              const CenterLoader()
            else if (_candidates.isEmpty)
              const EmptyState(
                message: 'Aucun candidat enregistré pour ce type — les classes '
                    'concernées (CM2, 3ème, Terminale…) y sont rattachées via '
                    'Patronats & Examens fédérés.',
                icon: Icons.groups,
              )
            else
              ..._candidates.map(_CandidateTile.new),
          ],
        ],
      ),
    );
  }

  Widget _ExamCard(NationalExam e) {
    final ({String label, IconData icon, Color color})? meta =
        kNationalExamTypes[e.type.toUpperCase()];
    final Color color = meta?.color ?? HelmPalette.navySite;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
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
                  meta?.label ?? (e.label ?? e.type),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                Text(
                  e.label != null && e.label != e.type
                      ? '${e.label} · ${e.candidatesCount} candidat(s)'
                      : '${e.candidatesCount} candidat(s)',
                  style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          MiniActionButton(
            label: 'Candidats',
            icon: Icons.groups,
            onPressed: () => _openCandidates(e.type),
          ),
        ],
      ),
    );
  }

  Widget _CandidateTile(Map<String, dynamic> c) {
    final String name = '${c['studentName'] ?? c['fullName'] ?? c['name'] ?? 'Candidat'}';
    final String? matricule = c['matricule']?.toString();
    final String status = '${c['status'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (matricule != null && matricule.isNotEmpty)
                  Text(
                    matricule,
                    style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          if (status.isNotEmpty)
            StatusBadge(
              label: status,
              bg: HelmPalette.mist,
              fg: HelmPalette.graphite700,
            ),
        ],
      ),
    );
  }
}

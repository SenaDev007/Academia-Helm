import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'censeur_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Espace Censeur — réplique de `CensorWorkspace.tsx` (web, Secondaire).
//   6 onglets : Vue d'ensemble (KPIs calculés comme le web), Visites de
//   classes, Calendrier des évaluations, Conseils de classe, Discipline
//   pédagogique, Fraudes aux examens.
// Chargement parallèle des 4 sources + fraudes (endpoints optionnels).
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kCensorTabs = <({String id, String label})>[
  (id: 'overview', label: 'Vue d\'ensemble'),
  (id: 'visits', label: 'Visites de classes'),
  (id: 'exams', label: 'Calendrier des évaluations'),
  (id: 'councils', label: 'Conseils de classe'),
  (id: 'sanctions', label: 'Discipline pédagogique'),
  (id: 'frauds', label: 'Fraudes aux examens'),
];

class CenseurModuleScreen extends ConsumerStatefulWidget {
  const CenseurModuleScreen({super.key});

  @override
  ConsumerState<CenseurModuleScreen> createState() => _CenseurModuleScreenState();
}

class _CenseurModuleScreenState extends ConsumerState<CenseurModuleScreen> {
  CensorRepository? _repo;
  String _tab = 'overview';
  bool _loading = true;
  bool _saving = false;
  CensorData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final AuthState auth = ref.read(authControllerProvider);
    final String? yearId = academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    final String? tenantId = auth.tenant?.id;
    if (yearId == null || yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= CensorRepository(ref.read(apiClientProvider).dio);
    final CensorData data =
        await _repo!.load(academicYearId: yearId, tenantId: tenantId);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
  }

  /// Feuille de sanction depuis une fraude — miroir SanctionModal du web.
  Future<void> _openSanctionSheet(CensorFraud fraud) async {
    final CensorRepository? repo = _repo;
    final String? tenantId = ref.read(authControllerProvider).tenant?.id;
    if (repo == null || _saving) return;
    final TextEditingController descCtrl = TextEditingController();
    final TextEditingController dateCtrl = TextEditingController();
    final TextEditingController gradeCtrl = TextEditingController();
    String type = 'GRADE_NULLIFIED';
    final bool? ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext bctx, void Function(void Function()) setSheet) =>
            Padding(
          padding: EdgeInsets.fromLTRB(
              18, 18, 18, MediaQuery.of(bctx).viewInsets.bottom + 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Sanction pédagogique — ${fraud.studentName ?? 'élève'}',
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900),
              ),
              const SizedBox(height: 4),
              const Text(
                'Sanctions pédagogiques (workflow séparé des sanctions '
                'comportementales du SG).',
                style: TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: type,
                isDense: true,
                decoration: const InputDecoration(
                  labelText: 'Type de sanction',
                  border: OutlineInputBorder(),
                ),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(
                      value: 'GRADE_NULLIFIED',
                      child: Text('Note annulée (0)',
                          style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'RETAKE_EXAM',
                      child: Text('Reprise d\'évaluation',
                          style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'ZERO',
                      child: Text('Note 0 définitive',
                          style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'WARNING',
                      child: Text('Avertissement',
                          style: TextStyle(fontSize: 12.5))),
                  DropdownMenuItem<String>(
                      value: 'PARENT_SUMMONS',
                      child: Text('Convocation parents',
                          style: TextStyle(fontSize: 12.5))),
                ],
                onChanged: (String? v) =>
                    setSheet(() => type = v ?? 'GRADE_NULLIFIED'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              if (type == 'RETAKE_EXAM')
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: dateCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nouvelle date d\'examen (AAAA-MM-JJ)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              if (type == 'GRADE_NULLIFIED' || type == 'ZERO')
                TextField(
                  controller: gradeCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Note annulée (0 par défaut)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: GradientButton(
                      label: 'Appliquer la sanction',
                      icon: Icons.gavel_outlined,
                      height: 42,
                      onPressed: () => Navigator.of(bctx).pop(true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GradientButton(
                      label: 'Annuler',
                      icon: Icons.close,
                      height: 42,
                      onPressed: () => Navigator.of(bctx).pop(false),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      await repo.createFraudSanction(
        fraudId: fraud.id,
        sanctionType: type,
        studentId: fraud.studentId ?? '',
        tenantId: tenantId,
        description: descCtrl.text.trim(),
        newExamDate: dateCtrl.text.trim(),
        nullifiedGrade: num.tryParse(gradeCtrl.text.replaceAll(',', '.')) ?? 0,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('✅ Sanction pédagogique enregistrée.',
            style: TextStyle(fontSize: 12.5)),
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Sanction impossible : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final CensorData? data = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (textes du web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Espace Censeur',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Organisation pédagogique, suivi des enseignants, conseils de '
                'classe et discipline pédagogique',
                style: TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.graphite500,
                    height: 1.3),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets ──
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kCensorTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kCensorTabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(19),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.navySite.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color:
                            active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 70, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _TabBody(data: data, state: this),
                ),
        ),
      ],
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.data, required this.state});

  final CensorData? data;
  final _CenseurModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final CensorData? d = data;
    switch (state._tab) {
      case 'visits':
        return _VisitsList(d?.visits ?? const <CensorVisit>[]);
      case 'exams':
        return _ExamsList(d?.exams ?? const <CensorExam>[]);
      case 'councils':
        return _CouncilsList(d?.councils ?? const <CensorCouncil>[]);
      case 'sanctions':
        return _SanctionsList(d?.sanctions ?? const <CensorSanction>[]);
      case 'frauds':
        return _FraudsList(
          d?.frauds ?? const <CensorFraud>[],
          state: state,
        );
      default:
        return _Overview(d: d);
    }
  }
}

// ─── Vue d'ensemble (KPIs calculés comme le web) ────────────────────────────

class _Overview extends StatelessWidget {
  const _Overview({required this.d});

  final CensorData? d;

  @override
  Widget build(BuildContext context) {
    final CensorData data = d ??
        const CensorData(
          visits: <CensorVisit>[],
          exams: <CensorExam>[],
          councils: <CensorCouncil>[],
          sanctions: <CensorSanction>[],
          frauds: <CensorFraud>[],
        );
    final int visitsPlanned = data.visits
        .where((CensorVisit v) => v.status == 'PLANNED')
        .length;
    final int visitsDone =
        data.visits.where((CensorVisit v) => v.status == 'DONE').length;
    final int examsPlanned = data.exams
        .where((CensorExam e) => e.status == 'PLANNED')
        .length;
    final int councilsPlanned = data.councils
        .where((CensorCouncil c) => c.status == 'PLANNED')
        .length;
    final int councilsDone =
        data.councils.where((CensorCouncil c) => c.status == 'DONE').length;
    final int sanctionsActive = data.sanctions
        .where((CensorSanction s) => s.status == 'ACTIVE')
        .length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: <Widget>[
            CensorStatCard(
                title: 'Visites de classes',
                value: '$visitsDone faites',
                subtitle: '$visitsPlanned planifiées',
                icon: Icons.visibility_outlined,
                color: HelmPalette.navy600),
            CensorStatCard(
                title: 'Évaluations',
                value: '$examsPlanned à venir',
                subtitle: 'Calendrier des devoirs',
                icon: Icons.calendar_today_outlined,
                color: const Color(0xFFD97706)),
            CensorStatCard(
                title: 'Conseils de classe',
                value: '$councilsDone faits',
                subtitle: '$councilsPlanned planifiés',
                icon: Icons.groups_outlined,
                color: const Color(0xFF059669)),
            CensorStatCard(
                title: 'Discipline pédagogique',
                value: '$sanctionsActive actives',
                subtitle: 'Devoirs non faits, fraude…',
                icon: Icons.gavel_outlined,
                color: const Color(0xFFDC2626)),
          ],
        ),
        if (data.frauds.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          const CensorSectionHeader(title: 'Fraudes aux examens'),
          ...data.frauds.take(4).map(_FraudTile.new),
        ],
      ],
    );
  }
}

// ─── Visites de classes ─────────────────────────────────────────────────────

class _VisitsList extends StatelessWidget {
  const _VisitsList(this.visits);

  final List<CensorVisit> visits;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CensorSectionHeader(title: 'Visites de classes'),
        if (visits.isEmpty)
          const CensorEmptyState(
              message:
                  'Aucune visite de classe enregistrée pour cette année.')
        else
          ...visits.map(_VisitTile.new),
      ],
    );
  }
}

class _VisitTile extends StatelessWidget {
  const _VisitTile(this.v);

  final CensorVisit v;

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
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.visibility_outlined,
                size: 17, color: HelmPalette.navy600),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  [v.className, v.subjectName].whereType<String>().join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (v.teacherName != null)
                  Text(v.teacherName!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500)),
                if (v.date != null)
                  Text(censorDate(v.date),
                      style: const TextStyle(
                          fontSize: 10, color: HelmPalette.graphite500)),
              ],
            ),
          ),
          CensorStatusBadge(status: v.status),
        ],
      ),
    );
  }
}

// ─── Calendrier des évaluations ─────────────────────────────────────────────

class _ExamsList extends StatelessWidget {
  const _ExamsList(this.exams);

  final List<CensorExam> exams;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CensorSectionHeader(title: 'Calendrier des évaluations'),
        if (exams.isEmpty)
          const CensorEmptyState(
              message: 'Aucune évaluation planifiée pour le moment.')
        else
          ...exams.map(_ExamTile.new),
      ],
    );
  }
}

class _ExamTile extends StatelessWidget {
  const _ExamTile(this.e);

  final CensorExam e;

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
                  [e.subjectName, e.examType].whereType<String>().join(' — '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              CensorStatusBadge(status: e.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${e.className ?? '—'} • ${censorDate(e.examDate)}'
            '${e.duration > 0 ? ' • ${e.duration} min' : ''}',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

// ─── Conseils de classe ─────────────────────────────────────────────────────

class _CouncilsList extends StatelessWidget {
  const _CouncilsList(this.councils);

  final List<CensorCouncil> councils;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CensorSectionHeader(title: 'Conseils de classe'),
        if (councils.isEmpty)
          const CensorEmptyState(
              message: 'Aucun conseil de classe enregistré.')
        else
          ...councils.map(_CouncilTile.new),
      ],
    );
  }
}

class _CouncilTile extends StatelessWidget {
  const _CouncilTile(this.c);

  final CensorCouncil c;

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
                  [c.className, c.quarterName]
                      .whereType<String>()
                      .join(' — '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              CensorStatusBadge(status: c.status),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${censorDate(c.councilDate)}'
            '${c.averageClass != null ? ' • Moyenne classe ${c.averageClass}' : ''}'
            '${c.topStudent != null ? ' • Major : ${c.topStudent}' : ''}'
            ' • ${c.remarksCount} observation(s)',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

// ─── Discipline pédagogique ─────────────────────────────────────────────────

const Map<String, String> kCensorFaultLabels = <String, String>{
  'MISSING_HOMEWORK': 'Devoir non fait',
  'EXAM_ABSENCE': 'Absence à une évaluation',
  'EXAM_FRAUD': 'Fraude à un examen',
  'LATE_SUBMISSION': 'Rendu en retard',
  'GRADE_NULLIFIED': 'Note annulée',
  'RETAKE_EXAM': 'Examen à repasser',
  'ZERO': 'Zéro',
  'WARNING': 'Avertissement',
  'PARENT_SUMMONS': 'Convocation des parents',
};

class _SanctionsList extends StatelessWidget {
  const _SanctionsList(this.sanctions);

  final List<CensorSanction> sanctions;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CensorSectionHeader(title: 'Discipline pédagogique'),
        if (sanctions.isEmpty)
          const CensorEmptyState(
              message:
                  'Aucune sanction pédagogique active — dévoirs non faits, '
                  'fraudes et retards apparaîtront ici.')
        else
          ...sanctions.map(_SanctionTile.new),
      ],
    );
  }
}

class _SanctionTile extends StatelessWidget {
  const _SanctionTile(this.s);

  final CensorSanction s;

  @override
  Widget build(BuildContext context) {
    final String faultLabel =
        kCensorFaultLabels[s.faultType ?? ''] ?? (s.faultType ?? 'Sanction');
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
                  s.studentName ?? 'Élève',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  faultLabel,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF9A3412),
                  ),
                ),
              ),
            ],
          ),
          Text(s.className ?? '',
              style: const TextStyle(
                  fontSize: 10, color: HelmPalette.graphite500)),
          if (s.description != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              s.description!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${censorDate(s.date)}'
            '${s.pointsDeducted > 0 ? ' • −${s.pointsDeducted} pts' : ''}'
            ' • Statut : ${s.status}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

// ─── Fraudes aux examens ────────────────────────────────────────────────────

class _FraudsList extends StatelessWidget {
  const _FraudsList(this.frauds, {required this.state});

  final List<CensorFraud> frauds;
  final _CenseurModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CensorSectionHeader(title: 'Fraudes aux examens'),
        if (frauds.isEmpty)
          const CensorEmptyState(
              message:
                  'Aucune fraude signalée. Les signalements d\'examens '
                  'apparaîtront ici.')
        else
          ...frauds.map((CensorFraud f) => _FraudTile(
                f,
                onSanction: () => state._openSanctionSheet(f),
              )),
      ],
    );
  }
}

class _FraudTile extends StatelessWidget {
  const _FraudTile(this.f, {this.onSanction});

  final CensorFraud f;
  final VoidCallback? onSanction;

  @override
  Widget build(BuildContext context) {
    final String faultLabel =
        kCensorFaultLabels[f.faultType ?? ''] ?? (f.faultType ?? 'Fraude');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFDC2626).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.warning_amber_outlined,
                  size: 16, color: Color(0xFFDC2626)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  f.studentName ?? 'Élève',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE4E6),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  faultLabel,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF9F1239),
                  ),
                ),
              ),
            ],
          ),
          Text(
            [f.className, f.subjectName, f.examName]
                .whereType<String>()
                .join(' • '),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          if (f.description != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              f.description!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${censorDate(f.date)} • Statut : ${f.status}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (onSanction != null) ...<Widget>[
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: TextButton.icon(
                onPressed: onSanction,
                icon: const Icon(Icons.gavel_outlined, size: 14),
                label: const Text('Sanctionner (discipline pédagogique)',
                    style: TextStyle(fontSize: 11)),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Widgets partagés du module ─────────────────────────────────────────────

class CensorStatCard extends StatelessWidget {
  const CensorStatCard({
    super.key,
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const Spacer(),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900,
            ),
          ),
          Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          Text(
            subtitle,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

/// Badge statut censeur (PLANNED / DONE / IN_PROGRESS / COMPLETED / ACTIVE…).
class CensorStatusBadge extends StatelessWidget {
  const CensorStatusBadge({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) style = switch (status) {
      'PLANNED' => (label: 'Planifié', bg: const Color(0xFFDBEAFE), fg: HelmPalette.navy800),
      'IN_PROGRESS' => (label: 'En cours', bg: const Color(0xFFFEF3C7), fg: const Color(0xFF92400E)),
      'COMPLETED' || 'DONE' => (label: 'Terminé', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534)),
      'ACTIVE' => (label: 'Actif', bg: const Color(0xFFFFE4E6), fg: const Color(0xFF9F1239)),
      'RESOLVED' => (label: 'Résolu', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534)),
      _ => (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        style.label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: style.fg,
        ),
      ),
    );
  }
}

class CensorSectionHeader extends StatelessWidget {
  const CensorSectionHeader({super.key, required this.title});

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

class CensorEmptyState extends StatelessWidget {
  const CensorEmptyState({super.key, required this.message});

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
String censorDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

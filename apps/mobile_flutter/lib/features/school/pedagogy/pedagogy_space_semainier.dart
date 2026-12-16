import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Cahier de Semaine (CahierSemaineTab.tsx web — Maternelle/Primaire).
//   Sous-onglets : Paramétrage (direction) · Liste des semainiers ·
//                  Cahier du Semainier
//   • GET /seminar-config + auto-generate (36 semaines) + manual + DELETE + PUT
//   • PUT signature {teacherSignature, status:'SIGNED'} (propagation)
//   • GET/PUT /seminar-daily-report (+ sync-from-students) · weekly-report
//   • POST /seminar-config/{id}/submit · /validate (direction)
//   Rapport journalier : 8 sections (présence enseignants/élèves, déroulement
//   pédagogique, discipline, hygiène, visites, communication, synthèse).
// ═══════════════════════════════════════════════════════════════════════════

class PedagogySemainierView extends ConsumerStatefulWidget {
  const PedagogySemainierView({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
  });

  final PedagogyApi2 api;
  final PedaProfileFull? profile;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogySemainierView> createState() =>
      _PedagogySemainierViewState();
}

class _PedagogySemainierViewState extends ConsumerState<PedagogySemainierView> {
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'cahier';
  List<PedaSeminarConfig> _configs = const <PedaSeminarConfig>[];
  String? _myTeacherId;
  String? _selectedConfigId;
  int _dayOfWeek = 1;
  Map<String, dynamic>? _dailyReport;
  Map<String, dynamic>? _weeklyReport;

  static const List<String> _dayNames = <String>[
    'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _dailyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // ⭐ Parité web : teacherId du PROFIL prioritaire (User.id ≠ Teacher.id)
    //    — /seminar-config/my-teacher-id résout par userId OR email ; le
    //    profil résolu par le shell est plus fiable.
    final String? yearId = pedaAcademicYearId(ref);
    final String? userId = widget.profile?.teacherId ?? pedaUserId(ref);
    if (yearId == null || userId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final Map<String, dynamic>? mine = await widget.api.myTeacherId(userId);
      final List<PedaSeminarConfig> configs = await widget.api.seminarConfigs(yearId);
      if (!mounted) return;
      setState(() {
        _myTeacherId = mine?['teacherId']?.toString();
        _configs = configs;
        // ⭐ 2026-12-17 — PARITÉ WEB STRICTE (CahierSemaineTab →
        //    CahierSemainierContent : selectedWeek = 1 pour TOUS, aucun
        //    blocage « pas désigné »). Le semainier désigné s'affiche par
        //    défaut ; SINON SEMAINE 1 (configs.first) — le promoteur,
        //    le directeur et tout rôle global consultent TOUTES les semaines
        //    via le sélecteur. La saisie reste réservée au semainier désigné
        //    (boutons sous condition teacherId) et au statut SUBMITTED/VALIDATED.
        final PedaSeminarConfig? mineCfg = _myTeacherId != null
            ? configs
                .where((PedaSeminarConfig c) => c.teacherId == _myTeacherId)
                .firstOrNull
            : null;
        _selectedConfigId ??= mineCfg?.id ??
            (configs.isNotEmpty ? configs.first.id : null);
        _loading = false;
      });
      if (_selectedConfigId != null) await _loadReports();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedaSeminarConfig? get _selected => _configs
      .where((PedaSeminarConfig c) => c.id == _selectedConfigId)
      .firstOrNull;

  Future<void> _loadReports() async {
    if (_selectedConfigId == null) return;
    final Map<String, dynamic>? daily = await widget.api
        .seminarDailyReport(_selectedConfigId!, _dayOfWeek);
    final Map<String, dynamic>? weekly =
        await widget.api.seminarWeeklyReport(_selectedConfigId!);
    if (!mounted) return;
    setState(() {
      _dailyReport = daily;
      _weeklyReport = weekly;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement des semainiers…');
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: const <(String, String)>[
              ('cahier', 'Cahier du Semainier'),
              ('liste', 'Liste des semainiers'),
              ('config', 'Paramétrage'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  Widget _content() {
    switch (_subTab) {
      case 'config':
        return _configView();
      case 'liste':
        return _listView();
      case 'cahier':
        return _cahierView();
      default:
        return _cahierView();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // CAHIER DU SEMAINIER — sélecteur semaine + onglets jour + rapport hebdo
  // ═════════════════════════════════════════════════════════════════════════
  Widget _cahierView() {
    if (_selected == null) {
      // ⭐ 2026-12-17 — message honnête : avec le repli S1 ci-dessus, cet état
      //    ne survient QUE si aucun semainier n'existe pour l'année. L'ancien
      //    message « pas désigné » bloquait à tort le promoteur/directeur,
      //    qui a le droit de CONSULTER le cahier de semaine (parité web).
      return const PedaEmptyState(
        message: 'Aucun semainier configuré pour cette année — la direction '
            'doit d\u2019abord générer les semainiers via l\u2019onglet '
            'Paramétrage.',
        icon: Icons.event_note_outlined,
      );
    }
    final PedaSeminarConfig c = _selected!;
    final bool locked = c.status == 'SUBMITTED' || c.status == 'VALIDATED';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // ⭐ 2026-12-14 — PANNEAU UNIQUE (sélecteur + onglets jours + rapport
        //    dans UNE SEULE carte, parité web CahierSemaineTab).
        PedaPanel(
          title: 'Cahier du Semainier — S${c.weekNumber} · T${c.trimester}',
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              PedaDropdown(
                label: 'Semaine',
                value: _selectedConfigId,
                items: _configs
                    .map((PedaSeminarConfig x) => (
                          x.id,
                          'S${x.weekNumber} — T${x.trimester} (${pedaDate(x.weekStartDate)})',
                        ))
                    .toList(),
                onChanged: (String? v) async {
                  setState(() => _selectedConfigId = v);
                  await _loadReports();
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  _statusBadge(c.status),
                  const Spacer(),
                  if (_myTeacherId != null && c.teacherId == _myTeacherId && !locked)
                    PedaButton(
                      label: c.teacherSignature == null ? 'Signer' : 'Signé ✓',
                      icon: Icons.draw_rounded,
                      small: true,
                      bg: c.teacherSignature == null
                          ? const Color(0xFF0E9F6E)
                          : const Color(0xFF64748B),
                      onPressed: c.teacherSignature == null
                          ? () => _signConfig(context, c)
                          : null,
                    ),
                  const SizedBox(width: 6),
                  PedaIconBtn(
                    icon: Icons.picture_as_pdf_outlined,
                    tooltip: 'Générer PDF',
                    color: const Color(0xFFDB2777),
                    bg: const Color(0xFFFCE7F3),
                    onPressed: () => pedaPdfShare(context, 'Cahier du Semainier S${c.weekNumber}', '/pedagogy-space/seminar-config/${c.id}/export?format=pdf'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // ── Onglets jour + rapport hebdo ──
              PedaSubTabBar(
                tabs: <(String, String)>[
                  for (int d = 0; d < 5; d++) ('d$d', _dayNames[d]),
                  ('weekly', 'Rapport hebdo'),
                ],
                active: _dayOfWeek <= 5 ? 'd${_dayOfWeek - 1}' : 'weekly',
                onSelect: (String id) async {
                  setState(() => _dayOfWeek = id == 'weekly' ? 6 : int.parse(id.substring(1)) + 1);
                  await _loadReports();
                },
              ),
            ],
          ),
          child: _dayOfWeek <= 5 ? _dailySection(context, c, locked) : _weeklySection(c),
        ),
      ],
    );
  }

  Widget _statusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'PENDING': ('En attente', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SIGNED': ('Signé', Color(0xFFDBEAFE), HelmPalette.navy800),
      'SUBMITTED': ('Soumis', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  /// Sections numérotées du rapport journalier (1→8 du web).
  Widget _dailySection(BuildContext context, PedaSeminarConfig c, bool locked) {
    final Map<String, dynamic> data =
        _dailyReport?['data'] is Map<String, dynamic>
            ? _dailyReport!['data'] as Map<String, dynamic>
            : _dailyReport ?? const <String, dynamic>{};
    final List<_ReportField> fields = <_ReportField>[
      _ReportField('respectEmploi', '3. Respect de l\u2019emploi du temps', 'Oui / Non / Partiel'),
      _ReportField('coursNonAssures', '3. Cours non assurés ou modifiés', 'Détails…'),
      _ReportField('activitesRemarquables', '3. Activités pédagogiques remarquables', 'Détails…'),
      _ReportField('climat', '3. Climat des classes', 'Calme / Moyen / Perturbé'),
      _ReportField('comportementsPositifs', '4. Comportements positifs observés', 'Détails…'),
      _ReportField('comportementsProblemes', '4. Comportements problématiques', 'Détails…'),
      _ReportField('mesuresCorrectives', '4. Mesures correctives appliquées', 'Détails…'),
      _ReportField('proprete', '5. Propreté des salles', 'Très bonne / Bonne / Acceptable / Insuffisante'),
      _ReportField('toilettes', '5. Toilettes', 'Très propres / Correctes / À revoir / Insalubres'),
      _ReportField('eau', '5. Eau', 'Normale / Instable / Coupure'),
      _ReportField('electricite', '5. Électricité', 'Normale / Instable / Coupure'),
      _ReportField('reparations', '5. Points de réparation urgente', 'Détails…'),
      _ReportField('visiteAdmin', '6. Visite administrative (IEN, inspecteurs...)', 'Oui / Non + détails'),
      _ReportField('visitePeda', '6. Visite pédagogique (partenaires, ONG...)', 'Oui / Non + détails'),
      _ReportField('visiteParents', '6. Visite de parents', 'Oui / Non + détails'),
      _ReportField('instructions', '7. Instructions reçues de la direction', 'Détails…'),
      _ReportField('besoins', '7. Besoins urgents communiqués', 'Détails…'),
      _ReportField('pointsForts', '8. Points forts', 'Détails…'),
      _ReportField('pointsAmeliorer', '8. Points à améliorer', 'Détails…'),
      _ReportField('recommandations', '8. Recommandations', 'Détails…'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'CAHIER DU SEMAINIER — Semaine ${c.weekNumber} | Trimestre '
                '${c.trimester} | ${_dayNames[_dayOfWeek - 1]}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite900),
              ),
              Text(
                'Du ${pedaDate(c.weekStartDate)} au ${pedaDate(c.weekEndDate)} · '
                'Semainier : ${c.teacherName ?? '—'}',
                style: const TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              // ── 1. Présence des enseignants (table de pointage) ──
              Text('1. Présence des enseignants',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF3730A3))),
              const SizedBox(height: 6),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: <Widget>[
                  PedaButton(
                    label: 'Sync depuis appels enseignants',
                    icon: Icons.sync_rounded,
                    small: true,
                    busy: _busy,
                    onPressed: () => _syncFromStudents(context),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // ── 2. Présence des élèves (KPIs) ──
              Text('2. Présence des élèves',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF3730A3))),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: PedaStatCard(
                      label: 'Taux présence',
                      value: '${data['studentPresenceRate'] ?? '—'}',
                      icon: Icons.school_outlined,
                      bg: const Color(0xFFEFF6FF),
                      fg: HelmPalette.navy700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: PedaStatCard(
                      label: 'Total absents',
                      value: '${data['totalAbsents'] ?? 0}',
                      icon: Icons.person_off_outlined,
                      bg: const Color(0xFFFFF1F2),
                      fg: const Color(0xFF9F1239),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: PedaStatCard(
                      label: 'Retards',
                      value: '${data['totalLates'] ?? 0}',
                      icon: Icons.schedule_outlined,
                      bg: const Color(0xFFFEF3C7),
                      fg: const Color(0xFFB45309),
                    ),
                  ),
                ],
              ),
              if (data['classesAtRisk'] != null &&
                  (data['classesAtRisk'] as List).isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                PedaBanner(
                  text: 'Classes avec plus de 30% d\u2019absents : '
                      '${(data['classesAtRisk'] as List).join(', ')}',
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFF9F1239),
                  icon: Icons.warning_amber_outlined,
                ),
              ],
              const SizedBox(height: 14),
              // ── Champs sections 3-8 ──
              for (final _ReportField f in fields) ...<Widget>[
                _dailyField(f, data, locked),
              ],
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _dailyReport?['id'] == null
                          ? 'Aucun rapport journalier pour ce semainier — '
                              'le semainier n\u2019a pas encore saisi ce jour.'
                          : '',
                      style: const TextStyle(
                          fontSize: 10,
                          fontStyle: FontStyle.italic,
                          color: HelmPalette.graphite500),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  PedaButton(
                    label: 'Enregistrer',
                    icon: Icons.save_outlined,
                    small: true,
                    busy: _busy,
                    onPressed: locked ? null : () => _saveDaily(context),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  final Map<String, TextEditingController> _dailyCtrls = <String, TextEditingController>{};

  Widget _dailyField(_ReportField f, Map<String, dynamic> data, bool locked) {
    _dailyCtrls.putIfAbsent(f.key, () => TextEditingController(text: data[f.key]?.toString() ?? ''));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            f.label,
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 4),
          TextFormField(
            controller: _dailyCtrls[f.key],
            enabled: !locked,
            maxLines: 2,
            style: const TextStyle(fontSize: 11),
            decoration: InputDecoration(
              isDense: true,
              hintText: f.hint,
              fillColor: const Color(0xFFF8FAFC),
              filled: true,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: BorderSide(color: HelmPalette.borderLight)),
            ),
          ),
        ],
      ),
    );
  }

  /// Rapport de fin de semaine (4 StatCards + synthèse agrégée).
  Widget _weeklySection(PedaSeminarConfig c) {
    final Map<String, dynamic> data =
        _weeklyReport?['data'] is Map<String, dynamic>
            ? _weeklyReport!['data'] as Map<String, dynamic>
            : _weeklyReport ?? const <String, dynamic>{};
    final bool locked = c.status == 'SUBMITTED' || c.status == 'VALIDATED';
    final List<_ReportField> fields = <_ReportField>[
      _ReportField('weeklyObsEnseignants', '1. Synthèse présence des enseignants', 'Observations…'),
      _ReportField('weeklyMotifs', '1. Observations / motifs récurrents', 'Détails…'),
      _ReportField('weeklyAnalyseAbsences', '2. Analyse globale des absences', 'Détails…'),
      _ReportField('weeklyBilanPeda', '3. Analyse pédagogique détaillée', 'Détails…'),
      _ReportField('weeklyDiscipline', '4. Bilan discipline & vie scolaire', 'Détails…'),
      _ReportField('weeklyHygiene', '5. Bilan hygiène, sécurité & logistique', 'Détails…'),
      _ReportField('weeklyVisites', '6. Visites et communications de la semaine', 'Détails…'),
      _ReportField('weeklyRecommandations', '7. Recommandations générales pour la direction', 'Détails…'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'RAPPORT DE FIN DE SEMAINE — S${c.weekNumber} T${c.trimester}',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite900),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: PedaStatCard(
                      label: 'Présence enseignants',
                      value: '${data['staffPresenceRate'] ?? '—'}',
                      icon: Icons.co_present_outlined,
                      bg: const Color(0xFFEFF6FF),
                      fg: HelmPalette.navy700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: PedaStatCard(
                      label: 'Présence élèves',
                      value: '${data['studentPresenceRate'] ?? '—'}',
                      icon: Icons.school_outlined,
                      bg: const Color(0xFFECFDF5),
                      fg: const Color(0xFF047857),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: PedaStatCard(
                      label: 'Jours couverts',
                      value: '${data['daysCovered'] ?? 0}/5',
                      icon: Icons.event_available_outlined,
                      bg: const Color(0xFFE0E7FF),
                      fg: const Color(0xFF3730A3),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final _ReportField f in fields) _dailyField(f, data, locked),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  PedaButton(
                    label: 'Enregistrer le rapport hebdo',
                    icon: Icons.save_outlined,
                    small: true,
                    busy: _busy,
                    onPressed: locked ? null : () => _saveWeekly(context),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Envoyer au directeur ──
        Center(
          child: PedaButton(
            label: c.status == 'VALIDATED'
                ? 'Validé par le directeur'
                : c.status == 'SUBMITTED'
                    ? 'Envoyé au directeur'
                    : 'Envoyer au directeur',
            icon: Icons.send_outlined,
            small: true,
            bg: c.status == 'VALIDATED' || c.status == 'SUBMITTED'
                ? const Color(0xFF64748B)
                : const Color(0xFF4F46E5),
            onPressed: c.status == 'VALIDATED' || c.status == 'SUBMITTED'
                ? null
                : () => _submitSemainier(context, c),
          ),
        ),
      ],
    );
  }

  Future<void> _syncFromStudents(BuildContext context) async {
    final String? reportId = _dailyReport?['id']?.toString();
    if (reportId == null) {
      pedaToast(context, 'Aucun rapport journalier à synchroniser', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.syncSeminarDailyFromStudents(reportId);
      if (mounted) pedaToast(context, 'Données d\u2019appel synchronisées');
      await _loadReports();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveDaily(BuildContext context) async {
    final String? reportId = _dailyReport?['id']?.toString();
    if (reportId == null) {
      pedaToast(context, 'Rapport non initialisé — créez-le côté web', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.updateSeminarDailyReport(reportId, <String, dynamic>{
        'dayOfWeek': _dayOfWeek,
        for (final MapEntry<String, TextEditingController> e in _dailyCtrls.entries)
          e.key: e.value.text,
      });
      if (mounted) pedaToast(context, 'Rapport journalier enregistré');
      await _loadReports();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveWeekly(BuildContext context) async {
    final String? reportId = _weeklyReport?['id']?.toString();
    if (reportId == null) {
      pedaToast(context, 'Rapport hebdo non initialisé — créez-le côté web', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.updateSeminarWeeklyReport(reportId, <String, dynamic>{
        for (final MapEntry<String, TextEditingController> e in _dailyCtrls.entries)
          if (e.key.startsWith('weekly')) e.key: e.value.text,
      });
      if (mounted) pedaToast(context, 'Rapport hebdo enregistré');
      await _loadReports();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitSemainier(BuildContext context, PedaSeminarConfig c) async {
    if (c.teacherSignature == null) {
      pedaToast(context,
          'Signature obligatoire — signez d\u2019abord le cahier de semaine.',
          error: true);
      return;
    }
    final bool ok = await pedaConfirm(
      context,
      title: 'Envoyer au directeur',
      message: 'Contenu envoyé : 5 rapports journaliers, 1 rapport de fin de '
          'semaine, votre signature. L\u2019envoi est irréversible.',
      confirmLabel: 'Confirmer l\u2019envoi',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.submitSeminarConfig(c.id);
      if (mounted) pedaToast(context, 'Cahier du Semainier envoyé au directeur');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Signature du Semainier — propagée à toutes les semaines du même
  /// enseignant (parité web PUT /seminar-config/{id}).
  Future<void> _signConfig(BuildContext context, PedaSeminarConfig c) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    await pedaSheet<void>(
      context,
      title: 'Signature du Semainier',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaBanner(
              text: 'ℹ️ Propagation automatique : votre signature sera apposée '
                  'sur toutes vos semaines non encore signées.',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 10),
            PedaSignaturePad(key: padKey, width: 320, height: 140),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Confirmer la signature',
                  busy: _busy,
                  bg: const Color(0xFF0E9F6E),
                  onPressed: () async {
                    final String? sig = await padKey.currentState?.export();
                    if (sig == null) {
                      pedaToast(ctx, 'Signature obligatoire', error: true);
                      return;
                    }
                    setState(() => _busy = true);
                    try {
                      await widget.api.updateSeminarConfig(c.id,
                          <String, dynamic>{'teacherSignature': sig, 'status': 'SIGNED'});
                      if (mounted) pedaToast(context, 'Signature apposée et propagée');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // LISTE DES SEMAINIERS
  // ═════════════════════════════════════════════════════════════════════════
  Widget _listView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        PedaBanner(
          text: 'Cliquez sur "Signer" — la signature est propagée '
              'automatiquement à toutes vos semaines.',
          icon: Icons.info_outline_rounded,
        ),
        const SizedBox(height: 10),
        if (_configs.isEmpty)
          const PedaEmptyState(
            message: 'Aucun semainier configuré — générez les semainiers via '
                '« Paramétrage ».',
            icon: Icons.event_busy_outlined,
          )
        else
          ..._configs.map((PedaSeminarConfig c) {
            final bool mine = c.teacherId == _myTeacherId;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: mine
                        ? HelmPalette.navy700.withValues(alpha: 0.4)
                        : HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDE9FE),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text('S${c.weekNumber}',
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF5B21B6))),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                '${c.teacherName ?? 'Enseignant non assigné'}${mine ? ' ★ Vous' : ''}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          'T${c.trimester} · ${pedaDate(c.weekStartDate)} → '
                          '${pedaDate(c.weekEndDate)} · '
                          '${c.classNames.isEmpty ? '—' : c.classNames.join(', ')}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 9, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  _statusBadge(c.status),
                  const SizedBox(width: 6),
                  if (mine && c.teacherSignature == null)
                    PedaButton(
                      label: 'Signer',
                      small: true,
                      bg: const Color(0xFF0E9F6E),
                      onPressed: () => _signConfig(context, c),
                    ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // PARAMÉTRAGE (direction) — génération auto + manuelle + suppression
  // ═════════════════════════════════════════════════════════════════════════
  Widget _configView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Paramétrage des semainiers de l\u2019année',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite900),
                  ),
                  Text(
                    '${_configs.length} semaine(s) configurée(s)',
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: <Widget>[
            PedaButton(
              label: 'Configuration manuelle',
              icon: Icons.edit_calendar_outlined,
              small: true,
              onPressed: () => _manualModal(context),
            ),
            PedaButton(
              label: 'Générer automatiquement',
              icon: Icons.auto_mode_outlined,
              small: true,
              bg: const Color(0xFFB45309),
              busy: _busy,
              onPressed: () => _autoGenerate(context),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const PedaBanner(
          text: '💡 La génération automatique crée 36 semainiers en rotation '
              'des enseignants francophones éligibles.',
          icon: Icons.lightbulb_outline_rounded,
        ),
        const SizedBox(height: 12),
        PedaTable(
          headers: const <String>[
            'Semaine', 'Trimestre', 'Dates', 'Enseignant désigné', 'Statut', 'Action',
          ],
          widths: const <int>[2, 1, 3, 4, 2, 1],
          minTableWidth: 620,
          rows: <List<Widget>>[
            for (final PedaSeminarConfig c in _configs)
              <Widget>[
                pedaCellText('S${c.weekNumber}'),
                pedaCellText('T${c.trimester}'),
                pedaCellText(
                    '${pedaDate(c.weekStartDate)} → ${pedaDate(c.weekEndDate)}',
                    size: 9.5, bold: false),
                pedaCellText(c.teacherName ?? '—', size: 9.5),
                _statusBadge(c.status),
                PedaIconBtn(
                  icon: Icons.delete_outline_rounded,
                  size: 26,
                  iconSize: 13,
                  color: const Color(0xFFE11D48),
                  bg: const Color(0xFFFFF1F2),
                  onPressed: () => _deleteConfig(context, c),
                ),
              ],
          ],
        ),
      ],
    );
  }

  Future<void> _autoGenerate(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    final String? tenantId = pedaTenantId(ref);
    if (yearId == null || tenantId == null) return;
    final bool ok = await pedaConfirm(
      context,
      title: 'Générer automatiquement des semainiers',
      message: '36 semainiers seront créés en rotation des enseignants '
          'éligibles (FR). Les configurations existantes sont conservées.',
      confirmLabel: 'Générer les 36 semainiers',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await widget.api.autoGenerateSeminarConfigs(yearId, tenantId);
      if (mounted) pedaToast(context, '36 semainiers générés');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Modal « Configuration manuelle du semainier ».
  Future<void> _manualModal(BuildContext context) async {
    final TextEditingController weekCtrl = TextEditingController(text: '1');
    final TextEditingController startCtrl = TextEditingController(
        text: _mondayOf(DateTime.now()).toIso8601String().substring(0, 10));
    final TextEditingController endCtrl = TextEditingController(
        text: _mondayOf(DateTime.now()).add(const Duration(days: 4)).toIso8601String().substring(0, 10));
    String? teacherId;
    final Set<String> pickedClasses = <String>{};
    final String? yearId = pedaAcademicYearId(ref);
    List<Map<String, dynamic>> eligible = const <Map<String, dynamic>>[];
    if (yearId != null) {
      try {
        eligible = await widget.api.eligibleSeminarTeachers(yearId);
      } catch (_) {}
    }
    await pedaSheet<void>(
      context,
      title: 'Configuration manuelle du semainier',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: 'Numéro de semaine (1-36)',
                    controller: weekCtrl,
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PedaField(
                    label: 'Date début (lundi)',
                    controller: startCtrl,
                    hint: 'AAAA-MM-JJ',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PedaField(
                    label: 'Date fin (vendredi)',
                    controller: endCtrl,
                    hint: 'AAAA-MM-JJ',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Enseignant désigné *',
              required_: true,
              value: teacherId,
              items: eligible
                  .map((Map<String, dynamic> t) => (
                        t['teacherId']?.toString() ?? t['id']?.toString() ?? '',
                        '${t['teacherName'] ?? t['fullName'] ?? '—'} (${t['matricule'] ?? '—'})',
                      ))
                  .toList(),
              onChanged: (String? v) => setModal(() => teacherId = v),
            ),
            if (eligible.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  '⚠️ Aucun enseignant éligible (assignedLanguages=["FR"]).',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9F1239)),
                ),
              ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Classes à rattacher (optionnel, séparées par des virgules)',
              hint: 'Ex : CP1 A, CP1 B',
              onChanged: (String v) {},
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Créer le semainier',
                  busy: _busy,
                  onPressed: teacherId == null
                      ? null
                      : () async {
                          final String? y = pedaAcademicYearId(ref);
                          final String? tenant = pedaTenantId(ref);
                          if (y == null || tenant == null) return;
                          setState(() => _busy = true);
                          try {
                            await widget.api.createSeminarConfigManual(
                              <String, dynamic>{
                                'weekNumber': int.tryParse(weekCtrl.text) ?? 1,
                                'trimester': 1,
                                'weekStartDate': startCtrl.text.trim(),
                                'weekEndDate': endCtrl.text.trim(),
                                'teacherId': teacherId,
                                'academicYearId': y,
                                'tenantId': tenant,
                              },
                            );
                            if (mounted) pedaToast(context, 'Semainier créé');
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _load();
                          } catch (e) {
                            if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));

  Future<void> _deleteConfig(BuildContext context, PedaSeminarConfig c) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer le semainier',
      message: 'Supprimer le semainier S${c.weekNumber} '
          '(${c.teacherName ?? '—'}) ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.api.deleteSeminarConfig(c.id);
      if (mounted) pedaToast(context, 'Semainier supprimé');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }
}

/// Champ du rapport journalier / hebdo.
class _ReportField {
  const _ReportField(this.key, this.label, this.hint);
  final String key;
  final String label;
  final String hint;
}

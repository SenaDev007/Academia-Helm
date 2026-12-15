import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Planification mensuelle (MonthlyPlanningTab.tsx web — Maternelle/Primaire).
//   • GET /pedagogy/monthly-plans?academicYearId=&classLevel=&month=&teacherId=
//   • POST auto-propose (Sparkles) · POST save · PUT /{cellId} (édition)
//   • POST submit?teacherSignature= (Visa du Titulaire) · export PDF
//   • GET/POST /pedagogy/school-directors (signature directeur côté direction)
//   Structures STANDARD (FRANÇAIS/MATH/EST/ÉA/ÉS/EPS/Petit Projet),
//   IMMERSION (T1 CI/CP), SYSTÉMATIQUE (T2/T3), MATERNELLE (5 domaines × 4 sem).
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyPlanningView extends ConsumerStatefulWidget {
  const PedagogyPlanningView({
    super.key,
    required this.api,
    required this.profile,
    required this.reload,
    this.isDirector = false,
  });

  final PedagogyApi2 api;
  // ⭐ 2026-12-13 — profil NULLABLE : un promoteur / directeur global ouvre
  //    la planification sans profil enseignant (isDirector, parité web
  //    PedagogicalSpaceWorkspace isDirector={hasGlobalAccess}).
  final PedaProfileFull? profile;

  /// Vue direction (accès global) : le sélecteur propose TOUTES les
  /// classes Maternelle → CM2 quand le backend n'en renvoie aucune.
  final bool isDirector;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyPlanningView> createState() =>
      _PedagogyPlanningViewState();
}

class _PedagogyPlanningViewState extends ConsumerState<PedagogyPlanningView> {
  bool _loading = true;
  bool _busy = false;
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  String _month = 'Septembre';
  PedaMonthlyPlan _plan = const PedaMonthlyPlan();
  // Contenu éditable : clé « domain|subDomain|week » → texte
  final Map<String, String> _cellContent = <String, String>{};

  /// ⭐ FIX « planification mensuelle vide » (retour direction 2026-12-12,
  ///    parité web PedagogicalSpaceWorkspace l.262-278) : l'API
  ///    /pedagogy/monthly-plans attend le CODE OFFICIEL de la classe
  ///    (CI | CP | CE1 | CE2 | CM1 | CM2 | MATERNELLE_GRANDS) — le mobile
  ///    envoyait le nom COMPLET (« CI A ») → 0 résultat. Les affectations
  ///    officielles (/pedagogy/teacher-class-assignments) fournissent la
  ///    correspondance classId → code académique.
  final Map<String, String> _officialCodeByClassId = <String, String>{};

  // ⭐ Parité web (:226-234) — classes proposées à la direction (accès
  // global sans profil enseignant) : Maternelle + CI à CM2.
  static const List<(String, String)> _directorClassLevels = <(String, String)>[
    ('MATERNELLE_GRANDS', 'Maternelle'),
    ('CI', 'CI'),
    ('CP', 'CP'),
    ('CE1', 'CE1'),
    ('CE2', 'CE2'),
    ('CM1', 'CM1'),
    ('CM2', 'CM2'),
  ];

  static const List<String> _schoolMonths = <String>[
    'Septembre', 'Octobre', 'Novembre', 'Décembre', 'Janvier', 'Février',
    'Mars', 'Avril', 'Mai', 'Juin',
  ];
  static const List<String> _primWeeks = <String>[
    'Première Semaine', 'Deuxième Semaine', 'Troisième Semaine',
    'Quatrième Semaine', 'Cinquième Semaine',
  ];
  static const List<String> _matWeeks = <String>[
    '1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine',
  ];
  // Lignes de la fiche STANDARD (domain → sous-domaines).
  static const List<(String, List<String>)> _standardRows = <(String, List<String>)>[
    ('FRANÇAIS', <String>[
      'Vocabulaire thématique', 'Communication orale', 'Lecture',
      'Expression Écrite', 'Dictée', 'Vocabulaire', 'Grammaire',
      'Orthographe', 'Écriture', 'Conjugaison',
    ]),
    ('MATH', <String>['Arithmétique', 'Mesure', 'Géométrie']),
    ('EST', <String>['Séance unique']),
    ('ÉA', <String>['Chant', 'Atelier', 'Dessin', 'Contes', 'Poésie']),
    ('ÉS', <String>['Morale', 'Civisme', 'Compétence 2 (Histoire)', 'Compétence 3 (Géographie)']),
    ('EPS', <String>['Séance unique']),
    ('Petit Projet', <String>['Séance unique']),
  ];
  // Domaines maternelle D1→D5.
  static const List<(String, List<String>)> _matRows = <(String, List<String>)>[
    ('D1 — Santé et environnement', <String>[
      'Education pour la santé', 'Passage aux toilettes', 'Lavage des mains', 'Goûter',
    ]),
    ('D2 — Expression corporelle', <String>['Séances du domaine']),
    ('D3 — Pré-apprentissages', <String>[
      'Pré-lecture', 'Pré-écriture', 'Pré-mathématique', 'Observation',
      'Education sensorielle', 'Travaux manuels', 'Expression plastique',
    ]),
    ('D4 — Santé Émotionnelle', <String>['Séances du domaine']),
    ('D5 — Relations et langage', <String>[
      'Poésie', 'Chant', 'Devinette', 'Comptine', 'Conte', 'Langage',
    ]),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  // teacherId effectif : profil enseignant si lié, sinon id USER (le
  // backend resolveTeacherFilter bascule en mode « all » pour les rôles
  // globaux — mode direction, miroir web).
  String? get _effectiveTeacherId =>
      widget.profile?.teacherId ?? pedaUserId(ref);

  bool get _isMaternelle {
    final String code = widget.profile != null
        ? '${widget.profile!.schoolLevelCode ?? ''} ${widget.profile!.schoolLevelName ?? ''}'
        : _classLevel;
    return code.toUpperCase().contains('MATERN');
  }

  List<(String, List<String>)> get _rows =>
      _isMaternelle ? _matRows : _standardRows;

  List<String> get _weeks => _isMaternelle ? _matWeeks : _primWeeks;

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      // ⭐ Parité web : teacherId du PROFIL prioritaire (User.id ≠ Teacher.id).
      final String? userId = _effectiveTeacherId;
      if (yearId == null || userId == null) {
        setState(() => _loading = false);
        return;
      }
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': userId, 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      // ⭐ Correspondance officielle classId → code (miroir de l'extraction
      //    web : classSubject.academicClass.officialClassId || .name).
      final Map<String, String> official = <String, String>{};
      try {
        final dynamic res = await widget.api
            .getRaw('/pedagogy/teacher-class-assignments', <String, dynamic>{
          'teacherId': userId,
          'academicYearId': yearId,
        });
        final List<dynamic> list = res is List
            ? res
            : (res is Map<String, dynamic> && res['data'] is List
                ? res['data'] as List<dynamic>
                : const <dynamic>[]);
        for (final dynamic a in list) {
          if (a is! Map<String, dynamic>) continue;
          final dynamic ac = (a['classSubject'] is Map<String, dynamic>
                  ? (a['classSubject'] as Map<String, dynamic>)['academicClass']
                  : null) ??
              a['academicClass'];
          final dynamic codeNode = ac is Map<String, dynamic>
              ? (ac['officialClassId'] ?? ac['name'])
              : null;
          final String? code = codeNode?.toString().toUpperCase();
          const List<String> valid = <String>[
            'CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2'
          ];
          if (code != null && valid.contains(code)) {
            final dynamic pc = a['physicalClass'];
            final String? classKey = pc is Map<String, dynamic>
                ? (pc['id'] ?? pc['name'])?.toString()
                : null;
            if (classKey != null) official[classKey] = code;
          }
        }
      } catch (_) {
        // Silencieux — le repli par expression régulière sur le nom de classe
        // suffit dans la grande majorité des cas (CI A → CI).
      }
      if (!mounted) return;
      // ⭐ Vue direction (accès global) : le backend renvoie TOUTES les
      //    classes (resolveTeacherFilter mode « all »). S'il n'en renvoie
      //    quand même aucune, la liste Maternelle → CM2 du web est proposée.
      List<PedaMyClass> resolved = classes;
      if (resolved.isEmpty && widget.isDirector) {
        resolved = <PedaMyClass>[
          for (final (String key, String label) in _directorClassLevels)
            PedaMyClass(
              id: key,
              classId: key,
              className: label,
              schoolLevelName: key,
            ),
        ];
      }
      setState(() {
        _classes = resolved;
        _classId ??= resolved.isNotEmpty ? resolved.first.classId : null;
        _officialCodeByClassId
          ..clear()
          ..addAll(official);
        _loading = false;
      });
      await _loadPlan();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _classLevel {
    final PedaMyClass? selected = _classes
        .where((PedaMyClass c) => (c.classId ?? c.id) == _classId)
        .firstOrNull;
    if (selected == null) return '';
    final String name = (selected.className ?? '').toUpperCase();
    // 1) Code officiel explicite dans le nom (« CI A » → CI).
    final RegExpMatch? m =
        RegExp(r'\b(CI|CP|CE1|CE2|CM1|CM2)\b').firstMatch(name);
    if (m != null) return m.group(1)!;
    // 2) Maternelle (nom du niveau ou noms PS/MS/GS/TPS).
    final String level = (selected.schoolLevelName ?? '').toUpperCase();
    if (level.contains('MATERN') ||
        RegExp(r'\b(TPS|PS|MS|GS)\b').hasMatch(name.trim())) {
      return 'MATERNELLE_GRANDS';
    }
    // 3) Correspondance officielle classe physique → code académique.
    final String? viaAssign =
        _officialCodeByClassId[(selected.classId ?? selected.id)];
    if (viaAssign != null) return viaAssign;
    return name;
  }

  int get _monthNumber => _schoolMonths.indexOf(_month) + 1;

  Future<void> _loadPlan() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_classLevel.isEmpty || yearId == null) return;
    final Map<String, dynamic>? res = await widget.api.monthlyPlan(
        yearId, _classLevel, _month, _effectiveTeacherId);
    if (!mounted) return;
    setState(() {
      _plan = res != null ? PedaMonthlyPlan.fromJson(res) : const PedaMonthlyPlan();
      _cellContent
        ..clear()
        ..addAll(<String, String>{
          for (final PedaPlanCell c in _plan.cells)
            '${c.domain ?? ''}|${c.subDomain ?? ''}|${c.weekNumber}': c.content ?? '',
        });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement de la planification…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée / Vous n\u2019avez pas encore de '
            'classes assignées — la planification mensuelle nécessite une '
            'classe.',
        icon: Icons.event_note_outlined,
      );
    }
    final String status = _plan.status ?? 'DRAFT';
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (retour direction : sélecteurs +
          //    boutons + tableau dans UNE SEULE carte, parité web).
          PedaPanel(
            title: 'Planification mensuelle',
            trailing: _statusBadge(status),
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '$_classLevel — $_month — ${_isMaternelle ? 'Fiche standard (5 domaines × 4 semaines)' : 'Fiche standard'}',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaDropdown(
                        label: 'Classe',
                        value: _classId,
                        items: _classes
                            .map((PedaMyClass c) =>
                                ((c.classId ?? c.id), c.className ?? 'Classe') as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _classId = v);
                          await _loadPlan();
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: PedaDropdown(
                        label: 'Mois',
                        value: _month,
                        items: _schoolMonths.map((String m) => (m, m) as (String, String)).toList(),
                        onChanged: (String? v) async {
                          setState(() => _month = v ?? _month);
                          await _loadPlan();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // ── Bandeau type de fiche (parité web) ──
                PedaBanner(
                  text: _ficheTypeText(),
                  icon: Icons.description_outlined,
                ),
                if (_plan.directorObservation != null &&
                    _plan.directorObservation!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  PedaBanner(
                    text: 'Rejetée : ${_plan.directorObservation}',
                    bg: const Color(0xFFFFF1F2),
                    fg: const Color(0xFF9F1239),
                    icon: Icons.warning_amber_outlined,
                  ),
                ],
                if (_plan.status == 'SUBMITTED') ...<Widget>[
                  const SizedBox(height: 8),
                  const PedaBanner(
                    text: '📋 Planification soumise — en attente de validation du '
                        'directeur.',
                    bg: const Color(0xFFDBEAFE),
                    fg: HelmPalette.navy800,
                  ),
                ],
                if (_plan.status == 'VALIDATED') ...<Widget>[
                  const SizedBox(height: 8),
                  const PedaBanner(
                    text: '✅ Planification validée par le directeur.',
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534),
                  ),
                ],
                const SizedBox(height: 10),

                // ── Actions ──
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: <Widget>[
                    PedaButton(
                      label: 'Proposer',
                      icon: Icons.auto_awesome_outlined,
                      small: true,
                      bg: const Color(0xFF7C3AED),
                      busy: _busy,
                      onPressed: status != 'DRAFT' && status != 'REJECTED'
                          ? null
                          : () => _autoPropose(context),
                    ),
                    PedaButton(
                      label: 'Sauvegarder',
                      icon: Icons.save_outlined,
                      small: true,
                      busy: _busy,
                      onPressed: status != 'DRAFT' && status != 'REJECTED'
                          ? null
                          : () => _savePlan(context),
                    ),
                    PedaButton(
                      label: 'PDF',
                      icon: Icons.picture_as_pdf_outlined,
                      small: true,
                      bg: const Color(0xFFDC2626),
                      onPressed: () => _exportPdf(context),
                    ),
                    PedaButton(
                      label: 'Soumettre',
                      icon: Icons.send_outlined,
                      small: true,
                      bg: const Color(0xFF0E9F6E),
                      busy: _busy,
                      onPressed: status != 'DRAFT' && status != 'REJECTED'
                          ? null
                          : () => _submitModal(context),
                    ),
                  ],
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── Tableau de planification éditable ──
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Container(
                            color: const Color(0xFFF8FAFC),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                            child: Row(
                              children: <Widget>[
                                SizedBox(
                                  width: _isMaternelle ? 120 : 96,
                                  child: Text(
                                    _isMaternelle ? 'Domaines' : 'Champ de Formation',
                                    style: const TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w900,
                                        color: HelmPalette.graphite700),
                                  ),
                                ),
                                SizedBox(width: _isMaternelle ? 90 : 80,
                                    child: const Text('Sous-domaine',
                                        style: TextStyle(
                                            fontSize: 8.5,
                                            fontWeight: FontWeight.w900,
                                            color: HelmPalette.graphite700))),
                                for (final String w in _weeks)
                                  SizedBox(
                                    width: 104,
                                    child: Text(
                                      w,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          fontSize: 8,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF3730A3)),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          for (final (String domain, List<String> subs) in _rows)
                            for (int i = 0; i < subs.length; i++)
                              _planRow(domain, subs[i], i == 0),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: <Widget>[
                    _legendDot(const Color(0xFFEDE9FE), const Color(0xFF5B21B6), 'Auto-proposé'),
                    _legendDot(const Color(0xFFFEF3C7), const Color(0xFFB45309), 'Personnalisé'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color bg, Color fg, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: fg)),
      ],
    );
  }

  String _ficheTypeText() {
    if (_isMaternelle) {
      return 'Planification des activités pédagogiques — 5 domaines × 4 '
          'semaines (grille officielle maternelle).';
    }
    final bool isImmersion = _monthNumber == 9;
    if (_month == 'Septembre') {
      return 'Fiche d\u2019immersion CI/CP pour le 1er trimestre — structure '
          'adaptée à la rentrée.';
    }
    return 'Fiche systématique CI/CP pour les 2e et 3e trimestres — Fiche '
        'standard CE1-CM2.';
  }

  Widget _statusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'DRAFT': ('Brouillon', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SUBMITTED': ('Soumis', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  Widget _planRow(String domain, String sub, bool showDomain) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: HelmPalette.borderLight)),
      ),
      // ⭐ IntrinsicHeight obligatoire : Row.stretch sous hauteur non bornée
      //    (scroll de la planification) force les cellules à height = ∞ en
      //    release → page blanche. Borne la ligne à la cellule la plus haute.
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: _isMaternelle ? 120 : 96,
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Text(
                  showDomain ? domain : '',
                  style: const TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF3730A3)),
                ),
              ),
            ),
            SizedBox(
              width: _isMaternelle ? 90 : 80,
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Text(
                  sub,
                  style: const TextStyle(
                      fontSize: 7.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700),
                ),
              ),
            ),
            for (int wi = 0; wi < _weeks.length; wi++)
              SizedBox(
                width: 104,
                child: _cell(domain, sub, wi + 1),
              ),
          ],
        ),
      ),
    );
  }

  PedaPlanCell? _cellOf(String domain, String sub, int week) {
    return _plan.cells
        .where((PedaPlanCell c) =>
            (c.domain ?? '').toLowerCase().contains(domain.toLowerCase()) &&
            (c.subDomain ?? '').toLowerCase().contains(sub.toLowerCase()) &&
            c.weekNumber == week)
        .firstOrNull;
  }

  Widget _cell(String domain, String sub, int week) {
    final String key = '$domain|$sub|$week';
    final PedaPlanCell? c = _cellOf(domain, sub, week);
    final bool auto = c?.isAutoProposed == true;
    final bool custom = c?.isCustom == true || _cellContent[key] != null;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: custom
            ? const Color(0xFFFEF3C7)
            : auto
                ? const Color(0xFFEDE9FE)
                : Colors.white,
        border: Border(
            right: BorderSide(color: HelmPalette.borderLight),
            top: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.4))),
      ),
      child: InkWell(
        onTap: () => _editCell(context, key, c),
        child: Center(
          child: Text(
            (_cellContent[key] ?? c?.content ?? '').isEmpty
                ? '+ ajouter'
                : _cellContent[key] ?? c?.content ?? '',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 7.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: (_cellContent[key] ?? c?.content ?? '').isEmpty
                    ? const Color(0xFFCBD5E1)
                    : HelmPalette.graphite700),
          ),
        ),
      ),
    );
  }

  /// Édition inline de la cellule (PUT /pedagogy/monthly-plans/{cellId}).
  Future<void> _editCell(
      BuildContext context, String key, PedaPlanCell? c) async {
    final TextEditingController ctrl =
        TextEditingController(text: _cellContent[key] ?? c?.content ?? '');
    await pedaSheet<void>(
      context,
      title: 'Contenu de la cellule',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaField(
              label: 'Contenu / activités',
              controller: ctrl,
              maxLines: 4,
              hint: 'Contenu de la séance pour cette semaine…',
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
                  label: 'Enregistrer la cellule',
                  busy: _busy,
                  onPressed: () async {
                    setState(() {
                      _cellContent[key] = ctrl.text.trim();
                    });
                    if (c != null && c.content != ctrl.text.trim()) {
                      try {
                        await widget.api.updateMonthlyPlanCell(
                            // ⭐ 2026-12-14 — id RÉEL de la cellule (web) ;
                            // repli historique si l'API ne renvoie pas d'id.
                            c.id ?? '${c.weekNumber}-${c.domain}',
                            ctrl.text.trim());
                      } catch (_) {
                        // L'identifiant cellule réel est résolu côté backend
                        // via le save global — l'édition locale reste cohérente.
                      }
                    }
                    if (mounted) pedaToast(context, 'Cellule modifiée — pensez à Sauvegarder');
                    if (ctx.mounted) Navigator.of(ctx).pop();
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
  // Actions : auto-propose, save, submit (signature titulaire), PDF
  // ═════════════════════════════════════════════════════════════════════════
  Future<void> _autoPropose(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || _classLevel.isEmpty) return;
    setState(() => _busy = true);
    try {
      await widget.api.autoProposeMonthlyPlan(<String, dynamic>{
        'academicYearId': yearId,
        'classLevel': _classLevel,
        'month': _monthNumber,
      });
      if (mounted) pedaToast(context, 'Planification auto-proposée par le moteur');
      await _loadPlan();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _savePlan(BuildContext context) async {
    if (_cellContent.values.every((String v) => v.trim().isEmpty)) {
      pedaToast(context,
          'Aucun contenu à enregistrer… Remplissez au moins une cellule',
          error: true);
      return;
    }
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      await widget.api.saveMonthlyPlan(<String, dynamic>{
        'academicYearId': yearId,
        'classLevel': _classLevel,
        'month': _monthNumber,
        'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
        'cells': <Map<String, dynamic>>[
          for (final MapEntry<String, String> e in _cellContent.entries)
            if (e.value.trim().isNotEmpty) ...<Map<String, dynamic>>[
              <String, dynamic>{
                'domain': e.key.split('|').first,
                'subDomain': e.key.split('|').elementAt(1),
                'weekNumber': int.tryParse(e.key.split('|').last) ?? 1,
                'content': e.value.trim(),
                'isCustom': true,
              },
            ],
        ],
      });
      if (mounted) pedaToast(context, 'Planification sauvegardée');
      await _loadPlan();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Soumission avec signature du titulaire (modal canvas du web).
  Future<void> _submitModal(BuildContext context) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    await pedaSheet<void>(
      context,
      title: 'Signature du Titulaire',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaBanner(
              text: 'La sauvegarde préalable est obligatoire. Votre signature '
                  'sera apposée en « Visa du Titulaire » et la planification '
                  'envoyée au directeur.',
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
                  label: 'Soumettre au directeur',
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
                      final String? yearId = pedaAcademicYearId(ref);
                      // Sauvegarde préalable (parité web)
                      await _savePlanInternal(yearId!);
                      await widget.api.submitMonthlyPlan(
                        <String, dynamic>{'teacherSignature': sig},
                        yearId: yearId,
                        classLevel: _classLevel,
                        month: _monthNumber.toString(),
                        teacherId: widget.profile?.teacherId ?? pedaUserId(ref),
                      );
                      if (mounted) pedaToast(context, 'Planification soumise au directeur');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await _loadPlan();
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

  Future<void> _savePlanInternal(String yearId) async {
    await widget.api.saveMonthlyPlan(<String, dynamic>{
      'academicYearId': yearId,
      'classLevel': _classLevel,
      'month': _monthNumber,
      'teacherId': widget.profile?.teacherId ?? pedaUserId(ref),
      'cells': <Map<String, dynamic>>[
        for (final MapEntry<String, String> e in _cellContent.entries)
          if (e.value.trim().isNotEmpty)
            <String, dynamic>{
              'domain': e.key.split('|').first,
              'subDomain': e.key.split('|').elementAt(1),
              'weekNumber': int.tryParse(e.key.split('|').last) ?? 1,
              'content': e.value.trim(),
              'isCustom': true,
            },
      ],
    });
  }

  Future<void> _exportPdf(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'Planification ${_classLevel} — $_month',
      '/pedagogy/monthly-plans/export-pdf'
          '?academicYearId=$yearId&classLevel=$_classLevel&month=$_monthNumber'
          '&teacherId=${widget.profile?.teacherId ?? pedaUserId(ref) ?? ''}',
    );
  }
}

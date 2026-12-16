import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../shared/widgets/zoomable_table.dart';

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
  // ── Fiches de planification (parité EXACTE web MonthlyPlanningTab,
  //    FICHE_* l.206-292) : codes = clés backend (domain), couleurs web,
  //    modèles de cellule vide (cellTemplate / subRowTemplates).

  /// Champ de fiche : code (domain backend), libellé, couleur, sous-lignes,
  /// modèle de cellule vide (web cellTemplate / subRowTemplates).
  static const List<(String, String, Color, List<String>, String, Map<String, String>)>
      _ficheStandard = <(String, String, Color, List<String>, String, Map<String, String>)>[
    (
      'FRANÇAIS', 'FRANÇAIS', Color(0xFF2563EB),
      <String>[
        'Vocab théma', 'Comm Orale', 'Lecture', 'Expression Écrite',
        'Dictée', 'Vocab', 'Grammaire', 'Orthographe', 'Écriture',
        'Conjugaison',
      ],
      '', const <String, String>{},
    ),
    ('MATH', 'MATH', Color(0xFF059669),
      <String>['Arithmétique', 'Mesure', 'Géométrie'], '', const <String, String>{}),
    ('EST', 'EST', Color(0xFFD97706), <String>[], '', const <String, String>{}),
    ('EA', 'ÉA', Color(0xFF9333EA),
      <String>['Chant', 'Atelier', 'Dessin', 'Contes', 'Poésie'], '',
      const <String, String>{}),
    ('ES', 'ÉS', Color(0xFF4F46E5),
      <String>['Morale', 'Civisme', 'Compétence 2 (Histoire)', 'Compétence 3 (Géographie)'],
      '', const <String, String>{}),
    ('EPS', 'EPS', Color(0xFFE11D48), <String>[], '', const <String, String>{}),
    ('PETIT_PROJET', 'Petit Projet', Color(0xFF475569), <String>[],
      '', const <String, String>{}),
  ];

  static const List<(String, String, Color, List<String>, String, Map<String, String>)>
      _ficheImmersion = <(String, String, Color, List<String>, String, Map<String, String>)>[
    (
      'FRANÇAIS', 'Français', Color(0xFF2563EB), <String>[],
      'Thème : \n\nCommunication orale : Acquisition et utilisation des mots :\n\n\nInitiation à la lecture : \nGraphisme : \nLecture récréative : ',
      const <String, String>{},
    ),
    (
      'MATHEMATIQUE', 'Mathématique', Color(0xFF059669), <String>[],
      'SA N° \n\nFiche N°1 : \n\nFiche N°2 : \n\nFiche N°3 : \n\nFiche N°4 :\n\nFiche N°5 : ',
      const <String, String>{},
    ),
    ('INITIATION_EST', 'Initiation à l\'EST', Color(0xFFD97706), <String>[],
      '', const <String, String>{}),
    ('INITIATION_ES', 'Initiation à l\'ES', Color(0xFF4F46E5), <String>[],
      '', const <String, String>{}),
    ('EA', 'EA', Color(0xFF9333EA),
      <String>['Chant', 'Comptine', 'Dessin'], '', const <String, String>{}),
    ('EPS', 'EPS', Color(0xFFE11D48), <String>[], '', const <String, String>{}),
    ('PETIT_PROJET', 'Petit Projet', Color(0xFF475569), <String>[],
      '', const <String, String>{}),
  ];

  static const List<(String, String, Color, List<String>, String, Map<String, String>)>
      _ficheSystematique = <(String, String, Color, List<String>, String, Map<String, String>)>[
    (
      'FRANÇAIS', 'Français', Color(0xFF2563EB),
      <String>['Communication orale', 'Lecture – écriture'],
      '',
      <String, String>{
        'Communication orale': 'Thème/Sous-thème : \n\n',
        'Lecture – écriture':
            'LECTURE-ECRITURE : Leçon \nTitre : Etude de \n\nSTRUCTURE DE LANGUE : Leçon \nTitre : \n\nLECTURE-ECRITURE : Leçon \nTitre : Etude de ',
      },
    ),
    (
      'MATHEMATIQUE', 'Mathématique', Color(0xFF059669), <String>[],
      'SA N° \n\nFiche N°1 : \n\nFiche N°2 : \n\nFiche N°3 : \n\nFiche N°4 :\n\nFiche N°5 : ',
      const <String, String>{},
    ),
    ('EST', 'EST', Color(0xFFD97706), <String>[], '', const <String, String>{}),
    ('ES', 'ES', Color(0xFF4F46E5),
      <String>['Morale', 'Civisme', 'Compétence'], '', const <String, String>{}),
    ('EA', 'EA', Color(0xFF9333EA),
      <String>['Chant', 'Poésie', 'Dessin', 'Conte'], '', const <String, String>{}),
    ('EPS', 'EPS', Color(0xFFE11D48), <String>[], '', const <String, String>{}),
    ('PETIT_PROJET', 'Petit Projet', Color(0xFF475569), <String>[],
      '', const <String, String>{}),
  ];

  static const List<(String, String, Color, List<String>, String, Map<String, String>)>
      _ficheMaternelle = <(String, String, Color, List<String>, String, Map<String, String>)>[
    (
      'I', 'D1 : Santé et environnement', Color(0xFF059669),
      <String>[
        'Education pour la santé', 'Passage aux toilettes', 'Lavage des mains',
        'Goûter',
      ],
      '', const <String, String>{},
    ),
    (
      'II', 'D2 : Expression corporelle', Color(0xFFE11D48),
      <String>['Expression corporelle'], '', const <String, String>{},
    ),
    (
      'III', 'D3 : Pré-apprentissages', Color(0xFF2563EB),
      <String>[
        'Pré-lecture', 'Pré-écriture', 'Pré-mathématique', 'Observation',
        'Education sensorielle', 'Travaux manuels', 'Expression plastique',
      ],
      '', const <String, String>{},
    ),
    (
      'IV', 'D4 : Santé Emotionnelle', Color(0xFF9333EA),
      <String>['Expression émotionnelle'], '', const <String, String>{},
    ),
    (
      'V', 'D5 : Relations et de l\'Interaction Sociale et socio-affective',
      Color(0xFF4F46E5),
      <String>['Poésie', 'Chant', 'Devinette', 'Comptine', 'Conte', 'Langage'],
      '', const <String, String>{},
    ),
  ];

  bool get _isImmersionClass => _classLevel == 'CI' || _classLevel == 'CP';
  bool get _isImmersionPeriod => const <String>{
    'Septembre', 'Octobre', 'Novembre', 'Décembre'
  }.contains(_month);

  List<(String, String, Color, List<String>, String, Map<String, String>)>
      get _fiche {
    if (_isMaternelle) return _ficheMaternelle;
    if (_isImmersionClass && _isImmersionPeriod) return _ficheImmersion;
    if (_isImmersionClass && !_isImmersionPeriod) return _ficheSystematique;
    return _ficheStandard;
  }

  /// Libellé de fiche (web sheetLabel l.379-385).
  String get _sheetLabel {
    if (_isMaternelle) return 'Maternelle (5 domaines × 4 semaines)';
    if (_isImmersionClass && _isImmersionPeriod) {
      return 'Période d\'immersion (T1 — Septembre → Décembre)';
    }
    if (_isImmersionClass && !_isImmersionPeriod) {
      return 'Période systématique (T2+T3 — Janvier → Juin)';
    }
    return 'Fiche standard (CE1 → CM2)';
  }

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

  List<String> get _weeks => _isMaternelle ? _matWeeks : _primWeeks;

  /// Plages de dates des semaines — règle web computeWeekRangesForMonth
  /// (l.110-142) : septembre → la 1re semaine démarre au 2e lundi
  /// (pré-rentrée) ; autres mois → lundi de la semaine contenant le 1er.
  /// Chaque semaine = lundi → vendredi. 4 semaines en maternelle.
  /// Année civile du mois scolaire : Septembre→Décembre = année en cours ;
  /// Janvier→Août = année suivante (année scolaire Sept→Juillet).
  int get _planningYear {
    final int y = DateTime.now().year;
    const List<String> afterNewYear = <String>[
      'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin', 'Juillet', 'Août',
    ];
    return afterNewYear.contains(_month) ? y + 1 : y;
  }

  List<(String, String)> get _weekRanges {
    final int monthIdx = _schoolMonths.indexOf(_month) + 1;
    if (monthIdx == 0) return const <(String, String)>[];
    final DateTime first = DateTime(_planningYear, monthIdx, 1);
    DateTime mondayOf(DateTime d) {
      final int wd = d.weekday; // 1 = lundi … 7 = dimanche
      if (wd == 1) return d;
      return d.subtract(Duration(days: wd == 7 ? 6 : wd - 1));
    }

    DateTime weekStart;
    if (_month == 'Septembre') {
      // 2e lundi du mois = 1er lundi + 7 jours.
      final DateTime firstMonday = mondayOf(first);
      weekStart = firstMonday.isBefore(first)
          ? firstMonday.add(const Duration(days: 7))
          : firstMonday.add(const Duration(days: 14));
      if (firstMonday.day > 7) {
        weekStart = firstMonday.add(const Duration(days: 7));
      }
    } else {
      weekStart = mondayOf(first);
    }
    final List<(String, String)> out = <(String, String)>[];
    for (int i = 0; i < 5; i++) {
      final DateTime end = weekStart.add(const Duration(days: 4));
      String f(DateTime d) =>
          '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
      out.add((f(weekStart), f(end)));
      weekStart = end.add(const Duration(days: 3)); // vendredi + 3 = lundi
    }
    return out;
  }

  List<(String, String, Color, List<String>, String, Map<String, String>)> get _rows =>
      _fiche;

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
                  child:                   ZoomableTable(  // ⭐ pinch-zoom
                    child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 620),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          // ⭐ En-tête 2 lignes (web l.959-1025) : ligne 1
                          //    « Champ de Formation » + libellés de semaines ;
                          //    ligne 2 « Du DD/MM au DD/MM » (plages web).
                          Container(
                            color: const Color(0xFF334155),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                            child: Row(
                              children: <Widget>[
                                SizedBox(
                                  width: _isMaternelle ? 120 : 96,
                                  child: Text(
                                    _isMaternelle ? 'Domaines' : 'Champ de Formation',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 8,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white),
                                  ),
                                ),
                                SizedBox(width: _isMaternelle ? 90 : 80,
                                    child: const Text('',
                                        style: TextStyle(fontSize: 8))),
                                for (int wi = 0; wi < _weeks.length; wi++)
                                  SizedBox(
                                    width: 104,
                                    child: Text(
                                      _weeks[wi],
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          fontSize: 7.5,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.white),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            color: const Color(0xFF475569),
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: <Widget>[
                                SizedBox(width: _isMaternelle ? 120 : 96,
                                    child: const Text('',
                                        style: TextStyle(fontSize: 6))),
                                SizedBox(width: _isMaternelle ? 90 : 80,
                                    child: const Text('',
                                        style: TextStyle(fontSize: 6))),
                                for (int wi = 0; wi < _weeks.length; wi++)
                                  SizedBox(
                                    width: 104,
                                    child: Text(
                                      wi < _weekRanges.length
                                          ? 'Du ${_weekRanges[wi].$1} au ${_weekRanges[wi].$2}'
                                          : '',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          fontSize: 6.5,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          for (final (String, String, Color, List<String>, String, Map<String, String>) champ in _rows)
                            if (champ.$4.isEmpty)
                              _planRow(champ.$1, champ.$2, champ.$3, '', const <String, String>{}, true)
                            else ...<Widget>[
                              for (int i = 0; i < champ.$4.length; i++)
                                _planRow(champ.$1, champ.$2, champ.$3,
                                    champ.$4[i], champ.$6, i == 0),
                            ],
                        ],
                      ),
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
                // ⭐ 2026-12-16 — PARITÉ WEB (MonthlyPlanningTab l.1144-1210) :
                //    visas « Visa du Titulaire » + « Visa du Directeur » —
                //    signature titulaire (image si enregistrée) et signature
                //    directeur visible SEULEMENT après validation, badge « Signé ».
                const SizedBox(height: 14),
                _visasBlock(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// ⭐ PARITÉ WEB — bloc visas de la planification (l.1144-1210).
  Widget _visasBlock() {
    final String status = _plan.status ?? 'DRAFT';
    final String? teacherSig = _plan.teacherSignature;
    final String? directorSig = _plan.directorSignature;
    final String directorHint =
        status == 'VALIDATED' ? 'Signature et cachet' : 'Signature disponible après validation';
    final bool teacherSigned = teacherSig != null && teacherSig.isNotEmpty;
    final Widget titulaireBody = teacherSigned
        ? Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF6EE7B7), width: 1.6),
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: pedaImageFromDataUrl(teacherSig, height: 64),
          )
        : Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: const Color(0xFFCBD5E1),
                  width: 1.2,
                  style: BorderStyle.solid),
              color: const Color(0xFFF8FAFC),
            ),
            child: Text(
              status == 'DRAFT' || status == 'REJECTED'
                  ? 'Sera signé lors de la soumission (canvas de signature)'
                  : 'Signature enregistrée à la soumission',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9.5,
                  fontStyle: FontStyle.italic,
                  color: Color(0xFF94A3B8)),
            ),
          );
    final Widget directeurBody = (status == 'VALIDATED' &&
            directorSig != null &&
            directorSig.isNotEmpty)
        ? Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF6EE7B7), width: 1.6),
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: pedaImageFromDataUrl(directorSig, height: 64),
          )
        : Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: const Color(0xFFE2E8F0),
                  width: 1.2,
                  style: BorderStyle.solid),
              color: const Color(0xFFF8FAFC),
            ),
            child: const Text(
              'La signature du directeur sera apposée après validation',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 9.5,
                  fontStyle: FontStyle.italic,
                  color: Color(0xFF94A3B8)),
            ),
          );
    Widget visa(String title, String subtitle, Widget body, {bool signed = false}) {
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title,
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1E293B))),
                      Text(subtitle,
                          style: const TextStyle(
                              fontSize: 9, color: Color(0xFF64748B))),
                    ],
                  ),
                ),
                if (signed)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: const Text(
                      '✓ Signé',
                      style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF166534)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            body,
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        visa('Visa du Titulaire',
            status == 'VALIDATED' ? 'Signature' : 'Signature du titulaire',
            titulaireBody,
            signed: teacherSigned),
        const SizedBox(width: 12),
        visa('Visa du Directeur', directorHint, directeurBody,
            signed: status == 'VALIDATED' &&
                directorSig != null &&
                directorSig.isNotEmpty),
      ],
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
    // Textes EXACTS du web (MonthlyPlanningTab l.923-954).
    if (_isMaternelle) {
      return 'Maternelle (5 domaines × 4 semaines) — Planification des '
          'activités pédagogiques.';
    }
    if (_isImmersionClass && _isImmersionPeriod) {
      return 'Période d\'immersion (T1 — Septembre → Décembre) — Fiche '
          'd\'immersion CI/CP pour le 1er trimestre (accueil, exploration, '
          'initiation).';
    }
    if (_isImmersionClass && !_isImmersionPeriod) {
      return 'Période systématique (T2+T3 — Janvier → Juin) — Fiche '
          'systématique CI/CP pour les 2e et 3e trimestres (leçons '
          'structurées).';
    }
    return 'Fiche standard (CE1 → CM2) — Fiche standard CE1-CM2.';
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

  Widget _planRow(String code, String label, Color color, String subRow,
      Map<String, String> subTemplates, bool firstSubRow) {
    // ⭐ Parité web (l.995-1014) : 1re sous-ligne = cellule DOMAIN
    //    colorée (couleur du champ) ; sous-lignes suivantes = « ↳ sous-
    //    domaine » sur fond gris. IntrinsicHeight obligatoire (Row.stretch
    //    sous hauteur non bornée → page blanche en release, cf. c99cad3b0).
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: HelmPalette.borderLight)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              width: _isMaternelle ? 120 : 96,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: firstSubRow ? color : const Color(0xFFF8FAFC),
                border: Border(
                    right: BorderSide(color: HelmPalette.borderLight)),
              ),
              alignment: Alignment.center,
              child: firstSubRow
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.w900,
                              color: Colors.white),
                        ),
                      ],
                    )
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '↳ $subRow',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 7,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF475569)),
                      ),
                    ),
            ),
            for (int wi = 0; wi < _weeks.length; wi++)
              SizedBox(
                width: 104,
                child: _cell(code, subRow, wi + 1,
                    template: subRow.isEmpty ? _templateOf(code) : subTemplates[subRow] ?? ''),
              ),
          ],
        ),
      ),
    );
  }

  /// Modèle de cellule vide du champ (web cellTemplate) rendu lisible
  /// (HTML → texte propre, parité RichTextEditor).
  String _templateOf(String code) {
    for (final (String, String, Color, List<String>, String, Map<String, String>) champ
        in _rows) {
      if (champ.$1 == code) return pedaHtmlToPlain(champ.$5);
    }
    return '';
  }

  PedaPlanCell? _cellOf(String domain, String sub, int week) {
    // ⭐ 2026-12-15 — match EXACT d'abord (parité web findCell :
    //    c.domain === champCode && c.subDomain === sub) — l'ancien
    //    `contains` faisait matcher le domaine « I » sur « III »/« IV »
    //    (maternelle) et « ES » sur « INITIATION_ES ». Repli contains
    //    uniquement pour les données historiques aux libellés variés.
    final List<PedaPlanCell> exact = _plan.cells
        .where((PedaPlanCell c) =>
            (c.domain ?? '') == domain &&
            ((c.subDomain ?? '') == sub || (sub.isEmpty && (c.subDomain ?? '').isEmpty)) &&
            c.weekNumber == week)
        .toList();
    if (exact.isNotEmpty) return exact.first;
    return _plan.cells
        .where((PedaPlanCell c) =>
            (c.domain ?? '').toLowerCase().contains(domain.toLowerCase()) &&
            (c.subDomain ?? '').toLowerCase().contains(sub.toLowerCase()) &&
            c.weekNumber == week)
        .firstOrNull;
  }

  Widget _cell(String domain, String sub, int week, {String template = ''}) {
    final String key = '$domain|$sub|$week';
    final PedaPlanCell? c = _cellOf(domain, sub, week);
    final bool auto = c?.isAutoProposed == true;
    final bool custom = c?.isCustom == true || _cellContent[key] != null;
    final String content =
        pedaHtmlToPlain(_cellContent[key] ?? c?.content ?? '');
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
            content.isEmpty
                // ⭐ Parité web : cellule vide → modèle du champ (web
                //    cellTemplate, ex. « SA N° / Fiche N°1 : … ») ou « + ajouter ».
                ? (template.isEmpty ? '+ ajouter' : template)
                : content,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 7.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: content.isEmpty
                    ? (template.isEmpty
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFF94A3B8))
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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Paramètres » — RÉPLIQUE EXACTE de la page web
// /app/exams/settings (5 sous-onglets de configuration académique) :
//   1. Règles de calcul — types d'évaluation + formules + politique d'absence
//      + arrondi (+ échelle qualitative TS/S/PS pour la Maternelle FR)
//   2. Barèmes & Mentions — barème de notation + mentions configurables
//   3. Règles de classement — portée + ex aequo + exclusion absents
//   4. Options du Bulletin — affichage + signatures & éléments visuels
//   5. Distinctions & Sanctions (Secondaire uniquement)
//
// Scope strict : tenant × année × niveau scolaire (piste linguistique
// DÉDUITE du niveau : Nursery/Primary → EN, sinon FR) — comme le web V10.
// Endpoints identiques au web (contrôleur `exams/settings`) :
//   GET  /exams/settings?schoolYearId=      liste
//   POST /exams/settings                    création (DRAFT)
//   PATCH /exams/settings/:id               mise à jour
//   POST /exams/settings/:id/activate       activation (auto après save)
//   POST /exams/settings/:id/lock | /archive | /duplicate
// Feature « Partage Nursery ↔ Primary » : la sauvegarde reflète la config
// sur le niveau anglophone jumeau (miroir), préférence persistée.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Types d'évaluation par défaut par niveau + piste (comme le web) ───────

class _AssessmentType {
  String code;
  String label;
  bool required;
  bool includedInAverage;
  bool visibleOnReportCard;
  num maxScore;

  _AssessmentType({
    required this.code,
    required this.label,
    required this.required,
    required this.includedInAverage,
    required this.visibleOnReportCard,
    this.maxScore = 20,
  });

  factory _AssessmentType.fromJson(Map<String, dynamic> j) => _AssessmentType(
        code: '${j['code'] ?? ''}',
        label: '${j['label'] ?? ''}',
        required: j['required'] != false,
        includedInAverage: j['includedInAverage'] != false,
        visibleOnReportCard: j['visibleOnReportCard'] != false,
        maxScore: j['maxScore'] is num ? j['maxScore'] as num : 20,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'code': code,
        'label': label,
        'required': required,
        'includedInAverage': includedInAverage,
        'visibleOnReportCard': visibleOnReportCard,
        'maxScore': maxScore,
      };
}

class _MentionRule {
  final String id;
  num minScore;
  num maxScore;
  String label;
  String color;
  String appreciation;

  _MentionRule({
    required this.id,
    required this.minScore,
    required this.maxScore,
    required this.label,
    required this.color,
    required this.appreciation,
  });

  factory _MentionRule.fromJson(Map<String, dynamic> j) => _MentionRule(
        id: '${j['id'] ?? ''}',
        minScore: j['minScore'] is num ? j['minScore'] as num : 0,
        maxScore: j['maxScore'] is num ? j['maxScore'] as num : 20,
        label: '${j['label'] ?? ''}',
        color: '${j['color'] ?? 'gray'}',
        appreciation: '${j['appreciation'] ?? ''}',
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'minScore': minScore,
        'maxScore': maxScore,
        'label': label,
        'color': color,
        'appreciation': appreciation,
      };
}

class _DistinctionRule {
  String label;
  num minScore;
  num maxScore;
  String type; // DISTINCTION | SANCTION

  _DistinctionRule({
    required this.label,
    required this.minScore,
    required this.maxScore,
    required this.type,
  });

  factory _DistinctionRule.fromJson(Map<String, dynamic> j) => _DistinctionRule(
        label: '${j['label'] ?? ''}',
        minScore: j['minScore'] is num ? j['minScore'] as num : 0,
        maxScore: j['maxScore'] is num ? j['maxScore'] as num : 20,
        type: '${j['type'] ?? 'DISTINCTION'}',
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': label,
        'minScore': minScore,
        'maxScore': maxScore,
        'type': type,
      };
}

// ─── Valeurs par défaut — copies exactes de la page web ────────────────────

const List<_AssessmentType> _kDefaultTypesMaternelleFr = <_AssessmentType>[
  _AssessmentType(code: 'EM1', label: 'Évaluation mensuelle 1', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'EM2', label: 'Évaluation mensuelle 2', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'EC', label: 'Évaluation certificative', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'EP', label: 'Évaluation de passage', required: false, includedInAverage: true, visibleOnReportCard: true),
];

const List<_AssessmentType> _kDefaultTypesEn = <_AssessmentType>[
  _AssessmentType(code: 'FIRST_CA', label: 'First CA', required: true, includedInAverage: true, visibleOnReportCard: true, maxScore: 20),
  _AssessmentType(code: 'SECOND_CA', label: 'Second CA', required: true, includedInAverage: true, visibleOnReportCard: true, maxScore: 20),
  _AssessmentType(code: 'EXAM', label: 'Exam', required: true, includedInAverage: true, visibleOnReportCard: true, maxScore: 60),
];

const List<_AssessmentType> _kDefaultTypesSecondaireFr = <_AssessmentType>[
  _AssessmentType(code: 'INT1', label: 'Interrogation 1', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'INT2', label: 'Interrogation 2', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'DS1', label: 'Devoir surveillé 1', required: true, includedInAverage: true, visibleOnReportCard: true),
  _AssessmentType(code: 'DS2', label: 'Devoir surveillé 2', required: true, includedInAverage: true, visibleOnReportCard: true),
];

// Formules par défaut (subject, general, description).
const Map<String, List<String>> _kDefaultFormulas = <String, List<String>>{
  'MATERNELLE:FR': <String>[
    'Synthèse qualitative : TS=3, S=2, PS=1 — seuil de réussite (TS+S) ≥ seuil',
    'Somme qualitative par domaine',
    'Maternelle FR : évaluation qualitative TS/S/PS. Pas de moyenne numérique. Réussite si (TS+S) ≥ seuil fixé.',
  ],
  'MATERNELLE:EN': <String>[
    'FIRST_CA + SECOND_CA + EXAM',
    'SUM(total_matière) / (COUNT(matières) × 100)',
    'Nursery EN : First CA (/20) + Second CA (/20) + Exam (/60) = Total /100 per subject. Quantitative system (NOT qualitative).',
  ],
  'PRIMAIRE:FR': <String>[
    '(EM1 + EM2 + EC) / 3',
    'SUM(moyenne_matière) / COUNT(matières)',
    'Primaire FR : 2 évaluations mensuelles + 1 certificative, /20, coefficient 1. Moyenne générale = moyenne arithmétique simple.',
  ],
  'PRIMAIRE:EN': <String>[
    'FIRST_CA + SECOND_CA + EXAM',
    'SUM(total_matière) / (COUNT(matières) × 100)',
    'Primary EN : First CA (/20) + Second CA (/20) + Exam (/60) = Total /100 per subject. General average = Sum of totals / (number of subjects × 100).',
  ],
  'SECONDAIRE:FR': <String>[
    '((INT1 + INT2) / 2 + DS1 + DS2) / 3',
    'SUM(moyenne_matière × coefficient) / SUM(coefficients)',
    'Secondaire FR : Moy. interros = (INT1 + INT2) / 2, note = (Moy_interros + DS1 + DS2) / 3. Avec coef : note × coef. Moy. générale = somme pondérée / somme coef.',
  ],
  'SECONDAIRE:EN': <String>[
    'FIRST_CA + SECOND_CA + EXAM',
    'SUM(total_matière) / (COUNT(matières) × 100)',
    'Secondary EN : First CA (/20) + Second CA (/20) + Exam (/60) = Total /100 per subject. General average = Sum of totals / (number of subjects × 100).',
  ],
};

const List<_MentionRule> _kDefaultMentionsFr = <_MentionRule>[
  _MentionRule(id: '1', minScore: 16, maxScore: 20, label: 'Très Bien', color: 'emerald', appreciation: 'Félicitations du jury'),
  _MentionRule(id: '2', minScore: 14, maxScore: 15.99, label: 'Bien', color: 'blue', appreciation: 'Encouragements'),
  _MentionRule(id: '3', minScore: 12, maxScore: 13.99, label: 'Assez Bien', color: 'cyan', appreciation: "Tableau d'honneur"),
  _MentionRule(id: '4', minScore: 10, maxScore: 11.99, label: 'Passable', color: 'amber', appreciation: ''),
  _MentionRule(id: '5', minScore: 0, maxScore: 9.99, label: 'Insuffisant', color: 'rose', appreciation: 'Avertissement'),
];

const List<_MentionRule> _kDefaultMentionsEn = <_MentionRule>[
  _MentionRule(id: '1', minScore: 90, maxScore: 100, label: 'Outstanding', color: 'emerald', appreciation: 'Excellent academic performance. Commendable effort and discipline.'),
  _MentionRule(id: '2', minScore: 80, maxScore: 89.99, label: 'Very Good', color: 'blue', appreciation: 'Very good results. Consistent effort is encouraged.'),
  _MentionRule(id: '3', minScore: 70, maxScore: 79.99, label: 'Good', color: 'cyan', appreciation: 'Good performance. Greater concentration will lead to better outcomes.'),
  _MentionRule(id: '4', minScore: 60, maxScore: 69.99, label: 'Fair', color: 'amber', appreciation: 'Fair results. Student is advised to work harder.'),
  _MentionRule(id: '5', minScore: 50, maxScore: 59.99, label: 'Pass', color: 'orange', appreciation: 'Results are just satisfactory. Stronger effort is necessary.'),
  _MentionRule(id: '6', minScore: 40, maxScore: 49.99, label: 'Weak', color: 'rose', appreciation: 'Performance below expectation. Immediate improvement is required.'),
  _MentionRule(id: '7', minScore: 0, maxScore: 39.99, label: 'Very Weak', color: 'red', appreciation: 'Very poor performance. Urgent remedial measures are required.'),
];

const List<_DistinctionRule> _kDefaultDistinctions = <_DistinctionRule>[
  _DistinctionRule(label: "Tableau d'honneur + Félicitations", minScore: 16, maxScore: 20, type: 'DISTINCTION'),
  _DistinctionRule(label: "Tableau d'honneur + Encouragements", minScore: 14, maxScore: 15.99, type: 'DISTINCTION'),
  _DistinctionRule(label: "Tableau d'honneur", minScore: 12, maxScore: 13.99, type: 'DISTINCTION'),
  _DistinctionRule(label: 'Avertissement travail', minScore: 8, maxScore: 9.99, type: 'SANCTION'),
  _DistinctionRule(label: 'Blâme travail', minScore: 0, maxScore: 7.99, type: 'SANCTION'),
];

/// Couleur de pastille pour une mention (mapping tailwind → Flutter).
Color _mentionColor(String name) {
  switch (name) {
    case 'emerald':
      return const Color(0xFF10B981);
    case 'blue':
      return const Color(0xFF3B82F6);
    case 'cyan':
      return const Color(0xFF06B6D4);
    case 'amber':
      return const Color(0xFFF59E0B);
    case 'orange':
      return const Color(0xFFF97316);
    case 'rose':
      return const Color(0xFFF43F5E);
    case 'red':
      return const Color(0xFFDC2626);
    default:
      return const Color(0xFF64748B);
  }
}

// ═══════════════════════════════════════════════════════════════════════════

class ExamsSettingsTab extends ConsumerStatefulWidget {
  const ExamsSettingsTab({super.key});

  @override
  ConsumerState<ExamsSettingsTab> createState() => _ExamsSettingsTabState();
}

class _ExamsSettingsTabState extends ConsumerState<ExamsSettingsTab> {
  static const String _kSharePrefKey = 'exams_settings_share_nursery_primary';

  ExamsRepository? _repo;

  // ── Niveaux scolaires (sélecteur de portée) ──
  List<({String id, String code, String label})> _levels =
      const <({String id, String code, String label})>[];
  String _levelCode = ''; // code affiché (MATERNELLE, PRIMAIRE, SECONDAIRE…)

  // ── État de chargement / sauvegarde ──
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _settingsId;
  String _status = 'DRAFT';
  String? _siblingSettingsId;

  // ── Sous-onglet actif ──
  String _subTab = 'calculation';

  // ── Partage Nursery ↔ Primary (feature web, préférence persistée) ──
  bool _shareEnLevels = true;

  // ── Form state — Règles de calcul ──
  List<_AssessmentType> _types = <_AssessmentType>[];
  final TextEditingController _subjectFormula = TextEditingController();
  final TextEditingController _generalFormula = TextEditingController();
  final TextEditingController _formulaDescription = TextEditingController();
  String _absencePolicy = 'EXCLUDE'; // ZERO | EXCLUDE | NOT_CLASSIFIED
  num _roundingDecimals = 2;
  String _roundingMode = 'HALF_UP'; // HALF_UP | FLOOR | CEIL

  // ── Form state — Barèmes & Mentions ──
  num _scoreMin = 0;
  num _scoreMax = 20;
  num _passScore = 10;
  num _qualitativeThreshold = 6;
  List<(String code, TextEditingController label)> _qualitative =
      <(String, TextEditingController)>[];
  List<_MentionRule> _mentions = <_MentionRule>[];

  // ── Form state — Règles de classement ──
  String _rankingScope = 'CLASS'; // CLASS | LEVEL | SCHOOL
  String _tieMode = 'DENSE_RANK'; // DENSE_RANK | COMPETITION_RANK | UNIQUE
  bool _excludeAbsentees = true;
  bool _showRankOnBulletin = true;
  bool _showClassAverage = true;
  bool _showHighestAverage = false;
  bool _showLowestAverage = false;

  // ── Form state — Options du Bulletin ──
  bool _showStudentAverage = true;
  bool _showMention = true;
  bool _showAbsences = true;
  bool _showTeacherAppreciations = true;
  bool _showDirectorSignature = true;
  bool _showSchoolStamp = true;
  bool _showSchoolLogo = true;
  bool _showCoefficients = true;
  bool _showQRCode = true;

  // ── Form state — Distinctions & Sanctions (Secondaire) ──
  List<_DistinctionRule> _distinctions = <_DistinctionRule>[];

  bool get _isSecondaire => _baseLevelCode == 'SECONDAIRE';
  bool get _isMaternelleFr => _baseLevelCode == 'MATERNELLE' && _language == 'FR';

  /// Piste linguistique DÉDUITE du niveau (web V10) : Nursery/Primary → EN.
  String get _language =>
      _levelCode == 'NURSERY' || _levelCode == 'PRIMARY' ? 'EN' : 'FR';

  /// Niveau de BASE pour les défauts : les miroirs EN partagent les défauts
  /// de leur jumeau FR (NURSERY→MATERNELLE, PRIMARY→PRIMAIRE).
  String get _baseLevelCode {
    if (_levelCode == 'NURSERY') return 'MATERNELLE';
    if (_levelCode == 'PRIMARY') return 'PRIMAIRE';
    if (_levelCode.isEmpty) return 'PRIMAIRE';
    return _levelCode;
  }

  /// Niveau jumeau anglophone (partage du paramétrage).
  String? get _siblingLevelCode {
    if (_language != 'EN') return null;
    if (_levelCode == 'NURSERY') return 'PRIMARY';
    if (_levelCode == 'PRIMARY') return 'NURSERY';
    return null;
  }

  bool get _canShareEnLevels => _siblingLevelCode != null;

  @override
  void initState() {
    super.initState();
    _restoreSharePref();
    _load();
  }

  @override
  void dispose() {
    _subjectFormula.dispose();
    _generalFormula.dispose();
    _formulaDescription.dispose();
    for (final (String _, TextEditingController c) in _qualitative) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _restoreSharePref() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final bool? stored = prefs.getBool(_kSharePrefKey);
      if (stored != null && mounted) setState(() => _shareEnLevels = stored);
    } catch (_) {
      // Préférence inaccessible → valeur par défaut (activé, comme le web).
    }
  }

  Future<void> _setSharePref(bool value) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kSharePrefKey, value);
    } catch (_) {}
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Chargement
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final ExamsRepository repo = _repo!;

      // Niveaux scolaires actifs (sélecteur de portée).
      final List<Map<String, dynamic>> levelRows = await repo.schoolLevels();
      final List<({String id, String code, String label})> levels =
          <({String id, String code, String label})>[];
      for (final Map<String, dynamic> l in levelRows) {
        final String code =
            '${l['code'] ?? l['levelCode'] ?? ''}'.toUpperCase().trim();
        final String id = '${l['id'] ?? ''}';
        if (code.isEmpty || id.isEmpty) continue;
        levels.add((
          id: id,
          code: code,
          label: '${l['name'] ?? l['label'] ?? code}',
        ));
      }

      // Premier niveau par défaut (ordre pédagogique : Maternelle → Secondaire).
      String levelCode = '';
      if (_levelCode.isNotEmpty && levels.any((l) => l.code == _levelCode)) {
        levelCode = _levelCode;
      } else if (levels.isNotEmpty) {
        levelCode = levels.first.code;
      }

      if (!mounted) return;
      setState(() {
        _levels = levels;
        _levelCode = levelCode;
      });

      if (levelCode.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucun niveau scolaire configuré — ajoutez la structure de l\u2019école dans Paramètres → Structure.';
        });
        return;
      }

      await _loadSettings(year);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _loadSettings([String? yearOverride]) async {
    final String? year = yearOverride ?? examsAcademicYearId(ref);
    if (year == null || year.isEmpty || _repo == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ExamsRepository repo = _repo!;
      final List<Map<String, dynamic>> all = await repo.settingsList(year);

      // Filtrer par scope exact (levelCode + language), comme le web.
      Map<String, dynamic>? active;
      for (final Map<String, dynamic> s in all) {
        final String lc = '${s['levelCode'] ?? ''}'.toUpperCase().trim();
        final String lg = '${s['language'] ?? ''}'.toUpperCase().trim();
        if (lc == _levelCode && lg == _language) {
          active ??= (s['status'] == 'ACTIVE') ? s : active;
          active ??= s;
        }
      }

      // Mémoriser le paramétrage du jumeau (Nursery↔Primary) pour le miroir.
      String? siblingId;
      final String? sibling = _siblingLevelCode;
      if (sibling != null) {
        for (final Map<String, dynamic> s in all) {
          final String lc = '${s['levelCode'] ?? ''}'.toUpperCase().trim();
          final String lg = '${s['language'] ?? ''}'.toUpperCase().trim();
          if (lc == sibling && lg == _language) {
            if (s['status'] == 'ACTIVE') {
              siblingId = '${s['id'] ?? ''}';
              break;
            }
            siblingId ??= '${s['id'] ?? ''}';
          }
        }
      }

      // Si aucun paramétrage pour CE niveau mais partage activé et une fiche
      // existe pour le jumeau → la charger comme point de départ (web ⭐).
      Map<String, dynamic>? effective = active;
      if (effective == null && _shareEnLevels && sibling != null) {
        for (final Map<String, dynamic> s in all) {
          final String lc = '${s['levelCode'] ?? ''}'.toUpperCase().trim();
          final String lg = '${s['language'] ?? ''}'.toUpperCase().trim();
          if (lc == sibling && lg == _language) {
            effective ??= s;
            if (s['status'] == 'ACTIVE') {
              effective = s;
              break;
            }
          }
        }
      }

      if (!mounted) return;
      if (effective != null) {
        // settingsId : seulement si la fiche appartient à CE niveau.
        setState(() {
          _settingsId = active != null ? '${active['id'] ?? ''}' : null;
          _status = '${effective!['status'] ?? 'DRAFT'}';
          _siblingSettingsId = (siblingId != null && siblingId.isNotEmpty) ? siblingId : null;
          _applyConfig(effective!['config'] is Map<String, dynamic>
              ? effective['config'] as Map<String, dynamic>
              : const <String, dynamic>{});
          _loading = false;
        });
      } else {
        // Pas de config existante → valeurs par défaut selon niveau + piste.
        setState(() {
          _settingsId = null;
          _status = 'DRAFT';
          _siblingSettingsId = (siblingId != null && siblingId.isNotEmpty) ? siblingId : null;
          _applyDefaults();
          _loading = false;
        });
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

  void _applyConfig(Map<String, dynamic> cfg) {
    // Types d'évaluation.
    final List<Map<String, dynamic>> typeRows = <Map<String, dynamic>>[];
    if (cfg['assessmentTypes'] is List) {
      for (final dynamic t in cfg['assessmentTypes'] as List) {
        if (t is Map<String, dynamic>) typeRows.add(t);
      }
    }
    _types = typeRows.map(_AssessmentType.fromJson).toList();

    // Formules.
    final Map<String, dynamic> rules = cfg['calculationRules'] is Map<String, dynamic>
        ? cfg['calculationRules'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> subj = rules['subjectAverage'] is Map<String, dynamic>
        ? rules['subjectAverage'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> gen = rules['generalAverage'] is Map<String, dynamic>
        ? rules['generalAverage'] as Map<String, dynamic>
        : const <String, dynamic>{};
    _subjectFormula.text = '${subj['expression'] ?? ''}';
    _generalFormula.text = '${gen['expression'] ?? ''}';

    _absencePolicy = '${cfg['absencePolicy'] ?? 'EXCLUDE'}';
    _roundingDecimals = cfg['roundingDecimals'] is num ? cfg['roundingDecimals'] as num : 2;
    _roundingMode = '${cfg['roundingMode'] ?? 'HALF_UP'}';

    _scoreMin = cfg['scoreMin'] is num ? cfg['scoreMin'] as num : 0;
    _scoreMax = cfg['scoreMax'] is num ? cfg['scoreMax'] as num : (_language == 'EN' ? 100 : 20);
    _passScore = cfg['passScore'] is num ? cfg['passScore'] as num : (_language == 'EN' ? 50 : 10);
    _qualitativeThreshold =
        cfg['qualitativeThreshold'] is num ? cfg['qualitativeThreshold'] as num : 6;

    // Annotations qualitatives (libellés modifiables, valeurs fixes).
    for (final (String _, TextEditingController c) in _qualitative) {
      c.dispose();
    }
    _qualitative = <(String, TextEditingController)>[];
    if (cfg['qualitativeItems'] is List) {
      for (final dynamic item in cfg['qualitativeItems'] as List) {
        if (item is Map<String, dynamic>) {
          _qualitative.add((
            '${item['code'] ?? ''}',
            TextEditingController(text: '${item['label'] ?? ''}'),
          ));
        }
      }
    }

    // Mentions.
    final List<Map<String, dynamic>> mentionRows = <Map<String, dynamic>>[];
    if (cfg['mentions'] is List) {
      for (final dynamic m in cfg['mentions'] as List) {
        if (m is Map<String, dynamic>) mentionRows.add(m);
      }
    }
    _mentions = mentionRows.map(_MentionRule.fromJson).toList();

    // Distinctions (Secondaire).
    final List<Map<String, dynamic>> distRows = <Map<String, dynamic>>[];
    if (cfg['distinctions'] is List) {
      for (final dynamic d in cfg['distinctions'] as List) {
        if (d is Map<String, dynamic>) distRows.add(d);
      }
    }
    _distinctions = distRows.map(_DistinctionRule.fromJson).toList();

    // Classement.
    _rankingScope = '${cfg['rankingScope'] ?? 'CLASS'}';
    _tieMode = '${cfg['tieMode'] ?? 'DENSE_RANK'}';
    _excludeAbsentees = cfg['excludeAbsentees'] != false;

    // Options bulletin.
    final Map<String, dynamic> bo = cfg['bulletinOptions'] is Map<String, dynamic>
        ? cfg['bulletinOptions'] as Map<String, dynamic>
        : const <String, dynamic>{};
    _showStudentAverage = bo['showStudentAverage'] != false;
    _showClassAverage = bo['showClassAverage'] != false;
    _showMention = bo['showMention'] != false;
    _showRankOnBulletin = bo['showRank'] != false;
    _showAbsences = bo['showAbsences'] != false;
    _showTeacherAppreciations = bo['showTeacherAppreciations'] != false;
    _showDirectorSignature = bo['showDirectorSignature'] != false;
    _showSchoolStamp = bo['showSchoolStamp'] != false;
    _showSchoolLogo = bo['showSchoolLogo'] != false;
    _showCoefficients = bo['showCoefficients'] != false;
    _showQRCode = bo['showQRCode'] != false;
    _showHighestAverage = bo['showHighestAverage'] == true;
    _showLowestAverage = bo['showLowestAverage'] == true;
  }

  void _applyDefaults() {
    // Types par défaut niveau × piste.
    final String key = '$_baseLevelCode:$_language';
    if (_baseLevelCode == 'MATERNELLE' && _language == 'FR') {
      _types = _kDefaultTypesMaternelleFr
          .map((_AssessmentType t) => _AssessmentType(
                code: t.code,
                label: t.label,
                required: t.required,
                includedInAverage: t.includedInAverage,
                visibleOnReportCard: t.visibleOnReportCard,
                maxScore: t.maxScore,
              ))
          .toList();
    } else if (_language == 'EN') {
      _types = _kDefaultTypesEn
          .map((t) => _AssessmentType(
                code: t.code,
                label: t.label,
                required: t.required,
                includedInAverage: t.includedInAverage,
                visibleOnReportCard: t.visibleOnReportCard,
                maxScore: t.maxScore,
              ))
          .toList();
    } else if (_baseLevelCode == 'SECONDAIRE') {
      _types = _kDefaultTypesSecondaireFr
          .map((t) => _AssessmentType(
                code: t.code,
                label: t.label,
                required: t.required,
                includedInAverage: t.includedInAverage,
                visibleOnReportCard: t.visibleOnReportCard,
                maxScore: t.maxScore,
              ))
          .toList();
    } else {
      _types = _kDefaultTypesMaternelleFr
          .map((t) => _AssessmentType(
                code: t.code,
                label: t.label,
                required: t.required,
                includedInAverage: t.includedInAverage,
                visibleOnReportCard: t.visibleOnReportCard,
                maxScore: t.maxScore,
              ))
          .toList();
    }

    // Formules par défaut.
    final List<String> f = _kDefaultFormulas[key] ??
        _kDefaultFormulas['PRIMAIRE:FR'] ??
        const <String>[];
    _subjectFormula.text = f.isNotEmpty ? f[0] : '';
    _generalFormula.text = f.length > 1 ? f[1] : '';
    _formulaDescription.text = f.length > 2 ? f[2] : '';

    // Barème : piste EN → /100, FR → /20 (comme le web).
    _scoreMin = 0;
    if (_language == 'EN') {
      _scoreMax = 100;
      _passScore = 50;
      _mentions = _kDefaultMentionsEn
          .map((m) => _MentionRule(
                id: m.id,
                minScore: m.minScore,
                maxScore: m.maxScore,
                label: m.label,
                color: m.color,
                appreciation: m.appreciation,
              ))
          .toList();
    } else {
      _scoreMax = 20;
      _passScore = 10;
      _mentions = _kDefaultMentionsFr
          .map((m) => _MentionRule(
                id: m.id,
                minScore: m.minScore,
                maxScore: m.maxScore,
                label: m.label,
                color: m.color,
                appreciation: m.appreciation,
              ))
          .toList();
    }
    _qualitativeThreshold = 6;

    for (final (String _, TextEditingController c) in _qualitative) {
      c.dispose();
    }
    _qualitative = <(String, TextEditingController)>[
      ('TS', TextEditingController(text: 'Très Satisfaisant')),
      ('S', TextEditingController(text: 'Satisfaisant')),
      ('PS', TextEditingController(text: 'Peu Satisfaisant')),
    ];

    _distinctions = _kDefaultDistinctions
        .map((d) => _DistinctionRule(
              label: d.label,
              minScore: d.minScore,
              maxScore: d.maxScore,
              type: d.type,
            ))
        .toList();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sauvegarde / activation / actions
  // ─────────────────────────────────────────────────────────────────────────

  Map<String, dynamic> _buildPayload(String year) {
    final String levelLabel = switch (_levelCode) {
      'MATERNELLE' => 'Maternelle',
      'PRIMAIRE' => 'Primaire',
      'NURSERY' => 'Nursery',
      'PRIMARY' => 'Primary',
      'SECONDAIRE' => 'Secondaire',
      _ => _levelCode,
    };
    final String langLabel = ' $_language';

    final Map<String, dynamic> config = <String, dynamic>{
      'assessmentTypes': _types.map((t) => t.toJson()).toList(),
      'calculationRules': <String, dynamic>{
        'subjectAverage': <String, dynamic>{
          'expression': _subjectFormula.text,
          'type': 'FORMULA',
        },
        'generalAverage': <String, dynamic>{
          'expression': _generalFormula.text,
          'type': _isSecondaire ? 'WEIGHTED_SUM' : 'SIMPLE_AVERAGE',
        },
      },
      'absencePolicy': _absencePolicy,
      'roundingDecimals': _roundingDecimals,
      'roundingMode': _roundingMode,
      'scoreMin': _scoreMin,
      'scoreMax': _scoreMax,
      'passScore': _passScore,
      'qualitativeThreshold': _qualitativeThreshold,
      'qualitativeItems': _qualitative
          .map(((String code, TextEditingController label) e) => <String, dynamic>{
                'code': e.$1,
                'label': e.$2.text,
                'value': e.$1 == 'TS' ? 3 : (e.$1 == 'S' ? 2 : 1),
              })
          .toList(),
      'mentions': _mentions.map((m) => m.toJson()).toList(),
      if (_isSecondaire)
        'distinctions': _distinctions.map((d) => d.toJson()).toList(),
      'rankingScope': _rankingScope,
      'tieMode': _tieMode,
      'excludeAbsentees': _excludeAbsentees,
      'bulletinOptions': <String, dynamic>{
        'showStudentAverage': _showStudentAverage,
        'showClassAverage': _showClassAverage,
        'showMention': _showMention,
        'showRank': _showRankOnBulletin,
        'showAbsences': _showAbsences,
        'showTeacherAppreciations': _showTeacherAppreciations,
        'showDirectorSignature': _showDirectorSignature,
        'showSchoolStamp': _showSchoolStamp,
        'showSchoolLogo': _showSchoolLogo,
        'showCoefficients': _showCoefficients,
        'showQRCode': _showQRCode,
        'showHighestAverage': _showHighestAverage,
        'showLowestAverage': _showLowestAverage,
      },
    };

    return <String, dynamic>{
      'name': 'Paramétrage $levelLabel$langLabel',
      'countryCode': 'BJ',
      'levelCode': _levelCode,
      'language': _language,
      'schoolYearId': year,
      'config': config,
    };
  }

  Future<void> _save() async {
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty || _repo == null || _levelCode.isEmpty) return;
    setState(() => _saving = true);
    try {
      final Map<String, dynamic> payload = _buildPayload(year);
      final ExamsRepository repo = _repo!;
      String? newId = _settingsId;
      if (newId != null && newId.isNotEmpty) {
        final Map<String, dynamic>? updated = await repo.settingsUpdate(newId, payload);
        if (updated?['id'] != null) newId = '${updated!['id']}';
      } else {
        final Map<String, dynamic>? created = await repo.settingsCreate(payload);
        if (created?['id'] != null) newId = '${created!['id']}';
      }

      // ⭐ Auto-activation après sauvegarde (comportement web — les settings
      // doivent être ACTIVE pour que les bulletins résolvent les distinctions).
      bool activated = false;
      if (newId != null && newId.isNotEmpty) {
        activated = await repo.settingsActivate(newId);
      }

      // ⭐ Miroir Nursery ↔ Primary quand le partage est activé.
      String? mirrorError;
      final String? sibling = _siblingLevelCode;
      if (_canShareEnLevels && _shareEnLevels && sibling != null) {
        final Map<String, dynamic> mirrorPayload =
            Map<String, dynamic>.from(payload);
        mirrorPayload['name'] = 'Paramétrage ${sibling == 'NURSERY' ? 'Nursery' : 'Primary'} $_language';
        mirrorPayload['levelCode'] = sibling;
        bool mirrored = false;
        if (_siblingSettingsId != null && _siblingSettingsId!.isNotEmpty) {
          mirrored = (await repo.settingsUpdate(_siblingSettingsId!, mirrorPayload)) != null;
        }
        if (!mirrored) {
          final Map<String, dynamic>? created = await repo.settingsCreate(mirrorPayload);
          mirrored = created != null;
          if (created?['id'] != null && mounted) {
            _siblingSettingsId = '${created!['id']}';
          }
        }
        if (!mirrored) {
          mirrorError =
              'Paramétrage partagé : le miroir vers ${sibling == 'NURSERY' ? 'Nursery' : 'Primary'} a échoué.';
        }
      }

      if (!mounted) return;
      setState(() {
        _settingsId = (newId != null && newId.isNotEmpty) ? newId : _settingsId;
        if (activated) _status = 'ACTIVE';
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(mirrorError ??
            (_canShareEnLevels && _shareEnLevels && _siblingLevelCode != null
                ? 'Paramètres enregistrés et appliqués à Nursery et Primary'
                : 'Paramètres enregistrés')),
        backgroundColor: mirrorError != null ? HelmPalette.amber : HelmPalette.emeraldDeep,
      ));
      await _loadSettings(year);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur lors de la sauvegarde : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  Future<void> _activate() async {
    if (_repo == null || _settingsId == null || _settingsId!.isEmpty) return;
    setState(() => _saving = true);
    try {
      final bool ok = await _repo!.settingsActivate(_settingsId!);
      // Partage Nursery ↔ Primary : activer AUSSI le jumeau.
      bool mirrored = false;
      if (_canShareEnLevels && _shareEnLevels && _siblingSettingsId != null) {
        mirrored = await _repo!.settingsActivate(_siblingSettingsId!);
      }
      if (!mounted) return;
      setState(() {
        _status = ok ? 'ACTIVE' : _status;
        _saving = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? (mirrored
                ? 'Paramètres activés pour Nursery et Primary'
                : 'Paramètres activés')
            : 'Erreur activation'),
        backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      ));
      await _loadSettings();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur activation : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 56, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 320, radius: 16),
        ],
      );
    }
    if (_error != null && _levels.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (_error != null) ...<Widget>[
                        _NoticeBox(text: _error!, tone: _NoticeTone.error),
                        const SizedBox(height: 12),
                      ],
                      _buildLevelScope(),
                      const SizedBox(height: 10),
                      _buildTopActions(),
                      const SizedBox(height: 12),
                      if (_canShareEnLevels) ...<Widget>[
                        _buildShareBanner(),
                        const SizedBox(height: 12),
                      ],
                      _buildSubTabs(),
                      const SizedBox(height: 12),
                      _buildSubTabContent(),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Sélecteur de niveau (portée tenant × année × niveau) ──
  Widget _buildLevelScope() {
    final String langLabel = _language == 'EN' ? 'EN' : 'FR';
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: 'Portée du paramétrage'),
          Text(
            'Scope strict : tenant × année × niveau scolaire — la piste '
            'linguistique est déduite du niveau ($langLabel).',
            style: const TextStyle(
                fontSize: 11, color: HelmPalette.graphite500, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final ({String id, String code, String label}) l in _levels)
                _LevelChip(
                  label: l.label,
                  lang: (l.code == 'NURSERY' || l.code == 'PRIMARY') ? 'EN' : 'FR',
                  active: l.code == _levelCode,
                  onTap: () async {
                    setState(() => _levelCode = l.code);
                    await _loadSettings();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Barre d'actions (badges + Actualiser / Sauvegarder / Activer) ──
  Widget _buildTopActions() {
    final String levelLabel = _levels
            .where((l) => l.code == _levelCode)
            .map((l) => l.label)
            .firstOrNull ??
        _levelCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Text(
                '$levelLabel · $_language',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy700,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _status == 'ACTIVE'
                    ? const Color(0xFFDCFCE7)
                    : _status == 'LOCKED'
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                _status == 'ACTIVE'
                    ? 'Active'
                    : _status == 'LOCKED'
                        ? 'Verrouillée'
                        : 'Brouillon',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: _status == 'ACTIVE'
                      ? const Color(0xFF166534)
                      : _status == 'LOCKED'
                          ? const Color(0xFF92400E)
                          : const Color(0xFF475569),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saving ? null : () => _loadSettings(),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Actualiser',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: HelmPalette.navySite,
                ),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.save_outlined, size: 16),
                label: const Text('Sauvegarder',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: (_settingsId == null ||
                          _status == 'ACTIVE' ||
                          _saving)
                      ? HelmPalette.graphite500
                      : HelmPalette.emeraldDeep,
                ),
                onPressed:
                    (_settingsId == null || _status == 'ACTIVE' || _saving)
                        ? null
                        : _activate,
                icon: const Icon(Icons.bolt, size: 16),
                label: const Text('Activer',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── Bannière de partage Nursery ↔ Primary ──
  Widget _buildShareBanner() {
    final String siblingLabel =
        _siblingLevelCode == 'NURSERY' ? 'Nursery' : 'Primary';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC7D2FE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.settings_suggest_outlined,
              size: 18, color: Color(0xFF4F46E5)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Partager le paramétrage entre Nursery et Primary',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF312E81),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Activé, la sauvegarde applique automatiquement la même '
                  'configuration au niveau anglophone jumeau ($siblingLabel).',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: Color(0xFF4338CA),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: _shareEnLevels,
            activeColor: const Color(0xFF4F46E5),
            onChanged: (bool v) {
              setState(() => _shareEnLevels = v);
              _setSharePref(v);
            },
          ),
        ],
      ),
    );
  }

  // ── Barre des 5 sous-onglets ──
  List<({String id, String label, IconData icon})> get _subTabs =>
      <({String id, String label, IconData icon})>[
        (id: 'calculation', label: 'Règles de calcul', icon: Icons.calculate_outlined),
        (id: 'mentions', label: 'Barèmes & Mentions', icon: Icons.military_tech_outlined),
        (id: 'ranking', label: 'Règles de classement', icon: Icons.emoji_events_outlined),
        (id: 'bulletin', label: 'Options du Bulletin', icon: Icons.description_outlined),
        if (_isSecondaire)
          (id: 'distinctions', label: 'Distinctions & Sanctions', icon: Icons.gavel_outlined),
      ];

  Widget _buildSubTabs() {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _subTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String label, IconData icon}) tab = _subTabs[i];
          final bool isActive = tab.id == _subTab;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: () => setState(() => _subTab = tab.id),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(tab.icon,
                        size: 13,
                        color: isActive ? Colors.white : HelmPalette.graphite500),
                    const SizedBox(width: 5),
                    Text(
                      tab.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                        color: isActive ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSubTabContent() {
    switch (_subTab) {
      case 'calculation':
        return _tabCalculation();
      case 'mentions':
        return _tabMentions();
      case 'ranking':
        return _tabRanking();
      case 'bulletin':
        return _tabBulletin();
      case 'distinctions':
        return _tabDistinctions();
      default:
        return _tabCalculation();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 1 — Règles de calcul
  // ═════════════════════════════════════════════════════════════════════════

  Widget _tabCalculation() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Système de calcul'),
              Text(
                'Configurez les règles de calcul ci-dessous.',
                style: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 12),
              // ── Types d'évaluation ──
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Types d\u2019évaluation',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _types.add(_AssessmentType(
                          code: '',
                          label: '',
                          required: true,
                          includedInAverage: true,
                          visibleOnReportCard: true,
                          maxScore: 20,
                        ));
                      });
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Ajouter',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              if (_types.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: Text(
                      'Aucun type d\u2019évaluation. Cliquez sur « Ajouter ».',
                      style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
                    ),
                  ),
                )
              else
                ..._typeRows(),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _applyDefaults();
                      _formulaDescription.text = (_kDefaultFormulas[
                                  '$_baseLevelCode:$_language'] ??
                              _kDefaultFormulas['PRIMAIRE:FR'] ??
                              const <String>[])[2]
                          .trim();
                    });
                  },
                  icon: const Icon(Icons.restart_alt, size: 15),
                  label: Text(
                    'Réinitialiser aux valeurs par défaut ($_baseLevelCode · $_language)',
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Formules de calcul'),
              _LabeledField(
                label: 'Formule moyenne par matière',
                child: TextFormField(
                  controller: _subjectFormula,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: const InputDecoration(
                    hintText: 'Ex: (CM + CP) / 2 ou ((INT1 + INT2) / 2 + DS1 + DS2) / 3',
                    hintStyle: TextStyle(fontSize: 11),
                  ),
                ),
              ),
              _LabeledField(
                label: 'Formule moyenne générale',
                child: TextFormField(
                  controller: _generalFormula,
                  maxLines: 2,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: const InputDecoration(
                    hintText: 'Ex: SUM(moyenne_matière) / COUNT(matières) ou SUM(moyenne × coef) / SUM(coef)',
                    hintStyle: TextStyle(fontSize: 11),
                  ),
                ),
              ),
              if (_formulaDescription.text.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _formulaDescription.text,
                    style: const TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.navy800,
                        height: 1.45),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: "Politique d'absence & Arrondi"),
              _LabeledField(
                label: "Politique d'absence",
                child: DropdownButtonFormField<String>(
                  value: _absencePolicy,
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(
                        value: 'EXCLUDE', child: Text('Exclure de la moyenne', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'ZERO', child: Text('Note zéro', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'NOT_CLASSIFIED', child: Text('Non classé', style: TextStyle(fontSize: 12.5))),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _absencePolicy = v ?? 'EXCLUDE'),
                ),
              ),
              _LabeledField(
                label: "Mode d'arrondi",
                child: DropdownButtonFormField<String>(
                  value: _roundingMode,
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(
                        value: 'HALF_UP', child: Text('Demi vers le haut', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'FLOOR', child: Text('Toujours vers le bas', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'CEIL', child: Text('Toujours vers le haut', style: TextStyle(fontSize: 12.5))),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _roundingMode = v ?? 'HALF_UP'),
                ),
              ),
              _LabeledField(
                label: 'Nombre de décimales',
                child: _NumField(
                  value: _roundingDecimals,
                  onChanged: (num v) => _roundingDecimals = v,
                ),
              ),
            ],
          ),
        ),
        if (_isMaternelleFr) ...<Widget>[
          const SizedBox(height: 12),
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Échelle qualitative (Maternelle FR)'),
                const Text(
                  'Valeurs fixes (TS=3, S=2, PS=1) — les libellés sont personnalisables.',
                  style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 8),
                ..._qualitative.asMap().entries.map(
                      (MapEntry<int, (String, TextEditingController)> e) =>
                          Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 44,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                e.value.$1,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  color: HelmPalette.navy700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextFormField(
                                controller: e.value.$2,
                                style: const TextStyle(fontSize: 12.5),
                                decoration:
                                    const InputDecoration(hintText: 'Libellé'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _typeRows() {
    return <Widget>[
      for (int i = 0; i < _types.length; i++) ...<Widget>[
        Container(
          padding: const EdgeInsets.all(10),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: HelmPalette.cloud,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 84,
                    child: TextFormField(
                      initialValue: _types[i].code,
                      maxLength: 10,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      decoration: const InputDecoration(
                        counterText: '',
                        hintText: 'Code',
                      ),
                      onChanged: (String v) => _types[i].code = v,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      initialValue: _types[i].label,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                          hintText: "Nom de l'évaluation"),
                      onChanged: (String v) => _types[i].label = v,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 64,
                    child: _NumField(
                      value: _types[i].maxScore,
                      onChanged: (num v) => _types[i].maxScore = v,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline,
                        size: 18, color: HelmPalette.crimson500),
                    onPressed: () => setState(() => _types.removeAt(i)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _MiniToggle(
                      label: 'Obligatoire',
                      value: _types[i].required,
                      onChanged: (bool v) =>
                          setState(() => _types[i].required = v),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _MiniToggle(
                      label: 'Dans la moyenne',
                      value: _types[i].includedInAverage,
                      onChanged: (bool v) =>
                          setState(() => _types[i].includedInAverage = v),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _MiniToggle(
                      label: 'Sur bulletin',
                      value: _types[i].visibleOnReportCard,
                      onChanged: (bool v) =>
                          setState(() => _types[i].visibleOnReportCard = v),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ];
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 2 — Barèmes & Mentions
  // ═════════════════════════════════════════════════════════════════════════

  Widget _tabMentions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Barème de notation'),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _LabeledField(
                      label: 'Note minimale',
                      child: _NumField(
                        value: _scoreMin,
                        onChanged: (num v) => _scoreMin = v,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LabeledField(
                      label: 'Note maximale',
                      child: _NumField(
                        value: _scoreMax,
                        onChanged: (num v) => _scoreMax = v,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LabeledField(
                      label: 'Seuil de réussite',
                      child: _NumField(
                        value: _passScore,
                        onChanged: (num v) => _passScore = v,
                      ),
                    ),
                  ),
                ],
              ),
              if (_isMaternelleFr) ...<Widget>[
                const SizedBox(height: 8),
                _LabeledField(
                  label: 'Seuil qualitatif (TS + S ≥)',
                  child: _NumField(
                    value: _qualitativeThreshold,
                    onChanged: (num v) => _qualitativeThreshold = v,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: SectionHeader(title: 'Mentions & Appréciations'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _mentions.add(_MentionRule(
                          id: DateTime.now().microsecondsSinceEpoch.toString(),
                          minScore: 0,
                          maxScore: _scoreMax,
                          label: 'Nouvelle mention',
                          color: 'gray',
                          appreciation: '',
                        ));
                      });
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Ajouter',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              if (_mentions.isEmpty)
                const EmptyState(
                    message: 'Aucune mention configurée.', icon: Icons.military_tech_outlined)
              else
                ..._mentionRows(),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _mentionRows() {
    return <Widget>[
      for (int i = 0; i < _mentions.length; i++)
        Container(
          padding: const EdgeInsets.all(10),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: HelmPalette.cloud,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 14,
                    height: 14,
                    margin: const EdgeInsets.only(top: 12),
                    decoration: BoxDecoration(
                      color: _mentionColor(_mentions[i].color),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 62,
                    child: _NumField(
                      value: _mentions[i].minScore,
                      onChanged: (num v) => _mentions[i].minScore = v,
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 62,
                    child: _NumField(
                      value: _mentions[i].maxScore,
                      onChanged: (num v) => _mentions[i].maxScore = v,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextFormField(
                      initialValue: _mentions[i].label,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                      decoration:
                          const InputDecoration(hintText: 'Mention'),
                      onChanged: (String v) => _mentions[i].label = v,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline,
                        size: 18, color: HelmPalette.crimson500),
                    onPressed: () => setState(() => _mentions.removeAt(i)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TextFormField(
                initialValue: _mentions[i].appreciation,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  hintText: 'Appréciation (optionnel)',
                  isDense: true,
                ),
                onChanged: (String v) => _mentions[i].appreciation = v,
              ),
            ],
          ),
        ),
    ];
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 3 — Règles de classement
  // ═════════════════════════════════════════════════════════════════════════

  Widget _tabRanking() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Configuration du classement'),
              _LabeledField(
                label: 'Portée du classement',
                child: DropdownButtonFormField<String>(
                  value: _rankingScope,
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(
                        value: 'CLASS', child: Text('Par classe', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'LEVEL', child: Text('Par niveau scolaire', style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'SCHOOL', child: Text('Toute l\u2019école', style: TextStyle(fontSize: 12.5))),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _rankingScope = v ?? 'CLASS'),
                ),
              ),
              _LabeledField(
                label: 'Gestion des ex aequo',
                child: DropdownButtonFormField<String>(
                  value: _tieMode,
                  items: const <DropdownMenuItem<String>>[
                    DropdownMenuItem<String>(
                        value: 'DENSE_RANK',
                        child: Text(
                            'Sans saut — 1er, 2e, 2e, 3e (ex aequo conservés)',
                            style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'COMPETITION_RANK',
                        child: Text(
                            'Avec saut — 1er, 2e, 2e ex, 4e (ex aequo avec saut)',
                            style: TextStyle(fontSize: 12.5))),
                    DropdownMenuItem<String>(
                        value: 'UNIQUE',
                        child: Text(
                            "Départage — pas d'ex aequo (chaque élève a un rang unique)",
                            style: TextStyle(fontSize: 12.5))),
                  ],
                  onChanged: (String? v) =>
                      setState(() => _tieMode = v ?? 'DENSE_RANK'),
                ),
              ),
              const SizedBox(height: 4),
              _ToggleRow(
                label: 'Exclure les absents du classement',
                value: _excludeAbsentees,
                onChanged: (bool v) => setState(() => _excludeAbsentees = v),
              ),
              _ToggleRow(
                label: 'Afficher le rang sur le bulletin',
                value: _showRankOnBulletin,
                onChanged: (bool v) => setState(() => _showRankOnBulletin = v),
              ),
              _ToggleRow(
                label: 'Afficher la moyenne de classe sur le bulletin',
                value: _showClassAverage,
                onChanged: (bool v) => setState(() => _showClassAverage = v),
              ),
              if (_isSecondaire) ...<Widget>[
                _ToggleRow(
                  label: 'Afficher la plus forte moyenne',
                  value: _showHighestAverage,
                  onChanged: (bool v) => setState(() => _showHighestAverage = v),
                ),
                _ToggleRow(
                  label: 'Afficher la plus faible moyenne',
                  value: _showLowestAverage,
                  onChanged: (bool v) => setState(() => _showLowestAverage = v),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 4 — Options du Bulletin
  // ═════════════════════════════════════════════════════════════════════════

  Widget _tabBulletin() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: "Options d'affichage du bulletin"),
              _ToggleRow(
                label: "Afficher la moyenne de l'élève",
                value: _showStudentAverage,
                onChanged: (bool v) => setState(() => _showStudentAverage = v),
              ),
              _ToggleRow(
                label: 'Afficher la moyenne de la classe',
                value: _showClassAverage,
                onChanged: (bool v) => setState(() => _showClassAverage = v),
              ),
              _ToggleRow(
                label: "Afficher la mention de l'élève",
                value: _showMention,
                onChanged: (bool v) => setState(() => _showMention = v),
              ),
              _ToggleRow(
                label: 'Afficher le rang',
                value: _showRankOnBulletin,
                onChanged: (bool v) => setState(() => _showRankOnBulletin = v),
              ),
              _ToggleRow(
                label: 'Afficher les absences',
                value: _showAbsences,
                onChanged: (bool v) => setState(() => _showAbsences = v),
              ),
              _ToggleRow(
                label: 'Afficher les appréciations des enseignants',
                value: _showTeacherAppreciations,
                onChanged: (bool v) =>
                    setState(() => _showTeacherAppreciations = v),
              ),
              if (_isSecondaire) ...<Widget>[
                _ToggleRow(
                  label: 'Afficher les coefficients',
                  value: _showCoefficients,
                  onChanged: (bool v) => setState(() => _showCoefficients = v),
                ),
                _ToggleRow(
                  label: 'Afficher la plus forte moyenne',
                  value: _showHighestAverage,
                  onChanged: (bool v) => setState(() => _showHighestAverage = v),
                ),
                _ToggleRow(
                  label: 'Afficher la plus faible moyenne',
                  value: _showLowestAverage,
                  onChanged: (bool v) => setState(() => _showLowestAverage = v),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Signatures & Éléments visuels'),
              _ToggleRow(
                label: 'Afficher la signature du directeur',
                value: _showDirectorSignature,
                onChanged: (bool v) => setState(() => _showDirectorSignature = v),
              ),
              _ToggleRow(
                label: "Afficher le cachet de l'établissement",
                value: _showSchoolStamp,
                onChanged: (bool v) => setState(() => _showSchoolStamp = v),
              ),
              _ToggleRow(
                label: "Inclure le logo/photo de l'école",
                value: _showSchoolLogo,
                onChanged: (bool v) => setState(() => _showSchoolLogo = v),
              ),
              _ToggleRow(
                label: 'Inclure le QR code de vérification',
                value: _showQRCode,
                onChanged: (bool v) => setState(() => _showQRCode = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Sous-onglet 5 — Distinctions & Sanctions (Secondaire uniquement)
  // ═════════════════════════════════════════════════════════════════════════

  Widget _tabDistinctions() {
    final List<int> distIdx = <int>[];
    final List<int> sancIdx = <int>[];
    for (int i = 0; i < _distinctions.length; i++) {
      if (_distinctions[i].type == 'DISTINCTION') {
        distIdx.add(i);
      } else {
        sancIdx.add(i);
      }
    }

    Widget row(int i, bool isDistinction) {
      return Container(
        padding: const EdgeInsets.all(10),
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: HelmPalette.cloud,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDistinction
                ? HelmPalette.emerald.withValues(alpha: 0.4)
                : HelmPalette.crimson500.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              isDistinction ? Icons.workspace_premium_outlined : Icons.gavel_outlined,
              size: 16,
              color: isDistinction
                  ? HelmPalette.emeraldDeep
                  : HelmPalette.crimson500,
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 58,
              child: _NumField(
                value: _distinctions[i].minScore,
                onChanged: (num v) => _distinctions[i].minScore = v,
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 58,
              child: _NumField(
                value: _distinctions[i].maxScore,
                onChanged: (num v) => _distinctions[i].maxScore = v,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextFormField(
                initialValue: _distinctions[i].label,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                decoration: const InputDecoration(hintText: 'Libellé'),
                onChanged: (String v) => _distinctions[i].label = v,
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Supprimer',
              icon: const Icon(Icons.delete_outline,
                  size: 18, color: HelmPalette.crimson500),
              onPressed: () => setState(() => _distinctions.removeAt(i)),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: SectionHeader(title: 'Distinctions'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _distinctions.add(_DistinctionRule(
                          label: 'Nouvelle distinction',
                          minScore: 0,
                          maxScore: _scoreMax,
                          type: 'DISTINCTION',
                        ));
                      });
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Ajouter',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const Text(
                'Moyenne ≥ seuil → distinction appliquée au conseil de classe et au bulletin.',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 8),
              if (distIdx.isEmpty)
                const EmptyState(
                    message: 'Aucune distinction configurée.',
                    icon: Icons.workspace_premium_outlined)
              else
                ...distIdx.map((int i) => row(i, true)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: SectionHeader(title: 'Sanctions travail'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _distinctions.add(_DistinctionRule(
                          label: 'Nouvelle sanction',
                          minScore: 0,
                          maxScore: 7.99,
                          type: 'SANCTION',
                        ));
                      });
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Ajouter',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const Text(
                'Moyenne sous le seuil → sanction travail notifiée au conseil de classe.',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 8),
              if (sancIdx.isEmpty)
                const EmptyState(
                    message: 'Aucune sanction configurée.',
                    icon: Icons.gavel_outlined)
              else
                ...sancIdx.map((int i) => row(i, false)),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets locaux — champs compactés, toggles, pastilles.
// ─────────────────────────────────────────────────────────────────────────────

class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.label,
    required this.lang,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String lang;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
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
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: active
                      ? Colors.white.withValues(alpha: 0.2)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  lang,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    color: active ? Colors.white : const HelmPalette.navy700,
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

enum _NoticeTone { error, warning, info }

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({required this.text, this.tone = _NoticeTone.info});

  final String text;
  final _NoticeTone tone;

  @override
  Widget build(BuildContext context) {
    final Color bg = tone == _NoticeTone.error
        ? const Color(0xFFFEF2F2)
        : tone == _NoticeTone.warning
            ? const Color(0xFFFFFBEB)
            : const Color(0xFFEFF6FF);
    final Color fg = tone == _NoticeTone.error
        ? const Color(0xFF991B1B)
        : tone == _NoticeTone.warning
            ? const Color(0xFF92400E)
            : const HelmPalette.navy800;
    final Color border = tone == _NoticeTone.error
        ? const Color(0xFFFECACA)
        : tone == _NoticeTone.warning
            ? const Color(0xFFFDE68A)
            : const Color(0xFFBFDBFE);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            tone == _NoticeTone.error
                ? Icons.error_outline
                : Icons.info_outline,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, color: fg, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 5),
          child,
        ],
      ),
    );
  }
}

/// Champ numérique compact — conserve la saisie tant que l'utilisateur tape
/// (commit au blur complet via onChanged sur valeur parsable).
class _NumField extends StatefulWidget {
  const _NumField({required this.value, required this.onChanged});

  final num value;
  final ValueChanged<num> onChanged;

  @override
  State<_NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<_NumField> {
  late final TextEditingController _ctrl =
      TextEditingController(text: _fmt(widget.value));

  static String _fmt(num v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toString();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      decoration: const InputDecoration(isDense: true),
      onChanged: (String v) {
        final num? parsed = num.tryParse(v.replaceAll(',', '.'));
        if (parsed != null) widget.onChanged(parsed);
      },
    );
  }
}

/// Ligne toggle compacte (label + switch) — aligne les réglages web.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: HelmPalette.graphite700,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Switch(value: value, activeColor: HelmPalette.navySite, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Mini toggle 3 par ligne (types d'évaluation).
class _MiniToggle extends StatelessWidget {
  const _MiniToggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          height: 22,
          width: 34,
          child: FittedBox(
            child: Switch(value: value, activeColor: HelmPalette.navySite, onChanged: onChanged),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite500,
            ),
          ),
        ),
      ],
    );
  }
}

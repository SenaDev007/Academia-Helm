import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Planification annuelle enseignant — réplique de
// `/app/teacher/annual-planning/page.tsx` (LECTURE SEULE) :
//   GET /pedagogy/annual-plans?academicYearId=&classLevel=
//   GET /pedagogy/annual-plans/export-pdf (PDF partagé).
//   • Mode Maternelle : pagination par mois (10 mois), domaines I→V ×
//     sous-domaines × semaines officielles ;
//   • Mode Primaire : mois × 13 matières officielles (CI à CM2).
// ═══════════════════════════════════════════════════════════════════════════

class TeacherPlanningScreen extends ConsumerStatefulWidget {
  const TeacherPlanningScreen({super.key});

  @override
  ConsumerState<TeacherPlanningScreen> createState() =>
      _TeacherPlanningScreenState();
}

class _TeacherPlanningScreenState extends ConsumerState<TeacherPlanningScreen> {

  /// ⭐ piste anglophone — UI EN (mono-piste EN du scope serveur).
  bool get _isEn => ref.watch(helmIsEnglishProvider);

  /// Libellé de niveau EN — miroir web (CI→P1 … CM2→P6, Maternelle→Nursery).
  String _levelLabel(String value, String fr) =>
      _isEn ? enLevelLabel(value) : fr;
  TeacherRepository? _repo;
  bool _loading = true;
  String? _error;
  List<AnnualPlan> _plans = const <AnnualPlan>[];
  // ⭐ FIX « Planification pré-sélectionnée sur Maternelle » (retour
  //    direction 2026-12-12) : le niveau n'est plus codé en dur — il est
  //    déduit des CLASSES ASSIGNÉES de l'enseignant (parité web) au premier
  //    chargement ; 'MATERNELLE_GRANDS' reste le repli sans classes.
  String _selectedClass = 'MATERNELLE_GRANDS';
  bool _levelResolved = false;
  int _matPage = 0;
  bool _exporting = false;

  static const List<({String value, String label})> _classLevels =
      <({String value, String label})>[
    (value: 'MATERNELLE_GRANDS', label: 'Maternelle'),
    (value: 'CI', label: 'CI'),
    (value: 'CP', label: 'CP'),
    (value: 'CE1', label: 'CE1'),
    (value: 'CE2', label: 'CE2'),
    (value: 'CM1', label: 'CM1'),
    (value: 'CM2', label: 'CM2'),
  ];

  /// Colonnes officielles du mode PRIMAIRE (miroir web `PRIMAIRE_COLUMNS`).
  static const List<String> _primarySubjects = <String>[
    'Français', 'Mathématiques', 'EST', 'EPS', 'Morale', 'Civisme',
    'Histoire', 'Géographie', 'Chant', 'Poésie', 'Conte', 'Dessin', 'Couture',
  ];

  static const List<({int trimester, String month})> _primaryRows =
      <({int trimester, String month})>[
    (trimester: 1, month: 'Septembre'), (trimester: 1, month: 'Octobre'),
    (trimester: 1, month: 'Novembre'), (trimester: 1, month: 'Décembre'),
    (trimester: 2, month: 'Janvier'), (trimester: 2, month: 'Février'),
    (trimester: 2, month: 'Mars'),
    (trimester: 3, month: 'Avril'), (trimester: 3, month: 'Mai'),
    (trimester: 3, month: 'Juin'),
  ];

  /// Domaines maternelle (miroir web `MATERNELLE_DOMAINS`).
  static const List<({String domain, List<String> subDomains})> _matDomains =
      <({String domain, List<String> subDomains})>[
    (
      domain: 'I',
      subDomains: <String>[
        'Education pour la santé', 'Passage aux toilettes', 'Lavage des mains', 'Goûters',
      ],
    ),
    (domain: 'II', subDomains: <String>['Expression corporelle']),
    (
      domain: 'III',
      subDomains: <String>[
        'Pré-lecture', 'Pré-écriture', 'Pré-mathématique', 'Observation',
        'Education sensorielle', 'Travaux manuels',
      ],
    ),
    (
      domain: 'IV',
      subDomains: <String>['Expression plastique', 'Expression émotionnelle'],
    ),
    (
      domain: 'V',
      subDomains: <String>[
        'Poésie', 'Chant', 'Contes', 'Comptine', 'Communication orale',
      ],
    ),
  ];

  static const List<({String month, int trimester})> _matMonths =
      <({String month, int trimester})>[
    (month: 'Septembre', trimester: 1), (month: 'Octobre', trimester: 1),
    (month: 'Novembre', trimester: 1), (month: 'Décembre', trimester: 1),
    (month: 'Janvier', trimester: 2), (month: 'Février', trimester: 2),
    (month: 'Mars', trimester: 2), (month: 'Avril', trimester: 3),
    (month: 'Mai', trimester: 3), (month: 'Juin', trimester: 3),
  ];

  static const Map<String, List<String>> _matMonthWeeks =
      <String, List<String>>{
    'Septembre': <String>['3ème semaine', '4ème semaine'],
    'Octobre': <String>[
      '1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine', '5ème semaine',
    ],
    'Novembre': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Décembre': <String>['Congés'],
    'Janvier': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Février': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Mars': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Avril': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Mai': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
    'Juin': <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'],
  };

  static const Map<int, String> _trimesterLabels = <int, String>{
    1: '1er Trim.', 2: '2e Trim.', 3: '3e Trim.',
  };

  bool get _isMaternelle => _selectedClass == 'MATERNELLE_GRANDS';

  String get _selectedLabel => _classLevels
      .firstWhere((({String value, String label}) c) => c.value == _selectedClass)
      .label;

  AnnualPlan? _primaireContent(int trimester, String month, String subjectKey) {
    for (final AnnualPlan p in _plans) {
      if (p.trimester == trimester &&
          p.month == month &&
          (p.domain == subjectKey || p.subDomain == subjectKey)) {
        return p;
      }
    }
    return null;
  }

  AnnualPlan? _maternelleContent(
      String domain, String subDomain, String month, String week) {
    for (final AnnualPlan p in _plans) {
      if (p.domain == domain &&
          p.subDomain == subDomain &&
          p.month == month &&
          p.week == week) {
        return p;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final AuthState auth = ref.read(authControllerProvider);
    // ⭐ Attente de la résolution du contexte global « année scolaire »
    //    (miroir AcademicYearContext web — élimine la course au premier
    //    montage qui laissait l'écran vide).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);

    // ⭐ Niveau par défaut = celui des classes réellement assignées.
    if (!_levelResolved) {
      _levelResolved = true;
      try {
        final UserScope? scope = ref.read(userScopeProvider);
        final UserModel? user = auth.user;
        final String teacherId = user?.teacherId ??
            (scope?.teacherId != null && scope!.teacherId!.isNotEmpty
                ? scope!.teacherId!
                : user?.id) ??
            '';
        if (teacherId.isNotEmpty) {
          final List<TeacherClass> classes = await _repo!.myClasses(
            teacherId: teacherId,
            academicYearId: yearId,
          );
          String? next;
          for (final TeacherClass c in classes) {
            final String level =
                '${c.schoolLevelCode ?? ''} ${c.schoolLevelName ?? ''}'.toUpperCase();
            final RegExpMatch? m =
                RegExp(r'\b(CI|CP|CE1|CE2|CM1|CM2)\b').firstMatch(c.className ?? '');
            final String? officialCode = m?.group(1);
            if (level.contains('MATERN')) {
              next ??= 'MATERNELLE_GRANDS';
            } else if (officialCode != null) {
              next ??= officialCode;
            }
          }
          final String resolved = next ?? _selectedClass;
          if (mounted && resolved != _selectedClass) {
            setState(() => _selectedClass = resolved);
          }
        }
      } catch (_) {
        // Silencieux — repli sur la sélection par défaut.
      }
    }

    try {
      final List<AnnualPlan> plans = await _repo!.annualPlans(
        academicYearId: yearId,
        classLevel: _selectedClass,
      );
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _matPage = 0;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _exportPdf() async {
    final AuthState auth = ref.read(authControllerProvider);
    final String? yearId = academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    if (yearId == null || _exporting) return;
    setState(() => _exporting = true);
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
    final bool ok = await _repo!.shareAnnualPlansPdf(
        academicYearId: yearId, classLevel: _selectedClass);
    if (!mounted) return;
    setState(() => _exporting = false);
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
      content: Text(
        ok ? 'PDF généré — prêt à partager' : 'Erreur génération PDF',
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      backgroundColor: ok ? HelmPalette.navy900 : HelmPalette.crimson600,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final String? year = ref.watch(authControllerProvider).tenant?.academicYearName;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // ── En-tête + sélecteurs ──
              FadeSlideIn(
                child: HelmCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: HelmPalette.emerald.withValues(alpha: 0.10),
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.field),
                            ),
                            child: const Icon(Icons.menu_book_outlined,
                                size: 20, color: HelmPalette.emeraldDeep),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Text(
                                  'Planification pédagogique annuelle',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navy900,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '$_selectedLabel — ${year ?? ''} (lecture seule)',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: HelmPalette.graphite500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _exporting ? null : _exportPdf,
                            tooltip: 'Exporter en PDF',
                            icon: _exporting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.picture_as_pdf_outlined,
                                    size: 20),
                            color: HelmPalette.crimson600,
                          ),
                          IconButton(
                            onPressed: _loading ? null : _load,
                            tooltip: 'Rafraîchir',
                            icon: const Icon(Icons.refresh, size: 20),
                            color: HelmPalette.graphite500,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _classLevels
                              .map((({String value, String label}) c) => Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: _LevelChip(
                                      label: _levelLabel(c.value, c.label),
                                      selected: _selectedClass == c.value,
                                      onTap: () {
                                        setState(() => _selectedClass = c.value);
                                        _load();
                                      },
                                    ),
                                  ))
                              .toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 12),

              if (_error != null) ...<Widget>[
                ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _load),
              ] else if (_loading) ...<Widget>[
                const HelmCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ShimmerBox(width: 180, height: 14),
                      SizedBox(height: 12),
                      ShimmerBox(height: 52, radius: HelmRadius.field),
                      SizedBox(height: 8),
                      ShimmerBox(height: 52, radius: HelmRadius.field),
                      SizedBox(height: 8),
                      ShimmerBox(height: 52, radius: HelmRadius.field),
                    ],
                  ),
                ),
              ] else if (_plans.isEmpty) ...<Widget>[
                HelmCard(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    children: <Widget>[
                      const Icon(Icons.calendar_month_outlined,
                          size: 38, color: HelmPalette.borderInput),
                      const SizedBox(height: 10),
                      Text(
                        'Aucune planification disponible pour $_selectedLabel.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13.5, color: HelmPalette.graphite700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'La direction n\u2019a pas encore initialisé la planification.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12,
                            color: HelmPalette.graphite500.withValues(alpha: 0.85)),
                      ),
                    ],
                  ),
                ),
              ] else if (_isMaternelle) ...<Widget>[
                ..._buildMaternelle(),
              ] else ...<Widget>[
                ..._buildPrimaire(),
              ],

              const SizedBox(height: 12),
              FadeSlideIn(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: HelmPalette.emerald.withValues(alpha: 0.08),
                    border: Border.all(
                        color: HelmPalette.emerald.withValues(alpha: 0.35)),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Text(
                    '📖 Planification officielle : consultez la planification pédagogique '
                    'annuelle de chaque niveau. Pour la Maternelle, naviguez entre les mois '
                    'avec les flèches ← →.',
                    style: TextStyle(
                        fontSize: 11.5, height: 1.45, color: HelmPalette.emeraldDeep),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Mode MATERNELLE — un mois par page (miroir web) ────────────────────────
  List<Widget> _buildMaternelle() {
    final ({String month, int trimester}) monthData =
        _matMonths[_matPage.clamp(0, _matMonths.length - 1)];
    final List<String> weeks =
        _matMonthWeeks[monthData.month] ?? const <String>[];
    final Color triColor = monthData.trimester == 1
        ? HelmPalette.navy700
        : monthData.trimester == 2
            ? HelmPalette.emeraldDeep
            : HelmPalette.amber;

    final List<Widget> out = <Widget>[
      FadeSlideIn(
        child: HelmCard(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: <Widget>[
              IconButton(
                onPressed: _matPage == 0
                    ? null
                    : () => setState(() => _matPage = _matPage - 1),
                icon: const Icon(Icons.chevron_left),
                color: HelmPalette.graphite700,
              ),
              Expanded(
                child: Column(
                  children: <Widget>[
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: triColor,
                        borderRadius: BorderRadius.circular(HelmRadius.pill),
                      ),
                      child: Text(
                        _trimesterLabels[monthData.trimester] ?? '',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${monthData.month} · Page ${_matPage + 1}/${_matMonths.length}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _matPage == _matMonths.length - 1
                    ? null
                    : () => setState(() => _matPage = _matPage + 1),
                icon: const Icon(Icons.chevron_right),
                color: HelmPalette.graphite700,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
    ];

    for (int i = 0; i < _matDomains.length; i++) {
      final ({String domain, List<String> subDomains}) dom = _matDomains[i];
      out.add(FadeSlideIn(
        delay: Duration(milliseconds: i * 40),
        child: HelmCard(
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: triColor,
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      dom.domain,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'Domaine',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ...dom.subDomains.map((String sub) => _MatWeekRow(
                    subDomain: sub,
                    weeks: weeks,
                    month: monthData.month,
                    contentFor: (String week) =>
                        _maternelleContent(dom.domain, sub, monthData.month, week),
                  )),
            ],
          ),
        ),
      ));
    }
    return out;
  }

  // ── Mode PRIMAIRE — 10 mois × 13 matières (miroir web) ─────────────────────
  List<Widget> _buildPrimaire() {
    final List<Widget> out = <Widget>[];
    int previousTrimester = 0;
    for (int i = 0; i < _primaryRows.length; i++) {
      final ({int trimester, String month}) row = _primaryRows[i];
      final bool showTrimester = row.trimester != previousTrimester;
      previousTrimester = row.trimester;
      out.add(FadeSlideIn(
        delay: Duration(milliseconds: (i * 30).clamp(0, 240)),
        child: HelmCard(
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  if (showTrimester) ...<Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: row.trimester == 1
                            ? HelmPalette.navy700
                            : row.trimester == 2
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.amber,
                        borderRadius: BorderRadius.circular(HelmRadius.chip),
                      ),
                      child: Text(
                        _trimesterLabels[row.trimester] ?? '',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    row.month,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ..._primarySubjects.map((String subject) {
                final AnnualPlan? plan =
                    _primaireContent(row.trimester, row.month, subject);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 108,
                        child: Text(
                          subject,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: plan == null
                                ? HelmPalette.cloud
                                : (plan.isCustom
                                    ? HelmPalette.gold500.withValues(alpha: 0.10)
                                    : HelmPalette.mist),
                            borderRadius:
                                BorderRadius.circular(HelmRadius.chip),
                          ),
                          child: Text(
                            plan == null ? '—' : plan.content,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.35,
                              color: plan == null
                                  ? HelmPalette.graphite500.withValues(alpha: 0.6)
                                  : HelmPalette.graphite700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ));
    }
    return out;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-composants
// ─────────────────────────────────────────────────────────────────────────────

class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? HelmPalette.emeraldDeep : Colors.white,
      borderRadius: BorderRadius.circular(HelmRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(HelmRadius.pill),
            border: Border.all(
              color: selected
                  ? HelmPalette.emeraldDeep
                  : HelmPalette.emeraldDeep.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ),
      ),
    );
  }
}

/// Ligne d'un sous-domaine maternelle — contenu par semaine officielle.
class _MatWeekRow extends StatelessWidget {
  const _MatWeekRow({
    required this.subDomain,
    required this.weeks,
    required this.month,
    required this.contentFor,
  });

  final String subDomain;
  final List<String> weeks;
  final String month;
  final AnnualPlan? Function(String week) contentFor;

  @override
  Widget build(BuildContext context) {
    // Miroir web : le contenu est cherché par (domaine, sous-domaine, mois, semaine).
    final List<Widget> weekCells = weeks
        .map((String week) {
          final AnnualPlan? plan = contentFor(week);
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 96,
                  child: Text(
                    week,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500,
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: plan == null
                          ? HelmPalette.cloud
                          : (plan.isCustom
                              ? HelmPalette.gold500.withValues(alpha: 0.10)
                              : HelmPalette.mist),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: Text(
                      plan == null ? '—' : plan.content,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        color: plan == null
                            ? HelmPalette.graphite500.withValues(alpha: 0.6)
                            : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        })
        .toList();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.field),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            subDomain,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 8),
          ...weekCells,
        ],
      ),
    );
  }
}

/// ⭐ 2026-12-14 (parité piste anglophone) — libellés EN des niveaux
/// (mapping web PedagogicalSpaceWorkspaceEN :206-216).
String enLevelLabel(String code) {
  switch (code.toUpperCase()) {
    case 'CI':
      return 'P1';
    case 'CP':
      return 'P2';
    case 'CE1':
      return 'P3';
    case 'CE2':
      return 'P4';
    case 'CM1':
      return 'P5';
    case 'CM2':
      return 'P6';
    case 'MATERNELLE_GRANDS':
      return 'Nursery';
    default:
      return code;
  }
}

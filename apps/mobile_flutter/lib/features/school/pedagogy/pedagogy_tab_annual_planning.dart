import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Planification annuelle » — page /app/pedagogy/annual-planning
// (AnnualPlanningContent.tsx web, Maternelle + Primaire uniquement).
//   • GET /pedagogy/annual-plans?academicYearId=&classLevel=
//   • POST /pedagogy/annual-plans/seed {academicYearId, schoolLevelId, force}
//     → 1392 planifications (Maternelle, CI…CM2)
//   • PUT /pedagogy/annual-plans/:id {content} — édition inline
//   • GET /pedagogy/annual-plans/export-pdf
//   Mode PRIMAIRE : table Trim/Mois × 14 matières ; mode MATERNELLE :
//   pagination par mois (Domaines I→V × semaines).
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyAnnualPlanningTab extends ConsumerStatefulWidget {
  const PedagogyAnnualPlanningTab({super.key});

  @override
  ConsumerState<PedagogyAnnualPlanningTab> createState() =>
      _PedagogyAnnualPlanningTabState();
}

class _PedagogyAnnualPlanningTabState
    extends ConsumerState<PedagogyAnnualPlanningTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  bool _busy = false;
  List<PedaAnnualPlanClass> _planClasses = const <PedaAnnualPlanClass>[];
  List<PedaAnnualPlan> _plans = const <PedaAnnualPlan>[];
  String? _selectedClass;
  int _matPage = 1; // pagination maternelle (1 mois par page)
  // ⭐ 2026-12-14 — PARITÉ WEB (directeur/promoteur) : les erreurs de
  //    chargement sont AFFICHÉES avec un bouton Réessayer. Avant : catch(_)
  //    muet → écran « Aucune planification » permanent pour la direction
  //    (année manquante, 403, réseau) — le web, lui, montre toujours
  //    l'interface + le CTA d'initialisation.
  String? _error;

  // ⭐ 2026-12-14 — Les 7 niveaux officiels CODÉS EN DUR comme le web
  //    (annual-planning/page.tsx CLASS_LEVELS L.22-30) : la direction voit
  //    le sélecteur + le CTA « Initialiser » MÊME avant initialisation ou
  //    quand GET /annual-plans/classes renvoie [] (table vide). Le web ne
  //    dépend jamais de cet endpoint pour construire son interface.
  static const List<(String, String)> _kWebLevels = <(String, String)>[
    ('MATERNELLE_GRANDS', 'Maternelle'),
    ('CI', 'CI'),
    ('CP', 'CP'),
    ('CE1', 'CE1'),
    ('CE2', 'CE2'),
    ('CM1', 'CM1'),
    ('CM2', 'CM2'),
  ];

  // Colonnes du mode PRIMAIRE (exactes du web — CLÉS = domaines du seed ;
  // ⭐ 2026-12-12 : « Mathématiques » (et plus « Maths ») pour matcher les
  //    données officielles, libellé affiché inchangé « Maths »).
  static const List<String> _primaryCols = <String>[
    'Français', 'Mathématiques', 'EST', 'EPS', 'Morale', 'Civisme', 'Histoire',
    'Géographie', 'Chant', 'Poésie', 'Conte', 'Dessin', 'Couture',
  ];

  static String _primaryColLabel(String key) =>
      key == 'Mathématiques' ? 'Maths' : key;
  static const List<(int, List<String>)> _trimMonths = <(int, List<String>)>[
    (1, <String>['Septembre', 'Octobre', 'Novembre', 'Décembre']),
    (2, <String>['Janvier', 'Février', 'Mars']),
    (3, <String>['Avril', 'Mai', 'Juin']),
  ];
  // Domaines maternelle (rowspan du web) — sous-domaines = « périodes
  // d'activité » (structure exacte du web et du seed officiel).
  static const List<(String, List<String>)> _matDomains = <(String, List<String>)>[
    ('I', <String>['Education pour la santé', 'Passage aux toilettes', 'Lavage des mains', 'Goûters']),
    ('II', <String>['Expression corporelle']),
    ('III', <String>['Pré-lecture', 'Pré-écriture', 'Pré-mathématique', 'Observation', 'Education sensorielle', 'Travaux manuels']),
    ('IV', <String>['Expression plastique', 'Expression émotionnelle']),
    ('V', <String>['Poésie', 'Chant', 'Contes', 'Comptine', 'Communication orale']),
  ];
  static const List<String> _matMonths = <String>[
    'Septembre', 'Octobre', 'Novembre', 'Décembre', 'Janvier', 'Février',
    'Mars', 'Avril', 'Mai', 'Juin',
  ];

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
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        // ⭐ Message explicite au lieu d'un écran vide muet (parité web :
        //    la direction voit toujours l'interface + le CTA d'init).
        if (mounted) {
          setState(() {
            _error =
                'Année scolaire introuvable — rouvrez le module ou reconnectez-vous.';
            _loading = false;
          });
        }
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
      List<PedaAnnualPlanClass> classes = const <PedaAnnualPlanClass>[];
      try {
        classes = await _repo!.annualPlanClasses(yearId);
      } catch (_) {
        // ⭐ L'endpoint /classes peut échouer (périmètre, réseau) : on
        //    retombe sur les niveaux officiels codés en dur (web) au lieu
        //    de bloquer TOUTE la vue direction.
        classes = const <PedaAnnualPlanClass>[];
      }
      // Classe sélectionnée : 1re classe renvoyée par l'API, sinon le 1er
      // niveau officiel (MATERNELLE_GRANDS — même défaut que le web).
      final String selected = _selectedClass ??
          (classes.isNotEmpty
              ? classes.first.classLevel
              : _kWebLevels.first.$1);
      final List<PedaAnnualPlan> plans = selected.isEmpty
          ? const <PedaAnnualPlan>[]
          : await _repo!.annualPlans(yearId, selected);
      if (!mounted) return;
      setState(() {
        _planClasses = classes;
        _plans = plans;
        _selectedClass = selected.isEmpty ? null : selected;
        _loading = false;
      });
    } catch (e) {
      // ⭐ 2026-12-14 — plus d'erreur avalée : la direction SAIT pourquoi la
      //    planification ne s'affiche pas et peut réessayer (parité web).
      //    (Dart : catch est implicitement Object — on n'annote pas le type.)
      if (mounted) {
        setState(() {
          _error =
              'Chargement impossible : ${e.toString().length > 140 ? '${e.toString().substring(0, 140)}…' : e.toString()}';
          _loading = false;
        });
      }
    }
  }

  bool get _isMaternelle =>
      (_selectedClass ?? '').toUpperCase().contains('MATERN') ||
      (_selectedClass ?? '').toUpperCase().contains('MAT');

  PedaAnnualPlan? _planByMonth(String month) {
    return _plans.where((PedaAnnualPlan p) => p.month == month).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _planClasses.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Barre d'outils (comme le web) ──
          PedaSectionHeader(
            title: 'Planification annuelle',
            trailing: PedaStatusBadge(
              label: '${_selectedClass ?? '—'}',
              bg: const Color(0xFFE0E7FF),
              fg: const Color(0xFF3730A3),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              PedaButton(
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFFDC2626),
                onPressed: () => _exportPdf(context),
              ),
              PedaButton(
                label: 'Mettre à jour',
                icon: Icons.refresh_rounded,
                small: true,
                bg: const Color(0xFFF5A623),
                busy: _busy,
                onPressed: () => _seed(context, force: true),
              ),
              PedaIconBtn(
                icon: Icons.sync_rounded,
                tooltip: 'Rafraîchir',
                onPressed: _load,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // ── Sélecteur de classe — ⭐ parité web : si l'endpoint /classes
          //    ne renvoie rien (non initialisé / périmètre), on affiche les
          //    7 niveaux officiels codés en dur — la direction garde
          //    l'interface complète et le CTA d'initialisation. ──
          PedaFilterRow(
            label: 'CLASSE',
            options: (_planClasses.isNotEmpty
                    ? _planClasses
                        .map((PedaAnnualPlanClass c) =>
                            (c.classLevel, c.label ?? c.classLevel) as (String, String))
                        .toList()
                    : _kWebLevels)
                .toList(),
            selectedId: _selectedClass,
            onSelect: (String id) {
              setState(() {
                _selectedClass = id;
                _matPage = 1;
              });
              _load();
            },
          ),
          const SizedBox(height: 14),

          // ── Contenu selon le mode ──
          if (_error != null)
            _errorState(context)
          else if (_plans.isEmpty)
            _emptyState(context)
          else if (_isMaternelle)
            _maternelleView(context)
          else
            _primaryView(context),

          const SizedBox(height: 14),
          PedaBanner(
            text: 'ℹ️ Information : Planification conforme au programme '
                'officiel ministériel (Bénin). Touchez une cellule pour la '
                'modifier (direction). Les cellules modifiées sont surlignées '
                'en ambre. Les enseignants consultent cette planification en '
                'lecture seule.',
            icon: Icons.info_outline_rounded,
          ),
        ],
      ),
    );
  }

  // ⭐ 2026-12-14 — Erreur de chargement AFFICHÉE (parité web) : la direction
  //    voit la cause et peut réessayer — plus d'écran vide silencieux.
  Widget _errorState(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.cloud_off_outlined, size: 30, color: Color(0xFFC2410C)),
          const SizedBox(height: 10),
          Text(
            _error ?? 'Erreur de chargement.',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF9A3412)),
          ),
          const SizedBox(height: 12),
          PedaButton(
            label: 'Réessayer',
            icon: Icons.refresh_rounded,
            small: true,
            onPressed: _load,
          ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.event_note_outlined, size: 30, color: Color(0xFFCBD5E1)),
          const SizedBox(height: 10),
          Text(
            'Aucune planification disponible pour ${_selectedClass ?? 'cette classe'}.',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 4),
          Text(
            'Initialisez la planification officielle pour TOUTES les classes '
            '(Maternelle, CI, CP, CE1, CE2, CM1, CM2 — 1392 planifications).',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, height: 1.45, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          PedaButton(
            label: 'Initialiser la planification officielle (toutes les classes)',
            icon: Icons.download_rounded,
            busy: _busy,
            onPressed: () => _seed(context, force: false),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // MODE PRIMAIRE — table 2 en-têtes (groupes) Trim|Mois × 13 matières
  // ═════════════════════════════════════════════════════════════════════════
  Widget _primaryView(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Ligne 1 : groupes (« Éducation Sociale » indigo, « Éducation Artistique » violet)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              color: const Color(0xFFF8FAFC),
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 100),
                  const SizedBox(width: 56),
                  SizedBox(
                    width: 64,
                    child: const Text('Français',
                        style: TextStyle(
                            fontSize: 7, fontWeight: FontWeight.w900, color: HelmPalette.graphite500),
                        textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 64,
                    child: const Text('Maths',
                        style: TextStyle(
                            fontSize: 7, fontWeight: FontWeight.w900, color: HelmPalette.graphite500),
                        textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 64,
                    child: const Text('EST',
                        style: TextStyle(
                            fontSize: 7, fontWeight: FontWeight.w900, color: HelmPalette.graphite500),
                        textAlign: TextAlign.center),
                  ),
                  SizedBox(
                    width: 64,
                    child: const Text('EPS',
                        style: TextStyle(
                            fontSize: 7, fontWeight: FontWeight.w900, color: HelmPalette.graphite500),
                        textAlign: TextAlign.center),
                  ),
                  _groupHeader(4, 'Éducation Sociale', const Color(0xFFE0E7FF)),
                  _groupHeader(5, 'Éducation Artistique', const Color(0xFFF3E8FF)),
                ],
              ),
            ),
            // Ligne 2 : colonnes exactes
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              color: const Color(0xFFF8FAFC),
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 100, child: Text('Trim. | Mois')),
                  for (final String c in _primaryCols)
                    SizedBox(
                      width: 64,
                      child: Text(
                        _primaryColLabel(c),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 7,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite700),
                      ),
                    ),
                ],
              ),
            ),
            // Lignes mois × trimestre
            for (final (int trim, List<String> months) in _trimMonths)
              for (int i = 0; i < months.length; i++)
                _primaryRow(trim, months[i], trimColor(trim)),
          ],
        ),
      ),
      ),
    );
  }

  Widget _groupHeader(int count, String label, Color bg) {
    return Container(
      width: 64.0 * count,
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: Color(0xFF3730A3)),
      ),
    );
  }

  Color trimColor(int t) =>
      t == 1 ? const Color(0xFFEFF6FF) : t == 2 ? const Color(0xFFECFDF5) : const Color(0xFFFEF3C7);

  Widget _primaryRow(int trim, String month, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: bg.withValues(alpha: 0.45),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 100,
            child: Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: trimColor(trim),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text('T$trim',
                      style: const TextStyle(
                          fontSize: 8, fontWeight: FontWeight.w900, color: Color(0xFF3730A3))),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(month,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900)),
                ),
              ],
            ),
          ),
          for (final String subject in _primaryCols)
            _planCell(trim, month, subject, bg),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // MODE MATERNELLE — pagination 1 mois par page, Domaines I→V × semaines
  // ═════════════════════════════════════════════════════════════════════════
  Widget _maternelleView(BuildContext context) {
    final String month = _matMonths[(_matPage - 1).clamp(0, _matMonths.length - 1)];
    final int trim = month == 'Septembre' || month == 'Octobre' || month == 'Novembre' || month == 'Décembre'
        ? 1
        : month == 'Janvier' || month == 'Février' || month == 'Mars'
            ? 2
            : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              onPressed: _matPage > 1
                  ? () => setState(() => _matPage--)
                  : null,
              icon: const Icon(Icons.chevron_left_rounded),
              color: HelmPalette.graphite700,
            ),
            Expanded(
              child: Center(
                child: Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    PedaStatusBadge(
                      label: '$trim${trim == 1 ? 'er' : 'e'} Trim.',
                      bg: trimColor(trim),
                      fg: const Color(0xFF3730A3),
                    ),
                    Text(
                      'Page $_matPage/${_matMonths.length} — $month',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              onPressed: _matPage < _matMonths.length
                  ? () => setState(() => _matPage++)
                  : null,
              icon: const Icon(Icons.chevron_right_rounded),
              color: HelmPalette.graphite700,
            ),
          ],
        ),
        const SizedBox(height: 10),
                ZoomableTable(  // ⭐ pinch-zoom
          child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                color: const Color(0xFFF8FAFC),
                child: Row(
                  children: <Widget>[
                    const SizedBox(
                      width: 110,
                      child: Text('Domaine | Période d\u2019activité',
                          style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700)),
                    ),
                    ..._weeksOfMonth(month).map(
                      (String w) => Expanded(
                        child: Text(w,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w900,
                                color: HelmPalette.graphite700)),
                      ),
                    ),
                  ],
                ),
              ),
              // ⭐ Parité web : UNE ligne par domaine × sous-domaine (« période
              //    d'activité »), numéro romain sur la 1ère ligne (rowspan).
              for (final (String num, List<String> subs) in _matDomains)
                for (int si = 0; si < subs.length; si++)
                  _maternelleDomainRow(
                      month, num, subs[si], si == 0, trimColor(trim)),
            ],
          ),
        ),
        ),
      ],
    );
  }

  // ⭐ 2026-12-12 — parité web (MATERNELLE_MONTH_WEEKS) : libellés EXACTS des
  //    semaines stockées par le seed ('3ème semaine', '1ère semaine', …) et
  //    même nombre de semaines par mois (Octobre = 5, Décembre = Congés).
  static const Map<String, List<String>> _matMonthWeeks = <String, List<String>>{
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

  List<String> _weeksOfMonth(String month) =>
      _matMonthWeeks[month] ??
      const <String>['1ère semaine', '2ème semaine', '3ème semaine', '4ème semaine'];

  Widget _maternelleDomainRow(
      String month, String num, String subDomain, bool showDomainCell, Color bg) {
    final List<String> weeks = _weeksOfMonth(month);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.35),
        border: Border(top: BorderSide(color: HelmPalette.borderLight)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          // Colonne Domaine (numéro romain sur la 1ère ligne du domaine,
          // rowspan du web) + colonne « Période d'activité ».
          SizedBox(
            width: 110,
            child: showDomainCell
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('Domaine $num',
                          style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF3730A3))),
                      Text(subDomain,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 7.5,
                              height: 1.3,
                              color: HelmPalette.graphite500)),
                    ],
                  )
                : Text(subDomain,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 7.5,
                        height: 1.3,
                        color: HelmPalette.graphite500)),
          ),
          for (final String w in weeks)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: _matCell(month, num, subDomain, w),
              ),
            ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Cellule éditable inline
  // ═════════════════════════════════════════════════════════════════════════

  /// ⭐ 2026-12-12 — parité web EXACTE (page.tsx getPrimaireContent ~301-306) :
  ///    primaire → plan = trimester + month + (domain | subDomain) == clé.
  ///    (Avant : fuzzy substring qui ne matchait jamais le seed structuré →
  ///    cellules vides après initialisation.)
  PedaAnnualPlan? _findPrimaryPlan(int trimester, String month, String domainKey) {
    return _plans
        .where((PedaAnnualPlan p) =>
            p.trimester == trimester &&
            p.month == month &&
            (p.domain == domainKey || p.subDomain == domainKey))
        .firstOrNull;
  }

  /// ⭐ Parité web (getMaternelleContent ~309-317) : maternelle → plan =
  ///    domain + subDomain + month + week (labels exacts du seed).
  PedaAnnualPlan? _findMatPlan(
      String domain, String subDomain, String month, String week) {
    return _plans
        .where((PedaAnnualPlan p) =>
            p.domain == domain &&
            p.subDomain == subDomain &&
            p.month == month &&
            p.week == week)
        .firstOrNull;
  }

  Widget _planCell(int trimester, String month, String subject, Color bg) {
    final PedaAnnualPlan? plan = _findPrimaryPlan(trimester, month, subject);
    final String text = plan?.content ?? '';
    return _EditablePlanCell(
      initialText: text,
      isCustom: plan?.isCustom == true || (plan != null && text.isNotEmpty),
      width: 64,
      onSave: (String v) => _saveCell(context, plan, v),
    );
  }

  Widget _matCell(String month, String domain, String subDomain, String week) {
    final PedaAnnualPlan? plan = _findMatPlan(domain, subDomain, month, week);
    final String text = plan?.content ?? '';
    return _EditablePlanCell(
      initialText: text,
      isCustom: plan?.isCustom == true,
      onSave: (String v) => _saveCell(context, plan, v),
    );
  }

  Future<void> _saveCell(
      BuildContext context, PedaAnnualPlan? plan, String value) async {
    if (plan == null) {
      pedaToast(context,
          'Cellule non initialisée — utilisez « Mettre à jour » pour insérer '
          'les données officielles.',
          error: true);
      return;
    }
    try {
      await _api!.updateAnnualPlan(plan.id, <String, dynamic>{'content': value});
      if (mounted) pedaToast(context, 'Planification mise à jour');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Seed + PDF
  // ═════════════════════════════════════════════════════════════════════════
  Future<void> _seed(BuildContext context, {required bool force}) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      // ⭐ 2026-12-12 — CORRECTION DU BUG « lorsqu'on initialise, rien ne
      //    s'affiche » : le backend EXIGE schoolLevelId
      //    (annual-plan.controller.ts : si absent → {error: '… required'}
      //    avec HTTP 200 → aucun seed !). Le web envoie TOUJOURS un
      //    schoolLevelId (page.tsx ligne 274). Le mobile passe désormais le
      //    premier niveau du tenant (le service seedForTenant résout de
      //    toute façon TOUS les niveaux du tenant via SELECT school_levels).
      String? schoolLevelId;
      try {
        _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
        final List<PedaSchoolLevel> levels = await _api!.schoolLevels();
        schoolLevelId = levels.isNotEmpty ? levels.first.id : null;
      } catch (_) {
        schoolLevelId = null;
      }
      if (schoolLevelId == null || schoolLevelId.isEmpty) {
        if (mounted) {
          pedaToast(context,
              'Niveaux scolaires introuvables — vérifiez Paramètres > Structure.',
              error: true);
        }
        return;
      }
      await _api!.seedAnnualPlans(<String, dynamic>{
        'academicYearId': yearId,
        'schoolLevelId': schoolLevelId,
        'force': force,
      });
      if (mounted) {
        pedaToast(context, force
            ? 'Mise à jour terminée — dernières données officielles réinsérées.'
            : 'Initialisation terminée — 1392 planifications insérées.');
      }
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportPdf(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || _selectedClass == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'Planification ${_selectedClass}',
      '/pedagogy/annual-plans/export-pdf'
          '?academicYearId=$yearId&classLevel=$_selectedClass',
    );
  }
}

/// Cellule de planification éditable inline (textarea + ✓/✕ du web).
class _EditablePlanCell extends StatefulWidget {
  const _EditablePlanCell({
    required this.initialText,
    required this.isCustom,
    required this.onSave,
    this.width,
  });

  final String initialText;
  final bool isCustom;
  final ValueChanged<String> onSave;
  final double? width;

  @override
  State<_EditablePlanCell> createState() => _EditablePlanCellState();
}

class _EditablePlanCellState extends State<_EditablePlanCell> {
  bool _editing = false;
  late TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
  }

  @override
  void didUpdateWidget(_EditablePlanCell old) {
    super.didUpdateWidget(old);
    if (widget.initialText != _ctrl.text && !_editing) {
      _ctrl.text = widget.initialText;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return Container(
        width: widget.width,
        padding: const EdgeInsets.all(3),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextFormField(
                controller: _ctrl,
                maxLines: 3,
                autofocus: true,
                style: const TextStyle(fontSize: 8),
                decoration: const InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.all(4),
                ),
              ),
            ),
            InkWell(
              onTap: () {
                widget.onSave(_ctrl.text.trim());
                setState(() => _editing = false);
              },
              child: const Icon(Icons.check_rounded,
                  size: 13, color: Color(0xFF16A34A)),
            ),
            InkWell(
              onTap: () => setState(() => _editing = false),
              child: const Icon(Icons.close_rounded,
                  size: 13, color: Color(0xFF9F1239)),
            ),
          ],
        ),
      );
    }
    final bool hasText = widget.initialText.isNotEmpty;
    return InkWell(
      onTap: () => setState(() => _editing = true),
      child: Container(
        width: widget.width,
        constraints: const BoxConstraints(minHeight: 34),
        margin: const EdgeInsets.all(1.5),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: widget.isCustom && hasText
              ? const Color(0xFFFEF3C7)
              : Colors.white.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
              color: hasText ? HelmPalette.borderLight : const Color(0xFFE2E8F0)),
        ),
        child: Stack(
          children: <Widget>[
            Text(
              hasText ? widget.initialText : '—',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 7.5,
                  height: 1.35,
                  fontWeight: hasText ? FontWeight.w600 : FontWeight.w400,
                  color: hasText
                      ? (widget.isCustom
                          ? const Color(0xFF92400E)
                          : HelmPalette.graphite700)
                      : const Color(0xFFCBD5E1)),
            ),
            if (widget.isCustom && hasText)
              const Positioned(
                right: 0,
                bottom: 0,
                child: Text('✏️', style: TextStyle(fontSize: 7)),
              ),
          ],
        ),
      ),
    );
  }
}

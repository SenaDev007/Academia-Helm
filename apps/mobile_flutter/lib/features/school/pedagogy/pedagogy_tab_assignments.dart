import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Sous-onglet « Affectations par Classe » (AssignmentsWorkspace.tsx web).
// Architecture 3 couches : Classe officielle → Section physique → Affectation
//   • GET /pedagogy/academic-structure/sections (sections physiques)
//   • GET /pedagogy/class-subjects/:officialClassId?academicYearId=
//   • POST /pedagogy/teacher-class-assignments {teacherId, classSubjectId,
//     classId?} / DELETE /:id
//   • PUT /pedagogy/academic-structure/sections/:id {mainTeacherId}
//   Modes : ★ Titulaire (+ spécialistes itinérants) · 🎓 Spécialiste
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyAssignmentsView extends ConsumerStatefulWidget {
  const PedagogyAssignmentsView({super.key, required this.reload});

  final VoidCallback reload;

  @override
  ConsumerState<PedagogyAssignmentsView> createState() =>
      _PedagogyAssignmentsViewState();
}

class _PedagogyAssignmentsViewState extends ConsumerState<PedagogyAssignmentsView> {
  PedagogyApi2? _api;
  PedagogyRepository? _repo;
  bool _loading = true;
  bool _busy = false;
  String _search = '';
  String _language = '';

  List<PedaSection> _sections = const <PedaSection>[];
  List<PedaTeacher> _teachers = const <PedaTeacher>[];
  List<PedaMultigrade> _multigrades = const <PedaMultigrade>[];
  List<PedaLinkFull> _links = const <PedaLinkFull>[];
  List<PedaTeachAssign> _assignments = const <PedaTeachAssign>[];
  // ⭐ 2026-12-14 — classes officielles (GET /pedagogy/academic-structure/
  //    classes, inclut mainTeacher) — miroir web AssignmentsWorkspace qui
  //    charge classes + sections et affiche
  //    `selectedPhysicalClass?.mainTeacher || selectedOfficialClass?.mainTeacher`.
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  PedaSection? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final PedagogyApi2 api = _api!;
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        api.sections(yearId),
        api.teachersRaw(),
        api.multigrade(yearId),
        api.classSubjectsFull(yearId),
        api.teacherClassAssignments(yearId),
        _repo!.classes(yearId), // ⭐ 2026-12-14 — titulaire classe officielle (repli LOT 217)
      ]);
      if (!mounted) return;
      setState(() {
        _sections = rest[0] as List<PedaSection>;
        _teachers = rest[1] as List<PedaTeacher>;
        _multigrades = (rest[2] as List<PedaMultigrade>)
            .where((PedaMultigrade g) => g.isActive)
            .toList();
        _links = rest[3] as List<PedaLinkFull>;
        _assignments = rest[4] as List<PedaTeachAssign>;
        _classes = rest[5] as List<PedaClassroom>;
        _loading = false;
        _selected ??= _sections.isNotEmpty ? _sections.first : null;
        if (_selected != null) _loadSectionLinks(_selected!);
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PedaLinkFull> _rawSectionLinks = const <PedaLinkFull>[];

  // ⭐ 2026-12-12 — parité web (AssignmentsWorkspace.loadClassSubjects ~321-328)
  //    : liens de la section filtrés par la piste linguistique (langue de la
  //    matière liée) — EN → uniquement EN ; FR → tout sauf EN ; '' → tout.
  List<PedaLinkFull> get _sectionLinks {
    final String track = _language.toUpperCase();
    if (track.isEmpty) return _rawSectionLinks;
    return _rawSectionLinks.where((PedaLinkFull l) {
      final String lang = (l.subjectLanguage ?? '').toUpperCase();
      if (track == 'EN') return lang == 'EN';
      if (track == 'FR') return lang != 'EN';
      return true;
    }).toList();
  }

  Future<void> _loadSectionLinks(PedaSection s) async {
    if (s.officialClassId == null) return;
    final List<PedaLinkFull> links =
        await _api!.classSubjectsFull(pedaAcademicYearId(ref) ?? '');
    if (!mounted) return;
    setState(() {
      _rawSectionLinks = links
          .where((PedaLinkFull l) => l.classId == s.officialClassId)
          .toList();
    });
  }

  List<PedaSection> get _filteredSections {
    final String q = _search.trim().toLowerCase();
    return _sections
        .where((PedaSection s) => q.isEmpty || (s.name ?? '').toLowerCase().contains(q))
        .toList();
  }

  bool get _isHomeroomMode {
    final PedaSection? s = _selected;
    if (s == null) return false;
    return PedagogyApi2.isMatPriLevel(s.schoolLevelCode, s.officialClassName);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Column(children: <Widget>[PedaCenterLoader(message: 'Chargement des affectations...')]);
    }
    // ⭐ 2026-12-12 — VRAI TABLEAU + DÉTAIL VISIBLE (retour direction :
    //    « dans sous-onglet affectation par classe, on clique sur la classe,
    //    on ne voit rien. Il y a une section verte en bas mais on ne la voit
    //    pas, le scroll finit à ce niveau ») :
    //   • la liste fixe de 330 dp avec son scroll interne PIÉGEANT est
    //     remplacée par un VRAI TABLEAU (parité web AssignmentsWorkspace) :
     //    Section | Classe officielle | Titulaire | Mode | Action « Gérer » ;
    //   • le panneau de détail (bandeau vert « Section physique », carte
    //     Titulaire, spécialistes) reste DIRECTEMENT SOUS le tableau, dans le
    //     flux vertical de la page — toujours visible et accessible au scroll.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Rechercher une section...',
                  prefixIcon: const Icon(Icons.search, size: 19),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: HelmPalette.borderLight),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: HelmPalette.borderLight),
                  ),
                ),
              ),
            ),
            if (_isBilingual) ...<Widget>[
              const SizedBox(width: 8),
              _languageSwitch(),
            ],
          ],
        ),
        const SizedBox(height: 10),
        if (_sections.isEmpty)
          const PedaEmptyState(
            message: 'Aucune section physique trouvée. Créez des sections '
                'dans Paramètres > Structure.',
            icon: Icons.layers_outlined,
          )
        else
          PedaTable(
            headers: const <String>[
              'Section', 'Classe officielle', 'Titulaire', 'Mode', 'Action',
            ],
            widths: const <int>[3, 3, 4, 4, 3],
            minTableWidth: 640,
            rows: <List<Widget>>[
              for (final PedaSection s in _filteredSections)
                _sectionRowCells(context, s),
            ],
            // ⭐ 2026-12-12 — parité web : le clic sur N'IMPORTE QUELLE ligne
            //    de la section l'ouvre immédiatement (sélection + panneau de
            //    détail), comme le bouton de liste cliquable du web.
            rowTaps: <VoidCallback?>[
              for (final PedaSection s in _filteredSections)
                () {
                  setState(() => _selected = s);
                  _loadSectionLinks(s);
                },
            ],
          ),
        const SizedBox(height: 12),
        _detailPanel(context),
      ],
    );
  }

  /// Ligne du tableau des sections (5 colonnes, parité web).
  List<Widget> _sectionRowCells(BuildContext context, PedaSection s) {
    final bool sel = _selected?.id == s.id;
    final PedaTeachAssign? tit = _titulaireOf(s);
    final bool homeroom = _isHomeroomSection(s);
    return <Widget>[
      // ── Section ──
      Row(
        children: <Widget>[
          Icon(
            homeroom ? Icons.star_rounded : Icons.school_rounded,
            size: 13,
            color: homeroom ? const Color(0xFFB45309) : const Color(0xFF6D28D9),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              s.name ?? 'Section',
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: sel ? HelmPalette.navy700 : HelmPalette.graphite900,
              ),
            ),
          ),
        ],
      ),
      // ── Classe officielle ──
      pedaCellText(s.officialClassName ?? '—',
          bold: false, color: HelmPalette.graphite700),
      // ── Titulaire (effectif : section ?? classe officielle, LOT 217) ──
      Text(
        tit?.teacherName ?? (_effectiveMainTeacherName(s) ?? 'Non désigné'),
        overflow: TextOverflow.ellipsis,
        maxLines: 2,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: (tit?.teacherName ?? _effectiveMainTeacherName(s)) != null
              ? const Color(0xFF166534)
              : HelmPalette.graphite500,
        ),
      ),
      // ── Mode ──
      PedaStatusBadge(
        label: homeroom ? '★ Titulaire' : '🎓 Spécialiste',
        bg: homeroom ? const Color(0xFFFFFBEB) : const Color(0xFFF3E8FF),
        fg: homeroom ? const Color(0xFFB45309) : const Color(0xFF6D28D9),
      ),
      // ── Action « Gérer » (indicateur visuel : « Ouvert » si sélectionnée) ──
      Align(
        alignment: Alignment.centerRight,
        child: PedaButton(
          label: sel ? 'Ouvert' : 'Gérer',
          small: true,
          bg: sel ? HelmPalette.navySite : Colors.white,
          fg: sel ? Colors.white : HelmPalette.navy700,
          onPressed: sel
              ? null
              : () {
                  setState(() => _selected = s);
                  _loadSectionLinks(s);
                },
        ),
      ),
    ];
  }

  bool get _isBilingual {
    // Écoles bilingues : présence d'enseignants de piste EN (parité du web).
    return _teachers.any((PedaTeacher t) => t.assignedLanguages.contains('EN'));
  }

  Widget _languageSwitch() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final (String id, String label) in <(String, String)>[
            ('FR', 'Français'),
            ('EN', 'English'),
          ])
            InkWell(
              onTap: () => setState(() => _language = id),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _language == id
                      ? HelmPalette.navySite
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: _language == id
                          ? Colors.white
                          : HelmPalette.graphite700),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _isHomeroomSection(PedaSection s) =>
      // ⭐ 2026-12-14 — schoolLevelCode (school_levels, racine de la réponse
      //    sections) PUIS levelName (officialClass.level.name) — miroir web
      //    isHomeroomLevel(selectedOfficialClass?.level?.name). Le nom de la
      //    classe officielle reste le dernier repli.
      PedagogyApi2.isMatPriLevel(
          s.schoolLevelCode ?? s.levelName, s.levelName ?? s.officialClassName);

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-14 — PARITÉ WEB LOT 217 : le professeur principal / titulaire
  //    EFFECTIF d'une section = section.mainTeacher (override par section)
  //    ?? classe officielle.mainTeacher (désignation héritée). Avant : le
  //    mobile ne lisait QUE section.mainTeacher → les désignations faites au
  //    niveau de la classe officielle (Paramètres / anciennes versions) ne
  //    s'affichaient pas → « Non désigné » + bouton « Désigner » alors que
  //    le web affichait bien l'enseignant désigné.
  // ═════════════════════════════════════════════════════════════════════════
  PedaClassroom? _officialClassOf(PedaSection s) => _classes
      .where((PedaClassroom c) => c.id == s.officialClassId)
      .firstOrNull;

  String? _effectiveMainTeacherName(PedaSection s) {
    final String? own = s.mainTeacherName;
    if (own != null && own.isNotEmpty) return own;
    return _officialClassOf(s)?.mainTeacherName;
  }

  String? _effectiveMainTeacherId(PedaSection s) {
    final String? own = s.mainTeacherId;
    if (own != null && own.isNotEmpty) return own;
    return _officialClassOf(s)?.mainTeacherId;
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Panneau de détail (mode titulaire / spécialiste)
  // ⭐ 2026-12-12 — parité web (AssignmentsWorkspace panneau droit) : le détail
  //    est une VRAIE carte bordée, arrondie, paddée, avec son petit en-tête
  //    « Détail de la section » — pas un simple empilement de widgets.
  // ═════════════════════════════════════════════════════════════════════════
  Widget _detailPanel(BuildContext context) {
    final PedaSection? s = _selected;
    final bool homeroom = s != null && _isHomeroomSection(s);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Petit en-tête du panneau ──
          Row(
            children: <Widget>[
              Icon(
                homeroom ? Icons.star_rounded : Icons.school_rounded,
                size: 14,
                color: HelmPalette.navy700,
              ),
              const SizedBox(width: 6),
              const Text(
                'Détail de la section',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.7,
                    color: HelmPalette.graphite500),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (s == null)
            const PedaEmptyState(
              message: 'Sélectionnez une section physique à gauche',
              icon: Icons.touch_app_outlined,
            )
          else ...<Widget>[
            // ── Badge section + classe officielle ──
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FDF4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF86EFAC)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const PedaStatusBadge(
                        label: 'Section physique',
                        bg: Color(0xFFDCFCE7),
                        fg: Color(0xFF166534),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${s.name ?? '—'} (classe officielle : ${s.officialClassName ?? '—'})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    homeroom
                        ? '★ Mode Titulaire + spécialistes itinérants (Anglais, Informatique)'
                        : '🎓 Mode Spécialiste — 1 enseignant par matière',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF166534)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (homeroom) ...<Widget>[
              _multigradeBanner(context, s),
              const SizedBox(height: 10),
              _titulaireCard(context, s),
              const SizedBox(height: 10),
              _itinerantBlock(context, s),
            ] else ...<Widget>[
              _profPrincipalCard(context, s),
              const SizedBox(height: 10),
              _specialistSubjectList(context, s),
            ],
          ],
        ],
      ),
    );
  }

  /// Bandeau multigrade (parité du web).
  Widget _multigradeBanner(BuildContext context, PedaSection s) {
    final PedaMultigrade? g = _multigrades
        .where((PedaMultigrade g) => g.classIds.contains(s.id))
        .firstOrNull;
    if (g != null && _titulaireOf(s) == null) {
      return PedaBanner(
        text: 'Multigrade détecté — ${g.teacherName ?? 'Enseignant'} enseigne '
            'en alternance. Désignez-le comme titulaire.',
        bg: const Color(0xFFFEF3C7),
        fg: const Color(0xFF92400E),
        icon: Icons.layers_outlined,
        trailing: PedaButton(
          label: 'Désigner ${g.teacherName ?? ''}',
          small: true,
          bg: const Color(0xFFB45309),
          onPressed: () => _assignTitulaire(context, s, g.teacherId),
        ),
      );
    }
    if (g != null) {
      return PedaBanner(
        text: '1 enseignant en multigrade configuré sur une autre section. '
            'Cette section n\u2019est pas concernée par le multigrade.',
        icon: Icons.layers_outlined,
      );
    }
    return const SizedBox.shrink();
  }

  PedaTeachAssign? _titulaireOf(PedaSection s) {
    // Titulaire = enseignant affecté à la plupart des matières de la section.
    final Map<String, int> counts = <String, int>{};
    for (final PedaTeachAssign a in _assignments) {
      if (a.classId == s.id && a.classSubjectId != null) {
        final String tid = a.teacherId ?? '';
        counts[tid] = (counts[tid] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return null;
    String best = '';
    int max = 0;
    counts.forEach((String k, int v) {
      if (v > max) {
        max = v;
        best = k;
      }
    });
    if (max < 2) return null;
    return _assignments
        .where((PedaTeachAssign a) => a.teacherId == best && a.classId == s.id)
        .firstOrNull;
  }

  Widget _titulaireCard(BuildContext context, PedaSection s) {
    final PedaTeachAssign? tit = _titulaireOf(s);
    // ⭐ 2026-12-14 — repli héritage classe officielle (parité web LOT 217).
    final String? titulaireName =
        tit?.teacherName ?? _effectiveMainTeacherName(s);
    final int regularCount =
        _sectionLinks.where((PedaLinkFull l) => !_isItinerant(l.subjectName)).length;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Modèle Titulaire',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.7,
                color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Titulaire',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900),
                    ),
                    Text(
                      titulaireName ?? 'Non désigné',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: titulaireName != null
                              ? const Color(0xFF166534)
                              : HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              if (titulaireName != null) ...<Widget>[
                PedaButton(
                  label: 'Remplacer',
                  small: true,
                  onPressed: () => _assignTitulaire(context, s, null),
                ),
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Retirer',
                  small: true,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFF9F1239),
                  onPressed: () => _removeTitulaire(context, s),
                ),
              ] else
                PedaButton(
                  label: 'Désigner le titulaire',
                  small: true,
                  onPressed: regularCount == 0
                      ? null
                      : () => _assignTitulaire(context, s, null),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${_sectionLinks.length} matière(s) de cette section',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.navy700),
          ),
        ],
      ),
    );
  }

  bool _isItinerant(String? subjectName) {
    final String s = (subjectName ?? '').toLowerCase();
    return s.contains('anglais') || s.contains('informatique') ||
        s.startsWith('ang') || s.startsWith('info');
  }

  /// Bloc des matières itinérantes (Anglais / Informatique).
  Widget _itinerantBlock(BuildContext context, PedaSection s) {
    final List<PedaLinkFull> itinerant = _sectionLinks
        .where((PedaLinkFull l) => _isItinerant(l.subjectName))
        .toList();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Matières avec enseignant spécialiste itinérant',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: Color(0xFF92400E)),
          ),
          const SizedBox(height: 8),
          if (itinerant.isEmpty)
            Text(
              'Aucune matière itinérante (Anglais / Informatique) dans le '
              'programme de cette section.',
              style: const TextStyle(
                  fontSize: 11, fontStyle: FontStyle.italic, color: Color(0xFFB45309)),
            )
          else
            ...itinerant.map((PedaLinkFull l) {
              final PedaTeachAssign? a = l.assignments.isNotEmpty
                  ? l.assignments.first
                  : null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          pedaCellText(l.subjectName ?? '—'),
                          Text(
                            a?.teacherName ?? 'Non affecté · Coeff. ${l.coefficient}',
                            style: const TextStyle(
                                fontSize: 10, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                    if (a != null) ...<Widget>[
                      PedaButton(
                        label: 'Remplacer',
                        small: true,
                        onPressed: () => _assignSubject(context, s, l, itinerant: true),
                      ),
                      const SizedBox(width: 6),
                      PedaButton(
                        label: 'Retirer',
                        small: true,
                        bg: const Color(0xFFFFF1F2),
                        fg: const Color(0xFF9F1239),
                        onPressed: () => _removeAssignment(context, a, l, itinerant: true),
                      ),
                    ] else
                      PedaButton(
                        label: 'Affecter un spécialiste',
                        small: true,
                        bg: const Color(0xFFF5A623),
                        onPressed: () => _assignSubject(context, s, l, itinerant: true),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  /// Carte Professeur Principal (mode spécialiste).
  Widget _profPrincipalCard(BuildContext context, PedaSection s) {
    // ⭐ 2026-12-14 — nom EFFECTIF : section.mainTeacher ?? classe officielle
    //    .mainTeacher (miroir web `selectedPhysicalClass?.mainTeacher ||
    //    selectedOfficialClass?.mainTeacher || null`, AssignmentsWorkspace).
    final String? mainName = _effectiveMainTeacherName(s);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Professeur Principal',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: HelmPalette.navy800),
          ),
          const SizedBox(height: 4),
          Text(
            'La désignation s\u2019applique à cette section uniquement — les '
            'autres sections (ex. 6ème B) peuvent avoir un autre professeur '
            'principal.',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.navy700),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  mainName ?? 'Non désigné',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: mainName != null
                          ? const Color(0xFF166534)
                          : HelmPalette.graphite500),
                ),
              ),
              PedaButton(
                label: mainName != null ? 'Remplacer' : 'Désigner',
                small: true,
                onPressed: () => _assignProfPrincipal(context, s),
              ),
              if (mainName != null) ...<Widget>[
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Retirer',
                  small: true,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFF9F1239),
                  onPressed: () => _removeProfPrincipal(context, s),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Liste des matières du mode spécialiste.
  Widget _specialistSubjectList(BuildContext context, PedaSection s) {
    if (_sectionLinks.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune matière affectée à cette classe officielle. Affectez '
            'd\u2019abord des matières dans l\u2019onglet « Matière & Programme ».',
        icon: Icons.menu_book_outlined,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PedaSectionHeader(title: 'Matières de la classe officielle'),
        ..._sectionLinks.map((PedaLinkFull l) {
          final PedaTeachAssign? a =
              l.assignments.isNotEmpty ? l.assignments.first : null;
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      pedaCellText(l.subjectName ?? '—'),
                      Text(
                        'Coeff. ${l.coefficient} · ${l.weeklyHours.toInt()} min/sem',
                        style: const TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500),
                      ),
                      if (a != null)
                        Text(
                          'Enseignant : ${a.teacherName ?? '—'}',
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF166534)),
                        ),
                    ],
                  ),
                ),
                if (a != null) ...<Widget>[
                  PedaButton(
                    label: 'Remplacer',
                    small: true,
                    onPressed: () => _assignSubject(context, s, l),
                  ),
                  const SizedBox(width: 6),
                  PedaButton(
                    label: 'Retirer',
                    small: true,
                    bg: const Color(0xFFFFF1F2),
                    fg: const Color(0xFF9F1239),
                    onPressed: () => _removeAssignment(context, a, l),
                  ),
                ] else
                  PedaButton(
                    label: 'Affecter',
                    small: true,
                    onPressed: () => _assignSubject(context, s, l),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions
  // ═════════════════════════════════════════════════════════════════════════

  /// Modal de sélection d'enseignant (liste + recherche + filtre niveau).
  Future<String?> _teacherPicker(
    BuildContext context, {
    required String title,
    required String info,
    bool secondaryOnly = false,
    bool matPriOnly = false,
  }) async {
    final TextEditingController searchCtrl = TextEditingController();
    return pedaSheet<String>(
      context,
      title: title,
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) {
          List<PedaTeacher> list = _teachers.where((PedaTeacher t) {
            final bool matPri =
                PedagogyApi2.isMatPriLevel(t.schoolLevelCode, t.schoolLevelName);
            if (secondaryOnly) return !matPri;
            if (matPriOnly) return matPri;
            return true;
          }).toList();
          // ⭐ 2026-12-12 — parité web (eligibleTeachers ~1003-1004) :
          //    filtrage des enseignants par piste linguistique selon leurs
          //    langues assignées — EN → 1re langue = EN ; FR → 1re langue ≠ EN.
          final String track = _language.toUpperCase();
          if (track.isNotEmpty) {
            list = list.where((PedaTeacher t) {
              final List<String> langs = t.assignedLanguages;
              final String teacherLang =
                  langs.isNotEmpty ? langs.first.toUpperCase() : '';
              if (track == 'EN' && teacherLang != 'EN') return false;
              if (track == 'FR' && teacherLang == 'EN') return false;
              return true;
            }).toList();
          }
          final String q = searchCtrl.text.trim().toLowerCase();
          if (q.isNotEmpty) {
            list = list
                .where((PedaTeacher t) =>
                    t.fullName.toLowerCase().contains(q) ||
                    (t.matricule ?? '').toLowerCase().contains(q))
                .toList();
          }
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: PedaBanner(text: info, icon: Icons.info_outline_rounded),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: TextField(
                  controller: searchCtrl,
                  onChanged: (_) => setModal(() {}),
                  decoration: InputDecoration(
                    hintText: 'Rechercher un enseignant...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: HelmPalette.borderLight),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(16),
                        children: const <Widget>[
                          PedaEmptyState(
                            message: 'Aucun enseignant disponible.',
                            icon: Icons.person_off_outlined,
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: list.length,
                        itemBuilder: (BuildContext ctx, int i) {
                          final PedaTeacher t = list[i];
                          return InkWell(
                            onTap: () => Navigator.of(ctx).pop(t.id),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: HelmPalette.borderLight),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      ((t.firstName.isNotEmpty ? t.firstName[0] : '') +
                                              (t.lastName.isNotEmpty ? t.lastName[0] : ''))
                                          .toUpperCase(),
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w900,
                                          color: HelmPalette.navy700),
                                    ),
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          t.fullName.isEmpty
                                              ? 'Enseignant'
                                              : t.fullName,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: HelmPalette.graphite900),
                                        ),
                                        Text(
                                          '${t.matricule ?? '—'}'
                                          '${t.position != null ? ' · ${t.position}' : ''}',
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 9.5,
                                              color: HelmPalette.graphite500),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Désignation du titulaire : DELETE des affectations de la section puis
  /// POST sur chaque matière régulière (hors itinérantes) — parité web.
  Future<void> _assignTitulaire(
      BuildContext context, PedaSection s, String? presetTeacherId) async {
    final String? teacherId =
        presetTeacherId ?? await _teacherPicker(context, title: 'Désigner le titulaire — ${s.name}', info: 'Sélectionnez l\u2019enseignant titulaire pour la section ${s.name}. Il sera affecté à toutes les matières, hors spécialistes itinérants.', matPriOnly: true);
    if (teacherId == null) return;
    setState(() => _busy = true);
    try {
      // 1. Retrait des affectations existantes de la section
      final List<PedaTeachAssign> existing = _assignments
          .where((PedaTeachAssign a) => a.classId == s.id || a.classId == null)
          .toList();
      for (final PedaTeachAssign a in existing) {
        try {
          await _api!.deleteTeachAssignment(a.id);
        } catch (_) {}
      }
      // 2. POST séquentiel sur chaque matière régulière
      int ok = 0;
      for (final PedaLinkFull l in _sectionLinks) {
        if (_isItinerant(l.subjectName)) continue;
        try {
          await _api!.createTeachAssignment(<String, dynamic>{
            'academicYearId': pedaAcademicYearId(ref),
            'teacherId': teacherId,
            'classSubjectId': l.id,
            'classId': s.id,
          });
          ok++;
        } catch (_) {}
      }
      if (mounted) {
        pedaToast(
          context,
          ok == _sectionLinks.length - _sectionLinks.where((PedaLinkFull l) => _isItinerant(l.subjectName)).length
              ? 'Titulaire affecté à toutes les matières de ${s.name}.'
              : 'Affectation partielle ($ok matière(s)).',
        );
      }
      _load();
      widget.reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeTitulaire(BuildContext context, PedaSection s) async {
    final PedaTeachAssign? tit = _titulaireOf(s);
    final bool ok = await pedaConfirm(
      context,
      title: 'Confirmer la suppression',
      message: 'Voulez-vous vraiment retirer le titulaire de la section '
          '${s.name} ? Ses affectations sur les matières de la classe seront '
          'supprimées — les spécialistes itinérants ne sont pas touchés.',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final List<PedaTeachAssign> existing = _assignments
          .where((PedaTeachAssign a) =>
              a.classId == s.id &&
              a.teacherId == tit?.teacherId &&
              !_isItinerant(a.subjectName))
          .toList();
      for (final PedaTeachAssign a in existing) {
        try {
          await _api!.deleteTeachAssignment(a.id);
        } catch (_) {}
      }
      if (mounted) pedaToast(context, 'Titulaire retiré');
      _load();
      widget.reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Affectation d'un enseignant à une matière précise.
  Future<void> _assignSubject(BuildContext context, PedaSection s, PedaLinkFull l,
      {bool itinerant = false}) async {
    final bool homeroom = _isHomeroomSection(s);
    final String? teacherId = await _teacherPicker(
      context,
      title: 'Affecter un enseignant — ${l.subjectName}',
      info: 'Section : ${s.name} · Matière : ${l.subjectName}. '
          'Seuls les enseignants ${homeroom ? 'de la maternelle & du primaire' : 'du secondaire'} '
          'sont proposés.',
      secondaryOnly: !homeroom,
      matPriOnly: homeroom,
    );
    if (teacherId == null) return;
    setState(() => _busy = true);
    try {
      await _api!.createTeachAssignment(<String, dynamic>{
        'academicYearId': pedaAcademicYearId(ref),
        'teacherId': teacherId,
        'classSubjectId': l.id,
        if (!itinerant) 'classId': s.id,
      });
      if (mounted) {
        pedaToast(context,
            'Matière « ${l.subjectName} » affectée${itinerant ? ' (toutes sections)' : ''}.');
      }
      _load();
      widget.reload();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Retrait d'une affectation matière (spécialiste / itinérant).
  Future<void> _removeAssignment(
      BuildContext context, PedaTeachAssign a, PedaLinkFull l,
      {bool itinerant = false}) async {
    if (itinerant) {
      // Modal à 3 choix (parité web) : Annuler / Cette classe / Partout
      final String? scope = await pedaSheet<String>(
        context,
        title: 'Retirer le spécialiste — ${l.subjectName}',
        builder: (BuildContext ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PedaBanner(
                text: 'L\u2019enseignant spécialiste assure cette matière sur '
                    'plusieurs classes. Choisissez la portée du retrait.',
                bg: const Color(0xFFFEF3C7),
                fg: const Color(0xFF92400E),
                icon: Icons.info_outline_rounded,
              ),
              const SizedBox(height: 12),
              PedaButton(
                label: 'Cette classe uniquement',
                onPressed: () => Navigator.of(ctx).pop('class'),
              ),
              const SizedBox(height: 8),
              PedaButton(
                label: 'Retirer partout (maternelle → CM2)',
                bg: const Color(0xFFE11D48),
                onPressed: () => Navigator.of(ctx).pop('all'),
              ),
              const SizedBox(height: 8),
              PedaButton(
                label: 'Annuler',
                small: true,
                bg: const Color(0xFFF1F5F9),
                fg: HelmPalette.graphite700,
                onPressed: () => Navigator.of(ctx).pop(null),
              ),
            ],
          ),
        ),
      );
      if (scope == null) return;
      setState(() => _busy = true);
      try {
        final List<PedaTeachAssign> targets = scope == 'all'
            ? _assignments
                .where((PedaTeachAssign x) =>
                    x.classSubjectId == l.id && x.teacherId == a.teacherId)
                .toList()
            : <PedaTeachAssign>[a];
        for (final PedaTeachAssign x in targets) {
          try {
            await _api!.deleteTeachAssignment(x.id);
          } catch (_) {}
        }
        if (mounted) pedaToast(context, 'Spécialiste retiré');
        _load();
        widget.reload();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    final bool ok = await pedaConfirm(
      context,
      title: 'Confirmer la suppression',
      message: 'Voulez-vous vraiment retirer cette affectation ?',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api!.deleteTeachAssignment(a.id);
      if (mounted) pedaToast(context, 'Affectation retirée');
      _load();
      widget.reload();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Professeur principal — PUT sections/{id} {mainTeacherId}.
  Future<void> _assignProfPrincipal(BuildContext context, PedaSection s) async {
    final List<PedaTeacher> secondary = _teachers.where((PedaTeacher t) {
      return !PedagogyApi2.isMatPriLevel(t.schoolLevelCode, t.schoolLevelName);
    }).toList();
    // ⭐ 2026-12-14 — présélection sur la désignation EFFECTIVE (section ??
    //    classe officielle) pour que « Remplacer » parte du bon enseignant.
    String? teacherId = _effectiveMainTeacherId(s) ?? s.mainTeacherId;
    await pedaSheet<void>(
      context,
      title: 'Professeur Principal — ${s.officialClassName}',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaBanner(
              text: 'Sélectionnez le professeur principal pour la classe '
                  '${s.officialClassName}. Les autres sections peuvent avoir '
                  'un autre professeur principal.',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 12),
            PedaDropdown(
              label: 'Enseignant (secondaire)',
              required_: true,
              value: teacherId,
              items: secondary
                  .map((PedaTeacher t) =>
                        (t.id, '${t.fullName} — ${t.position ?? t.matricule ?? ''}'))
                  .toList(),
              onChanged: (String? v) => setModal(() => teacherId = v),
            ),
            const SizedBox(height: 14),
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
                  label: 'Confirmer',
                  busy: _busy,
                  onPressed: () async {
                    if (teacherId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.updateSection(s.id, <String, dynamic>{
                        'mainTeacherId': teacherId,
                      });
                      if (mounted) pedaToast(context, 'Professeur principal désigné');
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

  Future<void> _removeProfPrincipal(BuildContext context, PedaSection s) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Retirer le professeur principal',
      message: 'Retirer le professeur principal de la section ${s.name} ?',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api!.updateSection(s.id, <String, dynamic>{'mainTeacherId': null});
      if (mounted) pedaToast(context, 'Professeur principal retiré');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

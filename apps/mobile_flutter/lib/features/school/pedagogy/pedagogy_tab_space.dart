import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../students/students_widgets.dart' show WebTable, HelmColumn, HelmRowData;
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import 'pedagogy_space_journal.dart';
import 'pedagogy_space_planning.dart';
import 'pedagogy_space_registers.dart';
import 'pedagogy_space_semainier.dart';
import 'pedagogy_space_sow_en.dart';
import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_controller.dart';
// ⭐ 2026-12-23 (demande promoteur) — bouton Modifier de la fiche élève dans
//    Mes classes : nom, prénom, sexe + noms et contacts des parents, persisté
//    directement en base (même chaîne que la fiche de saisie des notes).
import '../../../shared/widgets/student_record_edit_dialog.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Espace Pédagogie » — réplique 1:1 de PedagogicalSpaceWorkspace.tsx
// (8 sous-onglets web, conditions niveau exactes) :
//   1. Mes Classes · 2. Appel · 3. Registre d'Appel (mat/primaire) ·
//   4. Planification mensuelle (mat/primaire) · 5. Cahier Journal & Fiches
//   (mat/primaire) · 6. Cahier de Semaine (mat/primaire) ·
//   7. Cahier de Texte (secondaire) · 8. Matériel
//   Shell : GET /pedagogy/teacher-profiles + /pedagogy/teacher-class-assignments
//   Piste anglophone (production-en) : mêmes endpoints, libellés EN.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogySpaceTab extends ConsumerStatefulWidget {
  const PedagogySpaceTab({super.key, this.isEnglishTrack = false});

  /// Piste anglophone (`/app/pedagogy/production-en`) — mêmes endpoints,
  /// libellés du workspace EN.
  final bool isEnglishTrack;

  @override
  ConsumerState<PedagogySpaceTab> createState() => _PedagogySpaceTabState();
}

class _PedagogySpaceTabState extends ConsumerState<PedagogySpaceTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  bool _secondaryOnly = false;
  // ⭐ 2026-12-12 — parité web (PedagogicalSpaceWorkspace) : accès global
  //    (promoteur / rôles plateforme / SCHOOL_OWNER) — voit TOUS les onglets
  //    et TOUTES les classes sans profil enseignant lié.
  bool _globalAccess = false;
  String _subTab = 'classes';
  // ⭐ 2026-12-14 — construction PARESSEUSE des sous-onglets : chaque vue
  //    n'est construite qu'à sa première visite (l'état reste conservé via
  //    IndexedStack ensuite). L'ancien IndexedStack construisait LES 8 vues
  //    d'emblée → les POST get-or-create (registre, cahier journal) partaient
  //    SANS classe sélectionnée dès l'ouverture du module → toast rouge
  //    d'erreur systématique au clic (retour direction).
  final Set<String> _visited = <String>{'classes'};
  PedaProfileFull? _profile;
  List<PedaMyClass> _classes = const <PedaMyClass>[];

  List<(String, String)> get _tabs {
    final bool en = widget.isEnglishTrack;
    // Conditions exactes du web (ALL_TABS + filtre :196-204) :
    //   • onglets mat/primaire visibles si NIVEAU mat/prima OU accès global ;
    //   • Cahier de Texte (secondaire-only) visible si secondaire OU global.
    // ⭐ 2026-12-11 — libellés EXACTS du web (PedagogicalSpaceWorkspace.tsx
    //    FR + PedagogicalSpaceWorkspaceEN.tsx EN) : parité 100 % des onglets.
    // ⭐ 2026-12-15 (retour promoteur) — l'école doit POSÉDER le secondaire :
    //    si le secondaire n'est pas activé dans l'établissement, l'onglet
    //    Cahier de Texte ne s'affiche PAS, même pour la direction (règle web
    //    schoolHasSecondary — « tant au niveau web qu'au niveau mobile »).
    final bool matPriVisible = !_secondaryOnly || _globalAccess;
    final bool secondaryVisible = (_secondaryOnly || _globalAccess) &&
        pedaSchoolHasSecondary(ref);
    return <(String, String)>[
      ('classes', en ? 'My Classes' : 'Mes Classes'),
      ('attendance', en ? 'Attendance' : 'Appel'),
      if (matPriVisible) ('registre', en ? 'Attendance Register' : 'Registre d\u2019Appel'),
      if (matPriVisible) ('planning', en ? 'Scheme of Work' : 'Planification mensuelle'),
      if (matPriVisible)
        ('journal',
            en ? 'Weekly Record of Work' : 'Cahier Journal & Fiches Pédagogiques'),
      if (matPriVisible) ('weekly', en ? 'Weekly Log' : 'Cahier de Semaine'),
      if (secondaryVisible) ('cahier-texte', en ? 'Text Log' : 'Cahier de Texte'),
      ('materiel', en ? 'Materials' : 'Matériel'),
    ];
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // ⭐ FIX « aucune classe assignée » / onglets vides (retour direction
      //    2026-12-12) : l'année scolaire était lue de façon SYNCHRONE —
      //    si la résolution réseau n'était pas terminée, yearId valait null
      //    et tous les onglets s'affichaient vides sans message. On ATTEND
      //    maintenant la résolution (miroir AcademicYearContext web).
      final AcademicYearState ys = await ensureAcademicYearFrom(ref);
      final String? yearId = ys.yearId ?? pedaAcademicYearId(ref);
      final String? userId = pedaUserId(ref);
      if (yearId == null || yearId.isEmpty || userId == null || userId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
      final PedagogyRepository repo = _repo!;
      final PedagogyApi2 api = _api!;
      final List<PedaProfileFull> profiles = await api.teacherProfilesFull(yearId);
      // ⭐ 2026-12-12 — CORRECTION DU BUG « Aucun profil enseignant trouvé »
      //    (gros nœud du module Pédagogie) : le mobile comparait
      //    p.teacherId == users.id — deux tables DIFFÉRENTES (Teacher ≠ User),
      //    le match échouait systématiquement. PARITÉ WEB exacte
      //    (PedagogicalSpaceWorkspace lignes 245-250) :
      //    p.userId === user.id (non exposé par l'API) ||
      //    teacher.email === user.email (comparaison insensible à la casse) ||
      //    teacher.matricule === user.matricule.
      final AuthState authState = ref.read(authControllerProvider);
      final String userEmail = (authState.user?.email ?? '').trim().toLowerCase();
      PedaProfileFull? mine;
      if (userEmail.isNotEmpty) {
        mine = profiles
            .where((PedaProfileFull p) =>
                (p.teacherEmail ?? '').trim().toLowerCase() == userEmail)
            .firstOrNull;
      }
      mine ??= profiles
          .where((PedaProfileFull p) =>
              p.teacherId != null && p.teacherId == pedaUserId(ref))
          .firstOrNull;
      // ⭐ 2026-12-12 — parité web (hasGlobalAccess, PedagogicalSpaceWorkspace
      //    :162-176 + backend resolveTeacherFilter) : un promoteur / directeur
      //    / rôle plateforme N'A PAS BESOIN d'un profil enseignant. Sans profil
      //    lié, on continue avec l'id USER : le backend /pedagogy-space/*
      //    bascule en mode « all » et renvoie TOUTES les classes du tenant.
      _globalAccess = pedaGlobalAccess(ref);
      final List<PedaMyClass> classes =
          await repo.myClasses(mine?.teacherId ?? userId, yearId);
      if (!mounted) return;
      setState(() {
        _profile = mine; // peut rester null en accès global (parité web)
        _classes = classes;
        // ⭐ 2026-12-14 — Détection secondaire-only (parité web
        //    PedagogicalSpaceWorkspace :146-187) en 3 paliers :
        //    1. accès global (promoteur/plateforme/SCHOOL_OWNER) → TOUS les
        //       onglets, aucune condition ;
        //    2. enseignant AVEC profil → niveau du profil (approximation du
        //       sélecteur de niveau du header web, inchangé) ;
        //    3. SANS profil Teacher (directeur mat/pri, directeur secondaire,
        //       piste anglophone…) → périmètre serveur UserScope, miroir du
        //       fallback web (:176-187 : accreditations / scope bootstrap) —
        //       si TOUS les niveaux du périmètre sont SECOND/COLLEGE/LYCEE →
        //       onglets mat/pri masqués + Cahier de Texte affiché ; un
        //       directeur MATERNELLE+PRIMAIRE n'est PAS secondaire. Avant :
        //       un directeur sans profil voyait les onglets mat/pri mais
        //       JAMAIS le Cahier de Texte — inverse du web pour un directeur
        //       du secondaire.
        final String code =
            '${mine?.schoolLevelCode ?? ''} ${mine?.schoolLevelName ?? ''}'.toUpperCase();
        _secondaryOnly = false;
        if (!_globalAccess) {
          if (mine != null && code.trim().isNotEmpty) {
            _secondaryOnly =
                !code.contains('MATERN') && !code.contains('PRIMA');
          } else {
            _secondaryOnly = pedaSecondaryOnly(ref);
          }
        }
        if (!_tabs.any(((String, String) t) => t.$1 == _subTab)) {
          _subTab = 'classes';
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    // ⭐ 2026-12-12 — parité web (hasGlobalAccess) : le garde « Aucun profil
    //    enseignant trouvé » ne s'applique QU'aux comptes non-globaux réellement
    //    sans profil. Un promoteur/directeur global continue sans profil.
    if (_profile == null && !_globalAccess) {
      return PedaEmptyState(
        message: widget.isEnglishTrack
            ? 'No teacher profile found. Your account is not linked to a '
                'teacher profile. Contact the administration.'
            : 'Aucun profil enseignant trouvé — Votre compte n\u2019est pas lié '
                'à un profil enseignant. Contactez l\u2019administration.',
        icon: Icons.person_off_outlined,
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: _tabs,
            active: _subTab,
            onSelect: (String id) => setState(() {
              _visited.add(id);
              _subTab = id;
            }),
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  Widget _content() {
    // ⭐ FIX « ça n'affiche rien après un changement d'onglet » (retour
    //    direction 2026-12-12) : les sous-vues étaient RECRÉES à chaque
    //    switch (un `switch` au lieu d'un IndexedStack) — chaque onglet
    //    repartait de son chargement (parfois vide pendant le fetch). Le
    //    pattern éprouvé (commit vie scolaire 64a72fae6) : IndexedStack
    //    conserve l'état de CHAQUE onglet et rend le contenu instantané.
    // ⭐ 2026-12-14 — + construction PARESSEUSE : seules les vues DÉJÀ
    //    visitées sont construites (fin du toast d'erreur à l'ouverture, cf.
    //    _visited).
    final List<Widget> children = <Widget>[
      for (final (String, String) t in _tabs)
        _visited.contains(t.$1)
            ? _buildTabBody(t.$1)
            : const SizedBox.shrink(),
    ];
    final int index =
        _tabs.indexWhere(((String, String) t) => t.$1 == _subTab);
    return IndexedStack(index: index < 0 ? 0 : index, children: children);
  }

  Widget _buildTabBody(String id) {
    switch (id) {
      case 'classes':
        return _classesView();
      case 'attendance':
        return _attendanceView();
      case 'registre':
        return PedagogyRegistersView(api: _api!, profile: _profile, reload: _load);
      case 'planning':
        // ⭐ 2026-12-14 (parité piste anglophone web) — en piste EN l'onglet
        //    « Scheme of Work » affiche la GRILLE EN dédiée (terms × 12
        //    semaines × 5 colonnes, documentType=SCHEME_OF_WORK), pas la
        //    planification mensuelle FR.
        if (widget.isEnglishTrack) {
          return PedagogySowEnView(
            api: _api!,
            profile: _profile,
            reload: _load,
            isDirector: _globalAccess,
          );
        }
        return PedagogyPlanningView(
          api: _api!,
          profile: _profile,
          reload: _load,
          // ⭐ Parité web (:391 isDirector={hasGlobalAccess}) : en accès global
          //    la planification mensuelle propose la liste complète des classes.
          isDirector: _globalAccess,
        );
      case 'journal':
        // ⭐ EN : « Weekly Record of Work » — CONTENEUR web 2 sous-onglets
        //    (Weekly Record of Work / Catalogue, CahierJournalFichesContainer
        //    EN l.40-113) : l'ancien montage du document seul laissait la
        //    piste anglophone SANS catalogue.
        if (widget.isEnglishTrack) {
          return PedagogyWeeklyRecordEnContainer(
            api: _api!,
            profile: _profile,
            reload: _load,
            isDirector: _globalAccess,
          );
        }
        return PedagogyJournalContainer(api: _api!, profile: _profile, reload: _load);
      case 'weekly':
        return PedagogySemainierView(api: _api!, profile: _profile, reload: _load);
      case 'cahier-texte':
        return _cahierTextView();
      case 'materiel':
        return _materialsView();
      default:
        return _classesView();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 1. MES CLASSES — VRAI TABLEAU PROFESSIONNEL (retour direction
  //    2026-12-12 : « un vrai tableau professionnel avec des séparations
  //    claires et nettes, tout est fait par colonne comme le web »).
  //    Miroir MyClassesTab.tsx : tableau colonne (Classe, Niveau, Effectif,
  //    Garçons, Filles, Matières) → fiche détail (stats + matières +
  //    tableau élèves N°/Nom/Matricule/Sexe — mêmes colonnes que le web).
  // ═════════════════════════════════════════════════════════════════════════
  Widget _classesView() {
    final bool en = widget.isEnglishTrack;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  en ? 'My Classes' : 'Mes Classes',
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaStatusBadge(
                label: '${_classes.length} ${en ? 'assigned class(es)' : 'classe(s) assignée(s)'}',
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_classes.isEmpty)
            PedaEmptyState(
              message: en
                  ? 'No assigned class — Contact the administration to receive '
                      'class assignments.'
                  : 'Aucune classe assignée — Contactez l\u2019administration pour '
                      'recevoir des affectations de classe.',
              icon: Icons.class_outlined,
            )
          else
            WebTable(
              columns: <HelmColumn>[
                HelmColumn(en ? 'Class' : 'Classe'),
                HelmColumn(en ? 'Level' : 'Niveau'),
                HelmColumn(en ? 'Students' : 'Effectif', numeric: true),
                HelmColumn(en ? 'Boys' : 'Garçons', numeric: true),
                HelmColumn(en ? 'Girls' : 'Filles', numeric: true),
                HelmColumn(en ? 'Subjects' : 'Matières', numeric: true),
                HelmColumn(en ? 'Detail' : 'Détail'),
              ],
              rows: <HelmRowData>[
                for (final PedaMyClass c in _classes)
                  HelmRowData(
                    onTap: () => _showClassDetail(c),
                    cells: <Widget>[
                      // Classe — colonne principale, libellé complet (jamais tronqué)
                      Text(
                        c.className ?? '—',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900),
                      ),
                      // Niveau — pastille douce (miroir badge web schoolLevelName)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          (c.schoolLevelName?.isNotEmpty ?? false)
                              ? c.schoolLevelName!
                              : '—',
                          style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.navy700),
                        ),
                      ),
                      // Effectif / Garçons / Filles — colonnes numériques
                      Text(
                        '${c.studentsCount}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900),
                      ),
                      Text(
                        '${c.boys}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF0E7490)),
                      ),
                      Text(
                        '${c.girls}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF9F1239)),
                      ),
                      // Matières — même règle que le web : premières puces + « +N »
                      Text(
                        c.subjects.isEmpty
                            ? '—'
                            : c.subjects.length <= 3
                                ? c.subjects.map((PedaMyClassSubject s) => s.name).join(', ')
                                : '${c.subjects.take(3).map((PedaMyClassSubject s) => s.name).join(', ')} +${c.subjects.length - 3}',
                        style: const TextStyle(
                            fontSize: 10.5, color: HelmPalette.graphite700),
                      ),
                      // Détail — même affordance que la carte web (clic)
                      const Icon(Icons.chevron_right,
                          size: 18, color: HelmPalette.graphite500),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// Fiche détail d'une classe (miroir vue détail MyClassesTab web) :
  /// stats effectifs + matières + TABLEAU ÉLÈVES (N°, Nom, Matricule, Sexe).
  /// ⭐ 2026-12-23 — colonne « Modifier » : correction de la fiche élève
  ///    (nom, prénom, sexe + noms et contacts des parents) persistée en base.
  void _showClassDetail(PedaMyClass c) {
    final bool en = widget.isEnglishTrack;
    // ⭐ Demande direction (2026-12-14) : élèves en ordre alphabétique —
    //    parité web MyClassesTab (`lastName firstName`, tri client, pli
    //    accentuel pour é/è/ï… comme localeCompare('fr')).
    final List<PedaMyClassStudent> sortedStudents = c.students.toList()
      ..sort((PedaMyClassStudent a, PedaMyClassStudent b) => _foldFr(a.name)
          .compareTo(_foldFr(b.name)));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.92,
        minChildSize: 0.6,
        maxChildSize: 0.95,
        builder: (BuildContext bctx, ScrollController scroll) => Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // ── Poignée + en-tête (comme la carte détail web) ──
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: HelmPalette.borderInput,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(Icons.groups_outlined,
                        size: 19, color: HelmPalette.navy700),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          c.className ?? 'Classe',
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900),
                        ),
                        Text(
                          c.schoolLevelName ?? '',
                          style: const TextStyle(
                              fontSize: 11, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // ── 3 cartes effectifs (Total / Garçons / Filles) — miroir web ──
              Row(
                children: <Widget>[
                  _statCell(en ? 'Total' : 'Total',
                      '${c.studentsCount}', HelmPalette.navy700),
                  const SizedBox(width: 8),
                  _statCell(en ? 'Boys' : 'Garçons', '${c.boys}',
                      const Color(0xFF0E7490)),
                  const SizedBox(width: 8),
                  _statCell(en ? 'Girls' : 'Filles', '${c.girls}',
                      const Color(0xFF9F1239)),
                ],
              ),
              // ── Matières (puces complètes — miroir web) ──
              if (c.subjects.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  en ? 'Subjects' : 'Matières enseignées',
                  style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                      color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: <Widget>[
                    for (final PedaMyClassSubject s in c.subjects)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${s.name} (${s.weeklyHours}h/sem)',
                          style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              // ── Tableau élèves (WebTable — séparations nettes, scroll
              //    horizontal natif, mêmes colonnes que le web) ──
              Text(
                '${en ? 'Students' : 'Élèves'} (${c.students.length})',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                    color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.only(bottom: 24),
                  children: <Widget>[
                    // ⭐ Demande direction (2026-12-14) : élèves listés par
                    //    ordre ALPHABÉTIQUE — parité web MyClassesTab
                    //    (`lastName firstName`, pli accentuel type fr).
                    WebTable(
                      emptyMessage:
                          en ? 'No student in this class' : 'Aucun élève dans cette classe',
                      columns: const <HelmColumn>[
                        HelmColumn('N°', numeric: true),
                        HelmColumn('Nom'),
                        HelmColumn('Matricule'),
                        HelmColumn('Sexe'),
                        HelmColumn(''),
                      ],
                      rows: <HelmRowData>[
                        for (int i = 0; i < c.students.length; i++)
                          HelmRowData(
                            // ⭐ 2026-12-23 — tap ligne OU bouton crayon →
                            //    modal « Corriger la fiche élève ».
                            showCheckbox: false,
                            onTap: () => _openStudentRecordEdit(c, sortedStudents[i]),
                            cells: <Widget>[
                              Text(
                                '${i + 1}',
                                style: const TextStyle(
                                    fontSize: 11, color: HelmPalette.graphite500),
                              ),
                              Text(
                                sortedStudents[i].name ?? '—',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: HelmPalette.graphite900),
                              ),
                              Text(
                                sortedStudents[i].matricule ?? '—',
                                style: const TextStyle(
                                    fontSize: 10.5,
                                    fontFamily: 'monospace',
                                    color: HelmPalette.graphite500),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: (sortedStudents[i].gender ?? '') == 'F'
                                      ? const Color(0xFFFCE7F3)
                                      : const Color(0xFFCFFAFE),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  sortedStudents[i].gender ?? '—',
                                  style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: (sortedStudents[i].gender ?? '') == 'F'
                                          ? const Color(0xFF9F1239)
                                          : const Color(0xFF0E7490)),
                                ),
                              ),
                              IconButton(
                                tooltip: en ? 'Edit student' : 'Modifier l\u2019élève',
                                visualDensity: VisualDensity.compact,
                                iconSize: 17,
                                onPressed: () =>
                                    _openStudentRecordEdit(c, sortedStudents[i]),
                                icon: const Icon(Icons.edit_outlined,
                                    color: HelmPalette.navy700),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// ⭐ 2026-12-23 (demande promoteur) — ouvre le modal « Corriger la fiche
  ///    élève » depuis Mes classes (bouton Modifier / tap ligne). Après un
  ///    enregistrement réussi : toast, rechargement des classes (noms/sexe à
  ///    jour partout) puis ré-ouverture de la fiche détail sur les données
  ///    fraîches (les modèles sont immuables — pas de mutation in place).
  Future<void> _openStudentRecordEdit(PedaMyClass c, PedaMyClassStudent s) async {
    final bool en = widget.isEnglishTrack;
    final StudentRecordEditResult? res = await showStudentRecordEditDialog(
      context,
      ref: ref,
      studentId: s.studentId,
      studentName: s.name ?? '',
      matricule: s.matricule,
    );
    if (!mounted) return;
    if (res == null) return; // annulé — rien à faire
    final int changes = res.savedPhones + res.savedGuardianNames + (res.createdGuardian ? 1 : 0);
    pedaToast(
      context,
      en
          ? 'Student record updated — saved to database'
          : (res.createdGuardian
              ? 'Fiche élève mise à jour et parent ajouté — enregistré en base'
              : changes > 0
                  ? 'Fiche élève mise à jour (identité, parents, contacts) — enregistré en base'
                  : 'Fiche élève enregistrée en base'),
      error: false,
    );
    // La fiche détail affiche l'objet immuable `c` : on ferme, on recharge,
    // puis on la rouvre sur les données fraîches (nouveau nom/sexe visibles).
    Navigator.of(context).pop();
    await _load();
    if (!mounted) return;
    PedaMyClass updated = c;
    for (final PedaMyClass k in _classes) {
      if (k.id == c.id) {
        updated = k;
        break;
      }
    }
    _showClassDetail(updated);
  }

  Widget _statCell(String label, String value, Color fg) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Column(
          children: <Widget>[
            Text(value,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900, color: fg)),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(
                    fontSize: 9.5, color: HelmPalette.graphite500)),
          ],
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. APPEL — appel journalier avec auto-save 5 s (parité exacte du web)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _attendanceView() {
    // ⭐ FIX « aucune classe assignée » (onglet Appel) : le teacherId RÉSOLU
    //    du profil (match email — parité web) est transmis ; l'ancien code
    //    envoyait user.id (User ≠ Teacher) → /pedagogy-space/my-classes
    //    répondait vide.
    return PedagogyAttendanceView(
        api: _api!, teacherId: _profile?.teacherId, reload: _load);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 7. CAHIER DE TEXTE (secondaire)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _cahierTextView() {
    return PedagogyCahierTexteView(
        api: _api!, teacherId: _profile?.teacherId, reload: _load);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 8. MATÉRIEL — vue enseignant (TeacherMaterialsWorkspace.tsx)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _materialsView() {
    return PedagogyTeacherMaterialsView(
        api: _api!, teacherId: _profile?.teacherId);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Vue Appel journalier (AttendanceTab.tsx) — chips PM/AM/EM/PS/AS/ES,
// auto-save 5 s, stats matin/après-midi/retards.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyAttendanceView extends ConsumerStatefulWidget {
  const PedagogyAttendanceView({
    super.key,
    required this.api,
    this.teacherId,
    required this.reload,
  });

  final PedagogyApi2 api;

  /// Teacher.id résolu par le shell (match email/matrice — parité web).
  /// null → repli sur user.id (comportement historique).
  final String? teacherId;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyAttendanceView> createState() =>
      _PedagogyAttendanceViewState();
}

class _PedagogyAttendanceViewState extends ConsumerState<PedagogyAttendanceView> {
  bool _loading = true;
  bool _busy = false;
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  DateTime _date = DateTime.now();
  List<PedaAttendanceRow> _students = const <PedaAttendanceRow>[];
  bool _dirty = false;
  String _saveState = ''; // '' | saving | saved:HH:MM:SS | error
  Timer? _autoSaveTimer;

  @override
  void initState() {
    super.initState();
    _load();
    // Auto-save 5 s (parité web AttendanceTab.tsx).
    _autoSaveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) _tickAutosave();
    });
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // ⭐ FIX « aucune classe assignée » : teacherId du PROFIL prioritaire
    //    (parité web AttendanceTab) + attente de l'année scolaire résolue
    //    (miroir AcademicYearContext web).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? pedaAcademicYearId(ref);
    final String? userId = widget.teacherId ?? pedaUserId(ref);
    if (yearId == null || userId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': userId, 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) await _loadAttendance();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadAttendance() async {
    if (_classId == null) return;
    final String date = _date.toIso8601String().substring(0, 10);
    // ⭐ 2026-12-14 — PARITÉ WEB (service.ts:711-736) : l'API renvoie un
    //    TABLEAU NU d'élèves. L'ancienne extraction ne lisait que des clés
    //    Map ('students'/'records'/'data') → liste toujours vide →
    //    « Aucun élève dans cette classe ». On accepte List d'abord, puis
    //    les clés Map pour compatibilité descendante.
    final dynamic res = await widget.api.attendanceFor(_classId!, date);
    if (!mounted) return;
    final dynamic list = res is List
        ? res
        : (res is Map<String, dynamic>
            ? (res['students'] ?? res['records'] ?? res['data'])
            : null);
    final List<Map<String, dynamic>> rows = list is List
        ? list.whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    setState(() {
      _students = rows.map(PedaAttendanceRow.fromJson).toList();
      _dirty = false;
    });
  }

  // ── Auto-save toutes les 5 s si dirty (parité web) ──
  Future<void> _tickAutosave() async {
    if (!_dirty || _busy) return;
    await _save(silent: true);
  }

  Future<void> _save({bool silent = false}) async {
    if (_classId == null || _students.isEmpty) return;
    setState(() => _saveState = 'saving');
    try {
      await widget.api.saveAttendance(<String, dynamic>{
        'academicYearId': pedaAcademicYearId(ref),
        'classId': _classId,
        'date': _date.toIso8601String().substring(0, 10),
        'records': _students.map((PedaAttendanceRow s) => s.toRecord()).toList(),
      });
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _saveState =
            'saved:${DateTime.now().toIso8601String().substring(11, 19)}';
      });
      if (!silent) pedaToast(context, 'Appel enregistré');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saveState = 'error');
      if (!silent) pedaToast(context, '$e', error: true);
    }
  }

  void _set(int idx, String field, String value) {
    setState(() {
      final PedaAttendanceRow s = _students[idx];
      _students[idx] = field == 'morning'
          ? PedaAttendanceRow(
              studentId: s.studentId, name: s.name, matricule: s.matricule,
              gender: s.gender, morningStatus: value,
              afternoonStatus: s.afternoonStatus, eveningStatus: s.eveningStatus,
              late: s.late, notes: s.notes)
          : PedaAttendanceRow(
              studentId: s.studentId, name: s.name, matricule: s.matricule,
              gender: s.gender, morningStatus: s.morningStatus,
              afternoonStatus: value, eveningStatus: s.eveningStatus,
              late: s.late, notes: s.notes);
      _dirty = true;
    });
  }

  void _markAllPresent() {
    setState(() {
      _students = _students
          .map((PedaAttendanceRow s) => PedaAttendanceRow(
              studentId: s.studentId, name: s.name, matricule: s.matricule,
              gender: s.gender, morningStatus: 'PM',
              afternoonStatus: 'PS', eveningStatus: s.eveningStatus,
              late: false, notes: s.notes))
          .toList();
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement de l\u2019appel…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée — l\u2019appel journalier nécessite au '
            'moins une classe assignée.',
        icon: Icons.class_outlined,
      );
    }
    // ⭐ 2026-12-14 — stats via codes CANONIQUES (l'API renvoie
    //    PRESENT/ABSENT/EXCUSED, pas PM/AM — les compteurs restaient à 0).
    final int mPresent = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.morningStatus) == 'PRESENT')
        .length;
    final int mAbsent = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.morningStatus) == 'ABSENT')
        .length;
    final int mExcused = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.morningStatus) == 'EXCUSED')
        .length;
    final int aPresent = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.afternoonStatus) == 'PRESENT')
        .length;
    final int aAbsent = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.afternoonStatus) == 'ABSENT')
        .length;
    final int aExcused = _students
        .where((PedaAttendanceRow s) =>
            pedaStatusCode(s.afternoonStatus) == 'EXCUSED')
        .length;
    final int lates = _students.where((PedaAttendanceRow s) => s.late).length;
    return RefreshIndicator(
      onRefresh: _load,
      child: Column(
        children: <Widget>[
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: <Widget>[
                // ⭐ 2026-12-14 — PANNEAU UNIQUE (parité web AttendanceTab) :
                //    titre + badge + sélecteurs + boutons + tableau dans UNE
                //    SEULE carte (retour direction : sélecteurs « dans un
                //    autre conteneur » = pas professionnel).
                PedaPanel(
                  title: 'Appel Journalier',
                  trailing: _saveBadge(),
                  controls: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: PedaDropdown(
                              label: 'Classe',
                              value: _classId,
                              items: _classes
                                  .map((PedaMyClass c) =>
                                      ((c.classId ?? c.id),
                                              '${c.className} (${c.studentsCount} élèves)')
                                          as (String, String))
                                  .toList(),
                              onChanged: (String? v) async {
                                setState(() => _classId = v);
                                await _loadAttendance();
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: PedaField(
                              label: 'Date',
                              initialValue:
                                  _date.toIso8601String().substring(0, 10),
                              onChanged: (String v) async {
                                try {
                                  _date = DateTime.parse(v);
                                  await _loadAttendance();
                                } catch (_) {}
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          PedaButton(
                            label: 'Tous présents',
                            icon: Icons.check_circle_outline_rounded,
                            small: true,
                            bg: const Color(0xFF0E9F6E),
                            onPressed: _markAllPresent,
                          ),
                          PedaButton(
                            label: 'Enregistrer',
                            icon: Icons.save_outlined,
                            small: true,
                            busy: _busy,
                            onPressed: () => _save(),
                          ),
                        ],
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // ── Chips stats (matin / après-midi / retards) ──
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          _statChip(
                              'Matin: $mPresent présents, $mAbsent absents, $mExcused excusés',
                              const Color(0xFFFEF3C7),
                              const Color(0xFF92400E)),
                          _statChip(
                              'Après-midi: $aPresent présents, $aAbsent absents, $aExcused excusés',
                              const Color(0xFFEDE9FE),
                              const Color(0xFF5B21B6)),
                          _statChip('$lates retard(s)',
                              const Color(0xFFFFF1F2), const Color(0xFF9F1239)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const PedaBanner(
                        text: 'Marquage : pour chaque élève, marquez le matin '
                            '(PM/AM/EM) et l\u2019après-midi (PS/AS/ES). '
                            'EM/ES = Excusé.',
                        icon: Icons.info_outline_rounded,
                      ),
                      const SizedBox(height: 12),
                      if (_students.isEmpty)
                        const PedaEmptyState(
                          message: 'Aucun élève dans cette classe.',
                          icon: Icons.people_outline_rounded,
                        )
                      else
                        ..._students.asMap().entries.map(
                              (MapEntry<int, PedaAttendanceRow> e) =>
                                  _attendanceRow(e.key, e.value),
                            ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statChip(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(text,
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fg)),
    );
  }

  Widget _saveBadge() {
    if (_saveState == 'saving') {
      return const PedaStatusBadge(
          label: 'Enregistrement…', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800);
    }
    if (_saveState.startsWith('saved:')) {
      return PedaStatusBadge(
          label: 'Enregistré à ${_saveState.split(':')[1]}',
          bg: const Color(0xFFDCFCE7),
          fg: const Color(0xFF166534));
    }
    if (_saveState == 'error') {
      return const PedaStatusBadge(
          label: 'Erreur — réessayer', bg: Color(0xFFFFF1F2), fg: Color(0xFF9F1239));
    }
    return const PedaStatusBadge(
        label: 'Auto-save actif (5s)', bg: Color(0xFFF1F5F9), fg: Color(0xFF64748B));
  }

  Widget _attendanceRow(int idx, PedaAttendanceRow s) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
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
                  '${idx + 1}. ${s.name ?? 'Élève'}${s.late ? ' · ⏰ retard' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900),
                ),
              ),
              InkWell(
                onTap: () => setState(() {
                  _students[idx] = PedaAttendanceRow(
                      studentId: s.studentId, name: s.name, matricule: s.matricule,
                      gender: s.gender, morningStatus: s.morningStatus,
                      afternoonStatus: s.afternoonStatus, eveningStatus: s.eveningStatus,
                      late: !s.late, notes: s.notes);
                  _dirty = true;
                }),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: s.late
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('⏰',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: s.late
                              ? const Color(0xFFB45309)
                              : const Color(0xFF94A3B8))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              Expanded(
                child: _markGroup(idx, 'morning', s.morningStatus,
                    <(String, String, Color)>[
                      ('PM', 'Présent', const Color(0xFF0E9F6E)),
                      ('AM', 'Absent', const Color(0xFFE11D48)),
                      ('EM', 'Excusé', const Color(0xFF7C3AED)),
                    ]),
              ),
              Expanded(
                child: _markGroup(idx, 'afternoon', s.afternoonStatus,
                    <(String, String, Color)>[
                      ('PS', 'Présent', const Color(0xFF0E9F6E)),
                      ('AS', 'Absent', const Color(0xFFE11D48)),
                      ('ES', 'Excusé', const Color(0xFF7C3AED)),
                    ]),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _markGroup(int idx, String field, String current,
      List<(String, String, Color)> options) {
    return Wrap(
      spacing: 5,
      children: <Widget>[
        for (final (String code, String label, Color color) in options)
          InkWell(
            onTap: () => _set(idx, field, code),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                // ⭐ 2026-12-14 — comparaison canonique (l'API renvoie
                //    PRESENT/ABSENT/EXCUSED ; les chips manipulent PM/AM…).
                color: pedaStatusCode(current) == pedaStatusCode(code)
                    ? color
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: pedaStatusCode(current) == pedaStatusCode(code)
                        ? color
                        : HelmPalette.borderLight),
              ),
              child: Text(
                '$code · $label',
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: pedaStatusCode(current) == pedaStatusCode(code)
                        ? Colors.white
                        : HelmPalette.graphite700),
              ),
            ),
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Cahier de Texte (CahierDeTexteTab.tsx — secondaire)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyCahierTexteView extends ConsumerStatefulWidget {
  const PedagogyCahierTexteView({
    super.key,
    required this.api,
    this.teacherId,
    required this.reload,
  });

  final PedagogyApi2 api;

  /// Teacher.id résolu par le shell (parité web — User.id ≠ Teacher.id).
  final String? teacherId;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyCahierTexteView> createState() =>
      _PedagogyCahierTexteViewState();
}

class _PedagogyCahierTexteViewState extends ConsumerState<PedagogyCahierTexteView> {
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'journal';
  List<PedaMyClass> _classes = const <PedaMyClass>[];
  String? _classId;
  List<PedaCahierTexte> _entries = const <PedaCahierTexte>[];
  DateTime _weekStart = _mondayOf(DateTime.now());
  final Set<String> _openDays = <String>{'LUNDI'};

  static DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // ⭐ Parité web : teacherId du profil prioritaire + année scolaire
    //    attendue (miroir AcademicYearContext web).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? pedaAcademicYearId(ref);
    final String? userId = widget.teacherId ?? pedaUserId(ref);
    if (yearId == null || userId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final List<PedaMyClass> classes = await widget.api
          .getRaw('/pedagogy-space/my-classes',
              <String, dynamic>{'teacherId': userId, 'academicYearId': yearId})
          .then((dynamic d) => (d is List
              ? d.whereType<Map<String, dynamic>>().map(PedaMyClass.fromJson).toList()
              : const <PedaMyClass>[]));
      final List<PedaCahierTexte> entries = await widget.api.cahierTextes(
          yearId, userId, _classId);
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId ??= classes.isNotEmpty ? classes.first.classId : null;
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PedaCahierTexte> _entriesOf(String dayIso) {
    return _entries
        .where((PedaCahierTexte e) =>
            (e.lessonDate ?? '').startsWith(dayIso))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du cahier de texte…');
    }
    if (_classes.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe assignée — Le cahier de texte nécessite au '
            'moins une classe assignée.',
        icon: Icons.class_outlined,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (sous-onglets + sélecteur + nav
          //    semaine + contenu dans UNE SEULE carte, parité web).
          PedaPanel(
            title: 'Cahier de Texte',
            controls: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                PedaSubTabBar(
                  tabs: const <(String, String)>[
                    ('journal', 'Journal hebdomadaire'),
                    ('catalogue', 'Catalogue'),
                  ],
                  active: _subTab,
                  onSelect: (String id) => setState(() => _subTab = id),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: PedaDropdown(
                        label: 'Classe',
                        value: _classId,
                        items: _classes
                            .map((PedaMyClass c) =>
                                ((c.classId ?? c.id), '${c.className} (${c.studentsCount} élèves)') as (String, String))
                            .toList(),
                        onChanged: (String? v) async {
                          setState(() => _classId = v);
                          await _load();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                PedaBanner(
                  text: 'Signature auto-jointe — votre nom et votre signature '
                      'd\u2019enseignant sont attachés à chaque cours enregistré.',
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF166534),
                  icon: Icons.verified_outlined,
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
                        await _load();
                      },
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          'Semaine du ${pedaDate(_weekStart.toIso8601String())} au '
                          '${pedaDate(_weekStart.add(const Duration(days: 4)).toIso8601String())}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () async {
                        setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
                        await _load();
                      },
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (_subTab == 'journal')
                  ..._journal(context)
                else
                  _catalogueView(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _journal(BuildContext context) {
    final List<Widget> out = <Widget>[];
    for (int d = 0; d < 5; d++) {
      final DateTime day = _weekStart.add(Duration(days: d));
      final String dayIso = day.toIso8601String().substring(0, 10);
      final String dayName = kPedaWeekDays[d].toUpperCase();
      final List<PedaCahierTexte> entries = _entriesOf(dayIso);
      final bool open = _openDays.contains(dayName);
      out.add(Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Column(
          children: <Widget>[
            InkWell(
              onTap: () => setState(() {
                open ? _openDays.remove(dayName) : _openDays.add(dayName);
              }),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    Icon(
                        open
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_right_rounded,
                        size: 18,
                        color: HelmPalette.graphite500),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$dayName — ${pedaDate(dayIso)}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite900),
                      ),
                    ),
                    PedaStatusBadge(
                      label: '${entries.length} cours',
                      bg: entries.isEmpty
                          ? const Color(0xFFF1F5F9)
                          : const Color(0xFFDBEAFE),
                      fg: entries.isEmpty
                          ? const Color(0xFF64748B)
                          : HelmPalette.navy800,
                    ),
                  ],
                ),
              ),
            ),
            if (open) ...<Widget>[
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Text(
                    'Aucun cours enregistré pour ce jour. Cliquez sur '
                    '« Ajouter un cours » pour commencer.',
                    style: const TextStyle(
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                        color: HelmPalette.graphite500),
                  ),
                ),
              ...entries.map((PedaCahierTexte e) => _entryCard(context, e)),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Center(
                  child: PedaButton(
                    label: 'Ajouter un cours',
                    icon: Icons.add_rounded,
                    small: true,
                    onPressed: () => _courseModal(context, dayIso, null),
                  ),
                ),
              ),
            ],
          ],
        ),
      ));
    }
    return out;
  }

  Widget _entryCard(BuildContext context, PedaCahierTexte e) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  e.courseTitle ?? e.testTitle ?? 'Cours',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaIconBtn(
                icon: Icons.edit_outlined,
                size: 26,
                iconSize: 13,
                onPressed: () => _courseModal(
                    context, e.lessonDate ?? '', e),
              ),
              const SizedBox(width: 5),
              PedaIconBtn(
                icon: Icons.delete_outline_rounded,
                size: 26,
                iconSize: 13,
                color: const Color(0xFFE11D48),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => _deleteCourse(context, e),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '⏰ ${e.startTime ?? '—'} → ${e.endTime ?? '—'} · ${e.subjectName ?? 'Générale'}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w700, color: HelmPalette.navy700),
          ),
          if (e.content != null && e.content!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              e.content!,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5, height: 1.4, color: HelmPalette.graphite700),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '✍️ ${e.teacherName ?? 'Enseignant'} — signature auto-jointe',
            style: const TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: Color(0xFF166534)),
          ),
        ],
      ),
    );
  }

  Widget _catalogueView() {
    // Groupé par jour, tous les cours de l'année.
    final Map<String, List<PedaCahierTexte>> byDate = <String, List<PedaCahierTexte>>{};
    for (final PedaCahierTexte e in _entries) {
      final String k = (e.lessonDate ?? '—').substring(0, 10);
      byDate.putIfAbsent(k, () => <PedaCahierTexte>[]).add(e);
    }
    final List<String> keys = byDate.keys.toList()..sort((String a, String b) => b.compareTo(a));
    if (keys.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucun cours enregistré pour l\u2019année.',
        icon: Icons.menu_book_outlined,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PedaSectionHeader(title: 'Catalogue des cours'),
        ...keys.map((String k) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${kPedaWeekDays[DateTime.parse(k).weekday - 1]} ${pedaDate(k)}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.navy700),
                  ),
                  const SizedBox(height: 4),
                  ...byDate[k]!.map((PedaCahierTexte e) => _entryCard(context, e)),
                ],
              ),
            )),
      ],
    );
  }

  /// Modal « Nouveau cours » / édition inline.
  Future<void> _courseModal(
      BuildContext context, String dayIso, PedaCahierTexte? existing) async {
    final TextEditingController titleCtrl = TextEditingController(
        text: existing?.courseTitle ?? existing?.testTitle ?? '');
    final TextEditingController startCtrl =
        TextEditingController(text: existing?.startTime ?? '08:00');
    final TextEditingController endCtrl =
        TextEditingController(text: existing?.endTime ?? '10:00');
    final TextEditingController contentCtrl =
        TextEditingController(text: existing?.content ?? '');
    String? subjectName = existing?.subjectName;
    await pedaSheet<void>(
      context,
      title: existing == null ? 'Nouveau cours' : 'Modifier le cours',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          children: <Widget>[
            PedaField(
              label: 'Titre du cours *',
              controller: titleCtrl,
              hint: 'Ex: Chapitre 3 — Les équations du second degré',
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Matière',
              value: subjectName,
              items: <(String, String)>[
                const ('', '— Générale —'),
                ...(_sectionLinksOf())
                    .map((PedaLinkFull l) =>
                        (l.subjectName ?? '—', l.subjectName ?? '—') as (String, String)),
              ],
              onChanged: (String? v) => setModal(() => subjectName = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: 'Heure début *',
                    controller: startCtrl,
                    hint: '08:00',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PedaField(
                    label: 'Heure fin *',
                    controller: endCtrl,
                    hint: '10:00',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Contenu du cours',
              controller: contentCtrl,
              maxLines: 5,
              hint: 'Chapitres, notions abordées, exercices...',
            ),
            const SizedBox(height: 8),
            const PedaBanner(
              text: 'Auto-attach : votre nom et votre signature '
                  'd\u2019enseignant seront joints au cours.',
              icon: Icons.verified_outlined,
            ),
          ],
        ),
      ),
      actions: (ctx) => Row(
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
            label: existing == null ? 'Enregistrer le cours' : 'Enregistrer',
            busy: _busy,
            onPressed: () async {
              if (titleCtrl.text.trim().isEmpty) {
                pedaToast(ctx, 'Titre obligatoire', error: true);
                return;
              }
              final String? yearId = pedaAcademicYearId(ref);
              final String? userId = pedaUserId(ref);
              if (yearId == null || userId == null) return;
              setState(() => _busy = true);
              try {
                final Map<String, dynamic> body = <String, dynamic>{
                  'academicYearId': yearId,
                  'teacherId': userId,
                  'classId': _classId,
                  'testType': 'JOURNAL',
                  'testTitle': titleCtrl.text.trim(),
                  'testNumber': 1,
                  'courseTitle': titleCtrl.text.trim(),
                  'startTime': startCtrl.text.trim(),
                  'endTime': endCtrl.text.trim(),
                  'content': contentCtrl.text.trim(),
                  'lessonDate': dayIso,
                  'testDate': dayIso,
                };
                if (existing == null) {
                  await widget.api.createCahierTexte(body);
                  if (mounted) pedaToast(context, 'Cours enregistré');
                } else {
                  await widget.api.updateCahierTexte(existing.id,
                      body);
                  if (mounted) pedaToast(context, 'Cours mis à jour');
                }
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
    );
  }

  List<PedaLinkFull> _sectionLinksOf() => const <PedaLinkFull>[];

  Future<void> _deleteCourse(BuildContext context, PedaCahierTexte e) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer le cours',
      message: 'Supprimer « ${e.courseTitle ?? e.testTitle ?? 'ce cours'} » ? '
          'Cette action est irréversible.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.api.deleteCahierTexte(e.id);
      if (mounted) pedaToast(context, 'Cours supprimé');
      _load();
    } catch (e2) {
      if (mounted) pedaToast(context, '$e2', error: true);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Matériel — vue enseignant (TeacherMaterialsWorkspace.tsx web) :
// réception (signature), déclaration des retours, envoi à la direction.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyTeacherMaterialsView extends ConsumerStatefulWidget {
  const PedagogyTeacherMaterialsView({super.key, required this.api, this.teacherId});

  final PedagogyApi2 api;

  /// Teacher.id résolu par le shell (parité web — User.id ≠ Teacher.id).
  final String? teacherId;

  @override
  ConsumerState<PedagogyTeacherMaterialsView> createState() =>
      _PedagogyTeacherMaterialsViewState();
}

class _PedagogyTeacherMaterialsViewState
    extends ConsumerState<PedagogyTeacherMaterialsView> {
  bool _loading = true;
  bool _busy = false;
  List<PedaMaterialAssign> _assignments = const <PedaMaterialAssign>[];
  bool _hasProfile = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // ⭐ Parité web : teacherId du profil prioritaire + année scolaire
    //    attendue (miroir AcademicYearContext web).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? pedaAcademicYearId(ref);
    final String? userId = widget.teacherId ?? pedaUserId(ref);
    if (yearId == null || userId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final Map<String, dynamic>? res =
          await widget.api.myMaterialAssignments(userId, yearId);
      if (!mounted) return;
      setState(() {
        _hasProfile = res?['hasTeacherProfile'] != false;
        final dynamic asg = res?['assignments'];
        _assignments = asg is List
            ? asg.whereType<Map<String, dynamic>>().map(PedaMaterialAssign.fromJson).toList()
            : const <PedaMaterialAssign>[];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _pending => _assignments
      .where((PedaMaterialAssign a) => a.returnStatus == 'PENDING' || a.returnStatus == 'REJECTED')
      .length;

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const PedaCenterLoader(message: 'Chargement du matériel…');
    }
    if (!_hasProfile) {
      return const PedaEmptyState(
        message: 'Aucun profil enseignant lié à votre compte.',
        icon: Icons.person_off_outlined,
      );
    }
    final int totalQty = _assignments.fold<int>(
        0, (int n, PedaMaterialAssign a) => n + a.quantity.toInt());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-14 — PANNEAU UNIQUE (titre + bouton déclaration + stats
          //    + cartes dans UNE SEULE carte, parité web
          //    TeacherMaterialsWorkspace : regroupement par catégorie).
          PedaPanel(
            title: 'Mon matériel pédagogique',
            trailing: PedaButton(
              label: 'Déclarer mes retours ($_pending)',
              icon: Icons.undo_rounded,
              small: true,
              bg: _pending > 0 ? const Color(0xFFB45309) : const Color(0xFF64748B),
              onPressed: _pending == 0 ? null : () => _submitModal(context),
            ),
            controls: Row(
              children: <Widget>[
                Expanded(
                  child: PedaStatCard(
                    label: 'À compléter',
                    value: '${_assignments.where((PedaMaterialAssign a) => a.returnStatus == 'PENDING').length}',
                    icon: Icons.edit_note_outlined,
                    bg: const Color(0xFFFEF3C7),
                    fg: const Color(0xFFB45309),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: PedaStatCard(
                    label: 'Soumis',
                    value: '${_assignments.where((PedaMaterialAssign a) => a.returnStatus == 'SUBMITTED').length}',
                    icon: Icons.send_outlined,
                    bg: const Color(0xFFDBEAFE),
                    fg: HelmPalette.navy800,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: PedaStatCard(
                    label: 'Validés',
                    value: '${_assignments.where((PedaMaterialAssign a) => a.returnStatus == 'VALIDATED').length}',
                    icon: Icons.check_circle_outline_rounded,
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: PedaStatCard(
                    label: 'Total',
                    value: '${_assignments.length}',
                    icon: Icons.inventory_2_outlined,
                    bg: const Color(0xFFEFF6FF),
                    fg: HelmPalette.navy700,
                  ),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_assignments.length} type(s) · $totalQty unité(s) au total',
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                if (_assignments.isEmpty)
                  const PedaEmptyState(
                    message: 'Aucun matériel ne vous a encore été distribué — La '
                        'direction vous affectera du matériel pédagogique en début '
                        'd\u2019année.',
                    icon: Icons.inventory_2_outlined,
                  )
                else
                  ..._assignments.map((PedaMaterialAssign a) => _assignmentCard(context, a)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _assignmentCard(BuildContext context, PedaMaterialAssign a) {
    final bool locked = a.returnStatus == 'SUBMITTED' || a.returnStatus == 'VALIDATED';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: a.returnStatus == 'REJECTED'
                ? const Color(0xFFE11D48).withValues(alpha: 0.5)
                : HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: pedaCellText(
                    '${a.materialName ?? '—'} [${a.materialCode ?? '—'}]'),
              ),
              _returnStatusBadge(a.returnStatus),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${a.className != null ? 'Classe : ${a.className} · ' : ''}'
            'Qté reçue ${a.quantity.toStringAsFixed(0)} · '
            '${a.conditionAtIssue ?? '—'}',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          if (a.rejectionReason != null && a.rejectionReason!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            PedaBanner(
              text: 'Refusé : ${a.rejectionReason}',
              bg: const Color(0xFFFFF1F2),
              fg: const Color(0xFF9F1239),
              icon: Icons.warning_amber_outlined,
            ),
          ],
          const SizedBox(height: 8),
          if (!locked) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextFormField(
                    initialValue: a.returnQuantity > 0
                        ? a.returnQuantity.toStringAsFixed(0)
                        : '',
                    keyboardType: TextInputType.number,
                    enabled: !locked,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Qté retournée',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                    ),
                    onChanged: (String v) async {
                      final num? q = num.tryParse(v);
                      if (q == null) return;
                      try {
                        await widget.api.patchMaterialReturn(
                            a.id, <String, dynamic>{'returnQuantity': q});
                      } catch (_) {}
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: a.returnCondition ?? '',
                    isExpanded: true,
                    style: const TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite900,
                        fontWeight: FontWeight.w700),
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'État',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                    ),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(value: '', child: Text('—')),
                      DropdownMenuItem<String>(value: 'NEUF', child: Text('Neuf')),
                      DropdownMenuItem<String>(value: 'BON', child: Text('Bon état')),
                      DropdownMenuItem<String>(value: 'USE', child: Text('Usé')),
                      DropdownMenuItem<String>(value: 'DAMAGED', child: Text('Endommagé')),
                      DropdownMenuItem<String>(value: 'PERDU', child: Text('Perdu')),
                    ],
                    onChanged: locked
                        ? null
                        : (String? v) async {
                            try {
                              await widget.api.patchMaterialReturn(a.id,
                                  <String, dynamic>{'returnCondition': v ?? ''});
                            } catch (_) {}
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            TextFormField(
              initialValue: a.returnNotes,
              enabled: !locked,
              maxLines: 2,
              style: const TextStyle(fontSize: 11),
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Notes',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(vertical: 8, horizontal: 8),
              ),
              onChanged: (String v) async {
                try {
                  await widget.api
                      .patchMaterialReturn(a.id, <String, dynamic>{'returnNotes': v});
                } catch (_) {}
              },
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: a.signed
                    ? Text(
                        '✓ Réception signée${a.signedAt != null ? ' le ${pedaDate(a.signedAt)}' : ''}',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF166534)))
                    : PedaButton(
                        label: 'Signer la réception',
                        icon: Icons.draw_rounded,
                        small: true,
                        bg: const Color(0xFF0E9F6E),
                        onPressed: () => _signReceiptModal(context, a),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _returnStatusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'PENDING': ('À compléter', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'SUBMITTED': ('Soumis à la direction', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé par la direction', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Refusé — à corriger', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  /// Modal « Signer la réception » (SignatureCanvas du web).
  Future<void> _signReceiptModal(BuildContext context, PedaMaterialAssign a) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    await pedaSheet<void>(
      context,
      title: 'Signer la réception',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          shrinkWrap: true,
          children: <Widget>[
            PedaSignaturePad(key: padKey, width: 320, height: 140),
          ],
        ),
      ),
      actions: (ctx) => Row(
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
            label: 'Confirmer la réception',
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
                await widget.api.signMaterialReceipt(a.id, <String, dynamic>{
                  'userId': pedaUserId(ref),
                  'signatureUrl': sig,
                });
                if (mounted) pedaToast(context, 'Réception signée');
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
    );
  }

  /// Modal « Signature et envoi » — soumission à la direction.
  Future<void> _submitModal(BuildContext context) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    final int totalReceived =
        _assignments.fold<int>(0, (int n, PedaMaterialAssign a) => n + a.quantity.toInt());
    final int totalReturned = _assignments.fold<int>(
        0, (int n, PedaMaterialAssign a) => n + a.returnQuantity.toInt());
    await pedaSheet<void>(
      context,
      title: 'Signature et envoi',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          children: <Widget>[
            PedaInfoRow(
                label: 'Déclarations',
                value: '${_assignments.where((PedaMaterialAssign a) => a.returnQuantity > 0).length}'),
            PedaInfoRow(label: 'Total reçu', value: '$totalReceived'),
            PedaInfoRow(label: 'Total retourné', value: '$totalReturned'),
            const SizedBox(height: 10),
            PedaSignaturePad(key: padKey, width: 320, height: 140),
          ],
        ),
      ),
      actions: (ctx) => Row(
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
            label: 'Envoyer à la direction',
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
                final Map<String, dynamic>? res =
                    await widget.api.submitMaterialReturns(<String, dynamic>{
                  'userId': pedaUserId(ref),
                  'academicYearId': pedaAcademicYearId(ref),
                  'signatureUrl': sig,
                });
                if (mounted) {
                  pedaToast(context,
                      '${res?['submittedCount'] ?? _pending} déclaration(s) envoyée(s) à la direction');
                }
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
    );
  }
}

/// Pli accentuel minimal pour le tri alphabétique FR (é→e, ï→i…), miroir
/// de `localeCompare('fr')` du web sans dépendance supplémentaire.
String _foldFr(String? s) {
  const Map<String, String> accents = <String, String>{
    'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'ç': 'c',
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
    'ï': 'i', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'ù': 'u',
    'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'ñ': 'n',
  };
  final StringBuffer out = StringBuffer();
  for (final int rune in (s ?? '').toLowerCase().runes) {
    out.write(accents[String.fromCharCode(rune)] ?? String.fromCharCode(rune));
  }
  return out.toString();
}

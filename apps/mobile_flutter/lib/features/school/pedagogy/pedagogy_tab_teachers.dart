import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import 'pedagogy_tab_assignments.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Enseignants & Affectations » — réplique 1:1 de
// TeachersAcademicWorkspace.tsx + MultigradeTab.tsx + AssignmentsWorkspace.
//   4 sous-onglets : Profils & Disponibilités · Multigrade ·
//                    Affectations par Classe · Charge Horaire Globale
//   • GET /teachers + /pedagogy/teacher-profiles (POST/PUT init & édition)
//   • Habilitations / autorisations de niveau / disponibilités 6×12 (cycle
//     AVAILABLE→PREFERRED→UNAVAILABLE : POST/PUT/DELETE)
//   • Emails individuels & groupés + PDF récapitulatif
//   • GET/POST/PUT/DELETE /multigrade
//   • Charge horaire agrégée (class-subjects) avec badges statut
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyTeachersTab extends ConsumerStatefulWidget {
  const PedagogyTeachersTab({super.key});

  @override
  ConsumerState<PedagogyTeachersTab> createState() => _PedagogyTeachersTabState();
}

class _PedagogyTeachersTabState extends ConsumerState<PedagogyTeachersTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'teachers';
  String _search = '';

  List<PedaTeacherFull> _teachers = const <PedaTeacherFull>[];
  List<PedaLinkFull> _links = const <PedaLinkFull>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  List<PedaSchoolLevel> _levels = const <PedaSchoolLevel>[];
  String? _selectedId;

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
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
      final PedagogyApi2 api = _api!;
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        api.teacherProfilesFull(yearId),
        api.classSubjectsFull(yearId),
        _repo!.classes(yearId),
        api.schoolLevels(),
        _repo!.teachers(),
      ]);
      final List<PedaProfileFull> profiles = rest[0] as List<PedaProfileFull>;
      final List<PedaTeacher> rawTeachers = rest[4] as List<PedaTeacher>;
      if (!mounted) return;
      setState(() {
        _links = rest[1] as List<PedaLinkFull>;
        _classes = rest[2] as List<PedaClassroom>;
        _levels = rest[3] as List<PedaSchoolLevel>;
        _teachers = rawTeachers.map((PedaTeacher t) {
          final PedaProfileFull? p = profiles
              .where((PedaProfileFull x) => x.teacherId == t.id)
              .firstOrNull;
          return PedaTeacherFull(
            id: t.id,
            firstName: t.firstName,
            lastName: t.lastName,
            email: t.email,
            matricule: t.matricule,
            position: t.position,
            status: t.status,
            photoUrl: t.photoUrl,
            schoolLevelName: p?.schoolLevelName ?? t.schoolLevelName,
            schoolLevelCode: p?.schoolLevelCode ?? t.schoolLevelCode,
            languages: t.assignedLanguages,
            isSemainier: p?.isSemainier ?? false,
            profile: p,
          );
        }).toList();
        _loading = false;
        _selectedId ??= _teachers.isNotEmpty ? _teachers.first.id : null;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedaTeacherFull? get _selected =>
      _teachers.where((PedaTeacherFull t) => t.id == _selectedId).firstOrNull;

  List<PedaTeacherFull> get _filtered {
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return _teachers;
    return _teachers
        .where((PedaTeacherFull t) =>
            t.fullName.toLowerCase().contains(q) ||
            (t.matricule ?? '').toLowerCase().contains(q))
        .toList();
  }

  List<PedaTeacherFull> _group(String kind) {
    return _filtered.where((PedaTeacherFull t) {
      final bool matPri = PedagogyApi2.isMatPriLevel(t.schoolLevelCode, t.schoolLevelName);
      final bool hasLevel = (t.schoolLevelCode ?? t.schoolLevelName ?? '').isNotEmpty;
      if (kind == 'matpri') return matPri;
      if (kind == 'second') return hasLevel && !matPri;
      return !hasLevel;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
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
          // ── Bandeau année + boutons d'actions globales ──
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Année scolaire active',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: HelmPalette.graphite500)),
                    Text(
                      ref.read(authControllerProvider).tenant?.academicYearName ?? '—',
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              PedaButton(
                label: _teachersWithoutProfile.isEmpty
                    ? 'Profils initialisés'
                    : 'Initialiser tous les profils (${_teachersWithoutProfile.length})',
                icon: Icons.how_to_reg_outlined,
                small: true,
                busy: _busy,
                bg: _teachersWithoutProfile.isEmpty
                    ? const Color(0xFFCBD5E1)
                    : const Color(0xFF0E9F6E),
                onPressed: _teachersWithoutProfile.isEmpty
                    ? null
                    : () => _initAllProfiles(context),
              ),
              PedaButton(
                label: 'Notifier tous',
                icon: Icons.mail_outline_rounded,
                small: true,
                bg: const Color(0xFFF5A623),
                onPressed: () => _notifyAll(context),
              ),
              PedaButton(
                label: 'Créer un enseignant',
                icon: Icons.person_add_alt_rounded,
                small: true,
                onPressed: () => _createTeacherModal(context),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ── Sous-onglets internes (labels exacts du web) ──
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('teachers', 'Profils & Disponibilités'),
              ('multigrade', 'Multigrade'),
              ('assignments', 'Affectations par Classe'),
              ('workloads', 'Charge Horaire Globale'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
          const SizedBox(height: 12),
          if (_subTab == 'teachers') _profilesView(context),
          if (_subTab == 'multigrade') PedagogyMultigradeView(api: _api!, reload: _load),
          if (_subTab == 'assignments') PedagogyAssignmentsView(reload: _load),
          if (_subTab == 'workloads') _workloadsView(context),
        ],
      ),
    );
  }

  List<PedaTeacherFull> get _teachersWithoutProfile =>
      _teachers.where((PedaTeacherFull t) => t.profile == null).toList();

  // ═════════════════════════════════════════════════════════════════════════
  // SOUS-ONGLET 1 — Profils & Disponibilités
  // ═════════════════════════════════════════════════════════════════════════
  Widget _profilesView(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextField(
          onChanged: (String v) => setState(() => _search = v),
          decoration: InputDecoration(
            hintText: 'Rechercher par nom ou matricule...',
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
        const SizedBox(height: 12),

        // ── Panneau gauche : corps enseignant groupé ──
        _teacherGroup(context, 'Enseignants Maternelle & Primaire',
            _group('matpri'), const Color(0xFF0E9F6E)),
        _teacherGroup(context, 'Enseignants Secondaire',
            _group('second'), const Color(0xFF1A2BA6)),
        _teacherGroup(context, 'Niveau non renseigné',
            _group('none'), const Color(0xFF94A3B8)),
        const SizedBox(height: 14),

        // ── Panneau droit : fiche enseignant ──
        if (_selected == null)
          const PedaEmptyState(
            message: 'Sélectionnez un enseignant pour afficher son profil.',
            icon: Icons.person_outline_rounded,
          )
        else
          _profileDetail(context, _selected!),
      ],
    );
  }

  Widget _teacherGroup(
      BuildContext context, String label, List<PedaTeacherFull> list, Color color) {
    if (list.isEmpty) return const SizedBox.shrink();
    // ⭐ 2026-12-12 — VRAI TABLEAU (retour direction : « je veux de vrais
    //    tableaux dans tous les sous-onglets ») : la liste de puces est
    //    remplacée par un tableau à colonnes — Enseignant | Matricule |
    //    Niveau | Profil | Action — un tableau par groupe (même hiérarchie
    //    que le web : Maternelle & Primaire / Secondaire / Non renseigné).
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 10,
                height: 10,
                decoration:
                    BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite700),
                ),
              ),
              PedaStatusBadge(
                label: '${list.length}',
                bg: color.withValues(alpha: 0.08),
                fg: color,
              ),
            ],
          ),
          const SizedBox(height: 8),
          PedaTable(
            headers: const <String>[
              'Enseignant', 'Matricule', 'Niveau', 'Profil', 'Action',
            ],
            widths: const <int>[4, 2, 2, 2, 2],
            minTableWidth: 620,
            rows: <List<Widget>>[
              for (final PedaTeacherFull t in list)
                <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          _initials(t),
                          style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.navy700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.fullName.isEmpty ? 'Enseignant' : t.fullName,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 2,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: t.id == _selectedId
                                ? HelmPalette.navy700
                                : HelmPalette.graphite900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  pedaCellText((t.matricule ?? '—').toUpperCase(),
                      bold: false, color: HelmPalette.graphite500, size: 10),
                  pedaCellText(t.schoolLevelName ?? '—',
                      bold: false, color: HelmPalette.graphite700, size: 10.5),
                  t.profile != null
                      ? const PedaStatusBadge(
                          label: 'Initialisé',
                          bg: Color(0xFFDCFCE7),
                          fg: Color(0xFF166534),
                        )
                      : const PedaStatusBadge(
                          label: 'À initialiser',
                          bg: Color(0xFFFFF1F2),
                          fg: Color(0xFF9F1239),
                        ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: PedaButton(
                      label: t.id == _selectedId ? 'Affiché' : 'Voir',
                      small: true,
                      bg: t.id == _selectedId
                          ? HelmPalette.navySite
                          : Colors.white,
                      fg: t.id == _selectedId
                          ? Colors.white
                          : HelmPalette.navy700,
                      onPressed: t.id == _selectedId
                          ? null
                          : () => setState(() => _selectedId = t.id),
                    ),
                  ),
                ],
            ],
            // ⭐ 2026-12-12 — parité web (TeachersAcademicWorkspace) : la ligne
            //    entière est cliquable → sélection immédiate de l'enseignant
            //    (le bouton « Voir » reste un indicateur visuel).
            rowTaps: <VoidCallback?>[
              for (final PedaTeacherFull t in list)
                () => setState(() => _selectedId = t.id),
            ],
          ),
        ],
      ),
    );
  }

  String _initials(PedaTeacherFull t) {
    final String f = t.firstName.isNotEmpty ? t.firstName[0] : '';
    final String l = t.lastName.isNotEmpty ? t.lastName[0] : '';
    return (f + l).toUpperCase();
  }

  Widget _profileDetail(BuildContext context, PedaTeacherFull t) {
    final PedaProfileFull? p = t.profile;
    final bool isMatPri =
        PedagogyApi2.isMatPriLevel(t.schoolLevelCode, t.schoolLevelName);
    // ⭐ 2026-12-12 — parité web (TeachersAcademicWorkspace, fiche droite) :
    //    la fiche est une VRAIE carte bordée, arrondie, paddée, avec son
    //    petit en-tête « Fiche enseignant » (même style que le panneau
    //    « Détail de la section » de l'onglet Affectations).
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
            const Icon(Icons.badge_outlined,
                size: 14, color: HelmPalette.navy700),
            const SizedBox(width: 6),
            const Text(
              'Fiche enseignant',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.7,
                  color: HelmPalette.graphite500),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // ── En-tête fiche ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _initials(t),
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy700),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          t.fullName.isEmpty ? 'Enseignant' : t.fullName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: <Widget>[
                            if (t.matricule != null)
                              PedaStatusBadge(
                                label: t.matricule!,
                                bg: const Color(0xFFF1F5F9),
                                fg: const Color(0xFF475569),
                              ),
                            if (t.schoolLevelName != null)
                              PedaStatusBadge(
                                label: t.schoolLevelName!,
                                bg: const Color(0xFFEFF6FF),
                                fg: HelmPalette.navy700,
                              ),
                            PedaStatusBadge(
                              label: t.status == 'ACTIVE' ? 'Actif' : 'Inactif',
                              bg: t.status == 'ACTIVE'
                                  ? const Color(0xFFDCFCE7)
                                  : const Color(0xFFFFE4E6),
                              fg: t.status == 'ACTIVE'
                                  ? const Color(0xFF166534)
                                  : const Color(0xFF9F1239),
                            ),
                            if (t.isSemainier)
                              const PedaStatusBadge(
                                label: '★ Semainier',
                                bg: Color(0xFFFEF3C7),
                                fg: Color(0xFFB45309),
                              ),
                          ],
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
                  PedaIconBtn(
                    icon: Icons.info_outline_rounded,
                    tooltip: 'Informations personnelles',
                    onPressed: () => _editTeacherInfoModal(context, t),
                  ),
                  PedaIconBtn(
                    icon: Icons.settings_outlined,
                    tooltip: 'Paramètres du profil académique',
                    color: const Color(0xFF6D28D9),
                    bg: const Color(0xFFF5F3FF),
                    onPressed:
                        p == null ? null : () => _editProfileSettingsModal(context, p),
                  ),
                  PedaIconBtn(
                    icon: Icons.picture_as_pdf_outlined,
                    tooltip: 'Télécharger le PDF récapitulatif',
                    color: const Color(0xFFDC2626),
                    bg: const Color(0xFFFFF1F2),
                    onPressed: () => _teacherPdf(context, t),
                  ),
                  PedaIconBtn(
                    icon: Icons.mail_outline_rounded,
                    tooltip: 'Envoyer un email récapitulatif',
                    color: const Color(0xFFB45309),
                    bg: const Color(0xFFFEF3C7),
                    onPressed: () => _notifyOne(context, t),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── 3 cartes KPI ──
        Row(
          children: <Widget>[
            Expanded(
              child: PedaStatCard(
                label: 'Volume Max',
                value: p == null ? '—' : '${p.maxWeeklyHours}h/sem',
                icon: Icons.schedule_outlined,
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaStatCard(
                label: 'Habilitations',
                value: p == null
                    ? '—'
                    : isMatPri
                        ? '${_matPriSubjectCount(t)} matières'
                        : '${p.qualifications.length} matière(s)',
                icon: Icons.verified_outlined,
                bg: const Color(0xFFECFDF5),
                fg: const Color(0xFF047857),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaStatCard(
                label: 'Niveaux',
                value: p == null
                    ? '—'
                    : '${1 + p.levelAuths.length} niveau(x)',
                icon: Icons.calendar_view_month_outlined,
                bg: const Color(0xFFF5F3FF),
                fg: const Color(0xFF6D28D9),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        if (p == null) ...<Widget>[
          // ── Profil non initialisé ──
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.5)),
            ),
            child: Column(
              children: <Widget>[
                const Text(
                  'Profil Académique Non Initialisé',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
                const SizedBox(height: 6),
                Text(
                  'Cet enseignant est enregistré dans le personnel, mais son '
                  'profil académique de cours pour cette année n\u2019est pas '
                  'encore créé.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 11.5, height: 1.45, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                PedaButton(
                  label: 'Initialiser le profil académique',
                  icon: Icons.how_to_reg_outlined,
                  busy: _busy,
                  bg: const Color(0xFF0E9F6E),
                  onPressed: () => _initProfile(context, t),
                ),
              ],
            ),
          ),
        ] else ...<Widget>[
          // ── Habilitations ──
          _qualificationsSection(context, t, p, isMatPri),
          const SizedBox(height: 12),
          // ── Niveaux autorisés ──
          _levelAuthsSection(context, p),
          const SizedBox(height: 12),
          // ── Disponibilités (matrice 6 jours × 12 créneaux) ──
          _availabilitiesSection(context, p),
        ],
      ],
      ),
    );
  }

  int _matPriSubjectCount(PedaTeacherFull t) {
    // Habilitations Mat/Primaire = toutes les matières du niveau filtrées
    // par la langue propre de l'enseignant (parité du web — catalogue).
    final String lang = t.languages.isNotEmpty ? t.languages.first : 'FR';
    final String key = pedaResolveLevelKey(t.schoolLevelCode, t.schoolLevelName);
    final List<PedaSuggestedSubject> cat = lang == 'EN'
        ? kPedaSubjectCatalog['EN']!
        : kPedaSubjectCatalog[key]!;
    return cat.length;
  }

  Widget _qualificationsSection(
      BuildContext context, PedaTeacherFull t, PedaProfileFull p, bool isMatPri) {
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
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Matières qualifiées (Habilitations)',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              if (!isMatPri)
                PedaButton(
                  label: 'Ajouter',
                  icon: Icons.add_rounded,
                  small: true,
                  onPressed: () => _addQualificationModal(context, p),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (isMatPri)
            PedaBanner(
              text: 'Qualifié(e) pour enseigner toutes les matières du niveau '
                  '${t.schoolLevelName ?? '—'}. Les enseignants de ce niveau '
                  'sont polyvalents — aucune habilitation individuelle n\u2019est requise.',
              bg: const Color(0xFFF0FDF4),
              fg: const Color(0xFF166534),
              icon: Icons.verified_outlined,
            )
          else if (p.qualifications.isEmpty)
            Text(
              'Aucune matière qualifiée déclarée. L\u2019enseignant ne pourra '
              'être affecté dans l\u2019assistant.',
              style: const TextStyle(
                  fontSize: 11, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final PedaQualification q in p.qualifications)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${q.subjectCode ?? ''} ${q.subjectName ?? ''}',
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.navy800),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          onTap: () => _removeQualification(context, p, q),
                          child: const Icon(Icons.close_rounded,
                              size: 12, color: Color(0xFFE11D48)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _levelAuthsSection(BuildContext context, PedaProfileFull p) {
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
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Niveaux Scolaires Autorisés',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaButton(
                label: 'Ajouter',
                icon: Icons.add_rounded,
                small: true,
                onPressed: () => _addLevelAuthModal(context, p),
              ),
            ],
          ),
          const SizedBox(height: 8),
          PedaBanner(
            text: p.schoolLevelName != null
                ? 'Niveau d\u2019affectation : ${p.schoolLevelName} (récupéré '
                    'automatiquement depuis l\u2019affectation du staff)'
                : 'Niveau d\u2019affectation : non renseigné',
            bg: const Color(0xFFEFF6FF),
            fg: HelmPalette.navy800,
          ),
          const SizedBox(height: 8),
          if (p.levelAuths.isEmpty)
            Text(
              'Aucun niveau spécifique autorisé. (Par défaut : habilité sur '
              'tous les niveaux).',
              style: const TextStyle(
                  fontSize: 11, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final PedaLevelAuth a in p.levelAuths)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F3FF),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          a.levelName ?? 'Niveau',
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF6D28D9)),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          onTap: () => _removeLevelAuth(context, p, a),
                          child: const Icon(Icons.close_rounded,
                              size: 12, color: Color(0xFFE11D48)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _availabilitiesSection(BuildContext context, PedaProfileFull p) {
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
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Disponibilités d\u2019emploi du temps',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // ── Légende (comme le web) ──
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              _legendDot(const Color(0xFFDCFCE7), const Color(0xFF166534), 'Disponible'),
              _legendDot(const Color(0xFFFEF3C7), const Color(0xFFB45309), 'Préféré'),
              _legendDot(const Color(0xFFFFE4E6), const Color(0xFF9F1239), 'Indisponible'),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Cliquez pour cycler : Disponible → Préféré → Indisponible',
            style: const TextStyle(
                fontSize: 9.5, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          _AvailabilityMatrix(
            profileId: p.id,
            yearId: pedaAcademicYearId(ref) ?? '',
            api: _api!,
            availabilities: p.availabilities,
            onChanged: _load,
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
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: fg)),
      ],
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SOUS-ONGLET 4 — Charge Horaire Globale
  // ═════════════════════════════════════════════════════════════════════════
  Widget _workloadsView(BuildContext context) {
    // Agrégation par enseignant : Σ weeklyHours (minutes) des liens affectés.
    final Map<String, num> assigned = <String, num>{};
    final Map<String, List<PedaLinkFull>> details = <String, List<PedaLinkFull>>{};
    for (final PedaLinkFull l in _links) {
      for (final PedaTeachAssign a in l.assignments) {
        final String tid = a.teacherId ?? '';
        if (tid.isEmpty) continue;
        assigned[tid] = (assigned[tid] ?? 0) + l.weeklyHours;
        details.putIfAbsent(tid, () => <PedaLinkFull>[]).add(l);
      }
    }
    final List<(_WorkloadRow, int)> rows = <(_WorkloadRow, int)>[];
    int overloaded = 0;
    for (final PedaTeacherFull t in _teachers) {
      final num minutes = assigned[t.id] ?? 0;
      final num cap = t.profile?.maxWeeklyHours ?? 18;
      final int pct = cap > 0 ? ((minutes / cap) * 100).round().clamp(0, 100) : 0;
      final String status = minutes > cap
          ? 'SURCHARGE'
          : (cap > 0 && minutes < cap * 0.7 ? 'SOUS_CHARGE' : 'OPTIMAL');
      if (status == 'SURCHARGE') overloaded++;
      rows.add((_WorkloadRow(t, minutes, cap, pct, status), details[t.id]?.length ?? 0));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: PedaStatCard(
                label: 'Enseignants Actifs',
                value: '${_teachers.length}',
                icon: Icons.people_outline_rounded,
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaStatCard(
                label: 'Heures Totales Affectées',
                value: _fmtMinutes(assigned.values.fold<num>(0, (num a, num b) => a + b)),
                icon: Icons.trending_up_rounded,
                bg: const Color(0xFFECFDF5),
                fg: const Color(0xFF047857),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaStatCard(
                label: 'Professeurs Surchargés',
                value: '$overloaded',
                icon: Icons.shield_outlined,
                bg: overloaded > 0
                    ? const Color(0xFFFFF1F2)
                    : const Color(0xFFECFDF5),
                fg: overloaded > 0 ? const Color(0xFF9F1239) : const Color(0xFF047857),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        PedaSectionHeader(title: 'Suivi Global de la Charge Académique'),
        Text(
          'Comparatif charges réelles vs capacités maximales',
          style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          const PedaEmptyState(
            message: 'Aucun dossier enseignant disponible.',
            icon: Icons.people_outline_rounded,
          )
        else
          // ⭐ 2026-12-12 — VRAI TABLEAU (retour direction) : la liste de
          //    cartes devient un tableau à colonnes — Enseignant | Matières |
          //    Charge | Capacité | Taux | Statut — mêmes données que le web.
          PedaTable(
            headers: const <String>[
              'Enseignant', 'Matières', 'Charge', 'Capacité', 'Taux', 'Statut',
            ],
            widths: const <int>[4, 1, 2, 2, 2, 3],
            minTableWidth: 640,
            rows: <List<Widget>>[
              for (final (_WorkloadRow, int) r in rows)
                _workloadRowCells(r.$1, r.$2),
            ],
          ),
      ],
    );
  }

  List<Widget> _workloadRowCells(_WorkloadRow r, int courseCount) {
    final Color statusBg = r.status == 'OPTIMAL'
        ? const Color(0xFFDCFCE7)
        : r.status == 'SURCHARGE'
            ? const Color(0xFFFFE4E6)
            : const Color(0xFFE0E7FF);
    final Color statusFg = r.status == 'OPTIMAL'
        ? const Color(0xFF166534)
        : r.status == 'SURCHARGE'
            ? const Color(0xFF9F1239)
            : const Color(0xFF3730A3);
    final String statusLabel = r.status == 'OPTIMAL'
        ? 'Optimal'
        : r.status == 'SURCHARGE'
            ? 'Surcharge'
            : 'Sous-charge';
    return <Widget>[
      // ── Enseignant ──
      Row(
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Text(
              _initials(r.t),
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy700),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              r.t.fullName.isEmpty ? 'Enseignant' : r.t.fullName,
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900),
            ),
          ),
        ],
      ),
      // ── Matières affectées ──
      Align(
        alignment: Alignment.center,
        child: Text(
          '$courseCount',
          style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900),
        ),
      ),
      // ── Charge ──
      Align(
        alignment: Alignment.center,
        child: Text(
          _fmtMinutes(r.minutes),
          style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy700),
        ),
      ),
      // ── Capacité ──
      Align(
        alignment: Alignment.center,
        child: Text(
          _fmtMinutes(r.cap),
          style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: HelmPalette.graphite700),
        ),
      ),
      // ── Taux ──
      Align(
        alignment: Alignment.center,
        child: Text(
          '${r.pct}%',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: r.status == 'SURCHARGE'
                ? const Color(0xFF9F1239)
                : HelmPalette.graphite900,
          ),
        ),
      ),
      // ── Statut ──
      PedaStatusBadge(label: statusLabel, bg: statusBg, fg: statusFg),
    ];
  }

  String _fmtMinutes(num minutes) {
    final int h = (minutes / 60).floor();
    final int m = minutes.toInt() % 60;
    return m == 0 ? '${h}h' : '${h}h${m.toString().padLeft(2, '0')}';
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'OPTIMAL':
        return 'Optimal';
      case 'SURCHARGE':
        return 'Surchargé';
      default:
        return 'Sous-chargé';
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions
  // ═════════════════════════════════════════════════════════════════════════

  Future<void> _initProfile(BuildContext context, PedaTeacherFull t) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      await _api!.createTeacherProfile(<String, dynamic>{
        'academicYearId': yearId,
        'teacherId': t.id,
        'maxWeeklyHours': 18,
        'isSemainier': false,
      });
      if (mounted) pedaToast(context, 'Profil académique initialisé avec succès.');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _initAllProfiles(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    final List<PedaTeacherFull> targets = _teachersWithoutProfile;
    setState(() => _busy = true);
    try {
      for (final PedaTeacherFull t in targets) {
        try {
          await _api!.createTeacherProfile(<String, dynamic>{
            'academicYearId': yearId,
            'teacherId': t.id,
            'maxWeeklyHours': 18,
            'isSemainier': false,
          });
        } catch (_) {}
      }
      if (mounted) pedaToast(context, '${targets.length} profil(s) initialisé(s)');
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notifyAll(BuildContext context) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || _teachers.isEmpty) return;
    final bool ok = await pedaConfirm(
      context,
      title: 'Notifier tous les enseignants',
      message: 'Vous êtes sur le point d\u2019envoyer un email récapitulatif à '
          '${_teachers.length} enseignant(s) : profil, habilitations, '
          'disponibilités, affectations et PDF en pièce jointe. Les enseignants '
          'sans email seront ignorés.',
      confirmLabel: 'Confirmer l\u2019envoi',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api!.notifyTeachersBatch(_teachers.map((PedaTeacherFull t) => t.id).toList(), yearId);
      if (mounted) pedaToast(context, 'Envoi groupé terminé');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notifyOne(BuildContext context, PedaTeacherFull t) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      await _api!.notifyTeacherIndividual(t.id, yearId);
      if (mounted) pedaToast(context, 'Email envoyé à ${t.fullName}');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _teacherPdf(BuildContext context, PedaTeacherFull t) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'PDF récapitulatif — ${t.fullName}',
      '/pedagogy/teacher-notifications/pdf/${t.id}?academicYearId=$yearId',
    );
  }

  Future<void> _createTeacherModal(BuildContext context) async {
    final TextEditingController fnCtrl = TextEditingController();
    final TextEditingController lnCtrl = TextEditingController();
    final TextEditingController matCtrl = TextEditingController();
    final TextEditingController emailCtrl = TextEditingController();
    String? levelId;
    await pedaSheet<void>(
      context,
      title: 'Nouvel Enseignant',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaField(label: 'Prénom', controller: fnCtrl, hint: 'Jean'),
            const SizedBox(height: 10),
            PedaField(label: 'Nom', controller: lnCtrl, hint: 'DUPONT'),
            const SizedBox(height: 10),
            PedaField(label: 'Matricule', controller: matCtrl, hint: 'ENS-2024-001'),
            const SizedBox(height: 10),
            PedaField(label: 'Email', controller: emailCtrl, hint: 'jean.dupont@ecole.com'),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Niveau scolaire',
              required_: true,
              value: levelId,
              items: _levels.map((PedaSchoolLevel l) => (l.id, l.display)).toList(),
              onChanged: (String? v) => setModal(() => levelId = v),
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
                  label: 'Créer',
                  busy: _busy,
                  onPressed: () async {
                    if (lnCtrl.text.trim().isEmpty || levelId == null) {
                      pedaToast(ctx, 'Nom et niveau obligatoires', error: true);
                      return;
                    }
                    setState(() => _busy = true);
                    try {
                      final Map<String, dynamic>? created = await _api!.createTeacher(
                        <String, dynamic>{
                          'firstName': fnCtrl.text.trim(),
                          'lastName': lnCtrl.text.trim(),
                          'matricule': matCtrl.text.trim(),
                          'email': emailCtrl.text.trim(),
                          'schoolLevelId': levelId,
                        },
                      );
                      final String? id =
                          created?['id']?.toString() ?? created?['data']?['id']?.toString();
                      if (id != null && mounted) setState(() => _selectedId = id);
                      if (mounted) pedaToast(context, 'Enseignant créé');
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

  Future<void> _editTeacherInfoModal(BuildContext context, PedaTeacherFull t) async {
    final TextEditingController fnCtrl =
        TextEditingController(text: t.firstName);
    final TextEditingController lnCtrl = TextEditingController(text: t.lastName);
    final TextEditingController emailCtrl =
        TextEditingController(text: t.email ?? '');
    await pedaSheet<void>(
      context,
      title: 'Modifier Informations',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaField(label: 'Prénom', controller: fnCtrl),
            const SizedBox(height: 10),
            PedaField(label: 'Nom', controller: lnCtrl),
            const SizedBox(height: 10),
            PedaField(
              label: 'Matricule',
              enabled: false,
              controller: TextEditingController(text: t.matricule ?? ''),
            ),
            const SizedBox(height: 10),
            PedaField(label: 'Email', controller: emailCtrl),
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
                  label: 'Enregistrer',
                  busy: _busy,
                  onPressed: () async {
                    setState(() => _busy = true);
                    try {
                      await _api!.updateTeacher(t.id, <String, dynamic>{
                        'firstName': fnCtrl.text.trim(),
                        'lastName': lnCtrl.text.trim(),
                        'email': emailCtrl.text.trim(),
                      });
                      if (mounted) pedaToast(context, 'Informations mises à jour');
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

  Future<void> _editProfileSettingsModal(BuildContext context, PedaProfileFull p) async {
    final TextEditingController hoursCtrl =
        TextEditingController(text: p.maxWeeklyHours.toString());
    bool semainier = p.isSemainier;
    await pedaSheet<void>(
      context,
      title: 'Modifier Paramètres Académiques',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaField(
              label: 'Volume Horaire Hebdomadaire Maximum (h)',
              controller: hoursCtrl,
              keyboardType: TextInputType.number,
              hint: '18',
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              value: semainier,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              activeColor: const Color(0xFFB45309),
              title: Text('Soumis au Semainier',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite900)),
              onChanged: (bool? v) => setModal(() => semainier = v == true),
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
                  label: 'Enregistrer',
                  busy: _busy,
                  onPressed: () async {
                    setState(() => _busy = true);
                    try {
                      await _api!.updateTeacherProfile(p.id, <String, dynamic>{
                        'maxWeeklyHours': num.tryParse(hoursCtrl.text) ?? 18,
                        'isSemainier': semainier,
                      });
                      if (mounted) pedaToast(context, 'Paramètres mis à jour');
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

  Future<void> _addQualificationModal(BuildContext context, PedaProfileFull p) async {
    final List<PedaSubject> subjects =
        await _repo!.subjects(pedaAcademicYearId(ref) ?? '');
    String? subjectId;
    bool certified = false;
    await pedaSheet<void>(
      context,
      title: 'Nouvelle Habilitation',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaDropdown(
              label: 'Matière',
              required_: true,
              value: subjectId,
              items: subjects
                  .map((PedaSubject s) =>
                      (s.id, '${s.code ?? ''} - ${s.name ?? ''}') as (String, String))
                  .toList(),
              onChanged: (String? v) => setModal(() => subjectId = v),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              value: certified,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text('Habilitation officielle (Diplômé)',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite900)),
              onChanged: (bool? v) => setModal(() => certified = v == true),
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
                  label: 'Ajouter',
                  busy: _busy,
                  onPressed: () async {
                    final String? yearId = pedaAcademicYearId(ref);
                    if (subjectId == null || yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.addQualification(p.id, <String, dynamic>{
                        'academicYearId': yearId,
                        'subjectId': subjectId,
                        'certified': certified,
                      });
                      if (mounted) pedaToast(context, 'Habilitation ajoutée');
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

  Future<void> _removeQualification(
      BuildContext context, PedaProfileFull p, PedaQualification q) async {
    if (q.subjectId == null) return;
    try {
      await _api!.deleteQualification(p.id, q.subjectId!);
      if (mounted) pedaToast(context, 'Habilitation retirée.');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  Future<void> _addLevelAuthModal(BuildContext context, PedaProfileFull p) async {
    String? levelId;
    await pedaSheet<void>(
      context,
      title: 'Ajouter une Autorisation de Niveau',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaDropdown(
              label: 'Niveau Scolaire',
              required_: true,
              value: levelId,
              items: _levels.map((PedaSchoolLevel l) => (l.id, l.display)).toList(),
              onChanged: (String? v) => setModal(() => levelId = v),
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
                  label: 'Ajouter',
                  busy: _busy,
                  onPressed: () async {
                    final String? yearId = pedaAcademicYearId(ref);
                    if (levelId == null || yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.addLevelAuth(p.id, <String, dynamic>{
                        'academicYearId': yearId,
                        'levelId': levelId,
                      });
                      if (mounted) pedaToast(context, 'Niveau autorisé ajouté.');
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

  Future<void> _removeLevelAuth(
      BuildContext context, PedaProfileFull p, PedaLevelAuth a) async {
    if (a.levelId == null) return;
    try {
      await _api!.deleteLevelAuth(p.id, a.levelId!);
      if (mounted) pedaToast(context, 'Autorisation retirée.');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }
}

/// Ligne interne de la charge horaire.
class _WorkloadRow {
  const _WorkloadRow(this.t, this.minutes, this.cap, this.pct, this.status);
  final PedaTeacherFull t;
  final num minutes;
  final num cap;
  final int pct;
  final String status;
}

/// Matrice de disponibilités 6 jours × 12 créneaux avec cycle 3 états
/// (AVAILABLE → PREFERRED → UNAVAILABLE) — parité exacte du web.
class _AvailabilityMatrix extends StatefulWidget {
  const _AvailabilityMatrix({
    required this.profileId,
    required this.yearId,
    required this.api,
    required this.availabilities,
    required this.onChanged,
  });

  final String profileId;
  final String yearId;
  final PedagogyApi2 api;
  final List<PedaAvailability> availabilities;
  final VoidCallback onChanged;

  @override
  State<_AvailabilityMatrix> createState() => _AvailabilityMatrixState();
}

class _AvailabilityMatrixState extends State<_AvailabilityMatrix> {
  static const List<int> _days = <int>[1, 2, 3, 4, 5, 6];
  static const List<String> _slots = <String>[
    '7h', '8h', '9h', '10h', '11h', '12h', '13h', '14h', '15h', '16h', '17h', '18h',
  ];

  late Map<String, PedaAvailability> _map;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _buildMap();
  }

  @override
  void didUpdateWidget(_AvailabilityMatrix old) {
    super.didUpdateWidget(old);
    _buildMap();
  }

  void _buildMap() {
    _map = <String, PedaAvailability>{};
    for (final PedaAvailability a in widget.availabilities) {
      _map['${a.dayOfWeek}-${a.startTime}'] = a;
    }
  }

  PedaAvailability? _get(int day, String slot) => _map['$day-$slot:00'];

  Color _bg(PedaAvailability? a) {
    final String st = a?.status ?? 'AVAILABLE';
    return st == 'PREFERRED'
        ? const Color(0xFFFEF3C7)
        : st == 'UNAVAILABLE'
            ? const Color(0xFFFFE4E6)
            : const Color(0xFFDCFCE7);
  }

  Color _fg(PedaAvailability? a) {
    final String st = a?.status ?? 'AVAILABLE';
    return st == 'PREFERRED'
        ? const Color(0xFFB45309)
        : st == 'UNAVAILABLE'
            ? const Color(0xFF9F1239)
            : const Color(0xFF166534);
  }

  String _label(PedaAvailability? a) {
    final String st = a?.status ?? 'AVAILABLE';
    return st == 'PREFERRED' ? '★' : st == 'UNAVAILABLE' ? '✗' : '✓';
  }

  Future<void> _cycle(int day, String slot) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final PedaAvailability? a = _get(day, slot);
      final String current = a?.status ?? 'AVAILABLE';
      if (current == 'AVAILABLE') {
        // → PREFERRED
        await widget.api.addAvailability(widget.profileId, <String, dynamic>{
          'academicYearId': widget.yearId,
          'dayOfWeek': day,
          'startTime': '$slot:00',
          'endTime': '${int.parse(slot.substring(0, slot.length - 1)) + 1}:00',
          'status': 'PREFERRED',
        });
      } else if (current == 'PREFERRED') {
        // → UNAVAILABLE
        await widget.api.updateAvailability(a!.id!, <String, dynamic>{
          'status': 'UNAVAILABLE',
        });
      } else {
        // → AVAILABLE (suppression)
        if (a?.id != null) await widget.api.deleteAvailability(a!.id!);
      }
      widget.onChanged();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 380,
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: Table(
            border: TableBorder.all(color: HelmPalette.borderLight, width: 0.6),
            defaultColumnWidth: const FixedColumnWidth(46),
            children: <TableRow>[
              TableRow(
                decoration: const BoxDecoration(color: Color(0xFFF8FAFC)),
                children: <Widget>[
                  Container(
                    height: 30,
                    alignment: Alignment.center,
                    child: const Text('Créneau',
                        style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite700)),
                  ),
                  for (final int d in _days)
                    InkWell(
                      onTap: () {/* bascule colonne gérée cellule par cellule */},
                      child: Container(
                        height: 30,
                        alignment: Alignment.center,
                        child: Text(
                          kPedaWeekDays[d - 1].substring(0, 3),
                          style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite700),
                        ),
                      ),
                    ),
                ],
              ),
              for (int s = 0; s < _slots.length; s++)
                TableRow(
                  children: <Widget>[
                    Container(
                      height: 26,
                      alignment: Alignment.center,
                      color: const Color(0xFFF8FAFC),
                      child: Text('${_slots[s]}-${int.parse(_slots[s].substring(0, _slots[s].length - 1)) + 1}h',
                          style: const TextStyle(
                              fontSize: 7.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite500)),
                    ),
                    for (final int d in _days)
                      InkWell(
                        onTap: () => _cycle(d, _slots[s]),
                        child: Container(
                          height: 26,
                          color: _bg(_get(d, _slots[s])),
                          alignment: Alignment.center,
                          child: Text(
                            _label(_get(d, _slots[s])),
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w900,
                                color: _fg(_get(d, _slots[s]))),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SOUS-ONGLET 2 — Multigrade (MultigradeTab.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyMultigradeView extends ConsumerStatefulWidget {
  const PedagogyMultigradeView({super.key, required this.api, required this.reload});

  final PedagogyApi2 api;
  final VoidCallback reload;

  @override
  ConsumerState<PedagogyMultigradeView> createState() =>
      _PedagogyMultigradeViewState();
}

class _PedagogyMultigradeViewState extends ConsumerState<PedagogyMultigradeView> {
  bool _loading = true;
  bool _busy = false;
  List<PedaMultigrade> _groups = const <PedaMultigrade>[];
  List<PedaTeacher> _teachers = const <PedaTeacher>[];
  List<PedaSection> _sections = const <PedaSection>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        widget.api.multigrade(yearId),
        _fetchTeachers(),
        widget.api.sections(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _groups = rest[0] as List<PedaMultigrade>;
        _teachers = rest[1] as List<PedaTeacher>;
        _sections = rest[2] as List<PedaSection>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<dynamic> _fetchTeachers() async {
    try {
      return await widget.api.teachersRaw();
    } catch (_) {
      return const <PedaTeacher>[];
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Column(
        children: <Widget>[PedaCenterLoader(message: 'Chargement…')],
      );
    }
    final int active = _groups.where((PedaMultigrade g) => g.isActive).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PedaBanner(
          text: 'Multigrade : un enseignant qui enseigne à 2 classes du même '
              'niveau en alternance (horaires décalés, pas simultanés). Cas '
              'typique au Bénin : un prof primaire fait CE1 + CE2. Le moteur '
              'STE placera automatiquement les séances en alternance.',
          icon: Icons.layers_outlined,
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '${_groups.length} groupe(s) multigrade — $active actif(s) · '
                '${_groups.length - active} inactif(s)',
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700),
              ),
            ),
            PedaButton(
              label: 'Nouveau groupe',
              icon: Icons.add_rounded,
              small: true,
              onPressed: () => _groupModal(context, null),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_groups.isEmpty)
          const PedaEmptyState(
            message: 'Aucun groupe multigrade — Créez un groupe pour qu\u2019un '
                'enseignant enseigne en alternance à 2 classes du même niveau. '
                'Le moteur STE tiendra compte de cette configuration lors de '
                'la génération.',
            icon: Icons.layers_outlined,
          )
        else
          ..._groups.map((PedaMultigrade g) => _groupCard(context, g)),
      ],
    );
  }

  Widget _groupCard(BuildContext context, PedaMultigrade g) {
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            g.teacherName ?? 'Enseignant',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900),
                          ),
                        ),
                        if (g.language != null) ...<Widget>[
                          const SizedBox(width: 6),
                          PedaStatusBadge(
                            label: g.language!,
                            bg: const Color(0xFFDBEAFE),
                            fg: HelmPalette.navy800,
                          ),
                        ],
                        if (!g.isActive) ...<Widget>[
                          const SizedBox(width: 6),
                          const PedaStatusBadge(
                            label: 'Inactif',
                            bg: Color(0xFFF1F5F9),
                            fg: Color(0xFF64748B),
                          ),
                        ],
                      ],
                    ),
                    if (g.teacherMatricule != null)
                      Text(
                        g.teacherMatricule!,
                        style: const TextStyle(
                            fontSize: 9,
                            fontFamily: 'monospace',
                            color: HelmPalette.graphite500),
                      ),
                  ],
                ),
              ),
              PedaButton(
                label: g.isActive ? 'Actif' : 'Inactif',
                small: true,
                bg: g.isActive ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
                fg: g.isActive ? const Color(0xFF166534) : const Color(0xFF64748B),
                onPressed: () => _toggle(context, g),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.edit_outlined,
                tooltip: 'Modifier',
                onPressed: () => _groupModal(context, g),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Supprimer',
                color: const Color(0xFFE11D48),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => _delete(context, g),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String c in g.classNames)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(c,
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite700)),
                ),
            ],
          ),
          if (g.notes != null && g.notes!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              g.notes!,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _toggle(BuildContext context, PedaMultigrade g) async {
    setState(() => _busy = true);
    try {
      await widget.api.updateMultigrade(g.id, <String, dynamic>{'isActive': !g.isActive});
      if (mounted) pedaToast(context, 'Groupe ${g.isActive ? 'désactivé' : 'activé'}');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(BuildContext context, PedaMultigrade g) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer le groupe',
      message: 'Supprimer ce groupe multigrade ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await widget.api.deleteMultigrade(g.id);
      if (mounted) pedaToast(context, 'Groupe supprimé');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  /// Modal « Nouveau/Modifier groupe multigrade ».
  Future<void> _groupModal(BuildContext context, PedaMultigrade? existing) async {
    String? teacherId = existing?.teacherId;
    final Set<String> pickedClasses = existing != null
        ? <String>{for (final String id in existing.classIds) id}
        : <String>{};
    String? language = existing?.language;
    final TextEditingController notesCtrl =
        TextEditingController(text: existing?.notes ?? '');
    // Enseignants Maternelle/Primaire uniquement (parité du web)
    final List<PedaTeacher> matPri = _teachers.where((PedaTeacher t) {
      return PedagogyApi2.isMatPriLevel(t.schoolLevelCode, t.schoolLevelName);
    }).toList();
    await pedaSheet<void>(
      context,
      title: existing == null
          ? 'Nouveau groupe multigrade'
          : 'Modifier le groupe multigrade',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaDropdown(
              label: 'Enseignant (maternelle & primaire)',
              required_: true,
              value: teacherId,
              items: matPri
                  .map((PedaTeacher t) =>
                        (t.id, '${t.fullName} (${t.matricule ?? '—'})'))
                  .toList(),
              onChanged: (String? v) => setModal(() => teacherId = v),
            ),
            const SizedBox(height: 12),
            Text(
              'Classes * (${pickedClasses.length} sélectionnée(s), min. 2)',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 6),
            PedaChipMulti(
              options: _sections
                  .map((PedaSection s) => (s.id, s.name ?? 'Section') as (String, String))
                  .toList(),
              selected: pickedClasses,
              onToggle: (String id) => setModal(() {
                pickedClasses.contains(id)
                    ? pickedClasses.remove(id)
                    : pickedClasses.add(id);
              }),
            ),
            const SizedBox(height: 4),
            Text(
              'Les 2 classes doivent être du même niveau scolaire.',
              style: const TextStyle(
                  fontSize: 9.5, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 12),
            PedaDropdown(
              label: 'Langue (optionnel)',
              value: language,
              items: const <(String, String)>[
                ('', 'Toutes langues (FR+EN)'),
                ('FR', 'Français uniquement'),
                ('EN', 'Anglais uniquement'),
              ],
              onChanged: (String? v) => setModal(() => language = v),
            ),
            const SizedBox(height: 12),
            PedaField(
              label: 'Notes (optionnel)',
              controller: notesCtrl,
              maxLines: 3,
              hint: 'Ex: Prof partagé entre CE1 et CE2 pour raisons d\u2019effectifs',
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
                  label: existing == null ? 'Créer le groupe' : 'Enregistrer',
                  busy: _busy,
                  onPressed: teacherId == null || pickedClasses.length < 2
                      ? null
                      : () async {
                          final String? yearId = pedaAcademicYearId(ref);
                          if (yearId == null) return;
                          setState(() => _busy = true);
                          try {
                            final Map<String, dynamic> body = <String, dynamic>{
                              'teacherId': teacherId,
                              'classIds': pickedClasses.toList(),
                              'language': (language ?? '').isEmpty ? null : language,
                              'notes': notesCtrl.text.trim().isEmpty
                                  ? null
                                  : notesCtrl.text.trim(),
                            };
                            if (existing == null) {
                              await widget.api.createMultigrade(
                                  <String, dynamic>{'academicYearId': yearId, ...body});
                              if (mounted) pedaToast(context, 'Groupe multigrade créé');
                            } else {
                              await widget.api.updateMultigrade(existing.id, body);
                              if (mounted) pedaToast(context, 'Groupe mis à jour');
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _load();
                            widget.reload();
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
}

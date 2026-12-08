import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Enseignants & Affectations »
// (TeachersAcademicWorkspace.tsx web).
//   • GET /teachers (corps enseignant)
//   • GET /pedagogy/teacher-profiles?academicYearId= (profils académiques)
//   • GET /pedagogy/class-subjects?academicYearId= (affectations par classe)
//   • GET /pedagogy/academic-structure/classes (classes)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyTeachersTab extends ConsumerStatefulWidget {
  const PedagogyTeachersTab({super.key});

  @override
  ConsumerState<PedagogyTeachersTab> createState() => _PedagogyTeachersTabState();
}

class _PedagogyTeachersTabState extends ConsumerState<PedagogyTeachersTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaTeacher> _teachers = const <PedaTeacher>[];
  List<PedaTeacherProfile> _profiles = const <PedaTeacherProfile>[];
  List<PedaClassSubject> _links = const <PedaClassSubject>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  String _search = '';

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
      final PedagogyRepository repo = _repo!;
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.teachers(),
        repo.teacherProfiles(yearId),
        repo.classSubjects(yearId),
        repo.classes(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _teachers = results[0] as List<PedaTeacher>;
        _profiles = results[1] as List<PedaTeacherProfile>;
        _links = results[2] as List<PedaClassSubject>;
        _classes = results[3] as List<PedaClassroom>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _assignmentsCount =>
      _profiles.fold(0, (int n, PedaTeacherProfile p) => n + p.assignmentsCount);

  List<PedaTeacher> get _filteredTeachers {
    if (_search.trim().isEmpty) return _teachers;
    final String q = _search.trim().toLowerCase();
    return _teachers
        .where((PedaTeacher t) =>
            t.fullName.toLowerCase().contains(q) ||
            (t.email ?? '').toLowerCase().contains(q))
        .toList();
  }

  /// Rangée « classe : N matière(s) · effectif ».
  Widget _classChargeRow(PedaClassroom c) {
    final int mats =
        _links.where((PedaClassSubject l) => l.className == c.name).length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              c.name ?? 'Classe',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            '$mats matière(s) · ${c.studentsCount} élève(s)',
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1D4ED8),
            ),
          ),
        ],
      ),
    );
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
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Enseignants',
                  value: '${_teachers.length}',
                  icon: Icons.co_present_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Profils académiques',
                  value: '${_profiles.length}',
                  icon: Icons.badge_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Affectations',
                  value: '$_assignmentsCount',
                  icon: Icons.assignment_ind_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Recherche (comme le web) ──
          TextField(
            onChanged: (String v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un enseignant…',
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
          const SizedBox(height: 14),

          // ── Corps enseignant ──
          PedaSectionHeader(title: 'Corps enseignant'),
          if (_filteredTeachers.isEmpty)
            const PedaEmptyState(
              message:
                  'Aucun enseignant trouvé — créez les enseignants depuis le '
                  'module RH ou la version web.',
              icon: Icons.co_present_outlined,
            )
          else
            ..._filteredTeachers.map(_TeacherTile.new),
          const SizedBox(height: 16),

          // ── Profils académiques ──
          if (_profiles.isNotEmpty) ...<Widget>[
            PedaSectionHeader(title: 'Profils académiques'),
            ..._profiles.map(_ProfileTile.new),
            const SizedBox(height: 16),
          ],

          // ── Charge pédagogique par classe ──
          PedaSectionHeader(title: 'Charge pédagogique par classe'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _links.isEmpty
                ? const Text(
                    'Aucune affectation matière-classe enregistrée pour '
                    'l\u2019année courante.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final PedaClassroom c in _classes)
                        _classChargeRow(c),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Tuile enseignant — avatar initiales, nom, email, statut.
class _TeacherTile extends StatelessWidget {
  const _TeacherTile(this.teacher);

  final PedaTeacher teacher;

  @override
  Widget build(BuildContext context) {
    final String initials = ((teacher.firstName.isNotEmpty
                ? teacher.firstName[0]
                : '') +
            (teacher.lastName.isNotEmpty ? teacher.lastName[0] : ''))
        .toUpperCase();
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
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(11),
            ),
            alignment: Alignment.center,
            child: Text(
              initials.isEmpty ? '?' : initials,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: Color(0xFF1D4ED8),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  teacher.fullName.isEmpty ? 'Enseignant' : teacher.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (teacher.email != null)
                  Text(
                    teacher.email!,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PedaStatusBadge(
            label: teacher.status == 'ACTIVE' ? 'Actif' : teacher.status,
            bg: teacher.status == 'ACTIVE'
                ? const Color(0xFFDCFCE7)
                : const Color(0xFFF1F5F9),
            fg: teacher.status == 'ACTIVE'
                ? const Color(0xFF166534)
                : const Color(0xFF475569),
          ),
        ],
      ),
    );
  }
}

/// Tuile profil académique — enseignant, qualifications, affectations.
class _ProfileTile extends StatelessWidget {
  const _ProfileTile(this.profile);

  final PedaTeacherProfile profile;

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
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: const Color(0xFFF5F3FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.badge_outlined,
                size: 16, color: Color(0xFF6D28D9)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              profile.teacherName ?? 'Profil',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            '${profile.qualificationsCount} qualif. · ${profile.assignmentsCount} affect.',
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Color(0xFF6D28D9),
            ),
          ),
        ],
      ),
    );
  }
}

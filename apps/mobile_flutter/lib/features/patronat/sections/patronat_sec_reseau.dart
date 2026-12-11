// ═══════════════════════════════════════════════════════════════════════════
// SECTION RÉSEAU — « Écoles rattachées » (app patronat ACADÉMIA FEDERIS).
//
// RÉPLIQUE 100 % de la page web correspondante — libellés français et
// workflow strictement identiques aux fichiers sources web suivants :
//   - apps/web-app/src/components/federis/FederisSchoolsPage.tsx
//     → liste des écoles rattachées avec statuts JOINED / PENDING / REJECTED /
//       SUSPENDED, filtres par statut, champ de recherche d'écoles Academia
//       Helm, découverte automatique des écoles du territoire (discover) et
//       demande de rattachement (request-link — même corps
//       { schoolTenantId } que le web).
//   - apps/web-app/src/components/federis/FederisSchoolDetail.tsx
//     → fiche complète d'une école : informations de l'établissement
//       (promoteur, direction, adresse, ville, contacts), type, niveaux
//       scolaires, effectifs des classes d'examen (Terminale par série,
//       CAP par filière) et candidats présentés par sous-onglets dynamiques
//       CEP / BEPC / Baccalauréat / CAP avec recherche de candidat.
//
// La navigation vers la fiche détail se fait par ÉTAT INTERNE
// (_selectedTenantId — aucune route) avec le bouton « Retour aux écoles
// rattachées », exactement comme le remplacement de page côté web.
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ─── Statuts de rattachement (STATUS_BADGES web) ─────────────────────────────
// JOINED vert · PENDING ambre · REJECTED rouge · SUSPENDED orange.

class _StatusStyle {
  final String label;
  final Color bg;
  final Color fg;
  const _StatusStyle(this.label, this.bg, this.fg);
}

const Map<String, _StatusStyle> _kStatusStyles = <String, _StatusStyle>{
  'JOINED': _StatusStyle('Rattachée', Color(0xFFDCFCE7), Color(0xFF166534)),
  'PENDING': _StatusStyle('En attente de validation', Color(0xFFFEF3C7), Color(0xFF92400E)),
  'REJECTED': _StatusStyle('Demande refusée', Color(0xFFFEE2E2), Color(0xFFB91C1C)),
  'SUSPENDED': _StatusStyle('Suspendue', Color(0xFFFFEDD5), Color(0xFFC2410C)),
};

_StatusStyle _statusStyleOf(String status) =>
    _kStatusStyles[status] ??
    _StatusStyle(status, const Color(0xFFF3F4F6), const Color(0xFF374151));

const List<(String?, String)> _kStatusFilters = <(String?, String)>[
  (null, 'Tous'),
  ('JOINED', 'Rattachée'),
  ('PENDING', 'En attente'),
  ('REJECTED', 'Demande refusée'),
  ('SUSPENDED', 'Suspendue'),
];

// ─── Libellés des onglets d'examen (EXAM_TAB_LABELS / EXAM_TAB_FULL web) ─────

const Map<String, String> _kExamTabLabels = <String, String>{
  'CEP': 'CEP',
  'BEPC': 'BEPC',
  'BAC': 'Baccalauréat',
  'CAP': 'CAP',
};

const Map<String, String> _kExamTabFull = <String, String>{
  'CEP': 'Certificat d’Études Primaires',
  'BEPC': 'Brevet d’Études du Premier Cycle',
  'BAC': 'Baccalauréat — par série',
  'CAP': 'CAP — par filière',
};

// ─── Helpers ─────────────────────────────────────────────────────────────────

/// Date FR courte (équivalent `toLocaleDateString('fr-FR')` du web).
String _fedDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d != null) {
    final String day = d.day.toString().padLeft(2, '0');
    final String month = d.month.toString().padLeft(2, '0');
    return '$day/$month/${d.year}';
  }
  return iso.length > 10 ? iso.substring(0, 10) : iso;
}

/// Pluriel simple (« candidat » / « candidats »).
String _plural(int n, String word) => n > 1 ? '${word}s' : word;

// ─── Petits widgets partagés ─────────────────────────────────────────────────

/// Carte blanche — équivalent `fed-card` du web.
class _FedCard extends StatelessWidget {
  const _FedCard({required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: child,
    );
  }
}

/// Barre de squelette (équivalent `animate-pulse` du web).
class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar(this.height, {this.width});

  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }
}

// ─── Modèles de la fiche détail (FederisSchoolDetail.tsx) ────────────────────

class _LabelCount {
  final String label;
  final int count;
  const _LabelCount({required this.label, required this.count});
}

/// Effectifs d'un examen — { total, byClass, bySerie, byFiliere }.
class _ExamStats {
  final int total;
  final List<_LabelCount> byClass;
  final List<_LabelCount> bySerie;
  final List<_LabelCount> byFiliere;
  const _ExamStats({
    required this.total,
    this.byClass = const <_LabelCount>[],
    this.bySerie = const <_LabelCount>[],
    this.byFiliere = const <_LabelCount>[],
  });

  factory _ExamStats.fromMap(Map<String, dynamic> j) => _ExamStats(
        total: iOf(j['total']),
        byClass: _countsOf(j['byClass']),
        bySerie: _countsOf(j['bySerie']),
        byFiliere: _countsOf(j['byFiliere']),
      );
}

List<_LabelCount> _countsOf(dynamic v) => listOf(v)
    .map((Map<String, dynamic> e) =>
        _LabelCount(label: (e['label'] ?? '').toString(), count: iOf(e['count'])))
    .toList();

_ExamStats _statsOf(Map<String, dynamic> eff, String key) {
  final dynamic v = eff[key];
  return v is Map<String, dynamic>
      ? _ExamStats.fromMap(v)
      : const _ExamStats(total: 0);
}

/// school.* — informations de l'établissement.
class _SchoolInfo {
  final String name;
  final String? address;
  final String? city;
  final String? department;
  final String? phone;
  final String? secondaryPhone;
  final String? email;
  final String? website;
  final String? promoteur;
  final String? directeur;
  final String? joinedAt;
  final String? schoolType;
  final String? patronatName;
  final String? patronatTerritory;
  const _SchoolInfo({
    required this.name,
    this.address,
    this.city,
    this.department,
    this.phone,
    this.secondaryPhone,
    this.email,
    this.website,
    this.promoteur,
    this.directeur,
    this.joinedAt,
    this.schoolType,
    this.patronatName,
    this.patronatTerritory,
  });

  factory _SchoolInfo.fromMap(Map<String, dynamic> j) {
    final Map<String, dynamic> patronat =
        (j['patronat'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return _SchoolInfo(
      name: (j['name'] ?? '').toString(),
      address: sOf(j['address']),
      city: sOf(j['city']),
      department: sOf(j['department']),
      phone: sOf(j['phone']),
      secondaryPhone: sOf(j['secondaryPhone']),
      email: sOf(j['email']),
      website: sOf(j['website']),
      promoteur: sOf(j['promoteur']),
      directeur: sOf(j['directeur']),
      joinedAt: sOf(j['joinedAt']),
      schoolType: sOf(j['schoolType']),
      patronatName: sOf(patronat['name']),
      patronatTerritory: sOf(patronat['territoryName']),
    );
  }
}

/// levels[] — classe d'examen (CM2 / 3ème / Terminale / CAP).
class _DetailLevel {
  final String code;
  final String cycle;
  final String classe;
  final String examType;
  final String examLabel;
  final int students;
  const _DetailLevel({
    required this.code,
    required this.cycle,
    required this.classe,
    required this.examType,
    required this.examLabel,
    required this.students,
  });

  factory _DetailLevel.fromMap(Map<String, dynamic> j) => _DetailLevel(
        code: (j['code'] ?? '').toString(),
        cycle: (j['cycle'] ?? '').toString(),
        classe: (j['classe'] ?? j['class'] ?? '').toString(),
        examType: (j['examType'] ?? '').toString(),
        examLabel: (j['examLabel'] ?? j['exam'] ?? '').toString(),
        students: iOf(j['students']),
      );
}

/// presentations[].candidates[] — candidat officiellement présenté.
class _DetailCandidate {
  final String id;
  final String matricule;
  final String registrationNumber;
  final String firstName;
  final String lastName;
  final String? gender;
  final String? dateOfBirth;
  final String? series;
  final String? schoolClass;
  const _DetailCandidate({
    required this.id,
    required this.matricule,
    required this.registrationNumber,
    required this.firstName,
    required this.lastName,
    this.gender,
    this.dateOfBirth,
    this.series,
    this.schoolClass,
  });

  factory _DetailCandidate.fromMap(Map<String, dynamic> j) => _DetailCandidate(
        id: (j['id'] ?? '').toString(),
        matricule: (j['matricule'] ?? '').toString(),
        registrationNumber: (j['registrationNumber'] ?? '').toString(),
        firstName: (j['firstName'] ?? j['prenom'] ?? '').toString(),
        lastName: (j['lastName'] ?? j['nom'] ?? '').toString(),
        gender: sOf(j['gender'] ?? j['sexe']),
        dateOfBirth: sOf(j['dateOfBirth'] ?? j['birthDate']),
        series: sOf(j['series'] ?? j['serie']),
        schoolClass: sOf(j['schoolClass'] ?? j['class']),
      );
}

/// presentations[] — liste officielle présentée pour un examen.
class _DetailPresentation {
  final String examType; // CEP | BEPC | BAC | CAP
  final String? examCode;
  final String? examName;
  final List<_DetailCandidate> candidates;
  const _DetailPresentation({
    required this.examType,
    this.examCode,
    this.examName,
    required this.candidates,
  });

  factory _DetailPresentation.fromMap(Map<String, dynamic> j) {
    final Map<String, dynamic>? exam = j['exam'] as Map<String, dynamic>?;
    return _DetailPresentation(
      examType: (j['examType'] ?? '').toString(),
      examCode: sOf(exam?['code']),
      examName: sOf(exam?['name']),
      candidates: listOf(j['candidates']).map(_DetailCandidate.fromMap).toList(),
    );
  }
}

/// Réponse complète de GET /federis/patronat/schools/:id/detail.
class _SchoolDetailData {
  final _SchoolInfo school;
  final String? academicYear;
  final List<_DetailLevel> levels;
  final _ExamStats cep;
  final _ExamStats bepc;
  final _ExamStats bac;
  final _ExamStats cap;
  final List<_DetailPresentation> presentations;
  const _SchoolDetailData({
    required this.school,
    this.academicYear,
    required this.levels,
    required this.cep,
    required this.bepc,
    required this.bac,
    required this.cap,
    required this.presentations,
  });

  factory _SchoolDetailData.fromMap(Map<String, dynamic> j) {
    final Map<String, dynamic> schoolMap =
        (j['school'] as Map<String, dynamic>?) ?? j;
    final Map<String, dynamic> effMap =
        (j['effectifs'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return _SchoolDetailData(
      school: _SchoolInfo.fromMap(schoolMap),
      academicYear: sOf(j['academicYear']),
      levels: listOf(j['levels']).map(_DetailLevel.fromMap).toList(),
      cep: _statsOf(effMap, 'CEP'),
      bepc: _statsOf(effMap, 'BEPC'),
      bac: _statsOf(effMap, 'BAC'),
      cap: _statsOf(effMap, 'CAP'),
      presentations:
          listOf(j['presentations']).map(_DetailPresentation.fromMap).toList(),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// PatronatSchoolsSection — réplique de FederisSchoolsPage + FederisSchoolDetail
// ═════════════════════════════════════════════════════════════════════════════

class PatronatSchoolsSection extends ConsumerStatefulWidget {
  const PatronatSchoolsSection({super.key});

  @override
  ConsumerState<PatronatSchoolsSection> createState() =>
      _PatronatSchoolsSectionState();
}

class _PatronatSchoolsSectionState extends ConsumerState<PatronatSchoolsSection> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _candidateCtrl = TextEditingController();
  Timer? _searchTimer;
  PatronatRepository? _repo;

  // Liste des écoles rattachées (GET /federis/patronat/schools)
  bool _loading = true;
  List<PatronatSchool> _schools = const <PatronatSchool>[];
  String? _statusFilter; // null = Tous

  // Découverte du territoire + recherche (GET /schools/discover)
  bool _discovering = true;
  bool _searching = false;
  List<PatronatSchool> _discovered = const <PatronatSchool>[];
  List<PatronatSchool> _searchResults = const <PatronatSchool>[];

  // Demande de rattachement (POST /schools/request-link)
  String? _linkingId;

  // Fiche détail — navigation par état interne (aucune route)
  String? _selectedTenantId;
  bool _detailLoading = false;
  String? _detailError;
  _SchoolDetailData? _detail;
  String? _activeExamTab;
  String _candidateSearch = '';

  @override
  void initState() {
    super.initState();
    _repo = PatronatRepository(ref.read(apiClientProvider).dio);
    _loadAll();
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchCtrl.dispose();
    _candidateCtrl.dispose();
    super.dispose();
  }

  // ── Chargements ─────────────────────────────────────────────────────────────

  Future<void> _loadAll() async {
    if (mounted) setState(() => _loading = true);
    await Future.wait(<Future<void>>[_loadSchools(), _loadDiscovery()]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadSchools() async {
    final List<PatronatSchool> list = await _repo!.schools();
    if (!mounted) return;
    setState(() => _schools = list);
  }

  Future<void> _loadDiscovery() async {
    if (mounted) setState(() => _discovering = true);
    final List<PatronatSchool> list = await _repo!.schoolsDiscover();
    if (!mounted) return;
    setState(() {
      _discovered = list;
      _discovering = false;
    });
  }

  // ── Recherche d'écoles (debounce 400 ms — parité web) ──────────────────────

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    final String q = value.trim();
    if (q.length < 2) {
      setState(() {
        _searching = false;
        _searchResults = const <PatronatSchool>[];
      });
      return;
    }
    setState(() => _searching = true);
    _searchTimer = Timer(const Duration(milliseconds: 400), () async {
      final List<PatronatSchool> res = await _repo!.schoolsDiscover(query: q);
      // Parité web : la recherche filtre les écoles PAR LEUR NOM.
      final String needle = q.toLowerCase();
      final List<PatronatSchool> matched = res
          .where((PatronatSchool s) => s.name.toLowerCase().contains(needle))
          .toList();
      if (!mounted) return;
      setState(() {
        _searchResults = matched;
        _searching = false;
      });
    });
  }

  // ── Demande de rattachement (même corps que le web : { schoolTenantId }) ───

  Future<void> _requestLink(PatronatSchool school) async {
    setState(() => _linkingId = school.id);
    try {
      await _repo!
          .requestSchoolLink(<String, dynamic>{'schoolTenantId': school.id});
      if (!mounted) return;
      _toast(
        true,
        'Demande d’adhésion envoyée à « ${school.name} ». L’école doit accepter '
        'la demande avant que ses informations deviennent accessibles.',
      );
      _searchCtrl.clear();
      setState(() => _searchResults = const <PatronatSchool>[]);
      await Future.wait(<Future<void>>[_loadSchools(), _loadDiscovery()]);
    } catch (_) {
      if (!mounted) return;
      _toast(false, 'Erreur lors de la demande de rattachement.');
    } finally {
      if (mounted) setState(() => _linkingId = null);
    }
  }

  void _toast(bool success, String text) {
    final SnackBar snackBar = SnackBar(
      content: Text(text,
          style: const TextStyle(
              color: Colors.white, fontSize: 12, height: 1.35)),
      backgroundColor: success ? const Color(0xFF166534) : const Color(0xFFB91C1C),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  // ── Fiche détail (état interne — pas de route) ─────────────────────────────

  Future<void> _openDetail(String schoolTenantId) async {
    setState(() {
      _selectedTenantId = schoolTenantId;
      _detailLoading = true;
      _detailError = null;
      _detail = null;
      _activeExamTab = null;
      _candidateSearch = '';
      _candidateCtrl.clear();
    });
    final Map<String, dynamic>? raw = await _repo!.schoolDetail(schoolTenantId);
    if (!mounted) return;
    if (raw == null) {
      setState(() {
        _detailLoading = false;
        _detailError = 'Impossible de charger la fiche de l’école. Veuillez réessayer.';
      });
      return;
    }
    final _SchoolDetailData parsed = _SchoolDetailData.fromMap(raw);
    setState(() {
      _detailLoading = false;
      _detail = parsed;
      _activeExamTab = parsed.presentations.isNotEmpty
          ? parsed.presentations.first.examType
          : null;
    });
  }

  void _backToList() {
    setState(() {
      _selectedTenantId = null;
      _detailLoading = false;
      _detailError = null;
      _detail = null;
      _activeExamTab = null;
      _candidateSearch = '';
      _candidateCtrl.clear();
    });
  }

  // ── Dérivés ────────────────────────────────────────────────────────────────

  int get _joinedCount =>
      _schools.where((PatronatSchool s) => s.status == 'JOINED').length;

  int get _pendingCount =>
      _schools.where((PatronatSchool s) => s.status == 'PENDING').length;

  List<PatronatSchool> get _visibleSchools => _statusFilter == null
      ? _schools
      : _schools
          .where((PatronatSchool s) => s.status == _statusFilter)
          .toList();

  /// Écoles à solliciter — jamais sollicitées, refusées ou suspendues (web).
  int get _suggestedCount => _discovered
      .where((PatronatSchool s) =>
          s.status != 'PENDING' && s.status != 'JOINED')
      .length;

  /// Écoles déjà en rattachement — en attente ou rattachées (web).
  int get _inFlowCount => _discovered
      .where((PatronatSchool s) =>
          s.status == 'PENDING' || s.status == 'JOINED')
      .length;

  /// Écoles sans ville ni département (Localisation non renseignée — web).
  List<PatronatSchool> get _unlocatedSchools => _discovered
      .where((PatronatSchool s) =>
          (s.city == null || s.city!.isEmpty) &&
          (s.department == null || s.department!.isEmpty))
      .toList();

  List<_DetailCandidate> _filterCandidates(_DetailPresentation p) {
    final String q = _candidateSearch.trim().toLowerCase();
    if (q.isEmpty) return p.candidates;
    return p.candidates.where((_DetailCandidate c) {
      final String name = '${c.firstName} ${c.lastName}'.toLowerCase();
      return name.contains(q) ||
          c.matricule.toLowerCase().contains(q) ||
          c.registrationNumber.toLowerCase().contains(q) ||
          (c.series ?? '').toLowerCase().contains(q) ||
          (c.schoolClass ?? '').toLowerCase().contains(q);
    }).toList();
  }

  String _detailStatusFor(_SchoolDetailData data) {
    for (final PatronatSchool s in _schools) {
      if (s.id == _selectedTenantId) return s.status;
    }
    return data.school.joinedAt?.isNotEmpty == true ? 'JOINED' : 'PENDING';
  }

  // ── Petits builders partagés ───────────────────────────────────────────────

  Widget _fedSectionTitle(IconData icon, String title) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 15, color: kFederisNavy900),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title,
              style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
        ),
      ],
    );
  }

  Widget _infoCell(String label, String value, {String? secondary}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label.toUpperCase(),
              style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF9CA3AF),
                  letterSpacing: 0.8)),
          const SizedBox(height: 3),
          Text(value,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1F2937),
                  height: 1.35)),
          if (secondary != null && secondary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(secondary,
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF64748B))),
            ),
        ],
      ),
    );
  }

  Widget _schoolLogo(String name,
      {double size = 40, double fontSize = 12, double radius = 10}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: kFederisNavy900,
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: Text(
        name.length >= 2
            ? name.substring(0, 2).toUpperCase()
            : name.toUpperCase(),
        style: TextStyle(
            color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _statusChip(String status, {double fontSize = 9}) {
    final _StatusStyle st = _statusStyleOf(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: st.bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(st.label.toUpperCase(),
          style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: st.fg,
              letterSpacing: 0.3)),
    );
  }

  Widget _pill(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label.toUpperCase(),
          style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              color: fg,
              letterSpacing: 0.4)),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // VUE LISTE — FederisSchoolsPage
  // ═══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    // Fiche détail d'une école — remplace la liste tant qu'une école est
    // sélectionnée (web : remplacement de page + bouton retour).
    if (_selectedTenantId != null) return _buildDetail();
    return _buildList();
  }

  Widget _buildList() {
    return RefreshIndicator(
      color: kFederisNavy900,
      onRefresh: _loadAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          // Badge module + en-tête (web : fed-badge + h1 + compteurs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: kFederisGold500.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text('Module réseau',
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: kFederisNavy900,
                        letterSpacing: 0.5)),
              ),
            ),
          ),
          PatronatSectionHeader(
            title: 'Écoles rattachées',
            subtitle:
                '$_joinedCount école(s) rattachée(s) · $_pendingCount en attente',
          ),
          _buildStatusFilters(),
          const SizedBox(height: 12),
          _buildSearchCard(),
          const SizedBox(height: 12),
          _buildTerritoryCard(),
          const SizedBox(height: 12),
          _buildAttachedSection(),
        ],
      ),
    );
  }

  // ── Filtres par statut (JOINED / PENDING / REJECTED / SUSPENDED) ───────────

  Widget _buildStatusFilters() {
    return SizedBox(
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (final (String? value, String label) in _kStatusFilters)
              _filterChip(label, value),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, String? value) {
    final bool active = _statusFilter == value;
    final _StatusStyle? st =
        value == null ? null : _statusStyleOf(value);
    final Color bg = active ? (st?.bg ?? kFederisNavy900) : Colors.white;
    final Color fg = active ? (st?.fg ?? Colors.white) : const Color(0xFF4B5563);
    final Color border =
        active ? (st?.fg ?? kFederisNavy900) : const Color(0xFFD1D5DB);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _statusFilter = value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: fg)),
        ),
      ),
    );
  }

  // ── Carte « Rechercher une école » (web : section EN HAUT) ─────────────────

  Widget _buildSearchCard() {
    final String query = _searchCtrl.text.trim();
    final bool queryActive = query.length >= 2;
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('Rechercher une école',
              style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 5),
          const Text(
            'Vous ne trouvez pas une école dans la liste de votre territoire ? '
            'Recherchez-la par son nom dans tout Academia Helm. Elle devra '
            'accepter votre demande avant tout partage d’informations — l’accès '
            'reste contrôlé et jamais total.',
            style: TextStyle(
                fontSize: 11.5, color: Color(0xFF64748B), height: 1.5),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Nom de l’école (minimum 2 caractères)…',
              prefixIcon:
                  const Icon(Icons.search, size: 18, color: Color(0xFF94A3B8)),
              suffixText: _searching ? 'Recherche…' : null,
              suffixStyle:
                  const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 12),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFD1D5DB))),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: kFederisNavy900)),
            ),
          ),
          const SizedBox(height: 12),
          if (_searchResults.isNotEmpty) ...<Widget>[
            _resultsBox(),
            const SizedBox(height: 10),
          ],
          if (queryActive && !_searching && _searchResults.isEmpty)
            Text(
              'Aucune école Academia Helm trouvée pour « $query ». Vous pouvez '
              'créer une école minimale ci-dessous ou inviter l’établissement à '
              'rejoindre Academia Helm.',
              style: const TextStyle(
                  fontSize: 11.5, color: Color(0xFF64748B), height: 1.5),
            ),
        ],
      ),
    );
  }

  Widget _resultsBox() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 288),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFDBEAFE)),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            children: <Widget>[
              for (int i = 0; i < _searchResults.length; i++) ...<Widget>[
                if (i > 0) Container(height: 1, color: const Color(0xFFEFF6FF)),
                _buildDiscoverRow(_searchResults[i], searchMode: true),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ── Carte « Écoles de votre territoire » (discover automatique web) ────────

  Widget _buildTerritoryCard() {
    final List<PatronatSchool> unlocated = _unlocatedSchools;
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.hub,
                            size: 16, color: kFederisNavy900),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Écoles de votre territoire',
                              style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: kFederisNavy900)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _discovering
                          ? 'Recherche des écoles Academia Helm de votre périmètre…'
                          : 'Les écoles de votre département apparaîtront ici '
                              'automatiquement.',
                      style: const TextStyle(
                          fontSize: 11.5, color: Color(0xFF64748B), height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _refreshButton(),
            ],
          ),
          const SizedBox(height: 12),
          if (_discovering) ...<Widget>[
            const _SkeletonBar(48),
            const SizedBox(height: 8),
            const _SkeletonBar(48),
            const SizedBox(height: 8),
            const _SkeletonBar(48),
          ] else if (_discovered.isEmpty) ...<Widget>[
            const Text(
              'Aucune école Academia Helm trouvée dans votre périmètre pour le '
              'moment. Utilisez la recherche ci-dessus pour trouver un '
              'établissement par son nom, ou créez une école hors Academia Helm.',
              style: TextStyle(
                  fontSize: 11.5, color: Color(0xFF64748B), height: 1.5),
            ),
          ] else ...<Widget>[
            Text(_scopeCountLine(),
                style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF94A3B8),
                    letterSpacing: 0.8)),
            const SizedBox(height: 10),
            _discoverRowsBox(),
            if (unlocated.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              _unlocatedBox(unlocated),
            ],
          ],
        ],
      ),
    );
  }

  String _scopeCountLine() {
    final StringBuffer b = StringBuffer(
        '${_discovered.length} école(s) Academia Helm dans le périmètre');
    if (_suggestedCount > 0) b.write(' · $_suggestedCount à solliciter');
    if (_inFlowCount > 0) b.write(' · $_inFlowCount déjà en rattachement');
    return b.toString();
  }

  Widget _refreshButton() {
    return Material(
      color: const Color(0xFFEFF6FF),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: _discovering
            ? null
            : () {
                _loadDiscovery();
                _loadSchools();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const <Widget>[
              Icon(Icons.refresh, size: 14, color: kFederisNavy900),
              SizedBox(width: 5),
              Text('Actualiser',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: kFederisNavy900)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _discoverRowsBox() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 384),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFDBEAFE)),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            children: <Widget>[
              for (int i = 0; i < _discovered.length; i++) ...<Widget>[
                if (i > 0) Container(height: 1, color: const Color(0xFFEFF6FF)),
                _buildDiscoverRow(_discovered[i], searchMode: false),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Ligne d'école découverte — logo + nom + localisation + statut +
  /// action « Demander l'adhésion » / « Demander le rattachement » (web
  /// SchoolRow) ; PENDING/JOINED affichent l'état italic à droite.
  Widget _buildDiscoverRow(PatronatSchool school, {required bool searchMode}) {
    final bool pending = school.status == 'PENDING';
    final bool joined = school.status == 'JOINED';
    final bool actionable = !pending && !joined;
    final String location = <String>[
      if (school.city?.isNotEmpty == true) school.city!,
      if (school.department?.isNotEmpty == true) school.department!,
      if (school.phone?.isNotEmpty == true) school.phone!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          _schoolLogo(school.name, size: 36, fontSize: 10, radius: 8),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(school.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: kFederisNavy900)),
                if (location.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(location,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF94A3B8))),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (actionable)
            _requestButton(
              school,
              label: searchMode
                  ? 'Demander le rattachement'
                  : 'Demander l’adhésion',
            )
          else
            SizedBox(
              width: 148,
              child: Text(
                pending
                    ? 'Demande envoyée — en attente de l’école'
                    : 'Rattachée',
                textAlign: TextAlign.right,
                style: const TextStyle(
                    fontSize: 10,
                    fontStyle: FontStyle.italic,
                    color: Color(0xFF94A3B8),
                    height: 1.3),
              ),
            ),
        ],
      ),
    );
  }

  Widget _requestButton(PatronatSchool school, {required String label}) {
    final bool busy = _linkingId == school.id;
    return Opacity(
      opacity: busy ? 0.65 : 1,
      child: Material(
        color: kFederisNavy900,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: busy ? null : () => _requestLink(school),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: busy
                ? const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(Colors.white)))
                : Text(label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }

  /// Encadré ambre « Localisation non renseignée » (web : unlocatedSchools).
  Widget _unlocatedBox(List<PatronatSchool> schools) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        border: Border.all(color: const Color(0xFFFDE68A)),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('Localisation non renseignée',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF92400E))),
                SizedBox(height: 3),
                Text(
                  'Ces écoles Academia Helm n’ont pas encore précisé leur ville '
                  'ni leur département — sollicitez-les ici si elles se '
                  'trouvent dans votre périmètre.',
                  style: TextStyle(
                      fontSize: 10.5, color: Color(0xFFB45309), height: 1.45),
                ),
              ],
            ),
          ),
          for (int i = 0; i < schools.length; i++) ...<Widget>[
            Container(height: 1, color: const Color(0xFFFEF3C7)),
            ColoredBox(
              color: Colors.white,
              child: _buildDiscoverRow(schools[i], searchMode: false),
            ),
          ],
        ],
      ),
    );
  }

  // ── Liste des écoles rattachées (web : LinkedSchoolsTable) ─────────────────

  Widget _buildAttachedSection() {
    if (_loading) {
      return const _FedCard(child: _SkeletonBar(200));
    }
    if (_schools.isEmpty) {
      return _FedCard(
        child: Column(
          children: <Widget>[
            const Icon(Icons.location_city,
                size: 30, color: Color(0xFFD1D5DB)),
            const SizedBox(height: 10),
            const Text(
              'Aucune école rattachée pour le moment. Sollicitez les écoles de '
              'votre territoire ci-dessus ou utilisez la recherche pour '
              'envoyer une demande d’adhésion.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 11.5, color: Color(0xFF64748B), height: 1.5),
            ),
          ],
        ),
      );
    }
    final List<PatronatSchool> visible = _visibleSchools;
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < visible.length; i++) {
      if (i > 0) rows.add(Container(height: 1, color: const Color(0xFFF1F5F9)));
      rows.add(_buildSchoolRow(visible[i]));
    }
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            color: const Color(0xFFF7F9FC),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: const Text('École',
                style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                    letterSpacing: 0.8)),
          ),
          ...rows,
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 22),
              child: Text('Aucune école pour ce filtre.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontStyle: FontStyle.italic,
                      color: Color(0xFF94A3B8))),
            ),
        ],
      ),
    );
  }

  Widget _buildSchoolRow(PatronatSchool school) {
    final bool clickable = school.status == 'JOINED';
    final String dateLine = school.linkedAt != null
        ? 'Rattachée le ${_fedDate(school.linkedAt)}'
        : 'Demande en attente';
    final String contactLine = <String>[
      if (school.phone?.isNotEmpty == true) school.phone!,
      if (school.email?.isNotEmpty == true) school.email!,
    ].join(' · ');
    final String location =
        (school.city?.isNotEmpty == true) ? school.city! : '—';
    final String department = school.department ?? '';
    return InkWell(
      onTap: clickable ? () => _openDetail(school.id) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                _schoolLogo(school.name, size: 34, fontSize: 10, radius: 8),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(school.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: kFederisNavy900)),
                          ),
                          if (clickable)
                            const Icon(Icons.chevron_right,
                                size: 15, color: Color(0xFFCBD5E1)),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(dateLine,
                          style: const TextStyle(
                              fontSize: 10.5, color: Color(0xFF94A3B8))),
                      if (contactLine.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(contactLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF94A3B8))),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _statusChip(school.status),
              ],
            ),
            const SizedBox(height: 10),
            _metaRow('Localisation', location,
                secondary: department.isNotEmpty ? department : null),
            _metaRow('Type',
                school.schoolType?.isNotEmpty == true
                    ? school.schoolType!
                    : 'Academia Helm'),
            _metaRow('Candidats présentés',
                school.candidatesCount == 0
                    ? 'Aucun'
                    : '${school.candidatesCount}',
                italic: school.candidatesCount == 0),
          ],
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value,
      {String? secondary, bool italic = false}) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 122,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF94A3B8))),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(value,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF334155),
                        fontStyle:
                            italic ? FontStyle.italic : FontStyle.normal)),
                if (secondary != null && secondary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(secondary,
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF94A3B8))),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // VUE DÉTAIL — FederisSchoolDetail
  // ═══════════════════════════════════════════════════════════════════════════

  Widget _buildDetail() {
    const EdgeInsets pagePadding = EdgeInsets.fromLTRB(16, 12, 16, 24);
    if (_detailLoading) {
      return ListView(
        padding: pagePadding,
        children: const <Widget>[
          SizedBox(height: 8),
          _SkeletonBar(34, width: 170),
          SizedBox(height: 14),
          _SkeletonBar(110),
          SizedBox(height: 14),
          _SkeletonBar(220),
        ],
      );
    }
    if (_detailError != null || _detail == null) {
      return ListView(
        padding: pagePadding,
        children: <Widget>[
          _backButton(),
          const SizedBox(height: 14),
          _FedCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 26),
              child: Column(
                children: <Widget>[
                  const Icon(Icons.warning_amber_rounded,
                      size: 30, color: Color(0xFFFBBF24)),
                  const SizedBox(height: 10),
                  Text(_detailError ?? 'Fiche indisponible.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF475569),
                          height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final _SchoolDetailData data = _detail!;
    return ListView(
      padding: pagePadding,
      children: <Widget>[
        _backButton(),
        const SizedBox(height: 14),
        _detailHeaderCard(data),
        const SizedBox(height: 12),
        _detailInfosCard(data),
        const SizedBox(height: 12),
        _detailLevelsCard(data),
        const SizedBox(height: 12),
        _detailEffectifsCard(data),
        const SizedBox(height: 12),
        _detailCandidatesCard(data),
      ],
    );
  }

  Widget _backButton() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: _backToList,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.chevron_left, size: 18, color: kFederisNavy900),
              SizedBox(width: 2),
              Text('Retour aux écoles rattachées',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
            ],
          ),
        ),
      ),
    );
  }

  // ── En-tête : identité de l'école + totaux rapides ─────────────────────────

  Widget _detailHeaderCard(_SchoolDetailData data) {
    final _SchoolInfo school = data.school;
    final int totalStudents = data.levels
        .fold<int>(0, (int acc, _DetailLevel l) => acc + l.students);
    final int totalPresented = data.presentations.fold<int>(
        0, (int acc, _DetailPresentation p) => acc + p.candidates.length);
    final List<String> parts = <String>[
      school.joinedAt?.isNotEmpty == true
          ? 'Rattachée le ${_fedDate(school.joinedAt)}'
          : 'Rattachement en cours',
      if (school.patronatName?.isNotEmpty == true)
        'Patronat ${school.patronatName}'
            '${school.patronatTerritory?.isNotEmpty == true ? ' (${school.patronatTerritory})' : ''}',
      if (data.academicYear?.isNotEmpty == true)
        'Année scolaire ${data.academicYear}',
    ];
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _schoolLogo(school.name, size: 54, fontSize: 16, radius: 12),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(school.name,
                        style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: kFederisNavy900,
                            height: 1.25)),
                    const SizedBox(height: 4),
                    Text(parts.join(' · '),
                        style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFF64748B),
                            height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _statusChip(_detailStatusFor(data), fontSize: 8),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _pill('$totalStudents élèves en classes d’examen',
                  const Color(0xFFEFF6FF), kFederisNavy900),
              _pill(
                  '$totalPresented ${_plural(totalPresented, 'candidat')} '
                  'présenté${totalPresented > 1 ? 's' : ''}',
                  const Color(0xFFF0FDF4),
                  const Color(0xFF166534)),
            ],
          ),
        ],
      ),
    );
  }

  // ── Informations de l'établissement ────────────────────────────────────────

  Widget _detailInfosCard(_SchoolDetailData data) {
    final _SchoolInfo school = data.school;
    final String tel = <String>[
      if (school.phone?.isNotEmpty == true) school.phone!,
      if (school.secondaryPhone?.isNotEmpty == true) school.secondaryPhone!,
    ].join(' · ');
    final String cityDept = <String>[
      if (school.city?.isNotEmpty == true) school.city!,
      if (school.department?.isNotEmpty == true) school.department!,
    ].join(', ');
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _fedSectionTitle(
              Icons.location_city, 'Informations de l’établissement'),
          const SizedBox(height: 6),
          if (school.promoteur?.isNotEmpty == true)
            _infoCell('Promoteur', school.promoteur!),
          if (school.directeur?.isNotEmpty == true)
            _infoCell('Direction', school.directeur!),
          _infoCell('Adresse', school.address ?? '—', secondary: cityDept),
          _infoCell('Téléphone', tel.isEmpty ? '—' : tel),
          _infoCell('Email', school.email ?? '—'),
          if (school.website?.isNotEmpty == true)
            _infoCell('Site web', school.website!),
          _infoCell(
              'Type',
              school.schoolType?.isNotEmpty == true
                  ? school.schoolType!
                  : 'Academia Helm'),
        ],
      ),
    );
  }

  // ── Niveaux scolaires de l'établissement ───────────────────────────────────

  Widget _detailLevelsCard(_SchoolDetailData data) {
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _fedSectionTitle(
              Icons.school, 'Niveaux scolaires de l’établissement'),
          const SizedBox(height: 4),
          const Text(
            'Niveaux couverts par l’école selon ses classes réelles — chaque '
            'niveau conduit à un examen national.',
            style: TextStyle(
                fontSize: 11, color: Color(0xFF64748B), height: 1.45),
          ),
          const SizedBox(height: 12),
          if (data.levels.isEmpty)
            const Text(
              'Aucune classe d’examen enregistrée pour l’année scolaire en cours.',
              style: TextStyle(
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                  color: Color(0xFF64748B)),
            )
          else
            for (final _DetailLevel level in data.levels)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFDBEAFE)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(level.cycle.toUpperCase(),
                              style: const TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF94A3B8),
                                  letterSpacing: 0.6)),
                          const SizedBox(height: 2),
                          Text('Classe de ${level.classe}',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: kFederisNavy900)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text('${level.students}',
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF1F2937))),
                        Text('élèves · ${level.examLabel}',
                            style: const TextStyle(
                                fontSize: 9.5, color: Color(0xFF94A3B8))),
                      ],
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  // ── Effectifs des classes d'examen ─────────────────────────────────────────

  Widget _detailEffectifsCard(_SchoolDetailData data) {
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _fedSectionTitle(Icons.groups, 'Effectifs des classes d’examen'),
          const SizedBox(height: 4),
          const Text(
            'Effectifs issus de la base de données de l’école — la Terminale '
            'est catégorisée par série et le CAP par filière.',
            style: TextStyle(
                fontSize: 11, color: Color(0xFF64748B), height: 1.45),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(_effTile('CM2', 'CEP', data.cep.total)),
              const SizedBox(width: 8),
              Expanded(_effTile('3ème', 'BEPC', data.bepc.total)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(_effTile('Terminale', 'Baccalauréat', data.bac.total)),
              const SizedBox(width: 8),
              Expanded(_effTile('Terminale CAP', 'CAP', data.cap.total)),
            ],
          ),
          const SizedBox(height: 18),
          const Text('Terminale — effectifs par série',
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF94A3B8),
                  letterSpacing: 0.8)),
          const SizedBox(height: 8),
          _distributionBar(
              data.bac.bySerie, 'Aucune classe de Terminale enregistrée.'),
          const SizedBox(height: 16),
          const Text('CAP — effectifs par filière',
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF94A3B8),
                  letterSpacing: 0.8)),
          const SizedBox(height: 8),
          _distributionBar(data.cap.byFiliere, 'Aucune classe CAP enregistrée.'),
        ],
      ),
    );
  }

  Widget _effTile(String classe, String exam, int total) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDBEAFE)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: <Widget>[
          Text('Classe de $classe',
              style:
                  const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
          const SizedBox(height: 4),
          Text('$total',
              style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: kFederisNavy900)),
          const SizedBox(height: 3),
          Text('présentent le $exam',
              style:
                  const TextStyle(fontSize: 8.5, color: Color(0xFF94A3B8))),
        ],
      ),
    );
  }

  /// Barre de répartition (séries / filières) — équivalent DistributionBar.
  Widget _distributionBar(List<_LabelCount> items, String emptyLabel) {
    if (items.isEmpty) {
      return Text(emptyLabel,
          style: const TextStyle(
              fontSize: 10.5,
              fontStyle: FontStyle.italic,
              color: Color(0xFF94A3B8)));
    }
    final int maxCount =
        items.map((_LabelCount e) => e.count).reduce(math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final _LabelCount item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 104,
                  child: Text(item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF4B5563))),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 18,
                      child: _barFill(item.count, maxCount),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _barFill(int count, int maxCount) {
    final int pct =
        maxCount <= 0 ? 14 : math.max((count / maxCount * 100).round(), 14);
    return Row(
      children: <Widget>[
        Expanded(
          flex: pct,
          child: Container(
            color: kFederisNavy900.withValues(alpha: 0.8),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 6),
            child: FittedBox(
              child: Text('$count',
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Colors.white)),
            ),
          ),
        ),
        if (pct < 100)
          Expanded(flex: 100 - pct, child: Container(color: const Color(0xFFF1F5F9))),
      ],
    );
  }

  // ── Candidats présentés aux examens (sous-onglets dynamiques) ──────────────

  Widget _detailCandidatesCard(_SchoolDetailData data) {
    final List<_DetailPresentation> presentations = data.presentations;
    final String levelSuffix = data.levels.isEmpty
        ? ''
        : ' (${data.levels.map((_DetailLevel l) => l.examLabel).join(', ')})';
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _fedSectionTitle(Icons.check_circle, 'Candidats présentés aux examens'),
          const SizedBox(height: 4),
          const Text(
            'Un sous-onglet apparaît dès que l’école présente officiellement '
            'ses élèves à un examen — la liste officielle transmise au '
            'patronat s’affiche alors ici.',
            style: TextStyle(
                fontSize: 11, color: Color(0xFF64748B), height: 1.45),
          ),
          const SizedBox(height: 12),
          if (presentations.isEmpty)
            _noPresentationBox(levelSuffix)
          else ...<Widget>[
            _examTabs(presentations),
            const SizedBox(height: 12),
            _presentationContent(presentations),
          ],
        ],
      ),
    );
  }

  Widget _noPresentationBox(String levelSuffix) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB).withValues(alpha: 0.55),
        border: Border.all(color: const Color(0xFFFCD34D)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.info_outline, size: 26, color: Color(0xFFFBBF24)),
          const SizedBox(height: 10),
          const Text(
            'Aucun candidat n’a encore été présenté officiellement',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF334155)),
          ),
          const SizedBox(height: 4),
          Text(
            'Lorsque l’école transmettra ses listes$levelSuffix, un sous-onglet '
            'par examen apparaîtra ici avec la liste des candidats, et les '
            'compteurs du module seront mis à jour.',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 10.5, color: Color(0xFF64748B), height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _examTabs(List<_DetailPresentation> presentations) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (final _DetailPresentation p in presentations) _examTab(p),
          ],
        ),
      ),
    );
  }

  Widget _examTab(_DetailPresentation p) {
    final bool active = _activeExamTab == p.examType;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: active ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        elevation: active ? 1 : 0,
        shadowColor: const Color(0x14000000),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () {
            setState(() {
              _activeExamTab = p.examType;
              _candidateSearch = '';
              _candidateCtrl.clear();
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(_kExamTabLabels[p.examType] ?? p.examType,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color: active
                            ? kFederisNavy900
                            : const Color(0xFF6B7280))),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color:
                        active ? kFederisNavy900 : const Color(0xFFE5E7EB),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('${p.candidates.length}',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? Colors.white
                              : const Color(0xFF4B5563))),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _presentationContent(List<_DetailPresentation> presentations) {
    _DetailPresentation? active;
    for (final _DetailPresentation p in presentations) {
      if (p.examType == _activeExamTab) {
        active = p;
        break;
      }
    }
    active ??= presentations.first;
    final String examMeta = active.examName?.isNotEmpty == true
        ? 'Campagne ${active.examName} (${active.examCode})'
        : (_kExamTabFull[active.examType] ?? active.examType);
    final List<_DetailCandidate> filtered = _filterCandidates(active);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '$examMeta · ${active.candidates.length} '
          '${_plural(active.candidates.length, 'candidat')} '
          'présenté${active.candidates.length > 1 ? 's' : ''} officiellement',
          style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _candidateCtrl,
          onChanged: (String v) => setState(() => _candidateSearch = v),
          decoration: InputDecoration(
            hintText: 'Rechercher un candidat (nom, matricule, série)…',
            prefixIcon:
                const Icon(Icons.search, size: 16, color: Color(0xFF94A3B8)),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFD1D5DB))),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: kFederisNavy900)),
          ),
        ),
        const SizedBox(height: 10),
        _candidateTable(active, filtered),
        if (_candidateSearch.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            '${filtered.length} ${_plural(filtered.length, 'candidat')} '
            'affiché${filtered.length > 1 ? 's' : ''} sur '
            '${active.candidates.length}',
            style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8)),
          ),
        ],
      ],
    );
  }

  /// Tableau des candidats — parité responsive web : la colonne « Naissance »
  /// est masquée sous 768 px (hidden md:table-cell côté web).
  Widget _candidateTable(
      _DetailPresentation p, List<_DetailCandidate> filtered) {
    final bool isBac = p.examType == 'BAC';
    final bool hasSeries = p.examType == 'BAC' || p.examType == 'CAP';
    final bool showBirth = MediaQuery.of(context).size.width >= 768;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 384),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFDBEAFE)),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              color: const Color(0xFFF7F9FC),
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: <Widget>[
                  _th('Matricule', 3),
                  _th('Nom et prénoms', 4),
                  _th('Sexe', 2),
                  if (showBirth) _th('Naissance', 3),
                  if (hasSeries) _th(isBac ? 'Série' : 'Filière / Classe', 3),
                ],
              ),
            ),
            for (final _DetailCandidate c in filtered)
              _candidateRow(c,
                  hasSeries: hasSeries, isBac: isBac, showBirth: showBirth),
            if (filtered.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 28),
                child: Text(
                  'Aucun candidat ne correspond à la recherche.',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _th(String label, int flex) {
    return Expanded(
      flex: flex,
      child: Text(label.toUpperCase(),
          style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.6)),
    );
  }

  Widget _candidateRow(
    _DetailCandidate c, {
    required bool hasSeries,
    required bool isBac,
    required bool showBirth,
  }) {
    final String matricule =
        c.matricule.isNotEmpty ? c.matricule : c.registrationNumber;
    final String seriesCell;
    if (isBac) {
      seriesCell =
          c.series?.isNotEmpty == true ? 'Série ${c.series}' : '—';
    } else {
      seriesCell = c.schoolClass?.isNotEmpty == true
          ? c.schoolClass!
          : (c.series?.isNotEmpty == true ? c.series! : '—');
    }
    return Container(
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFFEFF6FF)))),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Text(matricule,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: Color(0xFF475569))),
          ),
          Expanded(
            flex: 4,
            child: Text('${c.lastName} ${c.firstName}'.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: kFederisNavy900)),
          ),
          Expanded(
            flex: 2,
            child: Text(c.gender ?? '—',
                style: const TextStyle(
                    fontSize: 11, color: Color(0xFF475569))),
          ),
          if (showBirth)
            Expanded(
              flex: 3,
              child: Text(_fedDate(c.dateOfBirth),
                  style: const TextStyle(
                      fontSize: 10, color: Color(0xFF64748B))),
            ),
          if (hasSeries)
            Expanded(
              flex: 3,
              child: Text(seriesCell,
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF475569))),
            ),
        ],
      ),
    );
  }
}

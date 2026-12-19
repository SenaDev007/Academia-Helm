import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_pdf_exports.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Certificats de Scolarité » — REFONTE 2026-12-12 (demande promoteur)
// Miroir de CertificateScolariteContent.tsx (web) :
//   • Hiérarchie NIVEAUX → CLASSES → ÉLÈVES (comme le module Examens) ;
//   • Le bouton « Certificat » OUvre un PANNEAU D'ÉDITION (bottom-sheet) :
//     champs assiduité / conduite / travail / observation à vérifier et
//     renseigner, dates DYNAMIQUES préremplies et modifiables (GET
//     /students/:id/certificate-data), numéro EduMaster ;
//   • VALIDER → PDF natif FORMAT A5 (students_pdf_exports.dart) : en-tête
//     officiel République/Ministère/École + logo, champs manuscrits
//     (Caveat) — bleu gras, observation en ROUGE — cachet + signature du
//     directeur DU NIVEAU (même source que les bulletins), puis
//     enregistrement dans Téléchargements publics.
// ═══════════════════════════════════════════════════════════════════════════

class StudentsCertificatesTab extends ConsumerStatefulWidget {
  const StudentsCertificatesTab({super.key});

  @override
  ConsumerState<StudentsCertificatesTab> createState() =>
      _StudentsCertificatesTabState();
}

class _StudentsCertificatesTabState
    extends ConsumerState<StudentsCertificatesTab> {
  final _CertificatesRepository _repo = _CertificatesRepository(null);
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  String? _error;
  // ⭐ FIX 2026-12-19 « 0 classe partout » — l'ANCIENNE implémentation appelait
  //    /all-classes (route BFF WEB Next.js — inexistante sur l'API NestJS)
  //    → réponse null → _allClasses vide → « 0 classe » à tous les niveaux.
  //    Désormais : /classes paginée (endpoint réel de l'API, même source que
  //    Finance/Discipline mobile), avec schoolLevel inclus pour la hiérarchie.
  //    Les élèves sont chargés PAR CLASSE via le filtre classId (comme le web)
  //    + effectifs VRAIS par classe (compteur API limit=1) — fini les élèves
  //    d'une autre classe ou le sous-ensemble tronqué aux 50 premiers.
  List<_AllClass> _allClasses = const <_AllClass>[];
  Map<String, int> _classCounts = const <String, int>{};
  List<_CertStudent> _classStudents = const <_CertStudent>[];
  bool _loadingStudents = false;
  _SchoolIdentity? _identity;

  // ── Navigation par étapes (niveau → classe → élèves) ──
  String? _selectedLevel;
  _AllClass? _selectedClass;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? enriched =
          ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      if (year.isEmpty) {
        year = await _repo.activeYearId() ?? '';
      }
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.allClasses(year),
        _repo.identity(),
      ]);
      if (!mounted) return;
      setState(() {
        _allClasses = res[0] as List<_AllClass>;
        _identity = res[1] as _SchoolIdentity?;
        _loading = false;
      });
      _loadClassCounts(year);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _CertificatesRepository.messageOf(e);
      });
    }
  }

  /// ⭐ FIX 2026-12-19 — effectifs VRAIS par classe (compteur API via classId
  ///    + limit=1 → champ `total` de la réponse paginée). Par lots de 6.
  Future<void> _loadClassCounts(String year) async {
    if (year.isEmpty || _allClasses.isEmpty) return;
    final Map<String, int> counts = <String, int>{};
    for (int i = 0; i < _allClasses.length; i += 6) {
      final int end = (i + 6 < _allClasses.length) ? i + 6 : _allClasses.length;
      final List<_AllClass> batch = _allClasses.sublist(i, end);
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        for (final _AllClass c in batch)
          _repo.classStudentCount(year, c.id).then((int? n) => <String, int?>{c.id: n}),
      ]);
      for (final dynamic r in results) {
        final Map<String, int?> m = r as Map<String, int?>;
        m.forEach((String id, int? n) {
          if (n != null) counts[id] = n;
        });
      }
      if (!mounted) return;
      setState(() => _classCounts = Map<String, int>.from(counts));
    }
    if (!mounted) return;
    setState(() => _classCounts = Map<String, int>.from(counts));
  }

  /// ⭐ FIX 2026-12-19 — élèves de la classe sélectionnée (filtre classId,
  ///    pagination complète 200/page — mêmes vraies classes que le web).
  Future<void> _loadClassStudents(String year, _AllClass cl) async {
    setState(() => _loadingStudents = true);
    try {
      final List<_CertStudent> list = await _repo.classStudents(year, cl.id);
      if (!mounted) return;
      setState(() {
        _classStudents = list;
        _loadingStudents = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _classStudents = const <_CertStudent>[];
        _loadingStudents = false;
      });
    }
  }

  // ── Étape 1 : cartes NIVEAUX (groupées depuis /all-classes) ──
  List<_AllClass> get _classesOfLevel => _allClasses
      .where((_AllClass c) => _selectedLevel != null && c.levelCode == _selectedLevel)
      .toList();

  // ── Étape 3 : élèves de la classe sélectionnée (chargés via classId) ──
  List<_CertStudent> get _studentsOfClass {
    if (_selectedClass == null) return const <_CertStudent>[];
    final List<_CertStudent> byClass = _classStudents;
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return byClass;
    return byClass
        .where((_CertStudent s) =>
            '${s.lastName} ${s.firstName}'.toLowerCase().contains(q) ||
            s.matricule.toLowerCase().contains(q))
        .toList();
  }

  Future<void> _openCertificate(_CertStudent s) async {
    final _SchoolIdentity? identity = _identity ?? await _repo.identity();
    if (!mounted) return;
    if (identity != null) setState(() => _identity = identity);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _CertificateSheet(
        student: s,
        identity: identity,
        yearId: ref.read(authControllerProvider).tenant?.academicYearId ?? '',
        levelCode: _selectedLevel ?? 'PRIMAIRE',
        tenantName: ref.read(authControllerProvider).tenant?.name ?? '',
        repo: _repo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 72, radius: 14),
            ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    // ── ÉTAPE 3 : élèves de la classe ──
    if (_selectedClass != null) {
      final List<_CertStudent> filtered = _studentsOfClass;
      if (_loadingStudents) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            _StepHeader(
              title: _selectedClass!.name,
              subtitle:
                  '${_levelLabel(_selectedLevel)} · chargement des élèves…',
              onBack: () => setState(() => _selectedClass = null),
            ),
            const SizedBox(height: 12),
            for (int i = 0; i < 4; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: ShimmerBox(width: double.infinity, height: 64, radius: 12),
              ),
          ],
        );
      }
      return RefreshIndicator(
        color: HelmPalette.navySite,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            _StepHeader(
              title: _selectedClass!.name,
              subtitle:
                  '${_levelLabel(_selectedLevel)} · ${filtered.length} élève(s) — « Certificat » ouvre la fiche éditable (A5)',
              onBack: () => setState(() => _selectedClass = null),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: _fieldDecoration('Rechercher un élève…', null),
              style: const TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            if (filtered.isEmpty)
              HelmCard(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: <Widget>[
                      const Icon(Icons.info_outline, size: 34, color: Color(0xFFCBD5E1)),
                      const SizedBox(height: 8),
                      const Text(
                        'Aucun élève trouvé dans cette classe',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700),
                      ),
                    ],
                  ),
                ),
              )
            else
              ...List<Widget>.generate(filtered.length, (int i) {
                final _CertStudent s = filtered[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FadeSlideIn(
                    delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                    child: HelmCard(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: <Widget>[
                          SizedBox(
                            width: 26,
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF94A3B8)),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  s.displayName,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.graphite900),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Matricule : ${s.matricule.isEmpty ? (s.studentCode.isEmpty ? '—' : s.studentCode) : s.matricule}',
                                  style: const TextStyle(
                                      fontSize: 10.5, color: HelmPalette.graphite500),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: HelmPalette.navy600,
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              onTap: () => _openCertificate(s),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 9),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    const Icon(Icons.description_outlined,
                                        size: 13, color: Colors.white),
                                    const SizedBox(width: 5),
                                    const Text(
                                      'Certificat',
                                      style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      );
    }

    // ── ÉTAPE 2 : cartes CLASSES du niveau ──
    if (_selectedLevel != null) {
      final List<_AllClass> classes = _classesOfLevel
        ..sort((_AllClass a, _AllClass b) => a.name.compareTo(b.name));
      return RefreshIndicator(
        color: HelmPalette.navySite,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            _StepHeader(
              title: 'Niveau ${_levelLabel(_selectedLevel)}',
              subtitle:
                  'Étape 2 — sélectionnez la classe pour afficher ses élèves',
              onBack: () => setState(() => _selectedLevel = null),
            ),
            const SizedBox(height: 12),
            if (classes.isEmpty)
              HelmCard(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: <Widget>[
                      const Icon(Icons.school_outlined, size: 34, color: Color(0xFFCBD5E1)),
                      const SizedBox(height: 8),
                      const Text(
                        'Aucune classe configurée pour ce niveau',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700),
                      ),
                    ],
                  ),
                ),
              )
            else
              LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final bool wide = c.maxWidth >= 600;
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: wide ? 3 : 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: wide ? 2.6 : 1.9,
                    ),
                    itemCount: classes.length,
                    itemBuilder: (BuildContext ctx, int i) {
                      final _AllClass cl = classes[i];
                      // ⭐ FIX 2026-12-19 — VRAI total d'élèves (compteur API
                      //    via classId), plus un sous-ensemble tronqué.
                      final int? count = _classCounts[cl.id];
                      return InkWell(
                        onTap: () {
                          setState(() {
                            _selectedClass = cl;
                            _searchCtrl.clear();
                          });
                          _loadClassStudents(
                            ref.read(authControllerProvider).tenant?.academicYearId ?? '',
                            cl,
                          );
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: HelmPalette.borderLight),
                            boxShadow: HelmPalette.cardShadow,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: HelmPalette.navy600,
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      cl.name.isEmpty
                                          ? '?'
                                          : cl.name
                                              .trim()
                                              .substring(0, cl.name.trim().length < 2 ? 1 : 2)
                                              .toUpperCase(),
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.white),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      cl.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: HelmPalette.graphite900),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: <Widget>[
                                  const Icon(Icons.people_outline,
                                      size: 13, color: HelmPalette.graphite500),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${count ?? '…'} élève(s)',
                                    style: const TextStyle(
                                        fontSize: 10, color: HelmPalette.graphite500),
                                  ),
                                  const Spacer(),
                                  const Icon(Icons.chevron_right,
                                      size: 15, color: HelmPalette.navy600),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
          ],
        ),
      );
    }

    // ── ÉTAPE 1 : cartes NIVEAUX ──
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          _StepHeader(
            title: 'Certificat de Scolarité',
            subtitle: 'Étape 1 — sélectionnez le niveau scolaire',
            onBack: null,
            onRefresh: _load,
          ),
          const SizedBox(height: 12),
          ..._kCertLevels.map(((_AllClassLevelSpec, String, int) spec) {
            final String code = spec.$1.code;
            final String label = spec.$2;
            final IconData icon = spec.$1.icon;
            final int classCount = _allClasses
                .where((_AllClass c) => c.levelCode == code)
                .length;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                onTap: () => setState(() => _selectedLevel = code),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: HelmPalette.borderLight),
                    boxShadow: HelmPalette.cardShadow,
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: <Color>[HelmPalette.navy600, HelmPalette.navy700],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(icon, size: 21, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Niveau $label',
                              style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$classCount classe(s)',
                              style: const TextStyle(
                                  fontSize: 10.5, color: HelmPalette.graphite500),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: HelmPalette.navy600),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(String hint, String? label) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide:
              BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Niveaux officiels + helpers de navigation
// ═══════════════════════════════════════════════════════════════════════════

class _AllClassLevelSpec {
  final String code;
  final IconData icon;
  const _AllClassLevelSpec(this.code, this.icon);
}

const List<(_AllClassLevelSpec, String, int)> _kCertLevels =
    <(_AllClassLevelSpec, String, int)>[
  (_AllClassLevelSpec('MATERNELLE', Icons.child_care_outlined), 'Maternelle', 1),
  (_AllClassLevelSpec('PRIMAIRE', Icons.menu_book_outlined), 'Primaire', 2),
  (_AllClassLevelSpec('SECONDAIRE', Icons.science_outlined), 'Secondaire', 3),
];

String _levelLabel(String? code) {
  final (_AllClassLevelSpec, String, int) hit = _kCertLevels.firstWhere(
    ((_AllClassLevelSpec, String, int) e) => e.$1.code == code,
    orElse: () => _kCertLevels[1],
  );
  return hit.$2;
}

String _levelFromCode(String? raw) {
  final String c = (raw ?? '').toUpperCase();
  if (c.contains('MATERN') || c == 'NURSERY') return 'MATERNELLE';
  if (c.contains('PRIMAIRE') || c == 'PRIMARY') return 'PRIMAIRE';
  if (c.contains('SECONDAIRE') || c == 'SECONDARY') return 'SECONDAIRE';
  return 'PRIMAIRE';
}

/// En-tête d'étape (bandeau avec retour) — miroir de la navigation web.
class _StepHeader extends StatelessWidget {
  const _StepHeader({
    required this.title,
    required this.subtitle,
    required this.onBack,
    this.onRefresh,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onBack;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          if (onBack != null)
            InkWell(
              onTap: onBack,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.arrow_back,
                    size: 16, color: HelmPalette.graphite700),
              ),
            ),
          if (onBack != null) const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          if (onRefresh != null)
            InkWell(
              onTap: onRefresh,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.refresh, size: 16, color: HelmPalette.graphite500),
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// PANNEAU D'ÉDITION (bottom-sheet) — champs à vérifier + Valider → PDF A5
// ═══════════════════════════════════════════════════════════════════════════

class _CertificateSheet extends StatefulWidget {
  const _CertificateSheet({
    required this.student,
    required this.identity,
    required this.yearId,
    required this.levelCode,
    required this.tenantName,
    required this.repo,
  });

  final _CertStudent student;
  final _SchoolIdentity? identity;
  final String yearId;
  final String levelCode;
  final String tenantName;
  final _CertificatesRepository repo;

  @override
  State<_CertificateSheet> createState() => _CertificateSheetState();
}

class _CertificateSheetState extends State<_CertificateSheet> {
  static const List<String> _monthFr = <String>[
    '',
    'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
    'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
  ];

  bool _loadingData = true;
  bool _validating = false;
  String? _loadError;

  // Champs éditables (préremplis dynamiquement)
  final TextEditingController _assiduiteCtrl = TextEditingController();
  final TextEditingController _conduiteCtrl = TextEditingController();
  final TextEditingController _travailCtrl = TextEditingController();
  final TextEditingController _observationCtrl = TextEditingController();
  final TextEditingController _classNameCtrl = TextEditingController();
  final TextEditingController _eduMasterCtrl = TextEditingController();
  DateTime? _firstEnrollmentDate;
  DateTime? _classSinceDate;

  _CertData? _certData;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _assiduiteCtrl.dispose();
    _conduiteCtrl.dispose();
    _travailCtrl.dispose();
    _observationCtrl.dispose();
    _classNameCtrl.dispose();
    _eduMasterCtrl.dispose();
    super.dispose();
  }

  String _formatDateFR(String? d) {
    if (d == null || d.isEmpty) return '';
    final DateTime? date = DateTime.tryParse(d);
    if (date == null) return '';
    return '${date.day} ${_monthFr[date.month]} ${date.year}';
  }

  Future<void> _loadData() async {
    setState(() {
      _loadingData = true;
      _loadError = null;
    });
    final _CertData? data =
        await widget.repo.certificateData(widget.student.id, widget.yearId);
    if (!mounted) return;
    if (data == null) {
      // Échec réseau → la fiche reste ouverte, champs à saisir à la main.
      setState(() {
        _loadingData = false;
        _loadError =
            'Données dynamiques indisponibles (connexion) — remplissez les champs à la main.';
      });
      _classNameCtrl.text = widget.student.className;
      return;
    }
    _certData = data;
    if (data.firstEnrollmentDate != null) {
      _firstEnrollmentDate = DateTime.tryParse(data.firstEnrollmentDate!);
    }
    _firstEnrollmentDate ??= DateTime.tryParse(widget.student.enrollmentDate);
    if (data.classSinceDate != null) {
      _classSinceDate = DateTime.tryParse(data.classSinceDate!);
    }
    _classSinceDate ??= DateTime.tryParse(widget.student.enrollmentDate);
    _classNameCtrl.text = data.className ?? widget.student.className;
    _eduMasterCtrl.text = data.eduMaster ?? '';
    setState(() => _loadingData = false);
  }

  Future<void> _pickDate({required bool firstEnrollment}) async {
    final DateTime initial =
        (firstEnrollment ? _firstEnrollmentDate : _classSinceDate) ?? DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1990),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      helpText: firstEnrollment
          ? 'Date d\u2019inscription (1re entrée)'
          : 'Élève du cours — depuis le',
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (firstEnrollment) {
        _firstEnrollmentDate = picked;
      } else {
        _classSinceDate = picked;
      }
    });
  }

  Future<Uint8List?> _bytesFromDataUrl(String? dataUrl) async {
    if (dataUrl == null || dataUrl.isEmpty) return null;
    final int idx = dataUrl.indexOf('base64,');
    if (idx < 0) {
      // URL fichier → télécharger via dio
      try {
        final Response<List<int>> res = await widget.repo.dio.get<List<int>>(
          dataUrl,
          options: Options(responseType: ResponseType.bytes),
        );
        return Uint8List.fromList(res.data ?? <int>[]);
      } catch (_) {
        return null;
      }
    }
    try {
      return base64Decode(dataUrl.substring(idx + 7));
    } catch (_) {
      return null;
    }
  }

  Future<void> _validate() async {
    if (_validating) return;
    setState(() => _validating = true);
    try {
      final _SchoolIdentity? identity =
          widget.identity ?? await widget.repo.identity();
      final _CertData? data = _certData;
      // Images : logo (identité) + signature/cachets du directeur DU NIVEAU.
      final Uint8List? logoBytes =
          await _bytesFromDataUrl(identity?.logoUrl);
      final Uint8List? signatureBytes = await _bytesFromDataUrl(
          data?.director?.signatureDataUrl);
      final Uint8List? circularSealBytes = await _bytesFromDataUrl(
          data?.director?.nominativeCircularDataUrl);
      final Uint8List? rectangularSealBytes = await _bytesFromDataUrl(
          data?.director?.nominativeRectangularDataUrl);
      if (!mounted) return;

      final String schoolName = (identity?.schoolName.isNotEmpty ?? false)
          ? identity!.schoolName
          : (widget.tenantName.isNotEmpty ? widget.tenantName : 'Établissement');
      // Libellés officiels : République (défaut Bénin, miroir web) + ministère
      // du niveau (maternel/primaire vs secondaire — même split que le web).
      final String ministryLabel = widget.levelCode == 'SECONDAIRE'
          ? 'Ministère de l\u2019Enseignement Secondaire, de la Formation Technique et Professionnelle, de la Reconversion et l\u2019Insertion des Jeunes'
          : 'Ministère des Enseignements Maternel et Primaire';

      // runWithLoader renvoie void (ferme son loader + snackbar tout seul).
      await ExportService.runWithLoader(
        context,
        'Génération du certificat A5…',
        'Certificat validé — PDF A5 enregistré dans Téléchargements.',
        () => StudentsPdfExports.shareCertificatScolarite(
          // ⭐ Standard national des noms — document officiel normalisé.
          studentName: helmFormatFullName(
              firstName: widget.student.firstName,
              lastName: widget.student.lastName),
          placeOfBirth: widget.student.placeOfBirth,
          dateOfBirth: _formatDateFR(widget.student.dateOfBirth),
          matricule: widget.student.matricule.isNotEmpty
              ? widget.student.matricule
              : widget.student.studentCode,
          className: _classNameCtrl.text.trim(),
          firstEnrollmentDate:
              _firstEnrollmentDate != null ? _formatDateFR(_firstEnrollmentDate!.toIso8601String()) : '',
          classSinceDate:
              _classSinceDate != null ? _formatDateFR(_classSinceDate!.toIso8601String()) : '',
          schoolName: schoolName,
          directorName: data?.director?.holderName ?? identity?.directorName ?? '',
          city: identity?.city ?? '',
          assiduite: _assiduiteCtrl.text.trim(),
          conduite: _conduiteCtrl.text.trim(),
          travail: _travailCtrl.text.trim(),
          observation: _observationCtrl.text.trim(),
          ministryLabel: ministryLabel,
          schoolAddress: identity?.address ?? '',
          schoolPhone: identity?.phone ?? '',
          schoolEmail: identity?.email ?? '',
          eduMaster: _eduMasterCtrl.text.trim(),
          logoBytes: logoBytes,
          signatureBytes: signatureBytes,
          circularSealBytes: circularSealBytes,
          rectangularSealBytes: rectangularSealBytes,
        ),
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Génération impossible : $e'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _validating = false);
    }
  }

  // ── Aperçu A5 (148:210) avec style manuscrit pour les champs remplis ──
  static const Color _blue = Color(0xFF1D4ED8);
  static const Color _red = Color(0xFFDC2626);

  static const TextStyle _handStyle = TextStyle(
    fontFamily: 'Caveat',
    fontSize: 15,
    fontWeight: FontWeight.w700,
  );

  Widget _handSpan(String text, Color color) => Text(
        text,
        style: _handStyle.copyWith(color: color),
      );

  @override
  Widget build(BuildContext context) {
    final _SchoolIdentity? identity = widget.identity;
    final String schoolName = (identity?.schoolName.isNotEmpty ?? false)
        ? identity!.schoolName
        : (widget.tenantName.isNotEmpty ? widget.tenantName : 'Établissement');
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          // ⭐ P2 — laisse la place au clavier virtuel : la hauteur fixe du
          //    sheet est réduite du viewInsets.bottom quand le clavier s'ouvre.
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.92 -
                MediaQuery.of(context).viewInsets.bottom,
            child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.workspace_premium, size: 18, color: HelmPalette.navy600),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'Certificat de Scolarité — fiche éditable',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900),
                          ),
                          Text(
                            '$schoolName · ${widget.student.displayName}',
                            style: const TextStyle(
                                fontSize: 10.5, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 19, color: HelmPalette.graphite500),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: HelmPalette.borderLight),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (_loadingData)
                        const Row(
                          children: <Widget>[
                            SizedBox(
                              width: 14, height: 14,
                              child: CircularProgressIndicator(strokeWidth: 1.8),
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Chargement des données dynamiques (dates, EduMaster, directeur du niveau)…',
                                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                              ),
                            ),
                          ],
                        ),
                      if (_loadError != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Text(_loadError!,
                              style: const TextStyle(fontSize: 10.5, color: Color(0xFF92400E))),
                        ),

                      // ── Dates dynamiques (modifiables) ──
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _DateField(
                              label: 'Inscrit (1re entrée) — dynamique',
                              value: _firstEnrollmentDate != null
                                  ? _formatDateFR(_firstEnrollmentDate!.toIso8601String())
                                  : '',
                              onTap: () => _pickDate(firstEnrollment: true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _DateField(
                              label: 'Élève du cours — depuis le',
                              value: _classSinceDate != null
                                  ? _formatDateFR(_classSinceDate!.toIso8601String())
                                  : '',
                              onTap: () => _pickDate(firstEnrollment: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _textField('Élève du cours (classe)', _classNameCtrl),
                      const SizedBox(height: 8),
                      _textField('N° EduMaster (après le matricule)', _eduMasterCtrl,
                          hint: '—'),

                      // ── Notes manuscrites bleues ──
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _textField('Assiduité', _assiduiteCtrl,
                                hint: 'ex. Bonne', hand: true, color: _blue),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _textField('Conduite', _conduiteCtrl,
                                hint: 'ex. Très bonne', hand: true, color: _blue),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _textField('Travail', _travailCtrl,
                                hint: 'ex. Sérieux', hand: true, color: _blue),
                          ),
                        ],
                      ),
                      // ── Observation manuscrite rouge ──
                      const SizedBox(height: 8),
                      _textField('Observation particulière (rouge)', _observationCtrl,
                          hint: 'ex. Élève sérieux et appliqué…',
                          hand: true, color: _red, maxLines: 3),

                      const SizedBox(height: 14),
                      // ── APERÇU A5 (148 × 210) ──
                      const Text(
                        'APERÇU — FORMAT A5 (148 × 210 mm)',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite500,
                            letterSpacing: 1.2),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Container(
                          width: 250,
                          height: 355, // ratio A5
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFDF7),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE7E0CB)),
                          ),
                          child: SingleChildScrollView(
                            child: DefaultTextStyle(
                              style: const TextStyle(
                                  fontSize: 7.2,
                                  height: 1.55,
                                  fontFamily: 'serif',
                                  color: Color(0xFF1F2937)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Center(
                                    child: Text(
                                      'RÉPUBLIQUE DU BÉNIN\n'
                                      '${widget.levelCode == 'SECONDAIRE' ? 'Ministère de l\u2019Enseignement Secondaire…' : 'Ministère des Enseignements Maternel et Primaire'}',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 6.4, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Center(
                                    child: Text(
                                      schoolName,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 7.6, fontWeight: FontWeight.w800, color: HelmPalette.navy700),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: const Color(0xFF1F2937)),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                      child: const Text('CERTIFICAT DE SCOLARITE',
                                          style: TextStyle(fontSize: 7.4, fontWeight: FontWeight.w900)),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text('Le Directeur de l\u2019École $schoolName'),
                                  RichText(
                                    text: TextSpan(
                                      style: const TextStyle(fontSize: 7.2, color: Color(0xFF1F2937), fontFamily: 'serif'),
                                      children: <InlineSpan>[
                                        const TextSpan(text: 'Atteste que l\u2019élève : '),
                                        TextSpan(
                                            text: widget.student.displayName,
                                            style: _handStyle.copyWith(fontSize: 9, color: _blue)),
                                      ],
                                    ),
                                  ),
                                  Text('Né(e) à : ${widget.student.placeOfBirth.isEmpty ? '……………' : widget.student.placeOfBirth}'),
                                  Text('Le : ${widget.student.dateOfBirth.isNotEmpty ? _formatDateFR(widget.student.dateOfBirth) : '……………'}'),
                                  RichText(
                                    text: TextSpan(
                                      style: const TextStyle(fontSize: 7.2, color: Color(0xFF1F2937), fontFamily: 'serif'),
                                      children: <InlineSpan>[
                                        const TextSpan(text: 'Inscrit sous le N° Matricule : '),
                                        TextSpan(
                                            text: widget.student.matricule.isEmpty
                                                ? (widget.student.studentCode.isEmpty ? '…' : widget.student.studentCode)
                                                : widget.student.matricule,
                                            style: _handStyle.copyWith(fontSize: 8.6, color: _blue)),
                                        if (_eduMasterCtrl.text.trim().isNotEmpty) ...<InlineSpan>[
                                          const TextSpan(text: '  et le N° EduMaster : '),
                                          TextSpan(
                                              text: _eduMasterCtrl.text.trim(),
                                              style: _handStyle.copyWith(fontSize: 8.6, color: _blue)),
                                        ],
                                      ],
                                    ),
                                  ),
                                  RichText(
                                    text: TextSpan(
                                      style: const TextStyle(fontSize: 7.2, color: Color(0xFF1F2937), fontFamily: 'serif'),
                                      children: <InlineSpan>[
                                        const TextSpan(text: 'a fréquenté l\u2019École du : '),
                                        TextSpan(
                                            text: _firstEnrollmentDate != null
                                                ? _formatDateFR(_firstEnrollmentDate!.toIso8601String())
                                                : '……………',
                                            style: _handStyle.copyWith(fontSize: 8.6, color: _blue)),
                                        TextSpan(text: '  au : ${_formatDateFR(DateTime.now().toIso8601String())}'),
                                      ],
                                    ),
                                  ),
                                  RichText(
                                    text: TextSpan(
                                      style: const TextStyle(fontSize: 7.2, color: Color(0xFF1F2937), fontFamily: 'serif'),
                                      children: <InlineSpan>[
                                        const TextSpan(text: 'Élève du cours : '),
                                        TextSpan(
                                            text: _classNameCtrl.text.trim().isEmpty
                                                ? '…'
                                                : _classNameCtrl.text.trim(),
                                            style: _handStyle.copyWith(fontSize: 8.6, color: _blue)),
                                        const TextSpan(text: '  depuis le : '),
                                        TextSpan(
                                            text: _classSinceDate != null
                                                ? _formatDateFR(_classSinceDate!.toIso8601String())
                                                : '……………',
                                            style: _handStyle.copyWith(fontSize: 8.6, color: _blue)),
                                      ],
                                    ),
                                  ),
                                  const Text('et mérite les notes suivantes :'),
                                  _previewNote('Assiduité', _assiduiteCtrl.text),
                                  _previewNote('Conduite', _conduiteCtrl.text),
                                  _previewNote('Travail', _travailCtrl.text),
                                  Center(
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(vertical: 3),
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: const Color(0xFF1F2937)),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                      child: const Text('OBSERVATIONS PARTICULIERES',
                                          style: TextStyle(fontSize: 6.6, fontWeight: FontWeight.w900)),
                                    ),
                                  ),
                                  if (_observationCtrl.text.trim().isNotEmpty)
                                    Text(
                                      _observationCtrl.text.trim(),
                                      style: _handStyle.copyWith(fontSize: 8.4, color: _red),
                                    ),
                                  Container(
                                    height: 1,
                                    decoration: const BoxDecoration(
                                      border: Border(bottom: BorderSide(color: Color(0xFF94A3B8), style: BorderStyle.solid, width: 0.4)),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: <Widget>[
                                      Text('${identity?.city ?? ''}, le ${_formatDateFR(DateTime.now().toIso8601String())}'),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: <Widget>[
                                          const Text('Le Directeur',
                                              style: TextStyle(fontWeight: FontWeight.w800)),
                                          Text(
                                            _certData?.director?.holderName ??
                                                identity?.directorName ??
                                                '',
                                            style: _handStyle.copyWith(fontSize: 8.6, color: _blue),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      GradientButton(
                        label: _validating ? 'Validation…' : 'Valider — Sauvegarder (PDF A5)',
                        icon: Icons.task_alt_outlined,
                        loading: _validating,
                        onPressed: _validate,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Champs remplis en style manuscrit : bleu gras (assiduité, '
                        'conduite, travail, dates) — ROUGE pour l\u2019observation '
                        'particulière. Cachet + signature du directeur DU NIVEAU, '
                        'comme les bulletins.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 9.5,
                            fontStyle: FontStyle.italic,
                            color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
            ),
          ),
        ),
    );
  }

  Widget _previewNote(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Text('$label : '),
            if (value.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 2, right: 4),
                child: Text(value.trim(), style: _handStyle.copyWith(fontSize: 9, color: _blue)),
              ),
            const Expanded(
              child: SizedBox(
                height: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: Color(0xFF94A3B8), width: 0.4)),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _textField(String label, TextEditingController ctrl,
      {String? hint, bool hand = false, Color? color, int maxLines = 1}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite500,
              letterSpacing: 0.4),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: ctrl,
          maxLines: maxLines,
          onChanged: (_) => setState(() {}), // rafraîchir l'aperçu
          style: hand
              ? TextStyle(fontFamily: 'Caveat', fontSize: 17, color: color, height: 1.1)
              : const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
          decoration: _fieldDecoration(hint ?? '', null).copyWith(
            hintText: hint,
          ),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration(String hint, String? label) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide:
              BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 2),
            Row(
              children: <Widget>[
                const Icon(Icons.calendar_today_outlined, size: 12, color: HelmPalette.navy600),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    value.isEmpty ? 'Sélectionner…' : value,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: value.isEmpty ? HelmPalette.borderInput : HelmPalette.graphite900),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers _getRaw/_get/_clean que students_repository
// ═══════════════════════════════════════════════════════════════════════════
class _CertificatesRepository {
  _CertificatesRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository des certificats');
    }
    return d;
  }

  // ⭐ FIX 2026-12-19 — élèves de CETTE classe via le filtre classId
  //    (contraint à l'année académique côté API) + pagination complète
  //    (200/page, 5 pages max = 1000 élèves/classe — garde-fou anti-boucle).
  //    Réponse paginée {data, total, page, limit, totalPages}.
  Future<List<_CertStudent>> classStudents(String yearId, String classId) async {
    final List<_CertStudent> collected = <_CertStudent>[];
    const int pageSize = 200;
    for (int page = 1; page <= 5; page++) {
      final Map<String, dynamic>? data = await _get(
        '/students',
        query: <String, dynamic>{
          'classId': classId,
          'academicYearId': yearId,
          'status': 'ACTIVE',
          'limit': pageSize,
          'page': page,
        },
      );
      if (data == null) break;
      final List<dynamic> list =
          data['data'] is List ? data['data'] as List<dynamic> : const <dynamic>[];
      collected.addAll(list
          .whereType<Map<String, dynamic>>()
          .map(_CertStudent.fromJson));
      final int total = (data['total'] is num) ? (data['total'] as num).toInt() : collected.length;
      if (collected.length >= total || list.length < pageSize) break;
    }
    return collected;
  }

  /// Effectif d'UNE classe — compteur paginé de /students (classId + limit=1).
  Future<int?> classStudentCount(String yearId, String classId) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'classId': classId,
        'academicYearId': yearId,
        'status': 'ACTIVE',
        'limit': 1,
      },
    );
    if (data == null) return null;
    final dynamic total = data['total'];
    if (total is num) return total.toInt();
    final List<dynamic> list =
        data['data'] is List ? data['data'] as List<dynamic> : const <dynamic>[];
    return list.length;
  }

  // ⭐ FIX 2026-12-19 « 0 classe partout » — GET /classes PAGINÉE (endpoint
  //    réel de l'API NestJS, inclut schoolLevel) — l'ANCIEN appel visait
  //    /all-classes, une route BFF WEB (Next.js) inexistante sur l'API
  //    mobile → null → aucune classe à tous les niveaux.
  //    Pagination complète (100/page, 20 pages max = 2000 classes, comme le
  //    web et finance_tab_accounts.dart).
  Future<List<_AllClass>> allClasses(String yearId) async {
    final List<_AllClass> collected = <_AllClass>[];
    const int pageSize = 100;
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'limit': pageSize,
          'page': page,
        },
      );
      final List<dynamic> list = data is List
          ? data
          : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
      collected.addAll(list
          .whereType<Map<String, dynamic>>()
          .map(_AllClass.fromJson)
          .where((_AllClass c) => c.name.isNotEmpty));
      final int total = (data is Map && data['total'] is num)
          ? (data['total'] as num).toInt()
          : collected.length;
      if (list.length < pageSize || collected.length >= total) break;
    }
    return collected;
  }

  // GET /settings/identity
  Future<_SchoolIdentity?> identity() async {
    final Map<String, dynamic>? data = await _get('/settings/identity');
    if (data == null) return null;
    return _SchoolIdentity.fromJson(data);
  }

  // ⭐ GET /students/:id/certificate-data — données DYNAMIQUES de la fiche
  //    (dates, EduMaster, directeur + cachets du niveau). null si échec.
  Future<_CertData?> certificateData(String studentId, String yearId) async {
    final Map<String, dynamic>? data = await _get(
      '/students/$studentId/certificate-data',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    if (data == null) return null;
    return _CertData.fromJson(data);
  }

  // Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null; // silencieux par appel, comme le web
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// Élève actif (StudentRow du web) — className + enrollmentDate résolus
/// depuis studentEnrollments comme dans CertificateScolariteContent.
class _CertStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String matricule;
  final String studentCode;
  final String gender;
  final String dateOfBirth;
  final String placeOfBirth;
  final String className;
  final String classLevel;
  final String enrollmentDate;

  const _CertStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.studentCode,
    required this.gender,
    required this.dateOfBirth,
    required this.placeOfBirth,
    required this.className,
    required this.classLevel,
    required this.enrollmentDate,
  });

  String get displayName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);

  factory _CertStudent.fromJson(Map<String, dynamic> json) {
    final List<dynamic> enrollments =
        json['studentEnrollments'] as List<dynamic>? ?? const <dynamic>[];
    Map<String, dynamic>? enrollment;
    for (final dynamic e in enrollments) {
      if (e is Map<String, dynamic> && e['class'] is Map<String, dynamic>) {
        final String n =
            _s((e['class'] as Map<String, dynamic>)['name']) ?? '';
        if (n.isNotEmpty) {
          enrollment = e;
          break;
        }
      }
    }
    final String enrollClassName =
        enrollment != null ? _s((enrollment['class'] as Map<String, dynamic>)['name']) ?? '' : '';
    final String enrollDate =
        enrollment != null ? _s(enrollment['enrolledAt']) ?? '' : '';
    String resolvedClass = _s(json['className']) ?? '';
    if (resolvedClass.isEmpty) resolvedClass = enrollClassName;
    if (resolvedClass.isEmpty) resolvedClass = _s(json['classLevel']) ?? '';
    String resolvedDate = _s(json['enrollmentDate']) ?? '';
    if (resolvedDate.isEmpty) resolvedDate = enrollDate;
    return _CertStudent(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      matricule: _s(json['matricule']) ?? '',
      studentCode: _s(json['studentCode']) ?? '',
      gender: _s(json['gender']) ?? '',
      dateOfBirth: _s(json['dateOfBirth']) ?? '',
      placeOfBirth: _s(json['placeOfBirth']) ?? '',
      className: resolvedClass,
      classLevel: _s(json['classLevel']) ?? '',
      enrollmentDate: resolvedDate,
    );
  }
}

/// Classe avec niveau (GET /all-classes) — hiérarchie niveaux → classes.
class _AllClass {
  final String id;
  final String name;
  final String levelCode; // MATERNELLE | PRIMAIRE | SECONDAIRE
  const _AllClass({required this.id, required this.name, required this.levelCode});

  factory _AllClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> lvl =
        json['schoolLevel'] is Map<String, dynamic>
            ? json['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return _AllClass(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['className']) ?? '',
      levelCode: _levelFromCode(_s(lvl['code'] ?? lvl['name'])),
    );
  }
}

/// Identité de l'établissement (GET /settings/identity).
class _SchoolIdentity {
  final String schoolName;
  final String address;
  final String phone;
  final String email;
  final String city;
  final String directorName;
  final String logoUrl;
  const _SchoolIdentity({
    required this.schoolName,
    required this.address,
    required this.phone,
    required this.email,
    required this.city,
    required this.directorName,
    required this.logoUrl,
  });

  factory _SchoolIdentity.fromJson(Map<String, dynamic> json) =>
      _SchoolIdentity(
        schoolName: _s(json['schoolName'] ?? json['name']) ?? '',
        address: _s(json['address'] ?? json['schoolAddress']) ?? '',
        phone: _s(json['phone'] ?? json['schoolPhone']) ?? '',
        email: _s(json['email'] ?? json['schoolEmail']) ?? '',
        city: _s(json['city']) ?? '',
        directorName: _s(json['directorName'] ?? json['director_name']) ?? '',
        logoUrl: _s(json['logoUrl'] ?? json['logo']) ?? '',
      );
}

/// Données dynamiques du certificat — GET /students/:id/certificate-data.
class _CertData {
  final String? firstEnrollmentDate;
  final String? classSinceDate;
  final String? className;
  final String? eduMaster;
  final _CertDirector? director;

  const _CertData({
    this.firstEnrollmentDate,
    this.classSinceDate,
    this.className,
    this.eduMaster,
    this.director,
  });

  factory _CertData.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> director =
        json['director'] is Map<String, dynamic>
            ? json['director'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return _CertData(
      firstEnrollmentDate: _s(json['firstEnrollmentDate']),
      classSinceDate: _s(json['classSinceDate']),
      className: _s(json['className']),
      eduMaster: _s(student['educMasterMatricule']),
      director: director.isEmpty ? null : _CertDirector.fromJson(director),
    );
  }
}

/// Directeur du niveau + cachets officiels (data-URLs, source bulletins).
class _CertDirector {
  final String holderName;
  final String signatureDataUrl;
  final String nominativeCircularDataUrl;
  final String nominativeRectangularDataUrl;

  const _CertDirector({
    required this.holderName,
    required this.signatureDataUrl,
    required this.nominativeCircularDataUrl,
    required this.nominativeRectangularDataUrl,
  });

  factory _CertDirector.fromJson(Map<String, dynamic> json) => _CertDirector(
        holderName: _s(json['holderName']) ?? '',
        signatureDataUrl: _s(json['signatureDataUrl']) ?? '',
        nominativeCircularDataUrl: _s(json['nominativeCircularDataUrl']) ?? '',
        nominativeRectangularDataUrl: _s(json['nominativeRectangularDataUrl']) ?? '',
      );
}

// ── Helpers de parsing (copies locales) ──
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

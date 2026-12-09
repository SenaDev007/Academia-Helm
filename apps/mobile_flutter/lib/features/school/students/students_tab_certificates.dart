import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_pdf_exports.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Certificats de Scolarité » — réplique 1:1 du web
// (CertificateScolariteContent.tsx).
//
// Endpoints identiques au web :
//   • GET /students?academicYearId=&status=ACTIVE  — élèves (résolution
//     className / enrollmentDate depuis studentEnrollments comme le web)
//   • GET /pedagogy/academic-structure/classes?academicYearId= — filtre classe
//   • GET /settings/identity — directeur + identité de l'établissement
//
// NB : sur le web, le PDF du certificat est généré CÔTÉ CLIENT (jsPDF) à partir
// de ces données — aucun endpoint serveur n'existe. Sur mobile, le même
// document est produit en NATIF (package:pdf — même texte officiel) via
// students_pdf_exports.dart puis partagé (feuille de partage système).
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
  List<_CertStudent> _students = const <_CertStudent>[];
  List<_ClassFilterOption> _classes = const <_ClassFilterOption>[];
  _SchoolIdentity? _identity;

  String _filterClass = '';
  String _generatingId = ''; // élève dont l'aperçu est en cours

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
      final String? enriched = ref.read(authControllerProvider).tenant?.academicYearId;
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
        _repo.activeStudents(year),
        _repo.classes(year),
        _repo.identity(),
      ]);
      if (!mounted) return;
      setState(() {
        _students = res[0] as List<_CertStudent>;
        _classes = res[1] as List<_ClassFilterOption>;
        _identity = res[2] as _SchoolIdentity?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _CertificatesRepository.messageOf(e);
      });
    }
  }

  List<_CertStudent> get _filtered {
    List<_CertStudent> result = _students;
    if (_filterClass.isNotEmpty) {
      result = result
          .where((_CertStudent s) => s.className == _filterClass)
          .toList();
    }
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      result = result
          .where((_CertStudent s) =>
              '${s.lastName} ${s.firstName}'.toLowerCase().contains(q) ||
              s.matricule.toLowerCase().contains(q))
          .toList();
    }
    return result;
  }

  Future<void> _openCertificate(_CertStudent s) async {
    setState(() => _generatingId = s.id);
    // Le web recharge l'identité à chaque génération — on réplique l'appel.
    final _SchoolIdentity? identity =
        _identity ?? await _repo.identity();
    if (!mounted) return;
    setState(() {
      _identity = identity;
      _generatingId = '';
    });
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _CertificateSheet(
        student: s,
        identity: identity,
        tenantName: ref.read(authControllerProvider).tenant?.name ?? '',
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
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }
    final List<_CertStudent> filtered = _filtered;
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Header (comme le web : Award bleu + titre + compteur) ──
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HelmPalette.borderLight),
              boxShadow: HelmPalette.cardShadow,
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
                  child: const Icon(Icons.workspace_premium, size: 19, color: HelmPalette.navy600),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Certificat de Scolarité',
                        style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${filtered.length} élève(s) — Génération PDF conforme au modèle officiel',
                        style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: _load,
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
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // ── Recherche + filtre classe (comme le web) ──
          HelmCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: _fieldDecoration(
                      'Rechercher par nom ou matricule...', null),
                  style: const TextStyle(fontSize: 12.5),
                ),
                if (_classes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  _ClassDropdown(
                    value: _filterClass,
                    items: _classes,
                    onChanged: (String v) => setState(() => _filterClass = v),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Liste des élèves ──
          if (filtered.isEmpty)
            HelmCard(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: <Widget>[
                    const Icon(Icons.info_outline, size: 34, color: Color(0xFFCBD5E1)),
                    const SizedBox(height: 8),
                    const Text(
                      'Aucun élève trouvé',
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
                        // N° (colonne du tableau web)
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
                                'Matricule : ${s.matricule.isEmpty ? (s.studentCode.isEmpty ? '—' : s.studentCode) : s.matricule}'
                                '${s.className.isNotEmpty ? ' · ${s.className}' : ''}',
                                style: const TextStyle(
                                    fontSize: 10.5, color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Bouton d'action (bleu-600 du web)
                        Material(
                          color: const HelmPalette.navy600,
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
                                  if (_generatingId == s.id)
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 1.8, color: Colors.white),
                                    )
                                  else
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

          const SizedBox(height: 4),
          const Text(
            'Le fichier PDF officiel est généré par le portail web (jsPDF côté navigateur) — '
            'l\u2019aperçu mobile reprend exactement les mêmes données et mentions.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 9.5, fontStyle: FontStyle.italic, color: Color(0xFF94A3B8)),
          ),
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
// Aperçu du certificat — mêmes lignes que le PDF jsPDF du web
// ═══════════════════════════════════════════════════════════════════════════
class _CertificateSheet extends StatelessWidget {
  const _CertificateSheet({
    required this.student,
    required this.identity,
    required this.tenantName,
  });

  final _CertStudent student;
  final _SchoolIdentity? identity;
  final String tenantName;

  static const List<String> _monthFr = <String>[
    '',
    'Janvier',
    'Février',
    'Mars',
    'Avril',
    'Mai',
    'Juin',
    'Juillet',
    'Août',
    'Septembre',
    'Octobre',
    'Novembre',
    'Décembre',
  ];

  // formatDateFR web : « 5 Janvier 2026 »
  String _formatDateFR(String? d) {
    if (d == null || d.isEmpty) return '';
    final DateTime? date = DateTime.tryParse(d);
    if (date == null) return '';
    return '${date.day} ${_monthFr[date.month]} ${date.year}';
  }

  String _buildContent() {
    final String schoolName = (identity?.schoolName.isNotEmpty ?? false)
        ? identity!.schoolName
        : (tenantName.isNotEmpty ? tenantName : 'Établissement');
    final String studentName = '${student.lastName} ${student.firstName}'.trim();
    final String birthPlace = student.placeOfBirth.isNotEmpty
        ? student.placeOfBirth
        : '........................................';
    final String birthDate = student.dateOfBirth.isNotEmpty
        ? _formatDateFR(student.dateOfBirth)
        : '........................................';
    final String matricule = student.matricule.isNotEmpty
        ? student.matricule
        : (student.studentCode.isNotEmpty
            ? student.studentCode
            : '........................................');
    final String className = student.className.isNotEmpty
        ? student.className
        : '........................................';
    final String enrollmentStart = student.enrollmentDate.isNotEmpty
        ? _formatDateFR(student.enrollmentDate)
        : '........................................';
    final String today = _formatDateFR(DateTime.now().toIso8601String());
    final String city = identity?.city ?? '';

    final StringBuffer b = StringBuffer();
    b.writeln('CERTIFICAT DE SCOLARITE');
    b.writeln('');
    b.writeln('Le Directeur de l\u2019École $schoolName');
    b.writeln('');
    b.writeln('Atteste que l\u2019élève : $studentName');
    b.writeln('');
    b.writeln('Né(e) à : $birthPlace');
    b.writeln('Le : $birthDate');
    b.writeln('');
    b.writeln('Inscrit sous le N° Matricule : $matricule');
    b.writeln('a fréquenté l\u2019École');
    b.writeln('du : $enrollmentStart    au : $today');
    b.writeln('');
    b.writeln('Élève du cours : $className    depuis le : $enrollmentStart');
    b.writeln('');
    b.writeln('et mérite les notes suivantes :');
    b.writeln('    Assiduité : .............................................');
    b.writeln('    Conduite : .............................................');
    b.writeln('    Travail : .............................................');
    b.writeln('');
    b.writeln('        OBSERVATIONS PARTICULIERES');
    b.writeln('..............................................................');
    b.writeln('..............................................................');
    b.writeln('..............................................................');
    b.writeln('');
    b.writeln('$city, le ....... / ....... / 20......');
    b.writeln('');
    b.writeln('Le Directeur');
    if (identity != null && identity!.directorName.isNotEmpty) {
      b.writeln(identity!.directorName);
    }
    return b.toString();
  }

  /// Génère le certificat de scolarité en PDF natif (miroir jsPDF du web) et
  /// ouvre la feuille de partage système.
  void _generatePdf(BuildContext context) {
    final String schoolName = (identity?.schoolName.isNotEmpty ?? false)
        ? identity!.schoolName
        : (tenantName.isNotEmpty ? tenantName : 'Établissement');
    ExportService.runWithLoader(
        context, 'Génération du certificat…', 'Fichier partagé.', () async {
      return StudentsPdfExports.shareCertificatScolarite(
        studentName:
            '${student.lastName} ${student.firstName}'.trim(),
        placeOfBirth: student.placeOfBirth,
        dateOfBirth: _formatDateFR(student.dateOfBirth),
        matricule: student.matricule.isNotEmpty
            ? student.matricule
            : student.studentCode,
        className: student.className,
        enrollmentDate: _formatDateFR(student.enrollmentDate),
        schoolName: schoolName,
        directorName: identity?.directorName ?? '',
        city: identity?.city ?? '',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final String content = _buildContent();
    final String schoolName = (identity?.schoolName.isNotEmpty ?? false)
        ? identity!.schoolName
        : (tenantName.isNotEmpty ? tenantName : 'Établissement');
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.82,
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
                            'Certificat de Scolarité',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900),
                          ),
                          Text(
                            '$schoolName · ${student.displayName}',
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
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFDF7),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE7E0CB)),
                        ),
                        child: Text(
                          content,
                          style: const TextStyle(
                            fontSize: 11.5,
                            height: 1.7,
                            fontFamily: 'serif',
                            color: Color(0xFF1F2937),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      GradientButton(
                        label: 'Générer le PDF',
                        icon: Icons.picture_as_pdf_outlined,
                        onPressed: () => _generatePdf(context),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Le PDF officiel (texte réglementaire exact du modèle '
                        'jsPDF du web) est généré sur l\'appareil puis partagé '
                        'via la feuille système (WhatsApp, e-mail, Enregistrer).',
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
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Select « classe » stylisé
// ═══════════════════════════════════════════════════════════════════════════
class _ClassDropdown extends StatelessWidget {
  const _ClassDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final List<_ClassFilterOption> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value.isEmpty ? null : value,
          isExpanded: true,
          icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: HelmPalette.graphite500),
          hint: const Text('Toutes les classes',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite500)),
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          items: <DropdownMenuItem<String>>[
            const DropdownMenuItem<String>(
              value: '',
              child: Text('Toutes les classes',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite500)),
            ),
            ...items.map((_ClassFilterOption c) => DropdownMenuItem<String>(
                  value: c.name,
                  child: Text(
                    c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
                  ),
                )),
          ],
          onChanged: (String? v) {
            if (v != null) onChanged(v);
          },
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

  // GET /students?academicYearId=&status=ACTIVE (réponse paginée {data,...})
  Future<List<_CertStudent>> activeStudents(String yearId) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': yearId,
        'status': 'ACTIVE',
      },
    );
    if (data == null) return const <_CertStudent>[];
    final List<dynamic> list =
        data['data'] is List ? data['data'] as List<dynamic> : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(_CertStudent.fromJson)
        .toList();
  }

  // GET /pedagogy/academic-structure/classes?academicYearId=
  Future<List<_ClassFilterOption>> classes(String yearId) async {
    final dynamic data = await _getRaw(
      '/pedagogy/academic-structure/classes',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_ClassFilterOption.fromJson)
        .where((_ClassFilterOption c) => c.name.isNotEmpty)
        .toList();
  }

  // GET /settings/identity
  Future<_SchoolIdentity?> identity() async {
    final Map<String, dynamic>? data = await _get('/settings/identity');
    if (data == null) return null;
    return _SchoolIdentity.fromJson(data);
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

  String get displayName => '$lastName $firstName'.trim();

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
    // Résolution web : s.className || enrollment?.class?.name || s.classLevel || ''
    String resolvedClass = _s(json['className']) ?? '';
    if (resolvedClass.isEmpty) resolvedClass = enrollClassName;
    if (resolvedClass.isEmpty) resolvedClass = _s(json['classLevel']) ?? '';
    // Résolution web : s.enrollmentDate || enrollment?.enrolledAt || ''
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

/// Option du filtre classe (GET /pedagogy/academic-structure/classes).
class _ClassFilterOption {
  final String id;
  final String name;
  const _ClassFilterOption({required this.id, required this.name});

  factory _ClassFilterOption.fromJson(Map<String, dynamic> json) =>
      _ClassFilterOption(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['className']) ?? '',
      );
}

/// Identité de l'établissement (GET /settings/identity).
class _SchoolIdentity {
  final String schoolName;
  final String address;
  final String phone;
  final String email;
  final String city;
  final String directorName;
  const _SchoolIdentity({
    required this.schoolName,
    required this.address,
    required this.phone,
    required this.email,
    required this.city,
    required this.directorName,
  });

  factory _SchoolIdentity.fromJson(Map<String, dynamic> json) =>
      _SchoolIdentity(
        schoolName: _s(json['schoolName'] ?? json['name']) ?? '',
        address: _s(json['address'] ?? json['schoolAddress']) ?? '',
        phone: _s(json['phone'] ?? json['schoolPhone']) ?? '',
        email: _s(json['email'] ?? json['schoolEmail']) ?? '',
        city: _s(json['city']) ?? '',
        directorName: _s(json['directorName'] ?? json['director_name']) ?? '',
      );
}

// ── Helpers de parsing (copies locales) ──
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

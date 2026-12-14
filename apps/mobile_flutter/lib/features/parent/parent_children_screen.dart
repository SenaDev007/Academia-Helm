import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../school/students/students_tab_dossiers.dart' show StudentsDossiersDetailView, StudentsDossiersStudent;
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 2 « Mes Enfants » — miroir du web /app/parent/children :
//   sélection d'enfant active (chips partagés), détail GET
//   /parent/children/:studentId — infos élève, effectifs de la classe,
//   assiduité du mois, enseignant titulaire, solde scolarité.
//   ⭐ 2026-12-14 (retour direction) — le bouton « Fiche complète » ouvre
//   maintenant le DOSSIER ÉLÈVE COMPLET (même rendu que l'onglet « dossier
//   élève » du module élève admin : identité, responsables légaux, parcours,
//   bulletins, frais & paiements, assiduité & discipline, documents & carte)
//   via la vue partagée StudentsDossiersDetailView (GET /students/:id/dossier,
//   autorisé au rôle PARENT avec vérification parent↔élève côté backend).
//   Les sous-fetchs réservés à l'administration (documents détaillés, carte
//   scolaire) renvoient 403 → le repository renvoie null → sections
//   dégradées silencieusement, sans casser le reste.
// ═══════════════════════════════════════════════════════════════════════════

class ParentChildrenScreen extends ConsumerStatefulWidget {
  const ParentChildrenScreen({super.key});

  @override
  ConsumerState<ParentChildrenScreen> createState() =>
      _ParentChildrenScreenState();
}

class _ParentChildrenScreenState extends ConsumerState<ParentChildrenScreen> {
  bool _loading = true;
  String _error = '';
  Map<String, dynamic> _detail = const <String, dynamic>{};
  String _loadedStudentId = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final String studentId = (children[idx]['id'] ?? '').toString();
    if (_loadedStudentId == studentId && _detail.isNotEmpty && !_loading) {
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final Map<String, dynamic> detail = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).childDetail(studentId, yearId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loadedStudentId = studentId;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Impossible de charger le détail de cet enfant.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    // Rechargement du détail quand la sélection change.
    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.groups, size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Mes Enfants',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.isEmpty)
            const ParentEmptyState(
              icon: Icons.groups,
              title: 'Aucun enfant lié à votre compte',
              message:
                  "Contactez l'administration de l'école pour lier vos enfants à votre compte.",
            )
          else ...<Widget>[
            FadeSlideIn(
              delay: const Duration(milliseconds: 40),
              child: ChildSelectorChips(),
            ),
            const SizedBox(height: 14),
            _body(child),
          ],
        ],
      ),
    );
  }

  Widget _body(Map<String, dynamic> child) {
    if (_loading) {
      return HelmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const ShimmerBox(width: 52, height: 52, radius: HelmRadius.pill),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const <Widget>[
                      ShimmerBox(width: 160, height: 14),
                      SizedBox(height: 8),
                      ShimmerBox(width: 110, height: 11),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const ShimmerBox(width: double.infinity, height: 64, radius: HelmRadius.field),
            const SizedBox(height: 12),
            const ShimmerBox(width: double.infinity, height: 64, radius: HelmRadius.field),
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    if (_detail.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.person_off_outlined,
        title: 'Aucune information disponible',
        message: "Le détail de cet enfant n'est pas encore renseigné par l'école.",
      );
    }

    final Map<String, dynamic> attendance =
        _detail['attendance'] is Map<String, dynamic>
            ? _detail['attendance'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> account = _detail['account'] is Map<String, dynamic>
        ? _detail['account'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> classStats =
        _detail['classStats'] is Map<String, dynamic>
            ? _detail['classStats'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> teacher = _detail['teacher'] is Map<String, dynamic>
        ? _detail['teacher'] as Map<String, dynamic>
        : const <String, dynamic>{};
    // ⭐ 2026-12-14 — écoles bilingues : titulaire piste anglophone.
    final Map<String, dynamic> teacherEn =
        _detail['teacherEn'] is Map<String, dynamic>
            ? _detail['teacherEn'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final num balance = _num(account['balance']);

    return FadeSlideIn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Carte identité ──
          HelmCard(
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: HelmPalette.brandGradient,
                      ),
                      child: Text(
                        _initials(_detail),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '${(_detail['firstName'] ?? '').toString()} ${(_detail['lastName'] ?? '').toString()}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${(_detail['className'] ?? '—').toString()} · ${(_detail['levelName'] ?? _detail['levelCode'] ?? '—').toString()}',
                            style: TextStyle(
                              fontSize: 12,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                          Text(
                            'Matricule : ${(_detail['matricule'] ?? '—').toString()} · ${_genderLabel(_detail['gender'])}',
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GradientButton(
                  label: 'Fiche complète',
                  icon: Icons.badge_outlined,
                  onPressed: () => _openDossier(),
                  height: 44,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Assiduité du mois ──
          _sectionTitle('Assiduité du mois', Icons.event_available),
          HelmCard(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints c) {
                final int cols = c.maxWidth >= 600 ? 4 : 2;
                final double w = (c.maxWidth - (cols - 1) * 10) / cols;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    _tile(w, 'Jours relevés', '${_num(attendance['totalDays'])}',
                        HelmPalette.navy900),
                    _tile(w, 'Présent', '${_num(attendance['present'])}',
                        HelmPalette.emeraldDeep),
                    _tile(w, 'Absences', '${_num(attendance['absent'])}',
                        HelmPalette.crimson600),
                    _tile(w, 'Retards', '${_num(attendance['late'])}',
                        HelmPalette.amber),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),

          // ── Scolarité ──
          _sectionTitle('Scolarité', Icons.wallet_outlined),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        balance <= 0
                            ? 'Scolarité à jour'
                            : 'Reste à payer : ${fmtMoney(balance)}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: balance <= 0
                              ? HelmPalette.emeraldDeep
                              : HelmPalette.crimson600,
                        ),
                      ),
                    ),
                    statusBadge(
                      (_accountStatusLabel(account['status']?.toString(), balance)),
                      balance <= 0 ? HelmPalette.emeraldDeep : HelmPalette.amber,
                      fontSize: 10.5,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final int cols = c.maxWidth >= 600 ? 4 : 2;
                    final double w = (c.maxWidth - (cols - 1) * 10) / cols;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: <Widget>[
                        _tile(w, 'Total dû', fmtAmount(_num(account['totalDue'])),
                            HelmPalette.navy900),
                        _tile(w, 'Payé', fmtAmount(_num(account['totalPaid'])),
                            HelmPalette.emeraldDeep),
                        _tile(w, 'Restant', fmtAmount(balance),
                            HelmPalette.crimson600),
                        _tile(w, 'Arriérés', fmtAmount(_num(account['arrearsAmount'])),
                            HelmPalette.amber),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Enseignant titulaire ──
          if (teacher.isNotEmpty) ...<Widget>[
            _sectionTitle('Enseignant titulaire', Icons.school_outlined),
            HelmCard(
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.school_outlined,
                        size: 18, color: HelmPalette.navySite),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          (teacher['name'] ?? '').toString(),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        if ((teacher['email'] ?? '').toString().isNotEmpty)
                          Text(
                            (teacher['email'] ?? '').toString(),
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        if ((teacher['phone'] ?? '').toString().isNotEmpty)
                          Text(
                            (teacher['phone'] ?? '').toString(),
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          // ── ⭐ 2026-12-14 — Enseignant de la piste anglophone (écoles
          //    bilingues) : nom + email + téléphone, comme le titulaire FR.
          if (teacherEn.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            _sectionTitle('Enseignant — Piste anglophone', Icons.translate),
            HelmCard(
              child: Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.translate,
                        size: 18, color: HelmPalette.navySite),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          (teacherEn['name'] ?? '').toString(),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        if ((teacherEn['email'] ?? '').toString().isNotEmpty)
                          Text(
                            (teacherEn['email'] ?? '').toString(),
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        if ((teacherEn['phone'] ?? '').toString().isNotEmpty)
                          Text(
                            (teacherEn['phone'] ?? '').toString(),
                            style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          // ── Effectifs de la classe ──
          if (classStats.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            _sectionTitle('Effectifs de la classe', Icons.groups),
            HelmCard(
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _tileInline('${_num(classStats['total'])}', 'Élèves',
                        HelmPalette.navySite),
                  ),
                  Expanded(
                    child: _tileInline('${_num(classStats['boys'])}', 'Garçons',
                        HelmPalette.navy700),
                  ),
                  Expanded(
                    child: _tileInline('${_num(classStats['girls'])}', 'Filles',
                        HelmPalette.emeraldDeep),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── ⭐ 2026-12-14 — DOSSIER ÉLÈVE COMPLET (bouton « Fiche complète ») ──
  // Même rendu que l'onglet « dossier élève » du module élève admin :
  // StudentsDossiersDetailView (7 sections, GET /students/:id/dossier —
  // autorisé au rôle PARENT avec vérification parent↔élève côté backend).

  void _openDossier() {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    if (children.isEmpty) return;
    final int initial = clampIdx(
        ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ParentChildDossierPage(
        children: children,
        initialIndex: initial,
      ),
    ));
  }

  // ── Bottom sheet « Fiche complète » (conservé en repli) ──

  Future<void> _openDetailSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) {
        final Map<String, dynamic> attendance =
            _detail['attendance'] is Map<String, dynamic>
                ? _detail['attendance'] as Map<String, dynamic>
                : const <String, dynamic>{};
        final Map<String, dynamic> account =
            _detail['account'] is Map<String, dynamic>
                ? _detail['account'] as Map<String, dynamic>
                : const <String, dynamic>{};
        final Map<String, dynamic> classStats =
            _detail['classStats'] is Map<String, dynamic>
                ? _detail['classStats'] as Map<String, dynamic>
                : const <String, dynamic>{};
        final Map<String, dynamic> teacher =
            _detail['teacher'] is Map<String, dynamic>
                ? _detail['teacher'] as Map<String, dynamic>
                : const <String, dynamic>{};
        final num balance = _num(account['balance']);
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.75,
              maxChildSize: 0.95,
              builder: (BuildContext c, ScrollController sc) => ListView(
                controller: sc,
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: HelmPalette.borderInput,
                        borderRadius: BorderRadius.circular(HelmRadius.pill),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Fiche complète',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _sheetRow('Nom', '${(_detail['firstName'] ?? '').toString()} ${(_detail['lastName'] ?? '').toString()}'),
                  _sheetRow('Matricule', (_detail['matricule'] ?? '—').toString()),
                  _sheetRow('Genre', _genderLabel(_detail['gender'])),
                  _sheetRow(
                      'Date de naissance', fmtDateLong(_detail['dateOfBirth']?.toString())),
                  if ((_detail['placeOfBirth'] ?? '').toString().isNotEmpty)
                    _sheetRow('Lieu de naissance', (_detail['placeOfBirth'] ?? '').toString()),
                  _sheetRow('Classe', (_detail['className'] ?? '—').toString()),
                  _sheetRow('Niveau', (_detail['levelName'] ?? _detail['levelCode'] ?? '—').toString()),
                  _sheetRow('Statut', (_detail['enrollmentStatus'] ?? '—').toString()),
                  const Divider(height: 24),
                  const Text('Assiduité du mois',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  _sheetRow('Jours relevés', '${_num(attendance['totalDays'])}'),
                  _sheetRow('Présences', '${_num(attendance['present'])}'),
                  _sheetRow('Absences', '${_num(attendance['absent'])}'),
                  _sheetRow('Retards', '${_num(attendance['late'])}'),
                  const Divider(height: 24),
                  const Text('Scolarité',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  _sheetRow('Total dû', fmtMoney(_num(account['totalDue']))),
                  _sheetRow('Payé', fmtMoney(_num(account['totalPaid']))),
                  _sheetRow('Restant', fmtMoney(balance)),
                  _sheetRow('Arriérés', fmtMoney(_num(account['arrearsAmount']))),
                  _sheetRow(
                      'Statut du compte', (_accountStatusLabel(account['status']?.toString(), balance))),
                  if (classStats.isNotEmpty) ...<Widget>[
                    const Divider(height: 24),
                    const Text('Classe',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    _sheetRow('Effectifs', '${_num(classStats['total'])} élèves'),
                    _sheetRow('Garçons', '${_num(classStats['boys'])}'),
                    _sheetRow('Filles', '${_num(classStats['girls'])}'),
                  ],
                  if (teacher.isNotEmpty) ...<Widget>[
                    const Divider(height: 24),
                    const Text('Enseignant titulaire',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    _sheetRow('Nom', (teacher['name'] ?? '—').toString()),
                    if ((teacher['email'] ?? '').toString().isNotEmpty)
                      _sheetRow('Email', (teacher['email'] ?? '').toString()),
                    if ((teacher['phone'] ?? '').toString().isNotEmpty)
                      _sheetRow('Téléphone', (teacher['phone'] ?? '').toString()),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sheetRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: HelmPalette.graphite500.withValues(alpha: 0.95),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.navy900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: HelmPalette.emeraldDeep),
          const SizedBox(width: 6),
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: HelmPalette.graphite700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(double w, String label, String value, Color color) {
    return Container(
      width: w,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(HelmRadius.field),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label,
              style: TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.95))),
          const SizedBox(height: 3),
          Text(value,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }

  Widget _tileInline(String value, String label, Color color) {
    return Column(
      children: <Widget>[
        Text(value,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
        Text(label,
            style: TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.95))),
      ],
    );
  }
}

String _initials(Map<String, dynamic> d) {
  final String fn = (d['firstName'] ?? '').toString();
  final String ln = (d['lastName'] ?? '').toString();
  final String r = ((fn.isNotEmpty ? fn[0] : '') + (ln.isNotEmpty ? ln[0] : '')).toUpperCase();
  return r.isEmpty ? '—' : r;
}

String _genderLabel(dynamic g) {
  // ⭐ déc. 2026 — variantes acceptées : l'API normalise désormais en
  //    MALE/FEMALE, mais si une version serveur antérieure renvoie encore
  //    'M'/'F'/'Masculin'/…, le libellé reste correct (parité web « Garçon »).
  switch ((g ?? '').toString().trim().toUpperCase()) {
    case 'MALE':
    case 'M':
    case 'MASCULIN':
    case 'HOMME':
    case 'GARCON':
    case 'GARÇON':
      return 'Garçon';
    case 'FEMALE':
    case 'F':
    case 'FEMININ':
    case 'FÉMININ':
    case 'FEMME':
    case 'FILLE':
      return 'Fille';
    default:
      return '—';
  }
}

String _accountStatusLabel(String? status, num balance) {
  if (balance <= 0) return 'À jour';
  switch (status) {
    case 'N/A':
      return 'Non renseigné';
    default:
      return status ?? 'En cours';
  }
}

num _num(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v) ?? 0;
  return 0;
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — Page pleine « Dossier de l'élève » (portail parent) —
// héberge la vue partagée du module élève admin. Navigation entre enfants
// via les flèches du bandeau (onNavigate), comme côté administration.
// ═══════════════════════════════════════════════════════════════════════════

class ParentChildDossierPage extends StatefulWidget {
  const ParentChildDossierPage({
    super.key,
    required this.children,
    required this.initialIndex,
  });

  final List<Map<String, dynamic>> children;
  final int initialIndex;

  @override
  State<ParentChildDossierPage> createState() =>
      _ParentChildDossierPageState();
}

class _ParentChildDossierPageState extends State<ParentChildDossierPage> {
  late int _index =
      widget.initialIndex.clamp(0, widget.children.length - 1);

  /// MALE/FEMALE (normalisation parent-portal) → M/F (modèle dossier).
  String? _genderCode(dynamic v) {
    final String s = (v ?? '').toString().toUpperCase();
    if (s == 'MALE' || s == 'M' || s == 'GARCON' || s == 'GARÇON') return 'M';
    if (s == 'FEMALE' || s == 'F' || s == 'FILLE') return 'F';
    return null;
  }

  StudentsDossiersStudent _studentOf(Map<String, dynamic> c) {
    return StudentsDossiersStudent(
      id: '${c['id'] ?? c['studentId'] ?? ''}',
      firstName: '${c['firstName'] ?? ''}',
      lastName: '${c['lastName'] ?? ''}',
      matricule: c['matricule']?.toString(),
      gender: _genderCode(c['gender']),
      photoUrl: c['photoUrl']?.toString(),
      status: '${c['status'] ?? 'ACTIVE'}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> child = widget.children[_index];
    final StudentsDossiersStudent student = _studentOf(child);
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FB),
      appBar: AppBar(
        backgroundColor: HelmPalette.navySite,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          'Dossier — ${student.displayName}',
          style: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
        ),
      ),
      body: StudentsDossiersDetailView(
        key: ValueKey<String>(student.id),
        student: student,
        position: _index + 1,
        total: widget.children.length,
        onBack: () => Navigator.of(context).maybePop(),
        onNavigate: (int i) => setState(() {
          _index = i.clamp(0, widget.children.length - 1);
        }),
      ),
    );
  }
}

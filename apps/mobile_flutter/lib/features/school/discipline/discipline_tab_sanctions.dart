import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';
import 'discipline_sheets.dart';
import 'discipline_shared.dart';
import 'package:flutter/foundation.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — Onglet « Sanctions » (SanctionsTab web, CRUD complet).
//   • GET /classes?academicYearId=&limit=&page= → classes SECONDAIRE
//     (pagination complète toutes pages — parité /api/all-classes — puis
//     tri pédagogique 6e → Terminale, comme le web)
//   • GET /discipline/conduct/sanctions?academicYearId=
//   • GET /discipline/conduct/rules?academicYearId= (pour le sheet sanction)
// Élèves chargés AU DÉPLIAGE (lazy, 1 fois par classe, cache conservé,
// année scolaire attendue avant le fetch) ;
// bouton « + Sanction » sur l'en-tête de classe et sur chaque élève
// (pré-remplit le formulaire) ; « Annuler » sur sanction ACTIVE
// (DELETE + motif obligatoire → les points sont remboursés au compteur).
// ⭐ GET STRICTS : un échec réseau n'écrase jamais les données affichées
//   (bandeau Réessayer, données collantes) — cartes à clé stable
//   (ValueKey(classId)) pour préserver l'expansion après un refresh.
// ═══════════════════════════════════════════════════════════════════════════

class DisciplineSanctionsTab extends ConsumerStatefulWidget {
  const DisciplineSanctionsTab({super.key, this.reloadSignal});

  /// Signal émis par l'en-tête du module après un succès — déclenche un
  /// rechargement des données de l'onglet (ValueNotifier<int> incrémenté).
  final ValueListenable<int>? reloadSignal;

  @override
  ConsumerState<DisciplineSanctionsTab> createState() =>
      _DisciplineSanctionsTabState();
}

class _DisciplineSanctionsTabState
    extends ConsumerState<DisciplineSanctionsTab> {
  DisciplineRepository? _repo;
  bool _loading = true;
  bool _failed = false;
  bool _inFlight = false; // anti double-vol (la charge INITIALE reste permise)
  List<DiscClass> _classes = const <DiscClass>[];
  List<DiscSanction> _sanctions = const <DiscSanction>[];
  List<DiscRule> _rules = const <DiscRule>[];
  final Set<String> _expanded = <String>{};

  // ── Lazy-load des élèves par classe (au dépliage, 1 fois) ──
  final Map<String, List<DiscStudent>> _students =
      <String, List<DiscStudent>>{};
  final Set<String> _loadingStudents = <String>{};
  final Set<String> _failedStudents = <String>{};

  @override
  void initState() {
    super.initState();
    widget.reloadSignal?.addListener(_onReloadSignal);
    _load();
  }

  @override
  void dispose() {
    widget.reloadSignal?.removeListener(_onReloadSignal);
    super.dispose();
  }

  void _onReloadSignal() {
    if (mounted && !_loading) _load();
  }

  /// ⭐ FIX « les données disparaissent après quelques secondes » —
  /// chargement robuste :
  ///   • attend la résolution du contexte global d'année scolaire
  ///     (avant : un onglet monté pendant la résolution réseau restait
  ///     VIDE pour toujours — « la page devient grise ») ;
  ///   • GET STRICTS (`*Strict`) : chaque liste n'est remplacée QUE si son
  ///     fetch RÉUSSIT — avant, les GET silencieux renvoyaient [] au moindre
  ///     échec réseau et écrasaient les classes/sanctions déjà affichées
  ///     (c'est ça qui vidait l'écran) ; les données restent COLLANTES et un
  ///     bandeau « Réessayer » ([_failed]) signale l'échec sans rien effacer ;
  ///   • le squelette n'apparaît qu'à la toute première charge ;
  ///   • pull-to-refresh force le réseau (bypass du cache GET local).
  Future<void> _load({bool forceNetwork = false}) async {
    if (_inFlight) return;
    _inFlight = true;
    if (mounted) setState(() => _loading = true);
    try {
      final AcademicYearState ys =
          await ref.read(academicYearProvider.notifier).ensureResolved();
      final String? yearId = ys.yearId;
      if (yearId == null || yearId.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _failed = _classes.isEmpty;
          });
        }
        return;
      }
      _repo ??= DisciplineRepository(ref.read(apiClientProvider).dio);
      final DisciplineRepository repo = _repo!;
      if (forceNetwork) ApiClient.bypassCache = true;
      // ⭐ Les 3 GET stricts partent en parallèle ; un échec renvoie null
      //    via [_guard] au lieu d'une liste vide qui écraserait l'écran.
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        _guard<List<DiscClass>>(repo.secondaryClassesStrict(yearId)),
        _guard<List<DiscSanction>>(repo.sanctionsStrict(yearId)),
        _guard<List<DiscRule>>(repo.rulesStrict(yearId)),
      ]);
      if (!mounted) return;
      final List<DiscClass>? classes = results[0] as List<DiscClass>?;
      final List<DiscSanction>? sanctions = results[1] as List<DiscSanction>?;
      final List<DiscRule>? rules = results[2] as List<DiscRule>?;
      setState(() {
        // Données COLLANTES : on ne remplace QUE ce qui a (re)chargé avec
        // succès — jamais par une liste vide issue d'un échec réseau.
        if (classes != null) {
          _classes = discSortClassesPedagogically<DiscClass>(
              classes, (DiscClass c) => c.name);
        }
        if (sanctions != null) _sanctions = sanctions;
        if (rules != null) _rules = rules;
        _loading = false;
        _failed = classes == null || sanctions == null || rules == null;
      });
    } catch (_) {
      // Résolution d'année / préparation en échec — données conservées.
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = _classes.isEmpty;
        });
      }
    } finally {
      _inFlight = false;
      if (forceNetwork) ApiClient.bypassCache = false;
    }
  }

  /// Exécute un fetch strict en neutralisant l'exception — null = échec
  /// (l'appelant ne remplace ses données que si le résultat est non null).
  Future<T?> _guard<T>(Future<T> future) async {
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  /// Charge les élèves d'une classe (dépliage ou bouton « Réessayer »).
  /// ⭐ FIX :
  ///   • l'année scolaire est ATTENDUE (ensureResolved) avant de lire son id —
  ///     avant, un dépliage pendant la résolution lisait un id null et le
  ///     fetch était annulé en silence (« Aucun élève inscrit ») ;
  ///   • anti-réentrée par classe ([_loadingStudents]) ;
  ///   • en cas d'échec, les élèves DÉJÀ chargés sont conservés — jamais de
  ///     remplacement par une liste vide (retour promoteur : « après
  ///     quelques secondes, tout disparaît ») — et une ligne de réessai
  ///     par classe apparaît ([_failedStudents]).
  Future<void> _loadStudents(String classId) async {
    if (_loadingStudents.contains(classId)) return;
    setState(() {
      _loadingStudents.add(classId);
      _failedStudents.remove(classId);
    });
    try {
      // ⭐ Miroir de [_load] : année résolue AVANT de lire l'id (sinon fetch
      //    silencieusement annulé et carte « Aucun élève inscrit »).
      final AcademicYearState ys =
          await ref.read(academicYearProvider.notifier).ensureResolved();
      final String? yearId = ys.yearId;
      if (yearId == null || yearId.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loadingStudents.remove(classId);
          _failedStudents.add(classId);
        });
        return;
      }
      _repo ??= DisciplineRepository(ref.read(apiClientProvider).dio);
      final List<DiscStudent> list =
          await _repo!.studentsByClassStrict(classId, yearId);
      if (!mounted) return;
      setState(() {
        // Fusion par classe : seule l'entrée [classId] est remplacée — les
        // caches des autres classes et l'état d'expansion sont préservés.
        _students[classId] = list;
        _failedStudents.remove(classId);
        _loadingStudents.remove(classId);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        // Garde-fou : on ne vide JAMAIS un cache d'élèves déjà obtenu.
        if (!_students.containsKey(classId)) {
          _students[classId] = const <DiscStudent>[];
        }
        _failedStudents.add(classId);
        _loadingStudents.remove(classId);
      });
    }
  }

  void _toggle(String classId) {
    setState(() {
      if (_expanded.contains(classId)) {
        _expanded.remove(classId);
      } else {
        _expanded.add(classId);
      }
    });
    // ⭐ Charger les élèves au dépliage (lazy, 1 fois — cache conservé).
    if (_expanded.contains(classId) && !_students.containsKey(classId)) {
      _loadStudents(classId);
    }
  }

  List<DiscSanction> _sanctionsOf(DiscClass cls) =>
      _sanctions.where((DiscSanction s) => s.className == cls.name).toList();

  int get _activeCount => _sanctions.where((DiscSanction s) => s.isActive).length;

  int get _totalPointsDeducted =>
      _sanctions.where((DiscSanction s) => s.isActive).fold(0, (int n, DiscSanction s) => n + s.pointsDeducted.toInt());

  /// Sheet « Nouvelle sanction » — pré-rempli classe / élève si fournis,
  /// rechargement complet en cas de succès.
  Future<void> _openSanctionSheet({DiscClass? cls, DiscStudent? student}) async {
    final DisciplineRepository? repo = _repo;
    final String? yearId = discAcademicYearId(ref);
    if (repo == null || yearId == null || yearId.isEmpty) {
      if (!mounted) return;
      discShowSnack(
        context,
        message:
            "Aucune année académique active — impossible de créer une sanction.",
        ok: false,
      );
      return;
    }
    final bool? saved = await discShowModalSheet<bool>(
      context,
      SanctionSheet(
        repo: repo,
        yearId: yearId,
        classes: _classes,
        rules: _rules,
        prefillClassId: cls?.id,
        prefillClassName: cls?.name,
        prefillStudentId: student?.id,
        prefillStudentName: student?.fullName,
      ),
    );
    if (saved == true) _load();
  }

  /// Annulation d'une sanction — motif obligatoire, DELETE + remboursement
  /// des points, snackbar de succès puis rechargement (comme le web).
  Future<void> _cancelSanction(DiscSanction sanction) async {
    final DisciplineRepository? repo = _repo;
    if (repo == null) return;
    final DiscConfirmResult? result = await discShowModalSheet<DiscConfirmResult>(
      context,
      DiscConfirmSheet(
        title: 'Annuler la sanction',
        message:
            "L'annulation d'une sanction rembourse les points déduits au compteur de conduite de l'élève. Cette action est définitive.",
        dangerLabel: "Confirmer l'annulation",
        cancelLabel: 'Fermer',
        requireReason: true,
        reasonHint: 'Ex: Erreur de saisie, sanction injustifiée…',
        onConfirm: (String reason) async {
          final bool ok = await repo.cancelSanction(sanction.id, reason);
          if (!mounted) return ok;
          if (ok) {
            discShowSnack(
              context,
              message:
                  'Sanction annulée — les points ont été remboursés au compteur de conduite',
              ok: true,
            );
          } else {
            discShowSnack(
              context,
              message:
                  "Impossible d'annuler la sanction — vérifiez la connexion puis réessayez.",
              ok: false,
            );
          }
          return ok;
        },
      ),
    );
    if (result?.confirmed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    // ⭐ Données COLLANTES — le squelette n'apparaît qu'à la TOUTE PREMIÈRE
    //    charge (aucune donnée encore affichée). Un rechargement garde tout
    //    le contenu à l'écran : plus jamais de page grise pendant un refresh.
    if (_loading && _classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 52, radius: 12),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(forceNetwork: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bandeau de réessai (échec réseau silencieux) ──
          if (_failed && !_loading)
            DiscRetryBanner(onRetry: () => _load(forceNetwork: true)),
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: DiscStatCard(
                  label: 'Classes 2nd',
                  value: '${_classes.length}',
                  icon: Icons.groups_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Sanctions actives',
                  value: '$_activeCount',
                  icon: Icons.gavel_outlined,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Points déduits',
                  value: '-$_totalPointsDeducted',
                  icon: Icons.trending_down_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Classes dépliables (mapping exact SanctionsTab web) ──
          DiscSectionHeader(
              title: 'Sanctions par classe',
              trailing: DiscStatusBadge(
                label: '${_sanctions.length} sanction(s)',
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              )),
          if (_classes.isEmpty)
            const DiscEmptyState(
              message:
                  'Aucune classe secondaire disponible — les classes de niveau '
                  'SECONDAIRE apparaîtront ici une fois créées.',
              icon: Icons.groups_outlined,
            )
          else
            ..._classes.map(
              // ⭐ Clé stable par classe : la liste peut être reconstruite
              //    après un refresh réussi sans perdre l'état d'expansion
              //    (les cartes gardent leur élément, pas de réanimation).
              (DiscClass c) => _ClassCard(
                key: ValueKey<String>(c.id),
                cls: c,
                expanded: _expanded.contains(c.id),
                sanctions: _sanctionsOf(c),
                students: _students[c.id] ?? const <DiscStudent>[],
                loadingStudents: _loadingStudents.contains(c.id),
                failedStudents: _failedStudents.contains(c.id),
                onToggle: () => _toggle(c.id),
                onAddSanction: () => _openSanctionSheet(cls: c),
                onAddSanctionForStudent: (DiscStudent stu) =>
                    _openSanctionSheet(cls: c, student: stu),
                onCancelSanction: _cancelSanction,
                onRetryStudents: () => _loadStudents(c.id),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bouton d'action compact des tuiles (blanc sur fond coloré).
class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.label,
    required this.bg,
    required this.onTap,
  });

  final String label;
  final Color bg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }
}

/// Carte de classe dépliable — nom, nb sanctions, bouton « + Sanction »,
/// élèves (lazy) et sanctions au clic.
class _ClassCard extends StatelessWidget {
  const _ClassCard({
    super.key,
    required this.cls,
    required this.expanded,
    required this.sanctions,
    required this.students,
    required this.loadingStudents,
    required this.failedStudents,
    required this.onToggle,
    required this.onAddSanction,
    required this.onAddSanctionForStudent,
    required this.onCancelSanction,
    required this.onRetryStudents,
  });

  final DiscClass cls;
  final bool expanded;
  final List<DiscSanction> sanctions;
  final List<DiscStudent> students;
  final bool loadingStudents;
  final bool failedStudents;
  final VoidCallback onToggle;
  final VoidCallback onAddSanction;
  final ValueChanged<DiscStudent> onAddSanctionForStudent;
  final ValueChanged<DiscSanction> onCancelSanction;
  final VoidCallback onRetryStudents;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          // ── En-tête cliquable (comme le web) ──
          InkWell(
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
              color: const Color(0xFFF8FAFC),
              child: Row(
                children: <Widget>[
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(Icons.chevron_right,
                        size: 18, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          cls.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        if (cls.levelName != null)
                          Text(
                            cls.levelName!,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9.5,
                                color: HelmPalette.graphite500),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    '${sanctions.length} sanction(s)',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _MiniButton(
                    label: '+ Sanction',
                    bg: HelmPalette.navy600,
                    onTap: onAddSanction,
                  ),
                ],
              ),
            ),
          ),

          // ── Contenu déplié : élèves (lazy) puis sanctions enregistrées ──
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (loadingStudents)
                    const Row(
                      children: <Widget>[
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Chargement des élèves…',
                          style: TextStyle(
                              fontSize: 11.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    )
                  else if (failedStudents)
                    Row(
                      children: <Widget>[
                        const Icon(Icons.error_outline,
                            size: 14, color: HelmPalette.crimson500),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Impossible de charger les élèves',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: HelmPalette.graphite700,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: onRetryStudents,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: HelmPalette.navy600
                                      .withValues(alpha: 0.5)),
                            ),
                            child: const Text(
                              'Réessayer',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  else if (students.isEmpty)
                    const Text(
                      'Aucun élève inscrit dans cette classe.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    )
                  else ...<Widget>[
                    const DiscSectionHeader(title: 'Élèves de la classe'),
                    _StudentsGrid(
                      students: students,
                      sanctions: sanctions,
                      onAddSanctionForStudent: onAddSanctionForStudent,
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (sanctions.isEmpty)
                    const Text(
                      'Aucune sanction pour cette classe.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    )
                  else ...<Widget>[
                    const DiscSectionHeader(title: 'Sanctions enregistrées'),
                    ...sanctions.map(
                      (DiscSanction s) => _SanctionTile(
                        s,
                        onCancel: () => onCancelSanction(s),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Liste des élèves — responsive : grille 3 colonnes au-delà de 600 px de
/// large (tablette), 2 élèves par ligne en dessous (smartphone).
class _StudentsGrid extends StatelessWidget {
  const _StudentsGrid({
    required this.students,
    required this.sanctions,
    required this.onAddSanctionForStudent,
  });

  final List<DiscStudent> students;
  final List<DiscSanction> sanctions;
  final ValueChanged<DiscStudent> onAddSanctionForStudent;

  int _sanctionCountOf(DiscStudent stu) => sanctions
      .where((DiscSanction s) => s.studentId == stu.id)
      .length;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final List<Widget> tiles = students
            .map((DiscStudent stu) => _StudentTile(
                  student: stu,
                  sanctionCount: _sanctionCountOf(stu),
                  onAddSanction: () => onAddSanctionForStudent(stu),
                ))
            .toList();
        // Tablette : grille 3 colonnes fixe (aucun scroll imbriqué).
        if (c.maxWidth > 600) {
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 1.9,
            ),
            itemCount: tiles.length,
            itemBuilder: (BuildContext context, int i) => tiles[i],
          );
        }
        // Smartphone : rangées de 2 élèves (largeur partagée équitablement).
        final List<Widget> rows = <Widget>[];
        for (int i = 0; i < tiles.length; i += 2) {
          final bool hasSecond = i + 1 < tiles.length;
          rows.add(
            // ⭐ FIX « écran blanc à l'infini » (release) : Row.stretch sous
            //    une hauteur NON BORNÉE (ListView → Column) force chaque
            //    tuile à height = ∞ — les asserts BoxConstraints sont
            //    strippés en release → contenu visible au sommet puis page
            //    blanche infinie dès que les élèves arrivent. IntrinsicHeight
            //    borne la ligne à la hauteur de la tuile la plus haute
            //    (hauteurs égales préservées, layout fini).
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(child: tiles[i]),
                  const SizedBox(width: 6),
                  if (hasSecond)
                    Expanded(child: tiles[i + 1])
                  else
                    const Expanded(child: SizedBox.shrink()),
                ],
              ),
            ),
          );
          rows.add(const SizedBox(height: 6));
        }
        return Column(children: rows);
      },
    );
  }
}

/// Tuile élève — nom, badge rouge « N sanction(s) », bouton « + Sanction ».
class _StudentTile extends StatelessWidget {
  const _StudentTile({
    required this.student,
    required this.sanctionCount,
    required this.onAddSanction,
  });

  final DiscStudent student;
  final int sanctionCount;
  final VoidCallback onAddSanction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  student.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (sanctionCount > 0) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFE4E6),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$sanctionCount sanction${sanctionCount > 1 ? 's' : ''}',
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 7),
          Align(
            alignment: Alignment.centerRight,
            child: _MiniButton(
              label: '+ Sanction',
              bg: HelmPalette.navy600,
              onTap: onAddSanction,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tuile sanction — élève, faute, heures, points, date, statut, notif parent,
/// canaux de notification et bouton « Annuler » si ACTIVE.
class _SanctionTile extends StatelessWidget {
  const _SanctionTile(this.sanction, {this.onCancel});

  final DiscSanction sanction;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  sanction.studentName ?? 'Élève',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              discBadge(kDiscSanctionStatusBadges, sanction.status),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            sanction.faultName,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Text(
                '${sanction.hoursAttributed.toStringAsFixed(
                    sanction.hoursAttributed == sanction.hoursAttributed.roundToDouble() ? 0 : 1)}h',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '-${sanction.pointsDeducted.toStringAsFixed(
                    sanction.pointsDeducted == sanction.pointsDeducted.roundToDouble() ? 0 : 1)} pts',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFDC2626),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                discDate(sanction.sanctionDate),
                style: const TextStyle(
                  fontSize: 10,
                  color: HelmPalette.graphite500,
                ),
              ),
              const Spacer(),
              if (sanction.notificationStatus != null)
                discBadge(kDiscNotifBadges, sanction.notificationStatus!),
              if (sanction.isActive && onCancel != null) ...<Widget>[
                const SizedBox(width: 8),
                _MiniButton(
                  label: 'Annuler',
                  bg: HelmPalette.crimson500,
                  onTap: onCancel!,
                ),
              ],
            ],
          ),
          if (sanction.comment != null && sanction.comment!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              sanction.comment!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
          if (sanction.notificationChannelsLabel.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              sanction.notificationChannelsLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 9.5,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

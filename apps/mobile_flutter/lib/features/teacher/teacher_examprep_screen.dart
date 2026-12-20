import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Préparation d'examen — réplique de `/app/teacher/exam-preparation`
// (ExamPreparationWorkspace.tsx) :
//   • Onglet « Évaluations programmées » : GET /exam-preparation/pending
//     → sessions (classe × type × période) + matières cliquables ;
//   • POST /exam-preparation/blocks (idempotent) → bloc + squelettes d'épreuves ;
//   • Onglet « Préparation » : GET /exam-preparation/blocks(/:id),
//     PUT /exam-preparation/sheets/:id (éditeur), POST blocks/:id/submit,
//     POST blocks/:id/send-to-secretariat ;
//   • Onglet « Catalogue » : GET /exam-preparation/catalogue.
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, String> kBlockStatusLabels = <String, String>{
  'DRAFT': 'Brouillon',
  'SUBMITTED': 'Transmis à la direction',
  'VALIDATED': 'Validé par la direction',
  'REJECTED': 'Rejeté par la direction',
  'SENT_TO_SECRETARIAT': 'Envoyé au secrétariat',
};

class TeacherExamPrepScreen extends ConsumerStatefulWidget {
  const TeacherExamPrepScreen({super.key});

  @override
  ConsumerState<TeacherExamPrepScreen> createState() =>
      _TeacherExamPrepScreenState();
}

class _TeacherExamPrepScreenState extends ConsumerState<TeacherExamPrepScreen> {

  /// ⭐ piste anglophone — UI EN (mono-piste EN du scope serveur).
  bool get _isEn => ref.watch(helmIsEnglishProvider);
  TeacherRepository? _repo;
  String _tab = 'signal';

  /// ⭐ Année résolue au premier rendu (anti-course premier build ↔ réseau) :
  ///    ensureAcademicYearFrom puis on mémorise pour les onglets enfants.
  String? _resolvedYearId;

  /// ⭐ FIX « aucune évaluation programmée » (retour direction 2026-12-12,
  ///    parité ExamPreparationWorkspace web l.89-94) : le backend filtre par
  ///    Teacher.id — l'app envoyait user.id (≠ Teacher.id pour les doubles
  ///    casquettes et pour les enseignants dont le compte User n'est PAS le
  ///    profil Teacher) → sessions toujours vides. Ordre de résolution :
  ///    profil Teacher de la session → scope serveur → user.id.
  String get _teacherId {
    final UserModel? user = ref.read(authControllerProvider).user;
    if (user?.teacherId != null && user!.teacherId!.isNotEmpty) {
      return user.teacherId!;
    }
    final UserScope? scope = ref.read(userScopeProvider);
    if (scope?.teacherId != null && scope!.teacherId!.isNotEmpty) {
      return scope!.teacherId!;
    }
    return user?.id ?? '';
  }

  String? get _yearId => _resolvedYearId ?? academicYearIdFrom(ref);

  @override
  void initState() {
    super.initState();
    _ensureYear();
  }

  Future<void> _ensureYear() async {
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? y = ys.yearId ?? academicYearIdFrom(ref);
    if (!mounted) return;
    setState(() => _resolvedYearId = y);
  }

  Future<void> _openBlockEditor(String blockId, {String? sheetId}) async {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _BlockDetailSheet(
        repo: _repo,
        blockId: blockId,
        initialSheetId: sheetId,
        teacherId: _teacherId,
        yearId: _yearId ?? '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Préparation d\u2019examen',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Épreuves d\u2019évaluation — signal, préparation par matière, validation et envoi au secrétariat',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: <Widget>[
              _PrepTabChip(
                label: _isEn ? 'Scheduled assessments' : 'Évaluations programmées',
                selected: _tab == 'signal',
                onTap: () => setState(() => _tab = 'signal'),
              ),
              const SizedBox(width: 8),
              _PrepTabChip(
                label: _isEn ? 'Exam preparation' : 'Préparation des épreuves',
                selected: _tab == 'preparation',
                onTap: () => setState(() => _tab = 'preparation'),
              ),
              const SizedBox(width: 8),
              _PrepTabChip(
                label: _isEn ? 'Catalog' : 'Catalogue',
                selected: _tab == 'catalogue',
                onTap: () => setState(() => _tab = 'catalogue'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: HelmMotion.normal,
            switchInCurve: HelmMotion.entrance,
            transitionBuilder: HelmMotion.switcherTransition,
            child: KeyedSubtree(
              key: ValueKey<String>(_tab),
              child: _PrepTabBody(
                tab: _tab,
                repo: () => _repo ??=
                    TeacherRepository(ref.read(apiClientProvider).dio),
                teacherId: _teacherId,
                yearId: _yearId ?? '',
                onOpenBlock: _openBlockEditor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Corps d'onglet
// ─────────────────────────────────────────────────────────────────────────────

class _PrepTabBody extends ConsumerStatefulWidget {
  const _PrepTabBody({
    required this.tab,
    required this.repo,
    required this.teacherId,
    required this.yearId,
    required this.onOpenBlock,
  });

  final String tab;
  final TeacherRepository Function() repo;
  final String teacherId;
  final String yearId;
  final void Function(String blockId, {String? sheetId}) onOpenBlock;

  @override
  ConsumerState<_PrepTabBody> createState() => _PrepTabBodyState();
}

class _PrepTabBodyState extends ConsumerState<_PrepTabBody> {
  bool _loading = true;
  String? _error;
  List<PrepSession> _sessions = const <PrepSession>[];
  PrepStats _stats = PrepStats.empty;
  List<PrepBlock> _blocks = const <PrepBlock>[];
  String? _creating;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.teacherId.isEmpty || widget.yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Session incomplète — reconnectez-vous.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.tab == 'signal') {
        final (List<PrepSession> sessions, PrepStats stats) =
            await widget.repo().prepPending(
                  teacherId: widget.teacherId,
                  academicYearId: widget.yearId,
                );
        if (!mounted) return;
        setState(() {
          _sessions = sessions;
          _stats = stats;
          _loading = false;
        });
      } else if (widget.tab == 'preparation') {
        final List<PrepBlock> blocks = await widget.repo().prepBlocks(
          teacherId: widget.teacherId,
          academicYearId: widget.yearId,
        );
        if (!mounted) return;
        setState(() {
          _blocks = blocks;
          _loading = false;
        });
      } else {
        final List<PrepBlock> catalogue =
            await widget.repo().prepCatalogue(academicYearId: widget.yearId);
        if (!mounted) return;
        setState(() {
          _blocks = catalogue;
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Création idempotente du bloc (miroir web `prepareSession`).
  Future<void> _prepareSession(PrepSession session) async {
    if (session.blockId != null) {
      widget.onOpenBlock(session.blockId!);
      return;
    }
    setState(() => _creating = session.sessionKey);
    try {
      final PrepBlock block = await widget.repo().createBlock(
        teacherId: widget.teacherId,
        academicYearId: widget.yearId,
        classId: session.classId,
        evaluationTypeId: '',
        periodId: '',
        evaluationIds: session.matieres.map((m) => m.evaluationId).toList(),
        title: session.title,
      );
      if (!mounted) return;
      setState(() => _creating = null);
      widget.onOpenBlock(block.id, sheetId: block.sheets.isNotEmpty ? block.sheets.first.id : null);
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _creating = null);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Impossible de créer le bloc d\u2019épreuves : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ShimmerBox(width: 200, height: 14),
                SizedBox(height: 10),
                ShimmerBox(height: 70, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 70, radius: HelmRadius.field),
              ],
            ),
          ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _load),
        ],
      );
    }
    if (widget.tab == 'signal') {
      return _SignalTab(
        sessions: _sessions,
        stats: _stats,
        creating: _creating,
        onPrepare: _prepareSession,
        onOpenBlock: (String id) => widget.onOpenBlock(id),
      );
    }
    if (widget.tab == 'catalogue') {
      return _BlocksTab(blocks: _blocks, onOpenBlock: widget.onOpenBlock, isCatalogue: true);
    }
    return _BlocksTab(blocks: _blocks, onOpenBlock: widget.onOpenBlock, isCatalogue: false);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 1 — Signal (Évaluations programmées)
// ─────────────────────────────────────────────────────────────────────────────

class _SignalTab extends StatelessWidget {
  const _SignalTab({
    required this.sessions,
    required this.stats,
    required this.creating,
    required this.onPrepare,
    required this.onOpenBlock,
  });

  final List<PrepSession> sessions;
  final PrepStats stats;
  final String? creating;
  final ValueChanged<PrepSession> onPrepare;
  final ValueChanged<String> onOpenBlock;

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.book_outlined, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune évaluation programmée pour vos classes',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700),
                ),
                SizedBox(height: 6),
                Text(
                  'Quand la direction programme une évaluation (module Examens & Notes), '
                  'le signal apparaît ici avec les matières à préparer.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12, height: 1.4, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        FadeSlideIn(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  HelmPalette.gold500.withValues(alpha: 0.12),
                  HelmPalette.amber.withValues(alpha: 0.10),
                ],
              ),
              border: Border.all(color: HelmPalette.gold500.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(HelmRadius.field),
            ),
            child: Text.rich(
              TextSpan(
                style: const TextStyle(
                    fontSize: 12, height: 1.4, color: HelmPalette.goldText),
                children: <InlineSpan>[
                  TextSpan(
                    text:
                        '${stats.totalSessions} évaluation(s) programmée(s) — ${stats.totalEpreuves} épreuve(s) au total, ',
                  ),
                  TextSpan(
                    text: '${stats.epreuvesPreparees} préparée(s)',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const TextSpan(text: ', '),
                  TextSpan(
                    text: '${stats.epreuvesManquantes} à préparer',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        ...sessions.asMap().entries.map((MapEntry<int, PrepSession> e) {
          final PrepSession s = e.value;
          return FadeSlideIn(
            delay: Duration(milliseconds: (e.key * 40).clamp(0, 240)),
            child: HelmCard(
              margin: const EdgeInsets.only(bottom: 12),
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(HelmRadius.card),
                        topRight: Radius.circular(HelmRadius.card),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: HelmPalette.navy700.withValues(alpha: 0.10),
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.chip),
                              ),
                              child: Text(
                                s.className,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                s.title,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Évaluation du ${_dateFR(s.examDate)}'
                                '${s.monthLabel != null ? ' • ${s.monthLabel}' : ''}'
                                '${s.trimesterLabel != null ? ' (${s.trimesterLabel})' : ''}',
                                style: const TextStyle(
                                    fontSize: 11.5, color: HelmPalette.graphite500),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (s.blockStatus != null &&
                                kBlockStatusLabels[s.blockStatus] != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: HelmPalette.mist,
                                  borderRadius:
                                      BorderRadius.circular(HelmRadius.chip),
                                  border: Border.all(
                                      color: HelmPalette.borderLight),
                                ),
                                child: Text(
                                  kBlockStatusLabels[s.blockStatus]!,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'MATIÈRES DANS LESQUELLES LES ÉLÈVES SERONT ÉVALUÉS',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: s.matieres.map(
                            (m) {
                              final bool prepared = m.epreuvePreparee;
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: prepared
                                      ? HelmPalette.emerald.withValues(alpha: 0.08)
                                      : HelmPalette.gold500.withValues(alpha: 0.10),
                                  border: Border.all(
                                    color: prepared
                                        ? HelmPalette.emerald.withValues(alpha: 0.4)
                                        : HelmPalette.gold500.withValues(alpha: 0.4),
                                  ),
                                  borderRadius:
                                      BorderRadius.circular(HelmRadius.field),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      prepared
                                          ? Icons.check_circle_outline
                                          : Icons.edit_outlined,
                                      size: 13,
                                      color: prepared
                                          ? HelmPalette.emeraldDeep
                                          : HelmPalette.goldText,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        '${m.subjectName} · '
                                        '${prepared ? 'Épreuve préparée' : 'À préparer'}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: prepared
                                              ? HelmPalette.emeraldDeep
                                              : HelmPalette.goldText,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ).toList(),
                        ),
                        const SizedBox(height: 12),
                        GradientButton(
                          label: s.blockId != null && s.blockStatus != 'DRAFT'
                              ? 'Consulter le bloc'
                              : (s.blockId != null
                                  ? 'Continuer la préparation'
                                  : 'Préparer les ${s.totalEpreuves} épreuve(s)'),
                          icon: Icons.history_edu_outlined,
                          loading: creating == s.sessionKey,
                          onPressed: () {
                            if (s.blockId != null && s.blockStatus != 'DRAFT') {
                              onOpenBlock(s.blockId!);
                            } else {
                              onPrepare(s);
                            }
                          },
                          height: 42,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  static String _dateFR(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglets 2-3 — Blocs (Préparation) / Catalogue
// ─────────────────────────────────────────────────────────────────────────────

class _BlocksTab extends StatelessWidget {
  const _BlocksTab({
    required this.blocks,
    required this.onOpenBlock,
    required this.isCatalogue,
  });

  final List<PrepBlock> blocks;
  final void Function(String blockId, {String? sheetId}) onOpenBlock;
  final bool isCatalogue;

  @override
  Widget build(BuildContext context) {
    if (blocks.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HelmCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(
                  isCatalogue ? Icons.library_books_outlined : Icons.history_edu_outlined,
                  size: 38,
                  color: HelmPalette.borderInput,
                ),
                const SizedBox(height: 10),
                Text(
                  isCatalogue
                      ? 'Aucun bloc dans le catalogue pour le moment'
                      : 'Aucun bloc d\u2019épreuves en préparation',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                if (!isCatalogue) ...<Widget>[
                  const SizedBox(height: 4),
                  const Text(
                    'Préparez vos épreuves depuis l\u2019onglet « Évaluations programmées ».',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12, color: HelmPalette.graphite500),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: blocks.length,
      itemBuilder: (BuildContext context, int i) {
        final PrepBlock b = blocks[i];
        return FadeSlideIn(
          delay: Duration(milliseconds: (i * 40).clamp(0, 240)),
          child: HelmCard(
            margin: const EdgeInsets.only(bottom: 10),
            onTap: () => onOpenBlock(b.id),
            child: Row(
              children: <Widget>[
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: HelmPalette.navy700.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.history_edu_outlined,
                      color: HelmPalette.navy700, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        b.title ?? 'Bloc d\u2019épreuves',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${b.className ?? ''} · ${b.sheets.length} épreuve(s)',
                        style: const TextStyle(
                            fontSize: 11.5, color: HelmPalette.graphite500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: HelmPalette.mist,
                        borderRadius: BorderRadius.circular(HelmRadius.chip),
                      ),
                      child: Text(
                        kBlockStatusLabels[b.status] ?? b.status,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Icon(Icons.chevron_right,
                        size: 16, color: HelmPalette.borderInput),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille détail du bloc — épreuves + éditeur + actions (submit / secrétariat)
// ─────────────────────────────────────────────────────────────────────────────

class _BlockDetailSheet extends ConsumerStatefulWidget {
  const _BlockDetailSheet({
    required this.repo,
    required this.blockId,
    required this.initialSheetId,
    required this.teacherId,
    required this.yearId,
  });

  final TeacherRepository? repo;
  final String blockId;
  final String? initialSheetId;
  final String teacherId;
  final String yearId;

  @override
  ConsumerState<_BlockDetailSheet> createState() => _BlockDetailSheetState();
}

class _BlockDetailSheetState extends ConsumerState<_BlockDetailSheet> {
  // ⭐ piste anglophone — même getter que l'écran principal (libellés EN).
  bool get _isEn => ref.watch(helmIsEnglishProvider);

  bool _loading = true;
  String? _error;
  PrepBlock? _block;
  String? _selectedSheetId;
  bool _acting = false;
  String? _actionError;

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
      final PrepBlock block = await widget.repo!.prepBlock(widget.blockId);
      if (!mounted) return;
      setState(() {
        _block = block;
        _selectedSheetId ??= widget.initialSheetId ??
            (block.sheets.isNotEmpty ? block.sheets.first.id : null);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _submit(bool toSecretariat) async {
    final PrepBlock? block = _block;
    if (block == null || _acting) return;
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(HelmRadius.dialog)),
        title: Text(
          toSecretariat ? 'Envoyer au secrétariat ?' : 'Envoyer à la direction ?',
          style: const TextStyle(fontSize: 16),
        ),
        content: Text(
          toSecretariat
              ? 'Le bloc sera transmis au secrétariat pour impression des épreuves.'
              : 'Le bloc sera transmis à la direction pour validation avant envoi au secrétariat.',
          style: const TextStyle(fontSize: 13),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Envoyer', style: TextStyle(color: HelmPalette.navy700)),
          ),
        ],
      ),
    );
    if (yes != true) return;
    setState(() => _acting = true);
    try {
      if (toSecretariat) {
        await widget.repo!.sendBlockToSecretariat(block.id);
      } else {
        await widget.repo!.submitBlock(block.id);
      }
      if (!mounted) return;
      setState(() => _acting = false);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          toSecretariat
              ? 'Bloc envoyé au secrétariat'
              : 'Bloc transmis à la direction',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        backgroundColor: HelmPalette.navy900,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _acting = false;
        _actionError = e.toString();
      });
    }
  }

  void _openEditor(PrepSheet sheet) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _SheetEditorSheet(
        repo: widget.repo!,
        sheet: sheet,
        onSaved: _load,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    return Padding(
      padding: EdgeInsets.fromLTRB(0, topInset + 10, 0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.88 -
            MediaQuery.of(context).viewInsets.bottom,
        child: _loading
            ? const _SheetLoader()
            : _error != null
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: <Widget>[
                      ErrorPanel(
                          message: 'Chargement impossible : $_error',
                          onRetry: _load),
                    ],
                  )
                : Column(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    _block?.title ?? 'Bloc d\u2019épreuves',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.navy900,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${_block?.className ?? ''} · '
                                    '${kBlockStatusLabels[_block?.status] ?? _block?.status ?? ''}',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: HelmPalette.graphite500),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.close, size: 20),
                              color: HelmPalette.graphite500,
                            ),
                          ],
                        ),
                      ),
                      if (_actionError != null)
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                          child: Text(
                            'Action impossible : $_actionError',
                            style: const TextStyle(
                                fontSize: 11.5, color: HelmPalette.crimson500),
                          ),
                        ),
                      if (_block?.status == 'DRAFT') ...<Widget>[
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                          child: GradientButton(
                            label: _isEn ? 'Send to the Head Teacher' : 'Envoyer à la direction',
                            icon: Icons.send_outlined,
                            loading: _acting,
                            onPressed: () => _submit(false),
                            height: 44,
                          ),
                        ),
                      ] else if (_block?.status == 'VALIDATED') ...<Widget>[
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                          child: GradientButton(
                            label: _isEn ? 'Send to the secretariat' : 'Envoyer au secrétariat',
                            icon: Icons.local_print_shop_outlined,
                            loading: _acting,
                            onPressed: () => _submit(true),
                            height: 44,
                          ),
                        ),
                      ],
                      const Divider(height: 16),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          children: (_block?.sheets ?? const <PrepSheet>[])
                              .map((PrepSheet sheet) {
                            final bool prepared =
                                (sheet.situation?.trim().isNotEmpty ?? false) ||
                                    (sheet.consignes?.trim().isNotEmpty ?? false);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: HelmCard(
                                padding: const EdgeInsets.all(12),
                                onTap: () => _openEditor(sheet),
                                child: Row(
                                  children: <Widget>[
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: prepared
                                            ? HelmPalette.emerald
                                                .withValues(alpha: 0.10)
                                            : HelmPalette.gold500
                                                .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(
                                            HelmRadius.chip),
                                      ),
                                      child: Icon(
                                        prepared
                                            ? Icons.check_circle_outline
                                            : Icons.edit_outlined,
                                        size: 17,
                                        color: prepared
                                            ? HelmPalette.emeraldDeep
                                            : HelmPalette.goldText,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            sheet.subjectName ?? 'Matière',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: HelmPalette.navy900,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            sheet.epreuveTitle ??
                                                'Épreuve à préparer',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: HelmPalette.graphite500
                                                  .withValues(alpha: 0.9),
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right,
                                        size: 16, color: HelmPalette.borderInput),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Éditeur d'épreuve — champs du web (EpreuveEditor) → PUT /exam-preparation/sheets/:id
// ─────────────────────────────────────────────────────────────────────────────

class _SheetEditorSheet extends ConsumerStatefulWidget {
  const _SheetEditorSheet({
    required this.repo,
    required this.sheet,
    required this.onSaved,
  });

  final TeacherRepository repo;
  final PrepSheet sheet;
  final VoidCallback onSaved;

  @override
  ConsumerState<_SheetEditorSheet> createState() => _SheetEditorSheetState();
}

class _SheetEditorSheetState extends ConsumerState<_SheetEditorSheet> {
  late final TextEditingController _title = TextEditingController(
      text: widget.sheet.epreuveTitle ??
          'Épreuve de ${(widget.sheet.subjectName ?? '').toUpperCase()}');
  late final TextEditingController _duration =
      TextEditingController(text: widget.sheet.durationLabel ?? '1h');
  late final TextEditingController _maxScore =
      TextEditingController(text: widget.sheet.maxScoreLabel ?? '');
  late final TextEditingController _coefficient =
      TextEditingController(text: widget.sheet.coefficient ?? '');
  late final TextEditingController _situation =
      TextEditingController(text: widget.sheet.situation ?? '');
  late final TextEditingController _tache =
      TextEditingController(text: widget.sheet.tache ?? '');
  late final TextEditingController _consignes =
      TextEditingController(text: widget.sheet.consignes ?? '');
  late final TextEditingController _cle =
      TextEditingController(text: widget.sheet.cleCorrection ?? '');
  late final TextEditingController _grille =
      TextEditingController(text: widget.sheet.grilleCorrection ?? '');
  bool _saving = false;
  String? _error;
  bool _showCorrection = false;

  @override
  void initState() {
    super.initState();
    _showCorrection = (widget.sheet.cleCorrection?.trim().isNotEmpty ?? false) ||
        (widget.sheet.grilleCorrection?.trim().isNotEmpty ?? false);
  }

  @override
  void dispose() {
    _title.dispose();
    _duration.dispose();
    _maxScore.dispose();
    _coefficient.dispose();
    _situation.dispose();
    _tache.dispose();
    _consignes.dispose();
    _cle.dispose();
    _grille.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repo.saveSheet(widget.sheet.id, <String, dynamic>{
        'epreuveTitle': _title.text,
        'durationLabel': _duration.text,
        'maxScoreLabel': _maxScore.text,
        'coefficient': _coefficient.text,
        'showIdentityFields': widget.sheet.showIdentityFields,
        'situation': _situation.text,
        'tache': _tache.text,
        'consignes': _consignes.text,
        'cleCorrection': _cle.text,
        'grilleCorrection': _grille.text,
        '__source': 'mobile',
      });
      if (!mounted) return;
      setState(() => _saving = false);
      widget.onSaved();
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('Épreuve enregistrée',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        backgroundColor: HelmPalette.navy900,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          0,
          topInset + 10,
          0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du clavier virtuel : champs d'édition et
        //    bouton d'enregistrement restent accessibles quand le clavier
        //    s'ouvre.
        height: MediaQuery.of(context).size.height * 0.92 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Éditer l\u2019épreuve',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.sheet.subjectName ?? 'Matière',
                          style: const TextStyle(
                              fontSize: 12, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: HelmPalette.graphite500,
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: <Widget>[
                  _EditorField(
                      controller: _title,
                      label: 'Titre de l\u2019épreuve'),
                  _EditorField(
                      controller: _duration,
                      label: 'Durée (ex. 1h)'),
                  _EditorField(
                      controller: _maxScore,
                      label: 'Note maximale (ex. 20)'),
                  _EditorField(
                      controller: _coefficient,
                      label: 'Coefficient'),
                  _EditorField(
                      controller: _situation,
                      label: 'Situation d\u2019évaluation',
                      maxLines: 4),
                  _EditorField(
                      controller: _tache,
                      label: 'Tâche demandée à l\u2019élève',
                      maxLines: 4),
                  _EditorField(
                      controller: _consignes,
                      label: 'Consignes',
                      maxLines: 4),
                  TextButton.icon(
                    onPressed: () =>
                        setState(() => _showCorrection = !_showCorrection),
                    icon: Icon(
                      _showCorrection
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 18,
                      color: HelmPalette.navy700,
                    ),
                    label: const Text(
                      'Clé & grille de correction (facultatif)',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                  if (_showCorrection) ...<Widget>[
                    _EditorField(
                        controller: _cle,
                        label: 'Clé de correction',
                        maxLines: 3),
                    _EditorField(
                        controller: _grille,
                        label: 'Grille de correction',
                        maxLines: 3),
                  ],
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      'Enregistrement impossible : $_error',
                      style: const TextStyle(
                          fontSize: 11.5, color: HelmPalette.crimson500),
                    ),
                  ],
                  const SizedBox(height: 14),
                  GradientButton(
                    label: 'Enregistrer l\u2019épreuve',
                    icon: Icons.save_outlined,
                    loading: _saving,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditorField extends StatelessWidget {
  const _EditorField({
    required this.controller,
    required this.label,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            maxLines: maxLines,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: HelmPalette.cloud,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.borderInput),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: BorderSide(
                    color: HelmPalette.borderInput.withValues(alpha: 0.7)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.navy700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrepTabChip extends StatelessWidget {
  const _PrepTabChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? HelmPalette.navy700 : Colors.white,
      borderRadius: BorderRadius.circular(HelmRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(HelmRadius.pill),
            border: Border.all(
              color: selected
                  ? HelmPalette.navy700
                  : HelmPalette.navy700.withValues(alpha: 0.25),
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? Colors.white : HelmPalette.graphite700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetLoader extends StatelessWidget {
  const _SheetLoader();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          ShimmerBox(width: 220, height: 14),
          SizedBox(height: 10),
          ShimmerBox(height: 54, radius: HelmRadius.field),
          SizedBox(height: 8),
          ShimmerBox(height: 54, radius: HelmRadius.field),
        ],
      ),
    );
  }
}

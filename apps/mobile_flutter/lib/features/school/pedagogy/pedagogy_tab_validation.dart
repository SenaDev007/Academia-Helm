import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Validation Direction » — réplique 1:1 de DirectorPedagogyControl
// (6271 l.) + DirectorPedagogyControlEN (piste anglophone) :
//   FR — 7 onglets : Tableau de bord · Planifications Mensuelles · Cahiers
//   Journal & Fiches · Registres d'Appel · Évaluations Mensuelles · Épreuves
//   d'évaluation · Cahier du Semainier
//   EN — 4 onglets (miroir web exact) : Dashboard · Scheme of Work · Weekly
//   Record · Attendance Registers — Scheme of Work et Weekly Record lisent
//   les MÊMES planifications mensuelles filtrées par documentType
//   (SCHEME_OF_WORK / WEEKLY_RECORD), comme le web.
//   • GET /pedagogy-space/director/pending-{cahier-journals,fiches,
//     registers,evaluations} + validate-{...} (POST {action, validatedBy,
//     rejectionReason?})
//   • GET /pedagogy/monthly-plans/pending (+ &documentType=… piste EN)
//     + /validate (signature directeur)
//   • GET /exam-preparation/director/pending + /director/validate/{blockId}
//   • GET /seminar-config + POST /{id}/validate {action, directorSignature,
//     rejectionReason} + rapports journaliers/hebdo
//   Sous-onglets statut (En attente / Validés / Rejetés), hiérarchie
//   niveau→trimestre→classe, modal Valider/Rejeter avec motif + signature.
//
// ⭐ 2026-12-11 (parité web 1:1) — FILTRAGE NIVEAU : les onglets
//    maternellePrimaireOnly (plans, cahiers, registres, evaluations,
//    seminaire — pas epreuves) sont MASQUÉS pour un compte de périmètre
//    secondaire uniquement (UserScope, miroir useSecondaryOnlyUser web) ;
//    le promoteur / accès global voit tout.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyValidationTab extends ConsumerStatefulWidget {
  const PedagogyValidationTab({super.key, this.isEnglishTrack = false});

  /// Piste anglophone (`/app/pedagogy/control-en`) — mêmes endpoints.
  final bool isEnglishTrack;

  @override
  ConsumerState<PedagogyValidationTab> createState() =>
      _PedagogyValidationTabState();
}

class _PedagogyValidationTabState extends ConsumerState<PedagogyValidationTab> {
  PedagogyApi2? _api;
  bool _loading = true;
  bool _busy = false;
  String _tab = 'dashboard';
  String _status = 'SUBMITTED';
  PedaDirectorCounts _counts = const PedaDirectorCounts.zero();
  String? _directorSignature;

  // ⭐ 2026-12-11 (parité web) — masquage des onglets maternelle+primaire
  //    pour un compte secondaire-only sans accès global (helper partagé,
  //    miroir useSecondaryOnlyUser web).
  bool _hideMatPri = false;

  // Listes par catégorie
  List<PedaPendingDoc> _cahiers = const <PedaPendingDoc>[];
  List<PedaPendingDoc> _fiches = const <PedaPendingDoc>[];
  List<PedaPendingDoc> _registers = const <PedaPendingDoc>[];
  List<PedaPendingDoc> _evaluations = const <PedaPendingDoc>[];
  List<PedaMonthlyPlanPending> _plans = const <PedaMonthlyPlanPending>[];
  List<PedaExamBlock> _epreuves = const <PedaExamBlock>[];
  List<PedaSeminarConfig> _seminars = const <PedaSeminarConfig>[];

  @override
  void initState() {
    super.initState();
    // ⭐ 2026-12-11 (parité web 1:1) — périmètre niveau via les helpers
    //    partagés (miroir useSecondaryOnlyUser web) : onglets
    //    maternellePrimaireOnly masqués pour un compte secondaire-only.
    _hideMatPri = pedaHideMatPrimaireOnly(ref);
    _load();
  }

  /// Onglet planification → filtre documentType de la piste EN (miroir web :
  /// Scheme of Work = SCHEME_OF_WORK, Weekly Record = WEEKLY_RECORD).
  String? get _plansDocumentType {
    if (!widget.isEnglishTrack) return null;
    switch (_tab) {
      case 'plans':
        return 'SCHEME_OF_WORK';
      case 'weekly':
        return 'WEEKLY_RECORD';
      default:
        return null;
    }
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
      final PedagogyApi2 api = _api!;
      // ⭐ Si l'onglet courant est masqué par le périmètre (secondaire-only),
      //    retour au tableau de bord (miroir du filtrage web).
      if (!_tabs.any(((String, String) t) => t.$1 == _tab)) {
        _tab = 'dashboard';
      }
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        _hideMatPri
            ? Future<List<PedaPendingDoc>>.value(const <PedaPendingDoc>[])
            : _repo().pendingDocs(yearId, 'cahier-journals', status: _status),
        _hideMatPri
            ? Future<List<PedaPendingDoc>>.value(const <PedaPendingDoc>[])
            : _repo().pendingDocs(yearId, 'fiches', status: _status),
        _hideMatPri
            ? Future<List<PedaPendingDoc>>.value(const <PedaPendingDoc>[])
            : _repo().pendingDocs(yearId, 'registers', status: _status),
        _hideMatPri
            ? Future<List<PedaPendingDoc>>.value(const <PedaPendingDoc>[])
            : _repo().pendingDocs(yearId, 'evaluations', status: _status),
        api.directorPedagogyDashboard(yearId),
        // Piste EN : filtre documentType selon l'onglet (Scheme of Work /
        // Weekly Record) — miroir DirectorPedagogyControlEN web.
        api.pendingMonthlyPlans(yearId, _status, documentType: _plansDocumentType),
        api.pendingExamBlocks(yearId, _status == 'ALL' ? 'ALL' : _status),
        _hideMatPri
            ? Future<List<PedaSeminarConfig>>.value(const <PedaSeminarConfig>[])
            : api.seminarConfigs(yearId),
        api.directorSignature(pedaUserId(ref) ?? ''),
      ]);
      final Map<String, dynamic>? dash = results[4] as Map<String, dynamic>?;
      final String sig = _sigOf(results[8]);
      if (!mounted) return;
      setState(() {
        _cahiers = results[0] as List<PedaPendingDoc>;
        _fiches = results[1] as List<PedaPendingDoc>;
        _registers = results[2] as List<PedaPendingDoc>;
        _evaluations = results[3] as List<PedaPendingDoc>;
        _counts = dash is Map<String, dynamic>
            ? PedaDirectorCounts.fromJson(dash)
            : const PedaDirectorCounts.zero();
        _plans = results[5] as List<PedaMonthlyPlanPending>;
        _epreuves = results[6] as List<PedaExamBlock>;
        _seminars = results[7] as List<PedaSeminarConfig>;
        _directorSignature = sig.isEmpty ? null : sig;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  PedagogyRepository _repo() =>
      PedagogyRepository(ref.read(apiClientProvider).dio);

  String _sigOf(dynamic d) {
    if (d is Map<String, dynamic>) {
      final dynamic s = d['signatureDataUrl'] ?? d['signatureUrl'] ?? d['data'];
      return s is String ? s : '';
    }
    return '';
  }

  // Onglets — drapeaux maternellePrimaireOnly EXACTS du web :
  //   FR  : dashboard ✗ · plans ✓ · cahiers ✓ · registres ✓ · evaluations ✓ ·
  //         epreuves ✗ · seminaire ✓ (DirectorPedagogyControl.tsx l.79-87)
  //   EN  : dashboard ✗ · plans (Scheme of Work) ✓ · weekly (Weekly Record) ✓
  //         · registres ✓ (DirectorPedagogyControlEN.tsx l.71-75)
  //   Un onglet ✓ est MASQUÉ pour un compte secondaire-only sans accès global.
  List<(String, String)> get _tabs {
    final bool en = widget.isEnglishTrack;
    final bool hideMatPri = _hideMatPri;
    return <(String, String)>[
      ('dashboard', en ? 'Dashboard' : 'Tableau de bord'),
      if (!hideMatPri)
        ('plans', en ? 'Scheme of Work' : 'Planifications Mensuelles'),
      if (!en && !hideMatPri)
        ('cahiers', 'Cahiers Journal & Fiches'),
      if (!hideMatPri)
        ('registres', en ? 'Attendance Registers' : 'Registres d\u2019Appel'),
      if (!en && !hideMatPri)
        ('evaluations', 'Évaluations Mensuelles'),
      if (!en)
        ('epreuves', 'Épreuves d\u2019évaluation'),
      if (!en && !hideMatPri)
        ('seminaire', 'Cahier du Semainier'),
      if (en && !hideMatPri)
        ('weekly', 'Weekly Record'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: PedaSubTabBar(
            tabs: _tabs,
            active: _tab,
            // ⭐ Piste EN — bascule entre Scheme of Work et Weekly Record :
            //    recharge les planifications avec le documentType du nouvel
            //    onglet (miroir du rendu par tab web).
            onSelect: (String id) {
              setState(() => _tab = id);
              // ⭐ Piste EN — bascule Scheme of Work ↔ Weekly Record :
              //    recharge les planifications avec le documentType du
              //    nouvel onglet (miroir du rendu par tab web).
              if (widget.isEnglishTrack && (id == 'plans' || id == 'weekly')) {
                _reloadPlans();
              }
            },
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  /// Recharge uniquement la liste des planifications (filtre documentType
  /// de l'onglet courant — piste EN Scheme of Work / Weekly Record).
  Future<void> _reloadPlans() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null || yearId.isEmpty) return;
    _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
    try {
      final List<PedaMonthlyPlanPending> plans = await _api!.pendingMonthlyPlans(
          yearId, _status, documentType: _plansDocumentType);
      if (!mounted) return;
      setState(() => _plans = plans);
    } catch (_) {
      // Échec silencieux — la liste courante reste affichée.
    }
  }

  Widget _content() {
    switch (_tab) {
      case 'dashboard':
        return _dashboardView();
      case 'plans':
        return _plansView();
      // ⭐ Piste EN — Weekly Record : mêmes cartes planifications, données
      //    filtrées documentType=WEEKLY_RECORD (miroir PendingWeeklyRecordsTab).
      case 'weekly':
        return _plansView();
      case 'cahiers':
        return _docListView(_cahiers, 'Cahiers Journal', 'cahier-journals');
      case 'registres':
        return _docListView(_registers, 'Registres d\u2019Appel', 'registers');
      case 'evaluations':
        return _docListView(_evaluations, 'Évaluations Mensuelles', 'evaluations');
      case 'epreuves':
        return _epreuvesView();
      case 'seminaire':
        return _semainiersView();
      default:
        return _dashboardView();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // TABLEAU DE BORD
  // ═════════════════════════════════════════════════════════════════════════
  Widget _dashboardView() {
    final bool en = widget.isEnglishTrack;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          Text(
            en ? 'Pedagogical Validation Dashboard' : 'Tableau de bord — Validation pédagogique',
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          Text(
            '${_counts.totalPending} soumission(s) en attente de validation',
            style: const TextStyle(
                fontSize: 11, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),

          // ── Synthèse globale ──
          if (_counts.totalProcessed > 0) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: <Color>[
                  Color(0xFFF8FAFC),
                  Color(0xFFDBEAFE),
                ]),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.warning_amber_rounded,
                          size: 15, color: Color(0xFFB45309)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Synthèse globale — ${_counts.totalProcessed} élément(s) traité(s) au total',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _miniTile('En attente', '${_counts.totalPending}',
                            HelmPalette.navy800),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _miniTile('Validés', '${_counts.totalValidated}',
                            const Color(0xFF047857)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: _miniTile('Rejetés', '${_counts.totalRejected}',
                            const Color(0xFF9F1239)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // ── KPI cards cliquables (navigation d'onglet) ──
          PedaSectionHeader(title: 'Catégories de validation'),
          ..._kpiCards(),

          // ── Fiches par type ──
          PedaSectionHeader(title: 'Fiches par type'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final MapEntry<String, dynamic> e in _counts.pendingFichesByType.entries)
                PedaStatusBadge(
                  label: '${_ficheTypeLabel(e.key)} : ${e.value}',
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _ficheTypeLabel(String type) => switch (type) {
        'MATH' => 'Mathématiques',
        'FRANCAIS' => 'Français',
        'ES' => 'Éducation Sociale',
        'EA' => 'Éducation Artistique',
        'STANDARD' => 'Anglais / Informatique (fiche standard)',
        'DOMAINE' => 'Domaine (n° à renseigner)',
        'DOMAINE_2' => 'Domaine 2',
        _ => type,
      };

  Widget _miniTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        children: <Widget>[
          Text(value,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: color)),
          Text(label,
              style: TextStyle(
                  fontSize: 9.5, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }

  List<Widget> _kpiCards() {
    final bool en = widget.isEnglishTrack;
    final List<(String, String, int, int, int, Color, Color, String)> cards =
        <(String, String, int, int, int, Color, Color, String)>[
      (
        en ? 'Class Journals' : 'Cahiers Journal',
        'cahiers',
        _counts.totalCahierJournals,
        _counts.pendingCahierJournals,
        _counts.validatedCahierJournals,
        const Color(0xFFEFF6FF),
        HelmPalette.navy700,
        'menu_book_outlined'
      ),
      (
        en ? 'Teaching Sheets' : 'Fiches Pédagogiques',
        'fiches',
        _counts.totalFiches,
        _counts.pendingFiches,
        _counts.validatedFiches,
        const Color(0xFFECFDF5),
        const Color(0xFF047857),
        'description_outlined'
      ),
      (
        en ? 'Attendance Registers' : 'Registres d\u2019Appel',
        'registres',
        _counts.totalAttendanceRegisters,
        _counts.pendingAttendanceRegisters,
        _counts.validatedAttendanceRegisters,
        const Color(0xFFFEF3C7),
        const Color(0xFFB45309),
        'fact_check_outlined'
      ),
      (
        en ? 'Monthly Evaluations' : 'Évaluations Mensuelles',
        'evaluations',
        _counts.totalMonthlyEvaluations,
        _counts.pendingMonthlyEvaluations,
        _counts.validatedMonthlyEvaluations,
        const Color(0xFFF5F3FF),
        const Color(0xFF6D28D9),
        'quiz_outlined'
      ),
    ];
    return cards.map(((String, String, int, int, int, Color, Color, String) c) {
      final IconData icon = switch (c.$8) {
        'menu_book_outlined' => Icons.menu_book_outlined,
        'description_outlined' => Icons.description_outlined,
        'fact_check_outlined' => Icons.fact_check_outlined,
        _ => Icons.quiz_outlined,
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: c.$6,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            onTap: () => setState(() => _tab = c.$2),
            borderRadius: BorderRadius.circular(13),
            child: Container(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 20, color: c.$7),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${c.$3} au total',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: c.$7),
                        ),
                        Text(
                          '${c.$1} — ⏳ ${c.$4} en attente · ✓ ${c.$5} validés',
                          style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: c.$7.withValues(alpha: 0.85)),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: c.$7),
                ],
              ),
            ),
          ),
        ),
      );
    }).toList();
  }

  // ═════════════════════════════════════════════════════════════════════════
  // LISTES DE DOCUMENTS (cahiers / fiches / registres / évaluations)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _docListView(List<PedaPendingDoc> docs, String title, String kind) {
    final bool en = widget.isEnglishTrack;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaSubTabBar(
            tabs: <(String, String)>[
              ('SUBMITTED', en ? 'Pending' : 'En attente'),
              ('VALIDATED', en ? 'Validated' : 'Validés'),
              ('REJECTED', en ? 'Rejected' : 'Rejetés'),
            ],
            active: _status,
            onSelect: (String id) {
              setState(() => _status = id);
              _load();
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '$title — ${_status == 'SUBMITTED' ? 'en attente' : _status == 'VALIDATED' ? 'validés' : 'rejetés'}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              PedaStatusBadge(
                label: '${docs.length}',
                bg: const Color(0xFFEFF6FF),
                fg: HelmPalette.navy700,
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.sync_rounded,
                tooltip: 'Recharger',
                onPressed: _load,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (docs.isEmpty)
            _emptyFor(kind)
          else
            ...docs.map((PedaPendingDoc d) => _docCard(context, d, kind)),
        ],
      ),
    );
  }

  Widget _emptyFor(String kind) {
    final String s = _status;
    final Map<String, String> label = kPedaDocTypeLabels;
    final String docName = s == 'SUBMITTED'
        ? '${label[kind] ?? 'document'} en attente'
        : s == 'VALIDATED'
            ? '${label[kind] ?? 'document'} validé'
            : '${label[kind] ?? 'document'} rejeté';
    return PedaEmptyState(
      message: 'Aucun $docName — Les nouvelles soumissions apparaîtront ici.',
      icon: Icons.inbox_outlined,
    );
  }

  Widget _docCard(BuildContext context, PedaPendingDoc d, String kind) {
    final bool pending = d.status == 'SUBMITTED';
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
            color: pending
                ? HelmPalette.navy800.withValues(alpha: 0.3)
                : d.status == 'REJECTED'
                    ? const Color(0xFF9F1239).withValues(alpha: 0.3)
                    : const Color(0xFF166534).withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              PedaStatusBadge(
                label: kPedaDocTypeLabels[kind] ?? kind,
                bg: const Color(0xFFF1F5F9),
                fg: const Color(0xFF475569),
              ),
              const SizedBox(width: 6),
              pedaBadge(kPedaDocStatusBadges, d.status),
              const Spacer(),
              if (pending)
                PedaButton(
                  label: 'Traiter',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _validationModal(context, d, kind),
                ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            d.title ?? 'Document — ${d.className ?? '—'}',
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          Text(
            'Enseignant : ${d.teacherName ?? '—'} · '
            '${d.className != null ? '${d.className} · ' : ''}'
            'Soumis le ${pedaDate(d.submittedAt)}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (d.rejectionReason != null && d.rejectionReason!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              'Motif : ${d.rejectionReason}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF9F1239)),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaButton(
                label: 'Voir',
                icon: Icons.visibility_outlined,
                small: true,
                onPressed: () => _docDetailModal(context, d, kind),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Modal de validation générique (Valider / Rejeter + motif obligatoire).
  Future<void> _validationModal(
      BuildContext context, PedaPendingDoc d, String kind) async {
    final TextEditingController reasonCtrl = TextEditingController();
    String action = 'VALIDATED';
    final bool? ok = await pedaSheet<bool>(
      context,
      title: 'Cahier journal — ${d.className ?? 'validation'}',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: InkWell(
                    onTap: () => setModal(() => action = 'VALIDATED'),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: action == 'VALIDATED'
                            ? const Color(0xFFDCFCE7)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                            color: action == 'VALIDATED'
                                ? const Color(0xFF16A34A)
                                : HelmPalette.borderLight),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(Icons.check_circle_outline_rounded,
                              size: 15,
                              color: const Color(0xFF16A34A)),
                          const SizedBox(width: 6),
                          Text('Valider',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFF166534))),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () => setModal(() => action = 'REJECTED'),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: action == 'REJECTED'
                            ? const Color(0xFFFFF1F2)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                            color: action == 'REJECTED'
                                ? const Color(0xFFE11D48)
                                : HelmPalette.borderLight),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(Icons.cancel_outlined,
                              size: 15, color: const Color(0xFFE11D48)),
                          const SizedBox(width: 6),
                          Text('Rejeter',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFF9F1239))),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (action == 'REJECTED') ...<Widget>[
              Text(
                'Motif du rejet',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF9F1239)),
              ),
              const SizedBox(height: 5),
              TextFormField(
                controller: reasonCtrl,
                maxLines: 3,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'Expliquez la raison du rejet...',
                  fillColor: const Color(0xFFF8FAFC),
                  filled: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: action == 'VALIDATED' ? 'Confirmer' : 'Confirmer le rejet',
                  busy: _busy,
                  bg: action == 'VALIDATED'
                      ? const Color(0xFF0E9F6E)
                      : const Color(0xFFE11D48),
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (action == 'REJECTED' && reasonCtrl.text.trim().isEmpty) {
      pedaToast(context, 'Motif du rejet obligatoire', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> body = <String, dynamic>{
        'action': action,
        'validatedBy': pedaUserId(ref),
        if (action == 'REJECTED') 'rejectionReason': reasonCtrl.text.trim(),
      };
      switch (kind) {
        case 'cahier-journals':
          await _api!.validateCahierJournal(d.id, body);
          break;
        case 'fiches':
          await _api!.validateFiche(d.id, body);
          break;
        case 'registers':
          await _api!.validateRegister(d.id, body);
          break;
        case 'evaluations':
          await _api!.validateEvaluation(d.id, body);
          break;
      }
      if (mounted) {
        pedaToast(context,
            action == 'VALIDATED' ? '✅ Document validé' : 'Document rejeté');
      }
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Vue détail d'un document (endpoint de détail propre à la catégorie).
  Future<void> _docDetailModal(
      BuildContext context, PedaPendingDoc d, String kind) async {
    const Map<String, String> detailPaths = <String, String>{
      'cahier-journals': '/pedagogy-space/director/cahier-journal',
      'fiches': '/pedagogy-space/director/fiches',
      'registers': '/pedagogy-space/director/attendance-register',
      'evaluations': '/pedagogy-space/director/evaluation',
    };
    final Map<String, dynamic>? detail = await _api!
        .directorDocDetail(detailPaths[kind] ?? '/pedagogy-space/director', d.id);
    if (!mounted) return;
    await pedaSheet<void>(
      context,
      title: kPedaDocTypeLabels[kind] ?? 'Document',
      full: true,
      builder: (BuildContext ctx) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        children: <Widget>[
          PedaInfoRow(label: 'Enseignant', value: d.teacherName ?? '—'),
          PedaInfoRow(label: 'Classe', value: d.className ?? '—'),
          PedaInfoRow(label: 'Niveau', value: d.levelName ?? '—'),
          PedaInfoRow(label: 'Statut', value: d.status),
          PedaInfoRow(label: 'Soumis le', value: pedaDate(d.submittedAt)),
          if (d.validatedAt != null)
            PedaInfoRow(label: 'Validé le', value: pedaDate(d.validatedAt)),
          if (d.rejectionReason != null && d.rejectionReason!.isNotEmpty)
            PedaInfoRow(label: 'Motif', value: d.rejectionReason!),
          // ⭐ 2026-12-11 (parité web DirectorPedagogyControl) — « Tout
          //    exporter en PDF » : PDF de TOUTES les fiches du cahier journal
          //    (GET /pedagogy-space/cahier-journal/:id/fiches/export-pdf,
          //    route backend = même rendu que le web, API directe).
          if (kind == 'cahier-journals') ...<Widget>[
            const SizedBox(height: 10),
            Center(
              child: PedaButton(
                label: 'Tout exporter en PDF',
                icon: Icons.download_outlined,
                small: true,
                bg: const Color(0xFF2563EB),
                onPressed: () => pedaPdfShare(
                  context,
                  'Fiches cahier journal ${d.className ?? ''}',
                  '/pedagogy-space/cahier-journal/${d.id}/fiches/export-pdf',
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 12),
          if (detail == null)
            Text(
              'Détail non disponible — le contenu complet est consultable '
              'dans l\u2019interface web.',
              style: const TextStyle(
                  fontSize: 11,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            )
          else
            ..._detailFields(detail),
        ],
      ),
    );
  }

  List<Widget> _detailFields(Map<String, dynamic> detail) {
    const Set<String> skip = <String>{'id', 'createdAt', 'updatedAt', '__v'};
    return detail.entries
        .where((MapEntry<String, dynamic> e) =>
            !skip.contains(e.key) &&
            e.value != null &&
            e.value.toString().isNotEmpty)
        .take(14)
        .map((MapEntry<String, dynamic> e) => PedaInfoRow(
              label: e.key,
              value: e.value is Map || e.value is List
                  ? '[…]'
                  : e.value.toString(),
            ))
        .toList();
  }

  // ═════════════════════════════════════════════════════════════════════════
  // PLANIFICATIONS MENSUELLES (validate avec signature directeur)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _plansView() {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('SUBMITTED', 'En attente'),
              ('VALIDATED', 'Validés'),
              ('REJECTED', 'Rejetés'),
            ],
            active: _status,
            onSelect: (String id) {
              setState(() => _status = id);
              _load();
            },
          ),
          const SizedBox(height: 10),
          if (_plans.isEmpty)
            PedaEmptyState(
              message: _status == 'SUBMITTED'
                  ? 'Aucune planification en attente — Les planifications '
                      'mensuelles soumises par les enseignants apparaîtront ici.'
                  : 'Aucune planification ${_status == 'VALIDATED' ? 'validée' : 'rejetée'}.',
              icon: Icons.calendar_month_outlined,
            )
          else
            ..._plans.map((PedaMonthlyPlanPending p) => _planCard(context, p)),
        ],
      ),
    );
  }

  Widget _planCard(BuildContext context, PedaMonthlyPlanPending p) {
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  p.classLevel ?? '—',
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.navy800),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${p.month ?? '—'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
              pedaBadge(kPedaDocStatusBadges, p.status ?? 'SUBMITTED'),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'Enseignant : ${p.teacherName ?? '—'} · Soumis le ${pedaDate(p.submittedAt)}',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          Text(
            '${p.cellCount} cellule(s) — ${p.customCount} personnalisée(s)',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF6D28D9)),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              if (p.status == 'SUBMITTED') ...<Widget>[
                PedaButton(
                  label: 'Valider',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _validatePlan(context, p, 'VALIDATE'),
                ),
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Rejeter',
                  small: true,
                  bg: const Color(0xFFE11D48),
                  busy: _busy,
                  onPressed: () => _validatePlan(context, p, 'REJECT'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _validatePlan(
      BuildContext context, PedaMonthlyPlanPending p, String action) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    final TextEditingController obsCtrl = TextEditingController();
    String? sig = _directorSignature;
    await pedaSheet<void>(
      context,
      title: action == 'VALIDATE'
          ? 'Valider la planification mensuelle'
          : 'Rejeter la planification mensuelle',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            if (action == 'VALIDATE') ...<Widget>[
              PedaBanner(
                text: 'La validation transmet la planification validée à '
                    'l\u2019enseignant (email + WhatsApp + SMS).',
                icon: Icons.info_outline_rounded,
              ),
              const SizedBox(height: 10),
              if (sig != null)
                PedaSignatureImage(dataUrl: sig!, height: 52)
              else ...<Widget>[
                Text('Signature du Directeur (obligatoire)',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF92400E))),
                const SizedBox(height: 6),
                PedaSignaturePad(key: padKey, width: 320, height: 130),
              ],
            ] else ...<Widget>[
              Text('Observation (pour rejet) *',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9F1239))),
              const SizedBox(height: 5),
              TextFormField(
                controller: obsCtrl,
                maxLines: 3,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  hintText: 'Indiquez la raison du rejet (visible par l\u2019enseignant)',
                  fillColor: Color(0xFFF8FAFC),
                  filled: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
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
                  label: action == 'VALIDATE'
                      ? '✓ Valider la planification'
                      : '✗ Confirmer le rejet',
                  busy: _busy,
                  bg: action == 'VALIDATE'
                      ? const Color(0xFF0E9F6E)
                      : const Color(0xFFE11D48),
                  onPressed: () async {
                    if (action == 'VALIDATE' && sig == null) {
                      sig = await padKey.currentState?.export();
                      if (sig == null) {
                        pedaToast(ctx, 'Signature obligatoire', error: true);
                        return;
                      }
                    }
                    if (action == 'REJECT' && obsCtrl.text.trim().isEmpty) {
                      pedaToast(ctx, 'Observation obligatoire', error: true);
                      return;
                    }
                    final String? yearId = pedaAcademicYearId(ref);
                    if (yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.validateMonthlyPlan(
                        action: action,
                        directorSignature: action == 'VALIDATE' ? sig : null,
                        directorObservation:
                            action == 'REJECT' ? obsCtrl.text.trim() : null,
                        yearId: yearId,
                        classLevel: p.classLevel ?? '',
                        month: p.monthNumber.toString(),
                        teacherId: p.teacherId,
                      );
                      if (mounted) {
                        pedaToast(context,
                            '✅ Planification ${p.classLevel} — ${p.month} ${action == 'VALIDATE' ? 'validée' : 'rejetée'}');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      setState(() => _status = action == 'VALIDATE' ? 'VALIDATED' : 'REJECTED');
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

  // ═════════════════════════════════════════════════════════════════════════
  // ÉPREUVES D'ÉVALUATION (exam-preparation)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _epreuvesView() {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('SUBMITTED', 'À valider'),
              ('VALIDATED', 'Validés'),
              ('REJECTED', 'Rejetés'),
            ],
            active: _status,
            onSelect: (String id) {
              setState(() => _status = id);
              _load();
            },
          ),
          const SizedBox(height: 10),
          if (_epreuves.isEmpty)
            const PedaEmptyState(
              message: 'Aucun bloc d\u2019épreuves en attente de validation — '
                  'Les blocs d\u2019épreuves soumis par les enseignants '
                  'apparaîtront ici.',
              icon: Icons.quiz_outlined,
            )
          else
            ..._epreuves.map((PedaExamBlock b) => _epreuveCard(context, b)),
        ],
      ),
    );
  }

  Widget _epreuveCard(BuildContext context, PedaExamBlock b) {
    const Map<String, (String, Color, Color)> statusMap =
        <String, (String, Color, Color)>{
      'DRAFT': ('Brouillon', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SUBMITTED': ('À valider', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
      'SENT_TO_SECRETARIAT': ('Au secrétariat', Color(0xFFEDE9FE), Color(0xFF5B21B6)),
    };
    final (String label, Color bg, Color fg) =
        statusMap[b.status] ?? (b.status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFDBEAFE),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  b.className ?? '—',
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.navy800),
                ),
              ),
              const SizedBox(width: 6),
              PedaStatusBadge(label: label, bg: bg, fg: fg),
              const Spacer(),
              if (b.status == 'SUBMITTED')
                PedaButton(
                  label: 'Traiter',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _epreuveValidateModal(context, b),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            b.title ?? 'Évaluation',
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          Text(
            '${b.monthLabel ?? '—'} • ${b.trimesterLabel ?? '—'} • '
            'Évaluation du ${pedaDate(b.examDate)} • ${b.sheetsCount} épreuve(s)',
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
          Text(
            'Enseignant : ${b.teacherName ?? '—'}',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700),
          ),
          if (b.rejectionReason != null && b.rejectionReason!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Text('Motif : ${b.rejectionReason}',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF9F1239))),
          ],
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              PedaButton(
                label: 'Aperçu PDF',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFFDC2626),
                onPressed: () => pedaPdfShare(context, 'Bloc d\u2019épreuves', '/exam-preparation/blocks/${b.id}/export-pdf'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _epreuveValidateModal(BuildContext context, PedaExamBlock b) async {
    final TextEditingController obsCtrl = TextEditingController();
    final TextEditingController reasonCtrl = TextEditingController();
    String action = 'VALIDATED';
    final bool? ok = await pedaSheet<bool>(
      context,
      title: 'Valider ce bloc d\u2019épreuves ?',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: InkWell(
                    onTap: () => setModal(() => action = 'VALIDATED'),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: action == 'VALIDATED'
                            ? const Color(0xFFDCFCE7)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: action == 'VALIDATED'
                                ? const Color(0xFF16A34A)
                                : HelmPalette.borderLight),
                      ),
                      child: const Center(
                        child: Text('Valider',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF166534))),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () => setModal(() => action = 'REJECTED'),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: action == 'REJECTED'
                            ? const Color(0xFFFFF1F2)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: action == 'REJECTED'
                                ? const Color(0xFFE11D48)
                                : HelmPalette.borderLight),
                      ),
                      child: const Center(
                        child: Text('Rejeter',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF9F1239))),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Observation de la direction (facultative — transmise à '
              'l\u2019enseignant)',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 5),
            TextFormField(
              controller: obsCtrl,
              maxLines: 2,
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                hintText: 'Ex : Épreuve très bien construite ; ajouter le barème…',
                fillColor: Color(0xFFF8FAFC),
                filled: true,
                border: OutlineInputBorder(),
              ),
            ),
            if (action == 'REJECTED') ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Motif du rejet *',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF9F1239)),
              ),
              const SizedBox(height: 5),
              TextFormField(
                controller: reasonCtrl,
                maxLines: 2,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  hintText: 'Ex : items 2 et 4 hors programme…',
                  fillColor: Color(0xFFF8FAFC),
                  filled: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Confirmer',
                  busy: _busy,
                  bg: action == 'VALIDATED'
                      ? const Color(0xFF0E9F6E)
                      : const Color(0xFFE11D48),
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (action == 'REJECTED' && reasonCtrl.text.trim().isEmpty) {
      pedaToast(context, 'Motif du rejet obligatoire', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _api!.validateExamBlock(b.id, <String, dynamic>{
        'action': action,
        'validatedBy': pedaUserId(ref),
        if (action == 'REJECTED') 'rejectionReason': reasonCtrl.text.trim(),
        if (obsCtrl.text.trim().isNotEmpty)
          'directorObservation': obsCtrl.text.trim(),
      });
      if (mounted) {
        pedaToast(context,
            'Bloc d\u2019épreuves ${action == 'VALIDATED' ? 'validé' : 'rejeté'} — l\u2019enseignant a été notifié');
      }
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // CAHIER DU SEMAINIER — En attente / Validés / Rejetés (+ catalogue)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _semainiersView() {
    // Le web filtre par statut client-side (PENDING / VALIDATED / REJECTED).
    final String statusFilter = _status == 'SUBMITTED' ? 'SUBMITTED' : _status;
    final List<PedaSeminarConfig> list =
        _seminars.where((PedaSeminarConfig c) => c.status == statusFilter).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('SUBMITTED', 'En attente'),
              ('VALIDATED', 'Validés'),
              ('REJECTED', 'Rejetés'),
            ],
            active: _status,
            onSelect: (String id) => setState(() => _status = id),
          ),
          const SizedBox(height: 10),
          PedaBanner(
            text: 'Validation des Cahiers du Semainier — rapports journaliers '
                '+ rapport hebdo. Signez pour propager votre signature sur '
                'toutes les zones du document.',
            icon: Icons.info_outline_rounded,
          ),
          const SizedBox(height: 10),
          if (list.isEmpty)
            PedaEmptyState(
              message: 'Aucun semainier ${statusFilter == 'SUBMITTED' ? 'en attente de validation' : statusFilter == 'VALIDATED' ? 'validé' : 'rejeté'} — '
                  'Les semainiers soumis par les enseignants apparaîtront ici '
                  'pour validation.',
              icon: Icons.event_note_outlined,
            )
          else
            ...list.map((PedaSeminarConfig c) => _semainierCard(context, c)),
        ],
      ),
    );
  }

  Widget _semainierCard(BuildContext context, PedaSeminarConfig c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE9FE),
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Text('S${c.weekNumber}',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF5B21B6))),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      c.teacherName ?? 'Enseignant non assigné',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900),
                    ),
                    Text(
                      '${pedaDate(c.weekStartDate)} → ${pedaDate(c.weekEndDate)} · '
                      '${c.classNames.isEmpty ? '—' : c.classNames.join(', ')}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              _semBadge(c.status),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.end,
            children: <Widget>[
              PedaButton(
                label: 'Voir',
                icon: Icons.visibility_outlined,
                small: true,
                onPressed: () => _semainierDetailModal(context, c),
              ),
              PedaButton(
                label: 'PDF',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFF7C3AED),
                onPressed: () => pedaPdfShare(context, 'Cahier du Semainier', '/pedagogy-space/seminar-config/${c.id}/export?format=pdf'),
              ),
              if (c.status == 'SUBMITTED') ...<Widget>[
                PedaButton(
                  label: 'Signer / Valider',
                  small: true,
                  bg: const Color(0xFF0E9F6E),
                  busy: _busy,
                  onPressed: () => _validateSemainier(context, c, 'VALIDATED'),
                ),
                PedaButton(
                  label: 'Rejeter',
                  small: true,
                  bg: const Color(0xFFE11D48),
                  busy: _busy,
                  onPressed: () => _validateSemainier(context, c, 'REJECTED'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _semBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'PENDING': ('En attente', Color(0xFFF1F5F9), Color(0xFF64748B)),
      'SIGNED': ('Signé', Color(0xFFDBEAFE), HelmPalette.navy800),
      'SUBMITTED': ('Soumis', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Rejeté', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  /// Détail semainier : les 5 rapports journaliers + hebdo (read-only).
  Future<void> _semainierDetailModal(BuildContext context, PedaSeminarConfig c) async {
    await pedaSheet<void>(
      context,
      title: 'Cahier du Semainier S${c.weekNumber}',
      full: true,
      builder: (BuildContext ctx) => FutureBuilder<List<Map<String, dynamic>?>>(
        future: Future.wait(<Future<Map<String, dynamic>?>>[
          _api!.seminarDailyReport(c.id, 1),
          _api!.seminarDailyReport(c.id, 2),
          _api!.seminarDailyReport(c.id, 3),
          _api!.seminarDailyReport(c.id, 4),
          _api!.seminarDailyReport(c.id, 5),
          _api!.seminarWeeklyReport(c.id),
        ]),
        builder: (BuildContext ctx2, AsyncSnapshot<List<Map<String, dynamic>?>> snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const PedaCenterLoader(message: 'Chargement des rapports…');
          }
          final List<Map<String, dynamic>?> reports =
              snap.data ?? const <Map<String, dynamic>?>[];
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: <Widget>[
              PedaInfoRow(
                  label: 'Semainier', value: c.teacherName ?? '—'),
              PedaInfoRow(
                  label: 'Période',
                  value: '${pedaDate(c.weekStartDate)} → ${pedaDate(c.weekEndDate)}'),
              PedaInfoRow(label: 'Classes', value: c.classNames.join(', ')),
              PedaInfoRow(label: 'Statut', value: c.status),
              const SizedBox(height: 12),
              for (int i = 0; i < 5; i++) ...<Widget>[
                _reportCard('Rapport ${kPedaWeekDays[i]}', reports[i]),
              ],
              _reportCard('Rapport de fin de semaine', reports[5]),
            ],
          );
        },
      ),
    );
  }

  Widget _reportCard(String title, Map<String, dynamic>? report) {
    final Map<String, dynamic> data =
        report?['data'] is Map<String, dynamic>
            ? report!['data'] as Map<String, dynamic>
            : report ?? const <String, dynamic>{};
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                title.contains('fin de semaine')
                    ? Icons.event_repeat_rounded
                    : Icons.today_outlined,
                size: 14,
                color: const Color(0xFF5B21B6),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (data.isEmpty)
            const Text(
              'Aucun rapport journalier pour ce semainier — le semainier '
              'n\u2019a pas encore saisi.',
              style: TextStyle(
                  fontSize: 10,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            )
          else
            ..._reportFields(data),
        ],
      ),
    );
  }

  List<Widget> _reportFields(Map<String, dynamic> data) {
    const List<String> keys = <String>[
      'respectEmploi', 'coursNonAssures', 'activitesRemarquables', 'climat',
      'comportementsPositifs', 'comportementsProblemes', 'mesuresCorrectives',
      'proprete', 'toilettes', 'eau', 'electricite', 'reparations',
      'visiteAdmin', 'visitePeda', 'visiteParents', 'instructions', 'besoins',
      'pointsForts', 'pointsAmeliorer', 'recommandations',
    ];
    const Map<String, String> labels = <String, String>{
      'respectEmploi': 'Respect EDT',
      'coursNonAssures': 'Cours non assurés',
      'activitesRemarquables': 'Activités remarquables',
      'climat': 'Climat des classes',
      'comportementsPositifs': 'Comportements positifs',
      'comportementsProblemes': 'Comportements problématiques',
      'mesuresCorrectives': 'Mesures correctives',
      'proprete': 'Propreté des salles',
      'toilettes': 'Toilettes',
      'eau': 'Eau',
      'electricite': 'Électricité',
      'reparations': 'Réparations urgentes',
      'visiteAdmin': 'Visite administrative',
      'visitePeda': 'Visite pédagogique',
      'visiteParents': 'Visite de parents',
      'instructions': 'Instructions de la direction',
      'besoins': 'Besoins urgents',
      'pointsForts': 'Points forts',
      'pointsAmeliorer': 'Points à améliorer',
      'recommandations': 'Recommandations',
    };
    final List<Widget> out = <Widget>[];
    for (final String k in keys) {
      final dynamic v = data[k];
      if (v == null || v.toString().trim().isEmpty) continue;
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 110,
              child: Text(labels[k] ?? k,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500)),
            ),
            Expanded(
              child: Text(
                v.toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900),
              ),
            ),
          ],
        ),
      ));
    }
    if (out.isEmpty) {
      out.add(const Text(
        'Rapport enregistré — aucune section renseignée.',
        style: TextStyle(
            fontSize: 10,
            fontStyle: FontStyle.italic,
            color: HelmPalette.graphite500),
      ));
    }
    return out;
  }

  /// Signature / rejet du Cahier du Semainier (POST /validate).
  Future<void> _validateSemainier(
      BuildContext context, PedaSeminarConfig c, String action) async {
    final GlobalKey<PedaSignaturePadState> padKey = GlobalKey<PedaSignaturePadState>();
    final TextEditingController reasonCtrl = TextEditingController();
    await pedaSheet<void>(
      context,
      title: action == 'VALIDATED'
          ? 'Signature du Directeur'
          : 'Rejet du Cahier du Semainier',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            if (action == 'VALIDATED') ...<Widget>[
              PedaBanner(
                text: 'ℹ️ Propagation automatique : votre signature sera '
                    'propagée à toutes les zones de signature du document.',
                icon: Icons.info_outline_rounded,
              ),
              const SizedBox(height: 10),
              if (_directorSignature != null)
                PedaSignatureImage(dataUrl: _directorSignature!, height: 52)
              else
                PedaSignaturePad(key: padKey, width: 320, height: 130),
            ] else ...<Widget>[
              PedaBanner(
                text: '⚠️ L\u2019enseignant devra corriger son cahier de '
                    'semaine et resoumettre.',
                bg: const Color(0xFFFFF1F2),
                fg: const Color(0xFF9F1239),
                icon: Icons.warning_amber_outlined,
              ),
              const SizedBox(height: 10),
              Text('Motif du rejet *',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF9F1239))),
              const SizedBox(height: 5),
              TextFormField(
                controller: reasonCtrl,
                maxLines: 3,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  hintText:
                      'Expliquez la raison du rejet (ex: rapports incomplets...)',
                  fillColor: Color(0xFFF8FAFC),
                  filled: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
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
                  label: action == 'VALIDATED'
                      ? 'Confirmer la signature'
                      : 'Confirmer le rejet',
                  busy: _busy,
                  bg: action == 'VALIDATED'
                      ? const Color(0xFF0E9F6E)
                      : const Color(0xFFE11D48),
                  onPressed: () async {
                    if (action == 'REJECTED' && reasonCtrl.text.trim().isEmpty) {
                      pedaToast(ctx, 'Motif du rejet obligatoire', error: true);
                      return;
                    }
                    String? sig = _directorSignature;
                    if (action == 'VALIDATED' && sig == null) {
                      sig = await padKey.currentState?.export();
                      if (sig == null) {
                        pedaToast(ctx, 'Signature obligatoire', error: true);
                        return;
                      }
                    }
                    setState(() => _busy = true);
                    try {
                      await _api!.validateSeminarConfig(c.id, <String, dynamic>{
                        'action': action,
                        'directorSignature': action == 'VALIDATED' ? sig : '',
                        'validatedBy': pedaUserId(ref),
                        if (action == 'REJECTED')
                          'rejectionReason': reasonCtrl.text.trim(),
                      });
                      if (mounted) {
                        pedaToast(context,
                            action == 'VALIDATED'
                                ? '✅ Cahier du Semainier validé'
                                : 'Cahier du Semainier rejeté');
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
          ],
        ),
      ),
    );
  }
}

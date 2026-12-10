import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Déverrouillage ».
// Réplique de la page UnlockRequests web — demandes de déverrouillage de
// saisie émises par les enseignants (évaluation verrouillée / corrigée).
//   • GET    /institutional-exams/unlock-requests
//   • PATCH  /institutional-exams/unlock-requests/:id/approve
//   • PATCH  /institutional-exams/unlock-requests/:id/reject   (motif obligatoire)
//
// ⭐ 2026-12-10 (bis) — Présentation SOUS FORME DE TABLEAU, exactement comme
//   la fiche « Saisie des notes » (demande direction) :
//   1. Tableau bordé : bandeau titre navy (comme « Examination Results »),
//      en-têtes de colonnes sur fond slate-100, lignes alternées, cellules
//      bordées — No · Matière · Classe · Enseignant · Statut · Action.
//   2. Déverrouillage PAR MATIÈRE : bouton ✓ sur la ligne de la demande
//      (chaque évaluation couvre une matière).
//   3. Déverrouillage GLOBAL : bandeaux ambre au-dessus du tableau — toutes
//      les matières en attente d'une même évaluation (classe · type ·
//      période) déverrouillées en une action, de façon SÉQUENTIELLE
//      (une demande après l'autre, comme le flux existant), avec
//      progression affichée (2/3…).
//   4. Détail d'une demande : appui sur la ligne → feuille inférieure
//      (élèves concernés, période, motif, commentaire optionnel à
//      l'approbation, motif OBLIGATOIRE au rejet ≥ 5 caractères).
//   5. Historique également en tableau (No · Matière · Classe · Enseignant ·
//      Statut · Traitée le).
//   6. Rafraîchissement automatique toutes les 30 s conservé.
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kDate = DateFormat('dd/MM/yyyy HH:mm');
final DateFormat _kDateShort = DateFormat('dd/MM/yy');

/// Couleurs miroir du tableau web (slate Tailwind).
const Color _kSlate800 = Color(0xFF1E293B); // bandeau titre
const Color _kSlate100 = Color(0xFFF1F5F9); // en-têtes de colonnes
const Color _kSlate300 = Color(0xFFCBD5E1); // bordures (HelmPalette.borderInput)
const Color _kSlate50 = Color(0xFFF8FAFC); // lignes alternées
const Color _kPurple700 = Color(0xFF6D28D9); // colonne matière
const Color _kPurple50 = Color(0xFFF5F3FF);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber900 = Color(0xFF78350F);
const Color _kAmber600 = Color(0xFFD97706);

/// Largeurs de colonnes du tableau « Demandes en attente ».
const double _kColNo = 26;
const double _kColSubject = 100;
const double _kColClass = 60;
const double _kColTeacher = 88;
const double _kColStatus = 66;
const double _kColAction = 84;
const double _kTableWidth =
    _kColNo + _kColSubject + _kColClass + _kColTeacher + _kColStatus + _kColAction;

class ExamsUnlockTab extends ConsumerStatefulWidget {
  const ExamsUnlockTab({super.key});

  @override
  ConsumerState<ExamsUnlockTab> createState() => _ExamsUnlockTabState();
}

class _ExamsUnlockTabState extends ConsumerState<ExamsUnlockTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  List<UnlockRequest> _requests = const <UnlockRequest>[];
  final Set<String> _busy = <String>{};
  Timer? _autoRefresh;
  /// Déverrouillage global en cours : clé du groupe classe|type|période.
  String? _globalBusy;
  int _globalDone = 0;
  int _globalTotal = 0;

  @override
  void initState() {
    super.initState();
    _load();
    // ⭐ Auto-refresh 30 s — la demande d'un enseignant arrive ici « en direct ».
    _autoRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_loading && _busy.isEmpty && _globalBusy == null) {
        _load(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _autoRefresh?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<UnlockRequest> rows = await _repo!.unlockRequests(year);
      if (!mounted) return;
      setState(() {
        _requests = rows;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  ExamsRepository get _orCreateRepo =>
      _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);

  void _snack(String message, {required bool ok}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// Approbation PAR MATIÈRE — réouvre la saisie de cette matière
  /// (commentaire optionnel transmis à l'enseignant, miroir web).
  Future<void> _approve(UnlockRequest r, {String? comment}) async {
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _busy.add(r.id));
    final bool ok = await repo.approveUnlock(r.id, comment: comment);
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    _snack(ok
        ? 'Déverrouillage par matière effectué — l\u2019enseignant peut '
            'maintenant corriger ses notes.'
        : 'Action impossible — vérifiez la connexion puis réessayez.',
        ok: ok);
    if (ok) await _load();
  }

  /// Rejet — motif OBLIGATOIRE (backend : reviewComment ≥ 5 caractères).
  Future<void> _reject(UnlockRequest r, {String? prefilled}) async {
    final String? comment = await _askRejectReason(r, prefilled: prefilled);
    if (comment == null) return; // annulé
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _busy.add(r.id));
    final bool ok = await repo.rejectUnlock(r.id, comment: comment);
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    _snack(ok
        ? 'Demande rejetée — l\u2019enseignant verra votre motif.'
        : 'Action impossible — vérifiez la connexion puis réessayez.',
        ok: ok);
    if (ok) await _load();
  }

  /// ⭐ Déverrouillage GLOBAL — SÉQUENTIEL : chaque matière du groupe
  /// (classe · type · période) est approuvée l'une après l'autre, chaque
  /// appel attend le précédent ; la progression s'affiche sur le bandeau.
  Future<void> _approveGroup(
      String key, List<UnlockRequest> groupReqs) async {
    final ExamsRepository repo = _orCreateRepo;
    setState(() {
      _globalBusy = key;
      _globalDone = 0;
      _globalTotal = groupReqs.length;
    });
    int ok = 0;
    int fail = 0;
    for (final UnlockRequest r in groupReqs) {
      final bool done = await repo.approveUnlock(r.id);
      if (done) {
        ok++;
      } else {
        fail++;
      }
      if (!mounted) return;
      setState(() => _globalDone = ok + fail);
    }
    if (!mounted) return;
    setState(() {
      _globalBusy = null;
      _globalTotal = 0;
    });
    if (fail == 0) {
      _snack('Déverrouillage global effectué — $ok matière(s) '
          'déverrouillée(s), l\u2019enseignant peut corriger toutes ses notes.',
          ok: true);
    } else if (ok > 0) {
      _snack('Déverrouillage partiel — $ok approuvée(s), $fail échec(s) '
          '— réessayez pour le reste.', ok: false);
    } else {
      _snack('Aucune matière déverrouillée — vérifiez la connexion puis '
          'réessayez.', ok: false);
    }
    await _load();
  }

  /// Feuille de détail d'une demande (épuisette : élèves, période, motif,
  /// commentaire optionnel à l'approbation, motif obligatoire au rejet).
  Future<void> _openDetail(UnlockRequest r) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => _RequestDetailSheet(
        request: r,
        busy: _busy.contains(r.id),
        onApprove: (String? comment) async {
          Navigator.of(ctx).pop();
          await _approve(r, comment: comment);
        },
        onReject: (String comment) async {
          Navigator.of(ctx).pop();
          await _reject(r, prefilled: comment);
        },
      ),
    );
  }

  Future<String?> _askRejectReason(UnlockRequest r, {String? prefilled}) {
    final TextEditingController ctrl =
        TextEditingController(text: prefilled ?? '');
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Motif du rejet',
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Indiquez à l\u2019enseignant pourquoi la demande de '
              'déverrouillage « ${_subjectLabel(r)} » '
              'est rejetée (minimum 5 caractères).',
              style: const TextStyle(
                  fontSize: 12,
                  color: HelmPalette.graphite700,
                  height: 1.45),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              maxLines: 3,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Ex : Les notes sont cohérentes, aucune '
                    'correction nécessaire…',
                hintStyle: const TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler',
                style: TextStyle(color: HelmPalette.graphite700)),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: ctrl,
            builder: (BuildContext _, TextEditingValue v, Widget? __) {
              final bool valid = v.text.trim().length >= 5;
              return TextButton(
                onPressed: valid
                    ? () => Navigator.of(ctx).pop(v.text.trim())
                    : null,
                child: Text('Rejeter la demande',
                    style: TextStyle(
                        color: valid
                            ? HelmPalette.crimson500
                            : HelmPalette.borderInput,
                        fontWeight: FontWeight.w800)),
              );
            },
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
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 92, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final List<UnlockRequest> pending = _requests
        .where((UnlockRequest r) => r.status.toUpperCase() == 'PENDING')
        .toList();
    final List<UnlockRequest> done = _requests
        .where((UnlockRequest r) => r.status.toUpperCase() != 'PENDING')
        .toList();

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bandeaux « Déverrouillage global » (≥ 2 matières en attente
          //    d'une même évaluation classe · type · période) ──
          ..._globalGroupBands(pending),
          const SectionHeader(title: 'Demandes en attente — tableau'),
          if (pending.isEmpty)
            const EmptyState(
              message: 'Aucune demande de déverrouillage en attente.',
              icon: Icons.lock_open_outlined,
            )
          else
            _buildPendingTable(pending),
          if (done.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            const SectionHeader(title: 'Historique — tableau'),
            _buildHistoryTable(done),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Groupes « Déverrouillage global »
  // ─────────────────────────────────────────────────────────────────────────

  Map<String, List<UnlockRequest>> _groupPending(List<UnlockRequest> pending) {
    final Map<String, List<UnlockRequest>> groups =
        <String, List<UnlockRequest>>{};
    for (final UnlockRequest r in pending) {
      final String key = <String>[
        r.className ?? 'Sans classe',
        r.evaluationTypeName ?? 'Évaluation',
        r.periodName ?? '—',
      ].join('|');
      (groups[key] ??= <UnlockRequest>[]).add(r);
    }
    return groups;
  }

  List<Widget> _globalGroupBands(List<UnlockRequest> pending) {
    final Map<String, List<UnlockRequest>> groups = _groupPending(pending);
    final List<MapEntry<String, List<UnlockRequest>>> multi = groups.entries
        .where((MapEntry<String, List<UnlockRequest>> e) => e.value.length >= 2)
        .toList()
      ..sort((MapEntry<String, List<UnlockRequest>> a,
              MapEntry<String, List<UnlockRequest>> b) =>
          a.key.compareTo(b.key));
    if (multi.isEmpty) return const <Widget>[];
    return <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: const <Widget>[
            Icon(Icons.bolt_outlined, size: 13, color: _kAmber600),
            SizedBox(width: 5),
            Expanded(
              child: Text(
                'DÉVERROUILLAGE GLOBAL — TOUTES LES MATIÈRES D\u2019UNE '
                'MÊME ÉVALUATION (SÉQUENTIEL)',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.graphite500,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
      for (final MapEntry<String, List<UnlockRequest>> e in multi)
        _GlobalUnlockCard(
          key: ValueKey<String>('global-${e.key}'),
          groupKey: e.key,
          requests: e.value,
          busy: _globalBusy == e.key,
          done: _globalDone,
          total: _globalTotal,
          subjectLabel: _subjectLabel,
          onApproveAll: () => _approveGroup(e.key, e.value),
        ),
      const SizedBox(height: 14),
    ];
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Tableau « Demandes en attente » — style Saisie des notes
  // ─────────────────────────────────────────────────────────────────────────

  String _subjectLabel(UnlockRequest r) {
    final String s = (r.subjectName != null && r.subjectName!.isNotEmpty)
        ? r.subjectName!
        : (r.subjectNames ?? '');
    return s.isEmpty ? 'Toutes les matières' : s;
  }

  String _teacherLabel(UnlockRequest r) {
    final String n = r.requestedByName ?? '';
    return n.isEmpty ? 'Enseignant' : n;
  }

  Widget _buildPendingTable(List<UnlockRequest> pending) {
    return _TableFrame(
      width: _kTableWidth,
      title: 'Demandes de Déverrouillage — En attente',
      badge: '${pending.length} demande${pending.length > 1 ? 's' : ''}',
      table: Table(
        border: TableBorder.all(color: _kSlate300, width: 0.7),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: const <int, TableColumnWidth>{
          0: FixedColumnWidth(_kColNo),
          1: FixedColumnWidth(_kColSubject),
          2: FixedColumnWidth(_kColClass),
          3: FixedColumnWidth(_kColTeacher),
          4: FixedColumnWidth(_kColStatus),
          5: FixedColumnWidth(_kColAction),
        },
        children: <TableRow>[
          // En-têtes de colonnes (fond slate-100, uppercase — miroir web)
          TableRow(
            decoration: const BoxDecoration(color: _kSlate100),
            children: <Widget>[
              _headCell('No', _kColNo),
              _headCell('Matière', _kColSubject, bg: _kPurple50, fg: _kPurple700),
              _headCell('Classe', _kColClass),
              _headCell('Enseignant', _kColTeacher),
              _headCell('Statut', _kColStatus),
              _headCell('Action', _kColAction),
            ],
          ),
          for (int i = 0; i < pending.length; i++)
            _pendingRow(pending[i], i),
        ],
      ),
    );
  }

  TableRow _pendingRow(UnlockRequest r, int idx) {
    final bool busy =
        _busy.contains(r.id) || (_globalBusy != null && _globalBusy != '');
    return TableRow(
      decoration:
          BoxDecoration(color: idx % 2 == 1 ? _kSlate50 : Colors.white),
      children: <Widget>[
        _cell(
          Text(
            '${idx + 1}',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite500),
          ),
          _kColNo,
          onTap: () => _openDetail(r),
          alignment: Alignment.center,
        ),
        _cell(
          Text(
            _subjectLabel(r),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: _kPurple700),
          ),
          _kColSubject,
          onTap: () => _openDetail(r),
        ),
        _cell(
          Text(
            r.className ?? '—',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5, color: HelmPalette.graphite700),
          ),
          _kColClass,
          onTap: () => _openDetail(r),
        ),
        _cell(
          Text(
            _teacherLabel(r),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
                color: HelmPalette.graphite900),
          ),
          _kColTeacher,
          onTap: () => _openDetail(r),
        ),
        _cell(
          const StatusBadge(
            label: 'En attente',
            bg: Color(0xFFFEF3C7),
            fg: Color(0xFF92400E),
          ),
          _kColStatus,
          onTap: () => _openDetail(r),
          alignment: Alignment.center,
        ),
        // Actions — ✓ par matière · ✗ rejet (motif via détail)
        _cell(
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _iconAction(
                icon: Icons.lock_open_outlined,
                color: HelmPalette.emeraldDeep,
                tooltip: 'Déverrouiller cette matière',
                onPressed: busy ? null : () => _approve(r),
              ),
              const SizedBox(width: 6),
              _iconAction(
                icon: Icons.close,
                color: HelmPalette.crimson500,
                tooltip: 'Rejeter (motif obligatoire)',
                onPressed: busy ? null : () => _reject(r),
              ),
            ],
          ),
          _kColAction,
          alignment: Alignment.center,
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Tableau « Historique »
  // ─────────────────────────────────────────────────────────────────────────

  static const double _kHColNo = 26;
  static const double _kHColSubject = 104;
  static const double _kHColClass = 60;
  static const double _kHColTeacher = 88;
  static const double _kHColStatus = 72;
  static const double _kHColDate = 62;
  static const double _kHistoryWidth = _kHColNo +
      _kHColSubject +
      _kHColClass +
      _kHColTeacher +
      _kHColStatus +
      _kHColDate;

  Widget _buildHistoryTable(List<UnlockRequest> done) {
    return _TableFrame(
      width: _kHistoryWidth,
      title: 'Historique des Demandes',
      badge: '${done.length} traitée${done.length > 1 ? 's' : ''}',
      table: Table(
        border: TableBorder.all(color: _kSlate300, width: 0.7),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: const <int, TableColumnWidth>{
          0: FixedColumnWidth(_kHColNo),
          1: FixedColumnWidth(_kHColSubject),
          2: FixedColumnWidth(_kHColClass),
          3: FixedColumnWidth(_kHColTeacher),
          4: FixedColumnWidth(_kHColStatus),
          5: FixedColumnWidth(_kHColDate),
        },
        children: <TableRow>[
          TableRow(
            decoration: const BoxDecoration(color: _kSlate100),
            children: <Widget>[
              _headCell('No', _kHColNo),
              _headCell('Matière', _kHColSubject, bg: _kPurple50, fg: _kPurple700),
              _headCell('Classe', _kHColClass),
              _headCell('Enseignant', _kHColTeacher),
              _headCell('Statut', _kHColStatus),
              _headCell('Traitée le', _kHColDate),
            ],
          ),
          for (int i = 0; i < done.length; i++) _historyRow(done[i], i),
        ],
      ),
    );
  }

  TableRow _historyRow(UnlockRequest r, int idx) {
    final bool approved = r.status.toUpperCase() == 'APPROVED';
    DateTime? d =
        r.reviewedAt != null && r.reviewedAt!.isNotEmpty
            ? DateTime.tryParse(r.reviewedAt!)
            : null;
    d ??= DateTime.tryParse(r.createdAt);
    return TableRow(
      decoration:
          BoxDecoration(color: idx % 2 == 1 ? _kSlate50 : Colors.white),
      children: <Widget>[
        _cell(
          Text('${idx + 1}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite500)),
          _kHColNo,
          onTap: () => _openDetail(r),
          alignment: Alignment.center,
        ),
        _cell(
          Text(_subjectLabel(r),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: _kPurple700)),
          _kHColSubject,
          onTap: () => _openDetail(r),
        ),
        _cell(
          Text(r.className ?? '—',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9.5, color: HelmPalette.graphite700)),
          _kHColClass,
          onTap: () => _openDetail(r),
        ),
        _cell(
          Text(_teacherLabel(r),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: HelmPalette.graphite900)),
          _kHColTeacher,
          onTap: () => _openDetail(r),
        ),
        _cell(
          StatusBadge(
            label: approved ? 'Approuvée' : 'Rejetée',
            bg: approved ? const Color(0xFFDCFCE7) : const Color(0xFFFFE4E6),
            fg: approved ? const Color(0xFF166534) : const Color(0xFF9F1239),
          ),
          _kHColStatus,
          onTap: () => _openDetail(r),
          alignment: Alignment.center,
        ),
        _cell(
          Text(d != null ? _kDateShort.format(d) : '—',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9, color: HelmPalette.graphite500)),
          _kHColDate,
          onTap: () => _openDetail(r),
          alignment: Alignment.center,
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Cellules
  // ─────────────────────────────────────────────────────────────────────────

  Widget _headCell(String label, double width, {Color? bg, Color? fg}) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
      color: bg,
      alignment: Alignment.center,
      child: Text(
        label.toUpperCase(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
          color: fg ?? HelmPalette.graphite700,
        ),
      ),
    );
  }

  Widget _cell(Widget child, double width,
      {VoidCallback? onTap, Alignment alignment = Alignment.centerLeft}) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: onTap == null
          ? Align(alignment: alignment, child: child)
          : InkWell(
              onTap: onTap,
              child: Align(alignment: alignment, child: child),
            ),
    );
  }

  Widget _iconAction({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    final bool disabled = onPressed == null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: disabled ? HelmPalette.mist : color,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 28,
            height: 26,
            child: Icon(icon,
                size: 14,
                color: disabled ? HelmPalette.graphite500 : Colors.white),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Cadre de tableau — bandeau titre navy (comme « Examination Results ») +
// bordure extérieure arrondie ; contenu scrollable horizontalement.
// ═══════════════════════════════════════════════════════════════════════════
class _TableFrame extends StatelessWidget {
  const _TableFrame({
    required this.width,
    required this.title,
    required this.badge,
    required this.table,
  });

  final double width;
  final String title;
  final String badge;
  final Widget table;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Bandeau titre navy — miroir du bandeau « Examination Results »
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 9),
                color: _kSlate800,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        title.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.4,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge,
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              table,
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bandeau « Déverrouillage global » — toutes les matières d'une même
// évaluation en attente, traitées séquentiellement (une après l'autre).
// ═══════════════════════════════════════════════════════════════════════════
class _GlobalUnlockCard extends StatelessWidget {
  const _GlobalUnlockCard({
    super.key,
    required this.groupKey,
    required this.requests,
    required this.busy,
    required this.done,
    required this.total,
    required this.subjectLabel,
    required this.onApproveAll,
  });

  final String groupKey;
  final List<UnlockRequest> requests;
  final bool busy;
  final int done;
  final int total;
  final String Function(UnlockRequest) subjectLabel;
  final VoidCallback onApproveAll;

  @override
  Widget build(BuildContext context) {
    final List<String> parts = groupKey.split('|');
    final String subjects =
        requests.map(subjectLabel).join(', ');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kAmber50,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kAmber200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: _kAmber200),
                ),
                child: const Icon(Icons.lock_open_outlined,
                    size: 16, color: _kAmber700),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${parts[0]} · ${parts.length > 1 ? parts[1] : ''} · '
                      '${parts.length > 2 ? parts[2] : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: _kAmber900,
                      ),
                    ),
                    Text(
                      '${requests.length} matières en attente — $subjects',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: _kAmber700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: busy ? _kAmber600.withValues(alpha: 0.85) : _kAmber600,
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: busy ? null : onApproveAll,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (busy)
                        const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      else
                        const Icon(Icons.bolt_outlined,
                            size: 15, color: Colors.white),
                      const SizedBox(width: 6),
                      Text(
                        busy
                            ? 'Déverrouillage séquentiel… ($done/$total)'
                            : 'Déverrouiller tout '
                                '(${requests.length} '
                                'matière${requests.length > 1 ? 's' : ''})',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille de détail d'une demande — élèves concernés, période, motif,
// commentaire optionnel à l'approbation ; motif OBLIGATOIRE au rejet.
// ═══════════════════════════════════════════════════════════════════════════
class _RequestDetailSheet extends StatefulWidget {
  const _RequestDetailSheet({
    required this.request,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final UnlockRequest request;
  final bool busy;
  final void Function(String? comment) onApprove;
  final void Function(String comment) onReject;

  @override
  State<_RequestDetailSheet> createState() => _RequestDetailSheetState();
}

class _RequestDetailSheetState extends State<_RequestDetailSheet> {
  final TextEditingController _commentCtrl = TextEditingController();
  String? _commentError;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  void _approve() => widget.onApprove(
      _commentCtrl.text.trim().isEmpty ? null : _commentCtrl.text.trim());

  void _reject() {
    final String c = _commentCtrl.text.trim();
    if (c.length < 5) {
      setState(() => _commentError =
          'Motif obligatoire pour un rejet (5 caractères minimum).');
      return;
    }
    widget.onReject(c);
  }

  @override
  Widget build(BuildContext context) {
    final UnlockRequest r = widget.request;
    final bool pending = r.status.toUpperCase() == 'PENDING';
    final DateTime? created = DateTime.tryParse(r.createdAt);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 14,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _kPurple50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.menu_book_outlined,
                        size: 17, color: _kPurple700),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Demande de déverrouillage',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  if (pending)
                    const StatusBadge(
                      label: 'En attente',
                      bg: Color(0xFFFEF3C7),
                      fg: Color(0xFF92400E),
                    )
                  else
                    StatusBadge(
                      label: r.status.toUpperCase() == 'APPROVED'
                          ? 'Approuvée'
                          : 'Rejetée',
                      bg: r.status.toUpperCase() == 'APPROVED'
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFFE4E6),
                      fg: r.status.toUpperCase() == 'APPROVED'
                          ? const Color(0xFF166534)
                          : const Color(0xFF9F1239),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _detailLine('Matière', _subjectOf(r), purple: true),
              _detailLine('Classe', r.className ?? '—'),
              _detailLine('Période', r.periodName ?? '—'),
              _detailLine('Évaluation', r.evaluationTypeName ?? 'Évaluation'),
              _detailLine('Enseignant', r.requestedByName ?? 'Enseignant'),
              if (created != null)
                _detailLine('Demande envoyée le', _kDate.format(created)),
              _detailLine(
                  'Élèves concernés',
                  (r.studentNames != null && r.studentNames!.isNotEmpty)
                      ? r.studentNames!
                      : 'Tous les élèves'),
              if (r.reason != null && r.reason!.isNotEmpty)
                _detailLine('Motif de la demande', r.reason!, italic: true),
              if (!pending &&
                  r.reviewComment != null &&
                  r.reviewComment!.isNotEmpty) ...<Widget>[
                _detailLine(
                    'Réponse de la direction', r.reviewComment!, italic: true),
                if (r.reviewedByName != null && r.reviewedByName!.isNotEmpty)
                  _detailLine('Traitée par', r.reviewedByName!),
              ],
              const SizedBox(height: 12),
              if (pending) ...<Widget>[
                TextField(
                  controller: _commentCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Commentaire à l\u2019enseignant',
                    hintText: 'Optionnel pour l\u2019approbation · obligatoire '
                        'pour le rejet (min. 5 caractères)',
                    hintStyle: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                    labelStyle: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    errorText: _commentError,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: MiniActionButton(
                        label: 'Déverrouiller',
                        icon: Icons.lock_open_outlined,
                        color: HelmPalette.emeraldDeep,
                        filled: true,
                        onPressed: widget.busy ? null : _approve,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: MiniActionButton(
                        label: 'Rejeter',
                        icon: Icons.close,
                        color: HelmPalette.crimson500,
                        onPressed: widget.busy ? null : _reject,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _subjectOf(UnlockRequest r) {
    final String s = (r.subjectName != null && r.subjectName!.isNotEmpty)
        ? r.subjectName!
        : (r.subjectNames ?? '');
    return s.isEmpty ? 'Toutes les matières' : s;
  }

  Widget _detailLine(String label, String value,
      {bool italic = false, bool purple = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.1,
              color: HelmPalette.graphite500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              fontStyle: italic ? FontStyle.italic : FontStyle.normal,
              fontWeight: purple ? FontWeight.w800 : FontWeight.w600,
              color: purple ? _kPurple700 : HelmPalette.graphite900,
            ),
          ),
        ],
      ),
    );
  }
}

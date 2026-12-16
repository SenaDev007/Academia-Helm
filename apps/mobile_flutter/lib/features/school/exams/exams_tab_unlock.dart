import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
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
// ⭐ 2026-12-10 (ter) — RETOURS DIRECTION :
//   1. Tableau AVEC BORDER RADIUS (cadre arrondi) et BANDE DÉROULABLE
//      (défilement vertical de la ListView — plusieurs demandes sans
//      complexité : les bandeaux de groupe ambre sont SUPPRIMÉS).
//   2. Colonne « Enseignant » = enseignant À QUI LA CLASSE A ÉTÉ AFFECTÉE
//      (assignedTeacherName du backend) et NON le user connecté.
//   3. BOUTONS GLOBAUX « Tout déverrouiller » et « Tout rejeter » au-dessus
//      du tableau — traitement SÉQUENTIEL côté backend (bulk-approve /
//      bulk-reject : une demande après l'autre, dans l'ordre).
//   4. FIN DU CLIGNOTEMENT : les rechargements après action et l'auto-refresh
//      30 s sont SILENCIEUX (le tableau reste monté, plus de shimmer flash).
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

/// Largeurs de colonnes du tableau « Demandes en attente ».
/// ⭐ 2026-12-11 — la colonne « Classe » est supprimée du tableau : la classe
/// est l'en-tête de section (groupement par classe).
const double _kColNo = 26;
const double _kColSubject = 100;
const double _kColTeacher = 88;
const double _kColStatus = 66;
const double _kColAction = 84;
const double _kTableWidth =
    _kColNo + _kColSubject + _kColTeacher + _kColStatus + _kColAction;

class ExamsUnlockTab extends ConsumerStatefulWidget {
  const ExamsUnlockTab({super.key});

  @override
  ConsumerState<ExamsUnlockTab> createState() => _ExamsUnlockTabState();
}

class _ExamsUnlockTabState extends ConsumerState<ExamsUnlockTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  List<UnlockRequest> _requests = const <UnlockRequest>[];
  // ⭐ 2026-12-16 (PARITÉ WEB) — échec du chargement surfacé (bannière
  //    d'erreur miroir unlock-requests/page.tsx:175-183) au lieu du catch
  //    silencieux qui affichait un faux « aucune demande ».
  String? _error;
  final Set<String> _busy = <String>{};
  Timer? _autoRefresh;
  /// ⭐ Action GLOBALE en cours : 'approve' | 'reject' | null.
  String? _bulkBusy;
  /// ⭐ 2026-12-11 — Classes REPLIER (la classe est l'en-tête du tableau ;
  /// par défaut toutes les classes sont DÉPLIÉES).
  final Set<String> _collapsedClasses = <String>{};

  /// ⭐ 2026-12-13 (EXAMS-C) — Filtre de statut (miroir web
  /// unlock-requests/page.tsx :125, chips PENDING/ALL/APPROVED/REJECTED) —
  /// appliqué CÔTÉ CLIENT (le mobile charge déjà toutes les demandes scopées
  /// niveau + piste : aucun appel supplémentaire nécessaire).
  String _statusFilter = 'PENDING';

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load(silent: true);
    });
    _load();
    // ⭐ Auto-refresh 30 s SILENCIEUX — la demande d'un enseignant arrive ici
    //    « en direct » sans jamais remplacer le tableau par un shimmer
    //    (fin du clignotement).
    _autoRefresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_loading && _busy.isEmpty && _bulkBusy == null) {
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
      // ⭐ SCOPÉ niveau + piste (miroir web) — plus aucun mélange FR/EN.
      //    ⭐ 2026-12-16 — variante STRICTE : null = échec → bannière
      //    d'erreur (le web montre la sienne, unlock-requests/page.tsx).
      final ExamScope? scope = examScopeOf(ref);
      final List<UnlockRequest>? rows = await _repo!.unlockRequestsStrict(year,
          schoolLevelId: scope?.levelId,
          language: scope?.language);
      if (!mounted) return;
      if (rows == null) {
        setState(() {
          _error = 'Impossible de charger les demandes de déverrouillage — vérifiez la connexion puis réessayez.';
          _loading = false;
        });
        return;
      }
      setState(() {
        _requests = rows;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      // ⭐ 2026-12-16 (PARITÉ WEB) — plus de catch silencieux : l'échec
      //    (403 périmètre / 500 / réseau) affiche la bannière d'erreur +
      //    Réessayer, exactement comme la page web.
      if (mounted) {
        setState(() {
          _error = 'Impossible de charger les demandes de déverrouillage — vérifiez la connexion puis réessayez.';
          _loading = false;
        });
      }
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
  /// ⭐ 2026-12-11 — message d'erreur EXACT du backend affiché en cas d'échec.
  Future<void> _approve(UnlockRequest r, {String? comment}) async {
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _busy.add(r.id));
    String? error;
    try {
      error = await repo.approveUnlock(r.id, comment: comment);
    } catch (e) {
      // ⭐ FIX 2026-12-14 : une exception imprévue ne doit JAMAIS laisser
      //    r.id dans _busy — sinon `anyRowBusy` reste true et les boutons
      //    « Tout déverrouiller / Tout rejeter » restent désactivés pour
      //    toujours (deadlock UI).
      error = '$e';
    }
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    _snack(error == null
        ? 'Déverrouillage par matière effectué — l\u2019enseignant peut '
            'maintenant corriger ses notes.'
        : error,
        ok: error == null);
    // ⭐ Anti-clignotement : rechargement SILENCIEUX (tableau monté).
    if (error == null) await _load(silent: true);
  }

  /// Rejet — motif OBLIGATOIRE (backend : reviewComment ≥ 5 caractères).
  /// ⭐ 2026-12-11 — message d'erreur EXACT du backend affiché en cas d'échec.
  Future<void> _reject(UnlockRequest r, {String? prefilled}) async {
    final String? comment = await _askRejectReason(r, prefilled: prefilled);
    if (comment == null) return; // annulé
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _busy.add(r.id));
    String? error;
    try {
      error = await repo.rejectUnlock(r.id, comment: comment);
    } catch (e) {
      // ⭐ FIX 2026-12-14 : jamais de _busy resté bloqué (cf. _approve).
      error = '$e';
    }
    if (!mounted) return;
    setState(() => _busy.remove(r.id));
    _snack(error == null
        ? 'Demande rejetée — l\u2019enseignant verra votre motif.'
        : error,
        ok: error == null);
    // ⭐ Anti-clignotement : rechargement SILENCIEUX (tableau monté).
    if (error == null) await _load(silent: true);
  }

  /// ⭐ 2026-12-10 (ter) — BOUTON « TOUT DÉVERROUILLER » : toutes les demandes
  /// en attente sont traitées UNE PAR UNE, DANS L'ORDRE (séquentiel) par le
  /// backend (bulk-approve). Chaque évaluation repasse en OPEN_FOR_GRADING :
  /// les enseignants retrouvent l'accès et corrigent leurs notes.
  /// ⭐ 2026-12-11 — traite les demandes d'UNE classe (ids fournis) : le bouton
  /// de l'en-tête de classe passe uniquement les demandes de cette classe.
  Future<void> _approveAll(List<UnlockRequest> pending) async {
    // ⭐ FIX 2026-12-14 : plus aucun retour SILENCIEUX — si la liste est vide
    //    (course avec un refresh) l'utilisateur est prévenu ; _bulkBusy se
    //    libère TOUJOURS (try/finally).
    if (pending.isEmpty) {
      _snack('Aucune demande en attente à déverrouiller.', ok: false);
      return;
    }
    if (_bulkBusy != null) return;
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _bulkBusy = 'approve');
    (int, int, String?) res;
    try {
      res = await repo.bulkApproveUnlocks(
        pending.map((UnlockRequest r) => r.id).toList(),
      );
    } catch (e) {
      res = (0, pending.length, '$e');
    }
    if (!mounted) return;
    setState(() => _bulkBusy = null);
    final (int ok, int fail, String? error) = res;
    if (error != null) {
      // ⭐ Échec HTTP (403/404/réseau) — message EXACT du serveur affiché.
      _snack(error, ok: false);
    } else if (fail == 0) {
      _snack('Tout déverrouillé — $ok demande(s) traitée(s) en série, '
          'les enseignants peuvent corriger toutes leurs notes.', ok: true);
    } else if (ok > 0) {
      _snack('Déverrouillage partiel — $ok approuvée(s), $fail échec(s) '
          '— réessayez pour le reste.', ok: false);
    } else {
      _snack('Aucune demande déverrouillée — réessayez.', ok: false);
    }
    await _load(silent: true);
  }

  /// ⭐ 2026-12-10 (ter) — BOUTON « TOUT REJETER » : motif obligatoire
  /// (≥ 5 caractères) appliqué à toutes les demandes en attente ; traitement
  /// séquentiel côté backend (bulk-reject). Aucune évaluation n'est rouverte.
  /// ⭐ 2026-12-11 — traite les demandes d'UNE classe (ids fournis).
  Future<void> _rejectAll(List<UnlockRequest> pending) async {
    if (pending.isEmpty || _bulkBusy != null) return;
    final String? comment = await _askBulkRejectReason(pending.length);
    if (comment == null) return; // annulé
    final ExamsRepository repo = _orCreateRepo;
    setState(() => _bulkBusy = 'reject');
    final (int ok, int fail, String? error) =
        await repo.bulkRejectUnlocks(pending.map((UnlockRequest r) => r.id).toList(), comment);
    if (!mounted) return;
    setState(() => _bulkBusy = null);
    if (error != null) {
      _snack(error, ok: false);
    } else if (fail == 0) {
      _snack('Toutes les demandes rejetées ($ok) — les enseignants verront '
          'votre motif.', ok: true);
    } else if (ok > 0) {
      _snack('Rejet partiel — $ok rejetée(s), $fail échec(s) '
          '— réessayez pour le reste.', ok: false);
    } else {
      _snack('Aucune demande rejetée — réessayez.', ok: false);
    }
    await _load(silent: true);
  }

  /// Motif de rejet GLOBAL (appliqué à toutes les demandes).
  Future<String?> _askBulkRejectReason(int count) {
    final TextEditingController ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Motif du rejet global',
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
              'Ce motif sera appliqué aux $count demandes en attente '
              '(minimum 5 caractères).',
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
                child: Text('Tout rejeter',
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
    // ⭐ 2026-12-13 (EXAMS-C) — Filtre de statut côté client (miroir web :
    //    chips PENDING / ALL / APPROVED / REJECTED). 'En attente' = vue de
    //    travail (sections par classe) ; 'Approuvées' / 'Rejetées' = historique
    //    filtré ; 'Toutes' = les deux blocs.
    //    ⭐ 2026-12-16 — bannière d'erreur AVANT les états vides (jamais un
    //    faux « aucune demande » pour une panne).
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: () => _load()),
        ],
      );
    }
    final List<UnlockRequest> filtered = _statusFilter == 'ALL'
        ? _requests
        : _requests
            .where((UnlockRequest r) => r.status.toUpperCase() == _statusFilter)
            .toList();
    final List<UnlockRequest> pending = filtered
        .where((UnlockRequest r) => r.status.toUpperCase() == 'PENDING')
        .toList();
    final List<UnlockRequest> done = filtered
        .where((UnlockRequest r) => r.status.toUpperCase() != 'PENDING')
        .toList();
    final bool showPendingSections =
        _statusFilter == 'PENDING' || _statusFilter == 'ALL';
    // Noms des classes en attente (pour « Tout déplier / Tout replier »).
    final List<String> pendingClassNames = <String>{
      for (final UnlockRequest r in pending)
        (r.className != null && r.className!.isNotEmpty) ? r.className! : 'Sans classe',
    }.toList()
      ..sort((String a, String b) => a.compareTo(b));

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-13 (EXAMS-C) — Chips de filtre (libellés web exacts).
          _StatusFilterChips(
            current: _statusFilter,
            onSelect: (String f) => setState(() => _statusFilter = f),
          ),
          const SizedBox(height: 8),
          // ⭐ 2026-12-10 (ter) — Barre d'actions GLOBALES : « Tout déverrouiller »
          //    et « Tout rejeter » (traitement séquentiel côté backend).
          if (pending.isNotEmpty)
            _GlobalActionBar(
              count: pending.length,
              busy: _bulkBusy,
              anyRowBusy: _busy.isNotEmpty,
              onApproveAll: () => _approveAll(pending),
              onRejectAll: () => _rejectAll(pending),
            ),
          if (showPendingSections) ...<Widget>[
            const SizedBox(height: 8),
            SectionHeader(
              title: 'Demandes en attente — regroupées par classe',
              // ⭐ 2026-12-13 (EXAMS-C) — Tout déplier / Tout replier (miroir
              //    web : bouton du bandeau du tableau).
              trailing: pendingClassNames.length > 1
                  ? GestureDetector(
                      onTap: () => setState(() {
                        final bool allCollapsed = pendingClassNames
                            .every((String n) => _collapsedClasses.contains(n));
                        _collapsedClasses
                          ..clear()
                          ..addAll(allCollapsed ? const <String>[] : pendingClassNames);
                      }),
                      child: Text(
                        pendingClassNames.every((String n) =>
                                _collapsedClasses.contains(n))
                            ? 'Tout déplier'
                            : 'Tout replier',
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF2563EB)),
                      ),
                    )
                  : null,
            ),
            if (pending.isEmpty)
              const EmptyState(
                message: 'Aucune demande de déverrouillage en attente.',
                icon: Icons.lock_open_outlined,
              )
            else
              ..._buildClassSections(pending),
          ],
          if (done.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            const SectionHeader(title: 'Historique — tableau'),
            _buildHistoryTable(done),
          ] else if (!showPendingSections)
            const EmptyState(
              message: 'Aucune demande dans cette catégorie.',
              icon: Icons.filter_alt_outlined,
            ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ 2026-12-11 — SECTIONS PAR CLASSE : la classe est l'EN-TÊTE du tableau
  // (plus de colonne « Classe » répétée sur chaque ligne). En dépliant une
  // classe on voit le tableau des demandes de cette classe seule, avec les
  // actions rapides « Déverrouiller (n) » / « Rejeter (n) » limitées à la
  // classe dans son en-tête.
  // ─────────────────────────────────────────────────────────────────────────

  List<Widget> _buildClassSections(List<UnlockRequest> pending) {
    final Map<String, List<UnlockRequest>> byClass = <String, List<UnlockRequest>>{};
    for (final UnlockRequest r in pending) {
      final String key = (r.className != null && r.className!.isNotEmpty)
          ? r.className!
          : 'Sans classe';
      byClass.putIfAbsent(key, () => <UnlockRequest>[]).add(r);
    }
    final List<String> names = byClass.keys.toList()..sort((a, b) => a.compareTo(b));
    return <Widget>[
      for (final String className in names)
        _ClassSection(
          className: className,
          requests: byClass[className]!,
          collapsed: _collapsedClasses.contains(className),
          bulkBusy: _bulkBusy,
          busyRows: _busy,
          onToggle: () => setState(() {
            if (_collapsedClasses.contains(className)) {
              _collapsedClasses.remove(className);
            } else {
              _collapsedClasses.add(className);
            }
          }),
          onApproveAll: () => _approveAll(byClass[className]!),
          onRejectAll: () => _rejectAll(byClass[className]!),
          buildTable: _buildPendingTable,
        ),
    ];
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ 2026-12-10 (ter) — Les bandeaux de groupe « Déverrouillage global »
  // sont SUPPRIMÉS (trop compliqués avec plusieurs demandes, retour
  // direction). Remplacés par la barre d'actions globales _GlobalActionBar
  // (Tout déverrouiller / Tout rejeter) au-dessus du tableau.
  // ─────────────────────────────────────────────────────────────────────────

  // ─────────────────────────────────────────────────────────────────────────
  // Tableau « Demandes en attente » — style Saisie des notes
  // ─────────────────────────────────────────────────────────────────────────

  String _subjectLabel(UnlockRequest r) {
    final String s = (r.subjectName != null && r.subjectName!.isNotEmpty)
        ? r.subjectName!
        : (r.subjectNames ?? '');
    return s.isEmpty ? 'Toutes les matières' : s;
  }

  /// ⭐ 2026-12-10 (ter) — Colonne « Enseignant » : le nom de l'ENSEIGNANT
  /// À QUI LA CLASSE A ÉTÉ AFFECTÉE (assignedTeacherName — backend
  /// teacher_class_assignments) et NON le user connecté / demandeur.
  /// Retombée sur le demandeur si aucune affectation n'est trouvée.
  String _teacherLabel(UnlockRequest r) {
    final String assigned = r.assignedTeacherName ?? '';
    if (assigned.isNotEmpty) return assigned;
    final String n = r.requestedByName ?? '';
    return n.isEmpty ? 'Enseignant' : n;
  }

  Widget _buildPendingTable(List<UnlockRequest> pending) {
    // ⭐ 2026-12-11 — la COLONNE « Classe » est SUPPRIMÉE du tableau : la
    // classe est l'en-tête de section (plus de répétition sur chaque ligne).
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
          2: FixedColumnWidth(_kColTeacher),
          3: FixedColumnWidth(_kColStatus),
          4: FixedColumnWidth(_kColAction),
        },
        children: <TableRow>[
          // En-têtes de colonnes (fond slate-100, uppercase — miroir web)
          TableRow(
            decoration: const BoxDecoration(color: _kSlate100),
            children: <Widget>[
              _headCell('No', _kColNo),
              _headCell('Matière', _kColSubject, bg: _kPurple50, fg: _kPurple700),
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
        _busy.contains(r.id) || _bulkBusy != null;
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
      // ⭐ PINCH-TO-ZOOM local (ZoomableTable) — scroll horizontal à ×1.
      child: ZoomableTable(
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
        ),  // /ZoomableTable
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-11 — SECTION PAR CLASSE : la classe est l'EN-TÊTE du tableau.
// Bandeau de classe (nom + nombre + actions rapides « Déverrouiller (n) » /
// « Rejeter (n) » limitées à la classe) puis, DÉPLIÉ, le tableau des demandes
// de cette classe seule (sans colonne « Classe » répétée).
// ═══════════════════════════════════════════════════════════════════════════
class _ClassSection extends StatelessWidget {
  const _ClassSection({
    required this.className,
    required this.requests,
    required this.collapsed,
    required this.bulkBusy,
    required this.busyRows,
    required this.onToggle,
    required this.onApproveAll,
    required this.onRejectAll,
    required this.buildTable,
  });

  final String className;
  final List<UnlockRequest> requests;
  final bool collapsed;
  final String? bulkBusy; // 'approve' | 'reject' | null
  final Set<String> busyRows;
  final VoidCallback onToggle;
  final VoidCallback onApproveAll;
  final VoidCallback onRejectAll;
  final Widget Function(List<UnlockRequest>) buildTable;

  int get _pendingCount => requests.length;

  @override
  Widget build(BuildContext context) {
    final bool busy = bulkBusy != null ||
        requests.any((UnlockRequest r) => busyRows.contains(r.id));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // ─── En-tête de classe (tap = déplier / replier) ───
          InkWell(
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              color: _kSlate100,
              child: Row(
                children: <Widget>[
                  AnimatedRotation(
                    turns: collapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(
                      Icons.expand_more,
                      size: 18,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.school_outlined,
                      size: 15, color: HelmPalette.navySite),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      className.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: HelmPalette.borderInput),
                    ),
                    child: Text(
                      '$_pendingCount en attente',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Actions rapides limitées à CETTE classe
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _ClassActionChip(
                        label: bulkBusy == 'approve' ? '…' : 'Déverrouiller',
                        icon: Icons.lock_open_outlined,
                        color: HelmPalette.emeraldDeep,
                        loading: bulkBusy == 'approve',
                        disabled: busy,
                        onTap: onApproveAll,
                      ),
                      const SizedBox(width: 5),
                      _ClassActionChip(
                        label: bulkBusy == 'reject' ? '…' : 'Rejeter',
                        icon: Icons.close,
                        color: HelmPalette.crimson500,
                        loading: bulkBusy == 'reject',
                        disabled: busy,
                        onTap: onRejectAll,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // ─── Tableau des demandes de CETTE classe (déplié) ───
          if (!collapsed) buildTable(requests),
        ],
      ),
    );
  }
}

/// Puce d'action rapide d'un en-tête de classe (compact, tap cible).
class _ClassActionChip extends StatelessWidget {
  const _ClassActionChip({
    required this.label,
    required this.icon,
    required this.color,
    required this.loading,
    required this.disabled,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool loading;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color bg = disabled && !loading ? HelmPalette.mist : color;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (loading)
                const SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.8, color: Colors.white),
                )
              else
                Icon(icon,
                    size: 12,
                    color: disabled && !loading
                        ? HelmPalette.graphite500
                        : Colors.white),
              const SizedBox(width: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: disabled && !loading
                      ? HelmPalette.graphite500
                      : Colors.white,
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
// ⭐ 2026-12-10 (ter) — Barre d'actions GLOBALES au-dessus du tableau :
// « Tout déverrouiller » et « Tout rejeter » (retour direction). Le backend
// traite les demandes UNE PAR UNE, DANS L'ORDRE (séquentiel).
// ═══════════════════════════════════════════════════════════════════════════
class _GlobalActionBar extends StatelessWidget {
  const _GlobalActionBar({
    required this.count,
    required this.busy,
    required this.anyRowBusy,
    required this.onApproveAll,
    required this.onRejectAll,
  });

  final int count;
  final String? busy; // 'approve' | 'reject' | null
  final bool anyRowBusy;
  final VoidCallback onApproveAll;
  final VoidCallback onRejectAll;

  @override
  Widget build(BuildContext context) {
    final bool locked = busy != null || anyRowBusy;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderInput),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _GlobalButton(
              label: busy == 'approve'
                  ? 'Déverrouillage séquentiel…'
                  : 'Tout déverrouiller ($count)',
              icon: Icons.lock_open_outlined,
              color: HelmPalette.emeraldDeep,
              loading: busy == 'approve',
              disabled: locked,
              onPressed: onApproveAll,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _GlobalButton(
              label: busy == 'reject'
                  ? 'Rejet séquentiel…'
                  : 'Tout rejeter ($count)',
              icon: Icons.close,
              color: HelmPalette.crimson500,
              loading: busy == 'reject',
              disabled: locked,
              onPressed: onRejectAll,
            ),
          ),
        ],
      ),
    );
  }
}

class _GlobalButton extends StatelessWidget {
  const _GlobalButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.loading,
    required this.disabled,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool loading;
  final bool disabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final Color bg = disabled && !loading ? HelmPalette.mist : color;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: disabled ? null : onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (loading)
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              else
                Icon(icon,
                    size: 14,
                    color: disabled && !loading
                        ? HelmPalette.graphite500
                        : Colors.white),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: disabled && !loading
                        ? HelmPalette.graphite500
                        : Colors.white,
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
              _detailLine('Enseignant (classe affectée)', _teacherLabel(r)),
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

  /// ⭐ FIX 2026-12-10 — la fiche détaillée appelait `_teacherLabel(r)` défini
  ///    uniquement dans la classe de l'onglet (l.476) → compile error
  ///    « The method '_teacherLabel' isn't defined for
  ///    _RequestDetailSheetState » → APK cassé. Copie locale (même logique) :
  ///    nom de l'ENSEIGNANT À QUI LA CLASSE A ÉTÉ AFFECTÉE
  ///    (assignedTeacherName — backend teacher_class_assignments), retombée
  ///    sur le demandeur si aucune affectation n'est trouvée.
  String _teacherLabel(UnlockRequest r) {
    final String assigned = r.assignedTeacherName ?? '';
    if (assigned.isNotEmpty) return assigned;
    final String n = r.requestedByName ?? '';
    return n.isEmpty ? 'Enseignant' : n;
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

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-13 (EXAMS-C) — Chips de filtre de statut (miroir web
// unlock-requests/page.tsx :125 : PENDING / ALL / APPROVED / REJECTED,
// libellés « En attente / Toutes / Approuvées / Rejetées », chip active bleue).
// ═══════════════════════════════════════════════════════════════════════════
class _StatusFilterChips extends StatelessWidget {
  const _StatusFilterChips({required this.current, required this.onSelect});

  final String current;
  final ValueChanged<String> onSelect;

  static const List<(String, String)> _chips = <(String, String)>[
    ('PENDING', 'En attente'),
    ('ALL', 'Toutes'),
    ('APPROVED', 'Approuvées'),
    ('REJECTED', 'Rejetées'),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (BuildContext context, int i) {
          final (String value, String label) = _chips[i];
          final bool active = current == value;
          return Material(
            color: active ? const Color(0xFF2563EB) : Colors.white,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: () => onSelect(value),
              borderRadius: BorderRadius.circular(9),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: active ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      color: active ? Colors.white : const Color(0xFF4B5563),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

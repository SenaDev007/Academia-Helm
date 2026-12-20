import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_pdf_exports.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Transferts & Mobilité » — réplique 1:1 du web
// (StudentTransferContent.tsx + TransferWizard.tsx + FicheTransfertModal.tsx).
//
// Transferts inter-écoles du réseau Academia Helm :
//   • GET  /students/transfers/outgoing        — sortants
//   • GET  /students/transfers/incoming        — entrants
//   • POST /students/transfers                 — initier (wizard)
//   • GET  /students/transfers/search-schools  — écoles destinataires
//   • GET  /students/transfers/destination-classes/:id — catalogue d'accueil
//   • POST /students/transfers/:id/approve | /reject | /confirm-exit | /execute
//   • GET  /students/transfers/:id/dossier?level=FULL — carte de demande
//   • GET  /settings/identity — directeur (fiche de transfert PDF native,
//     miroir FicheTransfertModal.tsx — package:pdf, enregistrée dans
//     Téléchargements publics)
// ═══════════════════════════════════════════════════════════════════════════

class StudentsTransfersTab extends ConsumerStatefulWidget {
  const StudentsTransfersTab({super.key});

  @override
  ConsumerState<StudentsTransfersTab> createState() =>
      _StudentsTransfersTabState();
}

class _StudentsTransfersTabState extends ConsumerState<StudentsTransfersTab> {
  final _TransfersRepository _repo = _TransfersRepository(null);
  final TextEditingController _searchCtrl = TextEditingController();

  // ── Sous-onglets (labels exacts du web) ──
  static const List<({String id, String label, IconData icon})> _subTabs =
      <({String id, String label, IconData icon})>[
    (id: 'OUTGOING', label: 'Sortants', icon: Icons.arrow_forward),
    (id: 'INCOMING', label: 'Entrants', icon: Icons.inbox),
    (id: 'REQUESTS', label: 'Demandes reçues', icon: Icons.schedule),
    (id: 'DOSSIERS', label: 'Dossiers transférés', icon: Icons.description_outlined),
    (id: 'HISTORY', label: 'Historique', icon: Icons.history),
    (id: 'SETTINGS', label: 'Paramètres', icon: Icons.settings_outlined),
  ];

  String _subTab = 'OUTGOING';

  // ── Données ──
  bool _loading = true;
  String? _error;
  String _yearId = '';
  List<_TransferRec> _outgoing = const <_TransferRec>[];
  List<_TransferRec> _incoming = const <_TransferRec>[];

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
      _yearId = year;
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.outgoing(),
        _repo.incoming(),
      ]);
      if (!mounted) return;
      setState(() {
        _outgoing = res[0] as List<_TransferRec>;
        _incoming = res[1] as List<_TransferRec>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _TransfersRepository.messageOf(e);
      });
    }
  }

  // ── Listes filtrées (mêmes règles que le web) ──
  List<_TransferRec> _bySearch(List<_TransferRec> list) {
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list
        .where((_TransferRec t) =>
            t.studentName.toLowerCase().contains(q) ||
            t.matricule.toLowerCase().contains(q) ||
            t.globalStudentId.toLowerCase().contains(q))
        .toList();
  }

  List<_TransferRec> get _outgoingFiltered => _bySearch(_outgoing);
  List<_TransferRec> get _incomingFiltered => _bySearch(_incoming);

  // Demandes reçues = entrants à traiter (SENT_TO_DESTINATION / REQUESTED)
  List<_TransferRec> get _requestsFiltered => _incoming
      .where((_TransferRec t) =>
          t.status == 'SENT_TO_DESTINATION' || t.status == 'REQUESTED')
      .toList();

  // Dossiers transférés = tous les transferts complétés
  List<_TransferRec> get _dossiersFiltered => <_TransferRec>[
        ..._outgoing,
        ..._incoming,
      ].where((_TransferRec t) => t.status == 'COMPLETED').toList();

  // Historique = tous les transferts, triés par updatedAt desc
  List<_TransferRec> get _historyFiltered {
    final List<_TransferRec> list = <_TransferRec>[..._outgoing, ..._incoming]
      ..sort((_TransferRec a, _TransferRec b) =>
          b.updatedAt.compareTo(a.updatedAt));
    return _bySearch(list);
  }

  List<_TransferRec> get _currentList {
    switch (_subTab) {
      case 'OUTGOING':
        return _outgoingFiltered;
      case 'INCOMING':
        return _incomingFiltered;
      case 'REQUESTS':
        return _requestsFiltered;
      case 'DOSSIERS':
        return _dossiersFiltered;
      case 'HISTORY':
        return _historyFiltered;
      default:
        return const <_TransferRec>[];
    }
  }

  bool _isCardIncoming(_TransferRec t) =>
      (_subTab == 'INCOMING' || _subTab == 'REQUESTS') ||
      _incomingIds.contains(t.id);

  Set<String> get _incomingIds => _incoming.map((_TransferRec t) => t.id).toSet();

  // ─────────────────────────────────────────────────────────────────────────
  // Actions — bottom sheets répliquant les modales web (mêmes payloads)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _openAction(_TransferRec t, _TransferAction action) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _TransferActionSheet(
        repo: _repo,
        rec: t,
        action: action,
        yearId: _yearId,
      ),
    );
    if (mounted) _load();
  }

  /// Fiche de transfert PDF NATIVE (miroir FicheTransfertModal.tsx — modèle
  /// Educmaster, A4 paysage) : directeur via GET /settings/identity, données
  /// de la demande de transfert sortante, fichier enregistré dans
  /// Téléchargements publics.
  Future<void> _generateTransferFiche(_TransferRec t) async {
    final String tenantName =
        ref.read(authControllerProvider).tenant?.name ?? '';
    final String yearLabel =
        ref.read(authControllerProvider).tenant?.academicYearName ?? '';
    await ExportService.runWithLoader(
        context, 'Génération de la fiche de transfert…',
        'Enregistré dans Téléchargements.', () async {
      final Map<String, dynamic> identity = await _repo.identity();
      return StudentsPdfExports.shareFicheTransfert(
        students: <TransfertStudentRow>[
          TransfertStudentRow(
            name: t.studentName.isEmpty ? '—' : t.studentName,
            matricule: t.matricule,
            // Classe suivie dans l'ancienne école : non portée par la demande
            // (l'école source complète à la main, comme sur le web).
            classeSuivie: '',
            // Classe souhaitée dans la nouvelle école (catalogue d'accueil).
            classeASuivre: t.requestedClassName,
          ),
        ],
        targetSchool: t.targetSchoolName,
        motif: t.motif,
        schoolName: tenantName,
        directorName: identity['directorName']?.toString() ??
            identity['director_name']?.toString() ??
            '',
        academicYearLabel: yearLabel,
      );
    });
  }

  Future<void> _openDossier(_TransferRec t) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _TransferDossierSheet(repo: _repo, rec: t),
    );
  }

  Future<void> _openWizard() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _TransferWizardSheet(repo: _repo, yearId: _yearId),
    );
    if (mounted) _load();
  }

  Future<void> _openFiche(bool secondary) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _FicheSheet(
        repo: _repo,
        yearId: _yearId,
        secondary: secondary,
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
              child: ShimmerBox(width: double.infinity, height: 96, radius: 14),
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
    final bool showSearch = _subTab != 'SETTINGS';
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Header dégradé bleu-50 → indigo-50 (comme le web) ──
          _HeaderCard(
            onWizard: _openWizard,
            onFichePrimaire: () => _openFiche(false),
            onFicheSecondaire: () => _openFiche(true),
            outgoing: _outgoing.length,
            incoming: _incoming.length,
            pending: _requestsFiltered.length,
            completed: _dossiersFiltered.length,
          ),
          const SizedBox(height: 12),

          // ── Sous-onglets (chips) ──
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _subTabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (BuildContext context, int i) {
                final bool active = _subTabs[i].id == _subTab;
                return Material(
                  color: active ? HelmPalette.navy600 : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    onTap: () => setState(() => _subTab = _subTabs[i].id),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: active ? HelmPalette.navy600 : HelmPalette.borderLight,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(_subTabs[i].icon,
                              size: 13,
                              color: active ? Colors.white : HelmPalette.graphite700),
                          const SizedBox(width: 5),
                          Text(
                            _subTabs[i].label,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                              color: active ? Colors.white : HelmPalette.graphite700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),

          // ── Recherche + rafraîchir (hors Paramètres) ──
          if (showSearch) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: _searchDecoration(
                        'Rechercher par nom, matricule ou ID global...'),
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: _load,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.refresh, size: 14, color: HelmPalette.graphite500),
                          SizedBox(width: 5),
                          Text('Rafraîchir',
                              style: TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.w700, color: HelmPalette.graphite500)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // ── Contenu ──
          if (_subTab == 'SETTINGS')
            const _SettingsPanel()
          else if (_currentList.isEmpty)
            _EmptyState.forTab(_subTab)
          else ...<Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: HelmPalette.mist,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  topRight: Radius.circular(16),
                ),
              ),
              child: Text(
                '${_currentList.length} résultat(s)',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: HelmPalette.graphite500),
              ),
            ),
            ...List<Widget>.generate(_currentList.length, (int i) {
              final _TransferRec t = _currentList[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FadeSlideIn(
                  delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                  child: _TransferCard(
                    rec: t,
                    isIncoming: _isCardIncoming(t),
                    onDossier: () => _openDossier(t),
                    onFichePdf: _isCardIncoming(t) ? null : () => _generateTransferFiche(t),
                    onApprove: () => _openAction(t, _TransferAction.approve),
                    onReject: () => _openAction(t, _TransferAction.reject),
                    onConfirmExit: () => _openAction(t, _TransferAction.confirmExit),
                    onExecute: () => _openAction(t, _TransferAction.execute),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  InputDecoration _searchDecoration(String hint) => InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search, size: 16, color: HelmPalette.graphite500),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Header + stats (réplique du bandeau web bleu-50 → indigo-50)
// ═══════════════════════════════════════════════════════════════════════════
class _HeaderCard extends StatelessWidget {
  const _HeaderCard({
    required this.onWizard,
    required this.onFichePrimaire,
    required this.onFicheSecondaire,
    required this.outgoing,
    required this.incoming,
    required this.pending,
    required this.completed,
  });

  final VoidCallback onWizard;
  final VoidCallback onFichePrimaire;
  final VoidCallback onFicheSecondaire;
  final int outgoing;
  final int incoming;
  final int pending;
  final int completed;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
              ),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(15),
                topRight: Radius.circular(15),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDBEAFE),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.swap_horiz, size: 19, color: HelmPalette.navy600),
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Transferts & Mobilité',
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                          ),
                          SizedBox(height: 1),
                          Text(
                            'Transferts inter-écoles — réseau Academia Helm',
                            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _HeaderAction(
                        label: 'Fiche Primaire',
                        icon: Icons.download,
                        bg: const Color(0xFF059669),
                        onPressed: onFichePrimaire,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: _HeaderAction(
                        label: 'Fiche Secondaire',
                        icon: Icons.download,
                        bg: const Color(0xFF9333EA),
                        onPressed: onFicheSecondaire,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: _HeaderAction(
                        label: 'Initier un transfert',
                        icon: Icons.send,
                        bg: HelmPalette.navy600,
                        onPressed: onWizard,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: <Widget>[
                Expanded(child: _MiniStat('Sortants', outgoing, HelmPalette.navy600, const Color(0xFFEFF6FF))),
                const SizedBox(width: 7),
                Expanded(child: _MiniStat('Entrants', incoming, const Color(0xFF059669), const Color(0xFFECFDF5))),
                const SizedBox(width: 7),
                Expanded(child: _MiniStat('À traiter', pending, const Color(0xFFD97706), const Color(0xFFFFFBEB))),
                const SizedBox(width: 7),
                Expanded(child: _MiniStat('Complétés', completed, const Color(0xFF4F46E5), const Color(0xFFEEF2FF))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderAction extends StatelessWidget {
  const _HeaderAction({
    required this.label,
    required this.icon,
    required this.bg,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color bg;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: Colors.white),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat(this.label, this.value, this.color, this.bg);

  final String label;
  final int value;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                color: color.withValues(alpha: 0.85),
                letterSpacing: 0.3),
          ),
          Text(
            '$value',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w800, color: color, letterSpacing: -0.4),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte de transfert — badges statut exacts du web (STATUS_META)
// ═══════════════════════════════════════════════════════════════════════════
class _TransferCard extends StatelessWidget {
  const _TransferCard({
    required this.rec,
    required this.isIncoming,
    required this.onDossier,
    required this.onFichePdf,
    required this.onApprove,
    required this.onReject,
    required this.onConfirmExit,
    required this.onExecute,
  });

  final _TransferRec rec;
  final bool isIncoming;
  final VoidCallback? onFichePdf;
  final VoidCallback onDossier;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onConfirmExit;
  final VoidCallback onExecute;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg, Color border}) badge = rec.statusBadge;
    final String otherSchool = isIncoming
        ? (rec.sourceSchoolName.isNotEmpty ? rec.sourceSchoolName : 'École source')
        : (rec.targetSchoolName.isNotEmpty ? rec.targetSchoolName : 'École destination');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  rec.initials,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      rec.studentName,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 5,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (rec.globalStudentId.isNotEmpty)
                          Text(
                            rec.globalStudentId,
                            style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: Color(0xFF6366F1)),
                          ),
                        if (rec.matricule.isNotEmpty) ...<Widget>[
                          Text('•', style: TextStyle(color: Colors.grey.shade300, fontSize: 9)),
                          Text(
                            'Mat : ${rec.matricule}',
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: Color(0xFF94A3B8)),
                          ),
                        ],
                        if (rec.requestedLevelName.isNotEmpty || rec.requestedClassName.isNotEmpty) ...<Widget>[
                          Text('•', style: TextStyle(color: Colors.grey.shade300, fontSize: 9)),
                          Text(
                            '${isIncoming ? 'Accueil souhaité : ' : 'Souhaité : '}'
                            '${rec.requestedLevelName.isNotEmpty ? rec.requestedLevelName : '—'}'
                            '${rec.requestedClassName.isNotEmpty ? ' / ${rec.requestedClassName}' : ''}',
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: Color(0xFF4F46E5)),
                          ),
                        ],
                        if (rec.status == 'COMPLETED' && rec.destinationLocalMatricule.isNotEmpty) ...<Widget>[
                          Text('•', style: TextStyle(color: Colors.grey.shade300, fontSize: 9)),
                          Text(
                            'Nouveau mat : ${rec.destinationLocalMatricule}',
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: Color(0xFF059669)),
                          ),
                        ],
                        Text('•', style: TextStyle(color: Colors.grey.shade300, fontSize: 9)),
                        Text(
                          '${isIncoming ? 'De : ' : 'Vers : '}$otherSchool',
                          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: HelmPalette.navy600),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  const Text(
                    'STATUT',
                    style: TextStyle(fontSize: 7.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: badge.bg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: badge.border),
                    ),
                    child: Text(
                      badge.label.toUpperCase(),
                      style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: badge.fg),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              _CardButton(
                label: 'Dossier',
                icon: Icons.visibility_outlined,
                bg: const Color(0xFFF1F5F9),
                fg: HelmPalette.graphite700,
                onPressed: onDossier,
              ),
              // Fiche de transfert PDF native (sortants uniquement — l'école
              // d'origine émet le document, comme FicheTransfertModal web).
              if (!isIncoming && onFichePdf != null)
                _CardButton(
                  label: 'Fiche de transfert PDF',
                  icon: Icons.picture_as_pdf_outlined,
                  bg: const Color(0xFFB91C1C),
                  fg: Colors.white,
                  onPressed: onFichePdf!,
                ),
              // Actions contextuelles selon le statut (comme le web)
              if (isIncoming && rec.status == 'SENT_TO_DESTINATION') ...<Widget>[
                _CardButton(
                  label: 'Approuver',
                  icon: Icons.check,
                  bg: const Color(0xFF059669),
                  fg: Colors.white,
                  onPressed: onApprove,
                ),
                _CardButton(
                  label: 'Rejeter',
                  icon: Icons.close,
                  bg: const Color(0xFFE11D48),
                  fg: Colors.white,
                  onPressed: onReject,
                ),
              ],
              if (isIncoming && rec.status == 'ACCEPTED_BY_DESTINATION')
                _CardChip(
                  label: 'Attente confirmation origine',
                  bg: const Color(0xFFFFFBEB),
                  fg: const Color(0xFFB45309),
                  border: const Color(0xFFFDE68A),
                ),
              if (isIncoming && rec.status == 'APPROVED_BY_SOURCE')
                _CardButton(
                  label: 'Inscrire l\u2019élève',
                  icon: Icons.school_outlined,
                  bg: HelmPalette.navy900,
                  fg: Colors.white,
                  onPressed: onExecute,
                ),
              if (!isIncoming &&
                  rec.status == 'ACCEPTED_BY_DESTINATION' &&
                  !rec.executed)
                _CardButton(
                  label: 'Confirmer sortie',
                  icon: Icons.exit_to_app,
                  bg: const Color(0xFFD97706),
                  fg: Colors.white,
                  onPressed: onConfirmExit,
                ),
              if (!isIncoming && rec.status == 'APPROVED_BY_SOURCE' && !rec.executed)
                _CardChip(
                  label: 'Attente inscription destination',
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                  border: const Color(0xFFBFDBFE),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({
    required this.label,
    required this.icon,
    required this.bg,
    required this.fg,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color bg;
  final Color fg;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 5),
              Text(
                label.toUpperCase(),
                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardChip extends StatelessWidget {
  const _CardChip({
    required this.label,
    required this.bg,
    required this.fg,
    required this.border,
  });

  final String label;
  final Color bg;
  final Color fg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: border),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: fg),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// État vide (messages exacts du web)
// ═══════════════════════════════════════════════════════════════════════════
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message, required this.icon});

  final String message;
  final IconData icon;

  static _EmptyState forTab(String tab) {
    switch (tab) {
      case 'OUTGOING':
        return const _EmptyState(message: 'Aucun transfert sortant', icon: Icons.arrow_forward);
      case 'INCOMING':
        return const _EmptyState(message: 'Aucun transfert entrant', icon: Icons.inbox);
      case 'REQUESTS':
        return const _EmptyState(message: 'Aucune demande en attente', icon: Icons.schedule);
      case 'DOSSIERS':
        return const _EmptyState(message: 'Aucun dossier transféré', icon: Icons.description_outlined);
      default:
        return const _EmptyState(message: 'Aucun transfert dans l\u2019historique', icon: Icons.history);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(color: Color(0xFFF8FAFC), shape: BoxShape.circle),
            child: Icon(icon, size: 24, color: const Color(0xFFCBD5E1)),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF94A3B8)),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Sous-onglet Paramètres — réplique de TransferSettingsPanel (statique)
// ═══════════════════════════════════════════════════════════════════════════
class _SettingsPanel extends StatefulWidget {
  const _SettingsPanel();

  @override
  State<_SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<_SettingsPanel> {
  // Le web utilise des checkboxes defaultChecked sans persistance.
  final List<bool> _policies = <bool>[true, true, true];

  static const List<({String rule, bool offline})> _offlineRules =
      <({String rule, bool offline})>[
    (rule: 'Préparation brouillon (DRAFT)', offline: true),
    (rule: 'Sélection des documents à transférer', offline: true),
    (rule: 'Prévisualisation du certificat', offline: true),
    (rule: 'Envoi officiel de la demande', offline: false),
    (rule: 'Notification école destination', offline: false),
    (rule: 'Acceptation / Rejet du transfert', offline: false),
    (rule: 'Création inscription école destination', offline: false),
    (rule: 'Attribution définitive du matricule local', offline: false),
    (rule: 'Synchronisation dossier complet', offline: false),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
            ),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: const Row(
            children: <Widget>[
              Icon(Icons.settings_outlined, size: 17, color: HelmPalette.graphite700),
              SizedBox(width: 8),
              Text(
                'Paramètres de mobilité scolaire',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
              ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(
              left: BorderSide(color: HelmPalette.borderLight),
              right: BorderSide(color: HelmPalette.borderLight),
              bottom: BorderSide(color: HelmPalette.borderLight),
            ),
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'POLITIQUES DE TRANSFERT',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              _PolicyCheck(
                value: _policies[0],
                title: 'Exiger le consentement parental avant exécution',
                subtitle: 'Le parent doit confirmer le transfert avant qu\u2019il soit finalisé.',
                onChanged: (bool v) => setState(() => _policies[0] = v),
              ),
              _PolicyCheck(
                value: _policies[1],
                title: 'Bloquer les transferts sortants pour impayés',
                subtitle: 'Empêche les transferts si l\u2019élève a des arriérés non réglés.',
                onChanged: (bool v) => setState(() => _policies[1] = v),
              ),
              _PolicyCheck(
                value: _policies[2],
                title: 'Notifier le parent à chaque changement de statut',
                subtitle: 'Email/SMS automatique au parent lors de chaque étape du transfert.',
                onChanged: (bool v) => setState(() => _policies[2] = v),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: HelmPalette.mist,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Row(
                      children: <Widget>[
                        Icon(Icons.refresh, size: 14, color: HelmPalette.navy600),
                        SizedBox(width: 6),
                        Text(
                          'RÈGLES OFFLINE-FIRST',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.graphite900),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ..._offlineRules.map((({String rule, bool offline}) item) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  item.rule,
                                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite700),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: item.offline ? const Color(0xFFDBEAFE) : const Color(0xFFD1FAE5),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  item.offline ? 'HORS LIGNE OK' : 'CONNEXION REQUISE',
                                  style: TextStyle(
                                      fontSize: 8,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.4,
                                      color: item.offline ? HelmPalette.navy700 : const Color(0xFF047857)),
                                ),
                              ),
                            ],
                          ),
                        )),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFC7D2FE)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'DOUBLE IDENTIFICATION — RÈGLE SYSTÈME',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF312E81)),
                    ),
                    const SizedBox(height: 8),
                    ...const <String>[
                      '• global_student_id : identité permanente dans tout Academia Helm (ex. AH-STU-2026-000000123)',
                      '• local_student_matricule : identifiant administratif attribué par chaque école selon ses standards',
                      '• Un transfert conserve toujours le global_student_id',
                      '• L\u2019école destination attribue son propre local_student_matricule',
                      '• Academia Federis utilise le global_student_id pour éviter les doublons candidats aux examens',
                    ].map((String line) => Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Text(
                            line,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, height: 1.4, color: Color(0xFF4338CA)),
                          ),
                        )),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: const Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 11, height: 1.45, color: Color(0xFF92400E)),
                    children: <InlineSpan>[
                      TextSpan(text: 'Distinction importante : ', style: TextStyle(fontWeight: FontWeight.w800)),
                      TextSpan(
                        text: 'Cet onglet gère les transferts inter-écoles (vers une autre école du réseau '
                            'Academia Helm). Pour les sorties internes (abandons, archivage, réintégrations), '
                            'utilisez l\u2019onglet ',
                      ),
                      TextSpan(text: '« Sorties & Abandons »', style: TextStyle(fontWeight: FontWeight.w800)),
                      TextSpan(text: '.'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PolicyCheck extends StatelessWidget {
  const _PolicyCheck({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.onChanged,
  });

  final bool value;
  final String title;
  final String subtitle;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 20,
            height: 20,
            child: Checkbox(
              value: value,
              activeColor: HelmPalette.navy600,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: (bool? v) => onChanged(v == true),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet d'action — Approuver / Rejeter / Confirmer sortie / Inscrire
// (mêmes textes et payloads que les modales web)
// ═══════════════════════════════════════════════════════════════════════════
enum _TransferAction { approve, reject, confirmExit, execute }

class _TransferActionSheet extends StatefulWidget {
  const _TransferActionSheet({
    required this.repo,
    required this.rec,
    required this.action,
    required this.yearId,
  });

  final _TransfersRepository repo;
  final _TransferRec rec;
  final _TransferAction action;
  final String yearId;

  @override
  State<_TransferActionSheet> createState() => _TransferActionSheetState();
}

class _TransferActionSheetState extends State<_TransferActionSheet> {
  final TextEditingController _reasonCtrl = TextEditingController();
  List<_PhysClassOption> _classes = const <_PhysClassOption>[];
  bool _loadingClasses = false;
  String _physicalClassId = '';
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    if (widget.action == _TransferAction.execute) {
      _loadClasses();
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadClasses() async {
    setState(() => _loadingClasses = true);
    final List<_PhysClassOption> list = await widget.repo.myClasses(widget.yearId);
    if (!mounted) return;
    // Sections de la classe officielle demandée en priorité (comme le web).
    final List<_PhysClassOption> sorted = List<_PhysClassOption>.from(list);
    final String req = widget.rec.requestedClassId;
    if (req.isNotEmpty) {
      sorted.sort((_PhysClassOption a, _PhysClassOption b) {
        final bool am = a.officialClassId == req;
        final bool bm = b.officialClassId == req;
        if (am != bm) return am ? -1 : 1;
        return 0;
      });
    }
    setState(() {
      _classes = sorted;
      _loadingClasses = false;
    });
  }

  String get _title {
    switch (widget.action) {
      case _TransferAction.approve:
        return 'Approuver le transfert';
      case _TransferAction.reject:
        return 'Rejeter le transfert';
      case _TransferAction.confirmExit:
        return 'Confirmer la sortie';
      case _TransferAction.execute:
        return 'Inscrire l\u2019élève';
    }
  }

  Future<void> _submit() async {
    if (widget.action == _TransferAction.reject && _reasonCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Motif requis — veuillez indiquer un motif de rejet.'),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    setState(() => _processing = true);
    ({bool ok, String error}) r;
    switch (widget.action) {
      case _TransferAction.approve:
        r = await widget.repo.approve(widget.rec.id);
        break;
      case _TransferAction.reject:
        r = await widget.repo.reject(widget.rec.id, _reasonCtrl.text.trim());
        break;
      case _TransferAction.confirmExit:
        r = await widget.repo.confirmExit(widget.rec.id);
        break;
      case _TransferAction.execute:
        r = await widget.repo.execute(widget.rec.id, _physicalClassId.isEmpty ? null : _physicalClassId);
        break;
    }
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(
      content: Text(r.ok ? _successMessage : 'Échec de l\u2019action : ${r.error}'),
      backgroundColor: r.ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
  }

  String get _successMessage {
    switch (widget.action) {
      case _TransferAction.approve:
        return 'Transfert approuvé — l\u2019élève peut maintenant être inscrit.';
      case _TransferAction.reject:
        return 'Transfert rejeté — l\u2019école source a été notifiée.';
      case _TransferAction.confirmExit:
        return 'Sortie confirmée — l\u2019élève est officiellement sorti de votre établissement.';
      case _TransferAction.execute:
        return _physicalClassId.isNotEmpty
            ? 'Élève inscrit dans votre établissement et affecté à la classe choisie. Un matricule local vient d\u2019être généré automatiquement, et son compte financier a été initialisé selon votre grille tarifaire.'
            : 'Élève inscrit dans votre établissement (matricule local généré, compte financier initialisé). S\u2019il n\u2019a pas été affecté automatiquement à une classe physique, retrouvez-le dans l\u2019onglet « Affectations & Mouvements ».';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        child: Padding(
          // ⭐ P2 — viewInsets : garde les champs/boutons visibles au-dessus du
          //    clavier virtuel.
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: HelmPalette.borderLight,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: HelmPalette.mist,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.all(Radius.circular(10)),
                      ),
                      child: Text(
                        widget.rec.initials,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            widget.rec.studentName,
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                          ),
                          Text(
                            (widget.action == _TransferAction.approve ||
                                    widget.action == _TransferAction.execute)
                                ? 'De : ${widget.rec.sourceSchoolName.isEmpty ? '—' : widget.rec.sourceSchoolName}'
                                : 'Vers : ${widget.rec.targetSchoolName.isEmpty ? '—' : widget.rec.targetSchoolName}',
                            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // ── Rejet : champ motif ──
              if (widget.action == _TransferAction.reject) ...<Widget>[
                Text(
                  'MOTIF DU REJET',
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                TextField(
                  controller: _reasonCtrl,
                  maxLines: 3,
                  decoration: _fieldDecoration('Ex : Dossier incomplet, niveau non disponible...'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],

              // ── Approbation : texte explicatif ──
              if (widget.action == _TransferAction.approve)
                const Text(
                  'En approuvant ce transfert, vous confirmez que l\u2019élève peut être inscrit dans votre établissement. '
                  'Vous pourrez ensuite finaliser l\u2019inscription.',
                  style: TextStyle(fontSize: 11.5, height: 1.45, color: HelmPalette.graphite700),
                ),

              // ── Confirmation de sortie : texte explicatif ──
              if (widget.action == _TransferAction.confirmExit)
                const Text(
                  'Cette action confirme officiellement la sortie de l\u2019élève de votre établissement. '
                  'Le dossier sera transféré définitivement vers l\u2019école destination. L\u2019élève sera marqué '
                  'comme « transféré » et archivé dans votre établissement — il ne sera plus compté parmi vos effectifs actifs.',
                  style: TextStyle(fontSize: 11.5, height: 1.45, color: HelmPalette.graphite700),
                ),

              // ── Exécution : accueil souhaité + classe physique ──
              if (widget.action == _TransferAction.execute) ...<Widget>[
                if (widget.rec.requestedLevelName.isNotEmpty || widget.rec.requestedClassName.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: const Color(0xFFDBEAFE)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'ACCUEIL SOUHAITÉ (DÉFINI PAR L\u2019ÉCOLE D\u2019ORIGINE)',
                          style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.navy700),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${widget.rec.requestedLevelName.isEmpty ? '—' : widget.rec.requestedLevelName}'
                          '${widget.rec.requestedClassName.isNotEmpty ? ' — classe ${widget.rec.requestedClassName}' : ''}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                        ),
                      ],
                    ),
                  ),
                Text(
                  'CLASSE PHYSIQUE (SECTION) — VOTRE ÉTABLISSEMENT',
                  style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                if (_loadingClasses)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Text('Chargement de vos classes…', style: TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
                      ],
                    ),
                  )
                else if (_classes.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: HelmPalette.mist,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: const Text(
                      'Aucune classe physique configurée dans votre établissement. L\u2019inscription se fera sans '
                      'classe — l\u2019élève sera affecté plus tard via « Affectations & Mouvements ».',
                      style: TextStyle(fontSize: 11, height: 1.4, color: HelmPalette.graphite500),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _physicalClassId.isEmpty ? null : _physicalClassId,
                        isExpanded: true,
                        icon: const Icon(Icons.keyboard_arrow_down, size: 18, color: HelmPalette.graphite500),
                        hint: const Text('— Passer cette étape (affecter plus tard) —',
                            style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
                        dropdownColor: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        items: <DropdownMenuItem<String>>[
                          const DropdownMenuItem<String>(
                            value: '',
                            child: Text('— Passer cette étape (affecter plus tard) —',
                                style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
                          ),
                          ..._classes.map((_PhysClassOption c) => DropdownMenuItem<String>(
                                value: c.id,
                                child: Text(
                                  c.displayLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
                                ),
                              )),
                        ],
                        onChanged: (String? v) => setState(() => _physicalClassId = v ?? ''),
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                const Text(
                  'Si vous passez cette étape : le système affecte automatiquement la classe physique si une seule '
                  'section correspond à la classe officielle demandée ; sinon l\u2019élève restera à affecter dans '
                  'l\u2019onglet « Affectations & Mouvements », exactement comme le processus d\u2019inscription.',
                  style: TextStyle(fontSize: 9.5, height: 1.4, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'À la confirmation :',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
                      ),
                      const SizedBox(height: 4),
                      ...const <String>[
                        '• L\u2019élève est intégré à votre base de données avec son dossier complet',
                        '• Un matricule local de votre établissement est généré automatiquement',
                        '• Son matricule global Academia Helm est conservé',
                        '• Son compte financier est initialisé selon votre grille tarifaire',
                        '• L\u2019école d\u2019origine est notifiée ; l\u2019élève y est archivé comme « transféré »',
                      ].map((String line) => Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(
                              line,
                              style: const TextStyle(fontSize: 10.5, height: 1.4, color: Color(0xFF047857)),
                            ),
                          )),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 18),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _processing ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: HelmPalette.graphite700,
                        side: BorderSide(color: HelmPalette.borderLight),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Annuler', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientButton(
                      label: _actionLabel,
                      loading: _processing,
                      gradient: widget.action == _TransferAction.reject
                          ? const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: <Color>[Color(0xFFE11D48), Color(0xFFBE123C)],
                            )
                          : null,
                      onPressed: _submit,
                      height: 46,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  String get _actionLabel {
    switch (widget.action) {
      case _TransferAction.approve:
        return 'Approuver';
      case _TransferAction.reject:
        return 'Rejeter';
      case _TransferAction.confirmExit:
        return 'Confirmer';
      case _TransferAction.execute:
        return 'Inscrire';
    }
  }

  InputDecoration _fieldDecoration(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet « Dossier de transfert » (GET /students/transfers/:id/dossier)
// ═══════════════════════════════════════════════════════════════════════════
class _TransferDossierSheet extends StatefulWidget {
  const _TransferDossierSheet({required this.repo, required this.rec});

  final _TransfersRepository repo;
  final _TransferRec rec;

  @override
  State<_TransferDossierSheet> createState() => _TransferDossierSheetState();
}

class _TransferDossierSheetState extends State<_TransferDossierSheet> {
  bool _loading = true;
  String? _error;
  List<_DossierDoc> _documents = const <_DossierDoc>[];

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
    final List<_DossierDoc>? docs = await widget.repo.dossierDocuments(widget.rec.id);
    if (!mounted) return;
    if (docs == null) {
      setState(() {
        _loading = false;
        _error = 'Impossible de charger le dossier.';
      });
      return;
    }
    setState(() {
      _documents = docs;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final _TransferRec t = widget.rec;
    final ({String label, Color bg, Color fg, Color border}) badge = t.statusBadge;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        child: SizedBox(
          // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
          //    le clavier virtuel s'ouvre (les champs restent accessibles).
          height: MediaQuery.of(context).size.height * 0.78 -
              MediaQuery.of(context).viewInsets.bottom,
          child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.description_outlined, size: 18, color: HelmPalette.navy600),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Dossier de transfert',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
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
                child: _loading
                    ? ListView(
                        padding: const EdgeInsets.all(20),
                        children: <Widget>[
                          for (int i = 0; i < 4; i++)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: ShimmerBox(width: double.infinity, height: 56, radius: 12),
                            ),
                        ],
                      )
                    : _error != null
                        ? ListView(
                            padding: const EdgeInsets.all(20),
                            children: <Widget>[
                              ErrorPanel(message: _error!, onRetry: _load),
                            ],
                          )
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(child: _DossierField('Élève', t.studentName)),
                                  const SizedBox(width: 10),
                                  Expanded(child: _DossierField('Matricule', t.matricule.isEmpty ? '—' : t.matricule)),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: _DossierField(
                                      'ID Global',
                                      t.globalStudentId.isEmpty ? '—' : t.globalStudentId,
                                      mono: true,
                                      color: const Color(0xFF4F46E5),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: <Widget>[
                                        const Text(
                                          'STATUT',
                                          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF94A3B8)),
                                        ),
                                        const SizedBox(height: 3),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: badge.bg,
                                            borderRadius: BorderRadius.circular(20),
                                            border: Border.all(color: badge.border),
                                          ),
                                          child: Text(
                                            badge.label,
                                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: badge.fg),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: <Widget>[
                                  Expanded(child: _DossierField('École source', t.sourceSchoolName.isEmpty ? '—' : t.sourceSchoolName)),
                                  const SizedBox(width: 10),
                                  Expanded(child: _DossierField('École destination', t.targetSchoolName.isEmpty ? '—' : t.targetSchoolName)),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: <Widget>[
                                  Expanded(child: _DossierField('Date demande', _fmtDate(t.createdAt))),
                                  const SizedBox(width: 10),
                                  Expanded(child: _DossierField('Date exécution', t.executed ? _fmtDate(t.executedAt) : '—')),
                                ],
                              ),
                              if (t.motif.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 12),
                                _DossierBlock('MOTIF', t.motif),
                              ],
                              if (t.message.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 12),
                                _DossierBlock('MESSAGE', t.message),
                              ],
                              if (_documents.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 12),
                                const Text(
                                  'DOCUMENTS TRANSFÉRÉS',
                                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF94A3B8)),
                                ),
                                const SizedBox(height: 6),
                                ...List<Widget>.generate(_documents.length, (int i) {
                                  final _DossierDoc d = _documents[i];
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.all(9),
                                    decoration: BoxDecoration(
                                      color: HelmPalette.mist,
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        const Icon(Icons.description_outlined, size: 14, color: HelmPalette.graphite500),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            d.name,
                                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite700),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                              if (_documents.isEmpty && t.motif.isEmpty && t.message.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 24),
                                  child: Text(
                                    'Aucune donnée disponible',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                  ),
                                ),
                            ],
                          ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _DossierField extends StatelessWidget {
  const _DossierField(this.label, this.value, {this.mono = false, this.color});

  final String label;
  final String value;
  final bool mono;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color ?? HelmPalette.graphite900,
            fontFamily: mono ? 'monospace' : null,
          ),
        ),
      ],
    );
  }
}

class _DossierBlock extends StatelessWidget {
  const _DossierBlock(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 5),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: HelmPalette.mist,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            value,
            style: const TextStyle(fontSize: 11.5, height: 1.45, color: HelmPalette.graphite700),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet « Initier un transfert » — réplique du TransferWizard (5 étapes)
// POST /students/transfers {studentId, targetSchoolId, academicYearId, motif?,
//                            message?, requestedLevelId?, requestedClassId?}
// ═══════════════════════════════════════════════════════════════════════════
class _TransferWizardSheet extends StatefulWidget {
  const _TransferWizardSheet({required this.repo, required this.yearId});

  final _TransfersRepository repo;
  final String yearId;

  @override
  State<_TransferWizardSheet> createState() => _TransferWizardSheetState();
}

class _TransferWizardSheetState extends State<_TransferWizardSheet> {
  static const List<String> _stepLabels = <String>['Élève', 'École', 'Classe souhaitée', 'Motif', 'Confirmation'];

  _StudentPick? _student;
  _SchoolItem? _school;
  final TextEditingController _motifCtrl = TextEditingController();
  final TextEditingController _messageCtrl = TextEditingController();
  String _requestedLevelId = '';
  String _requestedClassId = '';
  _DestCatalog? _catalog;
  bool _loadingCatalog = false;
  bool _submitting = false;

  @override
  void dispose() {
    _motifCtrl.dispose();
    _messageCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog(_SchoolItem school) async {
    setState(() {
      _loadingCatalog = true;
      _catalog = null;
      _requestedLevelId = '';
      _requestedClassId = '';
    });
    final _DestCatalog? cat = await widget.repo.destinationCatalog(school.id);
    if (!mounted) return;
    setState(() {
      _catalog = cat;
      _loadingCatalog = false;
    });
  }

  List<_DestClass> get _classesForLevel {
    final _DestCatalog? cat = _catalog;
    if (cat == null || _requestedLevelId.isEmpty) return const <_DestClass>[];
    return cat.classes.where((_DestClass c) => c.levelId == _requestedLevelId).toList();
  }

  bool get _step3Valid {
    final _DestCatalog? cat = _catalog;
    if (cat == null) return false;
    if (cat.levels.isEmpty) return true;
    if (_requestedLevelId.isEmpty) return false;
    return _classesForLevel.isEmpty ? true : _requestedClassId.isNotEmpty;
  }

  bool get _canSubmit =>
      _student != null && _school != null && _step3Valid && !_submitting;

  Future<void> _submit() async {
    final _StudentPick? s = _student;
    final _SchoolItem? sch = _school;
    if (s == null || sch == null) return;
    setState(() => _submitting = true);
    final ({bool ok, String error}) r = await widget.repo.createTransfer(
      studentId: s.id,
      targetSchoolId: sch.id,
      academicYearId: widget.yearId,
      motif: _motifCtrl.text.trim(),
      message: _messageCtrl.text.trim(),
      requestedLevelId: _requestedLevelId,
      requestedClassId: _requestedClassId,
    );
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(
      content: Text(r.ok
          ? 'Demande de transfert envoyée — ${s.displayName} → ${sch.name}. L\u2019école destination a été notifiée.'
          : 'Échec de la demande de transfert : ${r.error}'),
      backgroundColor: r.ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
  }

  @override
  Widget build(BuildContext context) {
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
          // ⭐ P2 — viewInsets : la hauteur fixe du sheet est réduite du
          //    clavier virtuel pour garder le bouton d'action accessible.
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.88 -
                MediaQuery.of(context).viewInsets.bottom,
            child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Initier un transfert inter-écoles',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Élève → École → Classe souhaitée → Motif → Confirmation',
                            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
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
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  children: <Widget>[
                    _WizardSection(n: 1, label: _stepLabels[0], child: _StudentPicker(repo: widget.repo, yearId: widget.yearId, onSelected: (_StudentPick? s) => setState(() => _student = s), selected: _student)),
                    const SizedBox(height: 14),
                    _WizardSection(n: 2, label: _stepLabels[1], child: _SchoolPicker(repo: widget.repo, onSelected: (_SchoolItem? s) {
                      setState(() => _school = s);
                      if (s != null) _loadCatalog(s);
                    }, selected: _school)),
                    const SizedBox(height: 14),
                    _WizardSection(n: 3, label: _stepLabels[2], child: _buildStep3()),
                    const SizedBox(height: 14),
                    _WizardSection(n: 4, label: _stepLabels[3], child: _buildStep4()),
                    const SizedBox(height: 14),
                    _WizardSection(n: 5, label: _stepLabels[4], child: _buildStep5()),
                    const SizedBox(height: 16),
                    GradientButton(
                      label: 'Envoyer la demande de transfert',
                      icon: Icons.send,
                      loading: _submitting,
                      onPressed: _canSubmit ? _submit : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildStep3() {
    if (_school == null) {
      return const _WizardHint('Sélectionnez d\u2019abord une école destination à l\u2019étape 2.');
    }
    if (_loadingCatalog) {
      return const Row(
        children: <Widget>[
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 8),
          Text('Chargement du catalogue de l\u2019école destination…',
              style: TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
        ],
      );
    }
    final _DestCatalog? cat = _catalog;
    if (cat == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFDE68A)),
        ),
        child: const Text(
          'Catalogue indisponible — impossible de récupérer les niveaux et classes de l\u2019école destination. '
          'Vous pouvez continuer — l\u2019école destination définira la classe à la validation.',
          style: TextStyle(fontSize: 11, height: 1.4, color: Color(0xFF92400E)),
        ),
      );
    }
    if (cat.levels.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFBFDBFE)),
        ),
        child: Text(
          'Aucun niveau configuré — ${cat.schoolName} n\u2019a pas encore configuré ses niveaux scolaires. '
          'La classe sera définie lors de la validation du transfert par l\u2019école d\u2019accueil.',
          style: const TextStyle(fontSize: 11, height: 1.4, color: HelmPalette.navy800),
        ),
      );
    }
    final List<_DestClass> classes = _classesForLevel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _Dropdown(
          label: 'Niveau souhaité dans l\u2019école d\u2019accueil *',
          value: _requestedLevelId,
          hint: '— Choisir un niveau —',
          items: cat.levels
              .map((_DestLevel l) => (value: l.id, label: l.displayLabel))
              .toList(),
          onChanged: (String v) => setState(() {
            _requestedLevelId = v;
            _requestedClassId = '';
          }),
        ),
        if (_requestedLevelId.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          if (classes.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: HelmPalette.mist,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Text(
                'Aucune classe officielle configurée pour ce niveau à ${cat.schoolName} — l\u2019école d\u2019accueil affectera une classe à la validation.',
                style: const TextStyle(fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
              ),
            )
          else
            _Dropdown(
              label: 'Classe souhaitée *',
              value: _requestedClassId,
              hint: '— Choisir une classe —',
              items: classes
                  .map((_DestClass c) => (
                        value: c.id,
                        label: c.capacity > 0 ? '${c.name} (capacité ${c.capacity})' : c.name,
                      ))
                  .toList(),
              onChanged: (String v) => setState(() => _requestedClassId = v),
            ),
          const SizedBox(height: 6),
          Text(
            'Classes officielles de ${cat.schoolName} — année ${cat.academicYearName.isEmpty ? 'en cours' : cat.academicYearName}. '
            'La classe physique (section) sera définie par l\u2019école d\u2019accueil à la validation.',
            style: const TextStyle(fontSize: 9.5, height: 1.4, color: Color(0xFF94A3B8)),
          ),
        ],
      ],
    );
  }

  Widget _buildStep4() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextField(
          controller: _motifCtrl,
          decoration: _wizardField('Motif du transfert', 'Ex : Déménagement, changement de spécialité...'),
          style: const TextStyle(fontSize: 12.5),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _messageCtrl,
          maxLines: 4,
          decoration: _wizardField('Message à l\u2019école destination (optionnel)', 'Informations complémentaires...'),
          style: const TextStyle(fontSize: 12.5),
        ),
      ],
    );
  }

  Widget _buildStep5() {
    final _StudentPick? s = _student;
    final _SchoolItem? sch = _school;
    final String levelName = _catalog?.levels
            .where((_DestLevel l) => l.id == _requestedLevelId)
            .map((_DestLevel l) => l.displayLabel)
            .firstOrNull ??
        '';
    final String className = _catalog?.classes
            .where((_DestClass c) => c.id == _requestedClassId)
            .map((_DestClass c) => c.name)
            .firstOrNull ??
        '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Récapitulatif du dossier de transfert',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.navy800),
          ),
          const SizedBox(height: 6),
          _RecapRow('Élève', s?.displayName ?? '—'),
          _RecapRow('École destination', sch?.name ?? '—'),
          _RecapRow('Niveau souhaité', levelName.isEmpty ? '—' : levelName),
          _RecapRow('Classe souhaitée', className.isEmpty ? '—' : className),
          _RecapRow('Motif', _motifCtrl.text.trim().isEmpty ? '—' : _motifCtrl.text.trim()),
        ],
      ),
    );
  }

  InputDecoration _wizardField(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: HelmPalette.graphite500),
        hintStyle: const TextStyle(fontSize: 11, color: HelmPalette.borderInput),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

class _WizardSection extends StatelessWidget {
  const _WizardSection({required this.n, required this.label, required this.child});

  final int n;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: HelmPalette.navy600,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$n',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Étape $n — $label',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.graphite700),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _WizardHint extends StatelessWidget {
  const _WizardHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
    );
  }
}

class _RecapRow extends StatelessWidget {
  const _RecapRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF3B82F6)),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite900),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Sélecteurs du wizard (élèves actifs + écoles destinataires) ──
class _StudentPicker extends StatefulWidget {
  const _StudentPicker({
    required this.repo,
    required this.yearId,
    required this.selected,
    required this.onSelected,
  });

  final _TransfersRepository repo;
  final String yearId;
  final _StudentPick? selected;
  final ValueChanged<_StudentPick?> onSelected;

  @override
  State<_StudentPicker> createState() => _StudentPickerState();
}

class _StudentPickerState extends State<_StudentPicker> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<_StudentPick> _items = const <_StudentPick>[];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _loading = true);
    final List<_StudentPick> list =
        await widget.repo.activeStudents(widget.yearId, _searchCtrl.text.trim());
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        TextField(
          controller: _searchCtrl,
          decoration: InputDecoration(
            hintText: 'Rechercher par nom...',
            hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
            prefixIcon: const Icon(Icons.search, size: 15, color: HelmPalette.graphite500),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.navy700),
            ),
          ),
          style: const TextStyle(fontSize: 12.5),
          onSubmitted: (_) => _search(),
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('Aucun élève actif trouvé',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8))),
          )
        else
          ..._items.take(30).map((_StudentPick s) {
            final bool selected = widget.selected?.id == s.id;
            return InkWell(
              onTap: () => widget.onSelected(selected ? null : s),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                decoration: BoxDecoration(
                  color: selected ? const Color(0xFFEFF6FF) : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selected ? const Color(0xFF93C5FD) : HelmPalette.borderLight,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: Color(0xFFF1F5F9),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        s.initials,
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: HelmPalette.graphite500),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            s.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                          ),
                          Text(
                            s.matricule.isEmpty ? (s.globalStudentId.isEmpty ? '—' : s.globalStudentId) : s.matricule,
                            style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                    ),
                    if (s.levelName.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: HelmPalette.mist,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          s.levelName,
                          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: HelmPalette.graphite500),
                        ),
                      ),
                    if (selected) ...<Widget>[
                      const SizedBox(width: 6),
                      const Icon(Icons.check_circle, size: 16, color: HelmPalette.navy600),
                    ],
                  ],
                ),
              ),
            );
          }),
        if (_items.length > 30)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${_items.length} élèves actifs — affinez la recherche pour filtrer la liste.',
              style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
            ),
          ),
      ],
    );
  }
}

class _SchoolPicker extends StatefulWidget {
  const _SchoolPicker({
    required this.repo,
    required this.selected,
    required this.onSelected,
  });

  final _TransfersRepository repo;
  final _SchoolItem? selected;
  final ValueChanged<_SchoolItem?> onSelected;

  @override
  State<_SchoolPicker> createState() => _SchoolPickerState();
}

class _SchoolPickerState extends State<_SchoolPicker> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<_SchoolItem> _items = const <_SchoolItem>[];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _loading = true);
    final List<_SchoolItem> list = await widget.repo.searchSchools(_searchCtrl.text.trim());
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        TextField(
          controller: _searchCtrl,
          decoration: InputDecoration(
            hintText: 'Rechercher une école du réseau...',
            hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
            prefixIcon: const Icon(Icons.search, size: 15, color: HelmPalette.graphite500),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.navy700),
            ),
          ),
          style: const TextStyle(fontSize: 12.5),
          onSubmitted: (_) => _search(),
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('Aucune école trouvée',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8))),
          )
        else
          ..._items.take(30).map((_SchoolItem s) {
            final bool selected = widget.selected?.id == s.id;
            return InkWell(
              onTap: () => widget.onSelected(selected ? null : s),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                decoration: BoxDecoration(
                  color: selected ? const Color(0xFFEFF6FF) : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selected ? const Color(0xFF93C5FD) : HelmPalette.borderLight,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(color: Color(0xFFDBEAFE), borderRadius: BorderRadius.all(Radius.circular(8))),
                      child: const Icon(Icons.location_city, size: 14, color: HelmPalette.navy900),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            s.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
                          ),
                          if (s.city.isNotEmpty)
                            Text(
                              s.city,
                              style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8)),
                            ),
                        ],
                      ),
                    ),
                    if (selected) const Icon(Icons.check_circle, size: 16, color: HelmPalette.navy600),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet « Fiche de transfert » (FicheTransfertModal web) :
// mêmes données (élèves actifs filtrés par niveau + identité école),
// même formulaire (classe suivie / classe à suivre / motif / école d'accueil).
// Le PDF officiel est généré côté web (jsPDF client) — ici aperçu + copie.
// ═══════════════════════════════════════════════════════════════════════════
class _FicheSheet extends StatefulWidget {
  const _FicheSheet({
    required this.repo,
    required this.yearId,
    required this.secondary,
  });

  final _TransfersRepository repo;
  final String yearId;
  final bool secondary;

  @override
  State<_FicheSheet> createState() => _FicheSheetState();
}

class _FicheSheetState extends State<_FicheSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _motifCtrl = TextEditingController();
  final TextEditingController _schoolCtrl = TextEditingController();

  List<_FicheStudent> _results = const <_FicheStudent>[];
  final List<_FicheStudent> _selected = <_FicheStudent>[];
  bool _searching = false;
  _SchoolIdentity? _identity;
  String? _preview;
  bool _buildingPreview = false;

  @override
  void initState() {
    super.initState();
    _loadIdentity();
    _search();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _motifCtrl.dispose();
    _schoolCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadIdentity() async {
    final _SchoolIdentity? id = await widget.repo.schoolIdentity();
    if (!mounted) return;
    setState(() => _identity = id);
  }

  Future<void> _search() async {
    setState(() => _searching = true);
    final List<_FicheStudent> list = await widget.repo.ficheStudents(
      widget.yearId,
      _searchCtrl.text.trim(),
      secondary: widget.secondary,
    );
    if (!mounted) return;
    final Set<String> selectedIds = _selected.map((_FicheStudent s) => s.id).toSet();
    setState(() {
      _results = list.where((_FicheStudent s) => !selectedIds.contains(s.id)).toList();
      _searching = false;
    });
  }

  void _addStudent(_FicheStudent s) {
    setState(() {
      _selected.add(s);
      _searchCtrl.clear();
    });
    _search();
  }

  // Assemble le contenu texte de la fiche (mêmes données que le PDF web).
  Future<void> _buildPreview() async {
    setState(() => _buildingPreview = true);
    final _SchoolIdentity? id =
        _identity ?? await widget.repo.schoolIdentity();
    if (!mounted) return;
    setState(() => _identity = id);
    final StringBuffer b = StringBuffer();
    b.writeln('FICHE DE TRANSFERT — ${widget.secondary ? 'SECONDAIRE' : 'PRIMAIRE'}');
    b.writeln('Établissement : ${id?.schoolName ?? '—'}');
    if ((id?.address ?? '').isNotEmpty) b.writeln('Adresse : ${id!.address}');
    if ((id?.phone ?? '').isNotEmpty) b.writeln('Téléphone : ${id!.phone}');
    if ((id?.email ?? '').isNotEmpty) b.writeln('Email : ${id!.email}');
    b.writeln('Directeur : ${(id?.directorName ?? '').isEmpty ? '—' : id!.directorName}');
    b.writeln('Année académique : ${widget.yearId}');
    b.writeln('');
    if (_motifCtrl.text.trim().isNotEmpty) b.writeln('Motif du transfert : ${_motifCtrl.text.trim()}');
    if (_schoolCtrl.text.trim().isNotEmpty) b.writeln('École d\u2019accueil : ${_schoolCtrl.text.trim()}');
    b.writeln('');
    b.writeln('Élèves (${_selected.length}) :');
    for (final _FicheStudent s in _selected) {
      b.writeln(
          '— ${s.displayName} (Mat. ${s.matricule.isEmpty ? '—' : s.matricule}) — '
          'Classe suivie : ${s.className.isEmpty ? '—' : s.className}');
    }
    b.writeln('');
    b.writeln('Date : ${_fmtDate(DateTime.now().toIso8601String())}');
    b.writeln('Le Directeur${(id?.directorName ?? '').isNotEmpty ? ' ${id!.directorName}' : ''}');
    setState(() {
      _preview = b.toString();
      _buildingPreview = false;
    });
  }

  @override
  Widget build(BuildContext context) {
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
          // ⭐ P2 — viewInsets : la hauteur fixe du sheet est réduite du
          //    clavier virtuel pour garder les boutons d'action accessibles.
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.86 -
                MediaQuery.of(context).viewInsets.bottom,
            child: Column(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Fiche de transfert',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Sélectionnez les élèves, renseignez les classes et générez l\u2019aperçu.',
                            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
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
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  children: <Widget>[
                    // ── Recherche d'élèves (GET /students?search=&status=ACTIVE) ──
                    TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Rechercher un élève (nom)...',
                        hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
                        prefixIcon: const Icon(Icons.search, size: 15, color: HelmPalette.graphite500),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: HelmPalette.navy700),
                        ),
                      ),
                      style: const TextStyle(fontSize: 12.5),
                      onSubmitted: (_) => _search(),
                    ),
                    const SizedBox(height: 8),
                    if (_searching)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else
                      ..._results.take(10).map((_FicheStudent s) => InkWell(
                            onTap: () => _addStudent(s),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: HelmPalette.borderLight),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      '${s.displayName} · ${s.className.isEmpty ? '—' : s.className}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: HelmPalette.graphite900),
                                    ),
                                  ),
                                  const Icon(Icons.add_circle_outline, size: 15, color: HelmPalette.navy600),
                                ],
                              ),
                            ),
                          )),
                    const SizedBox(height: 12),

                    // ── Élèves sélectionnés (classe suivie / classe à suivre) ──
                    if (_selected.isEmpty)
                      const Text(
                        'Aucun élève sélectionné — recherchez et ajoutez les élèves transférés.',
                        style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                      )
                    else
                      ..._selected.asMap().entries.map((MapEntry<int, _FicheStudent> e) {
                        final _FicheStudent s = e.value;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      s.displayName,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () => setState(() => _selected.removeAt(e.key)),
                                    child: const Icon(Icons.remove_circle_outline, size: 16, color: Color(0xFFE11D48)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 7),
                              TextField(
                                controller: s.classFollowedCtrl,
                                decoration: _ficheField('Classe suivie (ancienne école)'),
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 7),
                              TextField(
                                controller: s.classToFollowCtrl,
                                decoration: _ficheField('Classe à suivre (nouvelle école)'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        );
                      }),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _motifCtrl,
                      decoration: _ficheField('Motif du transfert'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _schoolCtrl,
                      decoration: _ficheField('École d\u2019accueil'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    const SizedBox(height: 16),
                    GradientButton(
                      label: 'Aperçu de la fiche',
                      icon: Icons.description_outlined,
                      loading: _buildingPreview,
                      onPressed: _selected.isEmpty ? null : _buildPreview,
                    ),
                    if (_preview != null) ...<Widget>[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: HelmPalette.mist,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Text(
                          _preview!,
                          style: const TextStyle(fontSize: 10.5, height: 1.5, fontFamily: 'monospace', color: HelmPalette.graphite700),
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final ScaffoldMessengerState messenger =
                              ScaffoldMessenger.of(context);
                          await Clipboard.setData(ClipboardData(text: _preview!));
                          if (!mounted) return;
                          messenger.showSnackBar(const SnackBar(
                            content: Text('Contenu de la fiche copié.'),
                            backgroundColor: HelmPalette.emeraldDeep,
                          ));
                        },
                        icon: const Icon(Icons.copy, size: 15),
                        label: const Text('Copier le contenu',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: HelmPalette.navySite,
                          side: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.25)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Le fichier PDF officiel (modèle Educmaster / fiche de transfert) est généré par le portail web.',
                        style: TextStyle(fontSize: 9.5, fontStyle: FontStyle.italic, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  InputDecoration _ficheField(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite500),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Dropdown stylisé partagé (sheets)
// ═══════════════════════════════════════════════════════════════════════════
class _Dropdown extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.value,
    required this.hint,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final String value;
  final String hint;
  final List<({String value, String label})> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: HelmPalette.graphite500),
        ),
        const SizedBox(height: 5),
        Container(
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
              hint: Text(hint, style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(
                  value: '',
                  child: Text(hint, style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
                ),
                ...items.map((({String value, String label}) it) => DropdownMenuItem<String>(
                      value: it.value,
                      child: Text(
                        it.label,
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
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — endpoints /students/transfers/* (proxy pur du BFF web)
// ═══════════════════════════════════════════════════════════════════════════
class _TransfersRepository {
  _TransfersRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository des transferts');
    }
    return d;
  }

  /// GET /settings/identity — identité de l'établissement + nom du directeur
  /// (fiche de transfert PDF, miroir FicheTransfertModal.tsx web).
  Future<Map<String, dynamic>> identity() async {
    try {
      final Response<dynamic> res = await dio.get<dynamic>('/settings/identity');
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) return data;
    } catch (_) {
      // Identité indisponible → la fiche part sans nom de directeur.
    }
    return const <String, dynamic>{};
  }

  // GET /students/transfers/outgoing
  // ⭐ 2026-12-12 — ERREUR EXPLICITE : avant, tout échec HTTP (403/500)
  //    était avalé par _getRaw → liste silencieusement vide (« les noms ne
  //    sont pas chargés » sans explication). Désormais l'erreur remonte
  //    jusqu'au bandeau d'erreur de l'onglet, comme le web.
  Future<List<_TransferRec>> outgoing() async {
    final Response<dynamic> res =
        await dio.get<dynamic>('/students/transfers/outgoing');
    return _asList(res.data)
        .whereType<Map<String, dynamic>>()
        .map(_TransferRec.fromJson)
        .toList();
  }

  // GET /students/transfers/incoming
  Future<List<_TransferRec>> incoming() async {
    final Response<dynamic> res =
        await dio.get<dynamic>('/students/transfers/incoming');
    return _asList(res.data)
        .whereType<Map<String, dynamic>>()
        .map(_TransferRec.fromJson)
        .toList();
  }

  // POST /students/transfers — création d'une demande (wizard)
  Future<({bool ok, String error})> createTransfer({
    required String studentId,
    required String targetSchoolId,
    required String academicYearId,
    String? motif,
    String? message,
    String? requestedLevelId,
    String? requestedClassId,
  }) =>
      _post('/students/transfers', <String, dynamic>{
        'studentId': studentId,
        'targetSchoolId': targetSchoolId,
        'academicYearId': academicYearId,
        if (motif != null && motif.isNotEmpty) 'motif': motif,
        if (message != null && message.isNotEmpty) 'message': message,
        if (requestedLevelId != null && requestedLevelId.isNotEmpty)
          'requestedLevelId': requestedLevelId,
        if (requestedClassId != null && requestedClassId.isNotEmpty)
          'requestedClassId': requestedClassId,
      });

  // GET /students/transfers/search-schools?q=...
  Future<List<_SchoolItem>> searchSchools(String query) async {
    final dynamic data = await _getRaw(
      '/students/transfers/search-schools',
      query: <String, dynamic>{'q': query},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_SchoolItem.fromJson)
        .toList();
  }

  // GET /students/transfers/destination-classes/:schoolId — catalogue d'accueil
  Future<_DestCatalog?> destinationCatalog(String schoolId) async {
    final Map<String, dynamic>? data =
        await _get('/students/transfers/destination-classes/$schoolId');
    if (data == null) return null;
    return _DestCatalog.fromJson(data);
  }

  // POST /students/transfers/:id/approve
  Future<({bool ok, String error})> approve(String id) =>
      _post('/students/transfers/$id/approve', const <String, dynamic>{});

  // POST /students/transfers/:id/reject {reason}
  Future<({bool ok, String error})> reject(String id, String reason) =>
      _post('/students/transfers/$id/reject', <String, dynamic>{'reason': reason});

  // POST /students/transfers/:id/confirm-exit
  Future<({bool ok, String error})> confirmExit(String id) =>
      _post('/students/transfers/$id/confirm-exit', const <String, dynamic>{});

  // POST /students/transfers/:id/execute {physicalClassId|null}
  Future<({bool ok, String error})> execute(String id, String? physicalClassId) =>
      _post('/students/transfers/$id/execute', <String, dynamic>{
        'physicalClassId': physicalClassId,
      });

  // GET /students/transfers/:id/dossier?level=FULL → documents
  Future<List<_DossierDoc>?> dossierDocuments(String id) async {
    final Map<String, dynamic>? data = await _get(
      '/students/transfers/$id/dossier',
      query: <String, dynamic>{'level': 'FULL'},
    );
    if (data == null) return null;
    final List<dynamic> docs =
        data['documents'] is List ? data['documents'] as List<dynamic> : const <dynamic>[];
    return docs
        .whereType<Map<String, dynamic>>()
        .map(_DossierDoc.fromJson)
        .toList();
  }

  // GET /classes?academicYearId=… paginé — classes physiques de MON école
  // (miroir BFF web /api/all-classes — route inexistante dans NestJS).
  Future<List<_PhysClassOption>> myClasses(String yearId) async {
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'limit': '100',
          'page': '$page',
        },
      );
      final List<dynamic> part = _asList(data);
      for (final dynamic c in part) {
        final String cid = c is Map ? (c['id']?.toString() ?? '') : '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(_PhysClassOption.fromJson)
        .toList();
  }

  // GET /students?academicYearId=&limit=200 (+search) — élèves actifs (wizard)
  Future<List<_StudentPick>> activeStudents(String yearId, String search) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': yearId,
        'limit': '200',
        'search': search,
      },
    );
    if (data == null) return const <_StudentPick>[];
    final List<dynamic> list =
        data['data'] is List ? data['data'] as List<dynamic> : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        // Filtre web : uniquement les élèves actifs (transférables).
        .where((Map<String, dynamic> s) =>
            (_s(s['status']) ?? '') == 'ACTIVE' && s['isActive'] != false)
        .map(_StudentPick.fromJson)
        .toList();
  }

  // GET /students?academicYearId=&search=&status=ACTIVE — élèves de la fiche
  // (filtre niveau : Secondaire inclut "SECOND", Primaire exclut "SECOND").
  Future<List<_FicheStudent>> ficheStudents(
    String yearId,
    String search, {
    required bool secondary,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': yearId,
        'search': search,
        'status': 'ACTIVE',
      },
    );
    if (data == null) return const <_FicheStudent>[];
    final List<dynamic> list =
        data['data'] is List ? data['data'] as List<dynamic> : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .where((Map<String, dynamic> s) {
          String code = (_s(s['schoolLevelCode']) ?? '').toUpperCase();
          if (code.isEmpty && s['schoolLevel'] is Map<String, dynamic>) {
            code = (_s((s['schoolLevel'] as Map<String, dynamic>)['code']) ?? '').toUpperCase();
          }
          return secondary ? code.contains('SECOND') : !code.contains('SECOND');
        })
        .map(_FicheStudent.fromJson)
        .toList();
  }

  // GET /settings/identity — identité de l'école (fiches + certificats).
  Future<_SchoolIdentity?> schoolIdentity() async {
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
      final Response<dynamic> res = await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<({bool ok, String error})> _post(String path, Map<String, dynamic> body) async {
    try {
      await dio.post<dynamic>(path, data: body);
      return (ok: true, error: '');
    } catch (e) {
      return (ok: false, error: messageOf(e));
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  List<dynamic> _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final dynamic d = data['data'];
      if (d is List) return d;
    }
    return const <dynamic>[];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// Transfert inter-écoles (StudentTransferRequest).
class _TransferRec {
  final String id;
  final String status;
  final String studentName;
  final String matricule;
  final String globalStudentId;
  final String sourceSchoolName;
  final String targetSchoolName;
  final String motif;
  final String message;
  final String createdAt;
  final String updatedAt;
  final String executedAt;
  final bool executed;
  final String requestedLevelName;
  final String requestedClassName;
  final String requestedClassId;
  final String destinationLocalMatricule;

  const _TransferRec({
    required this.id,
    required this.status,
    required this.studentName,
    required this.matricule,
    required this.globalStudentId,
    required this.sourceSchoolName,
    required this.targetSchoolName,
    required this.motif,
    required this.message,
    required this.createdAt,
    required this.updatedAt,
    required this.executedAt,
    required this.executed,
    required this.requestedLevelName,
    required this.requestedClassName,
    required this.requestedClassId,
    required this.destinationLocalMatricule,
  });

  String get initials {
    final List<String> parts =
        studentName.split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
    final String a = parts.isNotEmpty ? parts[0][0] : '?';
    final String b = parts.length > 1 ? parts[parts.length - 1][0] : '';
    return (a + b).toUpperCase();
  }

  // STATUS_META — couleurs exactes du web (tailwind → hex).
  ({String label, Color bg, Color fg, Color border}) get statusBadge {
    switch (status) {
      case 'REQUESTED':
        return (label: 'Demandé', bg: const Color(0xFFFFFBEB), fg: const Color(0xFFB45309), border: const Color(0xFFFDE68A));
      case 'SENT_TO_DESTINATION':
        return (label: 'Envoyé', bg: const Color(0xFFFFFBEB), fg: const Color(0xFFB45309), border: const Color(0xFFFDE68A));
      case 'ACCEPTED_BY_DESTINATION':
        return (label: 'Accepté par destination', bg: const Color(0xFFEFF6FF), fg: HelmPalette.navy700, border: const Color(0xFFBFDBFE));
      case 'REJECTED_BY_DESTINATION':
        return (label: 'Rejeté par destination', bg: const Color(0xFFFFF1F2), fg: const Color(0xFFBE123C), border: const Color(0xFFFECDD3));
      case 'APPROVED_BY_SOURCE':
        return (label: 'Approuvé par source', bg: const Color(0xFFEFF6FF), fg: HelmPalette.navy700, border: const Color(0xFFBFDBFE));
      case 'COMPLETED':
        return (label: 'Complété', bg: const Color(0xFFECFDF5), fg: const Color(0xFF047857), border: const Color(0xFFA7F3D0));
      case 'CANCELLED':
        return (label: 'Annulé', bg: const Color(0xFFFFF1F2), fg: const Color(0xFFBE123C), border: const Color(0xFFFECDD3));
      case 'ARCHIVED':
        return (label: 'Archivé', bg: const Color(0xFFF1F5F9), fg: const Color(0xFF64748B), border: const Color(0xFFE2E8F0));
      case 'DRAFT':
      default:
        return (label: status == 'DRAFT' ? 'Brouillon' : status,
            bg: const Color(0xFFF8FAFC),
            fg: const Color(0xFF475569),
            border: const Color(0xFFE2E8F0));
    }
  }

  factory _TransferRec.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> source = json['sourceSchool'] is Map<String, dynamic>
        ? json['sourceSchool'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> target = json['targetSchool'] is Map<String, dynamic>
        ? json['targetSchool'] as Map<String, dynamic>
        : const <String, dynamic>{};
    // ⭐ 2026-12-12 (retour promoteur — « les noms ne sont pas chargés ») —
    //    lecture TOLÉRANTE multi-formes : relation `student` imbriquée
    //    (backend), champs plats studentName/fullName (BFF éventuel),
    //   firstName/lastName au premier niveau. Aucune combinaison ne doit
    //    produire un nom vide quand le serveur en renvoie un.
    final String last = _s(student['lastName']) ?? _s(json['lastName']) ?? '';
    final String first = _s(student['firstName']) ?? _s(json['firstName']) ?? '';
    String name = '$last $first'.trim();
    if (name.isEmpty) {
      name = _s(json['studentName']) ??
          _s(json['student_name']) ??
          _s(student['fullName']) ??
          _s(json['fullName']) ??
          '';
    }
    final String executedAt = _s(json['executedAt']) ?? '';
    return _TransferRec(
      id: _s(json['id']) ?? '',
      status: _s(json['status']) ?? 'DRAFT',
      studentName: name,
      matricule: _s(student['matricule']) ?? _s(json['matricule']) ?? '',
      globalStudentId: _s(student['globalStudentId']) ?? _s(json['globalStudentId']) ?? '',
      sourceSchoolName: _s(source['name']) ?? '',
      targetSchoolName: _s(target['name']) ?? '',
      motif: _s(json['motif']) ?? '',
      message: _s(json['message']) ?? '',
      createdAt: _s(json['createdAt']) ?? '',
      updatedAt: _s(json['updatedAt'] ?? json['createdAt']) ?? '',
      executedAt: executedAt,
      executed: executedAt.isNotEmpty,
      requestedLevelName: _s(json['requestedLevelName']) ?? '',
      requestedClassName: _s(json['requestedClassName']) ?? '',
      requestedClassId: _s(json['requestedClassId']) ?? '',
      destinationLocalMatricule: _s(json['destinationLocalMatricule']) ?? '',
    );
  }
}

/// Classe physique de MON école (GET /all-classes) — sélection de la section
/// à l'exécution d'un transfert (comme le processus d'inscription du web).
class _PhysClassOption {
  final String id;
  final String name;
  final String? levelName;
  final String? officialClassId;

  const _PhysClassOption({
    required this.id,
    required this.name,
    this.levelName,
    this.officialClassId,
  });

  String get displayLabel =>
      '${levelName != null && levelName!.isNotEmpty ? '$levelName · ' : ''}$name';

  factory _PhysClassOption.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return _PhysClassOption(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? '',
      levelName: _s(level['name'] ?? level['label']),
      officialClassId: _s(json['officialClassId']),
    );
  }
}

/// École destinataire (search-schools).
class _SchoolItem {
  final String id;
  final String name;
  final String city;
  const _SchoolItem({required this.id, required this.name, required this.city});

  factory _SchoolItem.fromJson(Map<String, dynamic> json) => _SchoolItem(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? '',
        city: _s(json['city']) ?? '',
      );
}

/// Catalogue d'accueil d'une école destination (niveaux + classes officielles).
class _DestCatalog {
  final String schoolName;
  final String academicYearName;
  final List<_DestLevel> levels;
  final List<_DestClass> classes;
  const _DestCatalog({
    required this.schoolName,
    required this.academicYearName,
    required this.levels,
    required this.classes,
  });

  factory _DestCatalog.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> school =
        json['school'] is Map<String, dynamic> ? json['school'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> year = json['academicYear'] is Map<String, dynamic>
        ? json['academicYear'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return _DestCatalog(
      schoolName: _s(school['name']) ?? '',
      academicYearName: _s(year['name']) ?? '',
      levels: ((json['levels'] as List<dynamic>? ?? const <dynamic>[]))
          .whereType<Map<String, dynamic>>()
          .map(_DestLevel.fromJson)
          .toList(),
      classes: ((json['classes'] as List<dynamic>? ?? const <dynamic>[]))
          .whereType<Map<String, dynamic>>()
          .map(_DestClass.fromJson)
          .toList(),
    );
  }
}

class _DestLevel {
  final String id;
  final String code;
  final String name;
  final String label;
  const _DestLevel({required this.id, required this.code, required this.name, required this.label});

  String get displayLabel => label.isNotEmpty ? label : (name.isNotEmpty ? name : code);

  factory _DestLevel.fromJson(Map<String, dynamic> json) => _DestLevel(
        id: _s(json['id']) ?? '',
        code: _s(json['code']) ?? '',
        name: _s(json['name']) ?? '',
        label: _s(json['label']) ?? '',
      );
}

class _DestClass {
  final String id;
  final String name;
  final String levelId;
  final int capacity;
  const _DestClass({required this.id, required this.name, required this.levelId, required this.capacity});

  factory _DestClass.fromJson(Map<String, dynamic> json) => _DestClass(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? '',
        levelId: _s(json['levelId']) ?? '',
        capacity: _i(json['capacity']) ?? 0,
      );
}

/// Élève actif sélectionnable dans le wizard.
class _StudentPick {
  final String id;
  final String firstName;
  final String lastName;
  final String matricule;
  final String globalStudentId;
  final String levelName;
  const _StudentPick({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.globalStudentId,
    required this.levelName,
  });

  String get displayName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get initials {
    final String a = lastName.isNotEmpty ? lastName[0] : '?';
    final String b = firstName.isNotEmpty ? firstName[0] : '';
    return (a + b).toUpperCase();
  }

  factory _StudentPick.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    // ⭐ 2026-12-12 — noms TOLÉRANTS multi-formes (student imbriqué ou plat).
    final String last = _s(json['lastName']) ?? '';
    final String first = _s(json['firstName']) ?? '';
    String name = '$last $first'.trim();
    if (name.isEmpty) {
      name = _s(json['fullName']) ?? _s(json['studentName']) ?? '';
    }
    if (name.isEmpty) {
      final Map<String, dynamic> nested = json['student'] is Map<String, dynamic>
          ? json['student'] as Map<String, dynamic>
          : const <String, dynamic>{};
      name =
          '${_s(nested['lastName']) ?? ''} ${_s(nested['firstName']) ?? ''}'.trim();
    }
    final List<String> np = name.split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
    return _StudentPick(
      id: _s(json['id']) ?? '',
      firstName: np.length > 1 ? np.sublist(1).join(' ') : (first.isNotEmpty ? first : name),
      lastName: np.isNotEmpty ? np.first : last,
      matricule: _s(json['matricule']) ?? '',
      globalStudentId: _s(json['globalStudentId']) ?? '',
      levelName: _s(level['name']) ?? '',
    );
  }
}

/// Élève de la fiche de transfert (avec contrôleurs pour classe suivie / à suivre).
class _FicheStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String matricule;
  final String className;
  final TextEditingController classFollowedCtrl;
  final TextEditingController classToFollowCtrl;

  _FicheStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.className,
  })  : classFollowedCtrl = TextEditingController(text: className),
        classToFollowCtrl = TextEditingController();

  String get displayName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);

  factory _FicheStudent.fromJson(Map<String, dynamic> json) {
    // Resolve className depuis studentEnrollments (même règle que le web).
    String className = _s(json['className']) ?? '';
    if (className.isEmpty) {
      final List<dynamic> enrollments =
          json['studentEnrollments'] as List<dynamic>? ?? const <dynamic>[];
      for (final dynamic e in enrollments) {
        if (e is Map<String, dynamic> && e['class'] is Map<String, dynamic>) {
          final String n = _s((e['class'] as Map<String, dynamic>)['name']) ?? '';
          if (n.isNotEmpty) {
            className = n;
            break;
          }
        }
      }
    }
    return _FicheStudent(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      matricule: _s(json['matricule']) ?? _s(json['studentCode']) ?? '',
      className: className,
    );
  }
}

/// Document transféré (dossier).
class _DossierDoc {
  final String name;
  const _DossierDoc({required this.name});

  factory _DossierDoc.fromJson(Map<String, dynamic> json) => _DossierDoc(
        name: _s(json['name']) ?? _s(json['type']) ?? 'Document',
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

  factory _SchoolIdentity.fromJson(Map<String, dynamic> json) => _SchoolIdentity(
        schoolName: _s(json['schoolName'] ?? json['name']) ?? '',
        address: _s(json['address'] ?? json['schoolAddress']) ?? '',
        phone: _s(json['phone'] ?? json['schoolPhone']) ?? '',
        email: _s(json['email'] ?? json['schoolEmail']) ?? '',
        city: _s(json['city']) ?? '',
        directorName: _s(json['directorName'] ?? json['director_name']) ?? '',
      );
}

// ── Helpers de parsing / formatage (copies locales) ──
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

int? _i(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

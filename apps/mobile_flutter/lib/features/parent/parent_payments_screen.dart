import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_service.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 7 « Paiements » — miroir du web /app/parent/payments
// (ParentFinancePanel) :
//   GET /parent/payments/:studentId?academicYearId=       (solde + historique)
//   GET /parent/finance/:studentId/breakdown?academicYearId=
//       (répartition frais payés/restants — barres de progression, réductions,
//        arriérés par année)
//   GET /parent/receipts/:paymentId                        (détail du reçu JSON)
// Le backend ne renvoie pas d'URL PDF dans le payload du reçu → la fiche
// détaillée est mise en forme dans un bottom sheet, avec partage texte réel
// (WhatsApp, mail…) via share_plus. Si une URL PDF apparaît un jour dans le
// payload, elle est téléchargée et partagée via ExportService.
// ═══════════════════════════════════════════════════════════════════════════

class ParentPaymentsScreen extends ConsumerStatefulWidget {
  const ParentPaymentsScreen({super.key});

  @override
  ConsumerState<ParentPaymentsScreen> createState() =>
      _ParentPaymentsScreenState();
}

class _ParentPaymentsScreenState extends ConsumerState<ParentPaymentsScreen> {
  bool _loading = true;
  String _error = '';
  Map<String, dynamic> _payments = const <String, dynamic>{};
  Map<String, dynamic> _breakdown = const <String, dynamic>{};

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
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.payments(studentId, yearId),
        repo.financeBreakdown(studentId, yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _payments = results[0] as Map<String, dynamic>;
        _breakdown = results[1] as Map<String, dynamic>;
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
        _error = 'Impossible de charger les informations financières.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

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
                  child: const Icon(Icons.credit_card,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Paiements',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        childName,
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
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
                  "Contactez l'administration pour lier vos enfants à votre compte.",
            )
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),
            _body(),
          ],
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: HelmRadius.field),
            const SizedBox(height: 12),
            const ShimmerBox(width: double.infinity, height: 96, radius: HelmRadius.field),
            const SizedBox(height: 12),
            const ShimmerBox(width: double.infinity, height: 96, radius: HelmRadius.field),
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }

    final Map<String, dynamic> totals =
        _breakdown['totals'] is Map<String, dynamic>
            ? _breakdown['totals'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final num totalDue = _num(totals['totalDue'] ?? _payments['totalDue']);
    final num totalPaid = _num(totals['totalPaid'] ?? _payments['totalPaid']);
    final num balance = _num(totals['balance'] ?? _payments['totalRemaining']);
    final num arrears = _num(totals['arrearsAmount'] ?? _payments['arrears']);
    final String status = (totals['status'] ?? _payments['status'] ?? 'N/A')
        .toString();
    final List<Map<String, dynamic>> breakdowns = _asMapList(_breakdown['breakdowns']);
    final List<Map<String, dynamic>> feeArrears = _asMapList(_breakdown['feeArrears']);
    final List<Map<String, dynamic>> transactions =
        _asMapList(_breakdown['transactions']).isNotEmpty
            ? _asMapList(_breakdown['transactions'])
            : _asMapList(_payments['transactions']);

    double progress = 0;
    if (totalDue > 0) {
      progress = (totalPaid / totalDue).toDouble();
      if (progress > 1) progress = 1;
      if (progress < 0) progress = 0;
    } else if (balance <= 0) {
      progress = 1;
    }

    return FadeSlideIn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Solde ──
          HelmCard(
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
                          Text('Reste à payer',
                              style: TextStyle(
                                  fontSize: 11,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.95))),
                          const SizedBox(height: 3),
                          Text(
                            fmtMoney(balance),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: balance <= 0
                                  ? HelmPalette.emeraldDeep
                                  : HelmPalette.crimson600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    statusBadge(
                      balance <= 0 ? 'À jour' : status,
                      balance <= 0 ? HelmPalette.emeraldDeep : HelmPalette.amber,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(HelmRadius.pill),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: HelmPalette.mist,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      balance <= 0 ? HelmPalette.emeraldDeep : HelmPalette.navySite,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final int cols = c.maxWidth >= 600 ? 4 : 2;
                    final double w = (c.maxWidth - (cols - 1) * 10) / cols;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: <Widget>[
                        _money(w, 'Total dû', fmtAmount(totalDue), HelmPalette.navy900),
                        _money(w, 'Payé', fmtAmount(totalPaid), HelmPalette.emeraldDeep),
                        _money(w, 'Restant', fmtAmount(balance), HelmPalette.crimson600),
                        _money(w, 'Arriérés', fmtAmount(arrears), HelmPalette.amber),
                      ],
                    );
                  },
                ),
                if (_breakdown['hasAccount'] == false) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                    ),
                    child: const Text(
                      "Aucun compte scolarité actif pour cet enfant cette année — "
                      "les montants seront visibles dès l'ouverture du compte par l'école.",
                      style: TextStyle(
                        fontSize: 11.5,
                        color: HelmPalette.graphite700,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Répartition des frais ──
          if (breakdowns.isNotEmpty) ...<Widget>[
            Text(
              'Répartition des frais',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite700,
              ),
            ),
            const SizedBox(height: 10),
            for (int i = 0; i < breakdowns.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FadeSlideIn(
                  delay: Duration(milliseconds: i * 40),
                  child: _feeRow(breakdowns[i]),
                ),
              ),
          ],

          // ── Arriérés par année ──
          if (feeArrears.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Arriérés des années précédentes',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite700,
              ),
            ),
            const SizedBox(height: 10),
            for (final Map<String, dynamic> a in feeArrears)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: HelmCard(
                  padding: const EdgeInsets.all(12),
                  borderColor: HelmPalette.amber.withValues(alpha: 0.4),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.history,
                          size: 17, color: HelmPalette.amber),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              (a['academicYearName'] ?? 'Année précédente')
                                  .toString(),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            Text(
                              'Payé : ${fmtAmount(_num(a['totalPaid']))} sur ${fmtAmount(_num(a['totalDue']))}',
                              style: TextStyle(
                                fontSize: 10.5,
                                color:
                                    HelmPalette.graphite500.withValues(alpha: 0.95),
                              ),
                            ),
                          ],
                        ),
                      ),
                      statusBadge(fmtAmount(_num(a['balanceDue'])),
                          HelmPalette.crimson600, fontSize: 10.5),
                    ],
                  ),
                ),
              ),
          ],

          // ── Historique des paiements ──
          const SizedBox(height: 6),
          Text(
            'Historique des paiements',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 10),
          if (transactions.isEmpty)
            const ParentEmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'Aucun paiement enregistré',
              message:
                  "Les reçus de paiement apparaîtront ici dès le premier versement.",
            )
          else
            HelmCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                children: <Widget>[
                  for (int i = 0; i < transactions.length; i++) ...<Widget>[
                    _txRow(transactions[i]),
                    if (i < transactions.length - 1)
                      const Divider(height: 1, indent: 12, endIndent: 12),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _feeRow(Map<String, dynamic> b) {
    final num adjusted = _num(b['adjustedAmount']);
    final num paid = _num(b['paidAmount']);
    final num remaining = _num(b['remainingAmount']);
    double ratio = 0;
    if (adjusted > 0) {
      ratio = (paid / adjusted).toDouble();
      if (ratio > 1) ratio = 1;
      if (ratio < 0) ratio = 0;
    }
    final bool hasOverride = b['hasOverride'] == true;

    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  (b['feeName'] ?? b['feeTypeLabel'] ?? 'Frais').toString(),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if ((b['isMandatory'] == false))
                statusBadge('Facultatif', HelmPalette.graphite500, fontSize: 9.5),
              if (hasOverride) ...<Widget>[
                const SizedBox(width: 6),
                statusBadge(
                  'Réduction ${_num(b['reductionPercentage'])} %',
                  HelmPalette.emeraldDeep,
                  fontSize: 9.5,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(HelmRadius.pill),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    backgroundColor: HelmPalette.mist,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                        HelmPalette.emeraldDeep),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${fmtAmount(paid)} / ${fmtAmount(adjusted)}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            remaining > 0
                ? 'Restant sur ce frais : ${fmtMoney(remaining)}'
                : 'Frais entièrement réglé',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: remaining > 0 ? HelmPalette.crimson600 : HelmPalette.emeraldDeep,
            ),
          ),
          if (hasOverride &&
              (b['overrideReason'] ?? '').toString().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Personnalisation : ${(b['overrideReason'] ?? '').toString()}',
                style: TextStyle(
                  fontSize: 10,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500.withValues(alpha: 0.9),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _txRow(Map<String, dynamic> t) {
    final num amount = _num(t['amount']);
    final String date = t['date']?.toString() ??
        t['createdAt']?.toString() ??
        t['paymentDate']?.toString() ??
        '';
    final String ref = (t['receiptNumber'] ?? t['reference'] ?? '').toString();
    return InkWell(
      onTap: () => _openReceipt((t['id'] ?? '').toString()),
      borderRadius: BorderRadius.circular(HelmRadius.field),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: const Icon(Icons.arrow_downward,
                  size: 16, color: HelmPalette.emeraldDeep),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    fmtMoney(amount),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.emeraldDeep,
                    ),
                  ),
                  Text(
                    '${fmtDateLong(date)}${ref.isNotEmpty ? ' · $ref' : ''}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if ((t['paymentMethod'] ?? '').toString().isNotEmpty)
              statusBadge(
                _methodLabel(t['paymentMethod']?.toString()),
                HelmPalette.navySite,
                fontSize: 9.5,
              ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right,
                size: 15, color: HelmPalette.borderInput),
          ],
        ),
      ),
    );
  }

  String _methodLabel(String? m) {
    switch (m) {
      case 'CASH':
        return 'Espèces';
      case 'MOBILE_MONEY':
      case 'MOBILE':
        return 'Mobile Money';
      case 'BANK_TRANSFER':
      case 'TRANSFER':
        return 'Virement';
      case 'CHECK':
        return 'Chèque';
      case 'CARD':
        return 'Carte';
      case 'FEDAPAY':
        return 'FedaPay';
      default:
        return m ?? 'Paiement';
    }
  }

  // ── Reçu (bottom sheet détail mis en forme) ──

  Future<void> _openReceipt(String paymentId) async {
    if (paymentId.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HelmRadius.dialog),
        ),
        child: Padding(
          padding: EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.6),
              ),
              SizedBox(height: 14),
              Text('Chargement du reçu…',
                  style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite700)),
            ],
          ),
        ),
      ),
    );
    try {
      final Map<String, dynamic> receipt = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).receipt(paymentId);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      _showReceiptSheet(receipt, paymentId);
    } on ApiException catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.message),
        backgroundColor: HelmPalette.crimson600,
      ));
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Reçu indisponible pour ce paiement.'),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  void _showReceiptSheet(Map<String, dynamic> receipt, String paymentId) {
    final Map<String, dynamic> school =
        receipt['school'] is Map<String, dynamic>
            ? receipt['school'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final num amount = _num(receipt['amount']);
    final String student = (receipt['student'] ?? '').toString();
    final String receiptNumber = (receipt['receiptNumber'] ?? '').toString();
    final StringBuffer shareBuf = StringBuffer()
      ..writeln('Reçu de paiement ${receiptNumber.isEmpty ? '' : receiptNumber}')
      ..writeln('Élève : $student')
      ..writeln('Montant : ${fmtMoney(amount)}')
      ..writeln('Date : ${fmtDateLong(receipt['date']?.toString())}')
      ..writeln('Référence : ${(receipt['reference'] ?? '—')}')
      ..writeln('École : ${(school['name'] ?? '—')}');
    final String shareText = shareBuf.toString();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
              Row(
                children: <Widget>[
                  const Icon(Icons.receipt_long_outlined,
                      size: 20, color: HelmPalette.navySite),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Reçu de paiement',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  statusBadge(
                    (receipt['status'] ?? 'completed').toString() == 'completed'
                        ? 'Validé'
                        : (receipt['status'] ?? '—').toString(),
                    HelmPalette.emeraldDeep,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                fmtMoney(amount),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.emeraldDeep,
                ),
              ),
              const Divider(height: 22),
              _row('Élève', student),
              _row('Matricule', (receipt['matricule'] ?? '—').toString()),
              _row('Classe', (receipt['className'] ?? '—').toString()),
              _row('Frais', (receipt['feeName'] ?? 'Scolarité').toString()),
              _row('Date', fmtDateLong(receipt['date']?.toString())),
              _row('Mode de paiement', (receipt['method'] ?? '—').toString()),
              _row('N° de reçu',
                  receiptNumber.isEmpty ? '—' : receiptNumber),
              _row('Référence', (receipt['reference'] ?? '—').toString()),
              if ((receipt['notes'] ?? '').toString().isNotEmpty)
                _row('Observations', (receipt['notes'] ?? '').toString()),
              if (school.isNotEmpty) ...<Widget>[
                const Divider(height: 22),
                _row('École', (school['name'] ?? '—').toString()),
                if ((school['address'] ?? '').toString().isNotEmpty)
                  _row('Adresse', (school['address'] ?? '').toString()),
                if ((school['phone'] ?? '').toString().isNotEmpty)
                  _row('Téléphone', (school['phone'] ?? '').toString()),
                if ((school['email'] ?? '').toString().isNotEmpty)
                  _row('Email', (school['email'] ?? '').toString()),
              ],
              const SizedBox(height: 16),
              // ⭐ déc. 2026 (parité web) — « Partager le reçu » envoie le
              //    VRAI PDF (GET /finance/transactions/:id/receipt.pdf, même
              //    route que le web parent) ; repli : récapitulatif texte.
              GradientButton(
                label: 'Partager le reçu',
                icon: Icons.share_outlined,
                onPressed: () => _shareReceipt(receipt, shareText),
                height: 44,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareReceipt(
      Map<String, dynamic> receipt, String shareText) async {
    // 1. Si le payload contient une URL PDF → téléchargement authentifié
    //    + feuille de partage de fichier (ExportService).
    final String? pdfUrl = _pdfUrlOf(receipt);
    if (pdfUrl != null) {
      if (!mounted) return;
      await ExportService.downloadAndShare(
        context,
        null,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: pdfUrl,
        fallbackFileName:
            'recu-${(receipt['receiptNumber'] ?? paymentIdOf(receipt)).toString()}.pdf',
        shareText: shareText,
      );
      return;
    }
    // 2. ⭐ déc. 2026 (parité web — ParentPaymentHistory) — VRAI PDF du reçu :
    //    GET /finance/transactions/:paymentId/receipt.pdf (même route que le
    //    portail parent web), téléchargé authentifié puis partagé. Avant, le
    //    mobile ne partageait qu'un récapitulatif TEXTE.
    final String paymentId = paymentIdOf(receipt);
    if (paymentId.isNotEmpty) {
      if (!mounted) return;
      final bool shared = await ExportService.downloadAndShare(
        context,
        null,
        client: ref.read(apiClientProvider),
        method: 'GET',
        path: '/finance/transactions/$paymentId/receipt.pdf',
        fallbackFileName:
            'recu-${(receipt['receiptNumber'] ?? paymentId).toString()}.pdf',
        shareText: shareText,
      );
      if (shared) return;
    }
    // 3. Repli → partage texte du récapitulatif.
    await Share.share(shareText, subject: 'Reçu de paiement');
  }

  String? _pdfUrlOf(Map<String, dynamic> receipt) {
    for (final String key in const <String>['pdfUrl', 'filePath', 'receiptUrl']) {
      final dynamic v = receipt[key];
      if (v is String && v.isNotEmpty) return v;
      if (receipt['school'] is Map<String, dynamic>) {
        final dynamic v2 = (receipt['school'] as Map<String, dynamic>)[key];
        if (v2 is String && v2.isNotEmpty) return v2;
      }
    }
    return null;
  }

  String paymentIdOf(Map<String, dynamic> receipt) =>
      (receipt['paymentId'] ?? 'paiement').toString();

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 128,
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

  Widget _money(double w, String label, String value, Color color) {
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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List ? data : const <dynamic>[];
  return list.whereType<Map<String, dynamic>>().toList();
}

num _num(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v) ?? 0;
  return 0;
}

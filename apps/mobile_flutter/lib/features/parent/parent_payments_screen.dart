import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_service.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 7 « Paiements » — PARITÉ WEB COMPLÈTE (ParentFinancePanel) :
//   1. En-tête type d'élève (Nouvel / Ancien élève → frais applicables)
//   2. Détail des frais — badge type coloré, montant STANDARD barré quand
//      personnalisation, bloc « Personnalisation appliquée » (réduction,
//      %, nouveau montant, motif), barre de progression payé/ajusté, restant
//   3. Arriérés par année (dépliant) — dû / payé / restant + total
//   4. Récapitulatif — total frais annuels + arriérés − payé = restant
//   5. Paiement en ligne (FedaPay) — MONTANT LIBRE + bouton « Tout » +
//      aperçu de répartition FIFO (arriérés d'abord, puis frais par
//      priorité) — le pendant mobile du widget checkout.js :
//      POST /finance/payments/fedapay/checkout-link → URL hébergée ouverte
//      dans le navigateur → suivi GET :reference/status
//   6. Historique des paiements (dépliant) → reçu détaillé (bottom sheet)
// ═══════════════════════════════════════════════════════════════════════════

// Couleurs de types de frais — miroir getFeeTypeColor du web (AH.*).
const Color kFeeGold = Color(0xFFF5B335); // INSCRIPTION / REINSCRIPTION
const Color kFeeNavy = HelmPalette.navySite; // TUITION
const Color kFeePurple = Color(0xFF8B5CF6); // CANTEEN
const Color kFeePink = Color(0xFFEC4899); // EXAMEN
const Color kFeeGray = Color(0xFF6B7280); // autres

Color feeTypeColor(String? feeType) {
  switch (feeType) {
    case 'INSCRIPTION':
    case 'REINSCRIPTION':
      return kFeeGold;
    case 'TUITION':
      return kFeeNavy;
    case 'CANTEEN':
      return kFeePurple;
    case 'EXAMEN':
      return kFeePink;
    default:
      return kFeeGray;
  }
}

/// Ordre de priorité FIFO — miroir priorityOrder du web (FifoPreview).
const List<String> kFifoPriority = <String>[
  'INSCRIPTION', 'REINSCRIPTION', 'TUITION', 'CANTEEN', 'EXAMEN', 'GENERAL', 'OTHER',
];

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

  // Dépliants (arriérés ouverts par défaut dès qu'il y en a — comme le web).
  bool _showHistory = false;
  bool _showArrears = true;

  // Paiement en ligne.
  final TextEditingController _amountCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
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
        // Arriérés visibles d'office quand il y en a (état web : replié
        // mais on ouvre pour la lisibilité mobile quand non vide).
        _showArrears =
            _asMapList(_breakdown['feeArrears']).isNotEmpty || _showArrears;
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
      if (prev != next) {
        _amountCtrl.clear();
        _load();
      }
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
    final bool hasAccount = _breakdown['hasAccount'] == true;
    final bool isNewStudent = _breakdown['isNewStudent'] == true;
    final num totalDue = _num(totals['totalDue'] ?? _payments['totalDue']);
    final num totalPaid = _num(totals['totalPaid'] ?? _payments['totalPaid']);
    final num balance = _num(totals['balance'] ?? _payments['totalRemaining']);
    final num accountArrears =
        _num(totals['arrearsAmount'] ?? _payments['arrears']);
    // ⭐ Parité web — le récapitulatif utilise « actualArrears » = somme des
    //    fee_arrears (années précédentes réellement impayées).
    final num actualArrears = _num(_breakdown['actualArrears']) > 0
        ? _num(_breakdown['actualArrears'])
        : accountArrears;
    final bool isBlocked = totals['isBlocked'] == true;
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
          // ── Solde global ──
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
                      balance <= 0 ? 'À jour' : 'En cours',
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
                if (!hasAccount) ...<Widget>[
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
          const SizedBox(height: 14),

          // ── 1. En-tête type d'élève (parité web ParentFinancePanel) ──
          if (hasAccount)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(HelmRadius.field),
                border: Border.all(
                    color: HelmPalette.navySite.withValues(alpha: 0.12)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite,
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: const Icon(Icons.info_outline,
                        size: 17, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          isNewStudent ? 'Nouvel élève' : 'Ancien élève',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        Text(
                          isNewStudent
                              ? "Frais d'inscription applicables (nouvelle inscription)"
                              : 'Frais de réinscription applicables (élève existant)',
                          style: TextStyle(
                            fontSize: 10.5,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (hasAccount) const SizedBox(height: 14),

          // ── 2. Détail des frais ──
          _sectionCard(
            icon: Icons.receipt_long_outlined,
            title: 'Détail des frais',
            child: breakdowns.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      'Aucun frais configuré pour cette année scolaire.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      ),
                    ),
                  )
                : Column(
                    children: <Widget>[
                      for (int i = 0; i < breakdowns.length; i++) ...<Widget>[
                        _feeRow(breakdowns[i]),
                        if (i < breakdowns.length - 1)
                          const Divider(height: 1, indent: 4, endIndent: 4),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 12),

          // ── 3. Arriérés (dépliant — parité web) ──
          _collapseCard(
            icon: feeArrears.isNotEmpty
                ? Icons.warning_amber_outlined
                : Icons.check_circle_outline,
            iconColor: feeArrears.isNotEmpty
                ? HelmPalette.crimson600
                : HelmPalette.emeraldDeep,
            title: 'Arriérés',
            trailing: feeArrears.isNotEmpty
                ? Text(
                    fmtMoney(actualArrears),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.crimson600,
                    ),
                  )
                : Text(
                    'Aucun arriéré',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: HelmPalette.emeraldDeep.withValues(alpha: 0.9),
                    ),
                  ),
            expanded: _showArrears,
            onToggle: () => setState(() => _showArrears = !_showArrears),
            borderColor: feeArrears.isNotEmpty
                ? HelmPalette.crimson600.withValues(alpha: 0.45)
                : null,
            child: feeArrears.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                    child: Column(
                      children: <Widget>[
                        const Icon(Icons.check_circle_outline,
                            size: 30, color: HelmPalette.emerald),
                        const SizedBox(height: 6),
                        const Text(
                          'Aucun arriéré',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700),
                        ),
                        Text(
                          "Cet élève n'a pas de solde impayé des années précédentes.",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.9)),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: <Widget>[
                      for (int i = 0; i < feeArrears.length; i++)
                        _arrearRow(feeArrears[i], i),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                          color: Color(0xFFFEF2F2),
                        ),
                        child: Row(
                          children: <Widget>[
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Total arriérés',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.crimson600,
                                    ),
                                  ),
                                  Text(
                                    'Cumul des restants de toutes les années précédentes',
                                    style: TextStyle(
                                        fontSize: 9.5,
                                        color: Color(0xFFF87171)),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              fmtMoney(actualArrears),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.crimson600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 12),

          // ── 4. Récapitulatif ──
          _sectionCard(
            icon: Icons.account_balance_wallet_outlined,
            title: 'Récapitulatif',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: <Widget>[
                  _recapRow('Total frais annuels', fmtMoney(totalDue),
                      HelmPalette.graphite700),
                  if (actualArrears > 0)
                    _recapRow('+ Arriérés années précédentes',
                        fmtMoney(actualArrears), HelmPalette.crimson600),
                  _recapRow('− Total payé', fmtMoney(totalPaid),
                      HelmPalette.emeraldDeep),
                  const Divider(height: 14),
                  Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Restant à payer',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      Text(
                        fmtMoney(balance),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.crimson600,
                        ),
                      ),
                    ],
                  ),
                  if (isBlocked) ...<Widget>[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: HelmPalette.crimson600.withValues(alpha: 0.08),
                        borderRadius:
                            BorderRadius.circular(HelmRadius.chip),
                        border: Border.all(
                            color:
                                HelmPalette.crimson600.withValues(alpha: 0.35)),
                      ),
                      child: const Row(
                        children: <Widget>[
                          Icon(Icons.warning_amber_outlined,
                              size: 14, color: HelmPalette.crimson600),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              "Le compte est bloqué. Contactez l'administration.",
                              style: TextStyle(
                                fontSize: 11,
                                color: HelmPalette.crimson600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // ── 5. Paiement en ligne (FedaPay — montant libre + FIFO) ──
          if (balance > 0) ...<Widget>[
            _paymentSection(balance, breakdowns, feeArrears),
            const SizedBox(height: 12),
          ],

          // ── 6. Historique des paiements ──
          _collapseCard(
            icon: Icons.schedule,
            iconColor: HelmPalette.navySite,
            title: 'Historique des paiements (${transactions.length})',
            trailing: const SizedBox.shrink(),
            expanded: _showHistory,
            onToggle: () => setState(() => _showHistory = !_showHistory),
            child: transactions.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                    child: Column(
                      children: <Widget>[
                        const Icon(Icons.receipt_long_outlined,
                            size: 30, color: HelmPalette.borderInput),
                        const SizedBox(height: 6),
                        const Text(
                          'Aucun paiement enregistré',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700),
                        ),
                        Text(
                          'Les reçus de paiement apparaîtront ici dès le premier versement.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.9)),
                        ),
                      ],
                    ),
                  )
                : Column(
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

  // ═════════════════════════════════════════════════════════════════════
  // Cartes de section
  // ═════════════════════════════════════════════════════════════════════

  Widget _sectionCard({
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 15, color: HelmPalette.navySite),
                const SizedBox(width: 7),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: child,
          ),
        ],
      ),
    );
  }

  Widget _collapseCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required Widget trailing,
    required bool expanded,
    required VoidCallback onToggle,
    required Widget child,
    Color? borderColor,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        border: Border.all(
            color: borderColor ?? HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(HelmRadius.card),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 15, color: iconColor),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                  ),
                  trailing,
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: const Icon(Icons.expand_more,
                        size: 18, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            const Divider(height: 1),
            child,
          ],
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // Détail des frais — ligne d'un frais (parité web breakdowns.map)
  // ═════════════════════════════════════════════════════════════════════

  Widget _feeRow(Map<String, dynamic> b) {
    final num standard = _num(b['standardAmount']);
    final num adjusted = _num(b['adjustedAmount']);
    final num paid = _num(b['paidAmount']);
    final num remaining = _num(b['remainingAmount']);
    final bool hasOverride = b['hasOverride'] == true;
    final num reduction = _num(b['reductionAmount']);
    final num reductionPct = _num(b['reductionPercentage']);
    final num overrideAmount = _num(b['overrideCustomAmount']);
    final String? reason = (b['overrideReason'] ?? '').toString().isEmpty
        ? null
        : (b['overrideReason'] ?? '').toString();
    final Color typeColor = feeTypeColor(b['feeType']?.toString());
    double ratio = 0;
    if (adjusted > 0) {
      ratio = (paid / adjusted).toDouble();
      if (ratio > 1) ratio = 1;
      if (ratio < 0) ratio = 0;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Ligne 1 : nom + badges (type coloré · obligatoire · −X%)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      (b['feeName'] ?? b['feeTypeLabel'] ?? 'Frais').toString(),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: typeColor,
                        borderRadius: BorderRadius.circular(HelmRadius.chip),
                      ),
                      child: Text(
                        (b['feeTypeLabel'] ??
                                b['customFeeTypeLabel'] ??
                                b['feeType'] ??
                                '')
                            .toString()
                            .toUpperCase(),
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (b['isMandatory'] == true)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: HelmPalette.mist,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                        ),
                        child: const Text(
                          'Obligatoire',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    'Restant',
                    style: TextStyle(
                        fontSize: 9,
                        color: HelmPalette.graphite500.withValues(alpha: 0.9)),
                  ),
                  Text(
                    fmtMoney(remaining),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: remaining > 0
                          ? HelmPalette.crimson600
                          : HelmPalette.emeraldDeep,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Ligne 2 : montant standard (barré si personnalisation)
          Row(
            children: <Widget>[
              Text('Montant standard : ',
                  style: TextStyle(
                      fontSize: 10.5,
                      color:
                          HelmPalette.graphite500.withValues(alpha: 0.95))),
              Text(
                fmtMoney(standard),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: hasOverride
                      ? HelmPalette.graphite500
                      : HelmPalette.graphite700,
                  decoration: hasOverride
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                ),
              ),
            ],
          ),
          // Ligne 3 : bloc Personnalisation appliquée (or — parité web)
          if (hasOverride) ...<Widget>[
            const SizedBox(height: 7),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: kFeeGold.withValues(alpha: 0.10),
                border: Border.all(color: kFeeGold.withValues(alpha: 0.40)),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.trending_down,
                          size: 14, color: kFeeGold),
                      const SizedBox(width: 5),
                      const Expanded(
                        child: Text(
                          'Personnalisation appliquée',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: kFeeGold,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                        ),
                        child: Text(
                          '-$reductionPct%',
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  RichText(
                    text: TextSpan(
                      style: TextStyle(
                          fontSize: 10.5,
                          color:
                              HelmPalette.graphite500.withValues(alpha: 0.98)),
                      children: <TextSpan>[
                        const TextSpan(text: 'Réduction : '),
                        TextSpan(
                          text: fmtMoney(reduction),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.crimson600,
                          ),
                        ),
                        TextSpan(
                          text:
                              ' ($reductionPct% du montant standard)',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  RichText(
                    text: TextSpan(
                      style: TextStyle(
                          fontSize: 10.5,
                          color:
                              HelmPalette.graphite500.withValues(alpha: 0.98)),
                      children: <TextSpan>[
                        const TextSpan(text: 'Nouveau montant : '),
                        TextSpan(
                          text: fmtMoney(overrideAmount),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: kFeeGold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (reason != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Divider(
                        height: 8,
                        color: HelmPalette.graphite500.withValues(alpha: 0.25)),
                    Text(
                      'Motif : $reason',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.98),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          // Ligne 4 : progression du paiement
          if (paid > 0) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(HelmRadius.pill),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 5,
                      backgroundColor: HelmPalette.mist,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                          HelmPalette.emeraldDeep),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${fmtAmount(paid)} / ${fmtAmount(adjusted)}',
                  style: TextStyle(
                    fontSize: 10,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // Arriérés — ligne d'une année (parité web feeArrears.map)
  // ═════════════════════════════════════════════════════════════════════

  Widget _arrearRow(Map<String, dynamic> a, int idx) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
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
                  color: Color(0xFFFEE2E2),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${idx + 1}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFDC2626),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Année ${(a['academicYearName'] ?? 'Année précédente').toString()}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 30),
            child: Column(
              children: <Widget>[
                _arrearLine('Frais dus cette année-là',
                    fmtMoney(_num(a['totalDue'])), HelmPalette.graphite700),
                _arrearLine('Montant payé', fmtMoney(_num(a['totalPaid'])),
                    HelmPalette.emeraldDeep),
                Container(
                  margin: const EdgeInsets.only(top: 3),
                  padding: const EdgeInsets.only(top: 3),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: HelmPalette.borderLight,
                        width: 0.7,
                      ),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'Restant à payer',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.crimson600,
                          ),
                        ),
                      ),
                      Text(
                        fmtMoney(_num(a['balanceDue'])),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.crimson600,
                        ),
                      ),
                    ],
                  ),
                ),
                if ((a['notes'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'Note : ${(a['notes'] ?? '').toString()}',
                      style: TextStyle(
                        fontSize: 10,
                        fontStyle: FontStyle.italic,
                        color:
                            HelmPalette.graphite500.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _arrearLine(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.95)),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _recapRow(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                  fontSize: 12, color: HelmPalette.graphite500),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // Paiement en ligne — montant libre + FIFO (parité web Section 4)
  // ═════════════════════════════════════════════════════════════════════

  Widget _paymentSection(
    num balance,
    List<Map<String, dynamic>> breakdowns,
    List<Map<String, dynamic>> feeArrears,
  ) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int idx = clampIdx(
        ref.watch(selectedChildIndexProvider) ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final num amount = num.tryParse(_amountCtrl.text.replaceAll(',', '')) ?? 0;
    final List<({String label, num amount})> fifo =
        _fifoAllocations(amount, breakdowns, feeArrears);
    final num overflow = amount - fifo.fold<num>(0, (num s, e) => s + e.amount);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[HelmPalette.navySite, HelmPalette.blueSite],
              ),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(HelmRadius.card),
                topRight: Radius.circular(HelmRadius.card),
              ),
            ),
            child: const Row(
              children: <Widget>[
                Icon(Icons.credit_card, size: 15, color: Colors.white),
                SizedBox(width: 7),
                Text(
                  'Paiement en ligne',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Montant à payer (FCFA)',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite500.withValues(alpha: 0.98),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: false),
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w700),
                        decoration: InputDecoration(
                          hintText: fmtAmount(balance),
                          hintStyle: TextStyle(
                              fontSize: 12.5,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.55)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 9),
                          enabledBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(HelmRadius.field),
                            borderSide:
                                const BorderSide(color: HelmPalette.borderLight),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(HelmRadius.field),
                            borderSide: const BorderSide(
                                color: HelmPalette.navySite, width: 1.4),
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                      onTap: () {
                        setState(() {
                          _amountCtrl.text =
                              balance.truncate().toString();
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          border:
                              Border.all(color: HelmPalette.borderLight),
                          borderRadius:
                              BorderRadius.circular(HelmRadius.field),
                          color: HelmPalette.cloud,
                        ),
                        child: const Text(
                          'Tout',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Saisissez le montant que vous souhaitez payer. Paiement sécurisé via FedaPay.',
                  style: TextStyle(
                    fontSize: 10,
                    color: HelmPalette.graphite500.withValues(alpha: 0.8),
                  ),
                ),
                // Aperçu de répartition FIFO
                if (amount > 0 && fifo.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: HelmPalette.blue500.withValues(alpha: 0.07),
                      border: Border.all(
                          color:
                              HelmPalette.blue500.withValues(alpha: 0.35)),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Répartition du paiement :',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navySite,
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final ({String label, num amount}) a in fifo)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    a.label,
                                    style: const TextStyle(
                                        fontSize: 10,
                                        color: HelmPalette.navySite),
                                  ),
                                ),
                                Text(
                                  fmtMoney(a.amount),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.blueSite,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (overflow > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              children: <Widget>[
                                const Expanded(
                                  child: Text(
                                    'Excédent',
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: HelmPalette.graphite500),
                                  ),
                                ),
                                Text(
                                  fmtMoney(overflow),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite500
                                        .withValues(alpha: 0.95),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                GradientButton(
                  label: amount > 0 ? 'Payer ${fmtMoney(amount)}' : 'Payer',
                  icon: Icons.payment_outlined,
                  onPressed: (amount <= 0 || amount > balance)
                      ? null
                      : () => _startPayment(
                            amount: amount,
                            balance: balance,
                            child: child,
                          ),
                  height: 44,
                ),
                if (amount > balance)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Le montant ne peut pas dépasser le restant à payer.',
                      style: TextStyle(
                        fontSize: 10,
                        color: HelmPalette.crimson600.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Aperçu FIFO — miroir FifoPreview du web : arriérés d'abord (plus ancien
  /// d'abord), puis les frais par ordre de priorité INSCRIPTION → OTHER.
  List<({String label, num amount})> _fifoAllocations(
    num amount,
    List<Map<String, dynamic>> breakdowns,
    List<Map<String, dynamic>> arrears,
  ) {
    final List<Map<String, dynamic>> sorted = <Map<String, dynamic>>[
      ...breakdowns,
    ]..sort((Map<String, dynamic> a, Map<String, dynamic> b) {
        final int ia = kFifoPriority.indexOf(a['feeType']?.toString() ?? '');
        final int ib = kFifoPriority.indexOf(b['feeType']?.toString() ?? '');
        return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
      });

    num remaining = amount;
    final List<({String label, num amount})> out =
        <({String label, num amount})>[];

    for (final Map<String, dynamic> a in arrears) {
      if (remaining <= 0) break;
      final num due = _num(a['balanceDue']);
      final num alloc = remaining < due ? remaining : due;
      if (alloc > 0) {
        out.add((
          label: 'Arriéré ${(a['academicYearName'] ?? '')}',
          amount: alloc,
        ));
        remaining -= alloc;
      }
    }
    for (final Map<String, dynamic> b in sorted) {
      if (remaining <= 0) break;
      final num rem = _num(b['remainingAmount']);
      final num alloc = remaining < rem ? remaining : rem;
      if (alloc > 0) {
        out.add((
          label: (b['feeName'] ?? 'Frais').toString(),
          amount: alloc,
        ));
        remaining -= alloc;
      }
    }
    return out;
  }

  // ═════════════════════════════════════════════════════════════════════
  // Flux de paiement FedaPay (mobile) — checkout-link → navigateur → suivi
  // ═════════════════════════════════════════════════════════════════════

  Future<void> _startPayment({
    required num amount,
    required num balance,
    required Map<String, dynamic> child,
  }) async {
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final String accountId = (_breakdown['accountId'] ?? '').toString();
    if (yearId == null || yearId.isEmpty) {
      _snack('Année scolaire introuvable', error: true);
      return;
    }
    if (accountId.isEmpty) {
      _snack('Compte élève introuvable — contactez l\u2019administration.',
          error: true);
      return;
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => const Dialog(
        backgroundColor: Colors.white,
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
              Text('Préparation du paiement…',
                  style: TextStyle(
                      fontSize: 12.5, color: HelmPalette.graphite700)),
            ],
          ),
        ),
      ),
    );

    String? paymentUrl;
    String? reference;
    try {
      final Map<String, dynamic> link = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).fedapayCheckoutLink(<String, dynamic>{
        'amount': amount,
        'studentAccountId': accountId,
        'academicYearId': yearId,
        'studentFirstName': (child['firstName'] ?? '').toString(),
        'studentLastName': (child['lastName'] ?? '').toString(),
        'studentMatricule': (child['matricule'] ?? '').toString(),
      });
      paymentUrl = (link['paymentUrl'] ?? '').toString();
      reference = (link['reference'] ?? '').toString();
    } on ApiException catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      _snack(e.message, error: true);
      return;
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      _snack('Impossible de préparer le paiement. Réessayez dans un instant.',
          error: true);
      return;
    }
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (paymentUrl.isEmpty) {
      _snack('Lien de paiement indisponible. Réessayez.', error: true);
      return;
    }

    final bool opened = await launchUrl(
      Uri.parse(paymentUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!mounted) return;
    if (!opened) {
      _snack("Impossible d'ouvrir la page de paiement FedaPay.", error: true);
      return;
    }
    _followPayment(reference: reference, amount: amount);
  }

  /// Suivi du paiement : polling GET :reference/status toutes les 4 s
  /// (≤ 3 min). « approved » → succès + rechargement ; la transaction est
  /// créée côté serveur via le webhook FedaPay (parité web).
  Future<void> _followPayment({
    required String? reference,
    required num amount,
  }) async {
    if (reference == null || reference.isEmpty) {
      _snack('Paiement ouvert — référence indisponible pour le suivi.',
          error: true);
      return;
    }
    bool confirmed = false;
    bool refused = false;
    // ⭐ Garde anti-double-polling : le builder du StatefulBuilder est
    //    réexécuté à chaque setState — le polling ne doit démarrer qu'une fois.
    bool pollStarted = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogCtx) => StatefulBuilder(
        builder: (BuildContext dialogCtx, void Function(VoidCallback) setD) {
          // Démarrage du polling (une seule fois, au premier build).
          if (!pollStarted) {
            pollStarted = true;
            Future<void>.microtask(() async {
              final ParentRepository repo = ParentRepository(
                ref.read(apiClientProvider).dio,
              );
              for (int i = 0; i < 45; i++) {
                await Future<void>.delayed(const Duration(seconds: 4));
                try {
                  final Map<String, dynamic> st =
                      await repo.fedapayStatus(reference);
                  final String status = (st['status'] ?? '').toString();
                  if (status == 'approved') {
                    confirmed = true;
                  } else if (status == 'declined' ||
                      status == 'cancelled') {
                    refused = true;
                  }
                } catch (_) {
                  // Transient réseau — on continue le polling.
                }
                if (confirmed || refused) break;
                if (!dialogCtx.mounted) return;
                setD(() {});
              }
              if (!dialogCtx.mounted) return;
              Navigator.of(dialogCtx, rootNavigator: true).pop();
            });
          }

          return Dialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(HelmRadius.dialog),
            ),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!confirmed && !refused) ...<Widget>[
                    const SizedBox(
                      width: 34,
                      height: 34,
                      child: CircularProgressIndicator(strokeWidth: 2.6),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Paiement en cours',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Finalisez le paiement dans la fenêtre FedaPay.\n'
                      'Référence : $reference',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color:
                            HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ] else ...<Widget>[
                    Icon(
                      confirmed
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      size: 40,
                      color: confirmed
                          ? HelmPalette.emeraldDeep
                          : HelmPalette.crimson600,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      confirmed ? 'Paiement confirmé' : 'Paiement non abouti',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: confirmed
                            ? HelmPalette.emeraldDeep
                            : HelmPalette.crimson600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      confirmed
                          ? 'Montant ${fmtMoney(amount)} — le reçu apparaîtra '
                              "dans l'historique des paiements."
                          : 'Référence $reference — si vous avez payé, le reçu '
                              "apparaîtra dès enregistrement par l'école.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color:
                            HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () =>
                        Navigator.of(dialogCtx, rootNavigator: true).pop(),
                    child: const Text(
                      'Fermer',
                      style: TextStyle(color: HelmPalette.navySite),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (confirmed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Paiement confirmé — reçu enregistré.'),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
    }
    _load();
  }

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? HelmPalette.crimson600 : HelmPalette.navySite,
    ));
  }

  // ═════════════════════════════════════════════════════════════════════
  // Historique — ligne transaction (montant, date · méthode · n° reçu)
  // ═════════════════════════════════════════════════════════════════════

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
      case 'WIRE':
        return 'Virement';
      case 'CHECK':
        return 'Chèque';
      case 'CARD':
        return 'Carte bancaire';
      case 'FEDAPAY':
      case 'FEEXPAY':
        return 'FedaPay';
      case 'ONLINE':
        return 'Paiement en ligne';
      default:
        return m ?? 'Paiement';
    }
  }

  // ═════════════════════════════════════════════════════════════════════
  // Reçu (bottom sheet détail mis en forme) — inchangé (parité web reçu)
  // ═════════════════════════════════════════════════════════════════════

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
        child: const Padding(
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
                  style: TextStyle(
                      fontSize: 12.5, color: HelmPalette.graphite700)),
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
        // ⭐ fix modale : Column fixe potentiellement longue → rendue
        //    scrollable avec plafond de hauteur (boutons toujours visibles).
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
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
    //    portail parent web), téléchargé authentifié puis partagé.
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

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/official_icons.dart'; // ⭐ icônes officielles WhatsApp/Gmail/SMS/HelmConnect (miroir web)
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Encaissements » du module Finances & Économat — réplique 1:1 du
// web TransactionsContent.tsx (+ NewPaymentModal.tsx pour la création,
// GeneralFeePaymentModal.tsx pour l'encaissement dédié frais généraux,
// ShopSalesSection.tsx pour la section ventes boutique).
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET  /finance/transactions?academicYearId=&page=&limit=[&feeType=GENERAL]
//  • GET  /finance/accounts?academicYearId=&exportAll=true
//         (sélecteur d'élèves du modal de paiement — route NestJS réelle,
//         le BFF web réécrit /api/finance/student-accounts vers cette route)
//  • GET  /school-levels                          (filtre niveau)
//  • GET  /classes?academicYearId=&limit=100&page=… (filtre classe — miroir
//         paginé du BFF web /api/all-classes, absent de NestJS)
//  • GET  /finance/cash-registers?isActive=true&isOpen=true
//  • GET  /finance/fee-structures?feeType=GENERAL&isActive=true&academicYearId=
//         (frais généraux « à la carte »)
//  • POST /finance/transactions                   (encaissement standard)
//  • POST /finance/transactions                   {targetFeeType:'GENERAL'}
//         (encaissement dédié frais généraux — même endpoint, champ cible)
//  • GET  /finance/transactions/:id/receipt.pdf   (URL du reçu)
//  • POST /finance/transactions/:id/resend        {channels:[...]}
//  • GET  /finance/transactions/:id/whatsapp-link (lien wa.me)
//  • GET  /finance/shop-sales?academicYearId=     (ventes boutique)
//
// Écarts assumés (aucun package hors pubspec) :
//  • exports Excel/PDF (générés côté client ou blob Puppeteer) : non
//    répliqués, aucun package xlsx/pdf autorisé ;
//  • widget checkout Fedapay (JS navigateur) : option visible mais
//    encaissement en ligne refusé avec un message explicite ;
//  • panier boutique multi-action (ShopCartSection) : non porté — le flux
//    boutique est un module à part ; les ventes restent consultables
//    (section « Ventes boutique ») ;
//  • PDF reçus : liens affichés avec « Copier le lien » (pas de visionneuse).
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kMoney = NumberFormat.decimalPattern('fr');
final DateFormat _kDateFmt = DateFormat('dd/MM/yyyy');
final DateFormat _kTimeFmt = DateFormat('HH:mm');

String _fmtMoney(num? v) => '${_kMoney.format(v ?? 0)} F CFA';

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kDateFmt.format(d);
}

String _fmtTime(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kTimeFmt.format(d);
}

String _fmtDateTime(String? iso) {
  final String d = _fmtDate(iso);
  final String t = _fmtTime(iso);
  if (d.isEmpty) return '';
  return t.isEmpty ? d : '$d $t';
}

Map<String, dynamic> _m(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const <dynamic>[];
String _s(dynamic v) => v == null ? '' : v.toString();
double _d(dynamic v) =>
    v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);

/// Libellés des méthodes de paiement (METHOD_LABELS + PaymentMethodBadge web).
const Map<String, String> _kMethodLabels = <String, String>{
  'CASH': 'Espèces',
  'MOBILE_MONEY': 'Mobile Money',
  'WIRE': 'Virement',
  'FEDAPAY': 'FedaPay',
  'BANK': 'Banque',
  'CHECK': 'Chèque',
};

// ═══════════════════════════════════════════════════════════════════════════
// Helpers partagés de l'onglet — reçu PDF réel + ouverture externe wa.me.
// ═══════════════════════════════════════════════════════════════════════════

/// Télécharge le reçu PDF d'une transaction puis l'ENREGISTRE dans le
/// dossier Téléchargements public du téléphone — ⭐ 2026-12-14
/// « Télécharger » = fichier réel (ExportService.saveToDownloads).
Future<void> saveTxnReceipt(BuildContext context, _PaymentsRepo repo,
    String transactionId, String label) async {
  await ExportService.runWithLoader(
      context, 'Téléchargement du reçu…', 'Enregistré dans Téléchargements.',
      () async {
    final (Uint8List, String)? res = await repo.receiptBytes(transactionId);
    if (res == null) return false;
    return ExportService.saveToDownloads(
      bytes: res.$1,
      fileName: res.$2,
      shareText: label,
    );
  });
}

/// ⭐ 2026-12-12 — « VISUALISER » : aperçu PDF DANS l'app (miroir web).
Future<void> viewTxnReceipt(
    BuildContext context, _PaymentsRepo repo, String transactionId) async {
  ExportService.showExportLoader(context, 'Préparation de l\'aperçu…');
  final (Uint8List, String)? res = await repo.receiptBytes(transactionId);
  if (context.mounted) ExportService.hideExportLoader(context);
  if (res == null || res.$1.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        // ⭐ 2026-12-14 — message précis : receiptBytes ne renvoie que des
        //    octets validés « %PDF » ; null = serveur sans PDF exploitable.
        content: Text(
            'Reçu indisponible — le serveur n\'a pas renvoyé un PDF valide. '
            'Réessayez.'),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
    return;
  }
  await ExportService.viewPdfBytes(
      context: context, bytes: res.$1, fileName: res.$2);
}

/// ⭐ 2026-12-12 — « TÉLÉCHARGER » : fichier RÉEL dans Téléchargements
/// publics (explorateur de fichiers), miroir du navigateur web.
Future<void> downloadTxnReceipt(BuildContext context, _PaymentsRepo repo,
    String transactionId, String label) async {
  ExportService.showExportLoader(context, 'Téléchargement du reçu…');
  bool ok = false;
  try {
    final (Uint8List, String)? res = await repo.receiptBytes(transactionId);
    if (res != null && res.$1.isNotEmpty) {
      ok = await ExportService.saveToDownloads(
        bytes: res.$1,
        fileName: res.$2,
        shareText: label,
      );
    }
  } catch (_) {
    ok = false;
  }
  if (context.mounted) ExportService.hideExportLoader(context);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Reçu enregistré dans Téléchargements.'
          : 'Enregistrement impossible — vérifiez la mémoire du téléphone '
              'puis réessayez.'),
      backgroundColor: ok ? null : HelmPalette.crimson600,
    ));
  }
}

/// Ouvre un lien externe (wa.me…) dans l'app cible — false si impossible.
/// ⭐ 2026-12-12 — PLUS de gate `canLaunchUrl` (échouait sur Android 11+
/// sans `<queries>` → WhatsApp ne s'ouvrait jamais) : lancement direct.
Future<bool> launchExternalLink(String url) async {
  try {
    final Uri uri = Uri.parse(url);
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    try {
      return await launchUrl(Uri.parse(url), mode: LaunchMode.platformDefault);
    } catch (_) {
      return false;
    }
  }
}

class FinancePaymentsTab extends ConsumerStatefulWidget {
  const FinancePaymentsTab({super.key});

  @override
  ConsumerState<FinancePaymentsTab> createState() =>
      _FinancePaymentsTabState();
}

class _FinancePaymentsTabState extends ConsumerState<FinancePaymentsTab> {
  final _PaymentsRepo _repo = _PaymentsRepo(null);

  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _yearId = '';

  // Sous-onglets : « Tous les encaissements » | « Frais généraux »
  bool _generalTab = false;
  DateTime? _dateFrom;
  DateTime? _dateTo;

  int _page = 1;
  int _totalPages = 1;
  int _total = 0;
  List<_PayTxn> _txns = const <_PayTxn>[];

  // Section ventes boutique (échec silencieux).
  List<_ShopSale> _sales = const <_ShopSale>[];
  bool _salesExpanded = false;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final String? tenantYear =
        ref.read(authControllerProvider).tenant?.academicYearId;
    String year = (tenantYear != null && tenantYear.isNotEmpty) ? tenantYear : '';
    if (year.isEmpty) year = await _repo.activeYearId() ?? '';
    if (!mounted) return;
    setState(() => _yearId = year);
    _load();
    _loadSales();
  }

  Future<void> _load() async {
    if (_yearId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Aucune année académique active — veuillez sélectionner une année scolaire.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final _TxnPage? page = await _repo.transactions(
      academicYearId: _yearId,
      page: _page,
      limit: 25,
      generalOnly: _generalTab,
    );
    if (!mounted) return;
    if (page == null) {
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les transactions.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _txns = page.items;
      _total = page.total;
      _totalPages = page.totalPages;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _page >= _totalPages) return;
    setState(() => _loadingMore = true);
    final _TxnPage? page = await _repo.transactions(
      academicYearId: _yearId,
      page: _page + 1,
      limit: 25,
      generalOnly: _generalTab,
    );
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      if (page != null) {
        _page = _page + 1;
        _txns = <_PayTxn>[..._txns, ...page.items];
        _totalPages = page.totalPages;
      }
    });
  }

  Future<void> _loadSales() async {
    final List<_ShopSale> sales = await _repo.shopSales(_yearId);
    if (!mounted) return;
    setState(() => _sales = sales);
  }

  List<_PayTxn> get _filteredByDate {
    if (_dateFrom == null && _dateTo == null) return _txns;
    return _txns.where((_PayTxn t) {
      final DateTime? d = DateTime.tryParse(t.createdAt);
      if (d == null) return false;
      if (_dateFrom != null && d.isBefore(_dateFrom!)) return false;
      if (_dateTo != null) {
        final DateTime end = DateTime(
            _dateTo!.year, _dateTo!.month, _dateTo!.day, 23, 59, 59);
        if (d.isAfter(end)) return false;
      }
      return true;
    }).toList();
  }

  void _toast(String title, {String? desc, bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(desc == null || desc.isEmpty ? title : '$title\n$desc',
            style: const TextStyle(fontSize: 12.5, height: 1.35)),
        backgroundColor:
            error ? HelmPalette.crimson600 : HelmPalette.graphite900,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── Feuilles d'action ───────────────────────────────────────────────────

  void _openNewPayment() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _NewPaymentSheet(
          repo: _repo,
          yearId: _yearId,
          onDone: () {
            _load();
            _loadSales();
          },
        ),
      ),
    );
  }

  void _openGeneralPayment() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _GeneralFeeSheet(
          repo: _repo,
          yearId: _yearId,
          onDone: () {
            // Bascule automatique sur le sous-onglet « Frais généraux »
            // + rafraîchissement (comportement web handleGeneralSuccess).
            setState(() => _generalTab = true);
            _load();
            _loadSales();
          },
        ),
      ),
    );
  }

  Future<void> _resend(_PayTxn t, List<String> channels, String channelLabel) async {
    try {
      final Map<String, dynamic> r = await _repo.resendReceipt(t.id, channels);
      final Map<String, dynamic> s = _m(r['channels']?[channelLabel]);
      final String status = _s(s['status']);
      if (status == 'skipped') {
        if (channelLabel == 'sms') {
          _toast('Contact manquant',
              desc: _s(s['reason'] ?? s['error'] ?? 'Aucun téléphone parent'),
              error: true);
        } else {
          _toast('Contact manquant', desc: _s(s['reason']), error: true);
        }
      } else if (status == 'failed') {
        if (channelLabel == 'sms') {
          _toast('Échec d\u2019envoi SMS',
              desc: _s(s['error'] ??
                  'Échec de l\u2019envoi SMS (vérifiez la configuration Termii : SMS_PROVIDER=termii + TERMII_API_KEY)'),
              error: true);
        } else {
          _toast('Échec d\u2019envoi',
              desc: _s(s['error'] ?? 'Échec de l\u2019envoi'), error: true);
        }
      } else if (channelLabel == 'helm_connect') {
        _toast('Reçu envoyé',
            desc:
                'Helm Connect envoyé au parent${_s(s['to']).isNotEmpty ? ' (conv ${_s(s['to']).substring(0, _s(s['to']).length < 8 ? _s(s['to']).length : 8)}...)' : ''}');
      } else {
        _toast('Reçu envoyé',
            desc:
                '$channelLabel envoyé${_s(s['to']).isNotEmpty ? ' à ${_s(s['to'])}' : ''}');
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  Future<void> _whatsappMenu(_PayTxn t) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _ActionSheet(
        title: 'Envoyer le reçu par WhatsApp',
        options: <_SheetOption>[
          _SheetOption(
            icon: Icons.chat_bubble_outline,
            // ⭐ 2026-12-12 — VRAIE icône WhatsApp officielle (miroir web).
            customIcon: OfficialIcons.whatsapp(size: 17),
            label: 'Envoi rapide (lien)',
            color: const Color(0xFF059669),
            onTap: () async {
              Navigator.of(ctx).pop();
              try {
                final Map<String, dynamic> data = await _repo.whatsappLink(t.id);
                final String url = _s(data['url']);
                if (url.isEmpty) {
                  _toast('Pas de téléphone',
                      desc: 'Aucun numéro de parent trouvé.', error: true);
                  return;
                }
                if (!mounted) return;
                // Ouverture directe de WhatsApp (app native) — fallback :
                // feuille « copier » si l'appareil ne peut pas l'ouvrir.
                final bool opened = await launchExternalLink(url);
                if (!mounted) return;
                if (!opened) {
                  showModalBottomSheet<void>(
                    context: context,
                    backgroundColor: Colors.transparent,
                    builder: (BuildContext ctx2) => _LinkSheet(
                      title: 'WhatsApp — message pré-rempli',
                      url: url,
                      message: _s(data['message']),
                      phone: _s(data['phone']),
                    ),
                  );
                }
              } catch (e) {
                _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
              }
            },
          ),
          _SheetOption(
            icon: Icons.autorenew,
            label: 'Envoi auto (API)',
            color: const Color(0xFF4F46E5),
            onTap: () async {
              Navigator.of(ctx).pop();
              try {
                final Map<String, dynamic> r =
                    await _repo.resendReceipt(t.id, <String>['whatsapp']);
                final Map<String, dynamic> s = _m(r['channels']?['whatsapp']);
                final String status = _s(s['status']);
                if (status == 'blocked') {
                  _toast('WhatsApp bloqué (quota)',
                      desc:
                          '${_s(s['error'])} — envoyez le reçu par lien WhatsApp à la place.',
                      error: true);
                } else if (status == 'skipped') {
                  _toast('Contact manquant', desc: _s(s['reason']), error: true);
                } else if (status == 'failed') {
                  _toast('Échec d\u2019envoi',
                      desc: _s(s['error'] ?? 'Échec de l\u2019envoi'),
                      error: true);
                } else {
                  _toast('Reçu envoyé',
                      desc:
                          'WhatsApp envoyé${_s(s['to']).isNotEmpty ? ' à ${_s(s['to'])}' : ''}');
                }
              } catch (e) {
                _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
              }
            },
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Build
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (_loading && _txns.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 76, radius: 14),
            ),
        ],
      );
    }
    if (_error != null && _txns.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    final List<_PayTxn> visible = _filteredByDate;
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: () async {
        setState(() => _page = 1);
        await _load();
        _loadSales();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Sous-onglets (pills web) ──
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _subTabButton(
                    icon: Icons.monetization_on_outlined,
                    label: 'Tous les encaissements',
                    active: !_generalTab,
                    activeColor: HelmPalette.navy700,
                    onTap: () {
                      if (!_generalTab) return;
                      setState(() {
                        _generalTab = false;
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
                Expanded(
                  child: _subTabButton(
                    icon: Icons.layers,
                    label: 'Frais généraux',
                    active: _generalTab,
                    activeColor: const Color(0xFF4338CA),
                    onTap: () {
                      if (_generalTab) return;
                      setState(() {
                        _generalTab = true;
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_generalTab) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFC7D2FE)),
              ),
              child: const Text(
                'Encaissements imputés aux frais généraux uniquement. « Part frais généraux » = montant alloué à ces frais dans chaque encaissement ; le reste du reçu est imputé aux autres frais. Les soldes par élève se déduisent automatiquement dans l\u2019onglet « Frais généraux ».',
                style: TextStyle(
                    fontSize: 11, height: 1.45, color: Color(0xFF4338CA)),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // ── Barre d'outils : filtre période + boutons ──
          _buildToolbar(),
          const SizedBox(height: 10),
          // ── Liste des transactions ──
          if (visible.isEmpty)
            HelmCard(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: <Widget>[
                  Icon(
                    _generalTab ? Icons.layers : Icons.receipt_long,
                    size: 34,
                    color: const Color(0xFFCBD5E1),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _generalTab
                        ? 'Aucun encaissement de frais généraux pour l\u2019instant.'
                        : 'Aucune transaction enregistrée.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 13, color: Color(0xFF64748B)),
                  ),
                  if (_generalTab) ...<Widget>[
                    const SizedBox(height: 12),
                    GradientButton(
                      label: 'Encaisser des frais généraux',
                      icon: Icons.layers,
                      height: 40,
                      onPressed: _openGeneralPayment,
                      gradient: const LinearGradient(
                        colors: <Color>[Color(0xFF4F46E5), Color(0xFF4338CA)],
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Utilisez le bouton dédié : l\u2019encaissement sera imputé uniquement aux frais généraux de l\u2019élève et se déduira automatiquement dans l\u2019onglet « Frais généraux ».',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 10.5, color: Color(0xFF94A3B8)),
                    ),
                  ],
                ],
              ),
            )
          else ...<Widget>[
            ...visible.asMap().entries.map(
                  (MapEntry<int, _PayTxn> e) => FadeSlideIn(
                    delay: Duration(milliseconds: 25 * (e.key % 6)),
                    child: _TxnCard(
                      txn: e.value,
                      generalTab: _generalTab,
                      // ⭐ 2026-12-12 — VISUALISER = aperçu dans l'app ;
                      //    TÉLÉCHARGER = fichier dans Téléchargements publics.
                      onViewReceipt: () =>
                          viewTxnReceipt(context, _repo, e.value.id),
                      onDownloadReceipt: () => downloadTxnReceipt(
                          context,
                          _repo,
                          e.value.id,
                          'Reçu ${e.value.receiptNumber.isEmpty ? e.value.id : e.value.receiptNumber}'),
                      onEmail: () =>
                          _resend(e.value, <String>['email'], 'email'),
                      onSms: () => _resend(e.value, <String>['sms'], 'sms'),
                      onWhatsApp: () => _whatsappMenu(e.value),
                      onHelmConnect: () => _resend(
                          e.value, <String>['helm_connect'], 'helm_connect'),
                    ),
                  ),
                ),
          ],
          // ── Pagination « Charger plus » (params page/limit identiques) ──
          if (_totalPages > 1) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Affichage '
                  '${_total > 0 ? '1-${(_page * 25 < _total ? _page * 25 : _total)}' : '0'}'
                  ' sur $_total transaction(s) — page $_page/$_totalPages',
              style: const TextStyle(
                  fontSize: 11.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 8),
            if (_page < _totalPages)
              GradientButton(
                label: _loadingMore ? 'Chargement...' : 'Charger plus',
                icon: Icons.expand_more,
                loading: _loadingMore,
                onPressed: _loadingMore ? null : _loadMore,
                gradient: const LinearGradient(
                  colors: <Color>[Color(0xFF334155), Color(0xFF475569)],
                ),
              ),
          ],
          // ── Section ventes boutique (lien Boutique ↔ Finance) ──
          if (_sales.isNotEmpty) ...<Widget>[
            const SizedBox(height: 16),
            _shopSalesSection(),
          ],
        ],
      ),
    );
  }

  // ── Export Excel natif (miroir exportTransactionsToExcel web) ──────────
  Future<void> _exportTransactionsExcel() async {
    final List<_PayTxn> rows = _filteredByDate;
    if (rows.isEmpty) {
      _toast('Aucune donnée', desc: 'Aucun encaissement à exporter.', error: true);
      return;
    }
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      return FinanceExcelExports.transactions(
        rows: rows
            .map((_PayTxn t) => (
                  date: DateTime.tryParse(t.createdAt),
                  receipt: t.receiptNumber.isEmpty ? '—' : t.receiptNumber,
                  student: t.studentName.isEmpty ? '—' : t.studentName,
                  amount: t.amount,
                  method: t.paymentMethod.isEmpty ? '—' : t.paymentMethod,
                  type: t.type.isEmpty ? '—' : t.type,
                  generalShare: t.generalShare,
                ))
            .toList(),
      );
    });
  }

  // ── Export PDF natif (miroir exportTransactionsToPdf web) ────────────────
  Future<void> _exportTransactionsPdf() async {
    final List<_PayTxn> rows = _filteredByDate;
    if (rows.isEmpty) {
      _toast('Aucune donnée', desc: 'Aucun encaissement à exporter.', error: true);
      return;
    }
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      return FinancePdfExports.transactions(
        rows: rows
            .map((_PayTxn t) => (
                  date: DateTime.tryParse(t.createdAt),
                  receipt: t.receiptNumber.isEmpty ? '—' : t.receiptNumber,
                  student: t.studentName.isEmpty ? '—' : t.studentName,
                  amount: t.amount,
                  method: t.paymentMethod.isEmpty ? '—' : t.paymentMethod,
                  type: t.type.isEmpty ? '—' : t.type,
                  generalShare: t.generalShare,
                ))
            .toList(),
      );
    });
  }

  Widget _subTabButton({
    required IconData icon,
    required String label,
    required bool active,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: HelmMotion.fast,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: active
              ? <BoxShadow>[
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon,
                size: 14,
                color: active ? activeColor : const Color(0xFF64748B)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: active ? activeColor : const Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: <Widget>[
          // Filtre période (date → date)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.calendar_today,
                    size: 14, color: Color(0xFF64748B)),
                const SizedBox(width: 8),
                Expanded(
                  child: _dateButton(_dateFrom, 'Date de début',
                      (DateTime? d) {
                    setState(() => _dateFrom = d);
                  }),
                ),
                const Text('→',
                    style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
                const SizedBox(width: 6),
                Expanded(
                  child: _dateButton(_dateTo, 'Date de fin', (DateTime? d) {
                    setState(() => _dateTo = d);
                  }),
                ),
                if (_dateFrom != null || _dateTo != null)
                  InkWell(
                    onTap: () =>
                        setState(() {
                          _dateFrom = null;
                          _dateTo = null;
                        }),
                    child: const Icon(Icons.close,
                        size: 14, color: Color(0xFFDC2626)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (_generalTab) ...<Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Encaisser des frais généraux',
                    icon: Icons.layers,
                    height: 44,
                    onPressed: _openGeneralPayment,
                    gradient: const LinearGradient(
                      colors: <Color>[Color(0xFF4F46E5), Color(0xFF4338CA)],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                flex: _generalTab ? 1 : 2,
                child: GradientButton(
                  label: 'Nouveau paiement',
                  icon: Icons.add,
                  height: 44,
                  onPressed: _openNewPayment,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _filteredByDate.isEmpty ? null : _exportTransactionsExcel,
                  icon: const Icon(Icons.grid_on_outlined,
                      size: 16, color: Color(0xFF047857)),
                  label: const Text(
                    'Excel',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF047857),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFECFDF5),
                    side: const BorderSide(color: Color(0xFFA7F3D0)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _filteredByDate.isEmpty ? null : _exportTransactionsPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined,
                      size: 16, color: Color(0xFFB91C1C)),
                  label: const Text(
                    'PDF',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFEF2F2),
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dateButton(
      DateTime? value, String hint, void Function(DateTime?) onPick) {
    return InkWell(
      onTap: () async {
        final DateTime? picked = await showDatePicker(
          context: context,
          initialDate: value ?? DateTime.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          helpText: hint,
        );
        onPick(picked);
      },
      borderRadius: BorderRadius.circular(8),
      child: Text(
        value == null ? hint : _kDateFmt.format(value),
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          color: value == null
              ? const Color(0xFF94A3B8)
              : const Color(0xFF0F172A),
          fontWeight: value == null ? FontWeight.w400 : FontWeight.w600,
        ),
      ),
    );
  }

  // ── Section « Ventes boutique » (ShopSalesSection web) ──────────────────
  Widget _shopSalesSection() {
    final List<_ShopSale> displayed =
        _salesExpanded ? _sales : _sales.take(5).toList();
    final double totalRevenue = _sales.fold<double>(
        0, (double s, _ShopSale sale) => s + sale.totalAmount);
    final int multiActionCount =
        _sales.where((_ShopSale s) => s.isMultiAction).length;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFC4B5FD)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFFC4B5FD)),
                ),
                child: Text(
                    '${_sales.length} vente${_sales.length > 1 ? 's' : ''}',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF6D28D9))),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5F3FF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFFC4B5FD)),
                ),
                child: Text(
                    'Total : ${_fmtMoney(totalRevenue)}',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF6D28D9))),
              ),
              if (multiActionCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: Text(
                      '$multiActionCount reçu${multiActionCount > 1 ? 's' : ''} combiné${multiActionCount > 1 ? 's' : ''}',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF4338CA))),
                ),
            ],
          ),
          const SizedBox(height: 10),
          for (_ShopSale sale in displayed)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFAF5FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFDDD6FE)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          sale.saleNumber.isEmpty ? '—' : sale.saleNumber,
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                              color: Color(0xFF4C1D95)),
                        ),
                      ),
                      Text(_fmtMoney(sale.totalAmount),
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF4C1D95))),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${sale.customer.isEmpty ? '—' : sale.customer}'
                    ' · ${sale.itemsCount} article${sale.itemsCount > 1 ? 's' : ''}'
                    '${sale.itemsNames.isNotEmpty ? ' — ${sale.itemsNames}' : ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          border:
                              Border.all(color: const Color(0xFFD1D5DB)),
                        ),
                        child: Text(
                          sale.paymentMode == 'CASH'
                              ? 'Espèces'
                              : (sale.paymentMode.isEmpty
                                  ? '—'
                                  : sale.paymentMode),
                          style: const TextStyle(
                              fontSize: 9.5, color: Color(0xFF111827)),
                        ),
                      ),
                      const Spacer(),
                      Text(_fmtDate(sale.saleDate),
                          style: const TextStyle(
                              fontSize: 10.5, color: Color(0xFF64748B))),
                      const SizedBox(width: 8),
                      if (sale.isMultiAction)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border:
                                Border.all(color: const Color(0xFFC7D2FE)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.link,
                                  size: 9, color: Color(0xFF4338CA)),
                              SizedBox(width: 3),
                              Text('Reçu combiné',
                                  style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF4338CA))),
                            ],
                          ),
                        )
                      else
                        const Text('—',
                            style: TextStyle(
                                fontSize: 9.5, color: Color(0xFF94A3B8))),
                    ],
                  ),
                ],
              ),
            ),
          if (_sales.length > 5)
            Center(
              child: InkWell(
                onTap: () =>
                    setState(() => _salesExpanded = !_salesExpanded),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFC4B5FD)),
                  ),
                  child: Text(
                    _salesExpanded
                        ? 'Réduire'
                        : 'Tout voir (${_sales.length})',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF6D28D9)),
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
// Carte transaction — colonnes web (Reçu, Élève, Montant, Part frais
// généraux, Méthode, Type, Date, Actions)
// ═══════════════════════════════════════════════════════════════════════════
class _TxnCard extends StatelessWidget {
  const _TxnCard({
    required this.txn,
    required this.generalTab,
    required this.onViewReceipt,
    required this.onDownloadReceipt,
    required this.onEmail,
    required this.onSms,
    required this.onWhatsApp,
    required this.onHelmConnect,
  });

  final _PayTxn txn;
  final bool generalTab;
  final VoidCallback onViewReceipt;

  /// ⭐ 2026-12-12 — « Télécharger » DISTINCT de « Visualiser ».
  final VoidCallback onDownloadReceipt;
  final VoidCallback onEmail;
  final VoidCallback onSms;
  final VoidCallback onWhatsApp;
  final VoidCallback onHelmConnect;

  @override
  Widget build(BuildContext context) {
    final bool isReversal = txn.type == 'REVERSAL';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: HelmCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    txn.receiptNumber.isEmpty ? '—' : txn.receiptNumber,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                        color: Color(0xFF334155)),
                  ),
                ),
                // Badge Type — exact du web (REVERSAL = destructive).
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isReversal
                        ? const Color(0xFFDC2626)
                        : HelmPalette.navy600,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isReversal ? 'Annulation' : 'Paiement',
                    style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              txn.studentName.isEmpty ? '—' : txn.studentName,
              style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A)),
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(_fmtMoney(txn.amount),
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A))),
                      if (generalTab) ...<Widget>[
                        Text(_fmtMoney(txn.generalShare),
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4338CA))),
                        if (txn.generalFeeNames.isNotEmpty)
                          Text(
                            txn.generalFeeNames.join(', '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9.5, color: Color(0xFF64748B)),
                          ),
                      ],
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    // Badge méthode (outline, comme le web).
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border:
                            Border.all(color: const Color(0xFFD1D5DB)),
                      ),
                      child: Text(
                        _kMethodLabels[txn.paymentMethod] ??
                            (txn.paymentMethod.isEmpty
                                ? '—'
                                : txn.paymentMethod),
                        style: const TextStyle(
                            fontSize: 10, color: Color(0xFF111827)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(_fmtDate(txn.createdAt),
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF4B5563))),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                // ⭐ 2026-12-12 — Visualiser = aperçu PDF dans l'app ;
                //    Télécharger = fichier dans Téléchargements publics.
                _iconAction(Icons.visibility, 'Visualiser le reçu',
                    onTap: onViewReceipt),
                _iconAction(
                    Icons.download_outlined, 'Télécharger le reçu PDF',
                    onTap: onDownloadReceipt),
                _iconActionWith(OfficialIcons.gmail(size: 15),
                    'Envoyer par email', onTap: onEmail),
                _iconActionWith(
                    OfficialIcons.sms(size: 15), 'Envoyer par SMS (Termii)',
                    onTap: onSms),
                _iconActionWith(OfficialIcons.whatsapp(size: 15),
                    'Envoyer par WhatsApp',
                    onTap: onWhatsApp),
                _iconActionWith(OfficialIcons.helmConnect(size: 15),
                    'Envoyer par Helm Connect',
                    onTap: onHelmConnect),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconAction(IconData icon, String tooltip,
      {VoidCallback? onTap, Color color = const Color(0xFF475569)}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Icon(icon, size: 15, color: color),
        ),
      ),
    );
  }

  /// ⭐ 2026-12-12 — variante à icône OFFICIELLE (SVG WhatsApp/Gmail/SMS/
  /// Helm Connect, miroir web OfficialIcons.tsx).
  Widget _iconActionWith(Widget icon, String tooltip,
      {VoidCallback? onTap, Color color = const Color(0xFF475569)}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: icon,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille « Nouveau paiement » — champs exacts du NewPaymentModal web
// (mode standard : sélecteurs niveau/classe/élève + répartition + caisse)
// ═══════════════════════════════════════════════════════════════════════════
class _NewPaymentSheet extends ConsumerStatefulWidget {
  const _NewPaymentSheet({
    required this.repo,
    required this.yearId,
    required this.onDone,
  });

  final _PaymentsRepo repo;
  final String yearId;
  final VoidCallback onDone;

  @override
  ConsumerState<_NewPaymentSheet> createState() => _NewPaymentSheetState();
}

class _NewPaymentSheetState extends ConsumerState<_NewPaymentSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _tenderedCtrl = TextEditingController();
  final TextEditingController _referenceCtrl = TextEditingController();
  final Map<String, TextEditingController> _manualCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _generalCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _addOnCtrls =
      <String, TextEditingController>{};

  List<_LevelOpt> _levels = const <_LevelOpt>[];
  List<_ClassOpt2> _classes = const <_ClassOpt2>[];
  List<_PayAccount> _accounts = const <_PayAccount>[];
  List<_GeneralFeeStruct> _addOnCatalogue = const <_GeneralFeeStruct>[];
  List<_CashReg2> _registers = const <_CashReg2>[];

  String _selectedLevelId = '';
  String _selectedClassId = '';
  String _studentAccountId = '';
  bool _manualMode = false;
  String _paymentMethod = 'CASH';
  String _cashRegisterId = '';
  bool _loadingData = true;
  bool _submitting = false;
  bool _receiptDone = false;
  Map<String, dynamic>? _receipt;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _amountCtrl.dispose();
    _tenderedCtrl.dispose();
    _referenceCtrl.dispose();
    for (final TextEditingController c in _manualCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _generalCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _addOnCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _canUsePromoterCaisse {
    final String role =
        (ref.read(authControllerProvider).user?.role ?? '').toUpperCase();
    return const <String>[
      'PROMOTER',
      'PROMOTEUR',
      'PLATFORM_OWNER',
      'PLATFORM_SUPER_ADMIN',
      'SUPER_ADMIN',
    ].contains(role);
  }

  Future<void> _loadData() async {
    setState(() => _loadingData = true);
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      widget.repo.schoolLevels(),
      widget.repo.classes(widget.yearId),
      widget.repo.accountsForModal(widget.yearId),
      widget.repo.openCashRegisters(),
      widget.repo.generalFeeStructures(widget.yearId),
    ]);
    if (!mounted) return;
    final List<_CashReg2> regs = res[3] as List<_CashReg2>;
    final List<_CashReg2> filtered = _canUsePromoterCaisse
        ? regs
        : regs.where((_CashReg2 r) => r.code != 'FONDE').toList();
    String accueil = '';
    for (_CashReg2 r in filtered) {
      final String code = r.code.toLowerCase().trim();
      final String name = r.name.toLowerCase().trim();
      if (code == 'accueil' || name.contains('accueil')) {
        accueil = r.id;
        break;
      }
    }
    setState(() {
      _levels = res[0] as List<_LevelOpt>;
      _classes = res[1] as List<_ClassOpt2>;
      _accounts = res[2] as List<_PayAccount>;
      _registers = filtered;
      _addOnCatalogue = res[4] as List<_GeneralFeeStruct>;
      _cashRegisterId = accueil;
      _loadingData = false;
    });
  }

  // ── Lignes de frais (ordre de priorité backend) ─────────────────────────
  static const List<String> _priorityOrder = <String>[
    'INSCRIPTION',
    'REINSCRIPTION',
    'TUITION',
    'CANTEEN',
    'EXAMEN',
    'GENERAL',
    'OTHER',
  ];

  static const Map<String, String> _feeTypeLabels = <String, String>{
    'INSCRIPTION': 'Inscription',
    'REINSCRIPTION': 'Réinscription',
    'TUITION': 'Scolarité',
    'CANTEEN': 'Cantine',
    'EXAMEN': "Frais d'examen",
    'GENERAL': 'Frais généraux',
    'OTHER': 'Autre',
  };

  _PayAccount? get _selected {
    for (_PayAccount a in _accounts) {
      if (a.id == _studentAccountId) return a;
    }
    return null;
  }

  List<_FeeLine2> get _feeLines {
    final _PayAccount? a = _selected;
    if (a == null) return const <_FeeLine2>[];
    final List<_FeeLine2> lines = a.breakdowns
        .map((_Breakdown2 b) => _FeeLine2(
              id: b.id,
              name: b.name.isEmpty ? 'Frais' : b.name,
              feeType: b.feeType.isEmpty ? 'OTHER' : b.feeType,
              remaining: b.remainingAmount,
              feeStructureTotal: b.feeStructureTotal,
            ))
        .where((_FeeLine2 l) => l.remaining > 0)
        .toList();
    lines.sort((_FeeLine2 a, _FeeLine2 b) {
      final int ia = _priorityOrder.indexOf(a.feeType);
      final int ib = _priorityOrder.indexOf(b.feeType);
      return (ia == -1 ? 99 : ia) - (ib == -1 ? 99 : ib);
    });
    return lines;
  }

  List<_FeeLine2> get _generalLines =>
      _feeLines.where((_FeeLine2 l) => l.feeType == 'GENERAL').toList();
  List<_FeeLine2> get _standardLines =>
      _feeLines.where((_FeeLine2 l) => l.feeType != 'GENERAL').toList();

  // ── Sélecteur d'élèves : niveau + classe + recherche, débiteurs d'abord ──
  List<_PayAccount> get _filteredAccounts {
    List<_PayAccount> result = _accounts;
    if (_selectedLevelId.isNotEmpty) {
      final _LevelOpt? level = _levelById(_selectedLevelId);
      final String schoolLevelId = level?.schoolLevelId ?? _selectedLevelId;
      final Set<String> levelClassIds = _classes
          .where((_ClassOpt2 c) =>
              c.schoolLevelId == schoolLevelId ||
              (level != null && c.schoolLevelCode == level.code))
          .map((_ClassOpt2 c) => c.id)
          .toSet();
      result = result
          .where((_PayAccount a) =>
              a.enrollmentClassIds.any(levelClassIds.contains))
          .toList();
    }
    if (_selectedClassId.isNotEmpty) {
      result = result
          .where((_PayAccount a) =>
              a.enrollmentClassIds.contains(_selectedClassId))
          .toList();
    }
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      result = result
          .where((_PayAccount a) =>
              '${a.lastName} ${a.firstName} ${a.matricule}'
                  .toLowerCase()
                  .contains(q))
          .toList();
    }
    // Débiteurs d'abord (solde dû > 0), puis soldés/à crédit (web FIX).
    final List<_PayAccount> withDebt =
        result.where((_PayAccount a) => a.balance > 0).toList();
    final List<_PayAccount> withoutDebt =
        result.where((_PayAccount a) => a.balance <= 0).toList();
    return <_PayAccount>[...withDebt, ...withoutDebt];
  }

  _LevelOpt? _levelById(String id) {
    for (_LevelOpt l in _levels) {
      if (l.id == id) return l;
    }
    return null;
  }

  double _parse(String? v) {
    final double? n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    return (n == null || n < 0) ? 0 : n;
  }

  double get _amountNum => _parse(_amountCtrl.text);

  double get _generalAccountTotal {
    double total = 0;
    for (_FeeLine2 l in _generalLines) {
      total += _parse(_generalCtrls[l.id]?.text);
    }
    return total;
  }

  double get _addOnsTotal {
    double total = 0;
    for (_GeneralFeeStruct s in _selectedAddOns) {
      total += _parse(_addOnCtrls[s.id]?.text);
    }
    return total;
  }

  List<_GeneralFeeStruct> get _selectedAddOns => _addOnCatalogue
      .where((_GeneralFeeStruct s) => _parse(_addOnCtrls[s.id]?.text) > 0)
      .toList();

  double get _manualTotal {
    double total = 0;
    for (_FeeLine2 l in _standardLines) {
      total += _parse(_manualCtrls[l.id]?.text);
    }
    return total;
  }

  double get _feeAmountTotal => _manualMode
      ? _manualTotal + _generalAccountTotal + _addOnsTotal
      : _amountNum + _generalAccountTotal + _addOnsTotal;

  double get _tenderedNum => _parse(_tenderedCtrl.text);
  double get _changeGiven =>
      _tenderedNum > 0 ? (_tenderedNum - _feeAmountTotal) : 0;
  bool get _tenderedInsufficient =>
      _tenderedNum > 0 && _tenderedNum < _feeAmountTotal;

  List<({String name, double pay, String feeType, bool personalized})>
      get _previewLines {
    final List<
            ({String name, double pay, String feeType, bool personalized})>
        lines = <({String name, double pay, String feeType, bool personalized})>[];
    for (_FeeLine2 l in _generalLines) {
      final double pay = _parse(_generalCtrls[l.id]?.text);
      if (pay > 0) {
        lines.add((
          name: l.name,
          pay: pay,
          feeType: l.feeType,
          personalized: (l.feeStructureTotal - _initialOf(l.id)).abs() > 0.01,
        ));
      }
    }
    for (_GeneralFeeStruct s in _selectedAddOns) {
      final double pay = _parse(_addOnCtrls[s.id]?.text);
      if (pay > 0) {
        lines.add((
          name: '${s.name} (à la carte)',
          pay: pay,
          feeType: 'GENERAL',
          personalized: false,
        ));
      }
    }
    if (_manualMode) {
      for (_FeeLine2 l in _standardLines) {
        final double pay = _parse(_manualCtrls[l.id]?.text);
        if (pay > 0) {
          lines.add((
            name: l.name,
            pay: pay,
            feeType: l.feeType,
            personalized: (l.feeStructureTotal - _initialOf(l.id)).abs() > 0.01,
          ));
        }
      }
    } else {
      double remaining = _amountNum;
      if (remaining > 0) {
        for (_FeeLine2 l in _standardLines) {
          if (remaining <= 0) break;
          final double delta =
              remaining < l.remaining ? remaining : l.remaining;
          if (delta <= 0) continue;
          lines.add((
            name: l.name,
            pay: delta,
            feeType: l.feeType,
            personalized: (l.feeStructureTotal - _initialOf(l.id)).abs() > 0.01,
          ));
          remaining -= delta;
        }
      }
    }
    return lines;
  }

  double _initialOf(String breakdownId) {
    final _PayAccount? a = _selected;
    if (a == null) return 0;
    for (_Breakdown2 b in a.breakdowns) {
      if (b.id == breakdownId) return b.initialAmount;
    }
    return 0;
  }

  List<Map<String, dynamic>>? buildManualAllocations() {
    final List<Map<String, dynamic>> allocations = <Map<String, dynamic>>[];
    for (_FeeLine2 l in _generalLines) {
      final double pay = _parse(_generalCtrls[l.id]?.text);
      if (pay > 0) {
        allocations.add(<String, dynamic>{
          'accountBreakdownId': l.id,
          'amount': pay,
        });
      }
    }
    if (_manualMode) {
      for (_FeeLine2 l in _standardLines) {
        final double pay = _parse(_manualCtrls[l.id]?.text);
        if (pay > 0) {
          allocations.add(<String, dynamic>{
            'accountBreakdownId': l.id,
            'amount': pay,
          });
        }
      }
    }
    return allocations.isEmpty ? null : allocations;
  }

  List<Map<String, dynamic>>? buildGeneralFeeAddOns() {
    final List<Map<String, dynamic>> addOns = _selectedAddOns
        .map((_GeneralFeeStruct s) => <String, dynamic>{
              'feeStructureId': s.id,
              'amount': _parse(_addOnCtrls[s.id]?.text),
            })
        .where((Map<String, dynamic> a) => _d(a['amount']) > 0)
        .toList();
    return addOns.isEmpty ? null : addOns;
  }

  Future<void> _submit() async {
    setState(() => _error = null);
    if (_feeAmountTotal <= 0) {
      setState(() => _submitErrorFallback());
      return;
    }
    if (_studentAccountId.isEmpty) {
      setState(() => _error =
          'Sélectionnez un élève pour enregistrer le paiement.');
      return;
    }
    // Une ligne saisie ne peut pas dépasser son restant dû.
    for (_FeeLine2 l in _feeLines) {
      if (l.feeType == 'GENERAL' || _manualMode) {
        final double pay = l.feeType == 'GENERAL'
            ? _parse(_generalCtrls[l.id]?.text)
            : _parse(_manualCtrls[l.id]?.text);
        if (pay > l.remaining) {
          setState(() => _error =
              'Répartition invalide : « ${l.name} » — ${_fmtMoney(pay)} saisis pour un restant dû de ${_fmtMoney(l.remaining)}.');
          return;
        }
      }
    }
    for (_GeneralFeeStruct s in _selectedAddOns) {
      final double pay = _parse(_addOnCtrls[s.id]?.text);
      if (pay > s.totalAmount) {
        setState(() => _error =
            'Répartition invalide : « ${s.name} » — ${_fmtMoney(pay)} saisis pour un frais de ${_fmtMoney(s.totalAmount)}.');
        return;
      }
    }
    if (_paymentMethod == 'CASH' && _cashRegisterId.isEmpty) {
      setState(() => _error =
          'Sélectionnez une caisse ouverte pour les paiements en espèces.');
      return;
    }
    if (_paymentMethod == 'CASH' && _tenderedNum > 0 && _tenderedInsufficient) {
      setState(() => _error =
          'Le client a remis ${_fmtMoney(_tenderedNum)} mais le total à encaisser est ${_fmtMoney(_feeAmountTotal)}. Manquant : ${_fmtMoney(_feeAmountTotal - _tenderedNum)}.');
      return;
    }
    if (_paymentMethod == 'FEDAPAY') {
      setState(() => _error =
          'Les paiements en ligne Fedapay nécessitent le widget web. Utilisez le portail web ou encaissez en espèces.');
      return;
    }
    setState(() => _submitting = true);
    try {
      final List<Map<String, dynamic>>? manualAllocations = buildManualAllocations();
      final List<Map<String, dynamic>>? generalFeeAddOns =
          buildGeneralFeeAddOns();
      final Map<String, dynamic> payload = <String, dynamic>{
        'academicYearId': widget.yearId,
        'studentAccountId': _studentAccountId,
        'amount': _feeAmountTotal,
        'paymentMethod': _paymentMethod,
        if (_referenceCtrl.text.trim().isNotEmpty)
          'reference': _referenceCtrl.text.trim(),
        if (_cashRegisterId.isNotEmpty) 'cashRegisterId': _cashRegisterId,
        if (_paymentMethod == 'CASH' && _tenderedNum > 0) ...<String, dynamic>{
          'tenderedAmount': _tenderedNum,
          'changeGiven': _changeGiven > 0 ? _changeGiven : 0,
        },
        if (manualAllocations != null) 'manualAllocations': manualAllocations,
        if (generalFeeAddOns != null) 'generalFeeAddOns': generalFeeAddOns,
      };
      final Map<String, dynamic> result =
          await widget.repo.createPayment(payload);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _receipt = result;
        _receiptDone = true;
      });
      widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _ApiError.messageOf(e);
      });
    }
  }

  void _submitErrorFallback() {
    setState(() => _error =
        'Saisissez un montant de frais ou une répartition personnalisée.');
  }

  void _reset() {
    setState(() {
      _receipt = null;
      _receiptDone = false;
      _studentAccountId = '';
      _amountCtrl.clear();
      _tenderedCtrl.clear();
      _referenceCtrl.clear();
      _paymentMethod = 'CASH';
      _cashRegisterId = '';
      _manualMode = false;
      _error = null;
    });
    for (final TextEditingController c in _manualCtrls.values) {
      c.clear();
    }
    for (final TextEditingController c in _generalCtrls.values) {
      c.clear();
    }
    for (final TextEditingController c in _addOnCtrls.values) {
      c.clear();
    }
    _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: padBottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.94,
        maxChildSize: 0.96,
        minChildSize: 0.5,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text('Nouveau paiement',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                      ),
                      InkWell(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Icon(Icons.close,
                            size: 20, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _receiptDone
                      ? _buildReceipt(sc)
                      : _loadingData
                          ? ListView(
                              controller: sc,
                              padding: const EdgeInsets.all(16),
                              children: <Widget>[
                                for (int i = 0; i < 5; i++)
                                  const Padding(
                                    padding: EdgeInsets.only(bottom: 12),
                                    child: ShimmerBox(
                                        width: double.infinity,
                                        height: 60,
                                        radius: 12),
                                  ),
                              ],
                            )
                          : ListView(
                              controller: sc,
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              children: _buildForm(),
                            ),
                ),
                if (!_receiptDone && !_loadingData)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF1F5F9),
                      border: Border(
                          top: BorderSide(color: HelmPalette.borderLight)),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: HelmPalette.borderLight),
                              ),
                              child: const Text('Annuler',
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF334155))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: GradientButton(
                            label: _submitting
                                ? 'Enregistrement...'
                                : _feeAmountTotal > 0
                                    ? 'Encaisser ${_fmtMoney(_feeAmountTotal)}'
                                    : 'Valider paiement',
                            loading: _submitting,
                            onPressed:
                                _submitting ? null : () => _submit(),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ── Bandeau reçu après succès (lecture seule, comme le web) ────────────
  Widget _buildReceipt(ScrollController sc) {
    final Map<String, dynamic> r = _receipt ?? const <String, dynamic>{};
    final String receiptNumber = _s(r['receiptNumber']);
    final String receiptId = _s(r['id']);
    final String createdAt = _s(r['createdAt']).isEmpty
        ? DateTime.now().toIso8601String()
        : _s(r['createdAt']);
    return ListView(
      controller: sc,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFA7F3D0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.check_circle,
                      size: 18, color: Color(0xFF059669)),
                  SizedBox(width: 8),
                  Text('Paiement enregistré avec succès',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF064E3B))),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                  'N° reçu : ${receiptNumber.isEmpty ? '—' : receiptNumber}',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      color: Color(0xFF064E3B))),
              Text('Date/heure : ${_fmtDateTime(createdAt)}',
                  style: const TextStyle(
                      fontSize: 11.5, color: Color(0xFF047857))),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  GradientButton(
                    label: 'Télécharger PDF',
                    icon: Icons.download_outlined,
                    height: 36,
                    onPressed: receiptId.isEmpty
                        ? null
                        : () => downloadTxnReceipt(context, widget.repo,
                            receiptId,
                            'Reçu ${receiptNumber.isEmpty ? receiptId : receiptNumber}'),
                  ),
                  _chipAction('Email', Icons.mail_outline,
                      receiptId.isEmpty ? null : () => _resendChannel(receiptId, 'email')),
                  _chipAction('SMS', Icons.sms_outlined,
                      receiptId.isEmpty ? null : () => _resendChannel(receiptId, 'sms')),
                  // ⭐ 2026-12-12 — VRAIE icône WhatsApp officielle.
                  _chipAction('WhatsApp', null,
                      customIcon: OfficialIcons.whatsapp(size: 13),
                      receiptId.isEmpty ? null : () => _whatsappLink(receiptId)),
                  _chipAction('Helm Connect', Icons.support_agent,
                      receiptId.isEmpty ? null : () => _resendChannel(receiptId, 'helm_connect')),
                  _chipAction('Nouveau paiement', Icons.refresh, _reset),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: 'Fermer',
          height: 44,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  void _openLink(String title, String url) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) =>
          _LinkSheet(title: title, url: url, message: ''),
    );
  }

  Future<void> _resendChannel(String id, String channel) async {
    try {
      final Map<String, dynamic> r =
          await widget.repo.resendReceipt(id, <String>[channel]);
      final Map<String, dynamic> s = _m(r['channels']?[channel]);
      final String status = _s(s['status']);
      if (status == 'skipped') {
        _toast('Contact manquant',
            desc: _s(s['reason'] ?? s['error']), error: true);
      } else if (status == 'failed') {
        _toast('Échec d\u2019envoi', desc: _s(s['error']), error: true);
      } else if (channel == 'helm_connect') {
        _toast('Reçu envoyé',
            desc:
                'Helm Connect envoyé au parent${_s(s['to']).isNotEmpty ? ' (conv ${_s(s['to']).substring(0, _s(s['to']).length < 8 ? _s(s['to']).length : 8)}...)' : ''}');
      } else {
        _toast('Reçu envoyé',
            desc:
                'Reçu envoyé par $channel${_s(s['to']).isNotEmpty ? ' à ${_s(s['to'])}' : ''}');
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  Future<void> _whatsappLink(String id) async {
    try {
      final Map<String, dynamic> data = await widget.repo.whatsappLink(id);
      final String url = _s(data['url']);
      if (url.isEmpty) {
        _toast('Pas de téléphone',
            desc: 'Aucun numéro de parent trouvé.', error: true);
        return;
      }
      if (!mounted) return;
      // Ouverture directe de WhatsApp — fallback : feuille copier.
      final bool opened = await launchExternalLink(url);
      if (!mounted) return;
      if (!opened) {
        _openLink('WhatsApp — message pré-rempli', url);
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  void _toast(String title, {String? desc, bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(desc == null || desc.isEmpty ? title : '$title\n$desc',
            style: const TextStyle(fontSize: 12.5, height: 1.35)),
        backgroundColor:
            error ? HelmPalette.crimson600 : HelmPalette.graphite900,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _chipAction(String label, IconData? icon, VoidCallback? onTap,
      {Widget? customIcon}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFA7F3D0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // ⭐ 2026-12-12 — icône officielle SVG (WhatsApp) ou Material.
            if (customIcon != null)
              customIcon
            else if (icon != null)
              Icon(icon, size: 13, color: const Color(0xFF047857)),
            const SizedBox(width: 5),
            Text(label,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF064E3B))),
          ],
        ),
      ),
    );
  }

  // ── Formulaire ──────────────────────────────────────────────────────────
  List<Widget> _buildForm() {
    final _PayAccount? selected = _selected;
    final List<_FeeLine2> standardLines = _standardLines;
    final List<_FeeLine2> generalLines = _generalLines;
    final List<_PayAccount> filtered = _filteredAccounts;
    return <Widget>[
      // Sélecteurs niveau + classe (filtrage en cascade)
      Row(
        children: <Widget>[
          Expanded(
            child: _DropdownField(
              label: 'Niveau scolaire',
              value: _selectedLevelId,
              items: <MapEntry<String, String>>[
                const MapEntry<String, String>('Tous les niveaux', ''),
                for (_LevelOpt l in _levels)
                  MapEntry<String, String>(l.label, l.id),
              ],
              onChanged: (String v) => setState(() {
                _selectedLevelId = v;
                _selectedClassId = '';
              }),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _DropdownField(
              label: 'Classe',
              value: _selectedClassId,
              items: <MapEntry<String, String>>[
                const MapEntry<String, String>('Toutes les classes', ''),
                for (_ClassOpt2 c in _classesForLevel)
                  MapEntry<String, String>(c.name, c.id),
              ],
              onChanged: (String v) =>
                  setState(() => _selectedClassId = v),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _FieldLabel('Élève / Compte'),
      TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        decoration: _inputDeco('Rechercher par nom, prénom ou matricule...')
            .copyWith(prefixIcon: const Icon(Icons.search, size: 18)),
      ),
      const SizedBox(height: 6),
      _DropdownField(
        label: '',
        value: _studentAccountId,
        items: <MapEntry<String, String>>[
          if (filtered.isEmpty)
            const MapEntry<String, String>('Aucun élève trouvé', '')
          else
            for (_PayAccount a in filtered)
              MapEntry<String, String>(
                '${a.lastName} ${a.firstName}'
                '${a.matricule.isNotEmpty ? ' (${a.matricule})' : ''}'
                ' — Solde ${_fmtMoney(a.balance)}',
                a.id,
              ),
        ],
        onChanged: filtered.isEmpty
            ? null
            : (String v) => setState(() => _studentAccountId = v),
      ),
      if (filtered.isEmpty && (_selectedClassId.isNotEmpty || _searchCtrl.text.trim().isNotEmpty))
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            'Aucun élève ne correspond aux critères. Ajustez le filtre ou la recherche.',
            style: TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8)),
          ),
        ),
      if (selected != null && _feeLines.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        const _FieldLabel('Répartition du paiement'),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: _modeButton(
                  label: 'Cascade automatique',
                  icon: Icons.bolt,
                  active: !_manualMode,
                  activeColor: HelmPalette.navy700,
                  activeBorder: const Color(0xFFBFDBFE),
                  onTap: () => setState(() => _manualMode = false),
                ),
              ),
              Expanded(
                child: _modeButton(
                  label: 'Répartition personnalisée',
                  icon: Icons.tune,
                  active: _manualMode,
                  activeColor: const Color(0xFF6D28D9),
                  activeBorder: const Color(0xFFDDD6FE),
                  onTap: () => setState(() => _manualMode = true),
                ),
              ),
            ],
          ),
        ),
        Text(
          _manualMode
              ? 'Vous précisez le montant à imputer sur chaque ligne de frais — selon ce que le parent décide de payer maintenant (ex. inscription + uniforme, sans la scolarité).'
              : 'Le montant est imputé automatiquement : inscription → scolarité → annexes (+ frais généraux saisis ci-dessous).',
          style: const TextStyle(
              fontSize: 10.5, height: 1.4, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 10),
      ],
      if (!_manualMode && selected != null) ...<Widget>[
        _FieldLabel('Montant frais (XOF)'),
        TextField(
          controller: _amountCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: false),
          decoration: _inputDeco('0'),
        ),
      ],
      if (_manualMode && selected != null) ...<Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F3FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFDDD6FE)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  const Text('Répartition personnalisée',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF4C1D95))),
                  Text(
                      'Restant dû total : ${_fmtMoney(standardLines.fold<double>(0, (double s, _FeeLine2 l) => s + l.remaining))}',
                      style: const TextStyle(
                          fontSize: 10.5, color: Color(0xFF64748B))),
                ],
              ),
              const SizedBox(height: 8),
              if (standardLines.isEmpty)
                const Text('Aucun frais restant à payer pour cet élève.',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF64748B)))
              else
                for (_FeeLine2 l in standardLines) _manualLine(l),
              if (standardLines.isNotEmpty) ...<Widget>[
                const Divider(color: Color(0xFFDDD6FE)),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const Text('TOTAL FRAIS IMPUTÉS',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            color: Color(0xFF6D28D9))),
                    Text(_fmtMoney(_manualTotal),
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF4C1D95))),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 10),
      _FieldLabel('Méthode de paiement'),
      _DropdownField(
        label: '',
        value: _paymentMethod,
        items: const <MapEntry<String, String>>[
          MapEntry<String, String>('Espèces', 'CASH'),
          MapEntry<String, String>('Fedapay', 'FEDAPAY'),
        ],
        onChanged: (String v) => setState(() {
          _paymentMethod = v;
          if (v == 'FEDAPAY') _cashRegisterId = '';
        }),
      ),
      const SizedBox(height: 10),
      _FieldLabel(_paymentMethod == 'CASH'
          ? 'Caisse *'
          : _paymentMethod == 'FEDAPAY'
              ? 'Caisse (auto : Caisse Paiements en Ligne)'
              : 'Caisse (optionnel)'),
      _DropdownField(
        label: '',
        value: _paymentMethod == 'FEDAPAY' ? '_none' : _cashRegisterId,
        enabled: _paymentMethod != 'FEDAPAY',
        items: <MapEntry<String, String>>[
          MapEntry<String, String>(
            _paymentMethod == 'FEDAPAY'
                ? 'Caisse Paiements en Ligne (automatique)'
                : '— Aucune caisse —',
            '_none',
          ),
          for (_CashReg2 r in _registers)
            MapEntry<String, String>(
              '${r.code} — ${r.name} (Solde : ${_fmtMoney(r.currentBalance)})',
              r.id,
            ),
        ],
        onChanged: _paymentMethod == 'FEDAPAY'
            ? null
            : (String v) =>
                setState(() => _cashRegisterId = v == '_none' ? '' : v),
      ),
      if (_paymentMethod == 'CASH' && _registers.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            '⚠️ Aucune caisse ouverte. Ouvrez une caisse dans l\u2019onglet Multi-caisses.',
            style: TextStyle(fontSize: 11, color: Color(0xFFE11D48)),
          ),
        ),
      if (_paymentMethod == 'CASH') ...<Widget>[
        const SizedBox(height: 10),
        _FieldLabel('Montant remis par le client (XOF)'),
        TextField(
          controller: _tenderedCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: false),
          decoration: _inputDeco('Ex: 50000 (laisser vide si exact)'),
        ),
        if (_tenderedNum > 0) ...<Widget>[
          const SizedBox(height: 6),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text('💰 Reliquat à rendre :',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF047857))),
                Text(_fmtMoney(_changeGiven > 0 ? _changeGiven : 0),
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF064E3B))),
              ],
            ),
          ),
          if (_tenderedInsufficient)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '⚠️ Le montant remis (${_fmtMoney(_tenderedNum)}) est inférieur au total à encaisser (${_fmtMoney(_feeAmountTotal)}). Manquant : ${_fmtMoney(_feeAmountTotal - _tenderedNum)}.',
                style:
                    const TextStyle(fontSize: 11, color: Color(0xFFE11D48)),
              ),
            ),
        ],
      ],
      const SizedBox(height: 10),
      _FieldLabel('Observation / Référence'),
      TextField(
        controller: _referenceCtrl,
        decoration: _inputDeco('Optionnel'),
      ),
      // Frais généraux : lignes du compte + catalogue à la carte
      if (selected != null) ...<Widget>[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFCD34D)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Frais généraux',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF92400E))),
              const SizedBox(height: 6),
              if (generalLines.isEmpty && _addOnCatalogue.isEmpty)
                const Text(
                    'Aucun frais généraux disponible pour cet élève / cette année.',
                    style: TextStyle(
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF78350F))),
              for (_FeeLine2 l in generalLines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${l.name} — Restant : ${_fmtMoney(l.remaining)}',
                          style: const TextStyle(
                              fontSize: 11.5, color: Color(0xFF78350F)),
                        ),
                      ),
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller:
                              _controllerFor(_generalCtrls, l.id),
                          onChanged: (_) => setState(() {}),
                          keyboardType:
                              const TextInputType.numberWithOptions(
                                  decimal: false),
                          textAlign: TextAlign.right,
                          decoration:
                              _inputDeco('0').copyWith(isDense: true),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_addOnCatalogue.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                const Text('À la carte (catalogue de l\u2019année) :',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF92400E))),
                for (_GeneralFeeStruct s in _addOnCatalogue)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6, top: 2),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${s.name}'
                            '${s.className.isNotEmpty ? ' (${s.className})' : ''}'
                            ' — Frais : ${_fmtMoney(s.totalAmount)}',
                            style: const TextStyle(
                                fontSize: 11.5, color: Color(0xFF78350F)),
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _controllerFor(_addOnCtrls, s.id),
                            onChanged: (_) => setState(() {}),
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: false),
                            textAlign: TextAlign.right,
                            decoration:
                                _inputDeco('0').copyWith(isDense: true),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
      if (_generalAccountTotal + _addOnsTotal > 0) ...<Widget>[
        const SizedBox(height: 8),
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFCD34D)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(
                  'Total frais à encaisser ${_manualMode ? '(répartition personnalisée + frais généraux)' : '(montant global + frais généraux)'}',
                  style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF92400E)),
                ),
              ),
              Text(_fmtMoney(_feeAmountTotal),
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF78350F))),
            ],
          ),
        ),
      ],
      // Aperçu de l'imputation
      if (_feeAmountTotal > 0 && _previewLines.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Aperçu de l\u2019imputation',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155))),
              const SizedBox(height: 6),
              for (final
                      ({String name, double pay, String feeType, bool personalized})
                  line
                  in _previewLines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(line.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Color(0xFF334155))),
                            ),
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color: const Color(0xFFD1D5DB)),
                              ),
                              child: Text(
                                _feeTypeLabels[line.feeType] ?? line.feeType,
                                style: const TextStyle(
                                    fontSize: 8.5,
                                    color: Color(0xFF111827)),
                              ),
                            ),
                            if (line.personalized) ...<Widget>[
                              const SizedBox(width: 4),
                              const Text('Pers.',
                                  style: TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF7E22CE))),
                            ],
                          ],
                        ),
                      ),
                      Text(_fmtMoney(line.pay),
                          style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A))),
                    ],
                  ),
                ),
              const Divider(color: Color(0xFFCBD5E1)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  const Text('Total imputé',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF334155))),
                  Text(_fmtMoney(_feeAmountTotal),
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A))),
                ],
              ),
            ],
          ),
        ),
      ],
      if (_error != null) ...<Widget>[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Text(_error!,
              style: const TextStyle(
                  fontSize: 11.5, height: 1.4, color: Color(0xFFB91C1C))),
        ),
      ],
      const SizedBox(height: 8),
    ];
  }

  List<_ClassOpt2> get _classesForLevel {
    if (_selectedLevelId.isEmpty) return _classes;
    final _LevelOpt? level = _levelById(_selectedLevelId);
    final String schoolLevelId = level?.schoolLevelId ?? _selectedLevelId;
    return _classes
        .where((_ClassOpt2 c) =>
            c.schoolLevelId == schoolLevelId ||
            (level != null && c.schoolLevelCode == level.code))
        .toList();
  }

  TextEditingController _controllerFor(
      Map<String, TextEditingController> map, String id) {
    return map.putIfAbsent(id, () => TextEditingController());
  }

  Widget _manualLine(_FeeLine2 l) {
    final double entered = _parse(_manualCtrls[l.id]?.text);
    final bool overset = entered > l.remaining;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: overset ? const Color(0xFFFCA5A5) : HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155))),
                Text(
                  'Restant : ${_fmtMoney(l.remaining)}'
                  '${overset ? '  ⚠ Dépasse le restant dû' : ''}',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: overset ? FontWeight.w700 : FontWeight.w400,
                      color: overset
                          ? const Color(0xFFE11D48)
                          : const Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0xFFD1D5DB)),
            ),
            child: Text(_feeTypeLabels[l.feeType] ?? l.feeType,
                style:
                    const TextStyle(fontSize: 8.5, color: Color(0xFF111827))),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 120,
            child: TextField(
              controller: _controllerFor(_manualCtrls, l.id),
              onChanged: (_) => setState(() {}),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: false),
              textAlign: TextAlign.right,
              decoration: _inputDeco('0').copyWith(isDense: true),
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeButton({
    required String label,
    required IconData icon,
    required bool active,
    required Color activeColor,
    required Color activeBorder,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: HelmMotion.fast,
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: active ? activeBorder : Colors.transparent),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon,
                size: 14,
                color: active ? activeColor : const Color(0xFF64748B)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: active ? activeColor : const Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille « Encaisser des frais généraux » — GeneralFeePaymentModal web
// (targetFeeType: 'GENERAL' → imputation UNIQUEMENT frais généraux)
// ═══════════════════════════════════════════════════════════════════════════
class _GeneralFeeSheet extends ConsumerStatefulWidget {
  const _GeneralFeeSheet({
    required this.repo,
    required this.yearId,
    required this.onDone,
  });

  final _PaymentsRepo repo;
  final String yearId;
  final VoidCallback onDone;

  @override
  ConsumerState<_GeneralFeeSheet> createState() => _GeneralFeeSheetState();
}

class _GeneralFeeSheetState extends ConsumerState<_GeneralFeeSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _tenderedCtrl = TextEditingController();
  final TextEditingController _referenceCtrl = TextEditingController();

  List<_LevelOpt> _levels = const <_LevelOpt>[];
  List<_ClassOpt2> _classes = const <_ClassOpt2>[];
  List<_PayAccount> _accounts = const <_PayAccount>[];
  List<_CashReg2> _registers = const <_CashReg2>[];

  String _selectedLevelId = '';
  String _selectedClassId = '';
  String _studentAccountId = '';
  String _paymentMethod = 'CASH';
  String _cashRegisterId = '';
  bool _loadingData = true;
  bool _submitting = false;
  bool _receiptDone = false;
  Map<String, dynamic>? _receipt;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _amountCtrl.dispose();
    _tenderedCtrl.dispose();
    _referenceCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loadingData = true);
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      widget.repo.schoolLevels(),
      widget.repo.classes(widget.yearId),
      widget.repo.accountsForModal(widget.yearId),
      widget.repo.openCashRegisters(),
    ]);
    if (!mounted) return;
    setState(() {
      _levels = res[0] as List<_LevelOpt>;
      _classes = res[1] as List<_ClassOpt2>;
      _accounts = res[2] as List<_PayAccount>;
      _registers = res[3] as List<_CashReg2>;
      _loadingData = false;
    });
  }

  _PayAccount? get _selected {
    for (_PayAccount a in _accounts) {
      if (a.id == _studentAccountId) return a;
    }
    return null;
  }

  /// Restant des frais généraux de l'élève (contrôle « Montant trop élevé »).
  double get _generalRemaining {
    final _PayAccount? a = _selected;
    if (a == null) return 0;
    return a.breakdowns
        .where((_Breakdown2 b) => b.feeType == 'GENERAL')
        .fold<double>(0, (double s, _Breakdown2 b) => s + b.remainingAmount);
  }

  List<_PayAccount> get _filteredAccounts {
    List<_PayAccount> result = _accounts;
    if (_selectedLevelId.isNotEmpty) {
      final _LevelOpt? level = _levelById(_selectedLevelId);
      final String schoolLevelId = level?.schoolLevelId ?? _selectedLevelId;
      final Set<String> levelClassIds = _classes
          .where((_ClassOpt2 c) =>
              c.schoolLevelId == schoolLevelId ||
              (level != null && c.schoolLevelCode == level.code))
          .map((_ClassOpt2 c) => c.id)
          .toSet();
      result = result
          .where((_PayAccount a) =>
              a.enrollmentClassIds.any(levelClassIds.contains))
          .toList();
    }
    if (_selectedClassId.isNotEmpty) {
      result = result
          .where((_PayAccount a) =>
              a.enrollmentClassIds.contains(_selectedClassId))
          .toList();
    }
    final String q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      result = result
          .where((_PayAccount a) =>
              '${a.lastName} ${a.firstName} ${a.matricule}'
                  .toLowerCase()
                  .contains(q))
          .toList();
    }
    return result;
  }

  _LevelOpt? _levelById(String id) {
    for (_LevelOpt l in _levels) {
      if (l.id == id) return l;
    }
    return null;
  }

  double _parse(String? v) {
    final double? n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    return (n == null || n < 0) ? 0 : n;
  }

  double get _amountNum => _parse(_amountCtrl.text);
  double get _tenderedNum => _parse(_tenderedCtrl.text);
  double get _changeGiven => _tenderedNum > 0 ? (_tenderedNum - _amountNum) : 0;
  bool get _tenderedInsufficient =>
      _tenderedNum > 0 && _tenderedNum < _amountNum;

  Future<void> _submit() async {
    setState(() => _error = null);
    if (_amountNum <= 0) {
      setState(() =>
          _error = 'Saisissez un montant de frais généraux.');
      return;
    }
    if (_studentAccountId.isEmpty) {
      setState(
          () => _error = 'Sélectionnez un élève pour enregistrer le paiement.');
      return;
    }
    if (_amountNum > _generalRemaining) {
      setState(() => _error =
          'Le montant dépasse le restant des frais généraux de cet élève (${_fmtMoney(_generalRemaining)}).');
      return;
    }
    if (_paymentMethod == 'CASH' && _cashRegisterId.isEmpty) {
      setState(() => _error =
          'Sélectionnez une caisse ouverte pour les paiements en espèces.');
      return;
    }
    if (_paymentMethod == 'CASH' && _tenderedNum > 0 && _tenderedInsufficient) {
      setState(() => _error =
          'Le client a remis ${_fmtMoney(_tenderedNum)} mais le total à encaisser est ${_fmtMoney(_amountNum)}. Manquant : ${_fmtMoney(_amountNum - _tenderedNum)}.');
      return;
    }
    setState(() => _submitting = true);
    try {
      final Map<String, dynamic> payload = <String, dynamic>{
        'academicYearId': widget.yearId,
        'studentAccountId': _studentAccountId,
        'amount': _amountNum,
        'paymentMethod': _paymentMethod,
        if (_referenceCtrl.text.trim().isNotEmpty)
          'reference': _referenceCtrl.text.trim(),
        if (_cashRegisterId.isNotEmpty) 'cashRegisterId': _cashRegisterId,
        if (_paymentMethod == 'CASH' && _tenderedNum > 0) ...<String, dynamic>{
          'tenderedAmount': _tenderedNum,
          'changeGiven': _changeGiven > 0 ? _changeGiven : 0,
        },
        'targetFeeType': 'GENERAL',
      };
      final Map<String, dynamic> result =
          await widget.repo.createPayment(payload);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _receipt = result;
        _receiptDone = true;
      });
      widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _ApiError.messageOf(e);
      });
    }
  }

  void _reset() {
    setState(() {
      _receipt = null;
      _receiptDone = false;
      _amountCtrl.clear();
      _tenderedCtrl.clear();
      _referenceCtrl.clear();
      _studentAccountId = '';
      _paymentMethod = 'CASH';
      _error = null;
    });
    _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: padBottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.94,
        maxChildSize: 0.96,
        minChildSize: 0.5,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.layers,
                          size: 18, color: Color(0xFF4F46E5)),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text('Encaisser des frais généraux',
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900)),
                      ),
                      InkWell(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Icon(Icons.close,
                            size: 20, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _receiptDone
                      ? _buildReceipt(sc)
                      : _loadingData
                          ? ListView(
                              controller: sc,
                              padding: const EdgeInsets.all(16),
                              children: <Widget>[
                                for (int i = 0; i < 4; i++)
                                  const Padding(
                                    padding: EdgeInsets.only(bottom: 12),
                                    child: ShimmerBox(
                                        width: double.infinity,
                                        height: 60,
                                        radius: 12),
                                  ),
                              ],
                            )
                          : ListView(
                              controller: sc,
                              padding:
                                  const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              children: _buildForm(),
                            ),
                ),
                if (!_receiptDone && !_loadingData)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF1F5F9),
                      border: Border(
                          top: BorderSide(color: HelmPalette.borderLight)),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                    color: HelmPalette.borderLight),
                              ),
                              child: const Text('Annuler',
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF334155))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: GradientButton(
                            label: _submitting
                                ? 'Enregistrement...'
                                : _amountNum > 0
                                    ? 'Encaisser ${_fmtMoney(_amountNum)}'
                                    : 'Valider paiement',
                            loading: _submitting,
                            onPressed:
                                _submitting ? null : () => _submit(),
                            gradient: const LinearGradient(
                              colors: <Color>[
                                Color(0xFF4F46E5),
                                Color(0xFF4338CA)
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildReceipt(ScrollController sc) {
    final Map<String, dynamic> r = _receipt ?? const <String, dynamic>{};
    final String receiptNumber = _s(r['receiptNumber']);
    final String receiptId = _s(r['id']);
    final String createdAt = _s(r['createdAt']).isEmpty
        ? DateTime.now().toIso8601String()
        : _s(r['createdAt']);
    return ListView(
      controller: sc,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFA7F3D0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Row(
                children: <Widget>[
                  Icon(Icons.check_circle,
                      size: 18, color: Color(0xFF059669)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        'Encaissement de frais généraux enregistré avec succès',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF064E3B))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                  'N° reçu : ${receiptNumber.isEmpty ? '—' : receiptNumber}',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                      color: Color(0xFF064E3B))),
              Text('Date/heure : ${_fmtDateTime(createdAt)}',
                  style: const TextStyle(
                      fontSize: 11.5, color: Color(0xFF047857))),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  GradientButton(
                    label: 'Télécharger PDF',
                    icon: Icons.download_outlined,
                    height: 36,
                    onPressed: receiptId.isEmpty
                        ? null
                        : () => downloadTxnReceipt(context, widget.repo,
                            receiptId,
                            'Reçu ${receiptNumber.isEmpty ? receiptId : receiptNumber}'),
                  ),
                  _chipAction('Email', Icons.mail_outline,
                      receiptId.isEmpty ? null : () => _resendChannel(receiptId, 'email')),
                  _chipAction('SMS', Icons.sms_outlined,
                      receiptId.isEmpty ? null : () => _resendChannel(receiptId, 'sms')),
                  // ⭐ 2026-12-12 — VRAIE icône WhatsApp officielle.
                  _chipAction('WhatsApp', null,
                      customIcon: OfficialIcons.whatsapp(size: 13),
                      receiptId.isEmpty ? null : () => _whatsappLink(receiptId)),
                  _chipAction('Helm Connect', Icons.support_agent,
                      receiptId.isEmpty
                          ? null
                          : () => _resendChannel(receiptId, 'helm_connect')),
                  _chipAction('Nouveau paiement', Icons.refresh, _reset),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        GradientButton(
          label: 'Fermer',
          height: 44,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  void _openLink(String title, String url) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) =>
          _LinkSheet(title: title, url: url, message: ''),
    );
  }

  Future<void> _resendChannel(String id, String channel) async {
    try {
      final Map<String, dynamic> r =
          await widget.repo.resendReceipt(id, <String>[channel]);
      final Map<String, dynamic> s = _m(r['channels']?[channel]);
      final String status = _s(s['status']);
      if (status == 'skipped') {
        _toast('Contact manquant',
            desc: _s(s['reason'] ?? s['error']), error: true);
      } else if (status == 'failed') {
        _toast('Échec d\u2019envoi', desc: _s(s['error']), error: true);
      } else if (channel == 'helm_connect') {
        _toast('Reçu envoyé',
            desc:
                'Helm Connect envoyé au parent${_s(s['to']).isNotEmpty ? ' (conv ${_s(s['to']).substring(0, _s(s['to']).length < 8 ? _s(s['to']).length : 8)}...)' : ''}');
      } else {
        _toast('Reçu envoyé',
            desc:
                'Reçu envoyé par $channel${_s(s['to']).isNotEmpty ? ' à ${_s(s['to'])}' : ''}');
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  Future<void> _whatsappLink(String id) async {
    try {
      final Map<String, dynamic> data = await widget.repo.whatsappLink(id);
      final String url = _s(data['url']);
      if (url.isEmpty) {
        _toast('Pas de téléphone',
            desc: 'Aucun numéro de parent trouvé.', error: true);
        return;
      }
      if (!mounted) return;
      // Ouverture directe de WhatsApp — fallback : feuille copier.
      final bool opened = await launchExternalLink(url);
      if (!mounted) return;
      if (!opened) {
        _openLink('WhatsApp — message pré-rempli', url);
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  void _toast(String title, {String? desc, bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(desc == null || desc.isEmpty ? title : '$title\n$desc',
            style: const TextStyle(fontSize: 12.5, height: 1.35)),
        backgroundColor:
            error ? HelmPalette.crimson600 : HelmPalette.graphite900,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _chipAction(String label, IconData? icon, VoidCallback? onTap,
      {Widget? customIcon}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFA7F3D0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // ⭐ 2026-12-12 — icône officielle SVG (WhatsApp) ou Material.
            if (customIcon != null)
              customIcon
            else if (icon != null)
              Icon(icon, size: 13, color: const Color(0xFF047857)),
            const SizedBox(width: 5),
            Text(label,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF064E3B))),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildForm() {
    final _PayAccount? selected = _selected;
    final List<_PayAccount> filtered = _filteredAccounts;
    return <Widget>[
      Row(
        children: <Widget>[
          Expanded(
            child: _DropdownField(
              label: 'Niveau scolaire',
              value: _selectedLevelId,
              items: <MapEntry<String, String>>[
                const MapEntry<String, String>('Tous les niveaux', ''),
                for (_LevelOpt l in _levels)
                  MapEntry<String, String>(l.label, l.id),
              ],
              onChanged: (String v) => setState(() {
                _selectedLevelId = v;
                _selectedClassId = '';
              }),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _DropdownField(
              label: 'Classe',
              value: _selectedClassId,
              items: <MapEntry<String, String>>[
                const MapEntry<String, String>('Toutes les classes', ''),
                for (_ClassOpt2 c in _classesForLevel)
                  MapEntry<String, String>(c.name, c.id),
              ],
              onChanged: (String v) =>
                  setState(() => _selectedClassId = v),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _FieldLabel('Élève / Compte'),
      TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        decoration: _inputDeco('Rechercher par nom, prénom ou matricule...')
            .copyWith(prefixIcon: const Icon(Icons.search, size: 18)),
      ),
      const SizedBox(height: 6),
      _DropdownField(
        label: '',
        value: _studentAccountId,
        items: <MapEntry<String, String>>[
          if (filtered.isEmpty)
            const MapEntry<String, String>('Aucun élève trouvé', '')
          else
            for (_PayAccount a in filtered)
              MapEntry<String, String>(
                '${a.lastName} ${a.firstName}'
                '${a.matricule.isNotEmpty ? ' (${a.matricule})' : ''}'
                ' — Solde ${_fmtMoney(a.balance)}',
                a.id,
              ),
        ],
        onChanged: filtered.isEmpty
            ? null
            : (String v) => setState(() => _studentAccountId = v),
      ),
      if (selected != null) ...<Widget>[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFEEF2FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFC7D2FE)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              const Text('Restant des frais généraux :',
                  style: TextStyle(
                      fontSize: 11.5, color: Color(0xFF4338CA))),
              Text(_fmtMoney(_generalRemaining),
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF4338CA))),
            ],
          ),
        ),
      ],
      const SizedBox(height: 10),
      _FieldLabel('Montant frais (XOF)'),
      TextField(
        controller: _amountCtrl,
        onChanged: (_) => setState(() {}),
        keyboardType: const TextInputType.numberWithOptions(decimal: false),
        decoration: _inputDeco('0'),
      ),
      const SizedBox(height: 10),
      _FieldLabel('Méthode de paiement'),
      _DropdownField(
        label: '',
        value: _paymentMethod,
        items: const <MapEntry<String, String>>[
          MapEntry<String, String>('Espèces', 'CASH'),
          MapEntry<String, String>('Fedapay', 'FEDAPAY'),
        ],
        onChanged: (String v) => setState(() {
          _paymentMethod = v;
          if (v == 'FEDAPAY') _cashRegisterId = '';
        }),
      ),
      const SizedBox(height: 10),
      _FieldLabel(_paymentMethod == 'CASH'
          ? 'Caisse *'
          : 'Caisse (auto : Caisse Paiements en Ligne)'),
      _DropdownField(
        label: '',
        value: _paymentMethod == 'FEDAPAY' ? '_none' : _cashRegisterId,
        enabled: _paymentMethod != 'FEDAPAY',
        items: <MapEntry<String, String>>[
          MapEntry<String, String>(
            _paymentMethod == 'FEDAPAY'
                ? 'Caisse Paiements en Ligne (automatique)'
                : '— Aucune caisse —',
            '_none',
          ),
          for (_CashReg2 r in _registers)
            MapEntry<String, String>(
              '${r.code} — ${r.name} (Solde : ${_fmtMoney(r.currentBalance)})',
              r.id,
            ),
        ],
        onChanged: _paymentMethod == 'FEDAPAY'
            ? null
            : (String v) =>
                setState(() => _cashRegisterId = v == '_none' ? '' : v),
      ),
      if (_paymentMethod == 'CASH') ...<Widget>[
        const SizedBox(height: 10),
        _FieldLabel('Montant remis par le client (XOF)'),
        TextField(
          controller: _tenderedCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: false),
          decoration: _inputDeco('Ex: 50000 (laisser vide si exact)'),
        ),
        if (_tenderedNum > 0 && _tenderedInsufficient)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '⚠️ Le montant remis (${_fmtMoney(_tenderedNum)}) est inférieur au total à encaisser (${_fmtMoney(_amountNum)}). Manquant : ${_fmtMoney(_amountNum - _tenderedNum)}.',
              style:
                  const TextStyle(fontSize: 11, color: Color(0xFFE11D48)),
            ),
          ),
      ],
      const SizedBox(height: 10),
      _FieldLabel('Observation / Référence'),
      TextField(
        controller: _referenceCtrl,
        decoration: _inputDeco('Optionnel'),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 10),
        child: Text(
          'Le paiement sera imputé UNIQUEMENT aux frais généraux de l\u2019élève (pas de FIFO arriérés, pas d\u2019autres types de frais).',
          style: TextStyle(
              fontSize: 10.5, height: 1.4, color: Color(0xFF4338CA)),
        ),
      ),
      if (_error != null) ...<Widget>[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Text(_error!,
              style: const TextStyle(
                  fontSize: 11.5, height: 1.4, color: Color(0xFFB91C1C))),
        ),
      ],
      const SizedBox(height: 8),
    ];
  }

  List<_ClassOpt2> get _classesForLevel {
    if (_selectedLevelId.isEmpty) return _classes;
    final _LevelOpt? level = _levelById(_selectedLevelId);
    final String schoolLevelId = level?.schoolLevelId ?? _selectedLevelId;
    return _classes
        .where((_ClassOpt2 c) =>
            c.schoolLevelId == schoolLevelId ||
            (level != null && c.schoolLevelCode == level.code))
        .toList();
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Petits composants partagés
// ═══════════════════════════════════════════════════════════════════════════

class _SheetOption {
  const _SheetOption({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.customIcon,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  /// ⭐ 2026-12-12 — icône officielle SVG (WhatsApp…) miroir web.
  final Widget? customIcon;
}

class _ActionSheet extends StatelessWidget {
  const _ActionSheet({required this.title, required this.options});

  final String title;
  final List<_SheetOption> options;

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, padBottom + 12),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: HelmPalette.borderLight),
          boxShadow: HelmPalette.cardShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900)),
            ),
            for (_SheetOption o in options)
              InkWell(
                onTap: o.onTap,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: <Widget>[
                      if (o.customIcon != null)
                        o.customIcon!
                      else
                        Icon(o.icon, size: 17, color: o.color),
                      const SizedBox(width: 10),
                      Text(o.label,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: o.color)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Affichage d'un lien (reçu PDF / wa.me) avec boutons copier.
class _LinkSheet extends StatelessWidget {
  const _LinkSheet({
    required this.title,
    required this.url,
    required this.message,
    this.phone = '',
  });

  final String title;
  final String url;
  final String message;
  final String phone;

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, padBottom + 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: HelmPalette.borderLight),
          boxShadow: HelmPalette.cardShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900)),
            if (phone.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text('Parent : $phone',
                  style: const TextStyle(
                      fontSize: 12, color: Color(0xFF334155))),
            ],
            if (message.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                constraints: const BoxConstraints(maxHeight: 180),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: SingleChildScrollView(
                  child: Text(message,
                      style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: Color(0xFF064E3B))),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(url,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10.5, color: Color(0xFF4F46E5))),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Ouvrir le lien',
                    icon: Icons.open_in_new,
                    height: 42,
                    onPressed: () async {
                      final bool opened = await launchExternalLink(url);
                      if (!context.mounted) return;
                      Navigator.of(context).pop();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                              opened
                                  ? 'Lien ouvert dans l\u2019application externe.'
                                  : 'Ouverture impossible — lien copié dans le '
                                      'presse-papiers.',
                              style: const TextStyle(fontSize: 12.5)),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                      if (!opened) {
                        await Clipboard.setData(ClipboardData(text: url));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GradientButton(
                    label: 'Copier le lien',
                    icon: Icons.copy,
                    height: 42,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: url));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Lien copié dans le presse-papiers.'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                    gradient: const LinearGradient(
                      colors: <Color>[Color(0xFF475569), Color(0xFF334155)],
                    ),
                  ),
                ),
                if (message.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientButton(
                      label: 'Copier le message',
                      icon: Icons.copy_all,
                      height: 42,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: message));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content:
                                Text('Message copié dans le presse-papiers.'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      gradient: const LinearGradient(
                        colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: text.isEmpty ? 0 : 4, top: 2),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: Color(0xFF475569),
        ),
      ),
    );
  }
}

InputDecoration _inputDeco(String hint) {
  return InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
    filled: true,
    fillColor: Colors.white,
    isDense: true,
    contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: Color(0xFF1D4FA5), width: 1.4),
    ),
  );
}

/// Dropdown stylisé (Select web).
class _DropdownField extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final List<MapEntry<String, String>> items;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _FieldLabel(label),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: enabled ? Colors.white : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.keyboard_arrow_down,
                  size: 18, color: Color(0xFF64748B)),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              style: const TextStyle(
                  fontSize: 12.5, color: Color(0xFF0F172A)),
              items: items
                  .map((MapEntry<String, String> e) =>
                      DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.key,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged:
                  enabled ? (String? v) => onChanged?.call(v ?? '') : null,
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles (parsing JSON tolérant, null-safe)
// ═══════════════════════════════════════════════════════════════════════════

class _LevelOpt {
  const _LevelOpt({
    required this.id,
    required this.label,
    required this.code,
    required this.schoolLevelId,
  });

  final String id;
  final String label;
  final String code;
  final String schoolLevelId;

  factory _LevelOpt.fromJson(Map<String, dynamic> j) {
    final String id = _s(j['id']);
    return _LevelOpt(
      id: id == 'ALL' ? '' : id,
      label: _s(j['label'] ?? j['code'] ?? j['name'] ?? j['id']),
      code: _s(j['code']),
      schoolLevelId: _s(j['schoolLevelId'] ?? _m(j['schoolLevel'])['id']),
    );
  }
}

class _ClassOpt2 {
  const _ClassOpt2({
    required this.id,
    required this.name,
    required this.schoolLevelId,
    required this.schoolLevelCode,
  });

  final String id;
  final String name;
  final String schoolLevelId;
  final String schoolLevelCode;

  factory _ClassOpt2.fromJson(Map<String, dynamic> j) => _ClassOpt2(
        id: _s(j['id']),
        name: _s(j['name'] ?? j['label'] ?? j['id']),
        schoolLevelId: _s(j['schoolLevelId'] ?? _m(j['schoolLevel'])['id']),
        schoolLevelCode: _s(_m(j['schoolLevel'])['code']),
      );
}

class _Breakdown2 {
  const _Breakdown2({
    required this.id,
    required this.name,
    required this.feeType,
    required this.initialAmount,
    required this.remainingAmount,
    required this.feeStructureTotal,
  });

  final String id;
  final String name;
  final String feeType;
  final double initialAmount;
  final double remainingAmount;
  final double feeStructureTotal;

  factory _Breakdown2.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> fs = _m(j['feeStructure']);
    return _Breakdown2(
      id: _s(j['id']),
      name: _s(fs['name'] ?? j['feeStructureId'] ?? 'Frais'),
      feeType: _s(fs['feeType']),
      initialAmount: _d(j['initialAmount']),
      remainingAmount: _d(j['remainingAmount']),
      feeStructureTotal: _d(fs['totalAmount']),
    );
  }
}

/// Ligne de frais aplatie pour le modal d'encaissement (FeeLine web).
class _FeeLine2 {
  const _FeeLine2({
    required this.id,
    required this.name,
    required this.feeType,
    required this.remaining,
    required this.feeStructureTotal,
  });

  final String id;
  final String name;
  final String feeType;
  final double remaining;
  final double feeStructureTotal;
}

class _PayAccount {
  const _PayAccount({
    required this.id,
    required this.studentId,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.balance,
    required this.enrollmentClassIds,
    required this.breakdowns,
  });

  final String id;
  final String studentId;
  final String firstName;
  final String lastName;
  final String matricule;
  final double balance;
  final List<String> enrollmentClassIds;
  final List<_Breakdown2> breakdowns;

  factory _PayAccount.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> student = _m(j['student']);
    final List<String> classIds = <String>[];
    for (dynamic e in _l(student['studentEnrollments'])) {
      final String classId = _s(_m(e)['classId']);
      if (classId.isNotEmpty) classIds.add(classId);
    }
    for (dynamic e in _l(j['studentEnrollments'])) {
      final String classId = _s(_m(e)['classId']);
      if (classId.isNotEmpty && !classIds.contains(classId)) {
        classIds.add(classId);
      }
    }
    return _PayAccount(
      id: _s(j['id']),
      studentId: _s(j['studentId'] ?? student['id']),
      firstName: _s(student['firstName']),
      lastName: _s(student['lastName']),
      matricule: _s(student['matricule'] ?? student['studentCode']),
      balance: _d(j['balance']),
      enrollmentClassIds: classIds,
      breakdowns: _l(j['breakdowns'])
          .whereType<Map<String, dynamic>>()
          .map(_Breakdown2.fromJson)
          .toList(),
    );
  }
}

class _PayTxn {
  const _PayTxn({
    required this.id,
    required this.receiptNumber,
    required this.studentName,
    required this.amount,
    required this.paymentMethod,
    required this.type,
    required this.createdAt,
    required this.generalShare,
    required this.generalFeeNames,
  });

  final String id;
  final String receiptNumber;
  final String studentName;
  final double amount;
  final String paymentMethod;
  final String type;
  final String createdAt;
  final double generalShare;
  final List<String> generalFeeNames;

  factory _PayTxn.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> sa = _m(j['studentAccount']);
    final Map<String, dynamic> student = _m(sa['student']);
    final List<dynamic> allocations = _l(j['allocations']);
    double share = 0;
    final Set<String> names = <String>{};
    for (dynamic raw in allocations) {
      final Map<String, dynamic> a = _m(raw);
      final Map<String, dynamic> fs =
          _m(_m(a['accountBreakdown'])['feeStructure']);
      if (_s(fs['feeType']) == 'GENERAL') {
        share += _d(a['amount']);
        final String n = _s(fs['name']);
        if (n.isNotEmpty) names.add(n);
      }
    }
    return _PayTxn(
      id: _s(j['id']),
      receiptNumber: _s(j['receiptNumber']),
      studentName: student.isNotEmpty
          ? '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim()
          : '',
      amount: _d(j['amount']),
      paymentMethod: _s(j['paymentMethod']),
      type: _s(j['type']),
      createdAt: _s(j['createdAt'] ?? j['date']),
      generalShare: share,
      generalFeeNames: names.toList(),
    );
  }
}

class _CashReg2 {
  const _CashReg2({
    required this.id,
    required this.name,
    required this.code,
    required this.currentBalance,
  });

  final String id;
  final String name;
  final String code;
  final double currentBalance;

  factory _CashReg2.fromJson(Map<String, dynamic> j) => _CashReg2(
        id: _s(j['id']),
        name: _s(j['name']),
        code: _s(j['code']),
        currentBalance: _d(j['currentBalance']),
      );
}

class _GeneralFeeStruct {
  const _GeneralFeeStruct({
    required this.id,
    required this.name,
    required this.className,
    required this.totalAmount,
  });

  final String id;
  final String name;
  final String className;
  final double totalAmount;

  factory _GeneralFeeStruct.fromJson(Map<String, dynamic> j) =>
      _GeneralFeeStruct(
        id: _s(j['id']),
        name: _s(j['name']),
        className: _s(_m(j['class'])['name']),
        totalAmount: _d(j['totalAmount']),
      );
}

class _ShopSale {
  const _ShopSale({
    required this.id,
    required this.saleNumber,
    required this.customer,
    required this.itemsCount,
    required this.itemsNames,
    required this.totalAmount,
    required this.paymentMode,
    required this.saleDate,
    required this.isMultiAction,
  });

  final String id;
  final String saleNumber;
  final String customer;
  final int itemsCount;
  final String itemsNames;
  final double totalAmount;
  final String paymentMode;
  final String saleDate;
  final bool isMultiAction;

  factory _ShopSale.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> student = _m(j['student']);
    final String customer = student.isNotEmpty
        ? '${_s(student['lastName'])} ${_s(student['firstName'])}'.trim()
        : _s(j['customerName']);
    final List<dynamic> items = _l(j['items']);
    final List<String> names = items
        .map((dynamic it) =>
            _s(_m(_m(it)['product'])['name'] ?? 'Article'))
        .toList();
    return _ShopSale(
      id: _s(j['id']),
      saleNumber: _s(j['saleNumber']),
      customer: customer,
      itemsCount: items.length,
      itemsNames: names.join(', '),
      totalAmount: _d(j['totalAmount']),
      paymentMode: _s(j['paymentMode']),
      saleDate: _s(j['saleDate'] ?? j['createdAt']),
      isMultiAction: _s(j['notes']).contains('MULTI_ACTION_TX:'),
    );
  }
}

class _TxnPage {
  const _TxnPage({
    required this.items,
    required this.total,
    required this.totalPages,
  });

  final List<_PayTxn> items;
  final int total;
  final int totalPages;
}

// ═══════════════════════════════════════════════════════════════════════════
// Erreur API — extrait le message serveur
// ═══════════════════════════════════════════════════════════════════════════
class _ApiError implements Exception {
  const _ApiError(this.message);

  final String message;

  static String messageOf(Object e) {
    if (e is _ApiError) return e.message;
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map) {
        final dynamic m = data['message'];
        if (m != null && '$m'.isNotEmpty) return m.toString();
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return 'Erreur réseau — vérifiez votre connexion internet.';
      }
      return 'Erreur serveur (${e.response?.statusCode ?? 'réseau'}).';
    }
    return 'Une erreur inattendue est survenue.';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — helpers _getRaw/_get/_clean copiés localement
// ═══════════════════════════════════════════════════════════════════════════
class _PaymentsRepo {
  _PaymentsRepo(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get _client {
    final Dio? d = _dio;
    if (d == null) throw const _ApiError('Client réseau indisponible.');
    return d;
  }

  // ── Lectures (échec silencieux) ────────────────────────────────────────

  Future<_TxnPage?> transactions({
    required String academicYearId,
    required int page,
    required int limit,
    required bool generalOnly,
  }) async {
    final dynamic data = await _getRaw('/finance/transactions',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'page': '$page',
          'limit': '$limit',
          if (generalOnly) 'feeType': 'GENERAL',
        });
    if (data == null) return null;
    final bool isArray = data is List;
    final List<dynamic> raw =
        _l(isArray ? data : _m(data)['data']);
    final List<_PayTxn> items = raw
        .whereType<Map<String, dynamic>>()
        .map(_PayTxn.fromJson)
        .toList();
    return _TxnPage(
      items: items,
      total: isArray ? items.length : _i(_m(data)['total']),
      totalPages: isArray
          ? 1
          : (_i(_m(data)['totalPages']) == 0
              ? 1
              : _i(_m(data)['totalPages'])),
    );
  }

  /// Comptes élèves pour le sélecteur du modal (exportAll=true, comme le web).
  /// Route NestJS réelle : /finance/accounts (le BFF web réécrit
  /// /api/finance/student-accounts vers cette route).
  Future<List<_PayAccount>> accountsForModal(String academicYearId) async {
    final dynamic data = await _getRaw('/finance/accounts',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'exportAll': 'true',
        });
    final bool isArray = data is List;
    final List<dynamic> raw = isArray
        ? _l(data)
        : (_l(_m(data)['items']).isNotEmpty
            ? _l(_m(data)['items'])
            : _l(_m(data)['data']));
    return raw
        .whereType<Map<String, dynamic>>()
        .map(_PayAccount.fromJson)
        .toList();
  }

  Future<List<_LevelOpt>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_LevelOpt.fromJson)
        .where((_LevelOpt l) => l.id.isNotEmpty)
        .toList();
  }

  Future<List<_ClassOpt2>> classes(String academicYearId) async {
    // Miroir du BFF web /api/all-classes : pagination complète de /classes
    // (100/page, 20 pages max, dédoublonnage) — route NestJS directe.
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw('/classes',
          query: <String, dynamic>{
            'academicYearId': academicYearId,
            'limit': '100',
            'page': '$page',
          });
      final List<dynamic> part =
          data is List ? data : _l(_m(data)['data']);
      for (final dynamic c in part) {
        final String cid = _m(c)['id']?.toString() ?? '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(_ClassOpt2.fromJson)
        .where((_ClassOpt2 c) => c.id.isNotEmpty)
        .toList();
  }

  Future<List<_CashReg2>> openCashRegisters() async {
    final dynamic data = await _getRaw('/finance/cash-registers',
        query: const <String, dynamic>{'isActive': 'true', 'isOpen': 'true'});
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_CashReg2.fromJson)
        .toList();
  }

  /// Catalogue frais généraux « à la carte » (GeneralFeesSection web).
  Future<List<_GeneralFeeStruct>> generalFeeStructures(
      String academicYearId) async {
    final dynamic data = await _getRaw('/finance/fee-structures',
        query: <String, dynamic>{
          'feeType': 'GENERAL',
          'isActive': 'true',
          'academicYearId': academicYearId,
        });
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_GeneralFeeStruct.fromJson)
        .toList();
  }

  Future<List<_ShopSale>> shopSales(String academicYearId) async {
    final dynamic data = await _getRaw('/finance/shop-sales',
        query: <String, dynamic>{'academicYearId': academicYearId});
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_ShopSale.fromJson)
        .toList();
  }

  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic>
            ? data['year'] as Map<String, dynamic>
            : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  /// Reçu PDF d'une transaction — octets + nom de fichier du
  /// Content-Disposition (téléchargement réel + partage mobile).
  /// ⭐ 2026-12-14 — durcissement (retour promoteur : « une image bizarre ») :
  ///   • HTTP 200 exigé — un corps d'erreur JSON/HTML en 4xx/5xx ne doit pas
  ///     être interprété comme un document ;
  ///   • signature « %PDF » (0x25 0x50 0x44 0x46) vérifiée sur les premiers
  ///     octets — tout contenu non PDF (image, HTML, JSON) → null ; les
  ///     appelants affichent alors un message clair au lieu d'ouvrir un
  ///     visuel inexploitable dans le visualiseur.
  Future<(Uint8List, String)?> receiptBytes(String transactionId) async {
    final Dio? dio = _dio;
    if (dio == null) return null;
    try {
      final Response<List<int>> res = await dio.get<List<int>>(
        '/finance/transactions/$transactionId/receipt.pdf',
        options: Options(responseType: ResponseType.bytes),
      );
      if (res.statusCode != 200) return null;
      final List<int>? data = res.data;
      if (data == null || data.isEmpty) return null;
      final Uint8List bytes = Uint8List.fromList(data);
      const List<int> kPdfMagic = <int>[0x25, 0x50, 0x44, 0x46]; // %PDF
      bool isPdf = bytes.length > 4;
      for (int i = 0; isPdf && i < kPdfMagic.length; i++) {
        if (bytes[i] != kPdfMagic[i]) isPdf = false;
      }
      if (!isPdf) return null;
      final String short = transactionId.length > 8
          ? transactionId.substring(0, 8)
          : transactionId;
      return (
        bytes,
        ExportService.fileNameFromHeaders(res.headers, 'Recu_$short.pdf'),
      );
    } on DioException {
      return null;
    }
  }

  // ── Écritures (exceptions pour les toasts d'erreur) ────────────────────

  Future<Map<String, dynamic>> createPayment(
      Map<String, dynamic> payload) async {
    final Map<String, dynamic> res =
        await _send('POST', '/finance/transactions', body: payload);
    if (res['id'] != null) return res;
    final Map<String, dynamic> tx = _m(res['transaction']);
    return tx.isEmpty ? res : tx;
  }

  Future<Map<String, dynamic>> resendReceipt(
      String transactionId, List<String> channels) async {
    return _send('POST', '/finance/transactions/$transactionId/resend',
        body: <String, dynamic>{'channels': channels});
  }

  Future<Map<String, dynamic>> whatsappLink(String transactionId) async {
    final dynamic data =
        await _getRaw('/finance/transactions/$transactionId/whatsapp-link');
    if (data is Map<String, dynamic>) return data;
    throw const _ApiError('Impossible de générer le lien WhatsApp.');
  }

  // ── Bas niveau ─────────────────────────────────────────────────────────

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await _client.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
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

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final Response<dynamic> res = await _client.request<dynamic>(
        path,
        data: body,
        options: Options(method: method),
      );
      final dynamic d = res.data;
      return d is Map<String, dynamic> ? d : const <String, dynamic>{};
    } on DioException catch (e) {
      throw _ApiError(_ApiError.messageOf(e));
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

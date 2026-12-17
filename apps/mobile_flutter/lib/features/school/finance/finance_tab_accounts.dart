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
import '../../../shared/widgets/official_icons.dart'; // ⭐ icônes officielles WhatsApp/Gmail/SMS/HelmConnect (miroir web OfficialIcons.tsx)
import '../students/students_widgets.dart'; // ⭐ FIX : PillButton (PDF historique)
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Comptes élèves » du module Finances & Économat — réplique 1:1 du
// web StudentAccountsContent.tsx (+ NewPaymentModal.tsx, EditPaymentModal.tsx,
// PromoterEligibilityToggle/Modal.tsx pour les actions).
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  ⚠ FIX 2026-12-11 — le mobile appelle NestJS DIRECTEMENT : les routes
//    BFF web `/api/finance/student-accounts` et `/api/all-classes` n'existent
//    PAS côté NestJS (elles sont réécrites en `/finance/accounts` et
//    paginées sur `/classes`). On appelle donc les routes NestJS réelles.
//  • GET    /finance/accounts?academicYearId=&page=&limit=&classId=
//           &status=&search=&includeWithdrawn=
//  • GET    /finance/accounts/:id                    (détail + transactions)
//  • POST   /finance/accounts/:id/unblock            {reason}
//  • GET    /classes?academicYearId=&limit=100&page=… (pagination complète —
//           miroir du BFF web /api/all-classes)
//  • GET    /academic-years                          (filtre année)
//  • GET    /finance/cash-registers?isActive=true[&isOpen=true]
//  • POST   /finance/transactions                    (encaissement)
//  • PATCH  /finance/transactions/:id                (édition — promoteur)
//  • DELETE /finance/transactions/:id                {reason} — promoteur
//  • GET    /finance/transactions/:id/receipt.pdf    (URL du reçu)
//  • POST   /finance/transactions/:id/resend         {channels:[...]}
//  • GET    /finance/transactions/:id/whatsapp-link  (lien wa.me)
//  • POST   /finance/promoter-eligibility/activate   {motif,expectedDate?}
//  • POST   /finance/promoter-eligibility/deactivate
//
// Écarts assumés (aucun package hors pubspec) :
//  • exports Excel (jsPDF/xlsx côté client) et PDF historique élève :
//    impossible sans package — non répliqués ;
//  • widget checkout Fedapay (JS cdn.fedapay.com) : l'option reste visible
//    mais l'encaissement en ligne est refusé avec un message explicite ;
//  • PDF reçus/exports : liens affichés avec « Copier le lien » (pas de
//    visionneuse PDF embarquée).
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

/// Télécharge le reçu PDF d'une transaction (endpoint NestJS authentifié)
/// puis l'ENREGISTRE dans le dossier Téléchargements public du téléphone —
/// ⭐ 2026-12-14 « Télécharger » = fichier réel, pas une feuille de partage
/// (ExportService.saveToDownloads, résultat honnête).
Future<void> saveTransactionReceipt(BuildContext context, _AccountsRepo repo,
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

/// ⭐ 2026-12-12 — « VISUALISER » : ouvre le reçu PDF DANS l'app (rendu
/// natif, miroir du visualiseur web) — avant, ce bouton lançait une feuille
/// de partage et le promoteur ne voyait jamais le document.
Future<void> viewTransactionReceipt(
    BuildContext context, _AccountsRepo repo, String transactionId) async {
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

/// ⭐ 2026-12-12 — « TÉLÉCHARGER » : écrit le reçu PDF dans le dossier
/// Téléchargements PUBLIC du téléphone (explorateur de fichiers) — avant,
/// le partage système donnait l'impression que « le téléchargement ne se
/// fait pas ». Repli automatique : feuille de partage si le canal natif
/// est indisponible.
Future<void> downloadTransactionReceipt(BuildContext context,
    _AccountsRepo repo, String transactionId, String label) async {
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

/// Ouvre un lien externe (wa.me, http…) dans l'app cible — retourne false si
/// l'appareil ne peut pas l'ouvrir (fallback « copier » par l'appelant).
/// ⭐ 2026-12-12 — PLUS de gate `canLaunchUrl` : sur Android 11+ il échoue
/// sans déclaration `<queries>` dans le manifest → WhatsApp ne s'ouvrait
/// JAMAIS (repli modal « Ouvrir le lien » → rien). Lancement direct via
/// `launchUrl` (implicite, non filtré) + repli platformDefault.
Future<bool> launchExternalUrl(String url) async {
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

// ── Parsing JSON tolérant ───────────────────────────────────────────────────
Map<String, dynamic> _m(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const <dynamic>[];
String _s(dynamic v) => v == null ? '' : v.toString();
double _d(dynamic v) =>
    v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
int _i(dynamic v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);
bool _bo(dynamic v) => v == true;

// ── Badges statut paiement — couleurs hex recopiées du web ──────────────────
// STATUS_COLORS (StudentAccountsContent.tsx) :
//   PAID bg-green-100/text-green-800, PARTIAL bg-yellow-100/text-yellow-800,
//   OVERDUE bg-orange-100/text-orange-800, BLOCKED bg-red-100/text-red-800,
//   ACTIVE bg-blue-100/text-blue-800, CLOSED bg-gray-100/text-gray-800.
const Map<String, ({Color bg, Color fg})> _kStatusColors =
    <String, ({Color bg, Color fg})>{
  'PAID': (bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'PARTIAL': (bg: Color(0xFFFEF9C3), fg: Color(0xFF854D0E)),
  'OVERDUE': (bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412)),
  'BLOCKED': (bg: Color(0xFFFEE2E2), fg: Color(0xFF991B1B)),
  'ACTIVE': (bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'CLOSED': (bg: Color(0xFFF3F4F6), fg: Color(0xFF1F2937)),
};

// ── Normalisation wa.me (repli client de whatsapp-link) ────────────────────
/// Normalise un numéro de téléphone pour wa.me (format international sans +)
/// — miroir exact de la normalisation NestJS de whatsapp-link :
/// séparateurs retirés, 01XXXXXXXX → 229XXXXXXXX, 8 chiffres → 229 + numéro,
/// préfixes internationaux « + » / « 00 » retirés.
String _waIntlPhone(String raw) {
  String cleaned = raw.replaceAll(RegExp(r'[\s\-().]'), '').trim();
  if (cleaned.isEmpty) return '';
  if (RegExp(r'^01\d{8}$').hasMatch(cleaned)) {
    cleaned = '229${cleaned.substring(2)}';
  } else if (RegExp(r'^\d{8}$').hasMatch(cleaned) &&
      !cleaned.startsWith('00')) {
    cleaned = '229$cleaned';
  } else if (cleaned.startsWith('+')) {
    cleaned = cleaned.substring(1);
  } else if (cleaned.startsWith('00')) {
    cleaned = cleaned.substring(2);
  }
  return cleaned;
}

// ═══════════════════════════════════════════════════════════════════════════
// Widget public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceAccountsTab extends ConsumerStatefulWidget {
  /// Navigation croisée « Régime & Finance » (module Élèves →
  /// /app/finance/accounts?studentId=… web) : dès que les comptes sont
  /// chargés, le compte de cet élève est ouvert (détail + transactions),
  /// en paginant si nécessaire — miroir exact du useEffect web
  /// `accounts.find(a => a.studentId === preselectStudentId)`.
  const FinanceAccountsTab({super.key, this.presetStudentId});

  final String? presetStudentId;

  @override
  ConsumerState<FinanceAccountsTab> createState() => _FinanceAccountsTabState();
}

class _FinanceAccountsTabState extends ConsumerState<FinanceAccountsTab> {
  final _AccountsRepo _repo = _AccountsRepo(null);
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _yearId = '';
  List<_YearOpt> _years = const <_YearOpt>[];
  List<_ClassOpt> _classes = const <_ClassOpt>[];

  String _filterYearId = '';
  String _filterClassId = '';
  String _filterStatus = '';
  bool _showWithdrawn = false;
  int _page = 1;
  int _totalPages = 1;
  int _total = 0;
  double _sumTotalDue = 0;
  double _sumTotalPaid = 0;
  double _sumBalance = 0;
  double _sumArrears = 0;
  List<_Account> _accounts = const <_Account>[];
  Timer? _debounce;
  bool _presetConsumed = false;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _bootstrap();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Année effective = filtre utilisateur OU année enrichie du tenant
  /// (secours GET /academic-years/current) — comme le web.
  Future<void> _bootstrap() async {
    final String? tenantYear =
        ref.read(authControllerProvider).tenant?.academicYearId;
    String year = (tenantYear != null && tenantYear.isNotEmpty) ? tenantYear : '';
    if (year.isEmpty) year = await _repo.activeYearId() ?? '';
    if (!mounted) return;
    setState(() => _yearId = year);
    // Listes de référence en échec silencieux (comme le web).
    _loadReferenceLists();
    _load();
  }

  Future<void> _loadReferenceLists() async {
    final List<dynamic> res =
        await Future.wait(<Future<dynamic>>[_repo.years(), _repo.classes(_yearId)]);
    if (!mounted) return;
    setState(() {
      _years = res[0] as List<_YearOpt>;
      _classes = res[1] as List<_ClassOpt>;
    });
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
    final _AccountsPage? page = await _repo.accounts(
      academicYearId: _yearId,
      page: _page,
      limit: 50,
      classId: _filterClassId,
      status: _filterStatus,
      search: _searchCtrl.text.trim(),
      includeWithdrawn: _showWithdrawn,
    );
    if (!mounted) return;
    if (page == null) {
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les comptes élèves.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _accounts = page.items;
      _total = page.total;
      _totalPages = page.totalPages;
      _sumTotalDue = page.totalDue;
      _sumTotalPaid = page.totalPaid;
      _sumBalance = page.balance;
      _sumArrears = page.actualArrears;
    });
    // Pré-sélection « Régime & Finance » — toujours après le frame courant
    // (la feuille de détail ne doit jamais s'ouvrir pendant un build).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumePresetStudent();
    });
  }

  /// Navigation croisée « Régime & Finance » : ouvre le compte de l'élève
  /// ciblé dès qu'il apparaît dans une page chargée (pagine silencieusement
  /// s'il n'est pas sur la première page — l'élève est garanti trouvé
  /// tant que son compte existe pour l'année).
  Future<void> _consumePresetStudent() async {
    final String preset = widget.presetStudentId ?? '';
    if (preset.isEmpty || _presetConsumed || !mounted) return;
    final _Account? hit = _accounts
        .where((_Account a) => a.studentId == preset)
        .firstOrNull;
    if (hit != null) {
      _presetConsumed = true;
      _openAccountSheet(hit);
      return;
    }
    if (_page < _totalPages) {
      final int next = _page + 1;
      final _AccountsPage? more = await _repo.accounts(
        academicYearId: _yearId,
        page: next,
        limit: 50,
        classId: _filterClassId,
        status: _filterStatus,
        search: _searchCtrl.text.trim(),
        includeWithdrawn: _showWithdrawn,
      );
      if (!mounted) return;
      if (more != null && more.items.isNotEmpty) {
        setState(() {
          _page = next;
          _accounts = <_Account>[..._accounts, ...more.items];
          _totalPages = more.totalPages;
        });
        await _consumePresetStudent();
      }
    } else {
      _presetConsumed = true;
    }
  }

  /// « Charger plus » — pagination serveur page/limit identiques au web.
  Future<void> _loadMore() async {
    if (_loadingMore || _page >= _totalPages) return;
    setState(() => _loadingMore = true);
    final _AccountsPage? page = await _repo.accounts(
      academicYearId: _yearId,
      page: _page + 1,
      limit: 50,
      classId: _filterClassId,
      status: _filterStatus,
      search: _searchCtrl.text.trim(),
      includeWithdrawn: _showWithdrawn,
    );
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      if (page != null) {
        _page = _page + 1;
        _accounts = <_Account>[..._accounts, ...page.items];
        _totalPages = page.totalPages;
      }
    });
  }

  void _onSearchChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _page = 1);
      _load();
    });
  }

  void _setFilter(void Function() mutator) {
    _debounce?.cancel();
    setState(() {
      mutator();
      _page = 1;
    });
    _load();
  }

  List<_Account> get _sorted {
    // Tri alphabétique FR (nom + prénom) — identique au web.
    final List<_Account> out = <_Account>[..._accounts];
    out.sort((_Account a, _Account b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  // ── Feuilles d'action ───────────────────────────────────────────────────

  void _openAccountSheet(_Account account) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _AccountDetailSheet(
        repo: _repo,
        account: account,
        yearId: _yearId,
        isPromoter: _isPromoter,
        onChanged: _load,
      ),
    );
  }

  void _openNewPaymentSheet(_Account account) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _NewPaymentSheet(
        repo: _repo,
        yearId: _yearId,
        presetAccount: account,
        isPromoter: _isPromoter,
        onDone: _load,
      ),
    );
  }

  bool get _isPromoter {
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

  void _toast(String title, {String? desc, bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          desc == null || desc.isEmpty ? title : '$title\n$desc',
          style: const TextStyle(fontSize: 12.5, height: 1.35),
        ),
        backgroundColor:
            error ? HelmPalette.crimson600 : HelmPalette.graphite900,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── Toggle « Fondateur » (PromoterEligibilityToggle) ────────────────────
  void _onFounderToggle(_Account a) {
    // Le web n'affiche pas l'état initial (toggle toujours gris) : activer
    // ouvre le modal de motif ; désactiver n'est possible qu'après activation
    // dans la même session.
    _showFounderMotifSheet(a);
  }

  void _showFounderMotifSheet(_Account a) {
    final TextEditingController motifCtrl = TextEditingController();
    DateTime? expectedDate;
    bool loading = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext sheetCtx, void Function(VoidCallback) setSheet) {
            Future<void> submit() async {
              if (motifCtrl.text.trim().isEmpty) {
                _toast('Motif obligatoire',
                    desc:
                        'Veuillez saisir le motif justifiant le paiement direct au fondateur.',
                    error: true);
                return;
              }
              setSheet(() => loading = true);
              try {
                await _repo.activateFounderEligibility(
                  studentId: a.studentId,
                  academicYearId: _yearId,
                  motif: motifCtrl.text.trim(),
                  expectedDate: expectedDate,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
                _toast('Élève marqué',
                    desc:
                        '${a.name} sera exclu des encaissements standard et apparaîtra dans « Reçu par le fondateur ».');
              } catch (e) {
                _toast('Erreur',
                    desc: _ApiError.messageOf(e), error: true);
              }
            }

            return _SheetScaffold(
              title: 'Paiement au fondateur',
              subtitle: a.name,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Cet élève sera exclu de la liste standard des encaissements et apparaîtra dans « Reçu par le fondateur ».',
                    style: TextStyle(
                        fontSize: 12, color: Color(0xFF92400E), height: 1.4),
                  ),
                ),
                _FieldLabel('Motif *'),
                TextField(
                  controller: motifCtrl,
                  maxLines: 3,
                  decoration: _inputDeco(
                      'Ex: les parents paient directement au fondateur'),
                ),
                _FieldLabel('Date d\u2019échéance prévue (optionnel)'),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () async {
                    final DateTime? picked = await showDatePicker(
                      context: ctx,
                      initialDate: expectedDate ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                      helpText: 'Date d\u2019échéance',
                    );
                    if (picked != null) setSheet(() => expectedDate = picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 13),
                    decoration: _inputBox(),
                    child: Text(
                      expectedDate == null
                          ? 'Sélectionner une date'
                          : _kDateFmt.format(expectedDate!),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: expectedDate == null
                            ? HelmPalette.graphite500
                            : HelmPalette.graphite900,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                GradientButton(
                  label: loading ? 'Enregistrement...' : 'Marquer l\u2019élève',
                  loading: loading,
                  onPressed: loading ? null : submit,
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(() => motifCtrl.dispose());
  }

  // ── Export Excel natif (miroir exportStudentAccountsToExcel web) ─────────
  Future<void> _exportAccountsExcel() async {
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      final String yearLabel =
          ref.read(authControllerProvider).tenant?.academicYearName ?? '';
      return FinanceExcelExports.studentAccounts(
        yearLabel: yearLabel.isEmpty ? 'en cours' : yearLabel,
        rows: _sorted
            .map((_Account a) => (
                  student: a.name,
                  matricule: a.matricule,
                  classe: a.className,
                  due: a.totalDue,
                  paid: a.totalPaid,
                  arrears: a.actualArrears,
                  balance: a.balance,
                  status: a.status,
                ))
            .toList(),
      );
    });
  }

  // ── Export PDF natif (miroir exportStudentAccountsToPdf web) ─────────────
  Future<void> _exportAccountsPdf() async {
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      final String yearLabel =
          ref.read(authControllerProvider).tenant?.academicYearName ?? '';
      return FinancePdfExports.studentAccounts(
        yearLabel: yearLabel.isEmpty ? 'en cours' : yearLabel,
        rows: _sorted
            .map((_Account a) => (
                  student: a.name,
                  matricule: a.matricule,
                  classe: a.className,
                  due: a.totalDue,
                  paid: a.totalPaid,
                  arrears: a.actualArrears,
                  balance: a.balance,
                  status: a.status,
                ))
            .toList(),
      );
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Build
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (_loading && _accounts.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 84, radius: 14),
            ),
        ],
      );
    }
    if (_error != null && _accounts.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    final List<_Account> sorted = _sorted;
    final int shownFrom = _total == 0 ? 0 : 1;
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: () async {
        setState(() => _page = 1);
        await _load();
        _loadReferenceLists();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const Text(
            'Solde, total dû, payé et statut par élève et par année.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 10),
          _buildKpis(),
          const SizedBox(height: 12),
          _buildFilters(),
          const SizedBox(height: 12),
          // ── Comptes élèves ──
          Row(
            children: <Widget>[
              const Icon(Icons.manage_accounts,
                  size: 15, color: HelmPalette.graphite500),
              const SizedBox(width: 6),
              const Text(
                'Comptes élèves',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF334155),
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: sorted.isEmpty ? null : _exportAccountsExcel,
                icon: const Icon(Icons.grid_on_outlined,
                    size: 15, color: Color(0xFF047857)),
                label: const Text(
                  'Exporter Excel',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF047857),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  backgroundColor: const Color(0xFFECFDF5),
                  side: const BorderSide(color: Color(0xFFA7F3D0)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9)),
                ),
              ),
              const SizedBox(width: 8),
              // ⭐ 2026-12-12 — PLUS d'`Expanded` autour du bouton PDF :
              //    il devenait « carré » (pleine largeur) et n'avait plus la
              //    même silhouette que le bouton Excel (retour promoteur).
              //    Les deux boutons gardent maintenant leur largeur
              //    intrinsèque, parfaitement symétriques.
              OutlinedButton.icon(
                onPressed: sorted.isEmpty ? null : _exportAccountsPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined,
                    size: 15, color: Color(0xFFB91C1C)),
                label: const Text(
                  'Exporter PDF',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFB91C1C),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  backgroundColor: const Color(0xFFFEF2F2),
                  side: const BorderSide(color: Color(0xFFFECACA)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (sorted.isEmpty)
            HelmCard(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: <Widget>[
                  const Icon(Icons.people_outline,
                      size: 34, color: Color(0xFFCBD5E1)),
                  const SizedBox(height: 10),
                  Text(
                    _searchCtrl.text.trim().isNotEmpty
                        ? 'Aucun élève trouvé pour « ${_searchCtrl.text.trim()} ».'
                        : 'Aucun compte élève.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 13, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            )
          else ...<Widget>[
            ...sorted.asMap().entries.map(
                  (MapEntry<int, _Account> e) => FadeSlideIn(
                    delay: Duration(milliseconds: 30 * (e.key % 6)),
                    child: _AccountCard(
                      account: e.value,
                      selected: false,
                      onTap: () => _openAccountSheet(e.value),
                      onNewPayment: () => _openNewPaymentSheet(e.value),
                      onFounderToggle: () => _onFounderToggle(e.value),
                    ),
                  ),
                ),
            // Ligne TOTAUX en rouge — comme le web.
            Container(
              margin: const EdgeInsets.only(top: 4, bottom: 6),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFCA5A5), width: 1.2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'TOTAUX (${sorted.length} élève(s) affiché(s))',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _totalsRow('Total dû', _fmtMoney(sorted.fold<double>(
                      0, (double s, _Account a) => s + a.totalDue))),
                  _totalsRow('Arriérés', _fmtMoney(sorted.fold<double>(
                      0, (double s, _Account a) => s + a.actualArrears))),
                  _totalsRow('Payé', _fmtMoney(sorted.fold<double>(
                      0, (double s, _Account a) => s + a.totalPaid))),
                  _totalsRow('Solde', _fmtMoney(sorted.fold<double>(
                      0, (double s, _Account a) => s + a.balance))),
                ],
              ),
            ),
          ],
          // ── Pagination « Charger plus » (params page/limit identiques) ──
          if (_totalPages > 1) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Affichage '
                  '${_total > 0 ? '$shownFrom-${(_page * 50 < _total ? _page * 50 : _total)}' : '0'}'
                  ' sur $_total élève(s) — page $_page/$_totalPages',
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
        ],
      ),
    );
  }

  Widget _totalsRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(label,
              style: const TextStyle(
                  fontSize: 11.5, color: Color(0xFFB91C1C))),
          Text(value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFFB91C1C),
              )),
        ],
      ),
    );
  }

  // ── KPIs globaux (sommes agrégées serveur) ──────────────────────────────
  Widget _buildKpis() {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.5,
      children: <Widget>[
        _KpiCard(
          label: 'Élèves',
          value: _kMoney.format(_total),
          sub: 'compte(s) au total',
          color: const Color(0xFF64748B),
          icon: Icons.people_outline,
        ),
        _KpiCard(
          label: 'Total dû',
          value: _fmtMoney(_sumTotalDue),
          sub: _sumArrears > 0 ? 'dont arriérés : ${_fmtMoney(_sumArrears)}' : '',
          subColor: const Color(0xFFD97706),
          color: const Color(0xFFBE123C),
          icon: Icons.account_balance_wallet_outlined,
        ),
        _KpiCard(
          label: 'Total payé',
          value: _fmtMoney(_sumTotalPaid),
          sub: 'encaissements cumulés',
          color: const Color(0xFF047857),
          icon: Icons.trending_up,
        ),
        _KpiCard(
          label: 'Reste à payer',
          value: _fmtMoney(_sumBalance),
          sub: 'solde global restant',
          color: _sumBalance > 0
              ? const Color(0xFFB45309)
              : const Color(0xFF047857),
          icon: Icons.error_outline,
        ),
      ],
    );
  }

  // ── Filtres (année, recherche, classe, statut, abandonnés) ─────────────
  Widget _buildFilters() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _DropdownField<String>(
                  label: 'Année scolaire',
                  value: _filterYearId,
                  items: <MapEntry<String, String>>[
                    const MapEntry<String, String>('Année courante', ''),
                    ..._years
                        .where((_YearOpt y) => y.id != _yearId)
                        .map((_YearOpt y) => MapEntry<String, String>(y.name, y.id)),
                  ],
                  onChanged: (String v) =>
                      _setFilter(() => _filterYearId = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DropdownField<String>(
                  label: 'Classe',
                  value: _filterClassId,
                  items: <MapEntry<String, String>>[
                    const MapEntry<String, String>('Toutes les classes', ''),
                    ..._classes
                        .map((_ClassOpt c) => MapEntry<String, String>(c.name, c.id)),
                  ],
                  onChanged: (String v) => _setFilter(() => _filterClassId = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _FieldLabel('Rechercher'),
          TextField(
            controller: _searchCtrl,
            onChanged: _onSearchChanged,
            decoration: _inputDeco('Nom, prénom ou matricule...')
                .copyWith(prefixIcon: const Icon(Icons.search, size: 18)),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _DropdownField<String>(
                  label: 'Statut',
                  value: _filterStatus,
                  items: const <MapEntry<String, String>>[
                    MapEntry<String, String>('Tous les statuts', ''),
                    MapEntry<String, String>('Payé', 'PAID'),
                    MapEntry<String, String>('Partiel', 'PARTIAL'),
                    MapEntry<String, String>('En retard', 'OVERDUE'),
                    MapEntry<String, String>('Bloqué', 'BLOCKED'),
                    MapEntry<String, String>('Actif', 'ACTIVE'),
                  ],
                  onChanged: (String v) => _setFilter(() => _filterStatus = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const _FieldLabel('Abandonnés'),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _setFilter(
                          () => _showWithdrawn = !_showWithdrawn),
                      child: Container(
                        height: 44,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: _showWithdrawn
                              ? const Color(0xFFFEF3C7)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _showWithdrawn
                                ? const Color(0xFFFCD34D)
                                : HelmPalette.borderLight,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _showWithdrawn
                                    ? const Color(0xFFF59E0B)
                                    : const Color(0xFFCBD5E1),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                                _showWithdrawn ? 'Affichés' : 'Masqués',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _showWithdrawn
                                      ? const Color(0xFF92400E)
                                      : const Color(0xFF475569),
                                )),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte KPI — style web (bg blanc, bordure slate-200, valeur colorée)
// ═══════════════════════════════════════════════════════════════════════════
class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
    this.sub = '',
    this.subColor = const Color(0xFF94A3B8),
  });

  final String label;
  final String value;
  final String sub;
  final Color color;
  final Color subColor;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Flexible(
                child: Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 9.5,
                    letterSpacing: 0.4,
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(icon, size: 14, color: color.withValues(alpha: 0.65)),
            ],
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
          if (sub.isNotEmpty)
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 9.5, color: subColor),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte compte — couleurs de ligne du web (fond + bordure gauche par statut)
// ═══════════════════════════════════════════════════════════════════════════
class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.selected,
    required this.onTap,
    required this.onNewPayment,
    required this.onFounderToggle,
  });

  final _Account account;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onNewPayment;
  final VoidCallback onFounderToggle;

  ({Color bg, Color border}) get _rowColors {
    if (account.balance <= 0) {
      return (bg: const Color(0xFFF0FDF4), border: const Color(0xFF22C55E));
    }
    if (account.totalPaid <= 0) {
      return (bg: const Color(0xFFFEF2F2), border: const Color(0xFFEF4444));
    }
    if (account.status == 'OVERDUE' || account.status == 'BLOCKED') {
      return (bg: const Color(0xFFFFF7ED), border: const Color(0xFFF97316));
    }
    return (bg: const Color(0xFFFFFBEB), border: const Color(0xFFFBBF24));
  }

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color border}) rc = _rowColors;
    final _Breakdown inscription = account.breakdownFor('INSCRIPTION');
    final _Breakdown reinscription = account.breakdownFor('REINSCRIPTION');
    final _Breakdown tuition = account.breakdownFor('TUITION');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: rc.bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border(
                left: BorderSide(color: rc.border, width: 4),
                top: BorderSide(
                    color: selected
                        ? HelmPalette.navy600
                        : rc.border.withValues(alpha: 0.35)),
                right: BorderSide(
                    color: selected
                        ? HelmPalette.navy600
                        : rc.border.withValues(alpha: 0.35)),
                bottom: BorderSide(
                    color: selected
                        ? HelmPalette.navy600
                        : rc.border.withValues(alpha: 0.35)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        account.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    // Statut (badge exact web)
                    _statusBadge(account.status),
                  ],
                ),
                if (account.matricule.isNotEmpty ||
                    account.className.isNotEmpty ||
                    account.enrollmentType.isNotEmpty ||
                    account.hasOverride) ...<Widget>[
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (account.matricule.isNotEmpty)
                        Text(account.matricule,
                            style: const TextStyle(
                                fontSize: 10.5,
                                color: Color(0xFF64748B))),
                      if (account.className.isNotEmpty)
                        Text(account.className,
                            style: const TextStyle(
                                fontSize: 10.5,
                                color: Color(0xFF64748B))),
                      if (account.enrollmentType.isNotEmpty)
                        _miniBadge(
                          account.enrollmentType == 'NEW'
                              ? 'Nouveau'
                              : 'Ancien',
                          fg: account.enrollmentType == 'NEW'
                              ? HelmPalette.navy700
                              : const Color(0xFFB45309),
                          bg: account.enrollmentType == 'NEW'
                              ? const Color(0xFFDBEAFE)
                              : const Color(0xFFFEF3C7),
                          border: account.enrollmentType == 'NEW'
                              ? const Color(0xFFBFDBFE)
                              : const Color(0xFFFDE68A),
                        ),
                      if (account.hasOverride)
                        _miniBadge(
                          'Pers.',
                          fg: const Color(0xFF7E22CE),
                          bg: const Color(0xFFFAF5FF),
                          border: const Color(0xFFD8B4FE),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _moneyCell(
                        'Total dû',
                        _fmtMoney(account.totalDue),
                        valueColor: const Color(0xFFB91C1C),
                        sub: account.actualArrears > 0
                            ? 'dont arriérés : ${_fmtMoney(account.actualArrears)}'
                            : null,
                        subColor: const Color(0xFFD97706),
                      ),
                    ),
                    Expanded(
                      child: _moneyCell(
                        'Arriérés',
                        account.actualArrears > 0
                            ? _fmtMoney(account.actualArrears)
                            : '—',
                        valueColor: account.actualArrears > 0
                            ? const Color(0xFFB45309)
                            : const Color(0xFFCBD5E1),
                        sub: account.feeArrearsCount > 0
                            ? '${account.feeArrearsCount} arriéré${account.feeArrearsCount > 1 ? 's' : ''} (multi-année)'
                            : null,
                        subColor: const Color(0xFFF59E0B),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _moneyCell(
                        'Payé',
                        _fmtMoney(account.totalPaid),
                        valueColor: const Color(0xFF047857),
                      ),
                    ),
                    Expanded(
                      child: _moneyCell(
                        'Solde',
                        _fmtMoney(account.balance),
                        valueColor: account.balance <= 0
                            ? const Color(0xFF16A34A)
                            : const Color(0xFFDC2626),
                      ),
                    ),
                  ],
                ),
                // Détail par frais (Inscription / Réinscription / Scolarité)
                if (inscription.initialAmount > 0 ||
                    reinscription.initialAmount > 0 ||
                    tuition.initialAmount > 0) ...<Widget>[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: <Widget>[
                        if (inscription.initialAmount > 0)
                          _feeRow('Inscription', inscription),
                        if (reinscription.initialAmount > 0)
                          _feeRow('Réinscription', reinscription),
                        if (tuition.initialAmount > 0)
                          _feeRow('Scolarité', tuition),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    // Toggle « Fondateur » — paiement direct au fondateur.
                    _FounderToggle(onToggle: onFounderToggle),
                    const SizedBox(width: 6),
                    const Text('Fondateur',
                        style: TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B))),
                    const Spacer(),
                    GradientButton(
                      label: 'Nouvel encaissement',
                      icon: Icons.add,
                      height: 38,
                      onPressed: onNewPayment,
                      gradient: const LinearGradient(
                        colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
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

  Widget _feeRow(String label, _Breakdown b) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text('$label :',
              style:
                  const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
          Text(_fmtMoney(b.initialAmount),
              style:
                  const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
        ],
      ),
    );
  }

  Widget _moneyCell(
    String label,
    String value, {
    required Color valueColor,
    String? sub,
    Color subColor = const Color(0xFF94A3B8),
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 8.5,
                letterSpacing: 0.3,
                fontWeight: FontWeight.w600,
                color: Color(0xFF94A3B8))),
        Text(value,
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: valueColor)),
        if (sub != null && sub.isNotEmpty)
          Text(sub,
              style: TextStyle(fontSize: 9.5, color: subColor)),
      ],
    );
  }

  Widget _statusBadge(String status) {
    final ({Color bg, Color fg}) c =
        _kStatusColors[status] ??
            (bg: const Color(0xFFF3F4F6), fg: const Color(0xFF1F2937));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        status.isEmpty ? '—' : status,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: c.fg,
        ),
      ),
    );
  }

  Widget _miniBadge(String label,
      {required Color fg, required Color bg, required Color border}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 9, fontWeight: FontWeight.w800, color: fg)),
    );
  }
}

/// Toggle « paiement direct au fondateur » — visuel du web (pill ambre).
class _FounderToggle extends StatefulWidget {
  const _FounderToggle({required this.onToggle});

  final VoidCallback onToggle;

  @override
  State<_FounderToggle> createState() => _FounderToggleState();
}

class _FounderToggleState extends State<_FounderToggle> {
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onToggle,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        width: 34,
        height: 19,
        decoration: BoxDecoration(
          color: const Color(0xFFD1D5DB),
          borderRadius: BorderRadius.circular(999),
        ),
        padding: const EdgeInsets.all(2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 15,
            height: 15,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
            ),
            child: const Icon(Icons.workspace_premium,
                size: 10, color: Color(0xFFD97706)),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille détail compte + historique des encaissements (panneau droit web)
// ═══════════════════════════════════════════════════════════════════════════
class _AccountDetailSheet extends ConsumerStatefulWidget {
  const _AccountDetailSheet({
    required this.repo,
    required this.account,
    required this.yearId,
    required this.isPromoter,
    required this.onChanged,
  });

  final _AccountsRepo repo;
  final _Account account;
  final String yearId;
  final bool isPromoter;
  final VoidCallback onChanged;

  @override
  ConsumerState<_AccountDetailSheet> createState() =>
      _AccountDetailSheetState();
}

class _AccountDetailSheetState extends ConsumerState<_AccountDetailSheet> {
  bool _loading = true;
  bool _unblocking = false;
  _AccountDetail? _detail;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final _AccountDetail? d = await widget.repo.accountDetails(widget.account.id);
    if (!mounted) return;
    setState(() {
      _detail = d;
      _loading = false;
    });
  }

  // ⭐ Export « Historique des encaissements » en PDF natif (miroir web
  //    StudentAccountsContent.handleExportStudentHistory →
  //    exportStudentHistoryToPdf — le builder mobile existe depuis
  //    2026-12-09, il est désormais branché à un bouton).
  Future<void> _exportHistoryPdf() async {
    final _AccountDetail? detail = _detail;
    if (detail == null) return;
    const Map<String, String> methodLabels = <String, String>{
      'CASH': 'Espèces',
      'MOBILE_MONEY': 'Mobile Money',
      'WIRE': 'Virement',
      'FEDAPAY': 'Fedapay',
    };
    final bool ok = await FinancePdfExports.studentHistory(
      student: widget.account.name,
      classe: widget.account.className,
      due: detail.totalDue,
      paid: detail.totalPaid,
      balance: detail.balance,
      rows: detail.transactions
          .map((_Txn t) => (
                date: DateTime.tryParse(t.createdAt),
                receipt: t.receiptNumber,
                label: t.reference,
                amount: t.amount,
                method: methodLabels[t.paymentMethod] ?? t.paymentMethod,
                status: t.type,
              ))
          .toList(),
    );
    if (!mounted) return;
    if (!ok) {
      _toast('Export impossible',
          desc: "Le PDF de l'historique n'a pas pu être généré.", error: true);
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

  // ── Envoi du reçu multi-canal (identique au web) ────────────────────────
  Future<void> _resend(_Txn t, List<String> channels, String channelLabel) async {
    try {
      final Map<String, dynamic> r = await widget.repo.resendReceipt(t.id, channels);
      final Map<String, dynamic> s = _m(r['channels']?[channelLabel]);
      final String status = _s(s['status']);
      if (status == 'skipped') {
        _toast('Contact manquant',
            desc: _s(s['reason'] ?? s['error']) , error: true);
      } else if (status == 'failed') {
        _toast('Échec d\u2019envoi',
            desc: _s(s['error']) , error: true);
      } else if (channelLabel == 'helm_connect') {
        _toast('Reçu envoyé',
            desc: 'Helm Connect envoyé au parent${_s(s['to']).isNotEmpty ? ' (conv ${_s(s['to']).substring(0, _s(s['to']).length < 8 ? _s(s['to']).length : 8)}...)' : ''}');
      } else {
        _toast('Reçu envoyé',
            desc: '$channelLabel envoyé${_s(s['to']).isNotEmpty ? ' à ${_s(s['to'])}' : ''}');
      }
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
  }

  Future<void> _showWhatsAppMenu(_Txn t) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _ActionSheet(
        title: 'Envoyer le reçu par WhatsApp',
        options: <_SheetOption>[
          _SheetOption(
            // ⭐ 2026-12-12 — VRAIE icône WhatsApp officielle (miroir web).
            icon: Icons.chat_bubble_outline,
            customIcon: OfficialIcons.whatsapp(size: 17),
            label: 'Envoi rapide (lien)',
            color: const Color(0xFF059669),
            onTap: () async {
              Navigator.of(ctx).pop();
              // Voie API — lien wa.me prêt par le backend.
              Map<String, dynamic> data = const <String, dynamic>{};
              try {
                data = await widget.repo.whatsappLink(t.id);
              } catch (_) {
                // ⭐ 2026-12-14 — l'endpoint peut échouer (réseau, _getRaw
                //    avale l'erreur → _ApiError) : ne PAS rester dans une
                //    impasse, repli 100 % client ci-dessous.
              }
              String url = _s(data['url']);
              String message = _s(data['message']);
              String phone = _s(data['phone']);
              if (url.isEmpty) {
                // Repli client : téléphone du responsable (GET
                // /students/:id/guardians) + lien wa.me reconstruit
                // localement (montant, élève, date) — l'envoi rapide ne
                // doit jamais mourir sur une erreur d'endpoint.
                final String? localPhone = await widget.repo
                    .primaryParentPhone(widget.account.studentId);
                if (localPhone == null || localPhone.isEmpty) {
                  _toast('Pas de téléphone',
                      desc: 'Aucun numéro de parent trouvé pour cet élève — '
                          'ajoutez un responsable dans sa fiche.',
                      error: true);
                  return;
                }
                phone = localPhone;
                message = _waReceiptMessage(t);
                final String intl = _waIntlPhone(localPhone);
                if (intl.isEmpty) {
                  _toast('Pas de téléphone',
                      desc: 'Le numéro du parent n\'est pas exploitable '
                          '(${localPhone}).',
                      error: true);
                  return;
                }
                url =
                    'https://wa.me/$intl?text=${Uri.encodeComponent(message)}';
              }
              if (!mounted) return;
              // Ouverture directe de WhatsApp (app native) — le message
              // pré-rempli est porté par l'URL wa.me.
              final bool opened = await launchExternalUrl(url);
              if (!mounted) return;
              if (!opened) {
                _showLinkSheet(
                  title: 'WhatsApp — message pré-rempli',
                  url: url,
                  message: message,
                  phone: phone,
                );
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
                    await widget.repo.resendReceipt(t.id, <String>['whatsapp']);
                final Map<String, dynamic> s = _m(r['channels']?['whatsapp']);
                final String status = _s(s['status']);
                if (status == 'blocked') {
                  _toast('WhatsApp bloqué (quota)',
                      desc:
                          '${_s(s['error'])} — envoyez le reçu par lien WhatsApp à la place.',
                      error: true);
                } else if (status == 'skipped') {
                  _toast('Contact manquant',
                      desc: _s(s['reason']), error: true);
                } else if (status == 'failed') {
                  _toast('Échec d\u2019envoi',
                      desc: _s(s['error']), error: true);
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

  void _showLinkSheet({
    required String title,
    required String url,
    String message = '',
    String phone = '',
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _LinkSheet(
        title: title,
        url: url,
        message: message,
        phone: phone,
      ),
    );
  }

  /// Message WhatsApp de reçu construit LOCALEMENT (repli quand l'endpoint
  /// wa.me est indisponible) — mêmes lignes que le message backend :
  /// montant, élève, classe, n° reçu, date.
  String _waReceiptMessage(_Txn t) {
    final String school = ref.read(authControllerProvider).tenant?.name ?? '';
    final String schoolName =
        school.isEmpty ? 'l\'établissement' : school;
    final String classe = widget.account.className.isEmpty
        ? '—'
        : widget.account.className;
    final String receipt =
        t.receiptNumber.isEmpty ? '—' : t.receiptNumber;
    return 'Bonjour Monsieur/Madame,\n\n'
        'Nous confirmons la réception du paiement pour '
        '${widget.account.name} (Classe: $classe) auprès de $schoolName.\n\n'
        'Reçu n° : $receipt\n'
        'Montant : ${_fmtMoney(t.amount)}\n'
        'Date : ${_fmtDate(t.createdAt)}\n\n'
        'Cordialement,\nLe Service Comptable — $schoolName';
  }

  // ── Édition / suppression (promoteur uniquement) ────────────────────────
  void _openEdit(_Txn t) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _EditPaymentSheet(
        repo: widget.repo,
        txn: t,
        studentName: widget.account.name,
        onSuccess: (Map<String, dynamic> result) {
          Navigator.of(ctx).pop();
          final String warning = _s(result['warning']);
          if (warning.isNotEmpty) {
            _toast('Paiement modifié', desc: warning);
          } else {
            _toast('Paiement modifié',
                desc:
                    'Reçu ${_s(result['receiptNumber'])} mis à jour — soldes et imputations recalculés.');
          }
          widget.onChanged();
          _load();
        },
      ),
    );
  }

  void _openDelete(_Txn t) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _DeletePaymentSheet(
        repo: widget.repo,
        txn: t,
        onDeleted: () {
          Navigator.of(ctx).pop();
          _toast('Paiement supprimé',
              desc:
                  'Reçu ${t.receiptNumber} (${_fmtMoney(t.amount)}) supprimé — soldes et imputations recalculés.');
          widget.onChanged();
          _load();
        },
      ),
    );
  }

  // ── Déblocage de compte (motif obligatoire) ─────────────────────────────
  Future<void> _unblock() async {
    final TextEditingController reasonCtrl = TextEditingController();
    final String? reason = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => _UnblockSheet(reasonCtrl: reasonCtrl),
    );
    reasonCtrl.dispose();
    if (reason == null || reason.trim().isEmpty) return;
    setState(() => _unblocking = true);
    try {
      await widget.repo.unblock(widget.account.id, reason.trim());
      _toast('Compte débloqué',
          desc: 'Le compte a été débloqué avec succès.');
      widget.onChanged();
      _load();
    } catch (e) {
      _toast('Erreur', desc: _ApiError.messageOf(e), error: true);
    }
    if (mounted) setState(() => _unblocking = false);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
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
                    Expanded(
                      child: Text(
                        widget.account.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                    if (widget.account.isBlocked)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _unblocking
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              )
                            : InkWell(
                                onTap: _unblock,
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFB91C1C),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text('Débloquer',
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white)),
                                ),
                              ),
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
                child: _loading
                    ? ListView(
                        controller: sc,
                        padding: const EdgeInsets.all(16),
                        children: <Widget>[
                          for (int i = 0; i < 6; i++)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: ShimmerBox(
                                  width: double.infinity,
                                  height: 70,
                                  radius: 12),
                            ),
                        ],
                      )
                    : ListView(
                        controller: sc,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: <Widget>[
                          _detailHeader(),
                          if (_detail != null) ...<Widget>[
                            if (_detail!.feeArrears.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 10),
                              _arrearsCard(_detail!.feeArrears),
                            ],
                            const SizedBox(height: 10),
                            _breakdownsCard(_detail!.breakdowns),
                            if (_detail!.overrides.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 10),
                              _overridesCard(_detail!.overrides),
                            ],
                          ],
                          const SizedBox(height: 12),
                          _historySection(),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _detailHeader() {
    final _AccountDetail? d = _detail;
    final double arrears =
        d == null ? widget.account.actualArrears : d.actualArrears;
    final String status = d == null ? widget.account.status : d.status;
    final ({Color bg, Color fg}) c = _kStatusColors[status] ??
        (bg: const Color(0xFFF3F4F6), fg: const Color(0xFF1F2937));
    return HelmCard(
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                  child: _kv('Total dû',
                      _fmtMoney(d?.totalDue ?? widget.account.totalDue),
                      valueColor: const Color(0xFFB91C1C),
                      sub: arrears > 0
                          ? 'dont arriérés : ${_fmtMoney(arrears)}'
                          : null)),
              Expanded(
                  child: _kv('Total payé',
                      _fmtMoney(d?.totalPaid ?? widget.account.totalPaid),
                      valueColor: const Color(0xFF047857))),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                  child: _kv('Solde',
                      _fmtMoney(d?.balance ?? widget.account.balance),
                      valueColor: (d?.balance ?? widget.account.balance) <= 0
                          ? const Color(0xFF16A34A)
                          : const Color(0xFFDC2626))),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text('Statut',
                        style: TextStyle(
                            fontSize: 9.5,
                            letterSpacing: 0.3,
                            color: Color(0xFF64748B))),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.bg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(status,
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: c.fg)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (arrears > 0) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                const Text('Arriérés (multi-année) :',
                    style: TextStyle(
                        fontSize: 11.5, color: Color(0xFF64748B))),
                const SizedBox(width: 6),
                Text(_fmtMoney(arrears),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFB45309))),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _kv(String label, String value,
      {required Color valueColor, String? sub}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label,
            style: const TextStyle(
                fontSize: 9.5,
                letterSpacing: 0.3,
                color: Color(0xFF64748B))),
        const SizedBox(height: 2),
        Text(value,
            style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: valueColor)),
        if (sub != null && sub.isNotEmpty)
          Text(sub,
              style: const TextStyle(
                  fontSize: 9.5, color: Color(0xFFD97706))),
      ],
    );
  }

  Widget _arrearsCard(List<_FeeArrear> arrears) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('📅 Arriérés par année scolaire',
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF92400E))),
          const SizedBox(height: 8),
          for (_FeeArrear a in arrears)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(a.academicYearName,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF0F172A))),
                        if (a.notes.isNotEmpty)
                          Text(a.notes,
                              style: const TextStyle(
                                  fontSize: 9.5, color: Color(0xFF64748B))),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text('${_fmtMoney(a.balanceDue)} FCFA',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFBE123C))),
                      Text(
                          'Dû : ${_fmtMoney(a.totalDue)} · Payé : ${_fmtMoney(a.totalPaid)}',
                          style: const TextStyle(
                              fontSize: 9.5, color: Color(0xFF64748B))),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _breakdownsCard(List<_Breakdown> breakdowns) {
    final double arrears = _detail?.actualArrears ?? 0;
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('Détail par frais',
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF334155))),
          const SizedBox(height: 6),
          if (arrears > 0)
            _breakdownRow(
              label: 'Arriéré (multi-année)',
              value: '${_fmtMoney(arrears)} — Non payé',
              isArrear: true,
            ),
          for (_Breakdown b in breakdowns)
            _breakdownRow(
              label: b.name,
              value:
                  '${b.hasOverride && b.feeStructureTotal > 0 ? '${_fmtMoney(b.feeStructureTotal)} → ' : ''}${_fmtMoney(b.initialAmount)} — Soldé: ${_fmtMoney(b.paidAmount)}',
              override: b.hasOverride,
            ),
        ],
      ),
    );
  }

  Widget _breakdownRow({
    required String label,
    required String value,
    bool override = false,
    bool isArrear = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF475569))),
                ),
                if (override) ...<Widget>[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAF5FF),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFD8B4FE)),
                    ),
                    child: const Text('Pers.',
                        style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF7E22CE))),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: isArrear || override ? FontWeight.w700 : FontWeight.w500,
              color: override
                  ? const Color(0xFF7E22CE)
                  : isArrear
                      ? const Color(0xFFB45309)
                      : const Color(0xFF334155),
            ),
          ),
        ],
      ),
    );
  }

  Widget _overridesCard(List<_FeeOverride> overrides) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF5FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD8B4FE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
              'Personnalisations appliquées (${overrides.length})',
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF581C87))),
          const SizedBox(height: 8),
          for (_FeeOverride o in overrides)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFEDE9FE)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(o.feeName,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A))),
                        Text(
                          '${o.className.isNotEmpty ? 'Classe: ${o.className} · ' : ''}'
                          '${o.reduction > 0 ? 'Réduction: ${_fmtMoney(o.reduction)} (${o.reductionPct}%)' : 'Aucune réduction'}',
                          style: const TextStyle(
                              fontSize: 10.5, color: Color(0xFF64748B)),
                        ),
                        Text('Motif: ${o.reason}',
                            style: const TextStyle(
                                fontSize: 10.5,
                                fontStyle: FontStyle.italic,
                                color: Color(0xFF64748B))),
                        if (o.creatorName.isNotEmpty)
                          Text(
                              'Par ${o.creatorName} · ${_fmtDate(o.createdAt)}',
                              style: const TextStyle(
                                  fontSize: 9.5, color: Color(0xFF94A3B8))),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(_fmtMoney(o.originalAmount),
                          style: const TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF94A3B8),
                              decoration: TextDecoration.lineThrough)),
                      Text(_fmtMoney(o.customAmount),
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF047857))),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ── Historique des encaissements (tableau droit web) ────────────────────
  Widget _historySection() {
    final List<_Txn> txns = _detail?.transactions ?? const <_Txn>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Icon(Icons.receipt_long,
                size: 15, color: Color(0xFF64748B)),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Historique des encaissements',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF334155)),
              ),
            ),
            PillButton(
              label: 'PDF',
              icon: Icons.picture_as_pdf_outlined,
              onPressed: _exportHistoryPdf,
              color: const Color(0xFF047857),
              bg: Colors.white,
              compact: true,
            ),
            const SizedBox(width: 6),
            GradientButton(
              label: 'Nouvel encaissement',
              icon: Icons.add,
              // ⭐ 2026-12-12 — 32 → 38 : à 32 px, le libellé (padding
              //    horizontal désormais garanti par GradientButton) était
              //    visuellement écrasé « collé » (retour promoteur).
              height: 38,
              onPressed: () {
                Navigator.of(context).pop();
                final BuildContext outer = context;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  showModalBottomSheet<void>(
                    context: outer,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (BuildContext ctx) => _NewPaymentSheet(
                      repo: widget.repo,
                      yearId: widget.yearId,
                      presetAccount: widget.account,
                      isPromoter: widget.isPromoter,
                      onDone: () {
                        widget.onChanged();
                        _load();
                      },
                    ),
                  );
                });
              },
              gradient: const LinearGradient(
                colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (txns.isEmpty)
          HelmCard(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: <Widget>[
                const Icon(Icons.schedule,
                    size: 34, color: Color(0xFFCBD5E1)),
                const SizedBox(height: 10),
                const Text(
                  'Aucun paiement enregistré pour cet élève.',
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ],
            ),
          )
        else ...<Widget>[
          for (_Txn t in txns)
            _TxnTile(
              txn: t,
              isPromoter: widget.isPromoter,
              // ⭐ 2026-12-12 — VISUALISER = aperçu PDF dans l'app (web) ;
              //    TÉLÉCHARGER = fichier réel dans Téléchargements publics.
              onViewReceipt: () =>
                  viewTransactionReceipt(context, widget.repo, t.id),
              onDownloadReceipt: () => downloadTransactionReceipt(
                  context,
                  widget.repo,
                  t.id,
                  'Reçu ${t.receiptNumber.isEmpty ? t.id : t.receiptNumber}'),
              onEmail: () => _resend(t, <String>['email'], 'email'),
              onSms: () => _resend(t, <String>['sms'], 'sms'),
              onWhatsApp: () => _showWhatsAppMenu(t),
              onHelmConnect: () =>
                  _resend(t, <String>['helm_connect'], 'helm_connect'),
              onEdit: () => _openEdit(t),
              onDelete: () => _openDelete(t),
            ),
          // Récapitulatif du total payé (identique au web)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text('Total encaissé :',
                    style: TextStyle(
                        fontSize: 12.5, color: Color(0xFF64748B))),
                Text(
                  _fmtMoney(txns.fold<double>(
                      0, (double s, _Txn t) => s + t.amount)),
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857)),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Tuile transaction (ligne d'historique) + actions
// ═══════════════════════════════════════════════════════════════════════════
class _TxnTile extends StatelessWidget {
  const _TxnTile({
    required this.txn,
    required this.isPromoter,
    required this.onViewReceipt,
    required this.onDownloadReceipt,
    required this.onEmail,
    required this.onSms,
    required this.onWhatsApp,
    required this.onHelmConnect,
    required this.onEdit,
    required this.onDelete,
  });

  final _Txn txn;
  final bool isPromoter;
  final VoidCallback onViewReceipt;

  /// ⭐ 2026-12-12 — « Télécharger » est désormais DISTINCT de « Visualiser » :
  ///    fichier réel dans Téléchargements (miroir web).
  final VoidCallback onDownloadReceipt;
  final VoidCallback onEmail;
  final VoidCallback onSms;
  final VoidCallback onWhatsApp;
  final VoidCallback onHelmConnect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  String get _methodLabel => const <String, String>{
        'CASH': 'Espèces',
        'MOBILE_MONEY': 'Mobile Money',
        'WIRE': 'Virement',
        'FEDAPAY': 'Fedapay',
      }[txn.paymentMethod] ??
      (txn.paymentMethod.isEmpty ? '—' : txn.paymentMethod);

  @override
  Widget build(BuildContext context) {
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
                Text(_fmtMoney(txn.amount),
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF047857))),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFD1D5DB)),
                  ),
                  child: Text(_methodLabel,
                      style: const TextStyle(
                          fontSize: 10, color: Color(0xFF111827))),
                ),
                Text(_fmtDate(txn.createdAt),
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF4B5563))),
                if (_fmtTime(txn.createdAt).isNotEmpty)
                  Text(_fmtTime(txn.createdAt),
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF4B5563))),
                if (txn.reference.isNotEmpty)
                  Text(txn.reference,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10, color: Color(0xFF64748B))),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                // ⭐ 2026-12-12 — boutons DISTINCTS : Visualiser = aperçu PDF
                //    dans l'app (comme le web) ; Télécharger = fichier dans
                //    Téléchargements publics (avant : les DEUX lançaient le
                //    même partage système).
                _iconAction(Icons.visibility, 'Visualiser le reçu',
                    onTap: onViewReceipt),
                _iconAction(Icons.download_outlined,
                    'Télécharger le reçu PDF', onTap: onDownloadReceipt),
                _iconActionWith(OfficialIcons.gmail(size: 15),
                    'Envoyer par email', onTap: onEmail),
                _iconActionWith(OfficialIcons.sms(size: 15), 'Envoyer par SMS',
                    onTap: onSms),
                _iconActionWith(OfficialIcons.whatsapp(size: 15),
                    'Envoyer par WhatsApp',
                    onTap: onWhatsApp),
                _iconActionWith(OfficialIcons.helmConnect(size: 15),
                    'Envoyer par Helm Connect',
                    onTap: onHelmConnect),
                if (isPromoter && txn.type != 'REVERSAL') ...<Widget>[
                  _iconAction(Icons.edit_outlined,
                      'Modifier ce paiement (promoteur)',
                      color: const Color(0xFFD97706),
                      onTap: onEdit),
                  _iconAction(Icons.delete_outline,
                      'Supprimer ce paiement (promoteur)',
                      color: const Color(0xFFDC2626),
                      onTap: onDelete),
                ],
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

  /// ⭐ 2026-12-12 — variante à icône OFFICIELLE (SVG WhatsApp / Gmail / SMS /
  /// Helm Connect, miroir web OfficialIcons.tsx) au lieu du Material générique.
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
// Feuille « Nouvel encaissement » — champs exacts du NewPaymentModal web
// (preset ACCOUNT : élève préréglé, carte récap + solde en direct)
// ═══════════════════════════════════════════════════════════════════════════
class _NewPaymentSheet extends ConsumerStatefulWidget {
  const _NewPaymentSheet({
    required this.repo,
    required this.yearId,
    required this.presetAccount,
    required this.isPromoter,
    required this.onDone,
  });

  final _AccountsRepo repo;
  final String yearId;
  final _Account presetAccount;
  final bool isPromoter;
  final VoidCallback onDone;

  @override
  ConsumerState<_NewPaymentSheet> createState() => _NewPaymentSheetState();
}

class _NewPaymentSheetState extends ConsumerState<_NewPaymentSheet> {
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _tenderedCtrl = TextEditingController();
  final TextEditingController _referenceCtrl = TextEditingController();
  final Map<String, TextEditingController> _manualCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _generalCtrls =
      <String, TextEditingController>{};

  bool _manualMode = false;
  String _paymentMethod = 'CASH';
  String _cashRegisterId = '';
  List<_CashReg> _registers = const <_CashReg>[];
  bool _receiptDone = false;
  Map<String, dynamic>? _receipt;
  bool _submitting = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _loadRegisters();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _tenderedCtrl.dispose();
    _referenceCtrl.dispose();
    for (final TextEditingController c in _manualCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _generalCtrls.values) {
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

  Future<void> _loadRegisters() async {
    final List<_CashReg> regs = await widget.repo.openCashRegisters();
    if (!mounted) return;
    final List<_CashReg> filtered = _canUsePromoterCaisse
        ? regs
        : regs.where((_CashReg r) => r.code != 'FONDE').toList();
    // Caisse « ACCUEIL » présélectionnée par défaut (comme le web).
    String accueil = '';
    for (_CashReg r in filtered) {
      final String code = r.code.toLowerCase().trim();
      final String name = r.name.toLowerCase().trim();
      if (code == 'accueil' || name.contains('accueil')) {
        accueil = r.id;
        break;
      }
    }
    setState(() {
      _registers = filtered;
      _cashRegisterId = accueil;
    });
  }

  // ── Lignes de frais (restants > 0, ordre de priorité backend) ───────────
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

  List<_FeeLine> get _feeLines {
    final List<_FeeLine> lines = widget.presetAccount.breakdowns
        .map((_Breakdown b) => _FeeLine(
              id: b.id,
              name: b.name.isEmpty ? 'Frais' : b.name,
              feeType: b.feeType.isEmpty ? 'OTHER' : b.feeType,
              remaining: b.remainingAmount,
              initial: b.initialAmount,
              feeStructureTotal: b.feeStructureTotal,
            ))
        .where((_FeeLine l) => l.remaining > 0)
        .toList();
    lines.sort((_FeeLine a, _FeeLine b) {
      final int ia = _priorityOrder.indexOf(a.feeType);
      final int ib = _priorityOrder.indexOf(b.feeType);
      return (ia == -1 ? 99 : ia) - (ib == -1 ? 99 : ib);
    });
    return lines;
  }

  double _parse(String? v) {
    final double? n = double.tryParse((v ?? '').trim().replaceAll(',', '.'));
    return (n == null || n < 0) ? 0 : n;
  }

  double get _amountNum => _parse(_amountCtrl.text);
  double get _generalTotal {
    double total = 0;
    for (_FeeLine l in _generalLines) {
      total += _parse(_generalCtrls[l.id]?.text);
    }
    return total;
  }

  double get _manualTotal {
    double total = 0;
    for (_FeeLine l in _standardLines) {
      total += _parse(_manualCtrls[l.id]?.text);
    }
    return total;
  }

  List<_FeeLine> get _generalLines =>
      _feeLines.where((_FeeLine l) => l.feeType == 'GENERAL').toList();
  List<_FeeLine> get _standardLines =>
      _feeLines.where((_FeeLine l) => l.feeType != 'GENERAL').toList();

  double get _feeAmountTotal => _manualMode
      ? _manualTotal + _generalTotal
      : _amountNum + _generalTotal;

  double get _tenderedNum => _parse(_tenderedCtrl.text);
  double get _changeGiven {
    final double t = _tenderedNum;
    return t > 0 ? (t - _feeAmountTotal) : 0;
  }

  bool get _tenderedInsufficient =>
      _tenderedNum > 0 && _tenderedNum < _feeAmountTotal;

  /// Aperçu de l'imputation — miroir exact du backend (cascade AUTO /
  /// répartition MANUelle + frais généraux explicites).
  List<({String name, double pay, String feeType, bool personalized})>
      get _previewLines {
    final List<({String name, double pay, String feeType, bool personalized})>
        lines = <({String name, double pay, String feeType, bool personalized})>[];
    for (_FeeLine l in _generalLines) {
      final double pay = _parse(_generalCtrls[l.id]?.text);
      if (pay > 0) {
        lines.add((
          name: l.name,
          pay: pay,
          feeType: l.feeType,
          personalized: (l.feeStructureTotal - l.initial).abs() > 0.01,
        ));
      }
    }
    if (_manualMode) {
      for (_FeeLine l in _standardLines) {
        final double pay = _parse(_manualCtrls[l.id]?.text);
        if (pay > 0) {
          lines.add((
            name: l.name,
            pay: pay,
            feeType: l.feeType,
            personalized: (l.feeStructureTotal - l.initial).abs() > 0.01,
          ));
        }
      }
    } else {
      double remaining = _amountNum;
      if (remaining > 0) {
        for (_FeeLine l in _standardLines) {
          if (remaining <= 0) break;
          final double delta = remaining < l.remaining ? remaining : l.remaining;
          if (delta <= 0) continue;
          lines.add((
            name: l.name,
            pay: delta,
            feeType: l.feeType,
            personalized: (l.feeStructureTotal - l.initial).abs() > 0.01,
          ));
          remaining -= delta;
        }
      }
    }
    return lines;
  }

  List<Map<String, dynamic>>? buildManualAllocations() {
    final List<Map<String, dynamic>> allocations = <Map<String, dynamic>>[];
    for (_FeeLine l in _generalLines) {
      final double pay = _parse(_generalCtrls[l.id]?.text);
      if (pay > 0) {
        allocations.add(<String, dynamic>{
          'accountBreakdownId': l.id,
          'amount': pay,
        });
      }
    }
    if (_manualMode) {
      for (_FeeLine l in _standardLines) {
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

  Future<void> _submit() async {
    setState(() {
      _submitError = null;
    });
    if (_feeAmountTotal <= 0) {
      setState(() => _submitError =
          'Saisissez un montant de frais ou une répartition personnalisée.');
      return;
    }
    // Une ligne saisie ne peut pas dépasser son restant dû.
    for (_FeeLine l in _feeLines) {
      if (l.feeType == 'GENERAL' || _manualMode) {
        final double pay = l.feeType == 'GENERAL'
            ? _parse(_generalCtrls[l.id]?.text)
            : _parse(_manualCtrls[l.id]?.text);
        if (pay > l.remaining) {
          setState(() => _submitError =
              'Répartition invalide : « ${l.name} » — ${_fmtMoney(pay)} saisis pour un restant dû de ${_fmtMoney(l.remaining)}.');
          return;
        }
      }
    }
    if (_paymentMethod == 'CASH' && _cashRegisterId.isEmpty) {
      setState(() => _submitError =
          'Sélectionnez une caisse ouverte pour les paiements en espèces.');
      return;
    }
    if (_paymentMethod == 'CASH' && _tenderedNum > 0 && _tenderedInsufficient) {
      setState(() => _submitError =
          'Le client a remis ${_fmtMoney(_tenderedNum)} mais le total à encaisser est ${_fmtMoney(_feeAmountTotal)}. Manquant : ${_fmtMoney(_feeAmountTotal - _tenderedNum)}.');
      return;
    }
    if (_paymentMethod == 'FEDAPAY') {
      // Widget checkout Fedapay (JS navigateur) — non répliqué sur mobile.
      setState(() => _submitError =
          'Les paiements en ligne Fedapay nécessitent le widget web. Utilisez le portail web ou encaissez en espèces.');
      return;
    }
    setState(() => _submitting = true);
    try {
      final List<Map<String, dynamic>>? manualAllocations = buildManualAllocations();
      final Map<String, dynamic> payload = <String, dynamic>{
        'academicYearId': widget.yearId,
        'studentAccountId': widget.presetAccount.id,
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
        _submitError = _ApiError.messageOf(e);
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
      _paymentMethod = 'CASH';
      _submitError = null;
    });
    _loadRegisters();
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(
          bottom: padBottom + MediaQuery.of(context).viewInsets.bottom),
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
                        child: Text(
                          'Nouvel encaissement',
                          style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(999),
                          border:
                              Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: const Text('Compte élève',
                            style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navy700)),
                      ),
                      const SizedBox(width: 8),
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
                      : ListView(
                          controller: sc,
                          padding:
                              const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          children: _buildForm(),
                        ),
                ),
                if (!_receiptDone)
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
                  Text(
                    'Paiement enregistré avec succès',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF064E3B)),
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
              Text(
                  'Date/heure : ${_fmtDateTime(_s(r['createdAt']).isEmpty ? DateTime.now().toIso8601String() : _s(r['createdAt']))}',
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
                        : () => downloadTransactionReceipt(context,
                            widget.repo, receiptId,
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
        _toast('Contact manquant', desc: _s(s['reason'] ?? s['error']), error: true);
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
      final bool opened = await launchExternalUrl(url);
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
    final _Account a = widget.presetAccount;
    final List<_FeeLine> generalLines = _generalLines;
    final List<_FeeLine> standardLines = _standardLines;
    return <Widget>[
      // Carte récapitulative de l'élève (preset ACCOUNT)
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFBFDBFE), width: 2),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
          ),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: HelmPalette.navy600,
              ),
              child: Text(
                a.initials,
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(a.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E293B))),
                  if (a.matricule.isNotEmpty)
                    Text('Matricule : ${a.matricule}',
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B))),
                  if (a.className.isNotEmpty)
                    Text('Officielle : ${a.className}',
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B))),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                const Text('Solde à payer',
                    style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 0.3,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF64748B))),
                Text(_fmtMoney(a.balance),
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFE11D48))),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      // Toggle répartition (si lignes de frais)
      if (_feeLines.isNotEmpty) ...<Widget>[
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
          style: const TextStyle(fontSize: 10.5, height: 1.4, color: Color(0xFF64748B)),
        ),
        const SizedBox(height: 10),
      ],
      if (!_manualMode) ...<Widget>[
        _FieldLabel('Montant frais (XOF)'),
        TextField(
          controller: _amountCtrl,
          onChanged: (_) => setState(() {}),
          keyboardType:
              const TextInputType.numberWithOptions(decimal: false),
          decoration: _inputDeco('0'),
        ),
      ],
      if (_manualMode) ...<Widget>[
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
                      'Restant dû total : ${_fmtMoney(standardLines.fold<double>(0, (double s, _FeeLine l) => s + l.remaining))}',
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
                for (_FeeLine l in standardLines) _manualLine(l),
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
      _DropdownField<String>(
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
      _DropdownField<String>(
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
          for (_CashReg r in _registers)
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
      if (_paymentMethod == 'FEDAPAY')
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            'Les paiements en ligne sont automatiquement rattachés à la Caisse Paiements en Ligne (créée automatiquement si elle n\u2019existe pas).',
            style: TextStyle(fontSize: 11, color: HelmPalette.navy600),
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
          decoration:
              _inputDeco('Ex: 50000 (laisser vide si exact)'),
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
      // Frais généraux déjà sur le compte (imputation explicite)
      if (_feeLines.isNotEmpty && generalLines.isNotEmpty) ...<Widget>[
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
              const Text('Frais généraux (lignes du compte)',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF92400E))),
              const SizedBox(height: 6),
              for (_FeeLine l in generalLines)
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
                          controller: _controllerFor(_generalCtrls, l.id),
                          onChanged: (_) => setState(() {}),
                          keyboardType: const TextInputType.numberWithOptions(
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
          ),
        ),
      ],
      if (_generalTotal > 0) ...<Widget>[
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
      if (_submitError != null) ...<Widget>[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Text(_submitError!,
              style: const TextStyle(
                  fontSize: 11.5, height: 1.4, color: Color(0xFFB91C1C))),
        ),
      ],
      const SizedBox(height: 8),
    ];
  }

  TextEditingController _controllerFor(
      Map<String, TextEditingController> map, String id) {
    return map.putIfAbsent(id, () => TextEditingController());
  }

  Widget _manualLine(_FeeLine l) {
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
                  color:
                      active ? activeColor : const Color(0xFF64748B),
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
// Feuille « Modifier l'encaissement » (promoteur) — champs exacts du
// EditPaymentModal web (montant, mode, caisse, date/heure Bénin, référence,
// motif obligatoire).
// ═══════════════════════════════════════════════════════════════════════════
class _EditPaymentSheet extends ConsumerStatefulWidget {
  const _EditPaymentSheet({
    required this.repo,
    required this.txn,
    required this.studentName,
    required this.onSuccess,
  });

  final _AccountsRepo repo;
  final _Txn txn;
  final String studentName;
  final void Function(Map<String, dynamic>) onSuccess;

  @override
  ConsumerState<_EditPaymentSheet> createState() => _EditPaymentSheetState();
}

class _EditPaymentSheetState extends ConsumerState<_EditPaymentSheet> {
  late final TextEditingController _amountCtrl;
  final TextEditingController _dateCtrl = TextEditingController();
  final TextEditingController _timeCtrl = TextEditingController();
  late final TextEditingController _referenceCtrl;
  final TextEditingController _reasonCtrl = TextEditingController();

  late String _paymentMethod;
  late String _cashRegisterId;
  List<_CashReg> _registers = const <_CashReg>[];
  bool _loading = false;
  String? _error;

  bool get _isFedapay => widget.txn.paymentMethod == 'FEDAPAY';

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
        text: _d(widget.txn.amount).toStringAsFixed(0));
    _referenceCtrl = TextEditingController(text: widget.txn.reference);
    _paymentMethod = widget.txn.paymentMethod;
    _cashRegisterId = widget.txn.cashRegisterId ?? '_none';
    // Fuseau Bénin (UTC+1) — même décomposition que le web.
    final DateTime? created = DateTime.tryParse(widget.txn.createdAt);
    if (created != null) {
      final DateTime shifted = created.add(const Duration(hours: 1));
      _dateCtrl.text = DateFormat('yyyy-MM-dd').format(shifted);
      _timeCtrl.text = DateFormat('HH:mm').format(shifted);
    }
    _loadRegisters();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _dateCtrl.dispose();
    _timeCtrl.dispose();
    _referenceCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadRegisters() async {
    if (_isFedapay) return; // FEDAPAY : caisse verrouillée (en ligne)
    final List<_CashReg> regs = await widget.repo.activeCashRegisters();
    if (!mounted) return;
    setState(() => _registers = regs);
  }

  String _toIso(String date, String time) {
    final String hh = time.isEmpty ? '00:00' : time;
    // 2024-01-05T10:30:00+01:00
    final DateTime? parsed =
        DateTime.tryParse('${date}T$hh:00.000+01:00');
    return parsed?.toUtc().toIso8601String() ??
        '${date}T$hh:00+01:00';
  }

  Future<void> _submit() async {
    final double? amountNum = double.tryParse(_amountCtrl.text.trim());
    setState(() => _error = null);
    if (amountNum == null || amountNum <= 0) {
      setState(() => _error = 'Le montant doit être supérieur à 0.');
      return;
    }
    if (_dateCtrl.text.isEmpty) {
      setState(() => _error = 'La date du paiement est requise.');
      return;
    }
    if (_reasonCtrl.text.trim().isEmpty) {
      setState(() =>
          _error = 'Le motif de la correction est obligatoire (trace d\u2019audit).');
      return;
    }
    setState(() => _loading = true);
    try {
      final Map<String, dynamic> payload = <String, dynamic>{
        'amount': amountNum,
        'paymentMethod': _paymentMethod,
        'createdAt': _toIso(_dateCtrl.text, _timeCtrl.text),
        'reason': _reasonCtrl.text.trim(),
      };
      if (_referenceCtrl.text.trim() != widget.txn.reference) {
        payload['reference'] = _referenceCtrl.text;
      }
      if (!_isFedapay) {
        payload['cashRegisterId'] =
            _cashRegisterId == '_none' ? null : _cashRegisterId;
      }
      final Map<String, dynamic> result =
          await widget.repo.updatePayment(widget.txn.id, payload);
      if (!mounted) return;
      widget.onSuccess(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _ApiError.messageOf(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    final double amountNum = double.tryParse(_amountCtrl.text) ?? 0;
    final bool amountChanged =
        (amountNum - _d(widget.txn.amount)).abs() > 0.005;
    return Padding(
      padding: EdgeInsets.only(
          bottom: padBottom + MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.95,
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
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.edit_note,
                          size: 18, color: Color(0xFF4F46E5)),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Modifier l\u2019encaissement',
                          style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900),
                        ),
                      ),
                      InkWell(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: const Icon(Icons.close,
                            size: 20, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Reçu ${widget.txn.receiptNumber.isEmpty ? '—' : widget.txn.receiptNumber}'
                    '${widget.studentName.isNotEmpty ? ' — ${widget.studentName}' : ''}'
                    ' — actuellement ${_fmtMoney(widget.txn.amount)}',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: sc,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border:
                              Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: const Text(
                          'Correction promoteur : les imputations sur les frais, le solde du compte et les caisses seront recalculés, le reçu PDF régénéré. L\u2019opération est tracée dans le journal d\u2019audit.',
                          style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              color: Color(0xFF92400E)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _FieldLabel('Montant (FCFA)'),
                      TextField(
                        controller: _amountCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(),
                        decoration: _inputDeco(''),
                      ),
                      const SizedBox(height: 10),
                      _FieldLabel('Mode de paiement'),
                      _DropdownField<String>(
                        label: '',
                        value: _paymentMethod,
                        enabled: !_isFedapay,
                        items: <MapEntry<String, String>>[
                          if (_isFedapay)
                            const MapEntry<String, String>(
                                'Fedapay (en ligne)', 'FEDAPAY')
                          else ...<MapEntry<String, String>>[
                            const MapEntry<String, String>('Espèces', 'CASH'),
                            const MapEntry<String, String>(
                                'Mobile Money', 'MOBILE_MONEY'),
                            const MapEntry<String, String>('Virement', 'WIRE'),
                          ],
                        ],
                        onChanged: _isFedapay
                            ? null
                            : (String v) =>
                                setState(() => _paymentMethod = v),
                      ),
                      if (_isFedapay)
                        const Padding(
                          padding: EdgeInsets.only(top: 3),
                          child: Text('Mode verrouillé (paiement en ligne).',
                              style: TextStyle(
                                  fontSize: 10, color: Color(0xFF94A3B8))),
                        ),
                      const SizedBox(height: 10),
                      _FieldLabel('Caisse'),
                      if (_isFedapay)
                        Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                          decoration: _inputBox(),
                          child: Text(
                            widget.txn.cashRegisterName.isEmpty
                                ? 'Caisse Paiements en Ligne'
                                : widget.txn.cashRegisterName,
                            style: const TextStyle(
                                fontSize: 12.5, color: Color(0xFF64748B)),
                          ),
                        )
                      else
                        _DropdownField<String>(
                          label: '',
                          value: _cashRegisterId,
                          items: <MapEntry<String, String>>[
                            const MapEntry<String, String>(
                                'Aucune caisse', '_none'),
                            for (_CashReg r in _registers)
                              MapEntry<String, String>(
                                '${r.name}${r.code.isNotEmpty ? ' (${r.code})' : ''}',
                                r.id,
                              ),
                          ],
                          onChanged: (String v) =>
                              setState(() => _cashRegisterId = v),
                        ),
                      const SizedBox(height: 10),
                      _FieldLabel('Date du paiement'),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () async {
                          final DateTime? picked = await showDatePicker(
                            context: context,
                            initialDate:
                                DateTime.tryParse(_dateCtrl.text) ??
                                    DateTime.now(),
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                            helpText: 'Date du paiement',
                          );
                          if (picked != null) {
                            setState(() =>
                                _dateCtrl.text =
                                    DateFormat('yyyy-MM-dd').format(picked));
                          }
                        },
                        child: Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                          decoration: _inputBox(),
                          child: Text(
                            _dateCtrl.text.isEmpty
                                ? 'Sélectionner'
                                : _dateCtrl.text,
                            style: TextStyle(
                              fontSize: 13,
                              color: _dateCtrl.text.isEmpty
                                  ? HelmPalette.graphite500
                                  : HelmPalette.graphite900,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _FieldLabel('Heure'),
                      TextField(
                        controller: _timeCtrl,
                        keyboardType: TextInputType.datetime,
                        decoration: _inputDeco('HH:mm'),
                      ),
                      const SizedBox(height: 10),
                      _FieldLabel('Référence'),
                      TextField(
                        controller: _referenceCtrl,
                        decoration: _inputDeco(
                            'Référence du paiement (ex: TX-2609-001, bordereau…)'),
                      ),
                      const SizedBox(height: 10),
                      _FieldLabel('Motif de la correction *'),
                      TextField(
                        controller: _reasonCtrl,
                        decoration: _inputDeco(
                            'Ex: alignement sur le bordereau papier de l\u2019école'),
                      ),
                      if (amountChanged) ...<Widget>[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border:
                                Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Text(
                            'Les imputations sur les frais seront réparties au prorata du nouveau montant (${_fmtMoney(amountNum)} au lieu de ${_fmtMoney(widget.txn.amount)}).',
                            style: const TextStyle(
                                fontSize: 11, color: Color(0xFF64748B)),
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
                            border:
                                Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(_error!,
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFFDC2626))),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: InkWell(
                              onTap: _loading
                                  ? null
                                  : () => Navigator.of(ctx).pop(),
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
                              label: 'Enregistrer la correction',
                              loading: _loading,
                              onPressed:
                                  _loading ? null : () => _submit(),
                            ),
                          ),
                        ],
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
}

// ═══════════════════════════════════════════════════════════════════════════
// Confirmation de suppression (promoteur)
// ═══════════════════════════════════════════════════════════════════════════
class _DeletePaymentSheet extends ConsumerStatefulWidget {
  const _DeletePaymentSheet({
    required this.repo,
    required this.txn,
    required this.onDeleted,
  });

  final _AccountsRepo repo;
  final _Txn txn;
  final VoidCallback onDeleted;

  @override
  ConsumerState<_DeletePaymentSheet> createState() =>
      _DeletePaymentSheetState();
}

class _DeletePaymentSheetState extends ConsumerState<_DeletePaymentSheet> {
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_reasonCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Le motif de la suppression est obligatoire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.repo.deletePayment(widget.txn.id, _reasonCtrl.text.trim());
      if (!mounted) return;
      widget.onDeleted();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _ApiError.messageOf(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(
          bottom: padBottom + MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        maxChildSize: 0.85,
        minChildSize: 0.4,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const Row(
                  children: <Widget>[
                    Icon(Icons.delete_forever,
                        color: Color(0xFFDC2626), size: 20),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text('Supprimer ce paiement ?',
                          style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Reçu ${widget.txn.receiptNumber.isEmpty ? '—' : widget.txn.receiptNumber}'
                  ' — ${_fmtMoney(widget.txn.amount)}'
                  ' — ${_fmtDate(widget.txn.createdAt).isEmpty ? '—' : _fmtDate(widget.txn.createdAt)}',
                  style: const TextStyle(
                      fontSize: 11, color: Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: const Text(
                    'Action irréversible (promoteur) : les imputations sur les frais, le solde du compte et les caisses seront reversés. L\u2019opération est tracée dans le journal d\u2019audit. Préférez la modification quand c\u2019est possible.',
                    style: TextStyle(
                        fontSize: 11, height: 1.4, color: Color(0xFF991B1B)),
                  ),
                ),
                const SizedBox(height: 12),
                _FieldLabel('Motif de la suppression *'),
                TextField(
                  controller: _reasonCtrl,
                  decoration: _inputDeco(
                      'Ex: paiement inexistant sur le bordereau papier de l\u2019école'),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(_error!,
                      style: const TextStyle(
                          fontSize: 11.5, color: Color(0xFFDC2626))),
                ],
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        onTap: _loading
                            ? null
                            : () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border:
                                Border.all(color: HelmPalette.borderLight),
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
                        label: 'Supprimer définitivement',
                        icon: Icons.delete_outline,
                        loading: _loading,
                        onPressed: _loading ? null : () => _submit(),
                        gradient: const LinearGradient(
                          colors: <Color>[
                            Color(0xFFDC2626),
                            Color(0xFFB91C1C)
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: padBottom + 8),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Feuille déblocage de compte
// ═══════════════════════════════════════════════════════════════════════════
class _UnblockSheet extends StatelessWidget {
  const _UnblockSheet({required this.reasonCtrl});

  final TextEditingController reasonCtrl;

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(
          bottom: padBottom + MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.55,
        maxChildSize: 0.8,
        minChildSize: 0.35,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              shrinkWrap: true,
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const Text('Levée de blocage',
                    style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900)),
                const SizedBox(height: 4),
                const Text('Motif obligatoire (audit) :',
                    style: TextStyle(
                        fontSize: 12, color: Color(0xFF475569))),
                const SizedBox(height: 8),
                TextField(
                  controller: reasonCtrl,
                  decoration: _inputDeco('Ex: accord de règlement'),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        onTap: () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border:
                                Border.all(color: HelmPalette.borderLight),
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
                      child: GradientButton(
                        label: 'Débloquer',
                        icon: Icons.lock_open,
                        onPressed: () =>
                            Navigator.of(context).pop(reasonCtrl.text),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Petits composants partagés de la feuille
// ═══════════════════════════════════════════════════════════════════════════

class _SheetScaffold extends StatelessWidget {
  const _SheetScaffold({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final double padBottom = MediaQuery.of(context).viewPadding.bottom;
    return Padding(
      padding: EdgeInsets.only(
          bottom: padBottom + MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFFF7F9FC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                Text(title,
                    style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900)),
                if (subtitle.isNotEmpty)
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF64748B))),
                const SizedBox(height: 12),
                ...children,
              ],
            ),
          );
        },
      ),
    );
  }
}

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

  /// ⭐ 2026-12-12 — icône officielle SVG (WhatsApp…) en remplacement du
  /// Material générique, miroir du dropdown web.
  final Widget? customIcon;
}

/// Menu d'options (-dropdown WhatsApp « lien / API » du web).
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
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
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

/// Affichage d'un lien (reçu PDF / wa.me) avec boutons copier — le mobile
/// n'ouvre pas d'URL sans package dédié : le web ouvre, ici on copie.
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
                  child: Text(
                    message,
                    style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: Color(0xFF064E3B)),
                  ),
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
                      final bool opened = await launchExternalUrl(url);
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

BoxDecoration _inputBox() {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(10),
    border: Border.all(color: const Color(0xFFCBD5E1)),
  );
}

/// Dropdown stylisé (Select web) — label au-dessus, valeur dans un champ.
class _DropdownField<T> extends StatelessWidget {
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
          decoration: _inputBox().copyWith(
            color: enabled ? Colors.white : const Color(0xFFF1F5F9),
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
                        child: Text(
                          e.key,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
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

class _YearOpt {
  const _YearOpt({required this.id, required this.name});
  final String id;
  final String name;

  factory _YearOpt.fromJson(Map<String, dynamic> j) => _YearOpt(
        id: _s(j['id']),
        name: _s(j['name'] ?? j['label'] ?? j['code'] ?? j['id']),
      );
}

class _ClassOpt {
  const _ClassOpt({required this.id, required this.name});
  final String id;
  final String name;

  factory _ClassOpt.fromJson(Map<String, dynamic> j) => _ClassOpt(
        id: _s(j['id']),
        name: _s(j['name'] ?? j['label'] ?? j['id']),
      );
}

class _Breakdown {
  const _Breakdown({
    required this.id,
    required this.name,
    required this.feeType,
    required this.initialAmount,
    required this.paidAmount,
    required this.remainingAmount,
    required this.feeStructureTotal,
    required this.hasOverride,
  });

  final String id;
  final String name;
  final String feeType;
  final double initialAmount;
  final double paidAmount;
  final double remainingAmount;
  final double feeStructureTotal;
  final bool hasOverride;

  factory _Breakdown.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> fs = _m(j['feeStructure']);
    return _Breakdown(
      id: _s(j['id']),
      name: _s(fs['name'] ?? j['feeStructureId'] ?? 'Frais'),
      feeType: _s(fs['feeType']),
      initialAmount: _d(j['initialAmount']),
      paidAmount: _d(j['paidAmount']),
      remainingAmount: _d(j['remainingAmount']),
      feeStructureTotal: _d(fs['totalAmount']),
      hasOverride: _bo(j['hasOverride']),
    );
  }
}

class _FeeArrear {
  const _FeeArrear({
    required this.id,
    required this.academicYearName,
    required this.notes,
    required this.balanceDue,
    required this.totalDue,
    required this.totalPaid,
  });

  final String id;
  final String academicYearName;
  final String notes;
  final double balanceDue;
  final double totalDue;
  final double totalPaid;

  factory _FeeArrear.fromJson(Map<String, dynamic> j) => _FeeArrear(
        id: _s(j['id']),
        academicYearName: _s(j['academicYearName'] ?? j['yearName']),
        notes: _s(j['notes']),
        balanceDue: _d(j['balanceDue']),
        totalDue: _d(j['totalDue']),
        totalPaid: _d(j['totalPaid']),
      );
}

class _FeeOverride {
  const _FeeOverride({
    required this.id,
    required this.feeName,
    required this.className,
    required this.originalAmount,
    required this.customAmount,
    required this.reason,
    required this.creatorName,
    required this.createdAt,
  });

  final String id;
  final String feeName;
  final String className;
  final double originalAmount;
  final double customAmount;
  final String reason;
  final String creatorName;
  final String createdAt;

  double get reduction => (originalAmount - customAmount) > 0
      ? originalAmount - customAmount
      : 0;

  int get reductionPct =>
      originalAmount > 0 ? ((reduction / originalAmount) * 100).round() : 0;

  factory _FeeOverride.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> fs = _m(j['feeStructure']);
    final Map<String, dynamic> creator = _m(j['creator']);
    final double original = _d(fs['totalAmount']);
    final double custom = _d(j['customAmount']);
    return _FeeOverride(
      id: _s(j['id']),
      feeName: _s(fs['name'] ?? '—'),
      className: _s(_m(fs['class'])['name']),
      originalAmount: original,
      customAmount: custom,
      reason: _s(j['reason']),
      creatorName:
          '${_s(creator['firstName'])} ${_s(creator['lastName'])}'.trim(),
      createdAt: _s(j['createdAt']),
    );
  }
}

class _Account {
  const _Account({
    required this.id,
    required this.studentId,
    required this.firstName,
    required this.lastName,
    required this.matricule,
    required this.className,
    required this.enrollmentType,
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.actualArrears,
    required this.feeArrearsCount,
    required this.status,
    required this.hasOverride,
    required this.isBlocked,
    required this.breakdowns,
  });

  final String id;
  final String studentId;
  final String firstName;
  final String lastName;
  final String matricule;
  final String className;
  final String enrollmentType;
  final double totalDue;
  final double totalPaid;
  final double balance;
  final double actualArrears;
  final int feeArrearsCount;
  final String status;
  final bool hasOverride;
  final bool isBlocked;
  final List<_Breakdown> breakdowns;

  String get name =>
      '${lastName.trim()} ${firstName.trim()}'.trim().isEmpty
          ? studentId
          : '${lastName.trim()} ${firstName.trim()}';

  String get initials {
    final String a = firstName.isNotEmpty ? firstName[0] : '';
    final String b = lastName.isNotEmpty ? lastName[0] : '';
    return (a + b).toUpperCase();
  }

  _Breakdown breakdownFor(String feeType) {
    for (_Breakdown b in breakdowns) {
      if (b.feeType == feeType) return b;
    }
    return _Breakdown(
      id: '',
      name: '',
      feeType: feeType,
      initialAmount: 0,
      paidAmount: 0,
      remainingAmount: 0,
      feeStructureTotal: 0,
      hasOverride: false,
    );
  }

  factory _Account.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> student = _m(j['student']);
    final List<dynamic> enrollments = _l(j['studentEnrollments']);
    String className = '';
    if (enrollments.isNotEmpty) {
      className = _s(_m(_m(enrollments.first)['class'])['name']);
    }
    String enrollmentType = '';
    final List<dynamic> studentEnrollments = _l(student['studentEnrollments']);
    if (studentEnrollments.isNotEmpty) {
      enrollmentType = _s(_m(studentEnrollments.first)['enrollmentType']);
    }
    final List<_Breakdown> breakdowns = _l(j['breakdowns'])
        .whereType<Map<String, dynamic>>()
        .map(_Breakdown.fromJson)
        .toList();
    final bool hasOverride = _bo(j['hasOverride']) ||
        breakdowns.any((_Breakdown b) => b.hasOverride);
    return _Account(
      id: _s(j['id']),
      studentId: _s(j['studentId'] ?? student['id']),
      firstName: _s(student['firstName']),
      lastName: _s(student['lastName']),
      matricule: _s(student['studentCode'] ?? student['matricule']),
      className: className,
      enrollmentType: enrollmentType,
      totalDue: _d(j['totalDue']),
      totalPaid: _d(j['totalPaid']),
      balance: _d(j['balance']),
      actualArrears: _d(j['actualArrears'] ?? j['arrearsAmount']),
      feeArrearsCount: _l(j['feeArrears']).length,
      status: _s(j['status']),
      hasOverride: hasOverride,
      isBlocked: _bo(j['isBlocked']),
      breakdowns: breakdowns,
    );
  }
}

class _Txn {
  const _Txn({
    required this.id,
    required this.receiptNumber,
    required this.amount,
    required this.paymentMethod,
    required this.reference,
    required this.createdAt,
    required this.type,
    required this.cashRegisterId,
    required this.cashRegisterName,
  });

  final String id;
  final String receiptNumber;
  final double amount;
  final String paymentMethod;
  final String reference;
  final String createdAt;
  final String type;
  final String? cashRegisterId;
  final String cashRegisterName;

  factory _Txn.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> cr = _m(j['cashRegister']);
    return _Txn(
      id: _s(j['id']),
      receiptNumber: _s(j['receiptNumber']),
      amount: _d(j['amount']),
      paymentMethod: _s(j['paymentMethod']),
      reference: _s(j['reference']),
      createdAt: _s(j['createdAt'] ?? j['date']),
      type: _s(j['type']),
      cashRegisterId:
          j['cashRegisterId'] == null ? null : _s(j['cashRegisterId']),
      cashRegisterName: _s(cr['name']),
    );
  }
}

class _CashReg {
  const _CashReg({
    required this.id,
    required this.name,
    required this.code,
    required this.currentBalance,
  });

  final String id;
  final String name;
  final String code;
  final double currentBalance;

  factory _CashReg.fromJson(Map<String, dynamic> j) => _CashReg(
        id: _s(j['id']),
        name: _s(j['name']),
        code: _s(j['code']),
        currentBalance: _d(j['currentBalance']),
      );
}

/// Détail complet du compte (GET /finance/accounts/:id).
class _AccountDetail {
  const _AccountDetail({
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.status,
    required this.actualArrears,
    required this.breakdowns,
    required this.feeArrears,
    required this.overrides,
    required this.transactions,
  });

  final double totalDue;
  final double totalPaid;
  final double balance;
  final String status;
  final double actualArrears;
  final List<_Breakdown> breakdowns;
  final List<_FeeArrear> feeArrears;
  final List<_FeeOverride> overrides;
  final List<_Txn> transactions;

  factory _AccountDetail.fromJson(Map<String, dynamic> j) =>
      _AccountDetail(
        totalDue: _d(j['totalDue']),
        totalPaid: _d(j['totalPaid']),
        balance: _d(j['balance']),
        status: _s(j['status']),
        actualArrears: _d(j['actualArrears'] ?? j['arrearsAmount']),
        breakdowns: _l(j['breakdowns'])
            .whereType<Map<String, dynamic>>()
            .map(_Breakdown.fromJson)
            .toList(),
        feeArrears: _l(j['feeArrears'])
            .whereType<Map<String, dynamic>>()
            .map(_FeeArrear.fromJson)
            .toList(),
        overrides: _l(j['overrides'])
            .whereType<Map<String, dynamic>>()
            .map(_FeeOverride.fromJson)
            .toList(),
        transactions: _l(j['transactions'])
            .whereType<Map<String, dynamic>>()
            .map(_Txn.fromJson)
            .toList(),
      );
}

/// Ligne de frais aplatie pour le modal d'encaissement (FeeLine web).
class _FeeLine {
  const _FeeLine({
    required this.id,
    required this.name,
    required this.feeType,
    required this.remaining,
    required this.initial,
    required this.feeStructureTotal,
  });

  final String id;
  final String name;
  final String feeType;
  final double remaining;
  final double initial;
  final double feeStructureTotal;
}

class _AccountsPage {
  const _AccountsPage({
    required this.items,
    required this.total,
    required this.totalPages,
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.actualArrears,
  });

  final List<_Account> items;
  final int total;
  final int totalPages;
  final double totalDue;
  final double totalPaid;
  final double balance;
  final double actualArrears;
}

// ═══════════════════════════════════════════════════════════════════════════
// Erreur API — extrait le message serveur (comme les toasts web)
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
// (pattern students_repository.dart : échec silencieux en lecture,
// exceptions explicites en écriture pour les toasts d'erreur).
// ═══════════════════════════════════════════════════════════════════════════
class _AccountsRepo {
  _AccountsRepo(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get _client {
    final Dio? d = _dio;
    if (d == null) throw const _ApiError('Client réseau indisponible.');
    return d;
  }

  // ── Lectures (échec silencieux → null / vide) ──────────────────────────

  Future<_AccountsPage?> accounts({
    required String academicYearId,
    required int page,
    required int limit,
    String classId = '',
    String status = '',
    String search = '',
    bool includeWithdrawn = false,
  }) async {
    final dynamic data = await _getRaw('/finance/accounts',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'page': '$page',
          'limit': '$limit',
          'classId': classId,
          'status': status,
          'search': search,
          if (includeWithdrawn) 'includeWithdrawn': 'true',
        });
    if (data == null) return null;
    final bool isArray = data is List;
    final List<dynamic> raw =
        _l(isArray ? data : _m(data)['data']);
    final List<_Account> items = raw
        .whereType<Map<String, dynamic>>()
        .map(_Account.fromJson)
        .toList();
    final Map<String, dynamic> sums = isArray ? const <String, dynamic>{} : _m(_m(data)['sums']);
    // Fallback web : sommes calculées sur la page active si `sums` absent.
    final bool hasSums = sums.isNotEmpty;
    return _AccountsPage(
      items: items,
      total: isArray ? items.length : _i(_m(data)['total']),
      totalPages: isArray
          ? 1
          : (_i(_m(data)['totalPages']) == 0 ? 1 : _i(_m(data)['totalPages'])),
      totalDue: hasSums
          ? _d(sums['totalDue'])
          : items.fold<double>(0, (double s, _Account a) => s + a.totalDue),
      totalPaid: hasSums
          ? _d(sums['totalPaid'])
          : items.fold<double>(0, (double s, _Account a) => s + a.totalPaid),
      balance: hasSums
          ? _d(sums['balance'])
          : items.fold<double>(0, (double s, _Account a) => s + a.balance),
      actualArrears: hasSums
          ? _d(sums['actualArrears'])
          : items.fold<double>(0, (double s, _Account a) => s + a.actualArrears),
    );
  }

  Future<_AccountDetail?> accountDetails(String id) async {
    final Map<String, dynamic>? data =
        await _get('/finance/accounts/$id');
    if (data == null) return null;
    // Fallback des sommes sur les items si `sums` absent (rétro-compat web).
    return _AccountDetail.fromJson(data);
  }

  Future<List<_YearOpt>> years() async {
    final dynamic data = await _getRaw('/academic-years');
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_YearOpt.fromJson)
        .where((_YearOpt y) => y.id.isNotEmpty)
        .toList();
  }

  Future<List<_ClassOpt>> classes(String academicYearId) async {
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
        .map(_ClassOpt.fromJson)
        .where((_ClassOpt c) => c.id.isNotEmpty)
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

  /// Caisses ouvertes (création d'encaissement) — isActive + isOpen.
  Future<List<_CashReg>> openCashRegisters() async {
    final dynamic data = await _getRaw('/finance/cash-registers',
        query: const <String, dynamic>{'isActive': 'true', 'isOpen': 'true'});
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_CashReg.fromJson)
        .toList();
  }

  /// Caisses actives (édition d'encaissement) — isActive seul.
  Future<List<_CashReg>> activeCashRegisters() async {
    final dynamic data = await _getRaw('/finance/cash-registers',
        query: const <String, dynamic>{'isActive': 'true'});
    final List<dynamic> list =
        data is List ? data : _l(_m(data)['data']);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_CashReg.fromJson)
        .toList();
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

  // ── Écritures (exceptions pour messages d'erreur des toasts) ───────────

  Future<Map<String, dynamic>> createPayment(
      Map<String, dynamic> payload) async {
    final Map<String, dynamic> res =
        await _send('POST', '/finance/transactions', body: payload);
    // Le backend peut renvoyer {transaction: {...}} ou la transaction directe.
    if (res['id'] != null) return res;
    final Map<String, dynamic> tx = _m(res['transaction']);
    return tx.isEmpty ? res : tx;
  }

  Future<Map<String, dynamic>> updatePayment(
      String id, Map<String, dynamic> payload) async {
    return _send('PATCH', '/finance/transactions/$id', body: payload);
  }

  Future<Map<String, dynamic>> deletePayment(String id, String reason) async {
    return _send('DELETE', '/finance/transactions/$id',
        body: <String, dynamic>{'reason': reason});
  }

  Future<void> unblock(String id, String reason) async {
    await _send('POST', '/finance/accounts/$id/unblock',
        body: <String, dynamic>{'reason': reason});
  }

  Future<Map<String, dynamic>> resendReceipt(
      String transactionId, List<String> channels) async {
    return _send('POST', '/finance/transactions/$transactionId/resend',
        body: <String, dynamic>{'channels': channels});
  }

  Future<Map<String, dynamic>> whatsappLink(String transactionId) async {
    final dynamic data = await _getRaw(
        '/finance/transactions/$transactionId/whatsapp-link');
    if (data is Map<String, dynamic>) return data;
    throw const _ApiError('Impossible de générer le lien WhatsApp.');
  }

  /// ⭐ 2026-12-14 — téléphone du responsable principal d'un élève (repli
  /// CLIENT de whatsapp-link quand l'endpoint wa.me échoue) — miroir de
  /// ReceiptFinanceService.getParentContacts : isPrimary d'abord, sinon le
  /// premier responsable trouvé. Retourne null si aucun téléphone.
  Future<String?> primaryParentPhone(String studentId) async {
    final dynamic data = await _getRaw('/students/$studentId/guardians');
    final List<dynamic> list = data is List ? data : const <dynamic>[];
    String? best;
    for (final dynamic raw in list) {
      final Map<String, dynamic> sg = _m(raw);
      final Map<String, dynamic> g = _m(sg['guardian']);
      final String phone = _s(g['phone']);
      if (phone.isEmpty) continue;
      if (_bo(sg['isPrimary'])) return phone; // responsable prioritaire
      best ??= phone;
    }
    return best;
  }

  Future<void> activateFounderEligibility({
    required String studentId,
    required String academicYearId,
    required String motif,
    DateTime? expectedDate,
  }) async {
    await _send('POST', '/finance/promoter-eligibility/activate',
        body: <String, dynamic>{
          'studentId': studentId,
          'academicYearId': academicYearId,
          'motif': motif,
          if (expectedDate != null)
            'expectedDate': DateFormat('yyyy-MM-dd').format(expectedDate),
        });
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

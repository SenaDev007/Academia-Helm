import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../patronat_permissions.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ═══════════════════════════════════════════════════════════════════════════
// SECTIONS PILOTAGE ACADÉMIA FEDERIS — parité 100 % avec les pages web du
// portail `/federis` (réplique mobile, mêmes libellés français, mêmes
// sections dans le même ordre).
//
//   1. PatronatDashboardSection
//      ⇔ apps/web-app/src/components/federis/FederisDashboardPage.tsx
//      Tableau de bord : en-tête institutionnel (« Tableau de bord — {nom} »,
//      badges Patronat national/territorial + état d'abonnement), bouton
//      « Activer l'abonnement » si PENDING_PAYMENT / EXPIRED, cartes KPI
//      (Écoles rattachées / Candidats inscrits / Examens actifs / Membres du
//      bureau / Abonnement), « Examens de l'année » (statuts libellés FR,
//      miroir de hooks/useFederisExams), « Patronats territoriaux du réseau »
//      (niveau NATIONAL), liens rapides, « État de l'abonnement » et
//      « Indicateurs opérationnels » (stats renvoyées par le dashboard).
//      Source de données : GET /federis/patronat/dashboard via
//      PatronatRepository.dashboard() (+ profile() / exams() / children()
//      pour les tables répliquées).
//
//   2. PatronatPatronatsSection
//      ⇔ apps/web-app/src/components/federis/FederisPatronatsPage.tsx
//      Patronats territoriaux (réservé au NATIONAL) : bandeau « Module
//      gouvernance », liste des patronats rattachés (territoire, niveau,
//      écoles, candidats, statut), écran « réservé au patronat national » si
//      le compte est territorial, création d'un patronat territorial dans une
//      fenêtre de dialogue reprenant EXACTEMENT les champs et libellés du
//      formulaire web (nom, territoire, niveau territorial via
//      territorialLevels(), responsable prénom+nom / email / mot de passe /
//      téléphone) avec les mêmes messages de validation, le même payload
//      POST /federis/patronat/children (createChild()) et le même message de
//      succès. Bouton « Créer un patronat territorial » filtré par la fonction
//      COORDONNATEUR (miroir de la route web /patronats).
//
//   Résilience : chaque chargement est protégé (try/catch + méthodes du
//   repository à repli silencieux) ; états de chargement (spinner) et états
//   vides (messages français identiques au web) ; retours utilisateur via
//   SnackBar.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Libellés & couleurs partagés (chaînes EXACTES des pages web) ───────────

/// Statuts d'abonnement — même map que SUBSCRIPTION_STATUS_LABELS web.
const Map<String, String> _kSubscriptionStatusLabels = <String, String>{
  'ACTIVE': 'Actif',
  'PENDING_PAYMENT': 'Paiement requis',
  'EXPIRED': 'Expiré',
  'GRACE_PERIOD': 'Période de grâce',
  'SUSPENDED': 'Suspendu',
};

/// (fond, texte) par statut d'abonnement — équivalent des classes
/// bg-green-100/text-green-800, bg-amber-100/text-amber-800, bg-red-100/….
const Map<String, List<Color>> _kSubscriptionStatusColors = <String, List<Color>>{
  'ACTIVE': <Color>[Color(0xFFDCFCE7), Color(0xFF166534)],
  'PENDING_PAYMENT': <Color>[Color(0xFFFEF3C7), Color(0xFF92400E)],
  'EXPIRED': <Color>[Color(0xFFFEE2E2), Color(0xFFB91C1C)],
  'GRACE_PERIOD': <Color>[Color(0xFFFEF3C7), Color(0xFF92400E)],
  'SUSPENDED': <Color>[Color(0xFFFEE2E2), Color(0xFFB91C1C)],
};

/// Statuts d'examen — même map que EXAM_STATUS_LABELS (hooks/useFederisExams).
const Map<String, String> _kExamStatusLabels = <String, String>{
  'DRAFT': 'Brouillon',
  'REGISTRATION_OPEN': 'Inscriptions ouvertes',
  'REGISTRATION_CLOSED': 'Inscriptions closes',
  'IN_PROGRESS': 'En cours',
  'COMPLETED': 'Terminé',
  'DELIBERATED': 'Délibéré',
  'RESULTS_PUBLISHED': 'Résultats publiés',
  'CANCELLED': 'Annulé',
  'ARCHIVED': 'Archivé',
};

/// Humanisation française d'un statut inconnu (miroir STATUS_WORD_FR web).
const Map<String, String> _kExamStatusWordFr = <String, String>{
  'results': 'résultats',
  'published': 'publié(s)',
  'deliberated': 'délibéré',
  'archived': 'archivé',
  'cancelled': 'annulé',
  'completed': 'terminé',
  'draft': 'brouillon',
  'registration': 'inscriptions',
  'open': 'ouvertes',
  'closed': 'closes',
  'in': 'en',
  'progress': 'cours',
};

/// (fond, texte) par statut d'examen — équivalent EXAM_STATUS_STYLES web.
const Map<String, List<Color>> _kExamStatusColors = <String, List<Color>>{
  'DRAFT': <Color>[Color(0xFFF3F4F6), Color(0xFF1F2937)],
  'REGISTRATION_OPEN': <Color>[Color(0xFFDBEAFE), Color(0xFF1E40AF)],
  'REGISTRATION_CLOSED': <Color>[Color(0xFFFEF9C3), Color(0xFF854D0E)],
  'IN_PROGRESS': <Color>[Color(0xFFDCFCE7), Color(0xFF166534)],
  'COMPLETED': <Color>[Color(0xFFF3E8FF), Color(0xFF6B21A8)],
  'DELIBERATED': <Color>[Color(0xFFCCFBF1), Color(0xFF115E59)],
  'RESULTS_PUBLISHED': <Color>[Color(0xFFD1FAE5), Color(0xFF065F46)],
  'CANCELLED': <Color>[Color(0xFFFEE2E2), Color(0xFF991B1B)],
  'ARCHIVED': <Color>[Color(0xFFF3F4F6), Color(0xFF6B7280)],
};

String _subscriptionLabel(String? status) {
  final String key = status ?? '';
  final String? label = _kSubscriptionStatusLabels[key];
  if (label != null) return label;
  return key.isNotEmpty ? key : 'Inconnu';
}

List<Color> _subscriptionColors(String? status) =>
    _kSubscriptionStatusColors[status ?? ''] ??
    _kSubscriptionStatusColors[(status ?? '').toUpperCase()] ??
    const <Color>[Color(0xFFF3F4F6), Color(0xFF374151)];

String _examStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '—';
  final String direct =
      _kExamStatusLabels[status] ?? _kExamStatusLabels[status.toUpperCase()] ?? '';
  if (direct.isNotEmpty) return direct;
  final String humanized = status
      .toLowerCase()
      .split('_')
      .where((String w) => w.isNotEmpty)
      .map((String w) => _kExamStatusWordFr[w] ?? w)
      .join(' ');
  if (humanized.isEmpty) return status;
  return '${humanized[0].toUpperCase()}${humanized.substring(1)}';
}

List<Color> _examStatusColors(String? status) =>
    _kExamStatusColors[status ?? ''] ??
    _kExamStatusColors[(status ?? '').toUpperCase()] ??
    const <Color>[Color(0xFFF3F4F6), Color(0xFF4B5563)];

/// Libellé du plan — même règle que la colonne Abonnement web
/// (INSTITUTION → « Institution », sinon « Essentiel »).
String _planLabel(String? plan) => plan == 'INSTITUTION' ? 'Institution' : 'Essentiel';

/// Formattage fr-FR des nombres (équivalent toLocaleString('fr-FR')).
String _formatFr(num v) {
  final bool negative = v < 0;
  final String digits = v.abs().round().toString();
  final StringBuffer out = StringBuffer(negative ? '-' : '');
  for (int i = 0; i < digits.length; i++) {
    out.write(digits[i]);
    final int remain = digits.length - i - 1;
    if (remain > 0 && remain % 3 == 0) out.write(' ');
  }
  return out.toString();
}

/// Date fr-FR (dd/mm/yyyy) — équivalent toLocaleDateString('fr-FR').
String _formatDateFr(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final String dd = d.day.toString().padLeft(2, '0');
  final String mm = d.month.toString().padLeft(2, '0');
  return '$dd/$mm/${d.year}';
}

void _showToast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message, style: const TextStyle(fontSize: 12.5)),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? const Color(0xFFB91C1C) : kFederisNavy900,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
}

const TextStyle _kFieldLabelStyle = TextStyle(
    fontSize: 9.5,
    fontWeight: FontWeight.w800,
    letterSpacing: 0.6,
    color: Color(0xFF94A3B8));

const TextStyle _kNoteStyle = TextStyle(fontSize: 10.5, color: Color(0xFF94A3B8));

const TextStyle _kErrorStyle = TextStyle(fontSize: 11.5, color: Color(0xFFDC2626));

Widget _badge(String label, Color bg, Color fg, {double fontSize = 10}) =>
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label,
          style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: fg,
              letterSpacing: 0.3)),
    );

Widget _panel({String title = '', required List<Widget> children}) =>
    Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (title.isNotEmpty) ...<Widget>[
            Text(title,
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111827))),
            const SizedBox(height: 10),
          ],
          ...children,
        ],
      ),
    );

Widget _panelHeaderRow(String title, String? actionLabel, VoidCallback? onAction) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111827))),
          ),
          if (actionLabel != null)
            GestureDetector(
              onTap: onAction,
              child: Text(actionLabel,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
            ),
        ],
      ),
    );

Widget _kvRow(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, color: Color(0xFF6B7280))),
          ),
          Text(value,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF111827))),
        ],
      ),
    );

// ═══════════════════════════════════════════════════════════════════════════
// SECTION 1 — TABLEAU DE BORD (réplique FederisDashboardPage.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PatronatDashboardSection extends ConsumerStatefulWidget {
  const PatronatDashboardSection({super.key});

  @override
  ConsumerState<PatronatDashboardSection> createState() =>
      _PatronatDashboardSectionState();
}

class _PatronatDashboardSectionState
    extends ConsumerState<PatronatDashboardSection> {
  PatronatRepository? _repo;
  PatronatDashboard? _data;
  PatronatProfile? _profile;
  List<FederisExam> _exams = const <FederisExam>[];
  List<TerritorialPatronat> _children = const <TerritorialPatronat>[];
  bool _loading = true;
  String? _error;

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
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    final PatronatRepository repo = _repo!;
    try {
      final List<dynamic> out = await Future.wait(<Future<dynamic>>[
        repo.dashboard(),
        repo.profile(),
        repo.exams(),
        repo.children(),
      ]);
      if (!mounted) return;
      final PatronatDashboard? dash = out[0] as PatronatDashboard?;
      setState(() {
        _data = dash;
        _profile = out[1] as PatronatProfile?;
        _exams = out[2] as List<FederisExam>;
        _children = out[3] as List<TerritorialPatronat>;
        _loading = false;
        if (dash == null) {
          _error =
              'Impossible de charger le tableau de bord. Vérifiez votre connexion.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Impossible de charger le tableau de bord. Vérifiez votre connexion.';
      });
    }
  }

  // ── Sous-vues ─────────────────────────────────────────────────────────────

  Widget _loadingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4)),
          const SizedBox(height: 10),
          Text('Chargement du tableau de bord…',
              style: TextStyle(
                  fontSize: 12,
                  color: const Color(0xFF6B7280).withValues(alpha: 0.9))),
        ],
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.warning_amber_rounded,
                  size: 34, color: Color(0xFFF59E0B)),
              const SizedBox(height: 10),
              const Text('Tableau de bord indisponible',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF111827))),
              const SizedBox(height: 6),
              Text(_error ?? '',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12, color: Color(0xFF6B7280))),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _load,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kFederisNavy900,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Réessayer',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kpiCell({
    required String label,
    required String value,
    required IconData icon,
    Color color = kFederisNavy900,
    String? suffix,
    String? hint,
    Color? hintColor,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: PatronatKpiCard(
            label: label,
            value: value,
            icon: icon,
            color: color,
            suffix: suffix,
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: hintColor != null ? FontWeight.w700 : FontWeight.w500,
                  color: hintColor ?? const Color(0xFF9CA3AF)),
            ),
          ),
      ],
    );
  }

  Widget _kpiGrid(PatronatDashboard d) {
    final bool pending = d.pendingSchools > 0;
    final bool hasAmount = d.subscriptionAmount > 0;
    final List<Widget> cells = <Widget>[
      _kpiCell(
        label: 'Écoles rattachées',
        value: _formatFr(d.schoolsCount),
        icon: Icons.location_city,
        hint: pending
            ? '${d.pendingSchools} demande(s) en attente'
            : 'Toutes validées',
        hintColor: pending ? const Color(0xFFB45309) : null,
      ),
      _kpiCell(
        label: 'Candidats inscrits',
        value: _formatFr(d.candidatesCount),
        icon: Icons.person,
      ),
      _kpiCell(
        label: 'Examens actifs',
        value: _formatFr(d.activeExams),
        icon: Icons.event_note,
        hint: '${_formatFr(d.examsCount)} au total',
      ),
      _kpiCell(
        label: 'Membres du bureau',
        value: _formatFr(d.bureauMembers),
        icon: Icons.account_balance,
      ),
      _kpiCell(
        label: 'Abonnement',
        value: hasAmount ? _formatFr(d.subscriptionAmount) : '—',
        suffix: hasAmount ? ' FCFA' : null,
        icon: Icons.credit_card,
        color: kFederisGold600,
        hint: _planLabel(_profile?.subscription.plan ?? d.plan),
      ),
    ];
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final int cols = c.maxWidth > 560 ? 3 : 2;
        return GridView.count(
          crossAxisCount: cols,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1,
          mainAxisExtent: 132,
          children: cells,
        );
      },
    );
  }

  Widget _examRow(FederisExam e) {
    final List<Color> colors = _examStatusColors(e.status);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF3F4F6))),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(e.label?.isNotEmpty == true ? e.label! : e.examType,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF111827))),
                const SizedBox(height: 3),
                Text('Début ${_formatDateFr(e.startDate)}',
                    style: const TextStyle(
                        fontSize: 10.5, color: Color(0xFF6B7280))),
              ],
            ),
          ),
          _badge(_examStatusLabel(e.status), colors[0], colors[1],
              fontSize: 9.5),
          const SizedBox(width: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(_formatFr(e.candidatesCount),
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const Text('candidats',
                  style: TextStyle(fontSize: 9, color: Color(0xFF9CA3AF))),
            ],
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(_formatFr(e.centersCount),
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const Text('centres',
                  style: TextStyle(fontSize: 9, color: Color(0xFF9CA3AF))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _childRow(TerritorialPatronat c) {
    final List<Color> colors =
        _subscriptionColors(c.status == 'ACTIVE' ? 'ACTIVE' : c.status);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF3F4F6))),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF111827))),
                const SizedBox(height: 3),
                Text(
                    'Territoire — ${c.department?.isNotEmpty == true ? c.department! : '—'}'
                    '${c.subdomain?.isNotEmpty == true ? ' · ${c.subdomain!}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5, color: Color(0xFF6B7280))),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(_formatFr(c.schoolsCount),
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const Text('écoles',
                  style: TextStyle(fontSize: 9, color: Color(0xFF9CA3AF))),
            ],
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(_formatFr(c.candidatesCount),
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const Text('candidats',
                  style: TextStyle(fontSize: 9, color: Color(0xFF9CA3AF))),
            ],
          ),
          const SizedBox(width: 12),
          _badge(
              c.status == 'ACTIVE' ? 'Actif' : _subscriptionLabel(c.status),
              colors[0],
              colors[1],
              fontSize: 9),
        ],
      ),
    );
  }

  Widget _quickLinks(bool isNational) {
    final List<(IconData, String)> links = <(IconData, String)>[
      (Icons.event_note, 'Examens'),
      (Icons.location_city, 'Écoles rattachées'),
      if (isNational) (Icons.hub, 'Patronats territoriaux'),
      (Icons.groups, 'Équipe & Comptes'),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final (IconData, String) link in links)
          ActionChip(
            avatar: Icon(link.$1, size: 15, color: kFederisNavy900),
            label: Text(link.$2,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: kFederisNavy900)),
            backgroundColor: const Color(0xFFF1F5F9),
            side: const BorderSide(color: Color(0xFFE5E7EB)),
            onPressed: () => _showToast(context,
                'Accédez à « ${link.$2} » depuis le menu principal.'),
          ),
      ],
    );
  }

  Widget _subscriptionPanel() {
    final PatronatProfile? prof = _profile;
    final PatronatDashboard d = _data!;
    final PatronatSubscription sub = prof?.subscription ??
        PatronatSubscription(
            status: d.status ?? 'UNKNOWN', plan: d.plan ?? 'ESSENTIEL');
    final List<Color> colors = _subscriptionColors(sub.status);
    final bool hasAmount = d.subscriptionAmount > 0;
    return _panel(
      title: 'État de l\u2019abonnement',
      children: <Widget>[
        _kvRow('Plan', _planLabel(sub.plan)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text('Statut',
                    style: TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
              ),
              _badge(_subscriptionLabel(sub.status), colors[0], colors[1]),
            ],
          ),
        ),
        _kvRow('Montant',
            hasAmount ? '${_formatFr(d.subscriptionAmount)} FCFA' : '—'),
        if (sub.expiresAt != null && sub.expiresAt!.isNotEmpty)
          _kvRow('Expire le', _formatDateFr(sub.expiresAt)),
      ],
    );
  }

  // ── Vue principale ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingView();
    if (_error != null || _data == null) return _errorView();

    final PatronatDashboard d = _data!;
    final PatronatProfile? prof = _profile;
    final bool isNational = prof?.isNational ?? false;
    final String patronatName = prof?.name ?? 'Espace patronat';
    final PatronatSubscription sub = prof?.subscription ??
        PatronatSubscription(
            status: d.status ?? 'UNKNOWN', plan: d.plan ?? 'ESSENTIEL');
    final bool blocked =
        sub.status == 'PENDING_PAYMENT' || sub.status == 'EXPIRED';
    final List<Color> subColors = _subscriptionColors(sub.status);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: <Widget>[
        // ── En-tête institutionnel ────────────────────────────────────────
        PatronatSectionHeader(
            title: 'Tableau de bord — $patronatName',
            subtitle: 'Vue macro orientée décision — aucune saisie.'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _badge(
                isNational ? 'Patronat national' : 'Patronat territorial',
                kFederisNavy900,
                Colors.white,
                fontSize: 9.5),
            _badge(
                'Abonnement ${_subscriptionLabel(sub.status).toLowerCase()}',
                subColors[0],
                subColors[1],
                fontSize: 9.5),
          ],
        ),

        // ── Activer l'abonnement (PENDING_PAYMENT / EXPIRED) ──────────────
        if (blocked) ...<Widget>[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              onPressed: () => _showToast(context,
                  'Le règlement de l\u2019abonnement se fait depuis le portail web Federis.'),
              style: ElevatedButton.styleFrom(
                backgroundColor: kFederisGold500,
                foregroundColor: kFederisNavy900,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text('Activer l\u2019abonnement',
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w800)),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_forward, size: 16),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 14),

        // ── Cartes KPI ────────────────────────────────────────────────────
        _kpiGrid(d),

        const SizedBox(height: 16),

        // ── Examens de l'année ────────────────────────────────────────────
        _panel(
          title: '',
          children: <Widget>[
            _panelHeaderRow('Examens de l\u2019année', 'Tout voir',
                () => _showToast(context, 'Accédez à « Examens » depuis le menu principal.')),
            if (_exams.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 22),
                child: Column(
                  children: <Widget>[
                    const Icon(Icons.calendar_today_outlined,
                        size: 30, color: Color(0xFFD1D5DB)),
                    const SizedBox(height: 10),
                    const Text(
                        'Aucun examen pour l\u2019année scolaire en cours.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: Color(0xFF6B7280))),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: () => _showToast(context,
                          'Accédez à « Examens » depuis le menu principal pour créer un examen.'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kFederisNavy900,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text('Créer un examen',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ),
              )
            else
              ..._exams.map(_examRow),
          ],
        ),

        // ── Patronats territoriaux du réseau (NATIONAL) ───────────────────
        if (isNational) ...<Widget>[
          const SizedBox(height: 16),
          _panel(
            title: '',
            children: <Widget>[
              _panelHeaderRow('Patronats territoriaux du réseau', 'Gérer',
                  () => _showToast(context, 'Accédez à « Patronats territoriaux » depuis le menu principal.')),
              if (_children.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 22),
                  child: Column(
                    children: <Widget>[
                      const Icon(Icons.hub,
                          size: 30, color: Color(0xFFD1D5DB)),
                      const SizedBox(height: 10),
                      const Text(
                          'Aucun patronat territorial rattaché. Créez les patronats de votre réseau pour coordonner les écoles par territoire.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5, color: Color(0xFF6B7280))),
                    ],
                  ),
                )
              else
                ..._children.map(_childRow),
            ],
          ),
        ],

        const SizedBox(height: 16),

        // ── Liens rapides ─────────────────────────────────────────────────
        _panel(
          title: 'Liens rapides',
          children: <Widget>[_quickLinks(isNational)],
        ),

        const SizedBox(height: 16),

        // ── État de l'abonnement ──────────────────────────────────────────
        _subscriptionPanel(),

        const SizedBox(height: 16),

        // ── Indicateurs opérationnels (stats du dashboard) ────────────────
        if (d.stats.isNotEmpty)
          _panel(
            title: 'Indicateurs opérationnels',
            children: <Widget>[
              for (final ({String label, int value}) s in d.stats)
                _kvRow(s.label, _formatFr(s.value)),
              const SizedBox(height: 8),
              const Text(
                  'Alerte automatique à 80 % — aucun dépassement facturé sans votre accord.',
                  style: TextStyle(fontSize: 9.5, color: Color(0xFF9CA3AF))),
            ],
          ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SECTION 2 — PATRONATS TERRITORIAUX (réplique FederisPatronatsPage.tsx)
// ═══════════════════════════════════════════════════════════════════════════

class PatronatPatronatsSection extends ConsumerStatefulWidget {
  const PatronatPatronatsSection({super.key});

  @override
  ConsumerState<PatronatPatronatsSection> createState() =>
      _PatronatPatronatsSectionState();
}

class _PatronatPatronatsSectionState
    extends ConsumerState<PatronatPatronatsSection> {
  PatronatRepository? _repo;
  List<TerritorialPatronat> _children = const <TerritorialPatronat>[];
  List<({String id, String label})> _levels =
      const <({String id, String label})>[];
  PatronatProfile? _profile;
  bool _loading = true;
  bool _forbidden = false;
  String? _error;

  // Formulaire de création (même structure que EMPTY_FORM web).
  final TextEditingController _nameC = TextEditingController();
  final TextEditingController _territoryC = TextEditingController();
  final TextEditingController _responsibleC = TextEditingController();
  final TextEditingController _emailC = TextEditingController();
  final TextEditingController _passwordC = TextEditingController();
  final TextEditingController _phoneC = TextEditingController();
  String? _levelCode;
  Map<String, String> _formErrors = const <String, String>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameC.dispose();
    _territoryC.dispose();
    _responsibleC.dispose();
    _emailC.dispose();
    _passwordC.dispose();
    _phoneC.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);
    final PatronatRepository repo = _repo!;
    try {
      final List<dynamic> out = await Future.wait(<Future<dynamic>>[
        repo.children(),
        repo.territorialLevels(),
        repo.profile(),
      ]);
      if (!mounted) return;
      final PatronatProfile? prof = out[2] as PatronatProfile?;
      setState(() {
        _children = out[0] as List<TerritorialPatronat>;
        _levels = out[1] as List<({String id, String label})>;
        _profile = prof;
        _forbidden = prof != null && !prof.isNational;
        _error = (prof == null && _children.isEmpty)
            ? 'Impossible de charger les patronats territoriaux. Veuillez réessayer.'
            : null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Impossible de charger les patronats territoriaux. Veuillez réessayer.';
      });
    }
  }

  String get _role {
    final String sessionRole =
        ref.read(authControllerProvider).user?.role ?? '';
    final String profRole = _profile?.userRole ?? '';
    return profRole.isNotEmpty ? profRole : sessionRole;
  }

  bool get _canManage =>
      normalizePatronatRole(_role) == PatronatFunction.coordonnateur;

  void _resetForm() {
    _nameC.clear();
    _territoryC.clear();
    _responsibleC.clear();
    _emailC.clear();
    _passwordC.clear();
    _phoneC.clear();
    _levelCode = null;
    _formErrors = const <String, String>{};
    _submitting = false;
  }

  /// Extraction tolérante du message d'erreur renvoyé par l'API
  /// (miroir web : err.response.data.message, tableau joint par espaces).
  String _extractError(Object e) {
    try {
      final dynamic err = e;
      final dynamic data = err.response?.data;
      if (data is Map) {
        final dynamic msg = data['message'];
        if (msg is List) return msg.join(' ');
        if (msg != null && msg.toString().isNotEmpty) return msg.toString();
      }
      if (data is String && data.isNotEmpty) return data;
    } catch (_) {}
    return 'Erreur lors de la création. Veuillez réessayer.';
  }

  // ── Formulaire de création (dialogue — mêmes champs que le web) ───────────

  Widget _dialogField({
    required String label,
    required TextEditingController controller,
    bool mandatory = false,
    bool obscure = false,
    String? hint,
    String? error,
    String? note,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(label, style: _kFieldLabelStyle)),
            if (mandatory)
              const Text(' *',
                  style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFEF4444))),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: const TextStyle(
                fontSize: 11.5, color: Color(0xFFCBD5E1)),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: Colors.white,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                  color: error != null
                      ? const Color(0xFFF87171)
                      : const Color(0xFFCBD5E1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(
                  color: error != null
                      ? const Color(0xFFF87171)
                      : kFederisNavy900),
            ),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(error, style: _kErrorStyle),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(note, style: _kNoteStyle),
          ),
      ],
    );
  }

  Widget _levelField(StateSetter ds) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text('Niveau territorial', style: _kFieldLabelStyle),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          value: _levelCode,
          isDense: true,
          style: const TextStyle(
              fontSize: 12.5, color: Color(0xFF111827)),
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            filled: true,
            fillColor: Colors.white,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: kFederisNavy900),
            ),
          ),
          items: <DropdownMenuItem<String>>[
            for (final ({String id, String label}) lvl in _levels)
              DropdownMenuItem<String>(
                  value: lvl.id,
                  child: Text(lvl.label,
                      style: const TextStyle(fontSize: 12.5))),
          ],
          onChanged: (String? v) => ds(() => _levelCode = v),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
              'Par défaut : ${_levels.isNotEmpty ? _levels.first.label : 'premier niveau configuré'} pour votre pays.',
              style: _kNoteStyle),
        ),
      ],
    );
  }

  /// Soumission du formulaire de création — même payload que le POST web
  /// /federis/patronat/children. [dctx] : contexte du dialogue (pop protégé
  /// si l'utilisateur a déjà fermé la fenêtre pendant l'envoi).
  Future<void> _submitCreate(StateSetter ds, BuildContext dctx) async {
    final Map<String, String> errs = <String, String>{};
    final RegExp emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

    if (_nameC.text.trim().isEmpty) {
      errs['name'] = 'Le nom du patronat territorial est requis';
    }
    if (_territoryC.text.trim().isEmpty) {
      errs['territoryName'] = 'Le territoire est requis';
    }
    if (_responsibleC.text.trim().isEmpty) {
      errs['responsibleName'] =
          'Le responsable est requis (compte de connexion du patronat créé)';
    }
    if (_emailC.text.trim().isEmpty) {
      errs['email'] = 'L\u2019email du responsable est requis (identifiant de connexion)';
    } else if (!emailRe.hasMatch(_emailC.text.trim())) {
      errs['email'] = 'Adresse électronique invalide';
    }
    if (_passwordC.text.isEmpty) {
      errs['password'] = 'Le mot de passe du responsable est requis';
    } else if (_passwordC.text.length < 8) {
      errs['password'] = 'Le mot de passe doit contenir au moins 8 caractères';
    }

    ds(() => _formErrors = errs);
    if (errs.isNotEmpty) return;

    ds(() => _submitting = true);
    final String createdName = _nameC.text.trim();
    try {
      // Même payload que le POST web /federis/patronat/children.
      await _repo!.createChild(<String, dynamic>{
        'name': createdName,
        'territoryName': _territoryC.text.trim(),
        if (_levelCode != null && _levelCode!.isNotEmpty)
          'territorialLevelCode': _levelCode,
        'responsibleName': _responsibleC.text.trim(),
        'email': _emailC.text.trim().toLowerCase(),
        'password': _passwordC.text,
        if (_phoneC.text.trim().isNotEmpty) 'phone': _phoneC.text.trim(),
      });
      if (!mounted) return;
      if (dctx.mounted) Navigator.of(dctx).pop();
      _resetForm();
      await _load(silent: true);
      if (!mounted) return;
      _showToast(context,
          'Patronat « $createdName » créé et rattaché à votre réseau. Activez son abonnement depuis la liste.');
    } catch (e) {
      if (dctx.mounted) {
        ds(() => _formErrors = <String, String>{'submit': _extractError(e)});
      }
    } finally {
      if (dctx.mounted) {
        ds(() => _submitting = false);
      }
      _submitting = false;
    }
  }

  Future<void> _openCreateDialog() async {
    if (_levelCode == null && _levels.isNotEmpty) {
      _levelCode = _levels.first.id;
    }
    await showDialog<void>(
      context: context,
      builder: (BuildContext dctx) => StatefulBuilder(
        builder: (BuildContext bctx, StateSetter ds) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          actionsPadding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Nouveau patronat territorial',
                  style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const SizedBox(height: 6),
              const Text(
                  'Le compte du responsable est créé immédiatement ; l\u2019abonnement du patronat est réglé à l\u2019étape suivante (activation du sous-domaine après paiement).',
                  style: TextStyle(
                      fontSize: 11, height: 1.35, color: Color(0xFF64748B))),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const SizedBox(height: 4),
                  _dialogField(
                    label: 'Nom du patronat',
                    mandatory: true,
                    controller: _nameC,
                    hint: 'Ex : Patronat des Écoles Privées de l\u2019Atlantique',
                    error: _formErrors['name'],
                  ),
                  const SizedBox(height: 12),
                  _dialogField(
                    label: 'Territoire (département, région…)',
                    mandatory: true,
                    controller: _territoryC,
                    hint: 'Ex : Atlantique',
                    error: _formErrors['territoryName'],
                  ),
                  if (_levels.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    _levelField(ds),
                  ],
                  const SizedBox(height: 12),
                  _dialogField(
                    label: 'Responsable — prénom et nom',
                    mandatory: true,
                    controller: _responsibleC,
                    hint: 'Prénom et nom du coordonnateur',
                    error: _formErrors['responsibleName'],
                  ),
                  const SizedBox(height: 12),
                  _dialogField(
                    label: 'Responsable — email',
                    mandatory: true,
                    controller: _emailC,
                    hint: 'responsable@patronat.org',
                    keyboardType: TextInputType.emailAddress,
                    error: _formErrors['email'],
                    note: 'Identifiant de connexion du patronat créé.',
                  ),
                  const SizedBox(height: 12),
                  _dialogField(
                    label: 'Responsable — mot de passe',
                    mandatory: true,
                    controller: _passwordC,
                    obscure: true,
                    hint: '8 caractères minimum',
                    error: _formErrors['password'],
                    note:
                        'À transmettre au responsable — modifiable depuis son espace.',
                  ),
                  const SizedBox(height: 12),
                  _dialogField(
                    label: 'Contact — téléphone (optionnel)',
                    controller: _phoneC,
                    hint: '+229 …',
                    keyboardType: TextInputType.phone,
                  ),
                  if (_formErrors['submit'] != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        border: Border.all(color: const Color(0xFFFECACA)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(_formErrors['submit']!,
                          style: _kErrorStyle),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: <Widget>[
            const Text(
                'L\u2019abonnement sera réglé juste après la création — barème territorial (inférieur au barème national).',
                style: TextStyle(
                    fontSize: 10, height: 1.3, color: Color(0xFF94A3B8))),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(dctx).pop(),
                    child: const Text('Annuler',
                        style: TextStyle(
                            fontSize: 12.5, color: Color(0xFF64748B))),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton(
                    onPressed:
                        _submitting ? null : () => _submitCreate(ds, dctx),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kFederisGold500,
                      foregroundColor: kFederisNavy900,
                      disabledBackgroundColor:
                          kFederisGold500.withValues(alpha: 0.55),
                      disabledForegroundColor:
                          kFederisNavy900.withValues(alpha: 0.7),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _submitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: kFederisNavy900),
                          )
                        : const Text('Créer et régler l\u2019abonnement',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── Sous-vues ─────────────────────────────────────────────────────────────

  Widget _loadingView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4)),
          const SizedBox(height: 10),
          Text('Chargement des patronats territoriaux…',
              style: TextStyle(
                  fontSize: 12,
                  color: const Color(0xFF6B7280).withValues(alpha: 0.9))),
        ],
      ),
    );
  }

  Widget _forbiddenView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.lock_outline,
                  size: 32, color: Color(0xFFD1D5DB)),
              const SizedBox(height: 12),
              const Text('Gestion des patronats territoriaux',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: kFederisNavy900)),
              const SizedBox(height: 6),
              const Text(
                  'Cette section est réservée au patronat national. Votre espace est rattaché à un périmètre territorial : contactez votre patronat national pour toute modification du réseau.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12, height: 1.4, color: Color(0xFF64748B))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _childCard(TerritorialPatronat c) {
    final bool active = c.status == 'ACTIVE';
    final List<Color> statusColors = active
        ? const <Color>[Color(0xFFDCFCE7), Color(0xFF166534)]
        : const <Color>[Color(0xFFF3F4F6), Color(0xFF374151)];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: kFederisNavy900)),
              ),
              _badge(active ? 'Actif' : (c.status ?? '—'), statusColors[0],
                  statusColors[1],
                  fontSize: 9),
            ],
          ),
          if (c.subdomain != null && c.subdomain!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(c.subdomain!,
                style: const TextStyle(
                    fontSize: 10.5, color: Color(0xFF94A3B8))),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              const Icon(Icons.place, size: 13, color: Color(0xFF94A3B8)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                    'Territoire : ${c.department?.isNotEmpty == true ? c.department! : '—'}',
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF475569))),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              const Icon(Icons.account_tree, size: 13, color: Color(0xFF94A3B8)),
              const SizedBox(width: 4),
              Expanded(
                child: Text('Niveau : ${c.level?.isNotEmpty == true ? c.level! : 'Territorial'}',
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF475569))),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F9FC),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.location_city,
                    size: 13, color: kFederisNavy900),
                const SizedBox(width: 5),
                Text(_formatFr(c.schoolsCount),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: kFederisNavy900)),
                const Text(' écoles',
                    style: TextStyle(
                        fontSize: 10.5, color: Color(0xFF64748B))),
                const Spacer(),
                const Icon(Icons.person_outline,
                    size: 13, color: kFederisNavy900),
                const SizedBox(width: 5),
                Text(_formatFr(c.candidatesCount),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: kFederisNavy900)),
                const Text(' candidats',
                    style: TextStyle(
                        fontSize: 10.5, color: Color(0xFF64748B))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Vue principale ────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) return _loadingView();
    if (_forbidden) return _forbiddenView();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: <Widget>[
        // ── En-tête ───────────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: kFederisGold500.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(999),
          ),
          child: const Text('Module gouvernance',
              style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: kFederisNavy900)),
        ),
        const SizedBox(height: 8),
        PatronatSectionHeader(
          title: 'Patronats territoriaux',
          subtitle:
              'Créez et suivez les patronats rattachés à votre réseau national — ${_children.length} rattaché(s). Chaque création est suivie du règlement de l\u2019abonnement du patronat créé (même flux que l\u2019inscription publique).',
        ),

        // ── Bouton de création ────────────────────────────────────────────
        if (_canManage)
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton(
              onPressed: _openCreateDialog,
              style: ElevatedButton.styleFrom(
                backgroundColor: kFederisGold500,
                foregroundColor: kFederisNavy900,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.add_circle_outline, size: 16),
                  SizedBox(width: 6),
                  Text('Créer un patronat territorial',
                      style: TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),

        // ── Bandeau d'erreur ──────────────────────────────────────────────
        if (_error != null) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              border: Border.all(color: const Color(0xFFFECACA)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.error_outline,
                    size: 16, color: Color(0xFFB91C1C)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(_error!,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFFB91C1C))),
                ),
                GestureDetector(
                  onTap: () => _load(),
                  child: const Text('Réessayer',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB91C1C))),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),

        // ── Liste des patronats rattachés ─────────────────────────────────
        if (_children.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 36),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: Column(
              children: <Widget>[
                const Icon(Icons.hub, size: 30, color: Color(0xFFD1D5DB)),
                const SizedBox(height: 10),
                const Text(
                    'Aucun patronat territorial rattaché. Créez les patronats de votre réseau pour coordonner les écoles privées par territoire.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: Color(0xFF64748B))),
              ],
            ),
          )
        else ...<Widget>[
          for (final TerritorialPatronat c in _children) ...<Widget>[
            _childCard(c),
            const SizedBox(height: 10),
          ],
        ],
      ],
    );
  }
}

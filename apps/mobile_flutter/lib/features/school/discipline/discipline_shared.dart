import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Vie Scolaire — badges gravité, statut sanction,
// notification parent, tri pédagogique des classes (6e → Terminale).
// Réutilisés par les 3 onglets (même pattern que les modules 9/10).
// ═══════════════════════════════════════════════════════════════════════════

/// Identifiants de session enrichis (helpers des onglets).
String? discTenantId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.id;

String? discAcademicYearId(WidgetRef ref) => academicYearIdFrom(ref);

/// Format date FR court (yyyy-MM-dd → dd/MM/yyyy).
String discDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final String d = iso.length >= 10 ? iso.substring(0, 10) : iso;
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(d);
  if (m == null) return d;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

/// Badges gravité — mapping exact du web (SEVERITY_COLORS / SEVERITY_LABELS).
const Map<String, ({String label, Color bg, Color fg, Color border})>
    kDiscSeverityBadges = <String, ({String label, Color bg, Color fg, Color border})>{
  'MINOR': (
    label: 'Mineure',
    bg: Color(0xFFFEF9C3),
    fg: Color(0xFF854D0E),
    border: Color(0xFFFDE68A),
  ),
  'MODERATE': (
    label: 'Modérée',
    bg: Color(0xFFFFEDD5),
    fg: Color(0xFF9A3412),
    border: Color(0xFFFED7AA),
  ),
  'MAJOR': (
    label: 'Grave',
    bg: Color(0xFFDFE8FB),
    fg: Color(0xFFB91C1C),
    border: Color(0xFFFCA5A5),
  ),
  'CRITICAL': (
    label: 'Critique',
    bg: Color(0xFFFECACA),
    fg: Color(0xFF7F1D1D),
    border: Color(0xFFF87171),
  ),
};

/// Statut sanction — Active / Annulée (mapping du web).
const Map<String, ({String label, Color bg, Color fg})> kDiscSanctionStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'ACTIVE': (label: 'Active', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'CANCELLED': (label: 'Annulée', bg: Color(0xFFF1F5F9), fg: Color(0xFF64748B)),
};

/// Statut de notification parent — mapping exact du web (STATUS_META).
const Map<String, ({String label, Color bg, Color fg})> kDiscNotifBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PENDING': (label: 'En cours', bg: Color(0xFFFEF3C7), fg: Color(0xFFA16207)),
  'SENT': (label: 'Envoyé', bg: Color(0xFFDCFCE7), fg: Color(0xFF15803D)),
  'FAILED': (label: 'Échec', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'SKIPPED': (label: 'Ignoré', bg: Color(0xFFF1F5F9), fg: Color(0xFF64748B)),
};

/// Badge statut générique.
class DiscStatusBadge extends StatelessWidget {
  const DiscStatusBadge({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
    this.border,
  });

  final String label;
  final Color bg;
  final Color fg;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: border != null ? Border.all(color: border!) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: fg,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Badge depuis une table de mapping (fallback gris).
Widget discBadge(Map<String, ({String label, Color bg, Color fg})> table,
    String status) {
  final ({String label, Color bg, Color fg}) b =
      table[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  return DiscStatusBadge(label: b.label, bg: b.bg, fg: b.fg);
}

// ─── Tri pédagogique des classes (6e → 5e → 4e → 3e → 2nde → 1ère → Term) ──

const List<String> _kPedagogicalOrder = <String>[
  '6E', '6EME', '5E', '5EME', '4E', '4EME', '3E', '3EME',
  '2NDE', 'SECONDE', '1ERE', 'PREMIERE', 'TERMINALE', 'TLE', 'TERM',
];

/// Index de tri pédagogique d'un nom de classe — tolérance aux accents et
/// séparateurs (même algorithme que le web pedagogicalSortIndex).
int discPedagogicalSortIndex(String name) {
  final String upper = name
      .toUpperCase()
      .normalizeNFD()
      .trim();
  for (int i = 0; i < _kPedagogicalOrder.length; i++) {
    final String pat = _kPedagogicalOrder[i];
    if (RegExp('(^|\\s|-)${pat}(\\s|\$|-)').hasMatch(upper)) return i;
  }
  return _kPedagogicalOrder.length;
}

extension _NormalizeNFD on String {
  /// Décomposition canonique NFD simplifiée : é→e, è→e, ê→e, à→a, ç→c…
  String normalizeNFD() {
    const Map<String, String> accents = <String, String>{
      'À': 'A', 'Á': 'A', 'Â': 'A', 'Ä': 'A', 'Ã': 'A',
      'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a',
      'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E',
      'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
      'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I',
      'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
      'Ò': 'O', 'Ó': 'O', 'Ô': 'O', 'Ö': 'O',
      'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o',
      'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U',
      'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
      'Ç': 'C', 'ç': 'c', 'Ñ': 'N', 'ñ': 'n',
    };
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < length; i++) {
      out.write(accents[this[i]] ?? this[i]);
    }
    return out.toString();
  }
}

/// Tri d'une liste de classes par ordre pédagogique puis alphabétique FR.
/// [nameOf] extrait le nom de classe (DiscClass.name).
List<T> discSortClassesPedagogically<T>(
    List<T> classes, String Function(T) nameOf) {
  final List<T> copy = List<T>.from(classes);
  copy.sort((T a, T b) {
    final int idxA = discPedagogicalSortIndex(nameOf(a));
    final int idxB = discPedagogicalSortIndex(nameOf(b));
    if (idxA != idxB) return idxA.compareTo(idxB);
    return nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
  });
  return copy;
}

// ─── Widgets de section (même style que le module Pédagogie) ────────────────

/// En-tête de section — libellé uppercase espacé.
class DiscSectionHeader extends StatelessWidget {
  const DiscSectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
                letterSpacing: 1.4,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// État vide — icône + message.
class DiscEmptyState extends StatelessWidget {
  const DiscEmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 30, color: HelmPalette.borderInput),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite500,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// ⭐ FIX « les données disparaissent » — bandeau de réessai discret affiché
/// au-dessus des données quand un rechargement a échoué (réseau). Les
/// données déjà chargées restent visibles ; un tap relance la charge en
/// forçant le réseau.
class DiscRetryBanner extends StatelessWidget {
  const DiscRetryBanner({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFED7AA)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.cloud_off_outlined,
              size: 15, color: Color(0xFF9A3412)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Connexion interrompue — données conservées.',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF9A3412),
              ),
            ),
          ),
          InkWell(
            onTap: onRetry,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: const Color(0xFF9A3412),
              ),
              child: const Text(
                'Réessayer',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte statistique compacte (KPIs d'onglets).
class DiscStatCard extends StatelessWidget {
  const DiscStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
    this.sub,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: fg.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          if (sub != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              sub!,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: fg.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Rangée d'information « Label : valeur » dans une carte de détail.
class DiscInfoRow extends StatelessWidget {
  const DiscInfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

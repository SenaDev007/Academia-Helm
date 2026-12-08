import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Organisation Pédagogique — badges statut,
// en-têtes de section, états vides, cartes stats, filtres. Réutilisés par les
// 10 onglets (même pattern que le module RH).
// ═══════════════════════════════════════════════════════════════════════════

/// Identifiants de session enrichis (helpers des onglets).
String? pedaTenantId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.id;

String? pedaAcademicYearId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.academicYearId;

/// Id de l'utilisateur courant (espace pédagogie enseignant).
String? pedaUserId(WidgetRef ref) =>
    ref.read(authControllerProvider).user?.id;

/// Format date FR court (yyyy-MM-dd → dd/MM/yyyy).
String pedaDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final String d = iso.length >= 10 ? iso.substring(0, 10) : iso;
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(d);
  if (m == null) return d;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

/// Badges de statut des documents pédagogiques soumis (journals, fiches,
/// registres, évaluations, cahiers de textes) — mapping exact du web
/// (DirectorPedagogyControl.tsx : SUBMITTED/VALIDATED/REJECTED).
const Map<String, ({String label, Color bg, Color fg})> kPedaDocStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'SUBMITTED': (label: 'En attente', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Rejeté', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Libellés FR des catégories de documents pédagogiques.
const Map<String, String> kPedaDocTypeLabels = <String, String>{
  'cahier-journals': 'Cahier journal',
  'fiches': 'Fiche pédagogique',
  'registers': 'Registre d\u2019appel',
  'evaluations': 'Évaluation mensuelle',
  'cahier-textes': 'Cahier de texte',
};

/// Libellés des statuts d'emploi du temps.
const Map<String, ({String label, Color bg, Color fg})> kPedaTimetableStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'PUBLISHED': (label: 'Publié', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ACTIVE': (label: 'Actif', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ARCHIVED': (label: 'Archivé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badge statut générique (fond pastille + texte coloré).
class PedaStatusBadge extends StatelessWidget {
  const PedaStatusBadge({super.key, required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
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
Widget pedaBadge(Map<String, ({String label, Color bg, Color fg})> table, String status) {
  final ({String label, Color bg, Color fg}) b =
      table[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  return PedaStatusBadge(label: b.label, bg: b.bg, fg: b.fg);
}

/// Jauge de taux (%) — barre colorée + pourcentage, comme le web.
class PedaRateBar extends StatelessWidget {
  const PedaRateBar({super.key, required this.label, required this.rate});

  final String label;
  final num rate;

  @override
  Widget build(BuildContext context) {
    final double v = (rate.toDouble() / 100).clamp(0.0, 1.0).toDouble();
    final Color color = rate >= 75
        ? const Color(0xFF059669)
        : rate >= 50
            ? const Color(0xFFD97706)
            : const Color(0xFFDC2626);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700,
                  ),
                ),
              ),
              Text(
                '${rate.toStringAsFixed(rate == rate.roundToDouble() ? 0 : 1)}%',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: v,
              minHeight: 8,
              backgroundColor: HelmPalette.mist,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

/// En-tête de section — libellé uppercase espacé, comme le web.
class PedaSectionHeader extends StatelessWidget {
  const PedaSectionHeader({super.key, required this.title, this.trailing});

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
class PedaEmptyState extends StatelessWidget {
  const PedaEmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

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

/// Loader centré avec message optionnel.
class PedaCenterLoader extends StatelessWidget {
  const PedaCenterLoader({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(strokeWidth: 2.4),
            if (message != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                message!,
                style: const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Carte statistique compacte (KPIs d'onglets).
class PedaStatCard extends StatelessWidget {
  const PedaStatCard({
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

/// Rangée sélecteur « Label : [chip] [chip] … » — filtres identiques au web.
class PedaFilterRow extends StatelessWidget {
  const PedaFilterRow({
    super.key,
    required this.label,
    required this.options,
    required this.selectedId,
    required this.onSelect,
  });

  final String label;
  final List<(String, String)> options; // (id, label)
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: options.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (BuildContext context, int i) {
              final (String id, String lbl) = options[i];
              final bool active = id == selectedId;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(17),
                child: InkWell(
                  onTap: () => onSelect(id),
                  borderRadius: BorderRadius.circular(17),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(
                        color: active ? HelmPalette.navySite : HelmPalette.borderLight,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        lbl,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          color: active ? Colors.white : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Rangée d'information « Label : valeur » dans une carte de détail.
class PedaInfoRow extends StatelessWidget {
  const PedaInfoRow({super.key, required this.label, required this.value});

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

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Personnel, RH & Paie — badges statut, helpers
// monnaie, en-têtes de section, états vides, sélecteurs. Réutilisés par les
// 12 onglets (même pattern que le module Examens).
// ═══════════════════════════════════════════════════════════════════════════

/// Identifiants de session enrichis (helpers des onglets).
String? hrTenantId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.id;

String? hrAcademicYearId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.academicYearId;

/// Format monnaie FCFA compact (ex. 2 450 000 F) — comme le web.
String hrMoney(num? v) {
  final num n = v ?? 0;
  final String s = n
      .round()
      .toString()
      .replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (Match m) => '${m[1]} ');
  return '$s F';
}

/// Format date FR court (yyyy-MM-dd → dd/MM/yyyy).
String hrDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final String d = iso.length >= 10 ? iso.substring(0, 10) : iso;
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(d);
  if (m == null) return d;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

/// Badges statut de demande de congé — mapping du web (LeavesWorkspace).
const Map<String, ({String label, Color bg, Color fg})> kLeaveStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PENDING': (label: 'En attente', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'APPROVED': (label: 'Approuvé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Refusé', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'CANCELLED': (label: 'Annulé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badges statut collaborateur (staff.status).
const Map<String, ({String label, Color bg, Color fg})> kStaffStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'ACTIVE': (label: 'Actif', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'SUSPENDED': (label: 'Suspendu', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'TERMINATED': (label: 'Sorti', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'PENDING_SIGNATURE': (label: 'Contrat à signer', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'INACTIVE': (label: 'Inactif', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badges statut période de paie.
const Map<String, ({String label, Color bg, Color fg})> kPayrollStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'OPEN': (label: 'Ouverte', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'PROCESSING': (label: 'En calcul', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'VALIDATED': (label: 'Validée', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'APPROVED': (label: 'Approuvée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'PAID': (label: 'Payée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'CLOSED': (label: 'Clôturée', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'CANCELLED': (label: 'Annulée', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Badges statut déclaration CNSS.
const Map<String, ({String label, Color bg, Color fg})> kCnssStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'GENERATED': (label: 'Générée', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'SUBMITTED': (label: 'Transmise', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ACCEPTED': (label: 'Acceptée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Rejetée', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Badges pipeline recrutement.
const Map<String, ({String label, Color bg, Color fg})> kRecruitmentStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'OPEN': (label: 'Ouvert', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'CLOSED': (label: 'Clôturé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'NEW': (label: 'Nouveau', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'SCREENING': (label: 'Présélection', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'INTERVIEW': (label: 'Entretien', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'TEST': (label: 'Test', bg: Color(0xFFFCE7F3), fg: Color(0xFF9D174D)),
  'OFFER': (label: 'Offre', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'HIRED': (label: 'Recruté', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Écarté', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Libellés d'affectation administrative (RH > Administration).
const Map<String, String> kAdminRoleLabels = <String, String>{
  'DIRECTEUR': 'Directeur',
  'DIRECTEUR_ADJOINT': 'Directeur adjoint',
  'DIRECTEUR_GENERAL': 'Directeur général',
  'PROVISEUR': 'Proviseur',
  'SECRETAIRE': 'Secrétaire',
  'SECRETAIRE_COMPTABLE': 'Secrétaire-comptable',
  'COMPTABLE': 'Comptable',
  'SURVEILLANT': 'Surveillant',
  'CENSEUR': 'Censeur',
  'ECONOME': 'Économe',
  'INTENDANT': 'Intendant',
  'PROMOTEUR': 'Promoteur',
};

/// Libellés de niveau d'affectation (codes staff_admin_assignments).
const Map<String, String> kLevelCodeLabels = <String, String>{
  'MAT': 'Maternelle',
  'PRI': 'Primaire',
  'SEC': 'Secondaire',
  'MAT_PRI': 'Maternelle + Primaire',
  'ALL': 'Tous les niveaux',
};

/// Badge statut générique (fond pastille + texte coloré).
class HrStatusBadge extends StatelessWidget {
  const HrStatusBadge({super.key, required this.label, required this.bg, required this.fg});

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
Widget hrBadge(Map<String, ({String label, Color bg, Color fg})> table, String status) {
  final ({String label, Color bg, Color fg}) b =
      table[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  return HrStatusBadge(label: b.label, bg: b.bg, fg: b.fg);
}

/// En-tête de section — libellé uppercase espacé, comme le web.
class HrSectionHeader extends StatelessWidget {
  const HrSectionHeader({super.key, required this.title, this.trailing});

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
class HrEmptyState extends StatelessWidget {
  const HrEmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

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
class HrCenterLoader extends StatelessWidget {
  const HrCenterLoader({super.key, this.message});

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
class HrStatCard extends StatelessWidget {
  const HrStatCard({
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
class HrFilterRow extends StatelessWidget {
  const HrFilterRow({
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
class HrInfoRow extends StatelessWidget {
  const HrInfoRow({super.key, required this.label, required this.value});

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

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Personnel, RH & Paie — badges statut, helpers
// monnaie, en-têtes de section, états vides, sélecteurs. Réutilisés par les
// 12 onglets (même pattern que le module Examens).
// ═══════════════════════════════════════════════════════════════════════════

/// Identifiants de session enrichis (helpers des onglets).
String? hrTenantId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.id;

String? hrAcademicYearId(WidgetRef ref) =>
    academicYearIdFrom(ref);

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
  'PENDING_SIGNATURE': (label: 'Contrat à signer', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'INACTIVE': (label: 'Inactif', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badges statut période de paie.
const Map<String, ({String label, Color bg, Color fg})> kPayrollStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'OPEN': (label: 'Ouverte', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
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
  'GENERATED': (label: 'Générée', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'SUBMITTED': (label: 'Transmise', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ACCEPTED': (label: 'Acceptée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Rejetée', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Badges pipeline recrutement.
const Map<String, ({String label, Color bg, Color fg})> kRecruitmentStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'OPEN': (label: 'Ouvert', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'CLOSED': (label: 'Clôturé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'NEW': (label: 'Nouveau', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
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
  'MAT_PRI': 'Maternelle / Primaire',
  'ALL': 'Tous les niveaux',
};

/// Libellés des catégories de personnel (staff.roleType — OnboardingWizard web).
const Map<String, String> kRoleTypeLabels = <String, String>{
  'TEACHER': 'Enseignant',
  'ADMIN': 'Administratif',
  'SUPPORT': 'Personnel d\'appui',
  'DIRECTOR': 'Direction',
  'OTHER': 'Autre',
  'PROMOTEUR': 'Promoteur',
};

/// Libellés des types de contrat (CreateContractDto — gabarits web).
const Map<String, String> kContractTypeLabels = <String, String>{
  'CDI': 'CDI',
  'CDD': 'CDD',
  'VACATAIRE': 'Vacataire',
  'STAGE': 'Stage',
  'CONSULTANT': 'Consultant',
  'PRESTATION': 'Prestation de service',
};

/// Libellés du statut contractuel RH Bénin.
const Map<String, String> kStatutContractuelLabels = <String, String>{
  'SALARIE_DECLARE': 'Salarié déclaré',
  'SALARIE_NON_DECLARE': 'Salarié non déclaré',
  'PRESTATAIRE_SERVICE': 'Prestataire de service',
};

/// Libellés des types de résiliation / débauchage.
const Map<String, String> kTerminationTypeLabels = <String, String>{
  'RESIGNATION': 'Démission',
  'DISMISSAL': 'Licenciement',
  'MUTUAL_AGREEMENT': 'Rupture conventionnelle',
  'END_OF_CONTRACT': 'Fin de contrat',
  'OTHER': 'Autre',
};

/// Badges de statut de candidature (HrApplication.status — pipeline web
/// RecruitmentWorkspace) — réutilise les pastilles existantes.
final Map<String, ({String label, Color bg, Color fg})>
    kApplicationStatusBadges = <String, ({String label, Color bg, Color fg})>{
  'NOUVEAU': (
    label: 'Nouveau',
    bg: kRecruitmentStatusBadges['NEW']!.bg,
    fg: kRecruitmentStatusBadges['NEW']!.fg,
  ),
  'EN_COURS': (
    label: 'En cours',
    bg: kRecruitmentStatusBadges['SCREENING']!.bg,
    fg: kRecruitmentStatusBadges['SCREENING']!.fg,
  ),
  'ENTRETIEN': kRecruitmentStatusBadges['INTERVIEW']!,
  'TEST': kRecruitmentStatusBadges['TEST']!,
  'ÉLIGIBLE': (
    label: 'Éligible',
    bg: kRecruitmentStatusBadges['OFFER']!.bg,
    fg: kRecruitmentStatusBadges['OFFER']!.fg,
  ),
  'EMBAUCHÉ': kRecruitmentStatusBadges['HIRED']!,
  'REJETÉ': kRecruitmentStatusBadges['REJECTED']!,
};

/// Badges de statut de contrat (hr/contracts — ContractsWorkspace web).
final Map<String, ({String label, Color bg, Color fg})> kContractStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': kPayrollStatusBadges['DRAFT']!,
  'PENDING': (
    label: 'À signer',
    bg: kStaffStatusBadges['PENDING_SIGNATURE']!.bg,
    fg: kStaffStatusBadges['PENDING_SIGNATURE']!.fg,
  ),
  'ACTIVE': kStaffStatusBadges['ACTIVE']!,
  'TERMINATED': kStaffStatusBadges['TERMINATED']!,
};

/// Libellés des déclarations fiscales (hr/taxes — TaxDashboard web).
const Map<String, String> kTaxTypeLabels = <String, String>{
  'IST': 'IST (Impôt Sur les Traitements et Salaires)',
  'IRPP': 'IRPP',
  'CNSS': 'CNSS (trimestrielle)',
  'AIB': 'AIB',
  'VPS': 'VPS (Vacataires)',
};

/// Libellés des statuts de déclaration fiscale.
final Map<String, ({String label, Color bg, Color fg})> kTaxStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': kPayrollStatusBadges['DRAFT']!,
  'GENERATED': kCnssStatusBadges['GENERATED']!,
  'SUBMITTED': kCnssStatusBadges['SUBMITTED']!,
  'PAID': kPayrollStatusBadges['PAID']!,
  'DECLARED': kCnssStatusBadges['ACCEPTED']!,
  'ACCEPTED': kCnssStatusBadges['ACCEPTED']!,
  'REJECTED': kCnssStatusBadges['REJECTED']!,
};

/// Types d'états financiers (FinancialStatements.tsx web).
const List<({String value, String label})> kStatementTypes =
    <({String value, String label})>[
  (value: 'BILAN_ACTIF', label: 'Bilan — Actif'),
  (value: 'BILAN_PASSIF', label: 'Bilan — Passif'),
  (value: 'COMPTE_RESULTAT', label: 'Compte de résultat'),
  (value: 'TFT', label: 'Tableau de flux de trésorerie'),
];

/// Libellés des types de document de rupture (TerminationPdfService web).
const Map<String, String> kTerminationDocLabels = <String, String>{
  'letter': 'Lettre de licenciement / rupture',
  'certificate': 'Certificat de travail',
  'settlement': 'Reçu pour solde de tout compte',
  'attestation': 'Attestation d\'employeur',
};

/// Mois de l'année (Paie — libellés identiques au backend).
const List<String> kMonthNames = <String>[
  'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
  'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
];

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

// ═══════════════════════════════════════════════════════════════════════════
// Formulaires & actions CRUD partagés (bottom sheets + confirmations).
// Même ergonomie que le web : champs étiquetés, sélecteurs, confirmation
// avant suppression, toasts FR.
// ═══════════════════════════════════════════════════════════════════════════

/// Toast FR — succès (par défaut) ou erreur.
void hrToast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? HelmPalette.crimson600 : null,
  ));
}

/// Confirmation avant une action sensible (suppression, résiliation…).
Future<bool> hrConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirmer',
  bool danger = false,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HelmRadius.dialog),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w800,
          color: HelmPalette.navy900,
        ),
      ),
      content: Text(
        message,
        style: const TextStyle(
          fontSize: 12.5,
          color: HelmPalette.graphite700,
          height: 1.5,
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: danger ? HelmPalette.crimson600 : HelmPalette.navySite,
            textStyle: const TextStyle(fontWeight: FontWeight.w800),
          ),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Ouvre une feuille de saisie (radius [HelmRadius.sheet], fond blanc).
/// ⭐ useSafeArea — la sheet ne passe plus sous la barre de statut.
Future<T?> hrShowSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool scrollControlled = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: scrollControlled,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
    ),
    builder: builder,
  );
}

/// Coquille de feuille CRUD : titre, sous-titre, contenu scrollable,
/// bouton de soumission [GradientButton] en bas (états loading).
class HrSheetShell extends StatelessWidget {
  const HrSheetShell({
    super.key,
    required this.title,
    required this.children,
    required this.submitLabel,
    required this.onSubmit,
    this.subtitle,
    this.submitIcon,
    this.loading = false,
    this.footerExtras,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String submitLabel;
  final IconData? submitIcon;
  final VoidCallback onSubmit;
  final bool loading;
  final Widget? footerExtras;

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        if (subtitle != null) ...<Widget>[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!,
                            style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: HelmPalette.graphite500,
                    tooltip: 'Fermer',
                  ),
                ],
              ),
              const Divider(color: HelmPalette.borderLight, height: 20),
              ...children,
              const SizedBox(height: 18),
              if (footerExtras != null) ...<Widget>[footerExtras!, const SizedBox(height: 10)],
              GradientButton(
                label: submitLabel,
                icon: submitIcon,
                loading: loading,
                onPressed: loading ? null : onSubmit,
              ),
            ],
        ),
        ),
      ),
    );
  }
}

/// Champ texte étiqueté (label uppercase compact + TextField bordé).
class HrField extends StatelessWidget {
  const HrField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.maxLines = 1,
    this.enabled = true,
    this.prefixIcon,
    this.suffix,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final int maxLines;
  final bool enabled;
  final IconData? prefixIcon;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            keyboardType: keyboardType,
            maxLines: maxLines,
            enabled: enabled,
            style: const TextStyle(fontSize: 13, color: HelmPalette.graphite900),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(fontSize: 12, color: HelmPalette.borderInput),
              prefixIcon: prefixIcon != null
                  ? Icon(prefixIcon, size: 17, color: HelmPalette.graphite500)
                  : null,
              suffixIcon: suffix,
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide:
                    const BorderSide(color: HelmPalette.borderLight),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Champ date étiqueté — sélecteur natif habillé aux couleurs Helm.
class HrDateField extends StatelessWidget {
  const HrDateField({
    super.key,
    required this.label,
    required this.controller,
    this.initialDate,
  });

  final String label;
  final TextEditingController controller;
  final DateTime? initialDate;

  Future<void> _pick(BuildContext context) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (BuildContext c, Widget? child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: Theme.of(c)
              .colorScheme
              .copyWith(primary: HelmPalette.navySite),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      controller.text = picked.toIso8601String().substring(0, 10);
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrField(
      label: label,
      controller: controller,
      hint: 'AAAA-MM-JJ',
      prefixIcon: Icons.calendar_today_outlined,
      suffix: GestureDetector(
        onTap: () => _pick(context),
        child: const Padding(
          padding: EdgeInsets.only(right: 10),
          child: Icon(Icons.expand_more, size: 18, color: HelmPalette.graphite500),
        ),
      ),
    );
  }
}

/// Champ sélecteur étiqueté — options (id, label).
class HrSelectField extends StatelessWidget {
  const HrSelectField({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.emptyLabel = '— Aucune option —',
  });

  final String label;
  final List<(String, String)> options;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(HelmRadius.field),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: options.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      emptyLabel,
                      style: const TextStyle(
                          fontSize: 12, color: HelmPalette.graphite500),
                    ),
                  )
                : DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      // Repli : une valeur hors catalogue (donnée serveur
                      // historique) ne doit jamais faire planter le sélecteur.
                      value: options.any(((String, String) o) => o.$1 == value)
                          ? value
                          : null,
                      isExpanded: true,
                      icon: const Icon(Icons.expand_more,
                          size: 18, color: HelmPalette.graphite500),
                      dropdownColor: Colors.white,
                      style: const TextStyle(
                          fontSize: 13, color: HelmPalette.graphite900),
                      items: options
                          .map(((String, String) o) => DropdownMenuItem<String>(
                                value: o.$1,
                                child: Text(
                                  o.$2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ))
                          .toList(),
                      onChanged: onChanged,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Bouton d'action compact d'une fiche (icône + libellé, contour).
class HrActionChip extends StatelessWidget {
  const HrActionChip({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color accent = danger ? HelmPalette.crimson600 : HelmPalette.navySite;
    return Material(
      color: danger ? accent.withValues(alpha: 0.06) : HelmPalette.navySite.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(HelmRadius.chip),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HelmRadius.chip),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13.5, color: accent),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: accent,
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
// SÉPARATION PAR NIVEAU SCOLAIRE — Module RH (miroir EXACT du web
// level-separation.tsx, retour promoteur 2026-11-26 réclamé en mobile le
// 21/12 : « tu as tout mélangé, il faut exactement la même séparation »).
//
// Si l'école est MIXTE (niveaux maternel/primaire ET secondaire activés),
// tous les espaces RH séparent le personnel :
//   • « Personnel Maternelle / Primaire » (émeraude) d'un côté ;
//   • « Personnel du Secondaire » (bleu Academia) de l'autre.
// La catégorie d'un membre vient de (dans l'ordre) : schoolLevel (name/code),
// département RH (« Département Secondaire »…), poste (« … du secondaire »).
// Un membre sans niveau détecté reste côté Maternelle & Primaire (personnel
// administratif transverse) — règle web conservée.
// ═══════════════════════════════════════════════════════════════════════════

enum HrLevelCategory { maternelPrimaire, secondaire }

/// Codes des niveaux ACTIVÉS de l'école (GET /school-levels) — cache module.
List<String>? _hrEnabledLevelCodesCache;

/// Charge (une fois par session) les codes des niveaux activés.
/// [dio] vient de `ref.read(apiClientProvider).dio` côté appelant.
Future<List<String>> hrLoadEnabledLevelCodes(Dio dio) async {
  final List<String>? cached = _hrEnabledLevelCodesCache;
  if (cached != null) return cached;
  try {
    final dynamic res = await dio.get<dynamic>('/school-levels');
    final dynamic data = res.data;
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
    final List<String> codes = list
        .whereType<Map<String, dynamic>>()
        .map<String>((Map<String, dynamic> l) =>
            '${l['code'] ?? l['name'] ?? ''}')
        .where((String c) => c.isNotEmpty)
        .toList();
    _hrEnabledLevelCodesCache = codes;
    return codes;
  } catch (_) {
    return const <String>[];
  }
}

/// Le niveau secondaire est-il activé ET l'école est-elle mixte
/// (maternel/primaire + secondaire) ? Condition d'affichage de la séparation
/// (identique au hook web useSecondaryLevelEnabled).
bool hrSecondaryLevelEnabled(Iterable<String> codes) {
  final bool hasSecondary =
      codes.any((String c) => RegExp(r'SECOND|COLLEGE|LYCEE', caseSensitive: false).hasMatch(c));
  final bool hasMatPri =
      codes.any((String c) => RegExp(r'MATERN|PRIMA', caseSensitive: false).hasMatch(c));
  return hasSecondary && hasMatPri;
}

/// Catégorie de niveau d'un membre du personnel — miroir web
/// staffLevelCategory : schoolLevel (name/code) → département → poste.
HrLevelCategory hrStaffLevelCategory({
  String? schoolLevelName,
  String? schoolLevelCode,
  String? department,
  String? position,
}) {
  final String raw = <String>[
    schoolLevelName ?? '',
    schoolLevelCode ?? '',
    department ?? '',
    position ?? '',
  ].join(' ').toUpperCase();
  if (raw.contains('SECOND') ||
      raw.contains('COLLÈGE') ||
      raw.contains('COLLEGE') ||
      raw.contains('LYCÉE') ||
      raw.contains('LYCEE')) {
    return HrLevelCategory.secondaire;
  }
  return HrLevelCategory.maternelPrimaire;
}

/// Catégorie d'une fiche [HrStaff] (wrappers de confort).
HrLevelCategory hrStaffCategoryOf(dynamic staff) {
  return hrStaffLevelCategory(
    schoolLevelName: staff?.schoolLevelName,
    schoolLevelCode: staff?.schoolLevelCode,
    department: staff?.department,
    position: staff?.position,
  );
}

/// Sépare une liste en deux groupes de niveau (ordre conservé dans chacun) —
/// miroir web splitByLevel.
({List<T> maternelPrimaire, List<T> secondaire}) hrSplitByLevel<T>(
  List<T> items,
  HrLevelCategory Function(T item) categoryOf,
) {
  final List<T> maternelPrimaire = <T>[];
  final List<T> secondaire = <T>[];
  for (final T item in items) {
    if (categoryOf(item) == HrLevelCategory.secondaire) {
      secondaire.add(item);
    } else {
      maternelPrimaire.add(item);
    }
  }
  return (maternelPrimaire: maternelPrimaire, secondaire: secondaire);
}

/// Bandeau de section « Maternelle / Primaire » ou « Secondaire » — même
/// palette que le corps enseignant web : émeraude maternel-primaire,
/// bleu Academia (#1A2BA6) secondaire, traits fins de part et d'autre.
class HrLevelSectionHeader extends StatelessWidget {
  const HrLevelSectionHeader({
    super.key,
    required this.category,
    required this.count,
  });

  final HrLevelCategory category;
  final int count;

  @override
  Widget build(BuildContext context) {
    final bool isSecondary = category == HrLevelCategory.secondaire;
    final Color pillText =
        isSecondary ? const Color(0xFF1A2BA6) : const Color(0xFF047857);
    final Color pillBg = isSecondary
        ? const Color(0xFFEFF6FF)
        : const Color(0xFFECFDF5);
    final Color pillBorder =
        isSecondary ? const Color(0xFFBFDBFE) : const Color(0xFFA7F3D0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Expanded(child: Container(height: 1, color: HelmPalette.borderLight)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: pillBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  isSecondary ? Icons.school_outlined : Icons.child_care_outlined,
                  size: 15,
                  color: pillText,
                ),
                const SizedBox(width: 6),
                Text(
                  isSecondary
                      ? 'Personnel du Secondaire'
                      : 'Personnel Maternelle / Primaire',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: pillText,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '($count)',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: pillText.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: Container(height: 1, color: HelmPalette.borderLight)),
        ],
      ),
    );
  }
}

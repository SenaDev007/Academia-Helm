import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Kit UI partagé du module Élèves & Scolarité.
//
// Tous les onglets (dashboard, admissions, inscriptions, listes, mouvements)
// partagent : badges, mini-stats, titres de section, états vides, dialogs de
// confirmation/saisie, bottom-sheet de lien PDF et le tableau responsif
// « WebTable » — qui restitue EXACTEMENT les colonnes des tableaux web
// (en-têtes gris uppercase, cellules aérées px-6/py-3, zébrures hover) sur
// tablette/desktop, et des cartes lisibles sur smartphone.
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat kDate = DateFormat('dd/MM/yyyy');
final DateFormat kDateTime = DateFormat('dd/MM/yyyy HH:mm');
final NumberFormat kNum = NumberFormat.decimalPattern('fr');

String fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : kDate.format(d);
}

String fmtDateTime(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : kDateTime.format(d);
}

String cap(String v) =>
    v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1).toLowerCase()}';

// ─────────────────────────────────────────────────────────────────────────────
// Badges statut — mappings exacts du web
// ─────────────────────────────────────────────────────────────────────────────

/// Statuts d'inscription (`EnrollmentsContent.tsx` §2.3).
const Map<String, ({String label, Color bg, Color fg})> kEnrollmentBadges =
    <String, ({String label, Color bg, Color fg})>{
  'ACTIVE': (label: 'Inscrit', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ADMITTED': (label: 'Admis', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'PRE_REGISTERED': (label: 'Pré-inscrit', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'RE_ENROLLED': (label: 'Réinscrit', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'PROMOTED': (label: 'Promu', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'PENDING': (label: 'En attente', bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412)),
  'TRANSFERRED': (label: 'Transféré', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'WITHDRAWN': (label: 'Abandon', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'ARCHIVED': (label: 'Archivé', bg: Color(0xFFE2E8F0), fg: Color(0xFF334155)),
  'EXCLUDED': (label: 'Exclu', bg: Color(0xFFFEE2E2), fg: Color(0xFF991B1B)),
};

/// Statuts d'admission (`AdmissionsContent.tsx` §2.2).
const Map<String, ({String label, Color bg, Color fg})> kAdmissionBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PENDING': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'SUBMITTED': (label: 'Soumis', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'UNDER_REVIEW': (label: 'En examen', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ACCEPTED': (label: 'Accepté', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Refusé', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'WAITLISTED': (label: 'Liste attente', bg: Color(0xFFEDE9FE), fg: Color(0xFF5B21B6)),
  'DOCS_MISSING': (label: 'Docs manquants', bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412)),
  'CONVERTED': (label: 'Inscrit', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'CANCELLED': (label: 'Annulé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

Widget statusBadge(String status,
    {Map<String, ({String label, Color bg, Color fg})>? map}) {
  final Map<String, ({String label, Color bg, Color fg})> m =
      map ?? kEnrollmentBadges;
  final ({String label, Color bg, Color fg})? badge = m[status];
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
    decoration: BoxDecoration(
      color: badge?.bg ?? const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      badge?.label ?? (status.isEmpty ? '—' : status),
      style: TextStyle(
        fontSize: 9.5,
        fontWeight: FontWeight.w800,
        color: badge?.fg ?? HelmPalette.graphite700,
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Titre de section, mini-stat, état vide — répliques des blocs web
// ─────────────────────────────────────────────────────────────────────────────

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.icon});

  final String title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(width: 3, height: 14, color: HelmPalette.navy700),
        const SizedBox(width: 8),
        if (icon != null) ...<Widget>[
          Icon(icon, size: 14, color: HelmPalette.navy700),
          const SizedBox(width: 6),
        ],
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
      ],
    );
  }
}

class MiniStat extends StatelessWidget {
  const MiniStat(this.label, this.value, this.color, this.bg, {this.suffix});

  final String label;
  final String value;
  final Color color;
  final Color bg;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: color.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              suffix == null ? value : '$value$suffix',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: color,
                letterSpacing: -0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// MiniStat avec valeur entière (formattée fr-FR comme le web).
MiniStat miniStatNum(String label, int value, Color color, Color bg,
        {String? suffix}) =>
    MiniStat(label, kNum.format(value), color, bg, suffix: suffix);

class EmptyState extends StatelessWidget {
  const EmptyState({required this.message, this.icon, super.key});

  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon ?? Icons.folder_open_outlined,
              size: 32, color: HelmPalette.borderInput),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: HelmPalette.graphite500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WebTable — VRAI TABLEAU, identique à la version web (retour promoteur
// 2026-12-12 : « Je veux de vrais tableaux, exactement comme au niveau de la
// version web. Et le tableau doit être scrollable sur la verticale comme sur
// l'horizontale. Je ne veux pas des cartes. »)
//
//  • DataTable RÉEL sur tous les écrans (smartphone inclus) — plus AUCUN
//    mode « cartes » : vraies colonnes, vraies lignes, en-tête gris
//    uppercase (bg slate-50), cellules aérées, bordures subtiles.
//  • Scroll HORIZONTAL : SingleChildScrollView → la table prend sa largeur
//    naturelle (min-w-max du web) ; scroll VERTICAL : le scroll de la page.
//  • Largeur minimum = largeur de l'écran (min-w-full du web) → aucune
//    table rétrécie sur smartphone.
// ─────────────────────────────────────────────────────────────────────────────

class HelmColumn {
  const HelmColumn(this.label, {this.numeric = false});
  final String label;
  final bool numeric;
}

class HelmRowData {
  const HelmRowData(
      {required this.cells, this.onTap, this.showCheckbox = true});
  /// Un widget par colonne (même ordre que `columns`).
  final List<Widget> cells;
  final VoidCallback? onTap;

  /// ⭐ 2026-12-12 (retour promoteur) — quand la ligne dessine déjà SA propre
  ///    case à cocher manuelle (ex. colonne « Sélect. »), mettre false ici :
  ///    la ligne n'utilise plus `onSelectChanged` (qui fait rendre un checkbox
  ///    natif par DataTable → DEUX colonnes de checkboxes à l'écran), le tap
  ///    est délégué aux DataCell.onTap.
  final bool showCheckbox;
}

class WebTable extends StatelessWidget {
  const WebTable({
    super.key,
    required this.columns,
    required this.rows,
    this.emptyMessage,
  });

  final List<HelmColumn> columns;
  final List<HelmRowData> rows;
  final String? emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return EmptyState(message: emptyMessage ?? 'Aucune donnée');
    }
    // ⭐ VRAI TABLEAU sur TOUS les écrans (parité web stricte) :
    //    scroll horizontal natif + largeur minimum = écran (min-w-full)
    //    + PINCH-TO-ZOOM local du tableau (ZoomableTable).
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        return ZoomableTable(child: _buildTable(c.maxWidth));
      },
    );
  }

  Widget _buildTable(double viewportWidth) {
    final List<DataColumn> dataColumns = columns
        .map((HelmColumn c) => DataColumn(
              label: Expanded(
                child: Text(
                  c.label.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite500,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              numeric: c.numeric,
            ))
        .toList();

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 1180, minWidth: viewportWidth),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowColor:
                  WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              headingRowHeight: 42,
              dataRowMinHeight: 48,
              dataRowMaxHeight: 72,
              columnSpacing: 22,
              horizontalMargin: 14,
              dividerThickness: 0.6,
              border: TableBorder.all(
                color: HelmPalette.borderLight.withValues(alpha: 0.55),
                width: 0.6,
                borderRadius: BorderRadius.circular(14),
              ),
              columns: dataColumns,
              rows: rows.map((HelmRowData r) {
                // ⭐ Ligne avec case à cocher MANUELLE (showCheckbox: false) :
                //    pas de `onSelectChanged` (sinon DataTable ajoute SA
                //    propre colonne checkbox) — le tap passe aux DataCell.
                final bool useCellTap = r.onTap != null && !r.showCheckbox;
                return DataRow(
                  onSelectChanged: useCellTap
                      ? null
                      : (r.onTap == null ? null : (bool? _) => r.onTap!()),
                  cells: r.cells
                      .map((Widget cell) => DataCell(
                            cell,
                            onTap: useCellTap ? r.onTap : null,
                          ))
                      .toList(),
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Boutons et champs réutilisables (style web)
// ─────────────────────────────────────────────────────────────────────────────

class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color,
    this.bg,
    this.border,
    this.compact = false,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? color;
  final Color? bg;
  final Color? border;
  final bool compact;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final Color fg = color ?? HelmPalette.navySite;
    final bool enabled = onPressed != null;
    return Material(
      color: enabled ? (bg ?? fg.withValues(alpha: 0.10)) : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(compact ? 9 : 11),
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: BorderRadius.circular(compact ? 9 : 11),
        child: Container(
          // ⭐ 2026-12-12 (retour promoteur) — les libellés ne doivent JAMAIS
          //    toucher les bords du bouton : padding horizontal renforcé
          //    (12/16) + gap icône-texte 7, comme les px-3.5/px-4 du web.
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 16, vertical: compact ? 7 : 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(compact ? 9 : 11),
            border: Border.all(
              color: border ?? (bg ?? fg.withValues(alpha: 0.18)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (isLoading)
                SizedBox(
                  width: compact ? 12 : 14,
                  height: compact ? 12 : 14,
                  child: const CircularProgressIndicator(strokeWidth: 2),
                )
              else if (icon != null) ...<Widget>[
                Icon(icon,
                    size: compact ? 13 : 15,
                    color: enabled ? fg : HelmPalette.borderInput),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 12,
                    fontWeight: FontWeight.w700,
                    color: enabled ? fg : HelmPalette.graphite500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bouton plein (action principale — bleu #2563EB comme le web).
class SolidButton extends StatelessWidget {
  const SolidButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color = HelmPalette.navy600,
    this.isLoading = false,
    this.height = 44,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color color;
  final bool isLoading;
  final double height;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: GradientButton(
        label: label,
        icon: icon,
        height: height,
        onPressed: enabled && !isLoading ? onPressed : () {},
      ),
    );
  }
}

/// Champ texte / date stylisé comme le web (fond slate-50, bord slate-200).
class HelmField extends StatelessWidget {
  const HelmField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.keyboardType,
    this.maxLines = 1,
    this.validator,
    this.suffixIcon,
    this.readOnly = false,
    this.onTap,
    this.enabled = true,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final TextInputType? keyboardType;
  final int maxLines;
  final String? Function(String?)? validator;
  final Widget? suffixIcon;
  final bool readOnly;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 5),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          validator: validator,
          readOnly: readOnly,
          onTap: onTap,
          enabled: enabled,
          style: const TextStyle(
            fontSize: 13,
            color: HelmPalette.navy900,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
                fontSize: 12, color: HelmPalette.borderInput),
            filled: true,
            fillColor: enabled ? const Color(0xFFF8FAFC) : const Color(0xFFF1F5F9),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            suffixIcon: suffixIcon,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.borderInput),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.navy600, width: 1.4),
            ),
            disabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: HelmPalette.borderLight),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sélecteur générique (équivalent des <select> web).
class HelmSelect extends StatelessWidget {
  const HelmSelect({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final List<({String value, String label})> items;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: 5),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: enabled ? const Color(0xFFF8FAFC) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: AbsorbPointer(
            absorbing: !enabled,
            child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.expand_more,
                  size: 18, color: HelmPalette.graphite500),
              borderRadius: BorderRadius.circular(12),
              items: items
                  .map((x) => DropdownMenuItem<String>(
                        value: x.value,
                        child: Text(
                          x.label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ))
                  .toList(),
              onChanged: enabled ? onChanged : null,
            ),
          ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Dialogs utilitaires — répliques des ConfirmModal / prompts web
// ─────────────────────────────────────────────────────────────────────────────

/// ConfirmModal web : titre, message, bouton de confirmation coloré.
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirmer',
  String cancelLabel = 'Annuler',
  Color confirmColor = const Color(0xFFDC2626),
  IconData? icon,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 20, color: confirmColor),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 15.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      content: Text(message,
          style: const TextStyle(fontSize: 13, height: 1.5)),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(cancelLabel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: TextButton.styleFrom(foregroundColor: confirmColor),
          child: Text(confirmLabel,
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Bottom-sheet lien PDF/Excel — pattern établi de l'app mobile
/// (examen-réception, ma-paie) : le binaire est produit par le web ;
/// on copie le lien BFF à ouvrir dans un navigateur connecté.
void openWebLinkSheet(
  BuildContext context, {
  required String title,
  required String url,
  String hint =
      'Le document s\'ouvre dans un navigateur connecté à la plateforme web. Copiez le lien ci-dessous.',
}) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext ctx) => Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              )),
          const SizedBox(height: 8),
          Text(hint,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: HelmPalette.graphite500,
              )),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(url,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontFamily: 'monospace',
                  color: HelmPalette.graphite700,
                )),
          ),
          const SizedBox(height: 12),
          GradientButton(
            label: 'Copier le lien',
            icon: Icons.copy_outlined,
            height: 42,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (ctx.mounted) Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Lien copié — collez-le dans un navigateur '
                    'connecté à la plateforme web.',
                    style: TextStyle(fontSize: 12.5)),
              ));
            },
          ),
        ],
      ),
    ),
  );
}

/// SnackBar succès — réplique des toasts « ✅ » du web.
void showSuccess(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message, style: const TextStyle(fontSize: 12.5)),
    backgroundColor: const Color(0xFF166534),
    behavior: SnackBarBehavior.floating,
  ));
}

/// SnackBar erreur — réplique des toasts « Erreur » du web.
void showError(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message, style: const TextStyle(fontSize: 12.5)),
    backgroundColor: const Color(0xFF9F1239),
    behavior: SnackBarBehavior.floating,
  ));
}

/// Chip filtre (réplique des filter tabs du web, avec compteur).
class FilterChip2 extends StatelessWidget {
  const FilterChip2({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navy600 : Colors.white,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active
                  ? HelmPalette.navy600
                  : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
              if (count != null && count! > 0) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: active
                        ? Colors.white.withValues(alpha: 0.25)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    kNum.format(count),
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: active ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Barre de pagination réutilisée par les onglets paginés côté serveur.
class PagerBar extends StatelessWidget {
  const PagerBar({
    super.key,
    required this.page,
    required this.totalPages,
    required this.onPrev,
    required this.onNext,
    this.total,
  });

  final int page;
  final int totalPages;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final int? total;

  @override
  Widget build(BuildContext context) {
    if (totalPages <= 1) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _PageButton(
          icon: Icons.chevron_left,
          enabled: page > 1,
          onTap: onPrev,
        ),
        const SizedBox(width: 10),
        Text(
          total == null
              ? '$page / $totalPages'
              : '${kNum.format(total)} élève(s) · page $page/$totalPages',
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: HelmPalette.graphite700,
          ),
        ),
        const SizedBox(width: 10),
        _PageButton(
          icon: Icons.chevron_right,
          enabled: page < totalPages,
          onTap: onNext,
        ),
      ],
    );
  }
}

class _PageButton extends StatelessWidget {
  const _PageButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? Colors.white : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 36,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: enabled ? HelmPalette.borderInput : HelmPalette.borderLight,
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: enabled ? HelmPalette.navySite : HelmPalette.borderInput,
          ),
        ),
      ),
    );
  }
}

/// Avatar initiales (réplique du StudentAvatar web).
class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({super.key, required this.name, this.size = 36});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final List<String> parts =
        name.split(RegExp(r'\s+')).where((String p) => p.isNotEmpty).toList();
    final String a = parts.isNotEmpty ? parts[0][0] : '';
    final String b = parts.length > 1 ? parts[parts.length - 1][0] : '';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            HelmPalette.navySite.withValues(alpha: 0.10),
            HelmPalette.navySite.withValues(alpha: 0.05),
          ],
        ),
        borderRadius: BorderRadius.circular(size / 2),
      ),
      child: Text(
        (a + b).toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.30,
          fontWeight: FontWeight.w800,
          color: HelmPalette.navySite,
        ),
      ),
    );
  }
}

/// Champ de recherche stylisé web (fond slate-50 + icône).
/// ⭐ 2026-12-12 (retour promoteur) — plus d'effet « boîte dans la boîte » :
///    le champ reprend EXACTEMENT le style de l'input web (bg-slate-50,
///    border-slate-200, rounded-lg) qui vit DANS la carte blanche de la
///    toolbar — il ne s'affiche plus comme un conteneur blanc distinct.
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderInput),
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          icon: const Icon(Icons.search, size: 18, color: HelmPalette.graphite500),
          hintText: hint,
          hintStyle:
              const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}

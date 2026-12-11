import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Examens — badges statut, en-têtes de section,
// états vides, chips de période/classe. Réutilisés par les 15 onglets.
// ═══════════════════════════════════════════════════════════════════════════

/// Année scolaire courante — helpers des onglets. Prend un `WidgetRef`
/// (contexte des ConsumerStatefulWidget des onglets).
/// ⭐ 2026-12-12 — CONTEXTE GLOBAL « année scolaire » (miroir
///    AcademicYearContext web) : année active du tenant résolue au login et
///    injectée en header sur toutes les requêtes. Repli : année enrichie du
///    tenant. (Avant : tenant.academicYearId souvent null au login SCHOOL →
///    « Aucune année académique active » dans tous les onglets.)
String? examsAcademicYearId(WidgetRef ref) {
  final AcademicYearState ys = ref.read(academicYearProvider);
  final String? global = ys.yearId;
  if (global != null && global.isNotEmpty) return global;
  return ref.read(authControllerProvider).tenant?.academicYearId;
}

/// Badges statut d'évaluation — mapping exact du web (sub-modules exams).
const Map<String, ({String label, Color bg, Color fg})> kEvalStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'PLANNED': (label: 'Planifié', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'OPEN_FOR_GRADING': (label: 'En saisie', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'SUBMITTED': (label: 'Soumis', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'LOCKED': (label: 'Verrouillé', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'CANCELLED': (label: 'Annulé', bg: Color(0xFFFEE2E2), fg: Color(0xFF991B1B)),
};

/// Badges workflow bulletins — libellés exacts du WorkflowBar web.
const Map<String, ({String label, Color bg, Color fg})> kWorkflowBadges =
    <String, ({String label, Color bg, Color fg})>{
  'NONE': (label: 'Aucun bulletin', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'DIRECTOR_SIGNED': (label: 'Signé Directeur', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'TEACHER_DISTRIBUTED': (label: 'Chez l\u2019enseignant', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'TEACHER_SIGNED': (label: 'Signé Enseignant', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'TEACHER_RETURNED': (label: 'Renvoyé au directeur', bg: Color(0xFFFFFBEB), fg: Color(0xFFB45309)),
  'PARENT_SENT': (label: 'Envoyés aux parents', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'BLOCKED': (label: 'Bloqués (scolarité)', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Badge statut générique (fond pastille + texte coloré).
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.label, required this.bg, required this.fg});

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

/// Badge statut d'évaluation (fallback gris si statut inconnu).
Widget evalStatusBadge(String status) {
  final ({String label, Color bg, Color fg}) b =
      kEvalStatusBadges[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  return StatusBadge(label: b.label, bg: b.bg, fg: b.fg);
}

/// En-tête de section — libellé uppercase espacé, comme le web
/// (« Liste des Évaluations », « Effectifs par classe »…).
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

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

/// État vide — icône + message, aligné sur les états vides du web.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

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
class CenterLoader extends StatelessWidget {
  const CenterLoader({super.key, this.message});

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

/// Rangée sélecteur « Label : [chip] [chip] … » — filtres de classe/période
/// identiques aux sélecteurs du web.
class FilterRow extends StatelessWidget {
  const FilterRow({
    super.key,
    required this.label,
    required this.options,
    required this.selectedId,
    required this.onSelect,
    this.idOf,
    this.labelOf,
  });

  final String label;
  final List<dynamic> options;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final String Function(dynamic option)? idOf;
  final String Function(dynamic option)? labelOf;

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
              final dynamic opt = options[i];
              final String id = idOf?.call(opt) ?? (opt is Map ? '${opt['id']}' : '$opt');
              final String lbl =
                  labelOf?.call(opt) ?? (opt is Map ? '${opt['name']}' : '$opt');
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

/// Carte statistique compacte (KPIs du Tableau de bord).
class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;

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
        ],
      ),
    );
  }
}

/// Petit bouton d'action secondaire (Ouvrir / Valider / Annuler…).
class MiniActionButton extends StatelessWidget {
  const MiniActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color = HelmPalette.navySite,
    this.filled = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? color : Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: filled ? color : color.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 13, color: filled ? Colors.white : color),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: filled ? Colors.white : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-12-11 — Groupe de présence UNIFORME [P][A][M][⚙] — miroir exact de
// la colonne « Présence » web (GradingSheet) :
//   · P = présent (émeraude) ; A = absent (rouge) ; M = malade (violet) ;
//     ⚙ = « Détailler la présence par matière ».
// Les 4 boutons ont la MÊME taille (34 px) et le même style — plus aucun
// bouton tronqué / divisé en deux, le ⚙ est aussi visible que les autres.
// ⭐ 2026-12-11 — Partagé par la Saisie des notes ET le Rattrapage : les deux
// tableaux sont désormais STRICTEMENT identiques (même widget, même design).
// ─────────────────────────────────────────────────────────────────────────────
class ExamPresenceButtonGroup extends StatelessWidget {
  const ExamPresenceButtonGroup({
    super.key,
    required this.status,
    required this.locked,
    required this.onPresent,
    required this.onAbsent,
    required this.onSick,
    required this.onOpenPresence,
    this.tooltipPresent = 'Présent (toutes matières)',
    this.tooltipAbsent = 'Absent (toutes matières)',
    this.tooltipSick = 'Malade (toutes matières)',
    this.tooltipPresence = 'Détailler la présence par matière',
  });

  /// 'PRESENT' · 'ABSENT' · 'SICK' (malade)
  final String status;
  final bool locked;
  final VoidCallback onPresent;
  final VoidCallback onAbsent;
  final VoidCallback onSick;
  final VoidCallback onOpenPresence;
  final String tooltipPresent;
  final String tooltipAbsent;
  final String tooltipSick;
  final String tooltipPresence;

  static const Color _emerald = Color(0xFF059669);
  static const Color _red = Color(0xFFDC2626);
  static const Color _violet = Color(0xFF7C3AED);

  Widget _letterButton({
    required String label,
    required bool active,
    required Color activeColor,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 34,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? activeColor : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active ? activeColor : const Color(0xFFE2E8F0),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : HelmPalette.graphite500,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isAbsent = status == 'ABSENT';
    final bool isSick = status == 'SICK';
    final bool isPresent = status == 'PRESENT';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _letterButton(
          label: 'P',
          active: isPresent,
          activeColor: _emerald,
          tooltip: tooltipPresent,
          onTap: locked ? null : onPresent,
        ),
        const SizedBox(width: 4),
        _letterButton(
          label: 'A',
          active: isAbsent,
          activeColor: _red,
          tooltip: tooltipAbsent,
          onTap: locked ? null : onAbsent,
        ),
        const SizedBox(width: 4),
        _letterButton(
          label: 'M',
          active: isSick,
          activeColor: _violet,
          tooltip: tooltipSick,
          onTap: locked ? null : onSick,
        ),
        const SizedBox(width: 4),
        // ⚙ « Détailler la présence par matière » — MÊME taille que P/A/M,
        // toujours visible (miroir du bouton Settings2 web). FIX 2026-12-12 :
        // pictogramme plus grand et plus contrasté — le promoteur ne
        // distinguait pas le bouton (« on ne voit rien dessus »).
        Tooltip(
          message: tooltipPresence,
          child: InkWell(
            onTap: onOpenPresence,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 34,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF94A3B8)),
              ),
              child: const Icon(
                // ⭐ 2026-12-11 — icône ⚙ ENGRENAGE bien visible (retour
                // promoteur : « aucun indicatif sur le bouton, on ne sait même
                // pas si un bouton est là ») : Icons.tune (curseurs fins,
                // gris pâle) → Icons.settings_outlined, plus grand et plus
                // foncé, MÊME boîte que P/A/M (34×32) — miroir Settings2 web.
                Icons.settings_outlined,
                size: 17,
                color: HelmPalette.navy900,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import 'exams_repository.dart'; // ⭐ FIX 2026-12-12 : ExamEvaluation/ExamPeriod (analyse bloquée)

// ⭐ Portée du module (niveau scolaire + piste) — utilisée par les cartes
//    d'étapes partagées GradingPeriodCard / GradingClassCard.
import 'exams_repository.dart';
import 'exams_scope.dart';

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

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-12-15 — FORMATAGE DES DATES DU MODULE (défense en profondeur).
// CAUSE RACINE des « pages grises » (évaluations, saisie des notes,
// validation, rattrapage) : DateFormat(pattern, 'fr') lève LocaleDataException
// quand initializeDateFormatting() n'a pas été appelé (corrigé dans main.dart).
// Ces helpers garantissent que plus JAMAIS un problème de locale intl ne
// pourra effacer un onglet entier : en cas d'échec du formatage localisé,
// repli sûr sur le motif sans locale (toujours disponible).
// ─────────────────────────────────────────────────────────────────────────────

/// Date localisée selon la piste : FR « 5 janv. 2027 » / EN « Jan 5, 2027 ».
/// Repli sûr : DateFormat('dd/MM/yyyy') (locale par défaut, sans données).
String examDayFormat(DateTime d, {required bool isEN}) {
  try {
    return isEN
        ? DateFormat('MMM d, yyyy', 'en_US').format(d)
        : DateFormat('d MMM yyyy', 'fr').format(d);
  } catch (_) {
    return DateFormat('dd/MM/yyyy').format(d);
  }
}

/// Intervalle de dates d'une session, localisé :
/// FR « Le X » / « Du X au Y » · EN « On X » / « From X to Y ».
/// `sd` null → « Date non définie » / « Date not set ».
String examDateRange(DateTime? sd, DateTime? ed, {required bool isEN}) {
  if (sd == null) return isEN ? 'Date not set' : 'Date non définie';
  final String fs = examDayFormat(sd, isEN: isEN);
  final bool sameDay = ed != null &&
      sd.year == ed.year && sd.month == ed.month && sd.day == ed.day;
  if (sameDay || ed == null) {
    return isEN ? 'On $fs' : 'Le $fs';
  }
  final String fe = examDayFormat(ed, isEN: isEN);
  return isEN ? 'From $fs to $fe' : 'Du $fs au $fe';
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

/// Badges workflow bulletins — ⭐ 2026-12-18 (I2) : workflow simplifié en
/// 3 états (Brouillon → Prêt à être envoyé aux parents → Envoyé parents) ;
/// les statuts historiques TEACHER_*/DIRECTOR_SIGNED s'affichent « Prêt ».
const Map<String, ({String label, Color bg, Color fg})> kWorkflowBadges =
    <String, ({String label, Color bg, Color fg})>{
  'NONE': (label: 'Aucun bulletin', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'READY': (label: 'Prêt à être envoyé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'DIRECTOR_SIGNED': (label: 'Prêt à être envoyé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'TEACHER_DISTRIBUTED': (label: 'Prêt à être envoyé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'TEACHER_SIGNED': (label: 'Prêt à être envoyé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'TEACHER_RETURNED': (label: 'Prêt à être envoyé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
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
// ⭐ 2026-12-11 — Groupe de présence UNIFORME [P][A][M][D] — miroir exact de
// la colonne « Présence » web (GradingSheet) :
//   · P = présent (émeraude) ; A = absent (rouge) ; M = malade (violet) ;
//     D = « Détailler la présence par matière » (FIX 2026-12-14 : lettre D
//     visible — l'engrenage était gris et sans libellé, demande promoteur).
// Les 4 boutons ont la MÊME taille (34 px) et le même style — plus aucun
// bouton tronqué / divisé en deux, le D est aussi visible que les autres.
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
        // ⭐ FIX 2026-12-14 — 4ᵉ bouton « D » (Détailler la présence par
        // matière) : retour promoteur — l'engrenage n'avait AUCUN libellé
        // visible (« gris, on ne sait même pas qu'il y a un bouton »).
        // Même présentation que P/A/M : boîte slate + lettre D bold —
        // miroir exact du web (GradingSheet, colonne [P][A][M][D]).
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
                color: const Color(0xFFE2E8F0), // slate-200 — visible
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF94A3B8)),
              ),
              child: const Text(
                'D',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 1 — Carte TRIMESTRE de la saisie (miroir web liste trimestres).
// ─────────────────────────────────────────────────────────────────────────────
class GradingPeriodCard extends StatelessWidget {
  const GradingPeriodCard({
    required this.period,
    required this.index,
    required this.isEN,
    required this.sessions,
    required this.classes,
    required this.periodName,
    required this.onOpen,
  });

  final ExamPeriod period;
  final int index;
  final bool isEN;
  final int sessions;
  final int classes;
  final String periodName;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool active = period.isActive && !period.isClosed;
    final Map<String, String> L = examLabels(isEN ? 'EN' : 'FR');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: active ? const Color(0xFF6EE7B7) : HelmPalette.borderLight,
                width: active ? 2 : 1,
              ),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF4F46E5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$index',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        periodName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$sessions ${L['sessionsLabel']} · $classes ${L['classesLabel']}',
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                if (active)
                  StatusBadge(label: L['active']!, bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D))
                else if (period.isClosed)
                  StatusBadge(label: L['closed']!, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF64748B)),
                const Icon(Icons.chevron_right, size: 18, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 2 — Carte CLASSE de la saisie (toutes les classes du niveau, grisées
// si aucune session — miroir web).
// ─────────────────────────────────────────────────────────────────────────────
class GradingClassCard extends StatelessWidget {
  const GradingClassCard({
    required this.className,
    required this.studentCount,
    required this.sessions,
    required this.onOpen,
  });

  final String className;
  final int studentCount;
  final int sessions;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool hasSessions = sessions > 0;
    final Map<String, String> L = examLabels(null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: hasSessions ? HelmPalette.borderLight : const Color(0xFFE2E8F0),
                width: 1.5,
              ),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    className.length >= 2
                        ? className.substring(0, 2).toUpperCase()
                        : className.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        className,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          color: hasSessions
                              ? HelmPalette.navy900
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$studentCount ${L['studentsLabel']} · $sessions ${L['sessionsLabel']}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: hasSessions
                              ? const Color(0xFF64748B)
                              : const Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!hasSessions)
                  Icon(Icons.event_busy, size: 15, color: const Color(0xFF94A3B8))
                else
                  const Icon(Icons.chevron_right, size: 18, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 3 — Carte SESSION de saisie (miroir groupé web) : type + dates +
// matières à composer ; clic GLOBAL sur la carte (ou sur une matière) →
// grille de saisie de la session entière (parité web).
// ─────────────────────────────────────────────────────────────────────────────
class GradingSessionCard extends StatelessWidget {
  const GradingSessionCard({
    required this.typeName,
    required this.subjectEvaluations,
    required this.isEN,
    required this.isMaternelle,
    required this.statusOf,
    required this.onOpenSubject,
    // ⭐ 2026-12-16 — FIX « le clic doit être sur la carte de l'évaluation en
    //    global » (retour direction, miroir web : la session entière est un
    //    <button> cliquable — grades/page.tsx:548-568) : la CARTE COMPLÈTE
    //    ouvre la grille de saisie, les puces matières restent informatives.
    this.onOpen,
  });

  final String typeName;
  final List<ExamEvaluation> subjectEvaluations;
  final bool isEN;
  final bool isMaternelle;
  final String Function(String status) statusOf;
  final ValueChanged<ExamEvaluation> onOpenSubject;

  /// ⭐ 2026-12-16 — clic GLOBAL sur la carte (parité web) : ouvre la
  ///    table de saisie de la session entière (toutes les matières).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final Map<String, String> L = examLabels(isEN ? 'EN' : 'FR');
    final ExamEvaluation first = subjectEvaluations.first;
    // Statut agrégé (miroir SessionStatusBadge web) — CANCELLED ignorés.
    final List<String> activeStatuses = subjectEvaluations
        .map((ExamEvaluation e) => e.status)
        .where((String s) => s != 'CANCELLED')
        .toList();
    final bool allValidated = activeStatuses.isNotEmpty &&
        activeStatuses.every((String s) => s == 'VALIDATED' || s == 'LOCKED');
    final bool allPlanned =
        activeStatuses.isNotEmpty && activeStatuses.every((String s) => s == 'PLANNED');
    final ({String label, Color bg, Color fg}) agg = allValidated
        ? (label: L['validated']!, bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D))
        : allPlanned
            ? (label: L['planned']!, bg: const Color(0xFFDBEAFE), fg: HelmPalette.navy800)
            : (label: L['openForGrading']!, bg: const Color(0xFFFEF3C7), fg: const Color(0xFFB45309));

    final DateTime? sd = DateTime.tryParse(first.startDate ?? first.evaluationDate);
    final DateTime? ed = DateTime.tryParse(first.endDate ?? first.startDate ?? first.evaluationDate);
    // ⭐ 2026-12-15 — examDateRange (helper localisé avec repli sûr) :
    //    DateFormat('d MMM yyyy', 'fr') direct levait LocaleDataException
    //    (intl non initialisé) → page grise après sélection trimestre+classe.
    final String dateRange = examDateRange(sd, ed, isEN: isEN);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight, width: 1.5),
        boxShadow: HelmPalette.cardShadow,
      ),
      // ⭐ 2026-12-16 — CARTE ENTIÈRE CLIQUABLE (parité web) : Material +
      //    InkWell arrondi sur TOUTE la carte ; avant, seules les puces
      //    matières répondaient au tap.
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        typeName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        dateRange,
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                StatusBadge(label: agg.label, bg: agg.bg, fg: agg.fg),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  isEN ? 'Subjects to grade' : 'Matières à saisir',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF94A3B8),
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final ExamEvaluation ev in subjectEvaluations)
                      GradeSubjectButton(
                        evaluation: ev,
                        isMaternelle: isMaternelle,
                        onTap: () => onOpenSubject(ev),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        ),
        ),
      ),
    );
  }
}

/// Bouton matière d'une session : nom + badge statut (ouvre la grille).
class GradeSubjectButton extends StatelessWidget {
  const GradeSubjectButton({
    required this.evaluation,
    required this.isMaternelle,
    required this.onTap,
  });

  final ExamEvaluation evaluation;
  final bool isMaternelle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEFF6FF),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.edit_note, size: 13, color: Color(0xFF1D4ED8)),
              const SizedBox(width: 5),
              Text(
                evaluation.subjectName ?? evaluation.displayTitle,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 6),
              if (!isMaternelle)
                Text(
                  '/${evaluation.maxScore % 1 == 0 ? evaluation.maxScore.toInt() : evaluation.maxScore}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF60A5FA),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

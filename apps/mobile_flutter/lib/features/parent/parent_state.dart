import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// État partagé du Portail Parent — sélecteur d'enfant commun à tous les
// modules (comme le `<select>` d'enfant du web /app/parent) + helpers
// d'affichage FR (montants, dates, badges).
// ═══════════════════════════════════════════════════════════════════════════

/// Liste des enfants du parent — chargée par le shell au démarrage
/// (GET /parent/children) puis partagée par tous les écrans.
final StateProvider<List<Map<String, dynamic>>> childrenProvider =
    StateProvider<List<Map<String, dynamic>>>((Ref ref) => const <Map<String, dynamic>>[]);

/// Index de l'enfant sélectionné (null tant que rien n'est choisi).
final StateProvider<int?> selectedChildIndexProvider =
    StateProvider<int?>((Ref ref) => null);

/// Année académique courante (session parent — identique au web).
/// ⭐ 2026-12-12 — priorité au CONTEXTE GLOBAL d'année scolaire (année
///    active résolue, miroir AcademicYearContext web), repli sur l'année
///    enrichie du tenant.
final Provider<String?> parentAcademicYearIdProvider = Provider<String?>((Ref ref) {
  final AcademicYearState ys = ref.watch(academicYearProvider);
  if (ys.yearId != null && ys.yearId!.isNotEmpty) return ys.yearId;
  return ref.watch(authControllerProvider).tenant?.academicYearId;
});

/// Nom affiché de l'année académique (« 2025-2026 »).
final Provider<String> parentAcademicYearLabelProvider = Provider<String>((Ref ref) {
  final AcademicYearState ys = ref.watch(academicYearProvider);
  final String? name = (ys.yearName?.isNotEmpty ?? false)
      ? ys.yearName
      : ref.watch(authControllerProvider).tenant?.academicYearName;
  return (name == null || name.isEmpty) ? 'Année courante' : name;
});

// ─── Sélecteur d'enfant partagé (chips horizontaux) ─────────────────────────

/// Chips horizontaux scrollables — initiales + prénom, l'enfant actif en
/// dégradé brand. Réplique mobile du sélecteur d'enfant du web.
class ChildSelectorChips extends ConsumerWidget {
  const ChildSelectorChips({super.key, this.compact = false});

  /// Version compacte (uniquement l'enfant actif, tap → aucune action) pour
  /// les écrans où le sélecteur complet est déjà présent ailleurs.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);
    if (children.isEmpty) return const SizedBox.shrink();
    final int activeIndex = clampIdx(selected ?? 0, children.length - 1);

    if (compact) {
      final Map<String, dynamic> c = children[activeIndex];
      return _chip(
        context,
        ref,
        index: activeIndex,
        initials: _initialsOf(c),
        name: _firstNameOf(c),
        selected: true,
        onTap: null,
      );
    }

    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: children.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final Map<String, dynamic> c = children[i];
          return _chip(
            context,
            ref,
            index: i,
            initials: _initialsOf(c),
            name: _firstNameOf(c),
            selected: i == activeIndex,
            onTap: () {
              ref.read(selectedChildIndexProvider.notifier).state = i;
            },
          );
        },
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    WidgetRef ref, {
    required int index,
    required String initials,
    required String name,
    required bool selected,
    VoidCallback? onTap,
  }) {
    final Widget inner = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: selected ? const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[HelmPalette.navySite, HelmPalette.blueSite],
        ) : null,
        color: selected ? null : Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        border: Border.all(
          color: selected ? Colors.transparent : HelmPalette.borderLight,
        ),
        boxShadow: selected ? HelmPalette.cardShadow : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected
                  ? Colors.white.withValues(alpha: 0.22)
                  : HelmPalette.navySite.withValues(alpha: 0.08),
            ),
            child: Text(
              initials,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : HelmPalette.navySite,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            name,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return inner;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        child: inner,
      ),
    );
  }
}

String _initialsOf(Map<String, dynamic> c) {
  final String fn = (c['firstName'] ?? '').toString();
  final String ln = (c['lastName'] ?? '').toString();
  final String a = fn.isNotEmpty ? fn[0] : '';
  final String b = ln.isNotEmpty ? ln[0] : '';
  return (a + b).toUpperCase();
}

String _firstNameOf(Map<String, dynamic> c) =>
    (c['firstName'] ?? '').toString().trim().isEmpty
        ? 'Enfant'
        : (c['firstName'] ?? '').toString();

// ─── État vide standard ─────────────────────────────────────────────────────

/// État vide simple : icône + titre + message FR (aucune action morte).
class ParentEmptyState extends StatelessWidget {
  const ParentEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
  });

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.card),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 40, color: HelmPalette.borderInput),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          if (message != null && message!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: HelmPalette.graphite500.withValues(alpha: 0.9),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Aides d'affichage FR ────────────────────────────────────────────────────

/// Sécurise un index de liste : jamais < 0 (sauf liste vide → -1) ni > max.
/// (num.clamp renvoie num — ce helper évite les conversions à chaque usage.)
int clampIdx(int value, int maxIndex) {
  if (maxIndex < 0) return -1;
  if (value < 0) return 0;
  if (value > maxIndex) return maxIndex;
  return value;
}

const List<String> _months = <String>[
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

const List<String> _weekdays = <String>[
  'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
];

/// 1 250 000 → « 1 250 000 FCFA » (groupement par espace, comme le web FR).
String fmtMoney(num v) {
  final bool isInt = v == v.truncateToDouble();
  final String raw = isInt ? v.truncate().toString() : v.toStringAsFixed(2);
  final List<String> parts = raw.split('.');
  final String grouped = parts.first.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (Match m) => '${m.group(1)} ',
  );
  return parts.length > 1 ? '$grouped,${parts[1]} FCFA' : '$grouped FCFA';
}

/// Montant brut sans devise (KPIs).
String fmtAmount(num v) => fmtMoney(v).replaceAll(' FCFA', '');

/// yyyy-MM-dd → « 05/03/2026 ».
String fmtDate(String? iso) {
  final DateTime? d = DateTime.tryParse(iso ?? '');
  if (d == null) return '—';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// ISO → « 5 mars 2026 ».
String fmtDateLong(String? iso) {
  final DateTime? d = DateTime.tryParse(iso ?? '');
  if (d == null) return '—';
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// ISO → « Jeu. 5 mars ».
String fmtDateShort(String? iso) {
  final DateTime? d = DateTime.tryParse(iso ?? '');
  if (d == null) return '—';
  final String wd = _weekdays[d.weekday - 1];
  return '${wd.substring(0, 1).toUpperCase()}${wd.substring(1, 3)}. ${d.day} ${_months[d.month - 1]}';
}

/// yyyy-MM-dd depuis un DateTime (heure locale, sans conversion UTC).
String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// Lundi de la semaine courante au format yyyy-MM-dd.
String currentWeekStart() {
  final DateTime now = DateTime.now();
  final int diff = now.weekday - DateTime.monday;
  final DateTime monday = now.subtract(Duration(days: diff));
  return _isoDate(monday);
}

/// Semaine suivante / précédente : décalage de ±N jours sur yyyy-MM-dd.
String shiftWeek(String weekStart, int days) {
  final DateTime? d = DateTime.tryParse(weekStart);
  if (d == null) return weekStart;
  return _isoDate(d.add(Duration(days: days)));
}

/// « 2026-03-05 » → « 05/03 ».
String fmtDayMonth(String iso) {
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

/// Libellé du statut de présence (identique au web).
String attendanceLabel(String? status) {
  switch (status) {
    case 'PRESENT':
      return 'Présent';
    case 'ABSENT':
      return 'Absent';
    case 'ABSENT_HALF':
      // ⭐ déc. 2026 (parité web) — demi-journée (avant : brut 'ABSENT_HALF').
      return 'Demi-journée';
    case 'LATE':
      return 'En retard';
    case 'EXCUSED':
      return 'Excusé';
    default:
      return status ?? '—';
  }
}

/// Couleur du statut de présence — uniquement des tokens HelmPalette.
Color attendanceColor(String? status) {
  switch (status) {
    case 'PRESENT':
      return HelmPalette.emeraldDeep;
    case 'ABSENT':
      return HelmPalette.crimson600;
    case 'ABSENT_HALF':
      // ⭐ déc. 2026 (parité web) — ambre comme « En retard ».
      return HelmPalette.amber;
    case 'LATE':
      return HelmPalette.amber;
    case 'EXCUSED':
      return HelmPalette.blue500;
    default:
      return HelmPalette.graphite500;
  }
}

/// ⭐ déc. 2026 (parité web EXACTE — parent/attendance/page.tsx
/// getAttendanceDisplay) — notes de pointage : JSON { morning, afternoon }
/// (demi-journée matin/après-midi) OU texte brut. Renvoie
/// { label, color, detail } :
///   • morning == afternoon → libellé du statut commun, détail vide ;
///   • morning != afternoon → « Demi-journée » + détail « Matin: X ·
///     Après-midi: Y » (le décompte web range ce cas dans « retards »).
({String label, Color color, String detail}) attendanceDisplay(
    Map<String, dynamic> record) {
  final String status = (record['status'] ?? '').toString();
  final String halfLabel = attendanceLabel('ABSENT_HALF');
  final Color halfColor = attendanceColor('ABSENT_HALF');

  // ── parseAttendanceNotes (web) : objet / JSON string / texte brut ──
  final dynamic notes = record['notes'];
  String? morning;
  String? afternoon;
  String? raw;
  if (notes is Map) {
    morning = notes['morning']?.toString();
    afternoon = notes['afternoon']?.toString();
    raw = notes['raw']?.toString();
  } else if (notes is String && notes.trim().isNotEmpty) {
    try {
      final dynamic parsed = jsonDecode(notes);
      if (parsed is Map) {
        morning = parsed['morning']?.toString();
        afternoon = parsed['afternoon']?.toString();
      } else {
        raw = notes;
      }
    } catch (_) {
      raw = notes;
    }
  }

  String subLabel(String? s) => switch (s) {
        'PRESENT' => 'Présent',
        'ABSENT' => 'Absent',
        'LATE' => 'En retard',
        null || '' => '—',
        _ => s,
      };

  if ((morning != null && morning.isNotEmpty) &&
      (afternoon != null && afternoon.isNotEmpty)) {
    if (morning == afternoon) {
      return (
        label: attendanceLabel(status),
        color: attendanceColor(status),
        detail: '',
      );
    }
    return (
      label: halfLabel,
      color: halfColor,
      detail: 'Matin: ${subLabel(morning)} · Après-midi: ${subLabel(afternoon)}',
    );
  }
  return (
    label: attendanceLabel(status),
    color: attendanceColor(status),
    detail: (raw ?? '').trim(),
  );
}

/// Badge générique — fond coloré à 12 %, texte plein.
Widget statusBadge(String label, Color color, {double fontSize = 11}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(HelmRadius.chip),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );
}

/// libelle type de travail — miroir TASK_TYPE_LABELS du web.
String taskTypeLabel(String? t) {
  switch (t) {
    case 'HOMEWORK':
      return 'Devoir';
    case 'RESEARCH':
      return 'Recherche / Exposé';
    case 'LESSON':
      return 'Leçon';
    case 'RECITATION':
      return 'Récitation';
    case 'PRACTICAL':
      return 'Activité pratique';
    case 'PROJECT':
      return 'Projet';
    default:
      return t ?? 'Travail';
  }
}

/// Statut d'un devoir pour l'élève — miroir STATUS_CONFIG du web.
String taskStatusLabel(String? s) {
  switch (s) {
    case 'PENDING':
      return 'En attente';
    case 'DONE':
      return 'Fait';
    case 'NOT_DONE':
      return 'Non fait';
    case 'INCOMPLETE':
      return 'Incomplet';
    case 'LATE':
      return 'En retard';
    case 'TO_REDO':
      return 'À refaire';
    case 'RECITED':
      return 'Récitation réussie';
    case 'NOT_RECITED':
      return 'Récitation échouée';
    case 'PRESENTED':
      return 'Exposé présenté';
    case 'NOT_PRESENTED':
      return 'Exposé non présenté';
    default:
      return s ?? 'En attente';
  }
}

Color taskStatusColor(String? s) {
  switch (s) {
    case 'DONE':
    case 'RECITED':
    case 'PRESENTED':
      return HelmPalette.emeraldDeep;
    case 'NOT_DONE':
    case 'TO_REDO':
    case 'NOT_RECITED':
    case 'NOT_PRESENTED':
      return HelmPalette.crimson600;
    case 'INCOMPLETE':
    case 'LATE':
      return HelmPalette.amber;
    default:
      return HelmPalette.graphite500;
  }
}

import 'package:flutter/material.dart';

import 'zoomable_table.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Grille d'emploi du temps LECTURE-SEULE — réplique 1:1 du composant web
// `src/components/pedagogy/timetables/TimetableView.tsx` (utilisé par
// /app/teacher/timetable ET /app/parent/timetable).
// ⭐ 2026-12-16 — PARITÉ WEB STRICTE : mêmes en-têtes (« Horaire » + jours
//    MAJUSCULES), mêmes libellés de pauses (Déjeuner / Récréation / Étude /
//    Activité / Assemblée), Cérémonial des couleurs intégré dans les cellules
//    BLOCK (chip orange + drapeau du Bénin), séance = matière · étape +
//    « {durée}min (8h15-8h45) » + enseignant · 📍 salle.
// ═══════════════════════════════════════════════════════════════════════════

/// Séance générique (TeacherTimetableEntry / TimetableSlot).
class TimetableGridSlot {
  final int dayOfWeek;
  final String startTime;
  final String endTime;
  final String? subjectName;
  final String? subjectId;
  final String? className;
  final String? officialClassId;
  final bool isGlobal;
  final String? roomName;
  final String? teacherName;
  final String? notes;
  final String? step;

  const TimetableGridSlot({
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.subjectName,
    this.subjectId,
    this.className,
    this.officialClassId,
    this.isGlobal = false,
    this.roomName,
    this.teacherName,
    this.notes,
    this.step,
  });
}

/// Créneau de la configuration ({start, end, type, activeDays}).
class TimetableGridBlock {
  final String start;
  final String end;
  final String type;
  final List<int> activeDays;

  const TimetableGridBlock({
    required this.start,
    required this.end,
    required this.type,
    this.activeDays = const <int>[],
  });
}

/// Couleurs de matières (getSubjectColor web — 7 classes cycliques).
class _SlotColor {
  final Color bg;
  final Color border;
  final Color text;
  const _SlotColor(this.bg, this.border, this.text);
}

const List<_SlotColor> kSlotColors = <_SlotColor>[
  _SlotColor(Color(0xFFEFF6FF), Color(0xFFBFDBFE), Color(0xFF1D4ED8)), // blue
  _SlotColor(Color(0xFFECFDF5), Color(0xFFA7F3D0), Color(0xFF047857)), // emerald
  _SlotColor(Color(0xFFFFFBEB), Color(0xFFFDE68A), Color(0xFFB45309)), // amber
  _SlotColor(Color(0xFFFFF1F2), Color(0xFFFECDD3), Color(0xFFBE123C)), // rose
  _SlotColor(Color(0xFFEEF2FF), Color(0xFFC7D2FE), Color(0xFF4338CA)), // indigo
  _SlotColor(Color(0xFFFAF5FF), Color(0xFFE9D5FF), Color(0xFF7E22CE)), // purple
  _SlotColor(Color(0xFFECFEFF), Color(0xFFA5F3FC), Color(0xFF0E7490)), // cyan
];

const List<String> kGridDayNames = <String>[
  '', 'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche',
];

/// Créneaux par défaut (DEFAULT_TIME_BLOCKS web, identiques web & mobile).
const List<TimetableGridBlock> kDefaultGridBlocks = <TimetableGridBlock>[
  TimetableGridBlock(start: '08:00', end: '10:00', type: 'BLOCK'),
  TimetableGridBlock(start: '10:00', end: '10:15', type: 'BREAK'),
  TimetableGridBlock(start: '10:15', end: '12:15', type: 'BLOCK'),
  TimetableGridBlock(start: '12:15', end: '14:00', type: 'LUNCH'),
  TimetableGridBlock(start: '14:00', end: '16:00', type: 'BLOCK'),
  TimetableGridBlock(start: '16:00', end: '16:15', type: 'BREAK'),
  TimetableGridBlock(start: '16:15', end: '18:00', type: 'BLOCK'),
];

/// « 08:15 » → « 8h15 » (fmtTime web).
String pedaGridFmtTime(String? t) {
  if (t == null || t.length < 5) return t ?? '';
  final String h = t.substring(0, 2);
  final String m = t.substring(3, 5);
  return '${int.parse(h)}h$m';
}

int _minutes(String hhmm) {
  final List<String> p = hhmm.split(':');
  if (p.length < 2) return 0;
  return (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p[1]) ?? 0);
}

/// La grille complète (lecture seule).
class TimetableGridView extends StatelessWidget {
  const TimetableGridView({
    super.key,
    required this.slots,
    required this.schoolDays,
    required this.blocks,
    this.showClass = false,
    this.minCellWidth = 100,
  });

  final List<TimetableGridSlot> slots;
  final List<int> schoolDays;
  final List<TimetableGridBlock> blocks;
  /// Affiche le nom de la classe dans chaque séance (EDT enseignant
  /// « toutes mes classes »).
  final bool showClass;
  final double minCellWidth;

  int _colorIndex(String? subjectId, String? name) {
    final String key = (subjectId ?? name ?? '?');
    int hash = 0;
    for (final int c in key.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return hash % kSlotColors.length;
  }

  String _breakLabel(String type) => switch (type) {
        'LUNCH' => 'Déjeuner',
        'BREAK' || 'RECESS' => 'Récréation',
        'STUDY' => 'Étude',
        'ACTIVITY' => 'Activité',
        'ASSEMBLY' => 'Assemblée',
        _ => type,
      };

  IconData _breakIcon(String type) => switch (type) {
        'LUNCH' => Icons.restaurant_rounded,
        'STUDY' => Icons.menu_book_rounded,
        'ACTIVITY' || 'ASSEMBLY' => Icons.groups_rounded,
        _ => Icons.coffee_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final List<int> days =
        schoolDays.isNotEmpty ? schoolDays : const <int>[1, 2, 3, 4, 5];
    final List<TimetableGridBlock> bl =
        blocks.isNotEmpty ? blocks : kDefaultGridBlocks;
    // ⭐ PINCH-TO-ZOOM local de la grille (ZoomableTable) — le scroll
    //    horizontal interne reste actif à ×1.
    return ZoomableTable(
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: 88 + days.length * minCellWidth),
          child: Column(
            children: <Widget>[
              // ── En-tête : « Horaire » + jours configurés ──
              Container(
                color: const Color(0xFFF8FAFC),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(
                  children: <Widget>[
                    const SizedBox(
                      width: 88,
                      child: Text(
                        'HORAIRE',
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: Color(0xFF64748B)),
                      ),
                    ),
                    for (final int d in days)
                      Expanded(
                        child: Center(
                          child: Text(
                            kGridDayNames[d.clamp(1, 7)].toUpperCase(),
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF334155)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // ── Lignes créneaux (CEREMONY intégré dans les cellules BLOCK) ──
              for (final TimetableGridBlock b in bl)
                if (b.type == 'BLOCK')
                  _gridRow(b, days)
                else if (b.type != 'CEREMONY')
                  _fullRow(b),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _gridRow(TimetableGridBlock b, List<int> days) {
    return Container(
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0xFFE2E8F0)))),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: 88,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(
                  '${pedaGridFmtTime(b.start)}-${pedaGridFmtTime(b.end)}',
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF334155)),
                ),
              ),
            ),
            for (final int d in days)
              Expanded(child: _cell(d, b, days)),
          ],
        ),
      ),
    );
  }

  Widget _fullRow(TimetableGridBlock b) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: const BoxDecoration(
        color: Color(0xFFFFFBEB),
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: <Widget>[
          Icon(_breakIcon(b.type), size: 13, color: const Color(0xFFB45309)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${pedaGridFmtTime(b.start)} – ${pedaGridFmtTime(b.end)} · ${_breakLabel(b.type)}',
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF92400E)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cell(int day, TimetableGridBlock b, List<int> days) {
    final int bStart = _minutes(b.start);
    final int bEnd = _minutes(b.end);
    // Séances du jour dans l'intervalle (miroir getCellEntries).
    final List<TimetableGridSlot> cell = slots
        .where((TimetableGridSlot s) =>
            s.dayOfWeek == day &&
            _minutes(s.startTime) >= bStart &&
            _minutes(s.startTime) < bEnd)
        .toList();
    // Cérémonial actif ce jour (activeDays, défaut = jours d'école).
    final List<TimetableGridBlock> ceremonies = blocks
        .where((TimetableGridBlock c) =>
            c.type == 'CEREMONY' &&
            _minutes(c.start) >= bStart &&
            _minutes(c.end) <= bEnd)
        .where((TimetableGridBlock c) {
      final List<int> d =
          c.activeDays.isNotEmpty ? c.activeDays : schoolDays;
      return d.contains(day);
    }).toList();
    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(
        border: Border(
            right: BorderSide(color: Color(0xFFE2E8F0)),
            left: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final TimetableGridBlock cer in ceremonies) _ceremonyChip(cer),
          for (final TimetableGridSlot s in cell) _slotChip(s, day),
        ],
      ),
    );
  }

  Widget _ceremonyChip(TimetableGridBlock cer) {
    return Container(
      margin: const EdgeInsets.only(bottom: 3),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        border: Border.all(color: const Color(0xFFFDBA74)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: <Color>[
                  Color(0xFF00A651), // vert
                  Color(0xFFFFDC00), // jaune
                  Color(0xFFE31B23), // rouge
                ],
              ),
              border: Border.all(color: Colors.white, width: 0.8),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '${pedaGridFmtTime(cer.start)}-${pedaGridFmtTime(cer.end)} · Cérémonial des couleurs',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFC2410C)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slotChip(TimetableGridSlot s, int day) {
    final _SlotColor c =
        kSlotColors[_colorIndex(s.subjectId, s.subjectName)];
    final int dur = _minutes(s.endTime) - _minutes(s.startTime);
    return Container(
      margin: const EdgeInsets.only(bottom: 3),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: c.bg,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Ligne 1 : matière + étape inline (miroir web)
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  s.subjectName ?? '—',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: c.text),
                ),
              ),
            ],
          ),
          if (s.step != null && s.step!.isNotEmpty)
            Text('· ${s.step}',
                style: const TextStyle(
                    fontSize: 7.5, color: Color(0xFF64748B))),
          // Ligne 2 : « 30min (8h15-8h45) »
          Text(
            '${dur}min (${pedaGridFmtTime(s.startTime)}-${pedaGridFmtTime(s.endTime)})',
            style: const TextStyle(
                fontSize: 7.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF475569)),
          ),
          if (showClass && s.className != null && s.className!.isNotEmpty)
            Text(
              s.className!,
              style: const TextStyle(
                  fontSize: 7.5, color: Color(0xFF64748B)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          // Ligne 3 : enseignant · 📍 salle (lecture-seule teacher/parent)
          if (s.teacherName != null || s.roomName != null)
            Text(
              <String>[
                if (s.teacherName != null && s.teacherName!.isNotEmpty)
                  s.teacherName!,
                if (s.roomName != null && s.roomName!.isNotEmpty)
                  '📍 ${s.roomName}',
              ].join(' · '),
              style: const TextStyle(
                  fontSize: 7.5, color: Color(0xFF64748B)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          if (s.notes != null && s.notes!.isNotEmpty)
            Text(
              s.notes!,
              style: TextStyle(
                  fontSize: 7.5,
                  fontStyle: FontStyle.italic,
                  color: const Color(0xFF64748B).withValues(alpha: 0.9)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}

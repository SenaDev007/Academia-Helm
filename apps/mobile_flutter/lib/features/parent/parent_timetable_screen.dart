import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/zoomable_table.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 3 « Emploi du Temps » — PARITÉ WEB STRICTE (ParentTimetablePage +
// TimetableView) :
//   GET /pedagogy/academic-structure/classes?academicYearId=  (résolution
//        classId physique → officialClassId)
//   GET /timetables?academicYearId= puis GET /timetables/:id → entries
//   GET /school-levels + GET /timetable-engine/config  (jours d'école +
//        blocs horaires configurés par la direction — DEFAULT_TIME_BLOCKS sinon)
// Rendu GRILLE : lignes = blocs horaires (pauses/déjeuner sur ligne pleine,
// cérémonial intégré en haut des cellules), colonnes = jours configurés,
// cellules = séances colorées par matière (durée + horaires + enseignant +
// salle), lecture seule.
// ═══════════════════════════════════════════════════════════════════════════

// Défauts du web (TimetableView DEFAULT_TIME_BLOCKS).
const List<({String start, String end, String type})> kDefaultBlocks =
    <({String start, String end, String type})>[
  (start: '08:00', end: '10:00', type: 'BLOCK'),
  (start: '10:00', end: '10:15', type: 'BREAK'),
  (start: '10:15', end: '12:15', type: 'BLOCK'),
  (start: '12:15', end: '14:00', type: 'LUNCH'),
  (start: '14:00', end: '16:00', type: 'BLOCK'),
  (start: '16:00', end: '16:15', type: 'BREAK'),
  (start: '16:15', end: '18:00', type: 'BLOCK'),
];

/// Palette de matières — miroir SUBJECT_COLORS du web (7 couleurs cycliques).
class _SubjectColor {
  final Color bg;
  final Color border;
  final Color text;
  const _SubjectColor(this.bg, this.border, this.text);
}

const List<_SubjectColor> kSubjectColors = <_SubjectColor>[
  _SubjectColor(Color(0xFFEFF6FF), Color(0xFFBFDBFE), Color(0xFF1D4ED8)), // blue
  _SubjectColor(Color(0xFFECFDF5), Color(0xFFA7F3D0), Color(0xFF047857)), // emerald
  _SubjectColor(Color(0xFFFFFBEB), Color(0xFFFDE68A), Color(0xFFB45309)), // amber
  _SubjectColor(Color(0xFFFFF1F2), Color(0xFFFECDD3), Color(0xFFBE123C)), // rose
  _SubjectColor(Color(0xFFEEF2FF), Color(0xFFC7D2FE), Color(0xFF4338CA)), // indigo
  _SubjectColor(Color(0xFFFAF5FF), Color(0xFFE9D5FF), Color(0xFF7E22CE)), // purple
  _SubjectColor(Color(0xFFECFEFF), Color(0xFFA5F3FC), Color(0xFF0E7490)), // cyan
];

class ParentTimetableScreen extends ConsumerStatefulWidget {
  const ParentTimetableScreen({super.key});

  @override
  ConsumerState<ParentTimetableScreen> createState() =>
      _ParentTimetableScreenState();
}

class _ParentTimetableScreenState extends ConsumerState<ParentTimetableScreen> {
  bool _loading = true;
  String _error = '';
  List<TimetableSlot> _slots = const <TimetableSlot>[];
  List<int> _schoolDays = const <int>[1, 2, 3, 4, 5];
  List<({String start, String end, String type})> _blocks = kDefaultBlocks;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final Map<String, dynamic> raw = children[idx];
    final ParentChild child = ParentChild.fromJson(raw);
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      // ⭐ 2026-12-16 — FIX « aucun emploi du temps disponible » alors que
      //    l'EDT de la classe est bien configuré (retour direction) : bypass
      //    du cache GET 5 min pendant CE chargement (même pattern que le
      //    module examen c75533f7c) — une liste/entries vides mise en cache
      //    AVANT la configuration de l'EDT par la direction resservait
      //    l'ancien vide (stale-while-revalidate) sans jamais rafraîchir
      //    l'écran. Sans lui, mobile vide ↔ web plein sur LES MÊMES données.
      ApiClient.bypassCache = true;
      final List<TimetableSlot> slots;
      try {
        slots = await repo.childTimetableSlots(child, yearId);
      } finally {
        ApiClient.bypassCache = false;
      }

      // ── Config EDT (jours + blocs) — même résolution que le web :
      //    timetable.schoolLevelId (school_levels UUID) → education_levels
      //    UUID via /school-levels, puis /timetable-engine/config.
      List<int> days = const <int>[1, 2, 3, 4, 5];
      List<({String start, String end, String type})> blocks = kDefaultBlocks;
      try {
        final String? slId =
            slots.isNotEmpty ? slots.first.schoolLevelId : null;
        if (slId != null && slId.isNotEmpty) {
          final List<Map<String, dynamic>> levels = await repo.schoolLevels();
          String? educationLevelId;
          for (final Map<String, dynamic> sl in levels) {
            if ((sl['schoolLevelId'] ?? '').toString() == slId) {
              educationLevelId = (sl['id'] ?? '').toString();
              break;
            }
          }
          // Repli : le timetable porte peut-être déjà un UUID education_levels.
          educationLevelId ??= slId;
          final Map<String, dynamic> cfg =
              await repo.timetableConfig(educationLevelId, yearId);
          if (cfg.isNotEmpty) {
            final List<int>? parsedDays = _parseIntList(cfg['schoolDays']);
            if (parsedDays != null && parsedDays.isNotEmpty) {
              days = parsedDays;
            }
            final List<({String start, String end, String type})>? parsedBlocks =
                _parseBlocks(cfg['timeBlocks']);
            if (parsedBlocks != null && parsedBlocks.isNotEmpty) {
              blocks = parsedBlocks;
            }
          }
        }
      } catch (_) {
        // Config indisponible → défauts web (jamais bloquant).
      }

      if (!mounted) return;
      setState(() {
        _slots = slots;
        _schoolDays = days;
        _blocks = blocks;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "Impossible de charger l'emploi du temps. Vérifiez votre connexion.";
        _loading = false;
      });
    }
  }

  List<int>? _parseIntList(dynamic raw) {
    List<dynamic> list;
    if (raw is List) {
      list = raw;
    } else if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic p = jsonDecode(raw);
        if (p is List) {
          list = p;
        } else {
          return null;
        }
      } catch (_) {
        return null;
      }
    } else {
      return null;
    }
    // ⭐ Lambda explicite : le tear-off int.tryParse (signature
    //    int? Function(String, {int? radix})) n'est pas assignable à
    //    dynamic Function(dynamic) exigé par Iterable.map — et '$e'
    //    tolère les éléments non-String (ints) dans le JSON brut.
    return list
        .map((dynamic e) => int.tryParse('$e'))
        .whereType<int>()
        .toList();
  }

  List<({String start, String end, String type})>? _parseBlocks(dynamic raw) {
    List<dynamic> list;
    if (raw is List) {
      list = raw;
    } else if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic p = jsonDecode(raw);
        if (p is List) {
          list = p;
        } else {
          return null;
        }
      } catch (_) {
        return null;
      }
    } else {
      return null;
    }
    final List<({String start, String end, String type})> out =
        <({String start, String end, String type})>[];
    for (final dynamic b in list) {
      if (b is Map<String, dynamic>) {
        out.add((
          start: _hhmmOf(b['start']),
          end: _hhmmOf(b['end']),
          type: (b['type'] ?? 'BLOCK').toString(),
        ));
      }
    }
    return out;
  }

  String _hhmmOf(dynamic v) {
    final String s = (v ?? '').toString();
    return s.length >= 5 ? s.substring(0, 5) : s;
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final String className = (child['className'] ?? child['academicClassName'] ?? '—')
        .toString();
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.calendar_month,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Emploi du temps',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '$childName — $className',
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _loading ? null : _load,
                  tooltip: 'Rafraîchir',
                  icon: const Icon(Icons.refresh, size: 20),
                  color: HelmPalette.graphite500,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.length > 1)
            FadeSlideIn(
              delay: const Duration(milliseconds: 40),
              child: ChildSelectorChips(),
            ),
          if (children.length > 1) const SizedBox(height: 14),
          _body(),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: 120, height: 14),
            const SizedBox(height: 10),
            for (int i = 0; i < 5; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 44, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    if (_slots.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.calendar_today_outlined,
        title: 'Aucun emploi du temps disponible',
        message:
            "La direction n'a pas encore configuré l'emploi du temps de cette classe.",
      );
    }
    return FadeSlideIn(
      child: _grid(),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // GRILLE — miroir TimetableView (blocs horaires × jours configurés)
  // ═════════════════════════════════════════════════════════════════════

  static const double _kTimeColWidth = 74;
  static const double _kDayColWidth = 150;

  List<int> get _configuredDays =>
      _schoolDays.isNotEmpty ? _schoolDays : const <int>[1, 2, 3, 4, 5];

  /// Couleur d'une matière — index de sa 1re occurrence dans les entries
  /// (miroir getSubjectColor du web : couleur stable par matière).
  _SubjectColor _colorOf(String? subjectId) {
    if (subjectId == null || subjectId.isEmpty) return kSubjectColors[0];
    final int idx =
        _slots.indexWhere((TimetableSlot s) => s.subjectId == subjectId);
    return kSubjectColors[(idx < 0 ? 0 : idx) % kSubjectColors.length];
  }

  Widget _grid() {
    final List<int> days = _configuredDays;
    return HelmCard(
      padding: EdgeInsets.zero,
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // ── Ligne d'en-tête : Horaire + jours ──
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(HelmRadius.card),
                  topRight: Radius.circular(HelmRadius.card),
                ),
              ),
              child: Row(
                children: <Widget>[
                  _cell(
                    width: _kTimeColWidth,
                    child: const Text(
                      'HORAIRE',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                  for (final int d in days)
                    _cell(
                      width: _kDayColWidth,
                      child: Text(
                        _dayLabel(d).toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // ── Lignes de blocs ──
            for (int b = 0; b < _blocks.length; b++)
              _blockRow(_blocks[b], days, _blocks),
          ],
        ),
      ),
      ),
    );
  }

  Widget _cell({double? width, required Widget child}) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      decoration: BoxDecoration(
        border: Border.all(
          color: HelmPalette.borderLight,
          width: 0.7,
        ),
      ),
      child: child,
    );
  }

  Widget _blockRow(
    ({String start, String end, String type}) block,
    List<int> days,
    List<({String start, String end, String type})> allBlocks,
  ) {
    // ⭐ CEREMONY : sauté — rendu à l'intérieur des cellules BLOCK (web).
    if (block.type != 'BLOCK' && block.type == 'CEREMONY') {
      return const SizedBox.shrink();
    }

    if (block.type != 'BLOCK') {
      // Ligne pleine « pause » — ambre, miroir web bg-amber-50.
      return Container(
        color: HelmPalette.amber.withValues(alpha: 0.07),
        child: Row(
          children: <Widget>[
            _cell(
              width: _kTimeColWidth,
              child: Text(
                '${_fmtTime(block.start)}-${_fmtTime(block.end)}',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite500.withValues(alpha: 0.9),
                ),
              ),
            ),
            Container(
              width: _kDayColWidth * days.length,
              padding: const EdgeInsets.symmetric(vertical: 7),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: HelmPalette.borderLight, width: 0.7),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(_breakIcon(block.type),
                      size: 12, color: HelmPalette.amber),
                  const SizedBox(width: 5),
                  Text(
                    _breakLabel(block.type),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB45309),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // ── Bloc de cours : 1 cellule par jour configuré ──
    // Cérémonial intégré (blocs CEREMONY inclus dans ce bloc).
    final List<({String start, String end, String type})> ceremonies =
        allBlocks
            .where((({String start, String end, String type}) b) =>
                b.type == 'CEREMONY' &&
                b.start.compareTo(block.start) >= 0 &&
                b.end.compareTo(block.end) <= 0)
            .toList();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _cell(
          width: _kTimeColWidth,
          child: Text(
            '${_fmtTime(block.start)}-${_fmtTime(block.end)}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
          ),
        ),
        for (final int day in days)
          Container(
            width: _kDayColWidth,
            padding: const EdgeInsets.all(3),
            alignment: Alignment.topLeft,
            decoration: BoxDecoration(
              border: Border.all(color: HelmPalette.borderLight, width: 0.7),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Cérémonial des couleurs (miroir web — chip orange)
                for (final ({String start, String end, String type}) cer
                    in ceremonies)
                  _ceremonyChip(cer, day),
                // Séances du jour dans ce bloc
                ..._slots
                    .where((TimetableSlot s) =>
                        s.dayOfWeek == day &&
                        s.startTime.compareTo(block.start) >= 0 &&
                        s.endTime.compareTo(block.end) <= 0)
                    .map((TimetableSlot s) => _entryChip(s)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _ceremonyChip(
      ({String start, String end, String type}) cer, int day) {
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
              '${_fmtTime(cer.start)}-${_fmtTime(cer.end)} · Cérémonial',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w800,
                color: Color(0xFFC2410C),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _entryChip(TimetableSlot s) {
    final _SubjectColor c = _colorOf(s.subjectId);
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
                    color: c.text,
                  ),
                ),
              ),
              if (s.step != null && s.step!.isNotEmpty)
                Text(
                  '· ${s.step}',
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w600,
                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                  ),
                ),
            ],
          ),
          Text(
            '${s.durationMinutes}min (${_fmtTime(s.startTime)}-${_fmtTime(s.endTime)})',
            style: TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w600,
              color: HelmPalette.graphite700.withValues(alpha: 0.85),
            ),
          ),
          if ((s.teacherName != null && s.teacherName!.isNotEmpty) ||
              (s.roomName != null && s.roomName!.isNotEmpty))
            Text(
              <String>[
                if (s.teacherName != null && s.teacherName!.isNotEmpty)
                  s.teacherName!,
                if (s.roomName != null && s.roomName!.isNotEmpty)
                  '📍 ${s.roomName}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 7.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.85),
              ),
            ),
        ],
      ),
    );
  }

  String _fmtTime(String t) {
    final List<String> p = t.split(':');
    if (p.length < 2) return t;
    final int? h = int.tryParse(p[0]);
    if (h == null) return t;
    return '${h}h${p[1]}';
  }

  String _breakLabel(String type) {
    switch (type) {
      case 'LUNCH':
        return 'Déjeuner';
      case 'BREAK':
      case 'RECESS':
        return 'Récréation';
      case 'STUDY':
        return 'Étude';
      case 'ACTIVITY':
        return 'Activité';
      case 'ASSEMBLY':
        return 'Assemblée';
      default:
        return type;
    }
  }

  IconData _breakIcon(String type) {
    switch (type) {
      case 'LUNCH':
        return Icons.restaurant_outlined;
      case 'STUDY':
        return Icons.menu_book_outlined;
      case 'ACTIVITY':
      case 'ASSEMBLY':
        return Icons.groups_outlined;
      default:
        return Icons.local_cafe_outlined;
    }
  }
}

String _dayLabel(int d) {
  switch (d) {
    case 1:
      return 'Lundi';
    case 2:
      return 'Mardi';
    case 3:
      return 'Mercredi';
    case 4:
      return 'Jeudi';
    case 5:
      return 'Vendredi';
    case 6:
      return 'Samedi';
    case 7:
    case 0:
      return 'Dimanche';
    default:
      return 'Jour $d';
  }
}

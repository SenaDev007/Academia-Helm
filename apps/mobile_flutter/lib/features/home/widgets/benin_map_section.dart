import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../data/benin_map_data.dart';
import '../../../shared/widgets/zoomable_table.dart';

/// ============================================================================
/// SECTION « CARTE DU BÉNIN — DONNÉES ÉDUCATIVES » (page d'accueil mobile)
/// ============================================================================
///
/// Reproduction FIDÈLE du composant web `BeninMap.tsx` (+ en-tête de la page
/// `/portal`) : mêmes tracés SVG des 12 départements (kDeptPaths), même échelle
/// discrète 6 niveaux (quintiles), mêmes positions de labels, mêmes panneaux
/// (Statistiques Nationales / Détail département / Répartition Public-Privé /
/// Circonscriptions / Communes) et mêmes épingles « écoles inscrites
/// Academia Helm » positionnées via findCityCoord (port du web).
///
/// Données : source statique gouvernementale identique au fallback web
/// (benin-departments.ts → benin_map_data.dart généré automatiquement).
/// Palette Academia Helm : Navy #0b2f73 / Blue #1d4fa5 / Gold #f5b335.
/// ============================================================================
///
///ignore_for_file: lines_longer_than_80_chars

/* ── Palette exacte du composant web BeninMap ──────────────────────────── */
const Color kMapNavy = Color(0xFF0B2F73);
const Color kMapBlue = Color(0xFF1D4FA5);
const Color kMapGold = Color(0xFFF5B335);
const Color kMapNavyDark = Color(0xFF071D4A);
const Color kMapGoldLight = Color(0xFFF7C76E);

/* ── Échelle discrète 6 niveaux (identique COLOR_SCALE web) ────────────── */
final List<Color> kMapColorScale = kColorScale.map(_hexToColor).toList();

Color _hexToColor(String hex) =>
    Color(int.parse(hex.replaceFirst('#', '0xFF')));

/// ViewBox SVG du web (360×400).
const double kSvgViewBoxW = 360;
const double kSvgViewBoxH = 400;

/// formatNumber — rendu identique à `Intl.NumberFormat('fr-FR')` du web :
/// groupes de 3 séparés par l'espace (U+202F côté web, espace insécable ici
/// — même apparence, glyphe universellement présent dans les fonts mobiles).
String formatNumber(num n) {
  final String s = n.round().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    final int remain = s.length - i;
    out.write(s[i]);
    if (remain > 1 && remain % 3 == 1) out.write('\u00A0');
  }
  return out.toString();
}

/* ── Parseur SVG path M + L implicite + Z (coordonnées absolues) ────────── */

/// Cache : tracé SVG → Path Flutter (parse une seule fois).
final Map<String, Path> kSvgPathCache = <String, Path>{};

/// Convertit un tracé SVG « M x,y x,y … Z » (M + lineto implicites + Z) en
/// [Path] Flutter. Les 12 tracés de kDeptPaths n'utilisent QUE ces commandes.
Path svgPathToFlutterPath(String d) {
  final Path? cached = kSvgPathCache[d];
  if (cached != null) return cached;

  final Path path = Path();
  final RegExp tokenRe =
      RegExp(r'[MLZmlz]|-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?');
  final List<String> tokens =
      tokenRe.allMatches(d).map((RegExpMatch m) => m.group(0)!).toList();

  String cmd = 'M';
  int i = 0;
  final List<double> nums = <double>[];
  // Paires de coordonnées courantes.
  while (i < tokens.length) {
    final String t = tokens[i];
    if (t.length == 1 && RegExp(r'[MLZmlz]').hasMatch(t)) {
      cmd = t;
      i++;
      if (cmd == 'Z' || cmd == 'z') path.close();
      continue;
    }
    // Accumule jusqu'à 2 nombres puis trace un segment (paths du web : paires).
    nums.clear();
    while (i < tokens.length &&
        !(tokens[i].length == 1 && RegExp(r'[MLZmlz]').hasMatch(tokens[i])) &&
        nums.length < 2) {
      nums.add(double.parse(tokens[i]));
      i++;
    }
    if (nums.length == 2) {
      if (cmd == 'M') {
        path.moveTo(nums[0], nums[1]);
        cmd = 'L'; // suite implicite = lineto (comportement SVG)
      } else {
        path.lineTo(nums[0], nums[1]);
      }
    }
  }
  kSvgPathCache[d] = path;
  return path;
}

/// Échelle discrète : couleur selon les bornes (quintiles) — identique au web
/// `getDiscreteColor`.
Color getDiscreteColor(double value, List<double> breakpoints) {
  for (int i = breakpoints.length - 1; i >= 0; i--) {
    if (value >= breakpoints[i]) return kMapColorScale[i];
  }
  return kMapColorScale[0];
}

/// Libellé du « type » d'école — identique à `schoolTypeBadgeLabel` (web).
String schoolTypeBadgeLabel(String? v) {
  switch ((v ?? '').trim().toUpperCase()) {
    case 'PRIMAIRE':
      return 'Primaire';
    case 'SECONDAIRE':
      return 'Secondaire';
    case 'MIXTE':
      return 'Primaire & Secondaire';
    case 'MATERNELLE':
      return 'Maternelle';
    default:
      return 'École partenaire';
  }
}

/// Épingle école Academia Helm — position calculée comme le web
/// (findCityCoord + décalage spiral si chevauchement).
class MapSchoolPin {
  final PublicSchool school;
  final double x;
  final double y;
  final String deptCode;
  const MapSchoolPin({
    required this.school,
    required this.x,
    required this.y,
    required this.deptCode,
  });
}

/// Épingles positionnées (port de `useSchoolsMap` : groupement par position
/// + décalage spiral angle = overlap·2.4, distance = 8 + overlap·3).
List<MapSchoolPin> buildSchoolPins(List<PublicSchool> schools) {
    final Map<String, int> positionMap = <String, int>{};
    final List<MapSchoolPin> result = <MapSchoolPin>[];
    for (final PublicSchool school in schools) {
      // Identique au web : `school.city || school.address` — sans ville
      // connue l'école n'est pas localisable et est ignorée.
      final CityCoord? coord = findCityCoord(school.city);
    if (coord == null) continue; // école non localisable → ignorée (comme web)
    final String posKey = '${coord.x},${coord.y}';
    final int overlapIdx = positionMap[posKey] ?? 0;
    positionMap[posKey] = overlapIdx + 1;
    double offsetX = 0;
    double offsetY = 0;
    if (overlapIdx > 0) {
      final double angle = (overlapIdx * 2.4) % (2 * math.pi);
      final double dist = 8 + overlapIdx * 3;
      offsetX = _round1(math.cos(angle) * dist);
      offsetY = _round1(math.sin(angle) * dist);
    }
    result.add(MapSchoolPin(
      school: school,
      x: coord.x + offsetX,
      y: coord.y + offsetY,
      deptCode: coord.dept,
    ));
  }
  return result;
}

double _round1(double v) => (v * 10).roundToDouble() / 10;

/// ============================================================================
/// SECTION COMPLÈTE — carte + filtre statut + onglets niveau + panneaux.
/// ============================================================================
class BeninMapSection extends StatefulWidget {
  /// Écoles publiques (annuaire) — fournies par l'écran hôte (HomeScreen)
  /// qui partage la même liste que la page de sélection : évite un second
  /// fetch et garantit les mêmes épingles que le web.
  final List<PublicSchool> schools;
  const BeninMapSection({super.key, required this.schools});

  @override
  State<BeninMapSection> createState() => _BeninMapSectionState();
}

class _BeninMapSectionState extends State<BeninMapSection> {
  /// Filtre statut — identique au segmented « Tous / Public / Privé » web.
  String _filter = 'all'; // 'all' | 'public' | 'private'
  /// Niveau — identique aux onglets « Maternel & Primaire / Secondaire » web.
  String _level = 'primaire'; // 'primaire' | 'secondaire'
  /// Département sélectionné (tap sur la carte ou la liste) — null = national.
  DepartmentData? _selected;
  /// École AH sélectionnée (tap sur une épingle).
  MapSchoolPin? _selectedPin;
  bool _circOpen = false;

  /// Écoles inscrites — épingles positionnées depuis la liste de l'hôte.
  late List<MapSchoolPin> _pins;

  @override
  void initState() {
    super.initState();
    _pins = buildSchoolPins(widget.schools);
  }

  @override
  void didUpdateWidget(BeninMapSection old) {
    super.didUpdateWidget(old);
    if (!identical(old.schools, widget.schools) &&
        old.schools.length != widget.schools.length) {
      _pins = buildSchoolPins(widget.schools);
    }
  }

  /// Nombre d'écoles d'un département selon filtre+niveau — identique au web
  /// `getSchoolCount`.
  double _schoolCount(DepartmentData d) {
    if (_level == 'secondaire') {
      switch (_filter) {
        case 'public':
          return d.secondaire.publicCount.toDouble();
        case 'private':
          return d.secondaire.privateCount.toDouble();
        default:
          return d.secondaire.schoolCount.toDouble();
      }
    }
    switch (_filter) {
      case 'public':
        return d.publicCount.toDouble();
      case 'private':
        return d.privateCount.toDouble();
      default:
        return d.schoolCount.toDouble();
    }
  }

  /// Bornes de l'échelle (quintiles) — identique au web `breakpoints`.
  List<double> get _breakpoints {
    final List<double> values = kBeninDepartments
        .map<double>(_schoolCount)
        .toList()
      ..sort();
    final int n = values.length;
    return <double>[
      values[0],
      values[n ~/ 6],
      values[(2 * n) ~/ 6],
      values[(3 * n) ~/ 6],
      values[(4 * n) ~/ 6],
      values[(5 * n) ~/ 6],
    ];
  }

  /// Bloc de données actif (primaire ou secondaire) — identique `getActiveData`.
  _DeptStats _stats(DepartmentData d) => _level == 'secondaire'
      ? _DeptStats(
          schools: d.secondaire.schoolCount,
          students: d.secondaire.studentCount,
          teachers: d.secondaire.teacherCount,
          femalePercent: d.secondaire.femalePercent,
          publicCount: d.secondaire.publicCount,
          privateCount: d.secondaire.privateCount)
      : _DeptStats(
          schools: d.schoolCount,
          students: d.studentCount,
          teachers: d.teacherCount,
          femalePercent: d.femalePercent,
          publicCount: d.publicCount,
          privateCount: d.privateCount);

  /// Totaux nationaux % filles — moyenne pondérée comme le web
  /// `nationalTotals.femalePercent`.
  double _nationalFemalePercent({required bool secondaire}) {
    final int totalStudents = secondaire
        ? beninSecondaireTotals['students']!
        : beninTotals['students']!;
    if (totalStudents == 0) return 0;
    double girls = 0;
    for (final DepartmentData d in kBeninDepartments) {
      final _DeptStats s = _stats(d);
      girls += s.students * (s.femalePercent / 100);
    }
    return (girls / totalStudents * 100 * 10).round() / 10;
  }

  _DeptStats get _nationalTotals {
    final bool secondaire = _level == 'secondaire';
    return _DeptStats(
      schools: secondaire
          ? beninSecondaireTotals['schools']!
          : beninTotals['schools']!,
      students: secondaire
          ? beninSecondaireTotals['students']!
          : beninTotals['students']!,
      teachers: secondaire
          ? beninSecondaireTotals['teachers']!
          : beninTotals['teachers']!,
      femalePercent: _nationalFemalePercent(secondaire: secondaire),
      publicCount: secondaire
          ? beninSecondaireTotals['publicCount']!
          : beninTotals['publicCount']!,
      privateCount: secondaire
          ? beninSecondaireTotals['privateCount']!
          : beninTotals['privateCount']!,
    );
  }

  String get _filterLabel {
    final String level = _level == 'secondaire' ? 'Secondaire' : 'Primaire';
    switch (_filter) {
      case 'public':
        return 'publics · $level';
      case 'private':
        return 'privés · $level';
      default:
        return 'tous statuts · $level';
    }
  }

  String get _caption {
    final String entity =
        _level == 'secondaire' ? 'établissements' : 'écoles';
    return 'Carte : nombre d\'$entity par département · $_filterLabel';
  }

  @override
  Widget build(BuildContext context) {
    final List<double> breakpoints = _breakpoints;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kMapNavy.withValues(alpha: 0.09)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: kMapNavy.withValues(alpha: 0.10),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── En-tête : titre + filtre statut (identique page /portal web) ──
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Carte du Bénin — Données éducatives',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: kMapNavy,
                  ),
                ),
              ),
              _StatusFilter(
                value: _filter,
                onChanged: (String f) => setState(() {
                  _filter = f;
                  _selected = null;
                  _selectedPin = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // ── Onglets niveau (identique BeninMap web) ──
          _LevelTabs(
            level: _level,
            onChanged: (String l) => setState(() {
              _level = l;
              _selected = null;
              _selectedPin = null;
            }),
          ),
          const SizedBox(height: 12),

          // ── CARTE SVG + légende ──
          _BeninSvgMap(
            filter: _filter,
            level: _level,
            breakpoints: breakpoints,
            selected: _selected,
            selectedPin: _selectedPin,
            pins: _pins,
            schoolCount: _schoolCount,
            onDepartmentTap: (DepartmentData? d) =>
                setState(() {
                  _selected = d;
                  _selectedPin = null;
                  _circOpen = false;
                }),
            onPinTap: (MapSchoolPin? p) =>
                setState(() => _selectedPin = p),
          ),

          // ── Légende discrète « Moins □□□□□□ Plus » + caption (web) ──
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              const Text('Moins',
                  style: TextStyle(
                      fontSize: 9.5, color: Color(0xFF64748B))),
              const SizedBox(width: 6),
              for (final Color c in kMapColorScale) ...<Widget>[
                Container(
                  width: 26,
                  height: 13,
                  decoration: BoxDecoration(
                    color: c,
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.4)),
                  ),
                ),
                const SizedBox(width: 3),
              ],
              const Text('Plus',
                  style: TextStyle(
                      fontSize: 9.5, color: Color(0xFF64748B))),
            ],
          ),
          const SizedBox(height: 4),
          Center(
            child: Text(
              _caption,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 8.5,
                fontStyle: FontStyle.italic,
                color: Color(0xFF94A3B8),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // ── Panneau de détail : département sélectionné ou national ──
          if (_selected != null)
            _DepartmentPanel(
              key: ValueKey<DepartmentData>(_selected!),
              dept: _selected!,
              stats: _stats(_selected!),
              level: _level,
              circOpen: _circOpen,
              onToggleCirc: () =>
                  setState(() => _circOpen = !_circOpen),
              onClose: () => setState(() => _selected = null),
            )
          else
            _NationalPanel(
              key: ValueKey<String>('national-$_level-$_filter'),
              totals: _nationalTotals,
              level: _level,
              breakpoints: breakpoints,
              schoolCount: _schoolCount,
              onSelect: (DepartmentData d) => setState(() {
                _selected = d;
                _selectedPin = null;
                _circOpen = false;
              }),
            ),

          // ── Panneau écoles Academia Helm (épingles) — si des écoles ──
          if (_pins.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _SchoolsPanel(
              pins: _pins,
              selected: _selectedPin,
              departments: kBeninDepartments,
              onSelectDept: (DepartmentData d) => setState(() {
                _selected = d;
                _selectedPin = null;
              }),
              onSelectPin: (MapSchoolPin? p) =>
                  setState(() => _selectedPin = p),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bloc de statistiques affiché dans les panneaux (même shape que le web).
class _DeptStats {
  final int schools;
  final int students;
  final int teachers;
  final double femalePercent;
  final int publicCount;
  final int privateCount;
  const _DeptStats({
    required this.schools,
    required this.students,
    required this.teachers,
    required this.femalePercent,
    required this.publicCount,
    required this.privateCount,
  });
}

/// ── Filtre statut « Tous / Public / Privé » — identique page /portal web ──
class _StatusFilter extends StatelessWidget {
  const _StatusFilter({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final Map<String, String> labels = <String, String>{
      'all': 'Tous',
      'public': 'Public',
      'private': 'Privé',
    };
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: kMapNavy.withValues(alpha: 0.13)),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: labels.entries
            .map((MapEntry<String, String> e) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(e.key),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 9, vertical: 6),
                    color: value == e.key
                        ? null
                        : Colors.transparent,
                    decoration: value == e.key
                        ? const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: <Color>[kMapNavy, kMapBlue],
                            ),
                          )
                        : null,
                    child: Text(
                      e.value,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: value == e.key
                            ? Colors.white
                            : kMapNavy,
                      ),
                    ),
                  ),
                ))
            .toList(),
      ),
    );
  }
}

/// ── Onglets niveau « Maternel & Primaire / Secondaire » (web BeninMap) ──
class _LevelTabs extends StatelessWidget {
  const _LevelTabs({required this.level, required this.onChanged});
  final String level;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final List<(String, String, IconData)> tabs = <(String, String, IconData)>[
      ('primaire', 'Maternel & Primaire', Icons.menu_book_outlined),
      ('secondaire', 'Secondaire', Icons.cast_for_education),
    ];
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: tabs
            .map(((String, String, IconData) t) => Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(t.$1),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        gradient: level == t.$1
                            ? const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[kMapNavy, kMapBlue])
                            : null,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(t.$3,
                              size: 13,
                              color: level == t.$1
                                  ? Colors.white
                                  : const Color(0xFF475569)),
                          const SizedBox(width: 5),
                          Text(
                            t.$2,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: level == t.$1
                                  ? Colors.white
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ))
            .toList(),
      ),
    );
  }
}

/// ── CARTE SVG — CustomPaint + tap départements / épingles ──
class _BeninSvgMap extends StatelessWidget {
  const _BeninSvgMap({
    required this.filter,
    required this.level,
    required this.breakpoints,
    required this.selected,
    required this.selectedPin,
    required this.pins,
    required this.schoolCount,
    required this.onDepartmentTap,
    required this.onPinTap,
  });

  final String filter;
  final String level;
  final List<double> breakpoints;
  final DepartmentData? selected;
  final MapSchoolPin? selectedPin;
  final List<MapSchoolPin> pins;
  final double Function(DepartmentData) schoolCount;
  final ValueChanged<DepartmentData?> onDepartmentTap;
  final ValueChanged<MapSchoolPin?> onPinTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = c.maxWidth;
        final double h = w * kSvgViewBoxH / kSvgViewBoxW;
        return SizedBox(
          width: w,
          height: h,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (TapUpDetails d) => _handleTap(d.localPosition, w, h),
            child: CustomPaint(
              size: Size(w, h),
              painter: _BeninMapPainter(
                filter: filter,
                level: level,
                breakpoints: breakpoints,
                selected: selected,
                selectedPin: selectedPin,
                pins: pins,
                schoolCount: schoolCount,
              ),
            ),
          ),
        );
      },
    );
  }

  /// Conversion pixel → unités SVG + hit-test (épingles d'abord, puis
  /// départements via Path.contains — identique à la hiérarchie web).
  void _handleTap(Offset local, double w, double h) {
    final double scale =
        math.min(w / kSvgViewBoxW, h / kSvgViewBoxH);
    final Offset centered = Offset(
      local.dx - (w - kSvgViewBoxW * scale) / 2,
      local.dy - (h - kSvgViewBoxH * scale) / 2,
    );
    final Offset svgPoint = Offset(
      centered.dx / scale,
      centered.dy / scale,
    );

    // 1) Épingles (rayon 6 + marge 4, comme la hit-area web).
    for (final MapSchoolPin pin in pins) {
      final double dist = (Offset(pin.x, pin.y) - svgPoint).distance;
      if (dist <= 10) {
        onPinTap(selectedPin?.school.id == pin.school.id ? null : pin);
        return;
      }
    }

    // 2) Départements.
    for (final DepartmentData dept in kBeninDepartments) {
      final String? d = kDeptPaths[dept.code];
      if (d == null) continue;
      if (svgPathToFlutterPath(d).contains(svgPoint)) {
        onDepartmentTap(selected?.code == dept.code ? null : dept);
        return;
      }
    }
    // Clic hors carte → désélection (comme le clic hors path web).
    onDepartmentTap(null);
    onPinTap(null);
  }
}

class _BeninMapPainter extends CustomPainter {
  _BeninMapPainter({
    required this.filter,
    required this.level,
    required this.breakpoints,
    required this.selected,
    required this.selectedPin,
    required this.pins,
    required this.schoolCount,
  });

  final String filter;
  final String level;
  final List<double> breakpoints;
  final DepartmentData? selected;
  final MapSchoolPin? selectedPin;
  final List<MapSchoolPin> pins;
  final double Function(DepartmentData) schoolCount;

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = math.min(
        size.width / kSvgViewBoxW, size.height / kSvgViewBoxH);
    canvas.save();
    canvas.translate(
      (size.width - kSvgViewBoxW * scale) / 2,
      (size.height - kSvgViewBoxH * scale) / 2,
    );
    canvas.scale(scale, scale);

    // ── Départements ──
    for (final DepartmentData dept in kBeninDepartments) {
      final String? d = kDeptPaths[dept.code];
      if (d == null) continue;
      final bool isActive = selected?.code == dept.code;
      final Path path = svgPathToFlutterPath(d);

      final Paint fill = Paint()
        ..style = PaintingStyle.fill
        ..color = getDiscreteColor(schoolCount(dept), breakpoints);
      canvas.drawPath(path, fill);

      final Paint stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isActive ? 2.5 : 1
        ..color = isActive ? kMapGold : Colors.white.withValues(alpha: 0.7);
      canvas.drawPath(path, stroke);

      // Label (uppercase, couleur blanc .92 / gold si actif — web).
      final List<double>? pos = kDeptLabels[dept.code];
      if (pos != null) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: dept.name.toUpperCase(),
            style: TextStyle(
              color: isActive
                  ? kMapGold
                  : Colors.white.withValues(alpha: 0.92),
              fontSize: isActive ? 8 : 6.5,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
        );
        tp.layout();
        tp.paint(canvas,
            Offset(pos[0] - tp.width / 2, pos[1] - tp.height / 2));
      }
    }

    // ── Épingles écoles Academia Helm (cercle navy + anneau or) ──
    for (final MapSchoolPin pin in pins) {
      final bool isHovered = selectedPin?.school.id == pin.school.id;
      const double pinR = 6;
      // Anneau « pulse » statique (le web anime le rayon 6→11).
      canvas.drawCircle(
        Offset(pin.x, pin.y),
        pinR + 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = kMapGold.withValues(alpha: 0.5),
      );
      canvas.drawCircle(
        Offset(pin.x, pin.y),
        pinR,
        Paint()
          ..color = isHovered ? kMapGold : kMapNavy
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        Offset(pin.x, pin.y),
        pinR,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isHovered ? 1.2 : 0.6
          ..color = kMapGold,
      );
      // Point central blanc (à la place du logo web, trop petit ici).
      canvas.drawCircle(
          Offset(pin.x, pin.y), 1.6, Paint()..color = Colors.white);
    }

    // ── Info-bulle du département sélectionné (comme le hover web) ──
    if (selected != null) {
      final List<double>? pos = kDeptLabels[selected!.code];
      if (pos != null) {
        final String text = '${selected!.name} — '
            '${formatNumber(_countFor(selected!))} '
            '${level == 'secondaire' ? 'étab.' : 'écoles'}';
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 7.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        );
        tp.layout();
        final double lx = pos[0];
        final double ly = pos[1] - 28;
        final RRect bubble = RRect.fromRectAndRadius(
          Rect.fromLTWH(lx - 68, ly - 20, 136, 22),
          const Radius.circular(6),
        );
        canvas.drawRRect(
            bubble, Paint()..color = kMapNavyDark.withValues(alpha: 0.92));
        canvas.drawRRect(
          bubble,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5
            ..color = kMapGold,
        );
        tp.paint(canvas, Offset(lx - tp.width / 2, ly - 13));
      }
    }

    canvas.restore();
  }

  int _countFor(DepartmentData d) => schoolCount(d).round();

  @override
  bool shouldRepaint(_BeninMapPainter old) =>
      old.filter != filter ||
      old.level != level ||
      old.selected?.code != selected?.code ||
      old.selectedPin?.school.id != selectedPin?.school.id ||
      !identical(old.pins, pins) ||
      old.breakpoints.toString() != breakpoints.toString();
}

/* ═══════════════════ PANNEAUX DE DÉTAIL (identiques web) ═════════════════ */

/// En-tête de panneau — dégradé navy + pastille or décorative (web).
class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.overline,
    required this.title,
    required this.subtitle,
    this.dark = true,
    this.onClose,
  });

  final String overline;
  final String title;
  final String subtitle;
  final bool dark;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const <Color>[kMapNavyDark, kMapNavy]
              : const <Color>[kMapNavy, kMapBlue],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned(
            right: -24,
            top: -24,
            child: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: kMapGold.withValues(alpha: 0.10),
              ),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      overline.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.1,
                        color: kMapGoldLight,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: const Color(0xFFBFDBFE),
                      ),
                    ),
                  ],
                ),
              ),
              if (onClose != null)
                GestureDetector(
                  onTap: onClose,
                  child: const Icon(Icons.close,
                      size: 16, color: Colors.white70),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Grille 2×2 de stat cards (Écoles / Apprenants / Enseignants / % Filles).
class _StatGrid extends StatelessWidget {
  const _StatGrid({required this.stats, required this.schoolsLabel});
  final _DeptStats stats;
  final String schoolsLabel;

  @override
  Widget build(BuildContext context) {
    final List<(IconData, String, String)> cards = <(IconData, String, String)>[
      (Icons.school_outlined, schoolsLabel, formatNumber(stats.schools)),
      (Icons.groups, 'Apprenants', formatNumber(stats.students)),
      (Icons.cast_for_education, 'Enseignants', formatNumber(stats.teachers)),
      (Icons.bar_chart, '% Filles', '${stats.femalePercent}%'),
    ];
    return Column(
      children: <Widget>[
        for (int i = 0; i < cards.length; i += 2)
          Row(
            children: <Widget>[
              for (int j = i; j < math.min(i + 2, cards.length); j++)
                Expanded(
                  child: Container(
                    margin: EdgeInsets.only(
                        left: j == i ? 0 : 4, bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: const Color(0xFFF1F5F9)),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          kMapBlue.withValues(alpha: 0.03),
                          kMapBlue.withValues(alpha: 0.01),
                        ],
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(cards[j].$1,
                            size: 13, color: kMapBlue),
                        const SizedBox(width: 5),
                        Text(
                          cards[j].$2,
                          style: const TextStyle(
                              fontSize: 9.5,
                              color: Color(0xFF64748B)),
                        ),
                        const Spacer(),
                        Text(
                          cards[j].$3,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: kMapBlue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Répartition Public / Privé — deux barres animées navy / or (web).
class _PublicPrivateBars extends StatelessWidget {
  const _PublicPrivateBars({
    required this.publicCount,
    required this.privateCount,
    required this.schoolCount,
  });

  final int publicCount;
  final int privateCount;
  final int schoolCount;

  @override
  Widget build(BuildContext context) {
    final double publicPct =
        schoolCount > 0 ? publicCount / schoolCount * 100 : 0;
    final double privatePct =
        schoolCount > 0 ? privateCount / schoolCount * 100 : 0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'RÉPARTITION PUBLIC / PRIVÉ',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 8),
          _BarRow(
              label: 'Public',
              value: publicCount,
              pct: publicPct,
              color: kMapNavy),
          const SizedBox(height: 8),
          _BarRow(
              label: 'Privé',
              value: privateCount,
              pct: privatePct,
              color: kMapGold),
        ],
      ),
    );
  }
}

class _BarRow extends StatelessWidget {
  const _BarRow({
    required this.label,
    required this.value,
    required this.pct,
    required this.color,
  });
  final String label;
  final int value;
  final double pct;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(label,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF334155))),
            const SizedBox(width: 6),
            Text(
              '${formatNumber(value)} (${pct.toStringAsFixed(1)}%)',
              style: const TextStyle(
                  fontSize: 10.5, color: Color(0xFF64748B)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 8,
            color: const Color(0xFFE2E8F0),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: pct / 100),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOut,
              builder: (BuildContext context, double t, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: t,
                child: Container(color: color),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Ligne source — identique au web.
class _SourceLine extends StatelessWidget {
  const _SourceLine({required this.level});
  final String level;

  @override
  Widget build(BuildContext context) {
    return Text(
      'Source : ${level == 'primaire'
          ? 'MEMP — emp.educmaster.bj'
          : 'MESTFP — secondaire.educmaster.bj'} · 2025-2026',
      textAlign: TextAlign.center,
      style: const TextStyle(
          fontSize: 8.5, color: Color(0xFF94A3B8)),
    );
  }
}

/// ── PANNEAU NATIONAL (aucun département sélectionné) ──
class _NationalPanel extends StatelessWidget {
  const _NationalPanel({
    super.key,
    required this.totals,
    required this.level,
    required this.breakpoints,
    required this.schoolCount,
    required this.onSelect,
  });

  final _DeptStats totals;
  final String level;
  final List<double> breakpoints;
  final double Function(DepartmentData) schoolCount;
  final ValueChanged<DepartmentData> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _PanelHeader(
            overline: 'République du Bénin',
            title: 'Statistiques Nationales',
            subtitle:
                '${kBeninDepartments.length} départements · ${level == 'secondaire' ? 'Secondaire' : 'Primaire'}',
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _StatGrid(
                  stats: totals,
                  schoolsLabel: level == 'secondaire' ? 'Étab.' : 'Écoles',
                ),
                _PublicPrivateBars(
                  publicCount: totals.publicCount,
                  privateCount: totals.privateCount,
                  schoolCount: totals.schools,
                ),
                const SizedBox(height: 10),
                const Text(
                  'DÉPARTEMENTS',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 4),
                for (final DepartmentData dept in kBeninDepartments)
                  _DeptListTile(
                    dept: dept,
                    color:
                        getDiscreteColor(schoolCount(dept), breakpoints),
                    value: formatNumber(schoolCount(dept).round()),
                    onTap: () => onSelect(dept),
                  ),
                const SizedBox(height: 8),
                Center(child: _SourceLine(level: level)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Ligne département (liste nationale) — pastille couleur + valeur (web).
class _DeptListTile extends StatelessWidget {
  const _DeptListTile({
    required this.dept,
    required this.color,
    required this.value,
    required this.onTap,
  });
  final DepartmentData dept;
  final Color color;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.4)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                dept.name,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: kMapBlue,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right,
                size: 12, color: Color(0xFFCBD5E1)),
          ],
        ),
      ),
    );
  }
}

/// ── PANNEAU DÉPARTEMENT SÉLECTIONNÉ (stats + circonscriptions + communes) ──
class _DepartmentPanel extends StatelessWidget {
  const _DepartmentPanel({
    super.key,
    required this.dept,
    required this.stats,
    required this.level,
    required this.circOpen,
    required this.onToggleCirc,
    required this.onClose,
  });

  final DepartmentData dept;
  final _DeptStats stats;
  final String level;
  final bool circOpen;
  final VoidCallback onToggleCirc;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _PanelHeader(
            overline: 'Département',
            title: dept.name,
            subtitle: '${dept.capital} · ${formatNumber(dept.area)} km²',
            dark: false,
            onClose: onClose,
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _StatGrid(
                  stats: stats,
                  schoolsLabel: level == 'secondaire' ? 'Étab.' : 'Écoles',
                ),
                _PublicPrivateBars(
                  publicCount: stats.publicCount,
                  privateCount: stats.privateCount,
                  schoolCount: stats.schools,
                ),
                // Circonscriptions scolaires (primaire uniquement — web).
                if (level == 'primaire' &&
                    dept.circumscriptions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 10),
                  _CircumscriptionsCard(
                    dept: dept,
                    open: circOpen,
                    onToggle: onToggleCirc,
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  'Communes (${dept.communes.length})',
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: dept.communes
                      .map((String c) => Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: kMapNavy.withValues(alpha: 0.03),
                              border: Border.all(
                                  color:
                                      kMapNavy.withValues(alpha: 0.09)),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                const Icon(Icons.location_on_outlined,
                                    size: 9, color: kMapBlue),
                                const SizedBox(width: 2),
                                Text(
                                  c,
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF334155),
                                  ),
                                ),
                              ],
                            ),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 10),
                Center(child: _SourceLine(level: level)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Circonscriptions — accordéon + table CS/Éc./App./Ens./%F (web).
class _CircumscriptionsCard extends StatelessWidget {
  const _CircumscriptionsCard({
    required this.dept,
    required this.open,
    required this.onToggle,
  });
  final DepartmentData dept;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.location_on_outlined,
                      size: 12, color: kMapGold),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'CIRCONSCRIPTIONS (${dept.circumscriptions.length})',
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: kMapNavy,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.keyboard_arrow_down,
                        size: 14, color: Color(0xFF94A3B8)),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Container(
              constraints: const BoxConstraints(maxHeight: 208),
              decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFF1F5F9)))),
              child:               ZoomableTable(  // ⭐ pinch-zoom
                child: SingleChildScrollView(
                child: Table(
                  defaultVerticalAlignment:
                      TableCellVerticalAlignment.middle,
                  columnWidths: const <int, TableColumnWidth>{
                    0: FlexColumnWidth(2.2),
                    1: FlexColumnWidth(1),
                    2: FlexColumnWidth(1.4),
                    3: FlexColumnWidth(1.2),
                    4: FlexColumnWidth(1),
                  },
                  children: <TableRow>[
                    TableRow(
                      decoration: BoxDecoration(
                          color: kMapNavy.withValues(alpha: 0.03)),
                      children: const <Widget>[
                        _Th('CS', TextAlign.left),
                        _Th('Éc.', TextAlign.right),
                        _Th('App.', TextAlign.right),
                        _Th('Ens.', TextAlign.right),
                        _Th('%F', TextAlign.right),
                      ],
                    ),
                    for (int i = 0;
                        i < dept.circumscriptions.length;
                        i++)
                      TableRow(
                        decoration: BoxDecoration(
                            color: i.isEven
                                ? Colors.white
                                : const Color(0xFFF8FAFC)),
                        children: <Widget>[
                          _Td(dept.circumscriptions[i].name,
                              TextAlign.left,
                              bold: true),
                          _Td(formatNumber(
                                  dept.circumscriptions[i].schoolCount),
                              TextAlign.right,
                              color: kMapNavy,
                              bold: true),
                          _Td(formatNumber(
                                  dept.circumscriptions[i].studentCount),
                              TextAlign.right),
                          _Td(formatNumber(
                                  dept.circumscriptions[i].teacherCount),
                              TextAlign.right),
                          _Td(
                            '${dept.circumscriptions[i].femalePercent}%',
                            TextAlign.right,
                            color: dept.circumscriptions[i]
                                        .femalePercent >=
                                    48
                                ? const Color(0xFF16A34A)
                                : const Color(0xFFDC2626),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Th extends StatelessWidget {
  const _Th(this.text, this.align);
  final String text;
  final TextAlign align;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          text,
          textAlign: align,
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            color: Color(0xFF475569),
          ),
        ),
      );
}

class _Td extends StatelessWidget {
  const _Td(this.text, this.align,
      {this.bold = false, this.color});
  final String text;
  final TextAlign align;
  final bool bold;
  final Color? color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(6),
        child: Text(
          text,
          textAlign: align,
          style: TextStyle(
            fontSize: 9,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color ?? const Color(0xFF475569),
          ),
        ),
      );
}

/// ── PANNEAU ÉCOLES ACADEMIA HELM (épingles) — identique au web ──
class _SchoolsPanel extends StatelessWidget {
  const _SchoolsPanel({
    super.key,
    required this.pins,
    required this.selected,
    required this.departments,
    required this.onSelectDept,
    required this.onSelectPin,
  });

  final List<MapSchoolPin> pins;
  final MapSchoolPin? selected;
  final List<DepartmentData> departments;
  final ValueChanged<DepartmentData> onSelectDept;
  final ValueChanged<MapSchoolPin?> onSelectPin;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 380),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: kMapNavy.withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        child: selected != null
            ? _SchoolDetail(pin: selected!)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _PanelHeader(
                    overline: "Réseau d'écoles partenaires",
                    title: 'ÉCOLES ACADEMIA HELM',
                    subtitle:
                        '${pins.length} écoles inscrites · Bénin',
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: const Color(0xFFF1F5F9)),
                            gradient: LinearGradient(
                              colors: <Color>[
                                kMapGold.withValues(alpha: 0.03),
                                kMapGold.withValues(alpha: 0.01),
                              ],
                            ),
                          ),
                          child: Column(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  const Icon(Icons.school_outlined,
                                      size: 12, color: kMapGold),
                                  const SizedBox(width: 4),
                                  const Text(
                                    'Écoles Academia Helm',
                                    style: TextStyle(
                                        fontSize: 9,
                                        color: Color(0xFF64748B)),
                                  ),
                                  const Spacer(),
                                  Text(
                                    '${pins.length}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: kMapGold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Touchez un département pour voir les écoles inscrites',
                                style: TextStyle(
                                    fontSize: 8,
                                    color: Color(0xFF94A3B8)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'DÉPARTEMENTS',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final DepartmentData dept in departments)
                          _AhDeptRow(
                            dept: dept,
                            count: pins
                                .where((MapSchoolPin p) =>
                                    p.deptCode == dept.code)
                                .length,
                            onTap: () => onSelectDept(dept),
                          ),
                        const SizedBox(height: 8),
                        const Center(
                          child: Text('Source : Academia Helm',
                              style: TextStyle(
                                  fontSize: 8,
                                  color: Color(0xFF94A3B8))),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Ligne département du panneau AH — compte d'écoles inscrites (web).
class _AhDeptRow extends StatelessWidget {
  const _AhDeptRow({
    required this.dept,
    required this.count,
    required this.onTap,
  });
  final DepartmentData dept;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: <Widget>[
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: kMapNavy,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.4)),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                dept.name.toUpperCase(),
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF334155),
                ),
              ),
            ),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                color: count > 0 ? kMapGold : kMapBlue,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right,
                size: 10, color: Color(0xFFCBD5E1)),
          ],
        ),
      ),
    );
  }
}

/// Détail d'une école sélectionnée (tap épingle) — en-tête navy (web).
class _SchoolDetail extends StatelessWidget {
  const _SchoolDetail({required this.pin});
  final MapSchoolPin pin;

  @override
  Widget build(BuildContext context) {
    final PublicSchool s = pin.school;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[kMapNavy, kMapBlue],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'ÉCOLE INSCRITE',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.1,
                  color: kMapGoldLight,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                s.name,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      schoolTypeBadgeLabel(s.schoolType),
                      style: const TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (s.city != null && s.city!.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 6),
                    Icon(Icons.location_on_outlined,
                        size: 10,
                        color: Colors.white.withValues(alpha: 0.8)),
                    const SizedBox(width: 2),
                    Text(
                      s.city!,
                      style: TextStyle(
                        fontSize: 9.5,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[kMapNavy, kMapBlue],
                      ),
                    ),
                    child: const Icon(Icons.school,
                        color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Département : ${getDepartmentByCode(pin.deptCode)?.name ?? pin.deptCode}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF334155),
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'École partenaire du réseau Academia Helm',
                          style: TextStyle(
                              fontSize: 8.5,
                              color: Color(0xFF94A3B8)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Center(
                child: Text('Source : Academia Helm',
                    style: TextStyle(
                        fontSize: 8, color: Color(0xFF94A3B8))),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

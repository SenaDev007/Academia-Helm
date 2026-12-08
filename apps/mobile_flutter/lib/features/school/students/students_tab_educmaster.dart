import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Educmaster » — réplique 1:1 du web (StudentInteropContent.tsx).
//
// Hub d'interopérabilité nationale : export des données élèves vers les
// systèmes ministériels (Educmaster / MEMP).
//
// Endpoints identiques au web :
//   • GET /school-levels                                   — niveaux actifs
//   • GET /students/export/educmaster-excel?academicYearId=&code=
//         (code = MATERNELLE / PRIMAIRE — fichier Excel binaire)
//   • GET /students/export/educmaster-excel-secondaire?academicYearId=&className=
//         (format officiel MEMP « Mes élèves » / Matricule EducMaster)
//
// Le web télécharge le blob xlsx côté navigateur ; sur mobile (aucun package
// fichier autorisé), l'appel est répliqué à l'identique et le lien + le nom de
// fichier renvoyés par le serveur sont affichés dans une carte + copie.
// ═══════════════════════════════════════════════════════════════════════════

class StudentsEducmasterTab extends ConsumerStatefulWidget {
  const StudentsEducmasterTab({super.key});

  @override
  ConsumerState<StudentsEducmasterTab> createState() =>
      _StudentsEducmasterTabState();
}

class _StudentsEducmasterTabState extends ConsumerState<StudentsEducmasterTab> {
  final _EducmasterRepository _repo = _EducmasterRepository(null);

  bool _loading = true;
  String? _error;
  String _yearId = '';
  List<_EduLevel> _levels = const <_EduLevel>[];

  // ⭐ Secondaire : classe à exporter (défaut = « 6e », comme le web)
  final TextEditingController _classNameCtrl = TextEditingController(text: '6e');
  static const List<String> _classSuggestions = <String>[
    '6e', '5e', '4e', '3e', '2nde', '1ère', 'Tle',
  ];

  String _syncingLevelId = '';
  bool _syncingSecondaire = false;
  String? _lastExport;
  final List<_ExportResult> _exports = <_ExportResult>[];

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  @override
  void dispose() {
    _classNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? enriched = ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      if (year.isEmpty) {
        year = await _repo.activeYearId() ?? '';
      }
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _yearId = year;
      final List<_EduLevel> levels = await _repo.schoolLevels();
      if (!mounted) return;
      // Filtre web : l.id !== 'ALL' && ['MATERNELLE','PRIMAIRE'].includes(code)
      setState(() {
        _levels = levels
            .where((_EduLevel l) =>
                l.id != 'ALL' &&
                (l.code == 'MATERNELLE' || l.code == 'PRIMAIRE'))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _EducmasterRepository.messageOf(e);
      });
    }
  }

  void _toast(String message, {bool ok = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson600,
    ));
  }

  // ── Export par niveau (Maternelle / Primaire) — GET educmaster-excel ──
  Future<void> _exportLevel(_EduLevel level) async {
    if (_yearId.isEmpty) {
      _toast('Veuillez sélectionner une année scolaire', ok: false);
      return;
    }
    setState(() => _syncingLevelId = level.id);
    final _ExportResult? r = await _repo.exportExcel(
      academicYearId: _yearId,
      code: level.code,
      fallbackFilename: 'Educmaster_${level.code}.xlsx',
    );
    if (!mounted) return;
    setState(() => _syncingLevelId = '');
    if (r == null) {
      _toast('Erreur réseau lors de l\u2019export ${level.label}', ok: false);
      return;
    }
    setState(() {
      _lastExport = '${level.label} — ${_nowStamp()}';
      _exports.insert(0, r);
    });
    _toast('Export Educmaster ${level.label} généré.');
  }

  // ── Export Secondaire (format MEMP « Mes élèves ») ──
  Future<void> _exportSecondaire() async {
    final String secondaireClass = _classNameCtrl.text.trim();
    if (_yearId.isEmpty) {
      _toast('Veuillez sélectionner une année scolaire', ok: false);
      return;
    }
    if (secondaireClass.isEmpty) return;
    setState(() => _syncingSecondaire = true);
    final _ExportResult? r = await _repo.exportSecondaireExcel(
      academicYearId: _yearId,
      className: secondaireClass,
      fallbackFilename: 'Educmaster_Secondaire_$secondaireClass.xlsx',
    );
    if (!mounted) return;
    setState(() => _syncingSecondaire = false);
    if (r == null) {
      _toast('Erreur réseau lors de l\u2019export Secondaire ($secondaireClass)', ok: false);
      return;
    }
    setState(() {
      _lastExport = 'Secondaire ($secondaireClass) — ${_nowStamp()}';
      _exports.insert(0, r);
    });
    _toast('Export Educmaster Secondaire ($secondaireClass) généré.');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          for (int i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: ShimmerBox(width: double.infinity, height: 110, radius: 14),
            ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Header dégradé (comme le web) ──
          _EduHeaderCard(lastExport: _lastExport),
          const SizedBox(height: 12),

          // ── Cartes d'export Maternelle + Primaire ──
          ...List<Widget>.generate(_levels.length, (int i) {
            final _EduLevel level = _levels[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FadeSlideIn(
                delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                child: _LevelExportCard(
                  level: level,
                  syncing: _syncingLevelId == level.id,
                  disabled: _syncingLevelId.isNotEmpty,
                  onExport: () => _exportLevel(level),
                ),
              ),
            );
          }),

          // ── Carte d'export Secondaire (format « Mes élèves » / MEMP) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 120),
            child: _SecondaireCard(
              classNameCtrl: _classNameCtrl,
              suggestions: _classSuggestions,
              syncing: _syncingSecondaire,
              onExport: _exportSecondaire,
            ),
          ),
          const SizedBox(height: 12),

          // ── Rappel de conformité ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 180),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Row(
                    children: <Widget>[
                      Icon(Icons.error_outline, size: 17, color: Color(0xFFD97706)),
                      SizedBox(width: 8),
                      Text(
                        'Rappel de conformité',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF78350F)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Avant tout export, assurez-vous que tous les élèves ont un matricule valide et que les '
                    'données obligatoires (Nom, Prénom, Date de naissance, Lieu de naissance) sont complètes. '
                    'Pour le secondaire, le numéro Educmaster est obligatoire (sans lui, l\u2019élève ne sera pas '
                    'inclus dans l\u2019export).',
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: Color(0xFF92400E)),
                  ),
                ],
              ),
            ),
          ),

          // ── Fichiers générés (URL exploitables + copie) ──
          if (_exports.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Container(width: 3, height: 14, color: HelmPalette.navy700),
                const SizedBox(width: 8),
                const Text(
                  'Fichiers générés lors de cette session',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ..._exports.map((_ExportResult e) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ExportResultCard(result: e),
                )),
          ],
        ],
      ),
    );
  }

  static String _nowStamp() {
    final DateTime now = DateTime.now();
    final String d = now.day.toString().padLeft(2, '0');
    final String m = now.month.toString().padLeft(2, '0');
    final String h = now.hour.toString().padLeft(2, '0');
    final String min = now.minute.toString().padLeft(2, '0');
    return '$d/$m/${now.year} à $h:$min';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Header — « Educmaster — Interopérabilité nationale » + Service actif
// ═══════════════════════════════════════════════════════════════════════════
class _EduHeaderCard extends StatelessWidget {
  const _EduHeaderCard({required this.lastExport});

  final String? lastExport;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
              ),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(15),
                topRight: Radius.circular(15),
              ),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(Icons.public, size: 19, color: Color(0xFF2563EB)),
                ),
                const SizedBox(width: 11),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Educmaster — Interopérabilité nationale',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900),
                      ),
                      SizedBox(height: 1),
                      Text(
                        'Export des données élèves vers les systèmes ministériels',
                        style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Column(
                  children: <Widget>[
                    _PulsingDot(),
                    SizedBox(height: 3),
                    Text(
                      'SERVICE ACTIF',
                      style: TextStyle(
                          fontSize: 7.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (lastExport != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5).withValues(alpha: 0.55),
                border: Border(
                  top: BorderSide(color: HelmPalette.borderLight),
                ),
                borderRadius: const BorderRadius.only(
                  bottomLeft: Radius.circular(15),
                  bottomRight: Radius.circular(15),
                ),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.check_circle, size: 14, color: Color(0xFF059669)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'Dernier export : $lastExport',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF047857)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Point vert pulsant (animate-pulse du web, boucle 2 s).
class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: HelmMotion.pulseLoop,
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (BuildContext context, _) {
        return Opacity(
          opacity: 0.45 + 0.55 * _c.value,
          child: Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Color(0xFF10B981),
              shape: BoxShape.circle,
            ),
          ),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte d'export par niveau (Maternelle / Primaire) — icône Excel vert #217346
// ═══════════════════════════════════════════════════════════════════════════
class _LevelExportCard extends StatelessWidget {
  const _LevelExportCard({
    required this.level,
    required this.syncing,
    required this.disabled,
    required this.onExport,
  });

  final _EduLevel level;
  final bool syncing;
  final bool disabled;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.table_chart, size: 17, color: Color(0xFF217346)),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            'Educmaster — ${level.displayLabel}',
            style: const TextStyle(
                fontSize: 13, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 3),
          Text(
            'Génération du fichier Excel conforme au template gouvernemental '
            'pour le niveau ${level.displayLabel.toLowerCase()}.',
            style: const TextStyle(
                fontSize: 10.5, height: 1.4, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          _ExportButton(
            label: syncing ? 'Export...' : 'Exporter ${level.code}',
            icon: Icons.download,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF2563EB), Color(0xFF1D4ED8)],
            ),
            loading: syncing,
            onPressed: disabled ? null : onExport,
            height: 42,
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte d'export Secondaire — format MEMP « Mes élèves » (Matricule EducMaster)
// ═══════════════════════════════════════════════════════════════════════════
class _SecondaireCard extends StatefulWidget {
  const _SecondaireCard({
    required this.classNameCtrl,
    required this.suggestions,
    required this.syncing,
    required this.onExport,
  });

  final TextEditingController classNameCtrl;
  final List<String> suggestions;
  final bool syncing;
  final VoidCallback onExport;

  @override
  State<_SecondaireCard> createState() => _SecondaireCardState();
}

class _SecondaireCardState extends State<_SecondaireCard> {
  @override
  void initState() {
    super.initState();
    // Réactivité locale : le libellé du bouton et les chips suivent le champ.
    widget.classNameCtrl.addListener(_onChange);
  }

  @override
  void didUpdateWidget(_SecondaireCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.classNameCtrl != widget.classNameCtrl) {
      oldWidget.classNameCtrl.removeListener(_onChange);
      widget.classNameCtrl.addListener(_onChange);
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.classNameCtrl.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextEditingController classNameCtrl = widget.classNameCtrl;
    final List<String> suggestions = widget.suggestions;
    final bool syncing = widget.syncing;
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.table_chart, size: 17, color: Color(0xFF217346)),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Educmaster — Secondaire',
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Export des matricules Educmaster au format officiel MEMP (feuille « Mes élèves »).',
                      style: TextStyle(fontSize: 10.5, height: 1.35, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'CLASSE À EXPORTER',
            style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.95)),
          ),
          const SizedBox(height: 5),
          TextField(
            controller: classNameCtrl,
            decoration: InputDecoration(
              hintText: 'ex : 6e, 5e, 4e, 3e...',
              hintStyle: const TextStyle(fontSize: 11.5, color: HelmPalette.borderInput),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              filled: true,
              fillColor: Colors.white,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: HelmPalette.borderInput.withValues(alpha: 0.8)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: HelmPalette.navy700),
              ),
            ),
            style: const TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: suggestions.map((String c) {
              final bool active = classNameCtrl.text == c;
              return Material(
                color: active ? const Color(0xFF2563EB) : Colors.white,
                borderRadius: BorderRadius.circular(7),
                child: InkWell(
                  onTap: () {
                    classNameCtrl.text = c;
                    classNameCtrl.selection = TextSelection.collapsed(offset: classNameCtrl.text.length);
                  },
                  borderRadius: BorderRadius.circular(7),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: active ? const Color(0xFF2563EB) : HelmPalette.borderInput,
                      ),
                    ),
                    child: Text(
                      c,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: active ? Colors.white : HelmPalette.graphite500,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Important',
                  style: TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF1E40AF)),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Les élèves sans numéro Educmaster renseigné seront exclus du fichier. '
                  'Le numéro Educmaster doit être saisi lors de l\u2019inscription de l\u2019élève '
                  '(Étape 1 : Identité → champ « Numéro Educmaster »).',
                  style: TextStyle(
                      fontSize: 10.5, height: 1.45, color: Color(0xFF1D4ED8)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _ExportButton(
            label: syncing
                ? 'Export...'
                : 'Exporter Secondaire (${classNameCtrl.text.trim().isEmpty ? '…' : classNameCtrl.text.trim()})',
            icon: Icons.download,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[Color(0xFF059669), Color(0xFF047857)],
            ),
            loading: syncing,
            onPressed:
                (classNameCtrl.text.trim().isEmpty || syncing) ? null : widget.onExport,
            height: 42,
          ),
        ],
      ),
    );
  }
}

/// Bouton d'export pleine largeur (dégradé bleu-600 / emerald-600 du web).
class _ExportButton extends StatelessWidget {
  const _ExportButton({
    required this.label,
    required this.icon,
    required this.gradient,
    required this.loading,
    required this.onPressed,
    required this.height,
  });

  final String label;
  final IconData icon;
  final LinearGradient gradient;
  final bool loading;
  final VoidCallback? onPressed;
  final double height;

  @override
  Widget build(BuildContext context) {
    return GradientButton(
      label: label,
      icon: icon,
      gradient: gradient,
      loading: loading,
      onPressed: onPressed,
      height: height,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Carte résultat d'export — URL + nom de fichier + copie (Clipboard)
// ═══════════════════════════════════════════════════════════════════════════
class _ExportResultCard extends StatelessWidget {
  const _ExportResultCard({required this.result});

  final _ExportResult result;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8F5E9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.check_circle, size: 16, color: Color(0xFF217346)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      result.filename,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                    Text(
                      result.requestUrl,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, fontFamily: 'monospace', color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  onTap: () async {
                    await Clipboard.setData(
                        ClipboardData(text: '${result.requestUrl}\n${result.filename}'));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Lien de l\u2019export copié.'),
                      backgroundColor: HelmPalette.emeraldDeep,
                    ));
                  },
                  borderRadius: BorderRadius.circular(9),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.copy, size: 12, color: Color(0xFF1D4ED8)),
                        SizedBox(width: 5),
                        Text(
                          'Copier',
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1D4ED8)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers _getRaw/_get/_clean que students_repository
// + GET binaires (ResponseMode.bytes) pour les exports Excel.
// ═══════════════════════════════════════════════════════════════════════════
class _EducmasterRepository {
  _EducmasterRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository Educmaster');
    }
    return d;
  }

  // GET /school-levels — niveaux scolaires actifs du tenant.
  Future<List<_EduLevel>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const <dynamic>[]) : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_EduLevel.fromJson)
        .toList();
  }

  // GET /students/export/educmaster-excel?academicYearId=&code= — Excel binaire.
  Future<_ExportResult?> exportExcel({
    required String academicYearId,
    required String code,
    required String fallbackFilename,
  }) =>
      _export(
        '/students/export/educmaster-excel',
        query: <String, dynamic>{'academicYearId': academicYearId, 'code': code},
        fallbackFilename: fallbackFilename,
      );

  // GET /students/export/educmaster-excel-secondaire?academicYearId=&className=
  Future<_ExportResult?> exportSecondaireExcel({
    required String academicYearId,
    required String className,
    required String fallbackFilename,
  }) =>
      _export(
        '/students/export/educmaster-excel-secondaire',
        query: <String, dynamic>{'academicYearId': academicYearId, 'className': className},
        fallbackFilename: fallbackFilename,
      );

  // Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  /// GET binaire répliquant le fetch blob du web — renvoie le chemin appelé +
  /// le nom de fichier du header Content-Disposition (fallback générique).
  Future<_ExportResult?> _export(
    String path, {
    required Map<String, dynamic> query,
    required String fallbackFilename,
  }) async {
    try {
      final Response<List<int>> res = await dio.get<List<int>>(
        path,
        queryParameters: _clean(query),
        options: Options(responseType: ResponseType.bytes),
      );
      String filename = fallbackFilename;
      final String? disposition = res.headers.value('content-disposition');
      if (disposition != null) {
        final RegExp regex = RegExp(
            'filename\\*?=(?:UTF-8\'\')?"?([^";]+)"?',
            caseSensitive: false);
        final RegExpMatch? match = regex.firstMatch(disposition);
        if (match != null) {
          try {
            filename = Uri.decodeComponent(match.group(1)!);
          } catch (_) {
            filename = match.group(1)!;
          }
        }
      }
      final Uri uri = res.requestOptions.uri;
      return _ExportResult(requestUrl: uri.toString(), filename: filename);
    } catch (_) {
      return null; // échec silencieux → toast géré par l'UI
    }
  }

  // ── Bas niveau ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés
// ═══════════════════════════════════════════════════════════════════════════

/// Niveau scolaire (GET /school-levels).
class _EduLevel {
  final String id;
  final String code;
  final String label;
  final bool isActive;
  const _EduLevel({
    required this.id,
    required this.code,
    required this.label,
    required this.isActive,
  });

  String get displayLabel => label.isNotEmpty ? label : code;

  factory _EduLevel.fromJson(Map<String, dynamic> json) => _EduLevel(
        id: _s(json['id']) ?? '',
        code: _s(json['code']) ?? '',
        label: _s(json['label'] ?? json['name']) ?? '',
        isActive: json['isActive'] != false,
      );
}

/// Résultat d'un export — lien exact appelé + nom de fichier serveur.
class _ExportResult {
  final String requestUrl;
  final String filename;
  const _ExportResult({required this.requestUrl, required this.filename});
}

// ── Helpers de parsing (copies locales) ──
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

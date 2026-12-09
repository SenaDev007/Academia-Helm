import 'package:flutter/material.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Sheets du module Vie Scolaire — réplique des modals web
// (`DisciplineWorkspace.tsx`) en bottom-sheets Flutter :
//   • SanctionSheet        — création de sanction (POST sanctions)
//   • RuleSheet            — création / édition de règle (POST / PUT rules)
//   • ConductSettingsSheet — référence + seuil critique (PUT settings)
//   • DiscConfirmSheet     — confirmation générique (annulation de sanction,
//     suppression de règle) avec motif obligatoire optionnel
// Responsive : contenu limité à 560 px et centré sur tablette
// (ConstrainedBox + Center), pleine largeur sur smartphone ; fond blanc,
// padding 18, coins hauts arrondis 18 (voir [discShowModalSheet]).
// ═══════════════════════════════════════════════════════════════════════════

/// Ouvre un bottom-sheet standard du module (fond blanc, coins hauts 18,
/// isScrollControlled pour laisser place au clavier).
Future<T?> discShowModalSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext ctx) => child,
  );
}

/// Snackbar succès / échec du module (émeraude / crimson, behavior floating).
void discShowSnack(BuildContext context,
    {required String message, required bool ok}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
}

/// Formate un nombre « à la web » : entier sans décimales, sinon décimal brut.
String discFormatNum(num v) {
  final double d = v.toDouble();
  return d == d.roundToDouble() ? d.toInt().toString() : d.toString();
}

/// Parse une saisie numérique (tolère la virgule décimale FR).
double discParseNum(String raw) =>
    double.tryParse(raw.trim().replaceAll(',', '.')) ?? 0;

// ─── Squelette commun des sheets ────────────────────────────────────────────

/// Cadre commun : en-tête (icône + titre + fermer), corps scrollable,
/// pied de boutons ; centré et borné à [maxWidth] sur tablette.
class DiscSheetFrame extends StatelessWidget {
  const DiscSheetFrame({
    super.key,
    required this.title,
    required this.icon,
    required this.accent,
    required this.children,
    required this.footer,
    this.headerBg = const Color(0xFFEFF6FF),
    this.maxWidth = 560,
  });

  final String title;
  final IconData icon;
  final Color accent;
  final Color headerBg;
  final List<Widget> children;
  final Widget footer;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: headerBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(icon, size: 19, color: accent),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () => Navigator.of(context).pop(),
                            borderRadius: BorderRadius.circular(8),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.close,
                                  size: 18, color: HelmPalette.graphite500),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...children,
                    const SizedBox(height: 18),
                    footer,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Libellé de champ du sheet (petit, moyen, graphite).
class DiscFieldLabel extends StatelessWidget {
  const DiscFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: HelmPalette.graphite500,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Décoration standard des champs de saisie des sheets.
InputDecoration discSheetFieldDecoration(
    {String? hint, bool disabled = false}) {
  return InputDecoration(
    hintText: hint,
    isDense: true,
    filled: true,
    fillColor: disabled ? const Color(0xFFF8FAFC) : Colors.white,
    contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: HelmPalette.borderLight),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: HelmPalette.borderLight),
    ),
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: HelmPalette.borderLight),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: HelmPalette.navy600, width: 1.4),
    ),
  );
}

/// Pied de sheet : bouton « Annuler » + bouton principal GradientButton
/// (dégradé institutionnel, ou crimson si [danger]).
Widget discSheetFooter({
  required BuildContext context,
  required String confirmLabel,
  required IconData confirmIcon,
  required VoidCallback? onConfirm,
  required bool saving,
  bool danger = false,
  String cancelLabel = 'Annuler',
}) {
  return Row(
    children: <Widget>[
      Expanded(
        child: OutlinedButton(
          onPressed: saving ? null : () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            foregroundColor: HelmPalette.graphite700,
            side: const BorderSide(color: HelmPalette.borderLight),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            minimumSize: const Size.fromHeight(46),
          ),
          child: Text(
            cancelLabel,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        flex: 2,
        child: GradientButton(
          label: confirmLabel,
          icon: confirmIcon,
          loading: saving,
          onPressed: onConfirm,
          height: 46,
          gradient: danger
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    HelmPalette.crimson500,
                    HelmPalette.crimson600,
                  ],
                )
              : null,
        ),
      ),
    ],
  );
}

// ─── Sheet « Nouvelle sanction » ────────────────────────────────────────────

/// Réplique du SanctionModal web — création de sanction.
/// Ordre des champs (comme le web) : Classe → Élève → Faute (barème) →
/// Nom de la faute → Heures de punition → Points déduits → Commentaire.
class SanctionSheet extends StatefulWidget {
  const SanctionSheet({
    super.key,
    required this.repo,
    required this.yearId,
    required this.classes,
    required this.rules,
    this.schoolLevelId,
    this.prefillClassId,
    this.prefillClassName,
    this.prefillStudentId,
    this.prefillStudentName,
  });

  final DisciplineRepository repo;
  final String yearId;
  final List<DiscClass> classes;
  final List<DiscRule> rules;

  /// Niveau par défaut envoyé au POST si aucune classe n'est résolue.
  final String? schoolLevelId;

  final String? prefillClassId;
  final String? prefillClassName;
  final String? prefillStudentId;
  final String? prefillStudentName;

  @override
  State<SanctionSheet> createState() => _SanctionSheetState();
}

class _SanctionSheetState extends State<SanctionSheet> {
  final TextEditingController _faultNameCtrl = TextEditingController();
  final TextEditingController _hoursCtrl =
      TextEditingController(text: '0');
  final TextEditingController _pointsCtrl =
      TextEditingController(text: '0');
  final TextEditingController _commentCtrl = TextEditingController();

  String? _classId;
  DiscStudent? _student;
  List<DiscStudent> _students = const <DiscStudent>[];
  bool _loadingStudents = false;
  String _ruleId = '';
  bool _saving = false;

  DiscClass? get _selectedClass {
    final String? id = _classId;
    if (id == null) return null;
    for (final DiscClass c in widget.classes) {
      if (c.id == id) return c;
    }
    return null;
  }

  DiscRule? get _selectedRule {
    if (_ruleId.isEmpty) return null;
    for (final DiscRule r in widget.rules) {
      if (r.id == _ruleId) return r;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.prefillClassId != null) _classId = widget.prefillClassId;
    if (widget.prefillStudentId != null) {
      // Nom « Nom Prénom » transmis par la tuile élève (comme le web).
      final String n = (widget.prefillStudentName ?? '').trim();
      final List<String> parts =
          n.isEmpty ? const <String>[] : n.split(RegExp(r'\s+'));
      _student = DiscStudent(
        id: widget.prefillStudentId!,
        lastName: parts.isEmpty ? '' : parts.first,
        firstName: parts.length > 1 ? parts.sublist(1).join(' ') : '',
      );
    }
    if (_classId != null) _loadStudents();
  }

  @override
  void dispose() {
    _faultNameCtrl.dispose();
    _hoursCtrl.dispose();
    _pointsCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  /// Charge les élèves de la classe sélectionnée (pattern canonique web
  /// GET /students?classId=&academicYearId=).
  Future<void> _loadStudents() async {
    final String? classId = _classId;
    if (classId == null) return;
    setState(() => _loadingStudents = true);
    try {
      final List<DiscStudent> list =
          await widget.repo.studentsByClass(classId, widget.yearId);
      if (!mounted) return;
      setState(() {
        _students = list;
        _loadingStudents = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _students = const <DiscStudent>[];
        _loadingStudents = false;
      });
    }
  }

  /// Sélection d'une règle du barème → nom, heures et points automatiques.
  void _onRuleChanged(String ruleId) {
    setState(() {
      _ruleId = ruleId;
      final DiscRule? rule = _selectedRule;
      if (rule != null) {
        _faultNameCtrl.text = rule.name;
        _hoursCtrl.text = discFormatNum(rule.hoursPenalty);
        _pointsCtrl.text = discFormatNum(rule.pointsDeducted);
      }
    });
  }

  /// Modification manuelle des heures → recalcul des points proportionnels
  /// (points / heures × nouvelles heures, arrondi ×100 / 100, comme le web).
  void _onHoursChanged(String raw) {
    final DiscRule? rule = _selectedRule;
    if (rule == null || rule.hoursPenalty <= 0) return;
    final double hours = discParseNum(raw);
    final double ratio =
        rule.pointsDeducted.toDouble() / rule.hoursPenalty.toDouble();
    final double pts = (ratio * hours * 100).roundToDouble() / 100;
    _pointsCtrl.text = discFormatNum(pts);
  }

  Future<void> _save() async {
    final DiscStudent? student = _student;
    final String faultName = _faultNameCtrl.text.trim();
    if (student == null) {
      discShowSnack(context, message: 'Sélectionnez un élève', ok: false);
      return;
    }
    if (faultName.isEmpty) {
      discShowSnack(context, message: 'Nommez la faute', ok: false);
      return;
    }
    setState(() => _saving = true);
    final DiscClass? cls = _selectedClass;
    final double points = discParseNum(_pointsCtrl.text);
    final bool ok = await widget.repo.createSanction(
      studentId: student.id,
      ruleId: _ruleId.isEmpty ? null : _ruleId,
      faultName: faultName,
      hoursAttributed: discParseNum(_hoursCtrl.text),
      pointsDeducted: points,
      academicYearId: widget.yearId,
      schoolLevelId: cls?.schoolLevelId ?? widget.schoolLevelId,
      comment:
          _commentCtrl.text.trim().isEmpty ? null : _commentCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      discShowSnack(
        context,
        message:
            'Sanction enregistrée : ${discFormatNum(points)} points déduits de la conduite',
        ok: true,
      );
      Navigator.of(context).pop(true);
    } else {
      discShowSnack(
        context,
        message:
            "Impossible d'enregistrer la sanction — vérifiez la connexion puis réessayez.",
        ok: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final DiscRule? rule = _selectedRule;
    final bool studentPickerDisabled =
        _classId == null || _loadingStudents || _saving;
    return DiscSheetFrame(
      title: 'Nouvelle sanction',
      icon: Icons.gavel_outlined,
      accent: HelmPalette.navy700,
      footer: discSheetFooter(
        context: context,
        confirmLabel: 'Enregistrer',
        confirmIcon: Icons.gavel_outlined,
        saving: _saving,
        onConfirm: _saving ? null : _save,
      ),
      children: <Widget>[
        // ── Classe ──
        const DiscFieldLabel('Classe'),
        DropdownButtonFormField<String>(
          value: _classId,
          isDense: true,
          hint: const Text('— Sélectionner une classe —'),
          decoration: discSheetFieldDecoration(),
          items: widget.classes
              .map((DiscClass c) => DropdownMenuItem<String>(
                    value: c.id,
                    child: Text(c.name, overflow: TextOverflow.ellipsis),
                  ))
              .toList(),
          onChanged: _saving
              ? null
              : (String? v) {
                  setState(() {
                    _classId = v;
                    _student = null;
                    _students = const <DiscStudent>[];
                  });
                  if (v != null) _loadStudents();
                },
        ),
        const SizedBox(height: 14),

        // ── Élève ──
        const DiscFieldLabel('Élève'),
        if (_student != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: HelmPalette.navy600.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _student!.fullName.isEmpty ? 'Élève' : _student!.fullName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: _saving ? null : () => setState(() => _student = null),
                  borderRadius: BorderRadius.circular(8),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      'Changer',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.crimson500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          DropdownButtonFormField<String>(
            value: null,
            isDense: true,
            decoration: discSheetFieldDecoration(
              disabled: _classId == null || _loadingStudents,
            ),
            hint: Text(
              _loadingStudents
                  ? 'Chargement…'
                  : _classId == null
                      ? "Sélectionnez d'abord une classe"
                      : '— Sélectionner un élève —',
            ),
            items: _students
                .map((DiscStudent s) => DropdownMenuItem<String>(
                      value: s.id,
                      child: Text(
                        '${s.fullName}${s.matricule != null ? ' (${s.matricule})' : ''}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ))
                .toList(),
            onChanged: studentPickerDisabled
                ? null
                : (String? v) {
                    if (v == null) return;
                    DiscStudent? found;
                    for (final DiscStudent s in _students) {
                      if (s.id == v) found = s;
                    }
                    if (found != null) setState(() => _student = found);
                  },
          ),
        const SizedBox(height: 14),

        // ── Faute (barème) ──
        const DiscFieldLabel('Faute (barème)'),
        DropdownButtonFormField<String>(
          // '' = faute personnalisée (comme l'option value="" du web).
          value: _ruleId,
          isDense: true,
          decoration: discSheetFieldDecoration(),
          items: <DropdownMenuItem<String>>[
            const DropdownMenuItem<String>(
              value: '',
              child: Text('— Personnalisée —'),
            ),
            ...widget.rules.map((DiscRule r) => DropdownMenuItem<String>(
                  value: r.id,
                  child: Text(
                    '${r.name} (${discFormatNum(r.hoursPenalty)}h, -${discFormatNum(r.pointsDeducted)}pts)',
                    overflow: TextOverflow.ellipsis,
                  ),
                )),
          ],
          onChanged: _saving
              ? null
              : (String? v) => _onRuleChanged(v ?? ''),
        ),
        const SizedBox(height: 14),

        // ── Nom de la faute (auto-rempli par la règle, éditable) ──
        const DiscFieldLabel('Nom de la faute'),
        TextFormField(
          controller: _faultNameCtrl,
          enableSuggestions: false,
          decoration: discSheetFieldDecoration(
              hint: 'Ex: Retard, Bavardage...'),
        ),
        const SizedBox(height: 14),

        // ── Heures + points ──
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const DiscFieldLabel('Heures de punition'),
                  TextFormField(
                    controller: _hoursCtrl,
                    enableSuggestions: false,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: discSheetFieldDecoration(),
                    onChanged: _onHoursChanged,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  DiscFieldLabel(rule != null
                      ? 'Points déduits (auto)'
                      : 'Points déduits'),
                  TextFormField(
                    controller: _pointsCtrl,
                    enableSuggestions: false,
                    readOnly: rule != null,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: discSheetFieldDecoration(
                        disabled: rule != null),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ── Commentaire ──
        const DiscFieldLabel('Commentaire (optionnel)'),
        TextFormField(
          controller: _commentCtrl,
          enableSuggestions: false,
          minLines: 2,
          maxLines: 3,
          decoration: discSheetFieldDecoration(),
        ),
      ],
    );
  }
}

// ─── Sheet « Règle de faute » (création / édition) ──────────────────────────

const List<({String value, String label})> _kSeverityOptions =
    <({String value, String label})>[
  (value: 'MINOR', label: 'Mineure'),
  (value: 'MODERATE', label: 'Modérée'),
  (value: 'MAJOR', label: 'Grave'),
  (value: 'CRITICAL', label: 'Critique'),
];

/// Réplique du RuleModal web — création et édition du barème des fautes.
/// En édition : champs pré-remplis, bouton « Modifier » et PUT isActive:true.
class RuleSheet extends StatefulWidget {
  const RuleSheet({
    super.key,
    required this.repo,
    required this.yearId,
    this.rule,
  });

  final DisciplineRepository repo;
  final String yearId;
  final DiscRule? rule;

  @override
  State<RuleSheet> createState() => _RuleSheetState();
}

class _RuleSheetState extends State<RuleSheet> {
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.rule?.name ?? '');
  late final TextEditingController _descCtrl =
      TextEditingController(text: widget.rule?.description ?? '');
  late final TextEditingController _hoursCtrl = TextEditingController(
      text: widget.rule != null
          ? discFormatNum(widget.rule!.hoursPenalty)
          : '0');
  late final TextEditingController _pointsCtrl = TextEditingController(
      text: widget.rule != null
          ? discFormatNum(widget.rule!.pointsDeducted)
          : '0');
  String _severity = 'MINOR';
  bool _saving = false;

  bool get _isEditing => widget.rule != null;

  @override
  void initState() {
    super.initState();
    _severity = widget.rule?.severity ?? 'MINOR';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _hoursCtrl.dispose();
    _pointsCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      discShowSnack(
          context, message: 'Le nom de la faute est requis', ok: false);
      return;
    }
    setState(() => _saving = true);
    final String description = _descCtrl.text.trim();
    final double hours = discParseNum(_hoursCtrl.text);
    final double points = discParseNum(_pointsCtrl.text);
    final bool ok;
    if (_isEditing) {
      ok = await widget.repo.updateRule(
        id: widget.rule!.id,
        name: name,
        description: description.isEmpty ? null : description,
        hoursPenalty: hours,
        pointsDeducted: points,
        severity: _severity,
        isActive: true,
      );
    } else {
      ok = await widget.repo.createRule(
        name: name,
        description: description.isEmpty ? null : description,
        hoursPenalty: hours,
        pointsDeducted: points,
        severity: _severity,
      );
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      discShowSnack(
        context,
        message:
            '${_isEditing ? 'Règle modifiée' : 'Règle créée'} : $name — ${discFormatNum(hours)}h, -${discFormatNum(points)}pts',
        ok: true,
      );
      Navigator.of(context).pop(true);
    } else {
      discShowSnack(
        context,
        message:
            "Impossible d'enregistrer la règle — vérifiez la connexion puis réessayez.",
        ok: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DiscSheetFrame(
      title: _isEditing ? 'Modifier la règle' : 'Nouvelle règle de faute',
      icon: Icons.rule_outlined,
      accent: HelmPalette.navy700,
      footer: discSheetFooter(
        context: context,
        confirmLabel: _isEditing ? 'Modifier' : 'Créer',
        confirmIcon: _isEditing ? Icons.edit_outlined : Icons.add,
        saving: _saving,
        onConfirm: _saving ? null : _save,
      ),
      children: <Widget>[
        const DiscFieldLabel('Nom de la faute *'),
        TextFormField(
          controller: _nameCtrl,
          enableSuggestions: false,
          decoration:
              discSheetFieldDecoration(hint: 'Ex: Retard, Bagarre...'),
        ),
        const SizedBox(height: 14),
        const DiscFieldLabel('Description (optionnel)'),
        TextFormField(
          controller: _descCtrl,
          enableSuggestions: false,
          decoration: discSheetFieldDecoration(),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const DiscFieldLabel('Heures de punition'),
                  TextFormField(
                    controller: _hoursCtrl,
                    enableSuggestions: false,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: discSheetFieldDecoration(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const DiscFieldLabel('Points déduits'),
                  TextFormField(
                    controller: _pointsCtrl,
                    enableSuggestions: false,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: discSheetFieldDecoration(),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        const DiscFieldLabel('Gravité'),
        DropdownButtonFormField<String>(
          value: _severity,
          isDense: true,
          decoration: discSheetFieldDecoration(),
          items: _kSeverityOptions
              .map((({String value, String label}) s) => DropdownMenuItem<String>(
                    value: s.value,
                    child: Text(s.label),
                  ))
              .toList(),
          onChanged: _saving
              ? null
              : (String? v) {
                  if (v != null) setState(() => _severity = v);
                },
        ),
      ],
    );
  }
}

// ─── Sheet « Paramètres de conduite » ───────────────────────────────────────

/// Réplique du ConductSettingsModal web — moyenne de conduite (baseline)
/// et seuil critique, PUT /discipline/conduct/settings.
class ConductSettingsSheet extends StatefulWidget {
  const ConductSettingsSheet({
    super.key,
    required this.repo,
    required this.yearId,
    required this.settings,
    this.schoolLevelId,
  });

  final DisciplineRepository repo;
  final String yearId;
  final DiscConductSettings settings;
  final String? schoolLevelId;

  @override
  State<ConductSettingsSheet> createState() => _ConductSettingsSheetState();
}

class _ConductSettingsSheetState extends State<ConductSettingsSheet> {
  late final TextEditingController _refCtrl = TextEditingController(
      text: discFormatNum(widget.settings.conductReference));
  late final TextEditingController _thrCtrl = TextEditingController(
      text: discFormatNum(widget.settings.criticalThreshold));
  bool _saving = false;

  @override
  void dispose() {
    _refCtrl.dispose();
    _thrCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final double ref = discParseNum(_refCtrl.text);
    final double thr = discParseNum(_thrCtrl.text);
    if (ref < 1 || ref > 20) {
      discShowSnack(
        context,
        message: 'Moyenne de conduite : saisir une valeur entre 1 et 20',
        ok: false,
      );
      return;
    }
    if (thr < 0 || thr > 20) {
      discShowSnack(
        context,
        message: 'Seuil critique : saisir une valeur entre 0 et 20',
        ok: false,
      );
      return;
    }
    setState(() => _saving = true);
    final bool ok = await widget.repo.updateConductSettings(
      academicYearId: widget.yearId,
      schoolLevelId: widget.schoolLevelId,
      conductReference: ref,
      criticalThreshold: thr,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      discShowSnack(
        context,
        message:
            'Paramètres sauvegardés : ${discFormatNum(ref)}/20 · seuil ${discFormatNum(thr)}',
        ok: true,
      );
      Navigator.of(context).pop(true);
    } else {
      discShowSnack(
        context,
        message:
            "Impossible de sauvegarder les paramètres — vérifiez la connexion puis réessayez.",
        ok: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return DiscSheetFrame(
      title: 'Paramètres de conduite',
      icon: Icons.tune_outlined,
      accent: HelmPalette.navy700,
      maxWidth: 480,
      footer: discSheetFooter(
        context: context,
        confirmLabel: 'Sauvegarder',
        confirmIcon: Icons.tune_outlined,
        saving: _saving,
        onConfirm: _saving ? null : _save,
      ),
      children: <Widget>[
        const DiscFieldLabel('Moyenne de conduite (baseline)'),
        TextFormField(
          controller: _refCtrl,
          enableSuggestions: false,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
          decoration: discSheetFieldDecoration(),
        ),
        const SizedBox(height: 5),
        const Text(
          "Note de départ de chaque élève (généralement 17, mais configurable par l'école).",
          style: TextStyle(
              fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
        ),
        const SizedBox(height: 14),
        const DiscFieldLabel('Seuil critique'),
        TextFormField(
          controller: _thrCtrl,
          enableSuggestions: false,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true),
          decoration: discSheetFieldDecoration(),
        ),
        const SizedBox(height: 5),
        const Text(
          "En dessous de ce seuil, la conduite de l'élève est considérée comme critique (affichage en rouge).",
          style: TextStyle(
              fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Text(
            'Règle de calcul : Conduite = Moyenne de conduite − Σ points déduits (sanctions actives).',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: HelmPalette.navy700,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Sheet de confirmation générique ────────────────────────────────────────

/// Résultat d'un DiscConfirmSheet : [confirmed] + motif saisi éventuel.
class DiscConfirmResult {
  const DiscConfirmResult({required this.confirmed, this.reason = ''});

  final bool confirmed;
  final String reason;
}

/// Réplique des CancelSanctionModal / DeleteRuleModal web.
/// Si [requireReason] : le motif est obligatoire (erreur inline si vide).
/// Si [onConfirm] est fourni : exécuté avec le motif, bouton en chargement
/// pendant l'appel, la feuille ne se ferme qu'en cas de succès (snackbar
/// d'échec affichée par l'appelant).
class DiscConfirmSheet extends StatefulWidget {
  const DiscConfirmSheet({
    super.key,
    required this.title,
    required this.message,
    required this.dangerLabel,
    this.cancelLabel = 'Annuler',
    this.requireReason = false,
    this.reasonHint,
    this.onConfirm,
    this.maxWidth = 460,
  });

  final String title;
  final String message;
  final String dangerLabel;
  final String cancelLabel;
  final bool requireReason;
  final String? reasonHint;
  final Future<bool> Function(String reason)? onConfirm;
  final double maxWidth;

  @override
  State<DiscConfirmSheet> createState() => _DiscConfirmSheetState();
}

class _DiscConfirmSheetState extends State<DiscConfirmSheet> {
  final TextEditingController _reasonCtrl = TextEditingController();
  bool _saving = false;
  String? _reasonError;

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final String reason = _reasonCtrl.text.trim();
    if (widget.requireReason && reason.isEmpty) {
      setState(() => _reasonError = "Veuillez indiquer le motif d'annulation");
      return;
    }
    final Future<bool> Function(String reason)? action = widget.onConfirm;
    if (action == null) {
      if (!mounted) return;
      Navigator.of(context)
          .pop(DiscConfirmResult(confirmed: true, reason: reason));
      return;
    }
    setState(() {
      _saving = true;
      _reasonError = null;
    });
    final bool ok = await action(reason);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      Navigator.of(context)
          .pop(DiscConfirmResult(confirmed: true, reason: reason));
    }
    // Échec : la snackbar est affichée par l'appelant, la feuille reste
    // ouverte pour corriger / réessayer.
  }

  @override
  Widget build(BuildContext context) {
    return DiscSheetFrame(
      title: widget.title,
      icon: Icons.warning_amber_outlined,
      accent: HelmPalette.crimson600,
      headerBg: const Color(0xFFFFE4E6),
      maxWidth: widget.maxWidth,
      footer: discSheetFooter(
        context: context,
        confirmLabel: widget.dangerLabel,
        confirmIcon: Icons.warning_amber_outlined,
        danger: true,
        saving: _saving,
        cancelLabel: widget.cancelLabel,
        onConfirm: _saving ? null : _confirm,
      ),
      children: <Widget>[
        Text(
          widget.message,
          style: const TextStyle(
            fontSize: 12.5,
            color: HelmPalette.graphite700,
            height: 1.5,
          ),
        ),
        if (widget.requireReason) ...<Widget>[
          const SizedBox(height: 14),
          const DiscFieldLabel("Motif d'annulation *"),
          TextFormField(
            controller: _reasonCtrl,
            enableSuggestions: false,
            minLines: 3,
            maxLines: 4,
            decoration: discSheetFieldDecoration(
              hint: widget.reasonHint ??
                  'Ex: Erreur de saisie, sanction injustifiée…',
            ),
          ),
          if (_reasonError != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _reasonError!,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: HelmPalette.crimson500,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

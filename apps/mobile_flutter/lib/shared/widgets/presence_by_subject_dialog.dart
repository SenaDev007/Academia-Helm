import 'package:flutter/material.dart';

import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Modal « Présence par matière » — miroir EXACT du PresenceModal web
// (GradingSheet.tsx, onglet Saisie des notes, bouton D « Détailler la
// présence par matière » de la colonne Présence).
//
// ⭐ 2026-12-11 (demande promoteur) — FORMAT PAYSAGE + bouton TOUJOURS
//    visible : sur le web l’ancien bouton (engrenage) était plus petit que les boutons
//    P / A / M (icône tronquée, « divisé en deux ») ; sur mobile il
//    n'existait pas du tout. Ici :
//      • colonne Présence = groupe uniforme [P][A][M][D] — 4 boutons de
//        la MÊME taille, le D ressort en ambre dès que la présence est
//        mixte (⚠ comme le web) ;
//      • le D ouvre ce dialogue PAYSAGE : compteurs présents / absents /
//        malades, actions « Tout présent / Tout absent / Tout malade »,
//        matières sur 2 colonnes dès 480 px — même rendu que le web
//        (max-w-3xl, grid md:grid-cols-2).
// ═══════════════════════════════════════════════════════════════════════════

/// Statut de présence d'une matière — mêmes codes que le web
/// ('PRESENT' · 'ABSENT' · 'SICK').
class PresenceSubject {
  const PresenceSubject({
    required this.id,
    required this.name,
    this.status = 'PRESENT',
  });

  final String id;
  final String name;

  /// 'PRESENT' · 'ABSENT' · 'SICK' (malade)
  final String status;

  PresenceSubject copyWith(String status) => PresenceSubject(
        id: id,
        name: name,
        status: status,
      );
}

/// Ouvre le dialogue paysage « Présence par matière ».
///
/// [subjects] : matières avec leur statut courant ;
/// [onSet] : appelé à CHAQUE changement (y compris actions globales) —
/// le parent applique la modification dans son état de saisie réel
/// (mêmes mutations que les bascules A / M de la ligne) ;
/// [readOnly] : fiche verrouillée → consultation seule (parité web).
Future<void> showPresenceBySubjectDialog(
  BuildContext context, {
  required String studentName,
  required List<PresenceSubject> subjects,
  bool readOnly = false,
  required void Function(String subjectId, String newStatus) onSet,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (BuildContext ctx) => _PresenceBySubjectDialog(
      studentName: studentName,
      initial: subjects,
      readOnly: readOnly,
      onSet: onSet,
    ),
  );
}

class _PresenceBySubjectDialog extends StatefulWidget {
  const _PresenceBySubjectDialog({
    required this.studentName,
    required this.initial,
    required this.readOnly,
    required this.onSet,
  });

  final String studentName;
  final List<PresenceSubject> initial;
  final bool readOnly;
  final void Function(String subjectId, String newStatus) onSet;

  @override
  State<_PresenceBySubjectDialog> createState() =>
      _PresenceBySubjectDialogState();
}

class _PresenceBySubjectDialogState extends State<_PresenceBySubjectDialog> {
  // Copie locale : chaque appui met à jour l'affichage IMMÉDIATEMENT et
  // notifie le parent (mutation réelle de la saisie, synchrone).
  late List<PresenceSubject> _subjects;

  static const Color _emerald = Color(0xFF059669);
  static const Color _red = Color(0xFFDC2626);
  static const Color _violet = Color(0xFF7C3AED);

  @override
  void initState() {
    super.initState();
    _subjects = List<PresenceSubject>.from(widget.initial);
  }

  int get _sickCount =>
      _subjects.where((PresenceSubject s) => s.status == 'SICK').length;
  int get _absentCount =>
      _subjects.where((PresenceSubject s) => s.status == 'ABSENT').length;
  int get _presentCount => _subjects.length - _sickCount - _absentCount;
  bool get _mixed => _absentCount + _sickCount > 0 && _presentCount > 0;

  void _set(String subjectId, String status) {
    setState(() {
      _subjects = _subjects
          .map((PresenceSubject s) =>
              s.id == subjectId ? s.copyWith(status) : s)
          .toList();
    });
    widget.onSet(subjectId, status);
  }

  void _setAll(String status) {
    setState(() {
      _subjects = _subjects.map((PresenceSubject s) => s.copyWith(status)).toList();
    });
    for (final PresenceSubject s in widget.initial) {
      widget.onSet(s.id, status);
    }
  }

  // ── Carte d'une matière (miroir web : carte émeraude/rouge/violet) ──
  Widget _subjectCard(PresenceSubject subject) {
    final bool sick = subject.status == 'SICK';
    final bool absent = subject.status == 'ABSENT';
    final Color tint = sick
        ? const Color(0xFFF5F3FF)
        : absent
            ? const Color(0xFFFEF2F2)
            : const Color(0xFFECFDF5);
    final Color border = sick
        ? const Color(0xFFDDD6FE)
        : absent
            ? const Color(0xFFFECACA)
            : const Color(0xFFA7F3D0);
    final Color iconColor = sick
        ? const Color(0xFFA78BFA)
        : absent
            ? const Color(0xFFF87171)
            : const Color(0xFF34D399);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.menu_book_outlined, size: 15, color: iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  subject.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (sick)
                const Text('MALADE',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                        color: _violet))
              else if (absent)
                const Text('ABSENT',
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                        color: _red)),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: <Widget>[
              _expandedStatusButton(subject.id, 'P', 'PRESENT', _emerald, subject.status),
              const SizedBox(width: 5),
              _expandedStatusButton(subject.id, 'A', 'ABSENT', _red, subject.status),
              const SizedBox(width: 5),
              _expandedStatusButton(subject.id, 'M', 'SICK', _violet, subject.status),
            ],
          ),
        ],
      ),
    );
  }

  Widget _expandedStatusButton(
      String subjectId, String label, String value, Color color, String current) {
    final bool active = current == value;
    return Expanded(
      child: Material(
        color: active ? color : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: widget.readOnly ? null : () => _set(subjectId, value),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: active ? color : const Color(0xFFE2E8F0),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : HelmPalette.graphite500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.sizeOf(context);
    final double maxH = size.height * 0.88;
    final bool twoCols = size.width >= 480;
    final double dialogW = twoCols ? 660 : size.width * 0.94;

    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: EdgeInsets.symmetric(
          horizontal:
              (size.width - dialogW) / 2 < 16 ? 16 : (size.width - dialogW) / 2,
          vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: dialogW, maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // ── En-tête dégradé bleu (miroir web from-blue-600 to-indigo-600) ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                gradient:
                    LinearGradient(colors: <Color>[Color(0xFF2563EB), Color(0xFF4F46E5)]),
                borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(16), topRight: Radius.circular(16)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.groups_outlined, size: 18, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Présence par matière',
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                        Text(
                          widget.studentName,
                          style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.85)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18, color: Colors.white),
                    tooltip: 'Fermer',
                  ),
                ],
              ),
            ),

            // ── Bandeau compteurs + actions globales (miroir web) ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _counter(_presentCount, 'présent(s)', _emerald),
                  _counter(_absentCount, 'absent(s)', _red),
                  _counter(_sickCount, 'malade(s)', _violet),
                  Text('/ ${_subjects.length} matière(s)',
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500)),
                  if (_mixed)
                    const Text('⚠ présence mixte',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFD97706))),
                  const SizedBox(width: 4),
                  _globalAction('Tout présent', 'PRESENT', _emerald),
                  _globalAction('Tout absent', 'ABSENT', _red),
                  _globalAction('Tout malade', 'SICK', _violet),
                ],
              ),
            ),

            // ── Grille des matières — 2 colonnes dès 480 px (paysage) ──
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: twoCols
                    ? Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: _subjects
                            .map((PresenceSubject s) => SizedBox(
                                  width: (dialogW - 28 - 10) / 2,
                                  child: _subjectCard(s),
                                ))
                            .toList(),
                      )
                    : Column(
                        children: _subjects
                            .map((PresenceSubject s) => Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: _subjectCard(s),
                                ))
                            .toList(),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _counter(int value, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text('$value $label',
            style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700)),
      ],
    );
  }

  Widget _globalAction(String label, String status, Color color) {
    return Material(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: widget.readOnly ? null : () => _setAll(status),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Text(
            label,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: color.withValues(alpha: 0.9)),
          ),
        ),
      ),
    );
  }
}

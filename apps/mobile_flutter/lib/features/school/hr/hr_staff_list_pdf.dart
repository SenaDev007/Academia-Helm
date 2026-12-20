// ═══════════════════════════════════════════════════════════════════════════
// « Liste du personnel » — PDF natif (package:pdf), miroir du StaffListPDF.tsx
// web : en-tête école, tableau N° / Nom et Prénoms / Fonction / Matricule /
// Téléphone / Embauche, sections par département, total + pied de page.
// Les accents latins passent avec les polices par défaut du package.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/theme/helm_palette.dart';
import 'hr_repository.dart';
import 'hr_shared.dart' show hrDate, hrSplitByLevel, hrStaffCategoryOf;

/// Convertit une couleur [HelmPalette] en couleur PDF (ARGB32).
PdfColor _pdf(Color c) => PdfColor.fromInt(c.toARGB32());

/// Construit le PDF « Liste du personnel » et renvoie les octets.
///
/// [schoolName] provient de la session (auth.tenant.name) ; [yearLabel] de
/// l'année académique enrichie. Les rangées sont regroupées par département
/// avec bandeau bleu marine — même structure que le tableau web.
/// ⭐ [levelsEnabled] (écoles mixtes) — séparation web StaffListPDF : deux
///    grandes sections « Personnel Maternelle / Primaire » puis « Personnel
///    du Secondaire », chacune subdivisée par département.
Future<Uint8List> buildHrStaffListPdf({
  required String schoolName,
  required String yearLabel,
  required List<HrStaff> staff,
  bool levelsEnabled = false,
}) {
  final PdfColor navy = _pdf(HelmPalette.navySite);
  final PdfColor blue = _pdf(HelmPalette.navy800);
  final PdfColor gold = _pdf(HelmPalette.goldSite);
  final PdfColor zebra = _pdf(HelmPalette.mist);

  // Marqueurs de section : __LEVEL__ (bandeau niveau) / __SECTION__ (dépt).
  final List<List<String>> rows = <List<String>>[];
  int index = 0;

  void addRows(List<HrStaff> members) {
    // Regroupement par département (« Non classé » comme le web).
    final Map<String, List<HrStaff>> grouped = <String, List<HrStaff>>{};
    for (final HrStaff s in members) {
      final String dept =
          (s.department == null || s.department!.trim().isEmpty) ? 'Non classé' : s.department!;
      grouped.putIfAbsent(dept, () => <HrStaff>[]).add(s);
    }
    grouped.forEach((String dept, List<HrStaff> list) {
      rows.add(<String>['__SECTION__', '$dept (${list.length})']);
      for (final HrStaff s in list) {
        index++;
        rows.add(<String>[
          '$index',
          s.fullName.isEmpty ? 'Collaborateur' : s.fullName,
          (s.position == null || s.position!.isEmpty) ? '—' : s.position!,
          (s.employeeNumber == null || s.employeeNumber!.isEmpty) ? '—' : s.employeeNumber!,
          (s.phone == null || s.phone!.isEmpty) ? '—' : s.phone!,
          hrDate(s.hireDate),
        ]);
      }
    });
  }

  if (levelsEnabled) {
    // ⭐ Séparation par niveau (miroir web) — Mat/Pri d'abord, Secondaire ensuite.
    final ({List<HrStaff> maternelPrimaire, List<HrStaff> secondaire}) groups =
        hrSplitByLevel<HrStaff>(staff, hrStaffCategoryOf);
    if (groups.maternelPrimaire.isNotEmpty) {
      rows.add(<String>[
        '__LEVEL__',
        'Personnel Maternelle / Primaire (${groups.maternelPrimaire.length})',
        'MAT_PRI',
      ]);
      addRows(groups.maternelPrimaire);
    }
    if (groups.secondaire.isNotEmpty) {
      rows.add(<String>[
        '__LEVEL__',
        'Personnel du Secondaire (${groups.secondaire.length})',
        'SEC',
      ]);
      addRows(groups.secondaire);
    }
  } else {
    addRows(staff);
  }

  final pw.Document doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      header: (pw.Context ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: <pw.Widget>[
          pw.Text(
            'LISTE DU PERSONNEL',
            style: pw.TextStyle(
              fontSize: 16,
              fontWeight: pw.FontWeight.bold,
              color: navy,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            schoolName,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: blue),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'Année académique $yearLabel',
            style: pw.TextStyle(fontSize: 9.5, color: blue),
          ),
          pw.Text(
            'Date : ${hrDate(DateTime.now().toIso8601String())}',
            style: pw.TextStyle(fontSize: 9, color: _pdf(HelmPalette.graphite500)),
          ),
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 6, bottom: 10),
            height: 2.4,
            color: gold,
          ),
        ],
      ),
      footer: (pw.Context ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 8),
        padding: const pw.EdgeInsets.only(top: 6),
        decoration: pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _pdf(HelmPalette.borderLight))),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: <pw.Widget>[
            pw.Text(
              'Total : ${staff.length} personnel(s)',
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: blue),
            ),
            pw.SizedBox(height: 2),
            pw.Text(
              'Généré par Academia Helm — Plateforme de pilotage éducatif',
              style: pw.TextStyle(fontSize: 8, color: _pdf(HelmPalette.graphite500)),
            ),
          ],
        ),
      ),
      build: (pw.Context ctx) => <pw.Widget>[
        pw.Table(
          border: pw.TableBorder.all(color: _pdf(HelmPalette.borderLight), width: 0.6),
          columnWidths: <int, pw.TableColumnWidth>{
            0: const pw.FixedColumnWidth(30),
            1: const pw.FlexColumnWidth(3.2),
            2: const pw.FlexColumnWidth(2.6),
            3: const pw.FlexColumnWidth(2.2),
            4: const pw.FlexColumnWidth(2.2),
            5: const pw.FlexColumnWidth(1.8),
          },
          children: <pw.TableRow>[
            pw.TableRow(
              decoration: pw.BoxDecoration(color: navy),
              children: <pw.Widget>[
                _headCell('N°'),
                _headCell('Nom et Prénoms'),
                _headCell('Fonction'),
                _headCell('Matricule'),
                _headCell('Téléphone'),
                _headCell('Embauche'),
              ],
            ),
            for (int i = 0; i < rows.length; i++)
              rows[i][0] == '__LEVEL__'
                  ? pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: rows[i][2] == 'SEC'
                            ? const PdfColor.fromInt(0xFF1A2BA6)
                            : const PdfColor.fromInt(0xFF047857),
                      ),
                      children: <pw.Widget>[
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                          child: pw.Text(
                            rows[i][1],
                            style: pw.TextStyle(
                              fontSize: 10,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.white,
                            ),
                          ),
                        ),
                        for (int c = 1; c < 6; c++) pw.Container(),
                      ],
                    )
                  : rows[i][0] == '__SECTION__'
                  ? pw.TableRow(
                      decoration: pw.BoxDecoration(color: navy),
                      children: <pw.Widget>[
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          child: pw.Text(
                            rows[i][1],
                            style: pw.TextStyle(
                              fontSize: 9,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.white,
                            ),
                          ),
                        ),
                        for (int c = 1; c < 6; c++) pw.Container(),
                      ],
                    )
                  : pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: i % 2 == 0 ? PdfColors.white : zebra,
                      ),
                      children: <pw.Widget>[
                        _bodyCell(rows[i][0], center: true, muted: true),
                        _bodyCell(rows[i][1], bold: true),
                        _bodyCell(rows[i][2]),
                        _bodyCell(rows[i][3], mono: true),
                        _bodyCell(rows[i][4]),
                        _bodyCell(rows[i][5], muted: true),
                      ],
                    ),
          ],
        ),
      ],
    ),
  );
  return doc.save();
}

/// Cellule d'en-tête (fond bleu marine, texte blanc).
pw.Widget _headCell(String label) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: pw.Text(
      label,
      style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
    ),
  );
}

/// Cellule du corps de tableau.
pw.Widget _bodyCell(String value, {bool center = false, bool bold = false, bool muted = false, bool mono = false}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3.5),
    child: pw.Text(
      value,
      textAlign: center ? pw.TextAlign.center : pw.TextAlign.left,
      style: pw.TextStyle(
        fontSize: 8.6,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: muted ? _pdf(HelmPalette.graphite500) : _pdf(HelmPalette.graphite900),
      ),
    ),
  );
}

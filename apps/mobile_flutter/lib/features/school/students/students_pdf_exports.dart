// ═══════════════════════════════════════════════════════════════════════════
// PDF NATIFS du module Élèves (package:pdf) — miroirs exacts des documents
// générés côté client (jsPDF) sur le web, qui n'ont AUCUN endpoint serveur :
//
//   • Certificat de scolarité   — miroir components/students/
//     CertificateScolariteContent.tsx (bloc titre encadré, lignes officielles,
//     notes pointillées Assiduité/Conduite/Travail, encadré OBSERVATIONS
//     PARTICULIERES, date + signature « Le Directeur »).
//   • Fiche de transfert        — miroir components/students/FicheTransfertModal
//     .tsx (tableau N° | Nom et prénom | Matricule | Classe suivie (ancienne
//     école) | Classe à suivre (nouvelle école), école d'accueil, motif,
//     signature du directeur — A4 paysage comme le modèle Educmaster primaire).
//
// Les octets sont produits ici puis partagés via ExportService.shareBytes
// (feuille de partage système). Couleurs : PdfColor.fromInt hex Academia.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/export/export_service.dart';

class StudentsPdfExports {
  StudentsPdfExports._();

  // ── Couleurs (charte documents Academia) ──────────────────────────────────
  static final pw.TextStyle _serifTitle = pw.TextStyle(
    font: pw.Font.timesBold(),
    fontSize: 14,
    color: PdfColor.fromInt(0xFF141414),
  );
  static final pw.TextStyle _serif = pw.TextStyle(
    font: pw.Font.times(),
    fontSize: 11,
    color: PdfColor.fromInt(0xFF1E1E1E),
    lineSpacing: 4,
  );
  static final pw.TextStyle _serifSmall = pw.TextStyle(
    font: pw.Font.times(),
    fontSize: 10,
    color: PdfColor.fromInt(0xFF3A3A3A),
  );
  static final pw.TextStyle _serifBold = pw.TextStyle(
    font: pw.Font.timesBold(),
    fontSize: 11,
    color: PdfColor.fromInt(0xFF141414),
  );

  // ═══════════════════════════════════════════════════════════════════════════
  // CERTIFICAT DE SCOLARITÉ
  // ═══════════════════════════════════════════════════════════════════════════

  /// Génère et partage le certificat de scolarité d'un élève.
  static Future<bool> shareCertificatScolarite({
    required String studentName,
    required String placeOfBirth,
    required String dateOfBirth, // déjà formatée « 5 Janvier 2026 »
    required String matricule,
    required String className,
    required String enrollmentDate, // formatée
    required String schoolName,
    required String directorName,
    required String city,
  }) async {
    try {
      final pw.Document doc = pw.Document();
      final String birthPlace =
          placeOfBirth.isEmpty ? '........................................' : placeOfBirth;
      final String birthDate =
          dateOfBirth.isEmpty ? '........................................' : dateOfBirth;
      final String mat = matricule.isEmpty
          ? '........................................'
          : matricule;
      final String classe =
          className.isEmpty ? '........................................' : className;
      final String start = enrollmentDate.isEmpty
          ? '........................................'
          : enrollmentDate;
      final String today = _formatDateFr(DateTime.now());

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(36, 40, 36, 40),
          build: (pw.Context ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              // Bloc titre encadré (miroir doc.rect + CERTIFICAT DE SCOLARITE).
              pw.Center(
                child: pw.Container(
                  width: 180,
                  height: 20,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF141414), width: 1),
                  ),
                  child: pw.Text('CERTIFICAT DE SCOLARITE',
                      style: _serifTitle, textAlign: pw.TextAlign.center),
                ),
              ),
              pw.SizedBox(height: 26),
              pw.Text("Le Directeur de l'École $schoolName", style: _serif),
              pw.SizedBox(height: 14),
              pw.Text("Atteste que l'élève : $studentName", style: _serif),
              pw.SizedBox(height: 14),
              pw.Text('Né(e) à : $birthPlace', style: _serif),
              pw.Text('Le : $birthDate', style: _serif),
              pw.SizedBox(height: 14),
              pw.Text('Inscrit sous le N° Matricule : $mat', style: _serif),
              pw.Text("a fréquenté l'École", style: _serif),
              pw.Text('du : $start    au : $today', style: _serif),
              pw.SizedBox(height: 14),
              pw.Text('Élève du cours : $classe    depuis le : $start',
                  style: _serif),
              pw.SizedBox(height: 14),
              pw.Text('et mérite les notes suivantes :', style: _serif),
              pw.SizedBox(height: 8),
              // Notes pointillées (miroir setLineDashPattern).
              ...<String>['Assiduité', 'Conduite', 'Travail'].map(
                (String g) => pw.Padding(
                  padding: const pw.EdgeInsets.only(left: 20, bottom: 10),
                  child: pw.Row(
                    children: <pw.Widget>[
                      pw.Text('$g : ', style: _serif),
                      pw.Expanded(
                        child: pw.Container(
                          margin: const pw.EdgeInsets.only(left: 4, top: 8),
                          decoration: const pw.BoxDecoration(
                            border: pw.Border(
                              bottom: pw.BorderSide(
                                color: PdfColor.fromInt(0xFF646464),
                                width: 0.6,
                                style: pw.BorderStyle.dashed,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Center(
                child: pw.Container(
                  width: 200,
                  height: 16,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF141414), width: 1),
                  ),
                  child: pw.Text('OBSERVATIONS PARTICULIERES',
                      style: _serifBold, textAlign: pw.TextAlign.center),
                ),
              ),
              pw.SizedBox(height: 12),
              ...<int>[1, 2, 3].map(
                (int i) => pw.Container(
                  margin: const pw.EdgeInsets.only(bottom: 12),
                  decoration: const pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(
                        color: PdfColor.fromInt(0xFF646464),
                        width: 0.6,
                        style: pw.BorderStyle.dashed,
                      ),
                    ),
                  ),
                  child: pw.SizedBox(height: 1, width: double.infinity),
                ),
              ),
              pw.SizedBox(height: 18),
              // Date & signature (miroir alignement jsPDF à droite).
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Padding(
                  padding: const pw.EdgeInsets.only(right: 40),
                  child: pw.Text(
                      '$city, le ....... / ....... / 20......',
                      style: _serif),
                ),
              ),
              pw.SizedBox(height: 14),
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Padding(
                  padding: const pw.EdgeInsets.only(right: 70),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      pw.Text('Le Directeur', style: _serifBold),
                      if (directorName.isNotEmpty)
                        pw.Text(directorName, style: _serif),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      final Uint8List bytes = await doc.save();
      final String safeName = studentName.replaceAll(
          RegExp(r'[^A-Za-z0-9]+'), '_');
      return ExportService.shareBytes(
        bytes: bytes,
        fileName: 'certificat_scolarite_$safeName.pdf',
        text: 'Certificat de scolarité — $studentName',
      );
    } catch (_) {
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FICHE DE TRANSFERT (miroir FicheTransfertModal.tsx — modèle Educmaster)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Génère et partage une fiche de transfert (A4 paysage) pour une ou
  /// plusieurs lignes élèves (N°, nom, matricule, classe suivie, classe à
  /// suivre) — même tableau accumulateur que le web.
  static Future<bool> shareFicheTransfert({
    required List<TransfertStudentRow> students,
    required String targetSchool,
    required String motif,
    required String schoolName,
    required String directorName,
    String? academicYearLabel,
  }) async {
    try {
      final pw.Document doc = pw.Document();
      final String today = _formatDateFr(DateTime.now());

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.fromLTRB(28, 36, 28, 36),
          build: (pw.Context ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              pw.Center(
                child: pw.Container(
                  width: 240,
                  height: 20,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF141414), width: 1),
                  ),
                  child: pw.Text('FICHE DE TRANSFERT',
                      style: _serifTitle, textAlign: pw.TextAlign.center),
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Center(
                child: pw.Text(
                    "Modèle Educmaster — École : $schoolName"
                    "${academicYearLabel != null && academicYearLabel.isNotEmpty ? ' — Année scolaire $academicYearLabel' : ''}",
                    style: _serifSmall),
              ),
              pw.SizedBox(height: 14),
              pw.Text("Nouvelle école (accueil) : "
                  "${targetSchool.isEmpty ? '........................................' : targetSchool}",
                  style: _serif),
              pw.SizedBox(height: 4),
              pw.Text("Motif de transfert : "
                  "${motif.isEmpty ? '........................................' : motif}",
                  style: _serif),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(
                  font: pw.Font.timesBold(),
                  fontSize: 10,
                  color: PdfColor.fromInt(0xFFFFFFFF),
                ),
                headerDecoration: pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFF1E3A8A),
                ),
                cellStyle: pw.TextStyle(
                  font: pw.Font.times(),
                  fontSize: 10,
                  color: PdfColor.fromInt(0xFF1E293B),
                ),
                cellAlignment: pw.Alignment.centerLeft,
                border: pw.TableBorder.all(
                  color: PdfColor.fromInt(0xFFCBD5E1),
                  width: 0.5,
                ),
                headers: <String>[
                  'N°',
                  'Nom et prénom',
                  'Matricule',
                  'Classe suivie (ancienne école)',
                  'Classe à suivre (nouvelle école)',
                ],
                data: <List<String>>[
                  for (int i = 0; i < students.length; i++)
                    <String>[
                      '${i + 1}',
                      students[i].name,
                      students[i].matricule.isEmpty
                          ? '—'
                          : students[i].matricule,
                      students[i].classeSuivie.isEmpty
                          ? '...............'
                          : students[i].classeSuivie,
                      students[i].classeASuivre.isEmpty
                          ? '...............'
                          : students[i].classeASuivre,
                    ],
                ],
              ),
              pw.SizedBox(height: 22),
              pw.Text('Fait à …………………………, le $today', style: _serif),
              pw.SizedBox(height: 26),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: <pw.Widget>[
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      pw.Text('Signature du parent', style: _serifBold),
                      pw.SizedBox(height: 28),
                      pw.Text('…………………………………', style: _serif),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: <pw.Widget>[
                      pw.Text('Le Directeur', style: _serifBold),
                      if (directorName.isNotEmpty)
                        pw.Text(directorName, style: _serif),
                      pw.SizedBox(height: 28),
                      pw.Text('…………………………………', style: _serif),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      final Uint8List bytes = await doc.save();
      final String safeFirst = students.isNotEmpty
          ? students.first.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
          : 'eleve';
      return ExportService.shareBytes(
        bytes: bytes,
        fileName: 'fiche_transfert_educmaster_$safeFirst.pdf',
        text: 'Fiche de transfert — '
            '${students.length} élève${students.length > 1 ? 's' : ''}',
      );
    } catch (_) {
      return false;
    }
  }

  /// formatDateFR du web : « 5 Janvier 2026 ».
  static String _formatDateFr(DateTime d) {
    const List<String> months = <String>[
      'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
      'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}

/// Ligne élève du tableau de la fiche de transfert.
class TransfertStudentRow {
  const TransfertStudentRow({
    required this.name,
    required this.matricule,
    required this.classeSuivie,
    required this.classeASuivre,
  });

  final String name;
  final String matricule;
  final String classeSuivie;
  final String classeASuivre;
}

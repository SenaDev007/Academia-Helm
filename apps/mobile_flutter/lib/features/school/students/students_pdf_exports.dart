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
// Les octets sont produits ici puis ENREGISTRÉS dans Téléchargements via
// ExportService.saveToDownloads (parité web « Télécharger » — plus de feuille
// de partage sur les exports). Couleurs : PdfColor.fromInt hex Academia.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:flutter/services.dart';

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

  /// ⭐ 2026-12-12 — Génère le certificat de scolarité d'un élève.
  /// FORMAT A5 OBLIGATOIRE (148 × 210 mm) — même structure officielle que le
  /// web : en-tête République/Ministère/École + logo, champs remplis en
  /// STYLE MANUSCRIT (police Caveat) — bleu gras pour assiduité/conduite/
  /// travail et dates, ROUGE pour l'observation particulière — numéro
  /// EduMaster après le matricule, cachet + signature du directeur DU NIVEAU
  /// (même source que les bulletins : GET /students/:id/certificate-data).
  static Future<bool> shareCertificatScolarite({
    required String studentName,
    required String placeOfBirth,
    required String dateOfBirth, // déjà formatée « 5 Janvier 2026 »
    required String matricule,
    required String className,
    required String firstEnrollmentDate, // 1re entrée dans l'école (formatée)
    required String classSinceDate, // « élève du cours X depuis le » (formatée)
    required String schoolName,
    required String directorName,
    required String city,
    // ⭐ champs remplis dans le panneau d'édition
    required String assiduite,
    required String conduite,
    required String travail,
    required String observation,
    // ⭐ identité officielle (miroir en-tête web)
    String republicLabel = 'République du Bénin',
    String ministryLabel =
        'Ministère des Enseignements Maternel et Primaire',
    String schoolAddress = '',
    String schoolPhone = '',
    String schoolEmail = '',
    String eduMaster = '',
    // ⭐ images (décodées du certificate-data / settings identity)
    Uint8List? logoBytes,
    Uint8List? signatureBytes,
    Uint8List? circularSealBytes,
    Uint8List? rectangularSealBytes,
  }) async {
    try {
      final pw.Document doc = pw.Document();

      // Police manuscrite Caveat (asset) — repli Times si absente.
      // ⭐ API package:pdf : Font.ttf(ByteData) directement.
      pw.Font? hand;
      try {
        final ByteData bd =
            await rootBundle.load('assets/fonts/caveat.ttf');
        hand = pw.Font.ttf(bd);
      } catch (_) {
        hand = null;
      }
      final pw.TextStyle handBlue = pw.TextStyle(
        font: hand,
        fontFallback: <pw.Font>[pw.Font.times()],
        fontSize: 13,
        color: PdfColor.fromInt(0xFF1D4ED8), // bleu gras officiel
      );
      final pw.TextStyle handRed = pw.TextStyle(
        font: hand,
        fontFallback: <pw.Font>[pw.Font.times()],
        fontSize: 12.5,
        color: PdfColor.fromInt(0xFFDC2626), // rouge observation
      );
      final pw.TextStyle handName = pw.TextStyle(
        font: hand,
        fontFallback: <pw.Font>[pw.Font.times()],
        fontSize: 13,
        color: PdfColor.fromInt(0xFF1D4ED8),
      );

      final String birthPlace = placeOfBirth.isEmpty
          ? '........................................'
          : placeOfBirth;
      final String birthDate = dateOfBirth.isEmpty
          ? '........................................'
          : dateOfBirth;
      final String mat =
          matricule.isEmpty ? '............' : matricule;
      final String classe =
          className.isEmpty ? '............' : className;
      final String firstEnrolled = firstEnrollmentDate.isEmpty
          ? '..........................'
          : firstEnrollmentDate;
      final String classSince = classSinceDate.isEmpty
          ? '..........................'
          : classSinceDate;
      final String today = _formatDateFr(DateTime.now());

      pw.Widget headerBlock() {
        final List<pw.Widget> children = <pw.Widget>[
          pw.Text(republicLabel,
              style: pw.TextStyle(
                  font: pw.Font.timesBold(),
                  fontSize: 9,
                  color: PdfColor.fromInt(0xFF141414)),
              textAlign: pw.TextAlign.center),
          if (ministryLabel.isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2),
              child: pw.Text(ministryLabel,
                  style: pw.TextStyle(
                      font: pw.Font.times(),
                      fontSize: 7.5,
                      color: PdfColor.fromInt(0xFF141414)),
                  textAlign: pw.TextAlign.center),
            ),
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(schoolName,
                style: pw.TextStyle(
                    font: pw.Font.timesBold(),
                    fontSize: 11,
                    color: PdfColor.fromInt(0xFF0B2F73)),
                textAlign: pw.TextAlign.center),
          ),
          if (schoolAddress.isNotEmpty || schoolPhone.isNotEmpty)
            pw.Text(
                <String>[
                  schoolAddress,
                  if (schoolPhone.isNotEmpty) 'Tél : $schoolPhone',
                  if (schoolEmail.isNotEmpty) schoolEmail,
                ].where((String s) => s.isNotEmpty).join('  ·  '),
                style: pw.TextStyle(
                    font: pw.Font.times(),
                    fontSize: 7,
                    color: PdfColor.fromInt(0xFF3A3A3A)),
                textAlign: pw.TextAlign.center),
        ];
        if (logoBytes != null) {
          return pw.Column(children: <pw.Widget>[
            pw.Center(
              child: pw.Image(pw.MemoryImage(logoBytes),
                  width: 34, height: 34),
            ),
            ...children,
          ]);
        }
        return pw.Column(children: children);
      }

      // Ligne « label serif + valeur manuscrite bleue + pointillés ».
      pw.Widget noteLine(String labelTxt, String value) {
        return pw.Padding(
          padding: const pw.EdgeInsets.only(left: 10, bottom: 7),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: <pw.Widget>[
              pw.Text('$labelTxt : ', style: _serif),
              if (value.trim().isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(left: 4, right: 4),
                  child: pw.Text(value.trim(), style: handBlue),
                ),
              pw.Expanded(
                child: pw.Container(
                  margin: const pw.EdgeInsets.only(left: 2, top: 8),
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
        );
      }

      doc.addPage(
        pw.Page(
          // ⭐ FORMAT A5 OBLIGATOIRE (148 × 210 mm).
          pageFormat: PdfPageFormat.a5,
          margin: const pw.EdgeInsets.fromLTRB(22, 22, 22, 22),
          build: (pw.Context ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: <pw.Widget>[
              // ── En-tête officiel (République / Ministère / École + logo) ──
              headerBlock(),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 6),
                child: pw.Container(height: 1.2, color: PdfColor.fromInt(0xFF0B2F73)),
              ),
              // Bloc titre encadré.
              pw.Center(
                child: pw.Container(
                  width: 150,
                  height: 15,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF141414), width: 1),
                  ),
                  child: pw.Text('CERTIFICAT DE SCOLARITE',
                      style: pw.TextStyle(
                          font: pw.Font.timesBold(),
                          fontSize: 11,
                          color: PdfColor.fromInt(0xFF141414)),
                      textAlign: pw.TextAlign.center),
                ),
              ),
              pw.SizedBox(height: 10),
              pw.Text("Le Directeur de l'École $schoolName", style: _serifSmall),
              pw.SizedBox(height: 7),
              pw.RichText(
                text: pw.TextSpan(children: <pw.InlineSpan>[
                  pw.TextSpan(text: "Atteste que l'élève : ", style: _serifSmall),
                  pw.TextSpan(text: studentName, style: handName),
                ]),
              ),
              pw.SizedBox(height: 5),
              pw.Text('Né(e) à : $birthPlace', style: _serifSmall),
              pw.Text('Le : $birthDate', style: _serifSmall),
              pw.SizedBox(height: 5),
              pw.RichText(
                text: pw.TextSpan(children: <pw.InlineSpan>[
                  pw.TextSpan(
                      text: 'Inscrit sous le N° Matricule : ', style: _serifSmall),
                  pw.TextSpan(text: mat, style: handBlue),
                  if (eduMaster.isNotEmpty) ...<pw.InlineSpan>[
                    pw.TextSpan(
                        text: '  et le N° EduMaster : ', style: _serifSmall),
                    pw.TextSpan(text: eduMaster, style: handBlue),
                  ],
                ]),
              ),
              pw.SizedBox(height: 5),
              pw.Text("a fréquenté l'École", style: _serifSmall),
              pw.RichText(
                text: pw.TextSpan(children: <pw.InlineSpan>[
                  pw.TextSpan(text: 'du : ', style: _serifSmall),
                  pw.TextSpan(text: firstEnrolled, style: handBlue),
                  pw.TextSpan(text: '    au : $today', style: _serifSmall),
                ]),
              ),
              pw.SizedBox(height: 5),
              pw.RichText(
                text: pw.TextSpan(children: <pw.InlineSpan>[
                  pw.TextSpan(text: 'Élève du cours : ', style: _serifSmall),
                  pw.TextSpan(text: classe, style: handBlue),
                  pw.TextSpan(text: '    depuis le : ', style: _serifSmall),
                  pw.TextSpan(text: classSince, style: handBlue),
                ]),
              ),
              pw.SizedBox(height: 7),
              pw.Text('et mérite les notes suivantes :', style: _serifSmall),
              pw.SizedBox(height: 5),
              // ⭐ Champs remplis — manuscrit bleu (assiduité/conduite/travail).
              noteLine('Assiduité', assiduite),
              noteLine('Conduite', conduite),
              noteLine('Travail', travail),
              pw.SizedBox(height: 4),
              pw.Center(
                child: pw.Container(
                  width: 170,
                  height: 13,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                        color: PdfColor.fromInt(0xFF141414), width: 1),
                  ),
                  child: pw.Text('OBSERVATIONS PARTICULIERES',
                      style: pw.TextStyle(
                          font: pw.Font.timesBold(),
                          fontSize: 9,
                          color: PdfColor.fromInt(0xFF141414)),
                      textAlign: pw.TextAlign.center),
                ),
              ),
              pw.SizedBox(height: 6),
              // ⭐ Observation particulière — manuscrit ROUGE.
              if (observation.trim().isNotEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 4),
                  child: pw.Text(observation.trim(), style: handRed),
                ),
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 6),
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
              pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 8),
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
              pw.SizedBox(height: 6),
              // ── Date + directeur + signature + cachets DU NIVEAU ──
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: <pw.Widget>[
                  pw.Expanded(
                    child: pw.Text('$city, le $today', style: _serifSmall),
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: <pw.Widget>[
                      pw.Text('Le Directeur', style: _serifBold),
                      if (signatureBytes != null)
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(vertical: 2),
                          child: pw.Image(pw.MemoryImage(signatureBytes),
                              width: 56, height: 18),
                        ),
                      pw.Row(
                        children: <pw.Widget>[
                          if (circularSealBytes != null)
                            pw.Padding(
                              padding: const pw.EdgeInsets.only(right: 4),
                              child: pw.Image(pw.MemoryImage(circularSealBytes),
                                  width: 26, height: 26),
                            ),
                          if (rectangularSealBytes != null)
                            pw.Image(pw.MemoryImage(rectangularSealBytes),
                                width: 30, height: 17),
                        ],
                      ),
                      if (directorName.isNotEmpty)
                        pw.Text(directorName, style: handName),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      final Uint8List bytes = await doc.save();
      final String safeName = studentName.replaceAll(
          RegExp(r'[^A-Za-z0-9]+'), '_');
      // ⭐ 2026-12-13 (parité web) — « Générer le PDF » = fichier SAUVEGARDÉ
      //    dans Téléchargements publics (plus de feuille de partage).
      return ExportService.saveToDownloads(
        bytes: bytes,
        fileName: 'certificat_scolarite_$safeName.pdf',
        shareText: 'Certificat de scolarité A5 — $studentName',
      );
    } catch (e) {
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // FICHE DE TRANSFERT (miroir FicheTransfertModal.tsx — modèle Educmaster)
  // ═══════════════════════════════════════════════════════════════════════════

  /// Génère une fiche de transfert (A4 paysage) pour une ou plusieurs lignes
  /// élèves (N°, nom, matricule, classe suivie, classe à suivre) — même
  /// tableau accumulateur que le web. Fichier enregistré dans Téléchargements.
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
      // ⭐ 2026-12-13 (parité web) — « Générer le PDF » = fichier SAUVEGARDÉ
      //    dans Téléchargements publics (plus de feuille de partage).
      return ExportService.saveToDownloads(
        bytes: bytes,
        fileName: 'fiche_transfert_educmaster_$safeFirst.pdf',
        shareText: 'Fiche de transfert — '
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

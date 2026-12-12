import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/export/export_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Génération PDF NATIVE (package:pdf) du module Organisation Pédagogique —
// miroir de exportMonthlyEvaluationToPdf web (src/lib/exports/
// pedagogy-exports.ts :367) : « ÉVALUATION MENSUELLE » A4 PAYSAGE avec
//   • bande d'en-tête officielle (drapeau du Bénin — même pattern que le
//     module Finance mobile, miroir drawOfficialHeader web) ;
//   • titre + classe/type + période + dates + note italic ;
//   • tableau des notes : Maternelle = TS/S/PS par matière + appréciation ;
//     Primaire = CM/18 · CP/2 · Total par matière ; Secondaire = Note /20 ;
//     + Total gén. · Rang (1ère/er/ème) · Seuil (10) · Oui/Non ;
//   • RÉCAPITULATIF G/F/Total (effectif, ayant composé, seuil atteint,
//     non atteint, % de réussite) ;
//   • bloc signatures Enseignant / Direction ;
//   • pied de page paginé.
//
// ⭐ 2026-12-11 — PARITÉ 100 % « génération de fichiers Excel et PDF » :
// le web génère ce PDF CÔTÉ CLIENT (jsPDF) ; aucune route backend
// n'existe pour ce document — le mobile le rend donc NATIVEMENT avec le
// même contenu et la même mise en page (aucune dépendance au domaine web).
// ═══════════════════════════════════════════════════════════════════════════

/// Une note par matière — clés alignées sur le payload du web
/// ({cm, cp, total, qualitativeCode, isAbsent}).
class PedEvalScore {
  const PedEvalScore({
    this.cm,
    this.cp,
    this.score,
    this.qualitativeCode,
    this.isAbsent = false,
  });

  final num? cm;
  final num? cp;
  final num? score;
  final String? qualitativeCode;
  final bool isAbsent;

  num get total => (cm ?? 0) + (cp ?? 0);
}

/// Ligne élève calculée (miroir EvaluationRow web).
class PedEvalRow {
  const PedEvalRow({
    required this.numero,
    required this.studentName,
    required this.sexe,
    required this.scores,
    required this.totalGeneral,
    required this.moyenne,
    required this.rang,
    required this.seuilAtteint,
    this.appreciation,
  });

  final int numero;
  final String studentName;
  final String sexe; // 'M' | 'F'
  final List<PedEvalScore> scores;
  final num totalGeneral;
  final num moyenne;
  final int rang;
  final bool seuilAtteint;
  final String? appreciation; // Maternelle : Très/Satisfaisant/Peu Satisfaisant
}

/// Récapitulatif G/F/Total (miroir EvaluationRecap web).
class PedEvalRecap {
  const PedEvalRecap({
    required this.effectifG,
    required this.effectifF,
    required this.effectifTotal,
    required this.ayantComposeG,
    required this.ayantComposeF,
    required this.ayantComposeTotal,
    required this.ayantAtteintSeuilG,
    required this.ayantAtteintSeuilF,
    required this.ayantAtteintSeuilTotal,
    required this.nAyantPasAtteintG,
    required this.nAyantPasAtteintF,
    required this.nAyantPasAtteintTotal,
    required this.pourcentageReussiteG,
    required this.pourcentageReussiteF,
    required this.pourcentageReussiteTotal,
  });

  final int effectifG, effectifF, effectifTotal;
  final int ayantComposeG, ayantComposeF, ayantComposeTotal;
  final int ayantAtteintSeuilG, ayantAtteintSeuilF, ayantAtteintSeuilTotal;
  final int nAyantPasAtteintG, nAyantPasAtteintF, nAyantPasAtteintTotal;
  final num pourcentageReussiteG, pourcentageReussiteF, pourcentageReussiteTotal;
}

class PedagogyPdfExports {
  PedagogyPdfExports._();

  // Couleurs (même charte que finance_pdf_exports.dart).
  static final PdfColor _headerBlue = PdfColor.fromInt(0xFF0D1F6E);
  static final PdfColor _grayText = PdfColor.fromInt(0xFF64748B);
  static final PdfColor _darkText = PdfColor.fromInt(0xFF1E293B);
  static final PdfColor _borderHex = PdfColor.fromInt(0xFFCBD5E1);
  static final PdfColor _zebra = PdfColor.fromInt(0xFFF8FAFC);
  static final PdfColor _flagGreen = PdfColor.fromInt(0xFF008751);
  static final PdfColor _flagRed = PdfColor.fromInt(0xFFE8112D);
  static final PdfColor _flagYellow = PdfColor.fromInt(0xFFFCD116);

  static String _suffixRang(int rang, String sexe) {
    if (rang == 1) return sexe == 'F' ? '1ère' : '1er';
    return '$rangème';
  }

  static String _n2(num v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  /// Construit les lignes + récapitulatif à partir des notes brutes d'une
  /// évaluation (miroir handleExportPDF web : totaux, rangs ex-aequo, seuils).
  static ({List<PedEvalRow> rows, PedEvalRecap recap}) buildRows({
    required bool isMaternelle,
    required List<String> subjectNames,
    required List<Map<String, dynamic>> grades,
  }) {
    // 1 score par matière (une évaluation du module Examen = 1 matière ;
    // parité web : le groupe multi-matières se découpe en 1 PDF par éval).
    final int n = subjectNames.isEmpty ? 1 : subjectNames.length;
    final List<({String name, String sexe, bool absent, PedEvalScore score})>
        parsed = <({String name, String sexe, bool absent, PedEvalScore score})>[];
    for (final Map<String, dynamic> g in grades) {
      final num? score = g['score'] is num ? g['score'] as num : num.tryParse('${g['score']}');
      final num? cm = g['cm'] is num ? g['cm'] as num : num.tryParse('${g['cm']}');
      final num? cp = g['cp'] is num ? g['cp'] as num : num.tryParse('${g['cp']}');
      final num? total = g['total'] is num
          ? g['total'] as num
          : (g['totalScore'] is num ? g['totalScore'] as num : num.tryParse('${g['total'] ?? g['totalScore']}'));
      final bool absent = g['isAbsent'] == true;
      final String q = (g['qualitativeCode'] ?? g['qualitative'] ?? '')?.toString() ?? '';
      final String sexeRaw = (g['gender'] ?? g['sexe'] ?? '')?.toString() ?? '';
      parsed.add((
        name: (g['studentName'] ?? g['name'] ?? '—').toString(),
        sexe: sexeRaw.toUpperCase().startsWith('F') ? 'F' : 'M',
        absent: absent,
        score: PedEvalScore(
          cm: cm ?? total,
          cp: (cm == null && total != null) ? null : cp,
          score: score,
          qualitativeCode: q.isEmpty ? null : q,
          isAbsent: absent,
        ),
      ));
    }

    // Totaux par élève (miroir web : cm+cp ; maternelle TS=3/S=2/PS=1).
    final List<num> totals = <num>[];
    for (final p in parsed) {
      if (p.absent) {
        totals.add(-1); // exclu du classement
        continue;
      }
      if (isMaternelle) {
        final String q = (p.score.qualitativeCode ?? '').toUpperCase();
        totals.add(q == 'TS' ? 3 : (q == 'S' ? 2 : (q == 'PS' ? 1 : 0)));
      } else {
        final num t = (p.score.cm ?? 0) + (p.score.cp ?? 0);
        totals.add(t);
      }
    }
    // Rangs — les élèves sans note (-1) sont après ceux qui ont composé.
    final List<int> order = <int>[
      for (int i = 0; i < parsed.length; i++)
        if (totals[i] >= 0) i,
    ]..sort((int a, int b) => totals[b].compareTo(totals[a]));
    final Map<int, int> rangs = <int, int>{};
    for (int k = 0; k < order.length; k++) {
      rangs[order[k]] = k + 1;
    }

    final List<PedEvalRow> rows = <PedEvalRow>[];
    int effectifG = 0, effectifF = 0;
    int composeG = 0, composeF = 0;
    int seuilG = 0, seuilF = 0;
    for (int i = 0; i < parsed.length; i++) {
      final p = parsed[i];
      if (p.sexe == 'F') {
        effectifF++;
      } else {
        effectifG++;
      }
      final bool hasComposed = !p.absent && totals[i] >= 0 && (
          isMaternelle
              ? (p.score.qualitativeCode ?? '').isNotEmpty
              : ((p.score.cm ?? p.score.cp ?? p.score.score) != null));
      final num totalGeneral = totals[i] < 0 ? 0 : totals[i];
      final num moyenne = hasComposed && n > 0 ? totalGeneral / n : 0;
      final bool seuil =
          isMaternelle ? false : (hasComposed && moyenne >= 10);
      final String appreciation = isMaternelle
          ? ((p.score.qualitativeCode ?? '') == 'TS'
              ? 'Très Satisfaisant'
              : (p.score.qualitativeCode ?? '') == 'S'
                  ? 'Satisfaisant'
                  : (p.score.qualitativeCode ?? '') == 'PS'
                      ? 'Peu Satisfaisant'
                      : '—')
          : '—';
      if (hasComposed) {
        if (p.sexe == 'F') {
          composeF++;
        } else {
          composeG++;
        }
        if (isMaternelle) {
          if (appreciation == 'Très Satisfaisant' ||
              appreciation == 'Satisfaisant') {
            if (p.sexe == 'F') {
              seuilF++;
            } else {
              seuilG++;
            }
          }
        } else if (seuil) {
          if (p.sexe == 'F') {
            seuilF++;
          } else {
            seuilG++;
          }
        }
      }
      rows.add(PedEvalRow(
        numero: i + 1,
        studentName: p.name,
        sexe: p.sexe,
        scores: <PedEvalScore>[p.score],
        totalGeneral: totalGeneral,
        moyenne: moyenne,
        rang: rangs[i] ?? 0,
        seuilAtteint: seuil,
        appreciation: isMaternelle ? appreciation : null,
      ));
    }
    final int effectifTotal = parsed.length;
    final int composeTotal = composeG + composeF;
    final int seuilTotal = seuilG + seuilF;
    final PedEvalRecap recap = PedEvalRecap(
      effectifG: effectifG,
      effectifF: effectifF,
      effectifTotal: effectifTotal,
      ayantComposeG: composeG,
      ayantComposeF: composeF,
      ayantComposeTotal: composeTotal,
      ayantAtteintSeuilG: seuilG,
      ayantAtteintSeuilF: seuilF,
      ayantAtteintSeuilTotal: seuilTotal,
      nAyantPasAtteintG: composeG - seuilG,
      nAyantPasAtteintF: composeF - seuilF,
      nAyantPasAtteintTotal: composeTotal - seuilTotal,
      pourcentageReussiteG:
          composeG > 0 ? (seuilG * 100 / composeG) : 0,
      pourcentageReussiteF:
          composeF > 0 ? (seuilF * 100 / composeF) : 0,
      pourcentageReussiteTotal:
          composeTotal > 0 ? (seuilTotal * 100 / composeTotal) : 0,
    );
    return (rows: rows, recap: recap);
  }

  /// Génère le PDF « ÉVALUATION MENSUELLE » A4 paysage et le partage.
  static Future<bool> shareMonthlyEvaluation({
    required String fileName,
    required String className,
    required String periodName,
    required String dateRange,
    required String evaluationTypeName,
    required bool isMaternelle,
    required bool isSecondaire,
    required List<String> subjectNames,
    required List<PedEvalRow> rows,
    required PedEvalRecap recap,
    String teacherName = '',
    String directorName = '',
  }) async {
    try {
      final pw.Document doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(28, 30, 28, 34),
        header: (pw.Context ctx) => _officialHeader('ÉVALUATION MENSUELLE'),
        footer: (pw.Context ctx) => _footer(ctx),
        build: (pw.Context ctx) => <pw.Widget>[
          _titleBlock(className, evaluationTypeName, periodName, dateRange),
          pw.SizedBox(height: 8),
          _notesTable(
              isMaternelle: isMaternelle,
              isSecondaire: isSecondaire,
              subjectNames: subjectNames,
              rows: rows),
          pw.SizedBox(height: 14),
          _recapTable(recap),
          pw.SizedBox(height: 18),
          _signatures(teacherName: teacherName, directorName: directorName),
        ],
      ));
      final Uint8List bytes = await doc.save();
      // ⭐ 2026-12-13 — sauvegarde dans Téléchargements publics (plus de
      //    feuille de partage) — même comportement que tous les exports.
      return ExportService.saveToDownloads(bytes: bytes, fileName: fileName);
    } catch (_) {
      return false;
    }
  }

  // ── Bande d'en-tête officielle (miroir drawOfficialHeader web) ──
  static pw.Widget _officialHeader(String title) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 10),
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: pw.BoxDecoration(
        color: _headerBlue,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
      ),
      child: pw.Row(
        children: <pw.Widget>[
          pw.Container(
            width: 26,
            height: 18,
            decoration: const pw.BoxDecoration(
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(3)),
            ),
            child: pw.Row(
              children: <pw.Widget>[
                pw.Expanded(child: pw.Container(color: _flagGreen)),
                pw.Expanded(
                  child: pw.Column(
                    children: <pw.Widget>[
                      pw.Expanded(child: pw.Container(color: _flagYellow)),
                      pw.Expanded(child: pw.Container(color: _flagRed)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 10),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: <pw.Widget>[
                pw.Text('ACADEMIA HELM',
                    style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 2),
                pw.Text(title,
                    style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 12.5,
                        fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _footer(pw.Context ctx) {
    return pw.Container(
      alignment: pw.Alignment.centerRight,
      margin: const pw.EdgeInsets.only(top: 6),
      child: pw.Text(
        'Page ${ctx.pageNumber} · Généré par Academia Helm mobile',
        style: const pw.TextStyle(color: PdfColors.grey, fontSize: 7.5),
      ),
    );
  }

  static pw.Widget _titleBlock(String className, String typeName,
      String periodName, String dateRange) {
    return pw.Column(
      children: <pw.Widget>[
        pw.Text('ÉVALUATION MENSUELLE',
            style: pw.TextStyle(
                color: _headerBlue,
                fontSize: 13,
                fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text('Classe : $className  —  $typeName',
            style: const pw.TextStyle(color: PdfColors.grey700, fontSize: 10)),
        pw.SizedBox(height: 3),
        pw.Text('$periodName  —  $dateRange',
            style: const pw.TextStyle(color: PdfColors.grey700, fontSize: 8)),
        pw.SizedBox(height: 3),
        pw.Text(
          "NB : Pour chaque épreuve, l'élève évalué(e) n'aura de bonus de "
          "perfectionnement que lorsqu'il(elle) aura atteint la maîtrise "
          'minimale fixée.',
          textAlign: pw.TextAlign.center,
          style: const pw.TextStyle(
              color: PdfColors.grey, fontSize: 7, fontStyle: pw.FontStyle.italic),
        ),
      ],
    );
  }

  static pw.Table _notesTable({
    required bool isMaternelle,
    required bool isSecondaire,
    required List<String> subjectNames,
    required List<PedEvalRow> rows,
  }) {
    // Colonnes selon le niveau (miroir exportMonthlyEvaluationToPdf web).
    final List<String> head;
    if (isMaternelle) {
      head = <String>['N°', 'Nom et prénom', 'Sexe', ...subjectNames, 'Appréciation'];
    } else if (isSecondaire) {
      head = <String>['N°', 'Nom et prénom', 'Sexe', ...subjectNames, 'Total gén.', 'Rang', 'Seuil'];
    } else {
      head = <String>[
        'N°', 'Nom et prénom', 'Sexe',
        for (final String _ in subjectNames) ...<String>['CM/18', 'CP/2', 'Total'],
        'Total gén.', 'Rang', 'Seuil', 'Oui', 'Non',
      ];
    }
    final List<List<String>> body = <List<String>>[];
    for (final PedEvalRow r in rows) {
      final String rangTxt =
          r.rang == 0 ? '—' : _suffixRang(r.rang, r.sexe);
      if (isMaternelle) {
        body.add(<String>[
          '${r.numero}',
          r.studentName,
          r.sexe,
          for (final PedEvalScore s in r.scores)
            s.isAbsent ? '—' : (s.qualitativeCode ?? '—'),
          r.appreciation ?? '—',
        ]);
      } else if (isSecondaire) {
        body.add(<String>[
          '${r.numero}',
          r.studentName,
          r.sexe,
          for (final PedEvalScore s in r.scores)
            s.isAbsent ? '—' : (s.score != null ? _n2(s.score!) : '—'),
          r.totalGeneral > 0 ? _n2(r.totalGeneral) : '—',
          rangTxt,
          r.seuilAtteint ? 'Oui' : 'Non',
        ]);
      } else {
        body.add(<String>[
          '${r.numero}',
          r.studentName,
          r.sexe,
          for (final PedEvalScore s in r.scores)
            if (s.isAbsent) ...<String>['—', '—', '—']
            else ...<String>[
              s.cm != null ? _n2(s.cm!) : '—',
              s.cp != null ? _n2(s.cp!) : '—',
              _n2(s.total),
            ],
          r.totalGeneral > 0 ? _n2(r.totalGeneral) : '—',
          rangTxt,
          '10',
          r.seuilAtteint ? '✓' : '',
          !r.seuilAtteint && r.totalGeneral > 0 ? '✓' : '',
        ]);
      }
    }
    return pw.Table.fromTextArray(
      headers: head,
      data: body,
      border: pw.TableBorder.all(color: _borderHex, width: 0.5),
      headerStyle: pw.TextStyle(
          color: PdfColors.white,
          fontSize: 6.8,
          fontWeight: pw.FontWeight.bold),
      headerDecoration: pw.BoxDecoration(color: _headerBlue),
      cellStyle: pw.TextStyle(color: _darkText, fontSize: 6.8),
      cellAlignment: pw.Alignment.center,
      headerAlignment: pw.Alignment.center,
      oddRowDecoration: pw.BoxDecoration(color: _zebra),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2.5),
    );
  }

  static pw.Widget _recapTable(PedEvalRecap recap) {
    final List<List<String>> data = <List<String>>[
      <String>['Effectif total de la classe', '${recap.effectifG}', '${recap.effectifF}', '${recap.effectifTotal}'],
      <String>["Nombre d'élèves ayant composé", '${recap.ayantComposeG}', '${recap.ayantComposeF}', '${recap.ayantComposeTotal}'],
      <String>['Ont atteint le seuil de réussite', '${recap.ayantAtteintSeuilG}', '${recap.ayantAtteintSeuilF}', '${recap.ayantAtteintSeuilTotal}'],
      <String>["N'ont pas atteint le seuil", '${recap.nAyantPasAtteintG}', '${recap.nAyantPasAtteintF}', '${recap.nAyantPasAtteintTotal}'],
      <String>[
        '% de réussite',
        recap.pourcentageReussiteG.toStringAsFixed(2),
        recap.pourcentageReussiteF.toStringAsFixed(2),
        recap.pourcentageReussiteTotal.toStringAsFixed(2),
      ],
    ];
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: <pw.Widget>[
        pw.Text("RÉCAPITULATIF DE L'ÉVALUATION",
            style: pw.TextStyle(
                color: _headerBlue,
                fontSize: 11,
                fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Table.fromTextArray(
          headers: <String>['', 'Garçons', 'Filles', 'Total'],
          data: data,
          border: pw.TableBorder.all(color: _borderHex, width: 0.5),
          headerStyle: pw.TextStyle(
              color: PdfColors.white,
              fontSize: 8,
              fontWeight: pw.FontWeight.bold),
          headerDecoration: pw.BoxDecoration(color: _headerBlue),
          cellStyle: pw.TextStyle(color: _darkText, fontSize: 8),
          headerAlignment: pw.Alignment.center,
          cellAlignment: pw.Alignment.center,
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        ),
      ],
    );
  }

  static pw.Widget _signatures(
      {required String teacherName, required String directorName}) {
    pw.Widget block(String role, String name) {
      return pw.Expanded(
        child: pw.Column(
          children: <pw.Widget>[
            pw.Text(role,
                style: pw.TextStyle(
                    fontSize: 9, fontWeight: pw.FontWeight.bold, color: _grayText)),
            pw.SizedBox(height: 22),
            pw.Container(width: 130, height: 0.6, color: _borderHex),
            pw.SizedBox(height: 3),
            pw.Text(name.isEmpty ? '—' : name,
                style: pw.TextStyle(fontSize: 8.5, color: _darkText)),
          ],
        ),
      );
    }

    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: <pw.Widget>[
        block("L'Enseignant", teacherName),
        pw.SizedBox(width: 30),
        block('Le Directeur', directorName),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Génération PDF NATIVE (package:pdf) du module Finances & Économat —
// miroir des exports PDF côté client du web (finance-exports.ts :
// exportTransactionsToPdf :502, exportStudentAccountsToPdf :1073,
// exportStudentHistoryToPdf :1230, exportArrearsToPdf :1963 ;
// reports-exports.ts : exportBilanPeriodiqueToPdf :124,
// exportCashJournalToPdf :428, exportAuditReportToPdf :792 ;
// expenses/page.tsx PDF, treasury/page.tsx PDF).
//
// ⭐ 2026-12-09 — Parité « Excel + PDF à tous les niveaux, tous les modules » :
// chaque onglet finance dispose maintenant de DEUX boutons (Excel + PDF)
// construits à partir des MÊMES lignes neutres.
//
// En-tête officiel : bande navy Academia + liseré vert/rouge (drapeau du
// Bénin, miroir drawOfficialHeader web) + pied de page paginé.
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/export/export_service.dart';

class FinancePdfExports {
  FinancePdfExports._();

  // Couleurs de la charte (mêmes hex que finance_excel_exports.dart).
  static final PdfColor _headerBlue = PdfColor.fromInt(0xFF1E3A8A);
  static final PdfColor _emeraldText = PdfColor.fromInt(0xFF047857);
  static final PdfColor _grayText = PdfColor.fromInt(0xFF64748B);
  static final PdfColor _darkText = PdfColor.fromInt(0xFF1E293B);
  static final PdfColor _zebra = PdfColor.fromInt(0xFFF8FAFC);
  static final PdfColor _borderHex = PdfColor.fromInt(0xFFE2E8F0);
  static final PdfColor _flagGreen = PdfColor.fromInt(0xFF008751);
  static final PdfColor _flagRed = PdfColor.fromInt(0xFFE8112D);
  static final PdfColor _flagYellow = PdfColor.fromInt(0xFFFCD116);

  // ── Moteur générique ──────────────────────────────────────────────────────

  /// Construit un document A4 multi-sections puis l'ENREGISTRE dans
  /// Téléchargements (⭐ 2026-12-14 : plus de feuille de partage pour les
  /// générations — même comportement que le navigateur web).
  static Future<bool> shareSections({
    required String fileName,
    required List<PdfReportSection> sections,
    pw.PageOrientation orientation = pw.PageOrientation.portrait,
    String? documentTitle,
  }) async {
    try {
      final pw.Document doc = pw.Document();
      final pw.PageOrientation orient = sections.length > 1 ||
          sections.any((PdfReportSection s) => s.headers.length > 7)
          ? pw.PageOrientation.landscape
          : orientation;

      doc.addPage(pw.MultiPage(
        pageFormat: orient == pw.PageOrientation.landscape
            ? PdfPageFormat.a4.landscape
            : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(28, 30, 28, 34),
        header: (pw.Context ctx) => _officialHeader(
          documentTitle ?? sections.first.title,
        ),
        footer: (pw.Context ctx) => _footer(ctx),
        build: (pw.Context ctx) => <pw.Widget>[
          for (final PdfReportSection s in sections) ..._buildSection(s),
        ],
      ));

      final Uint8List bytes = await doc.save();
      // ⭐ 2026-12-14 — « Exporter » = ENREGISTRER (fichier réel dans
      // Téléchargements, comme le navigateur web) — plus de feuille de
      // partage système pour les générations de PDF.
      return ExportService.saveToDownloads(
        bytes: bytes,
        fileName: fileName,
      );
    } catch (_) {
      return false;
    }
  }

  /// Bande d'en-tête officielle (miroir drawOfficialHeader web : drapeau du
  /// Bénin + titre du document sur fond navy).
  static pw.Widget _officialHeader(String title) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 12),
      padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: pw.BoxDecoration(
        color: _headerBlue,
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
      ),
      child: pw.Row(
        children: <pw.Widget>[
          // Drapeau du Bénin (vertical : vert | jaune+rouge — miroir web).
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
                pw.Text(
                  'ACADEMIA HELM',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 8,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 12.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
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
      padding: const pw.EdgeInsets.only(top: 8),
      decoration: pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: _borderHex)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: <pw.Widget>[
          pw.Text(
            'Export mobile Academia Helm — ${_dateLabel(DateTime.now())}',
            style: pw.TextStyle(color: _grayText, fontSize: 7.5),
          ),
          pw.Text(
            'Page ${ctx.pageNumber} / ${ctx.pagesCount}',
            style: pw.TextStyle(color: _grayText, fontSize: 7.5),
          ),
        ],
      ),
    );
  }

  static List<pw.Widget> _buildSection(PdfReportSection s) {
    final List<List<String>> data = s.rows
        .map((List<Object?> r) => List<String>.generate(
              s.headers.length,
              (int c) => _cellText(c < r.length ? r[c] : null),
            ))
        .toList();

    // Ligne TOTAL (somme de la colonne montant) — miroir _writeTable Excel.
    if (s.total && s.rows.isNotEmpty && s.amountCol < s.headers.length) {
      num sum = 0;
      for (final List<Object?> r in s.rows) {
        final Object? v = s.amountCol < r.length ? r[s.amountCol] : null;
        if (v is num) sum += v;
      }
      data.add(List<String>.generate(
        s.headers.length,
        (int c) => c == s.amountCol ? _fmt(sum) : (c == 0 ? 'TOTAL' : ''),
      ));
    }

    final pw.TableBorder border = pw.TableBorder.all(
      color: _borderHex,
      width: 0.5,
    );

    final List<pw.Widget> out = <pw.Widget>[];
    if (s.title.isNotEmpty && s.showSectionTitle) {
      out.add(pw.Container(
        margin: const pw.EdgeInsets.only(top: 6, bottom: 6),
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: pw.BoxDecoration(
          color: _zebra,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
          border: pw.Border.all(color: _borderHex),
        ),
        child: pw.Text(
          s.title,
          style: pw.TextStyle(
            color: _darkText,
            fontSize: 10.5,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ));
    }
    if (s.subtitle != null && s.subtitle!.isNotEmpty) {
      out.add(pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Text(
          s.subtitle!,
          style: pw.TextStyle(color: _grayText, fontSize: 8, fontStyle: pw.FontStyle.italic),
        ),
      ));
    }
    out.add(pw.TableHelper.fromTextArray(
      headers: s.headers,
      data: data,
      border: border,
      headerDecoration: pw.BoxDecoration(color: _headerBlue),
      headerStyle: pw.TextStyle(
        color: PdfColors.white,
        fontSize: 8.5,
        fontWeight: pw.FontWeight.bold,
      ),
      headerAlignment: pw.Alignment.center,
      cellStyle: pw.TextStyle(color: _darkText, fontSize: 8),
      cellAlignment: pw.Alignment.centerLeft,
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3.5),
      oddRowDecoration: pw.BoxDecoration(color: _zebra),
      columnWidths: _columnWidths(s),
      // Montants alignés à droite (alignement par cellule via header loop
      // non disponible → on aligne TOUTES les cellules à gauche et la colonne
      // montant par textAlignOverride ci-dessous).
    ));
    out.add(pw.SizedBox(height: 14));
    return out;
  }

  static Map<int, pw.TableColumnWidth>? _columnWidths(PdfReportSection s) {
    if (s.flexWidths == null || s.flexWidths!.length != s.headers.length) {
      return null;
    }
    return <int, pw.TableColumnWidth>{
      for (int i = 0; i < s.flexWidths!.length; i++)
        i: pw.FlexColumnWidth(s.flexWidths![i]),
    };
  }

  // ── Builders par onglet (signatures = finance_excel_exports.dart) ─────────

  /// Encaissements (web : exportTransactionsToPdf).
  static Future<bool> transactions({
    required List<({DateTime? date, String receipt, String student, num amount,
        String method, String type, num generalShare})> rows,
  }) {
    return shareSections(
      fileName: 'Encaissements_${_stamp()}.pdf',
      documentTitle: 'Historique des encaissements',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Historique des encaissements',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>['Date', 'Reçu', 'Élève', 'Montant (FCFA)',
              'Méthode', 'Type', 'Part frais généraux'],
          rows: rows
              .map((r) => <Object?>[
                    _dateTimeLabel(r.date),
                    r.receipt.isEmpty ? '—' : r.receipt,
                    r.student.isEmpty ? '—' : r.student,
                    r.amount,
                    r.method.isEmpty ? '—' : r.method,
                    r.type.isEmpty ? '—' : r.type,
                    r.generalShare,
                  ])
              .toList(),
          amountCol: 3,
          total: true,
          flexWidths: <double>[2.4, 2.2, 3.2, 1.9, 1.7, 1.5, 2.1],
        ),
      ],
    );
  }

  /// Comptes élèves (web : exportStudentAccountsToPdf).
  static Future<bool> studentAccounts({
    required List<({String student, String matricule, String classe, num due,
        num paid, num arrears, num balance, String status})> rows,
    required String yearLabel,
  }) {
    const Map<String, String> statusLabels = <String, String>{
      'BLOCKED': 'Bloqué', 'ACTIVE': 'Actif', 'OVERDUE': 'En retard',
      'SETTLED': 'Soldé',
    };
    return shareSections(
      fileName: 'Comptes_Eleves_${_stamp()}.pdf',
      documentTitle: 'Comptes élèves',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Comptes élèves',
          subtitle: 'Année scolaire : $yearLabel',
          headers: <String>['Élève', 'Matricule', 'Classe', 'Total dû', 'Payé',
              'Arriérés', 'Solde', 'Statut'],
          rows: rows
              .map((r) => <Object?>[
                    r.student,
                    r.matricule.isEmpty ? '—' : r.matricule,
                    r.classe.isEmpty ? '—' : r.classe,
                    r.due, r.paid, r.arrears, r.balance,
                    statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
                  ])
              .toList(),
          amountCol: 3,
          total: true,
          flexWidths: <double>[3.4, 1.9, 1.5, 1.6, 1.6, 1.6, 1.6, 1.5],
        ),
      ],
    );
  }

  /// Historique d'un élève (web : exportStudentHistoryToPdf).
  static Future<bool> studentHistory({
    required String student,
    required String classe,
    required num due,
    required num paid,
    required num balance,
    required List<({DateTime? date, String receipt, String label, num amount,
        String method, String status})> rows,
  }) {
    return shareSections(
      fileName: 'Historique_${_stamp()}.pdf',
      documentTitle: 'Historique des paiements — $student',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Synthèse du compte',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>['Élève', 'Classe', 'Total dû (FCFA)',
              'Payé (FCFA)', 'Solde (FCFA)'],
          rows: <List<Object?>>[
            <Object?>[student, classe, due, paid, balance],
          ],
          amountCol: 2,
          total: false,
          flexWidths: <double>[3.2, 1.6, 1.8, 1.8, 1.8],
        ),
        PdfReportSection(
          title: 'Historique des transactions',
          headers: <String>['Date', 'Reçu', 'Libellé', 'Montant (FCFA)',
              'Méthode', 'Statut'],
          rows: rows
              .map((r) => <Object?>[
                    _dateTimeLabel(r.date),
                    r.receipt.isEmpty ? '—' : r.receipt,
                    r.label.isEmpty ? '—' : r.label,
                    r.amount,
                    r.method.isEmpty ? '—' : r.method,
                    r.status.isEmpty ? '—' : r.status,
                  ])
              .toList(),
          amountCol: 3,
          total: true,
          flexWidths: <double>[2.3, 2.0, 2.8, 1.8, 1.7, 1.6],
        ),
      ],
    );
  }

  /// Dépenses (web : PDF expenses/page.tsx).
  static Future<bool> expenses({
    required List<({String date, String categorie, String description,
        num amount, String status})> rows,
  }) {
    const Map<String, String> statusLabels = <String, String>{
      'APPROVED': 'Approuvé', 'PENDING': 'En attente', 'REJECTED': 'Rejeté',
      'PAID': 'Payé',
    };
    return shareSections(
      fileName: 'Depenses_${_stamp()}.pdf',
      documentTitle: 'Liste des dépenses',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Liste des dépenses',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>['Date', 'Catégorie', 'Description',
              'Montant (FCFA)', 'Statut'],
          rows: rows
              .map((r) => <Object?>[
                    r.date.isEmpty ? '—' : r.date,
                    r.categorie.isEmpty ? '—' : r.categorie,
                    r.description.isEmpty ? '—' : r.description,
                    r.amount,
                    statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
                  ])
              .toList(),
          amountCol: 3,
          total: true,
          flexWidths: <double>[1.6, 2.2, 4.0, 1.8, 1.5],
        ),
      ],
    );
  }

  /// État des arriérés (web : exportArrearsToPdf).
  static Future<bool> arrears({
    required List<({String student, String classe, String annee, num due,
        num paid, num balance, String level, String status})> rows,
  }) {
    const Map<String, String> levelLabels = <String, String>{
      'LOW': 'Faible', 'MEDIUM': 'Moyen', 'HIGH': 'Élevé', 'CRITICAL': 'Critique',
    };
    const Map<String, String> statusLabels = <String, String>{
      'OPEN': 'Ouvert', 'PARTIALLY_PAID': 'Partiellement payé', 'PAID': 'Soldé',
      'WRITTEN_OFF': 'Abandonné', 'TRANSFERRED': 'Transféré',
    };
    return shareSections(
      fileName: 'Etat_arrieres_${_stamp()}.pdf',
      documentTitle: 'Liste des arriérés',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Liste des arriérés',
          subtitle: 'Restant dû par élève — export mobile Academia Helm',
          headers: <String>['Élève', 'Classe', 'Année', 'Total dû', 'Payé',
              'Solde', 'Niveau', 'Statut'],
          rows: rows
              .map((r) => <Object?>[
                    r.student, r.classe, r.annee, r.due, r.paid, r.balance,
                    levelLabels[r.level] ?? (r.level.isEmpty ? '—' : r.level),
                    statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
                  ])
              .toList(),
          amountCol: 3,
          total: true,
          flexWidths: <double>[3.2, 1.4, 1.5, 1.5, 1.5, 1.5, 1.3, 2.0],
        ),
      ],
    );
  }

  /// Bilan périodique (web : exportBilanPeriodiqueToPdf — 3 sections).
  static Future<bool> bilanPeriodique({
    required num totalEncaissement,
    required num totalDepenses,
    required num soldeNet,
    required List<({String label, num total, int count})> parClasse,
    required List<({String label, num total, int count})> parCategorie,
    required String periode,
  }) {
    return shareSections(
      fileName: 'Bilan_periodique_${_stamp()}.pdf',
      documentTitle: 'Bilan périodique',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Bilan périodique — synthèse',
          subtitle: periode,
          headers: <String>['Indicateur', 'Montant (FCFA)'],
          rows: <List<Object?>>[
            <Object?>['Total encaissements', totalEncaissement],
            <Object?>['Total dépenses', totalDepenses],
            <Object?>['Solde net', soldeNet],
          ],
          amountCol: 1,
          total: false,
          flexWidths: <double>[3.5, 1.8],
        ),
        PdfReportSection(
          title: 'Bilan périodique — encaissements par classe',
          headers: <String>['Classe', 'Montant (FCFA)', 'Nb transactions'],
          rows: parClasse
              .map((r) => <Object?>[r.label, r.total, r.count])
              .toList(),
          amountCol: 1,
          total: true,
          flexWidths: <double>[3.0, 1.8, 1.8],
        ),
        PdfReportSection(
          title: 'Bilan périodique — encaissements par catégorie',
          headers: <String>['Catégorie', 'Montant (FCFA)', 'Nb transactions'],
          rows: parCategorie
              .map((r) => <Object?>[r.label, r.total, r.count])
              .toList(),
          amountCol: 1,
          total: true,
          flexWidths: <double>[3.0, 1.8, 1.8],
        ),
      ],
    );
  }

  /// Journal de caisse (web : exportCashJournalToPdf).
  static Future<bool> cashJournal({
    required List<({DateTime? date, String receipt, String student,
        String classe, String caisse, num amount, String type, String method,
        String cashier})> rows,
    required num totalIn,
    required num totalOut,
    required num netBalance,
    required String periode,
  }) {
    return shareSections(
      fileName: 'Journal_caisse_${_stamp()}.pdf',
      documentTitle: 'Journal de caisse',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Journal de caisse',
          subtitle: '$periode — Total entrées ${_fmt(totalIn)} · '
              'Total sorties ${_fmt(totalOut)} · Solde net ${_fmt(netBalance)}',
          headers: <String>['Date', 'Reçu', 'Élève', 'Classe', 'Caisse',
              'Montant', 'Type', 'Méthode', 'Caissier'],
          rows: rows
              .map((r) => <Object?>[
                    _dateTimeLabel(r.date),
                    r.receipt,
                    r.student,
                    r.classe,
                    r.caisse,
                    r.amount,
                    r.type == 'REVERSAL' ? 'Annulation' : 'Paiement',
                    r.method,
                    r.cashier,
                  ])
              .toList(),
          amountCol: 5,
          total: true,
          flexWidths: <double>[2.2, 2.0, 2.8, 1.3, 1.5, 1.5, 1.4, 1.5, 1.9],
        ),
      ],
    );
  }

  /// Bilan des encaissements (web : PDF CollectionSummaryContent — 2 sections).
  static Future<bool> collectionSummary({
    required List<({String student, String classe, num arrearRemaining,
        num inscriptionPaid, num reinscriptionPaid, num scolarite,
        String personalisation, Map<String, num> tranches, num totalDue,
        num totalPaid, num reste})> students,
    required List<({int effectif, String classe, num arrieres,
        num inscriptionPaid, num reinscriptionPaid, num scolarite,
        int personnalisations, num reduction, Map<String, num> tranches,
        num totalDue, num totalPaid, num reste, num soldeParClasse})> recap,
    required List<String> trancheLabels,
  }) {
    return shareSections(
      fileName: 'bilan-encaissements-${_stamp(dateOnly: true)}.pdf',
      documentTitle: 'Bilan des encaissements',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Bilan des encaissements — détail par élève',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>[
            'Noms et Prénoms', 'Classe', 'Arriéré', 'Inscription',
            'Réinscription', 'Scolarité', 'Personnalisation',
            ...trancheLabels, 'Total dû', 'Total payé', 'Reste à payer',
          ],
          rows: students
              .map((r) => <Object?>[
                    r.student, r.classe, r.arrearRemaining, r.inscriptionPaid,
                    r.reinscriptionPaid, r.scolarite, r.personalisation,
                    ...trancheLabels.map((String l) => r.tranches[l] ?? 0),
                    r.totalDue, r.totalPaid, r.reste,
                  ])
              .toList(),
          amountCol: 2,
          total: false,
        ),
        PdfReportSection(
          title: 'Bilan des encaissements — récapitulatif par classe',
          headers: <String>[
            'Effectif', 'Classe', 'Arriérés', 'Inscription', 'Réinscription',
            'Scolarité', 'Perso.', 'Réduction', ...trancheLabels,
            'Total dû', 'Total payé', 'Reste', 'Solde classe',
          ],
          rows: recap
              .map((r) => <Object?>[
                    r.effectif, r.classe, r.arrieres, r.inscriptionPaid,
                    r.reinscriptionPaid, r.scolarite, r.personnalisations,
                    r.reduction,
                    ...trancheLabels.map((String l) => r.tranches[l] ?? 0),
                    r.totalDue, r.totalPaid, r.reste, r.soldeParClasse,
                  ])
              .toList(),
          amountCol: 2,
          total: false,
        ),
      ],
    );
  }

  /// Rapport de contrôle & audit financier (web : exportAuditReportToPdf —
  /// 4 sections : synthèse, anomalies, écarts de caisse, transactions suspectes).
  static Future<bool> auditReport({
    required int anomalyCount,
    required int unresolvedAnomalies,
    required int reversalCount,
    required num reversalTotal,
    required int nocturnalCount,
    required int highValueCount,
    required num highValueTotal,
    required int mismatchCount,
    required int missedRate,
    required int missedCount,
    required List<({String type, String severite, String reference,
        String detecteeLe, String resolu})> anomalies,
    required List<({String code, String caisse, num theorique, num declare,
        num ecart, String statut})> mismatches,
    required List<({DateTime? date, String receipt, String student,
        num amount, String method, String cashier, String categorie})> suspicious,
    required String yearLabel,
  }) {
    return shareSections(
      fileName: 'Rapport_audit_${_stamp(dateOnly: true)}.pdf',
      documentTitle: 'Rapport de contrôle & audit financier',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Synthèse',
          subtitle: 'Année scolaire : $yearLabel — période analysée : 30 derniers jours',
          headers: <String>['Indicateur', 'Valeur', 'Détail'],
          rows: <List<Object?>>[
            <Object?>['Anomalies détectées', anomalyCount,
                '$unresolvedAnomalies non résolue(s)'],
            <Object?>['Annulations (30 jours)', reversalCount,
                '${_fmt(reversalTotal)} FCFA'],
            <Object?>['Transactions nocturnes', nocturnalCount, 'entre 21h et 6h'],
            <Object?>['Transactions à montant élevé', highValueCount,
                '${_fmt(highValueTotal)} FCFA'],
            <Object?>['Écarts de caisse', mismatchCount,
                mismatchCount > 0 ? 'vérification requise' : 'OK'],
            <Object?>['Taux clôtures manquées', '$missedRate%',
                '$missedCount manquante(s)'],
          ],
          amountCol: 99,
          total: false,
          flexWidths: <double>[3.2, 1.2, 3.2],
        ),
        PdfReportSection(
          title: 'Anomalies détectées',
          headers: <String>['Type', 'Sévérité', 'Référence', 'Détectée le',
              'Résolu'],
          rows: anomalies
              .map((a) => <Object?>[a.type, a.severite, a.reference,
                  a.detecteeLe, a.resolu])
              .toList(),
          amountCol: 99,
          total: false,
          flexWidths: <double>[2.6, 1.3, 2.2, 1.9, 1.2],
        ),
        PdfReportSection(
          title: 'Écarts de caisse',
          headers: <String>['Code', 'Caisse', 'Théorique', 'Déclaré', 'Écart',
              'Statut'],
          rows: mismatches
              .map((m) => <Object?>[m.code, m.caisse, m.theorique, m.declare,
                  m.ecart, m.statut])
              .toList(),
          amountCol: 2,
          total: false,
          flexWidths: <double>[1.3, 2.4, 1.6, 1.6, 1.3, 1.6],
        ),
        PdfReportSection(
          title: 'Transactions suspectes',
          headers: <String>['Date', 'Reçu', 'Élève', 'Montant', 'Méthode',
              'Caissier', 'Catégorie'],
          rows: suspicious
              .map((s) => <Object?>[
                    _dateLabel(s.date),
                    s.receipt, s.student, s.amount, s.method, s.cashier,
                    s.categorie,
                  ])
              .toList(),
          amountCol: 3,
          total: false,
          flexWidths: <double>[1.6, 1.9, 2.4, 1.4, 1.5, 1.7, 1.7],
        ),
      ],
    );
  }

  /// Multi-caisses (web : PDF exportAllCashRegistersToPdf — synthèse + sections).
  static Future<bool> cashRegisters({
    required List<({String code, String nom, String responsable,
        String statut, num opening, num balance, int txCount})> registers,
    required Map<String, List<({DateTime? date, String receipt, String student,
        num amount, String method})>> transactionsByRegister,
  }) {
    final List<PdfReportSection> sections = <PdfReportSection>[
      PdfReportSection(
        title: 'Multi-caisses — synthèse',
        subtitle: 'Année scolaire en cours — export mobile Academia Helm',
        headers: <String>['Code', 'Caisse', 'Responsable', 'Statut',
            "Fond d'ouverture", 'Solde', 'Nb tx'],
        rows: registers
            .map((r) => <Object?>[r.code, r.nom, r.responsable, r.statut,
                r.opening, r.balance, r.txCount])
            .toList(),
        amountCol: 4,
        total: false,
        flexWidths: <double>[1.4, 2.8, 2.4, 1.3, 1.9, 1.6, 1.0],
      ),
    ];
    transactionsByRegister.forEach((String code,
        List<({DateTime? date, String receipt, String student, num amount,
            String method})> txs) {
      sections.add(PdfReportSection(
        title: 'Transactions — $code',
        headers: <String>['Date', 'Reçu', 'Élève', 'Montant (FCFA)', 'Méthode'],
        rows: txs
            .map((t) => <Object?>[
                  _dateTimeLabel(t.date),
                  t.receipt,
                  t.student,
                  t.amount,
                  t.method,
                ])
            .toList(),
        amountCol: 3,
        total: true,
        flexWidths: <double>[2.3, 2.2, 3.4, 1.9, 1.8],
      ));
    });
    return shareSections(
      fileName: 'Multi_caisses_${_stamp()}.pdf',
      documentTitle: 'Multi-caisses',
      sections: sections,
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Clôtures journalières de trésorerie (web : handleExportPdf de
  /// treasury/page.tsx L194-276 — fichier clotures-AAAA-MM-JJ.pdf, colonnes
  /// Date | Type | Encaissé | Dépensé | Solde | Montant physique | Écart |
  /// Anomalie | Statut | Validée par + ligne TOTAL sur fond ambré).
  static Future<bool> treasuryDailyClosures({
    required List<({String date, String type, num income, num expense,
        num solde, String physique, String ecart, String anomalie,
        String statut, String validateur})> rows,
    String? yearLabel,
  }) {
    final num totalIncome = rows.fold<num>(0, (num s, r) => s + r.income);
    final num totalExpense = rows.fold<num>(0, (num s, r) => s + r.expense);
    final num totalSolde = rows.fold<num>(0, (num s, r) => s + r.solde);
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.date,
              r.type,
              r.income,
              r.expense,
              r.solde,
              r.physique,
              r.ecart,
              r.anomalie,
              r.statut,
              r.validateur,
            ])
        .toList();
    data.add(<Object?>[
      'TOTAL', '', totalIncome, totalExpense, totalSolde, '', '', '', '', '',
    ]);
    return shareSections(
      fileName: 'clotures-${_stamp(dateOnly: true)}.pdf',
      documentTitle: 'Clôtures journalières',
      orientation: pw.PageOrientation.landscape,
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Clôtures journalières',
          subtitle: yearLabel == null || yearLabel.isEmpty
              ? 'Année scolaire en cours — export mobile Academia Helm'
              : 'Année : $yearLabel — export mobile Academia Helm',
          headers: <String>[
            'Date', 'Type', 'Encaissements', 'Dépenses', 'Solde',
            'Montant physique', 'Écart', 'Anomalie', 'Statut', 'Validée par',
          ],
          rows: data,
          amountCol: 2,
          total: false,
          flexWidths: <double>[1.6, 1.0, 1.5, 1.5, 1.5, 1.6, 1.2, 1.0, 1.2, 1.9],
        ),
      ],
    );
  }

  /// Budget des dépenses par catégorie (web : handleExportBudgetPdf de
  /// expenses/page.tsx L581-649 — budget-depenses-AAAA-MM-JJ.pdf).
  static Future<bool> expenseBudgets({
    required List<({String categorie, num alloue, num depense, num restant,
        int pct, String statut})> rows,
    required String yearLabel,
  }) {
    final num totalAlloue = rows.fold<num>(0, (num s, r) => s + r.alloue);
    final num totalDepense = rows.fold<num>(0, (num s, r) => s + r.depense);
    final num totalRestant = rows.fold<num>(0, (num s, r) => s + r.restant);
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.categorie,
              r.alloue,
              r.depense,
              r.restant,
              '${r.pct}%',
              r.statut,
            ])
        .toList();
    data.add(<Object?>[
      'TOTAL', totalAlloue, totalDepense, totalRestant, '', '',
    ]);
    return shareSections(
      fileName: 'budget-depenses-${_stamp(dateOnly: true)}.pdf',
      documentTitle: 'Budget par catégorie',
      sections: <PdfReportSection>[
        PdfReportSection(
          title: 'Budget par catégorie',
          subtitle: yearLabel.isEmpty
              ? 'Année scolaire en cours — export mobile Academia Helm'
              : 'Année scolaire : $yearLabel — export mobile Academia Helm',
          headers: <String>[
            'Catégorie', 'Budget alloué (FCFA)', 'Dépensé (FCFA)',
            'Restant (FCFA)', '% utilisé', 'Statut',
          ],
          rows: data,
          amountCol: 1,
          total: false,
          flexWidths: <double>[3.0, 1.7, 1.5, 1.5, 1.2, 1.6],
        ),
      ],
    );
  }

  static String _cellText(Object? v) {
    if (v == null) return '';
    if (v is num) return _fmt(v);
    return v.toString();
  }

  static String _dateTimeLabel(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/'
        '${d.year} '
        '${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
  }

  static String _dateLabel(DateTime? d) {
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/'
        '${d.year}';
  }

  static String _fmt(num v) {
    final String s = v.toInt().toString();
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      out.write(s[i]);
      final int remaining = s.length - 1 - i;
      if (remaining > 0 && remaining % 3 == 0) out.write(' ');
    }
    return out.toString();
  }

  static String _stamp({bool dateOnly = false}) {
    final DateTime now = DateTime.now();
    final String day = now.day.toString().padLeft(2, '0');
    final String month = now.month.toString().padLeft(2, '0');
    final String base = '$day$month${now.year}';
    if (dateOnly) return base;
    return '${base}_${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}';
  }
}

/// Une section du rapport PDF — données neutres (headers + rows de scalaires),
/// même contrat que `FinanceSheet` du module Excel.
class PdfReportSection {
  const PdfReportSection({
    required this.title,
    required this.headers,
    required this.rows,
    this.subtitle,
    this.amountCol = 99,
    this.total = false,
    this.flexWidths,
    this.showSectionTitle = true,
  });

  final String title;
  final String? subtitle;
  final List<String> headers;
  final List<List<Object?>> rows;
  final int amountCol;
  final bool total;
  final List<double>? flexWidths;
  final bool showSectionTitle;
}

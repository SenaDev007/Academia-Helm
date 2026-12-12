// ═══════════════════════════════════════════════════════════════════════════
// Génération Excel NATIVE (syncfusion_flutter_xlsio) du module Finances &
// Économat — remplace les exports Excel côté client du web (excel-exports.ts,
// reports-exports.ts, xlsx de CollectionSummaryContent) qui ne peuvent pas
// tourner en Dart. Chaque builder reçoit des lignes neutres (headers + rows)
// construites à partir des modèles des onglets, puis le classeur est
// ENREGISTRÉ dans Téléchargements via ExportService.saveToDownloads
// (⭐ 2026-12-14 : « Exporter » = fichier réel, plus de feuille de partage).
//
// Correspondances web → mobile :
//   • exportTransactionsToExcel      → onglet « Encaissements »
//   • exportStudentAccountsToExcel   → onglet « Comptes élèves »
//   • exportExpensesToExcel          → onglet « Dépenses »
//   • exportArrearsStateToExcel      → « Rapports financiers / État des arriérés »
//   • exportBilanPeriodiqueToExcel   → « Rapports financiers / Bilan périodique »
//   • exportCashJournalToExcel       → « Rapports financiers / Journal de caisse »
//   • CollectionSummary (xlsx)       → « Bilan des encaissements » (2 feuilles)
//   • exportAuditReportToExcel       → « Contrôle & Audit » (4 feuilles)
//   • exportAllCashRegistersToExcel  → « Multi-caisses »
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:typed_data';

import 'package:syncfusion_flutter_xlsio/xlsio.dart' as x;

import '../../../core/export/export_service.dart';

class FinanceExcelExports {
  FinanceExcelExports._();

  // Couleurs de la charte Academia (web : COLORS des excel-exports).
  static const String _headerBlue = '#1E3A8A';
  static const String _emeraldText = '#047857';
  static const String _grayText = '#64748B';
  static const String _darkText = '#1E293B';
  static const String _zebra = '#F8FAFC';
  static const String _borderHex = '#E2E8F0';

  /// Écrit une feuille « tableau » standard : titre + sous-titre + en-têtes
  /// stylés + lignes zébrées + largeurs. Retourne l'index de la dernière ligne.
  static int _writeTable(
    x.Worksheet ws, {
    required String title,
    required List<String> headers,
    required List<List<Object?>> rows,
    String? subtitle,
    String? footerLabel,
    List<double>? widths,
    int numericFrom = 99, // colonnes >= index traitées comme des montants
    int totalCol = -1, // colonne à sommer pour la ligne TOTAL
  }) {
    final int numCols = headers.length;
    int row = 1;

    // Titre du document.
    ws.getRangeByIndex(row, 1, row, numCols).merge();
    final x.Range titleCell = ws.getRangeByIndex(row, 1);
    titleCell.setText(title);
    titleCell.cellStyle.bold = true;
    titleCell.cellStyle.fontSize = 14;
    titleCell.cellStyle.backColor = _headerBlue;
    titleCell.cellStyle.fontColor = '#FFFFFF';
    titleCell.cellStyle.hAlign = x.HAlignType.center;
    titleCell.cellStyle.vAlign = x.VAlignType.center;
    ws.getRangeByIndex(row, 1, row, numCols).cellStyle.backColor = _headerBlue;
    ws.getRangeByIndex(row, 1, row, numCols).cellStyle.fontColor = '#FFFFFF';
    ws.getRangeByIndex(row, 1, row, numCols).cellStyle.bold = true;
    row++;

    if (subtitle != null && subtitle.isNotEmpty) {
      ws.getRangeByIndex(row, 1, row, numCols).merge();
      final x.Range sub = ws.getRangeByIndex(row, 1);
      sub.setText(subtitle);
      sub.cellStyle.italic = true;
      sub.cellStyle.fontSize = 10;
      sub.cellStyle.fontColor = _grayText;
      sub.cellStyle.hAlign = x.HAlignType.center;
      row++;
    }
    row++;

    // En-têtes du tableau.
    for (int c = 0; c < numCols; c++) {
      final x.Range cell = ws.getRangeByIndex(row, c + 1);
      cell.setText(headers[c]);
      cell.cellStyle.bold = true;
      cell.cellStyle.fontSize = 11;
      cell.cellStyle.fontColor = '#FFFFFF';
      cell.cellStyle.backColor = _headerBlue;
      cell.cellStyle.borders.all.color = '#FFFFFF';
      cell.cellStyle.hAlign = x.HAlignType.center;
      cell.cellStyle.vAlign = x.VAlignType.center;
    }
    row++;

    // Lignes de données (zébrage + montants à droite).
    for (int r = 0; r < rows.length; r++) {
      final List<Object?> values = rows[r];
      final bool isEven = r % 2 == 0;
      final String back = isEven ? '#FFFFFF' : _zebra;
      for (int c = 0; c < numCols; c++) {
        final x.Range cell = ws.getRangeByIndex(row, c + 1);
        final Object? v = c < values.length ? values[c] : null;
        if (v is num) {
          cell.setNumber(v.toDouble());
        } else {
          cell.setText(v?.toString() ?? '');
        }
        cell.cellStyle.fontSize = 10;
        cell.cellStyle.backColor = back;
        cell.cellStyle.fontColor = c == numericFrom ? _darkText : _darkText;
        cell.cellStyle.borders.all.color = _borderHex;
        if (v is num) {
          cell.cellStyle.hAlign = x.HAlignType.right;
          cell.cellStyle.numberFormat = '#,##0';
          if (c == numericFrom) {
            cell.cellStyle.bold = true;
            cell.cellStyle.fontColor = _emeraldText;
          }
        } else {
          cell.cellStyle.vAlign = x.VAlignType.center;
        }
      }
      row++;
    }

    // Ligne TOTAL.
    if (totalCol >= 0 && rows.isNotEmpty) {
      double sum = 0;
      for (final List<Object?> r in rows) {
        final Object? v = totalCol < r.length ? r[totalCol] : null;
        if (v is num) sum += v.toDouble();
      }
      ws.getRangeByIndex(row, 1, row, totalCol).merge();
      final x.Range label = ws.getRangeByIndex(row, 1);
      label.setText(footerLabel ?? 'TOTAL');
      final x.Range total = ws.getRangeByIndex(row, totalCol + 1);
      total.setNumber(sum);
      for (int c = 1; c <= numCols; c++) {
        final x.Range cell = ws.getRangeByIndex(row, c);
        cell.cellStyle.bold = true;
        cell.cellStyle.fontSize = 11;
        cell.cellStyle.fontColor = '#FFFFFF';
        cell.cellStyle.backColor = _headerBlue;
        cell.cellStyle.hAlign =
            c == totalCol + 1 ? x.HAlignType.right : x.HAlignType.right;
        if (c == totalCol + 1) cell.cellStyle.numberFormat = '#,##0';
      }
      row++;
    }

    // Largeurs de colonnes.
    if (widths != null) {
      for (int c = 0; c < widths.length && c < numCols; c++) {
        ws.getRangeByIndex(1, c + 1).columnWidth = widths[c];
      }
    }
    return row;
  }

  // ── Génériques ────────────────────────────────────────────────────────────

  /// Construit un classeur et le partage. Chaque feuille :
  /// (nom, titre, sous-titre, en-têtes, lignes, colonne montant, total ?).
  static Future<bool> shareWorkbook({
    required String fileName,
    required List<FinanceSheet> sheets,
  }) async {
    try {
      final x.Workbook wb = x.Workbook();
      for (final FinanceSheet s in sheets) {
        final x.Worksheet ws = wb.worksheets.addWithName(s.name);
        _writeTable(
          ws,
          title: s.title,
          subtitle: s.subtitle,
          headers: s.headers,
          rows: s.rows,
          numericFrom: s.amountCol,
          totalCol: s.total ? s.amountCol : -1,
          widths: s.widths,
        );
      }
      final List<int> bytes = wb.saveAsStream();
      wb.dispose();
      // ⭐ 2026-12-14 — « Exporter » = ENREGISTRER (fichier réel dans
      // Téléchargements, comme le navigateur web) — plus de feuille de
      // partage système pour les générations de classeurs.
      return ExportService.saveToDownloads(
        bytes: Uint8List.fromList(bytes),
        fileName: fileName,
      );
    } catch (_) {
      return false;
    }
  }

  // ── Builders par onglet ───────────────────────────────────────────────────

  /// Encaissements (web : exportTransactionsToExcel — Date, Reçu, Élève,
  /// Montant, Méthode, Type + part frais généraux affichés dans l'onglet).
  static Future<bool> transactions({
    required List<({DateTime? date, String receipt, String student, num amount,
        String method, String type, num generalShare})> rows,
  }) {
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.date != null
                  ? '${r.date!.day.toString().padLeft(2, '0')}/'
                      '${r.date!.month.toString().padLeft(2, '0')}/'
                      '${r.date!.year} '
                      '${r.date!.hour.toString().padLeft(2, '0')}:'
                      '${r.date!.minute.toString().padLeft(2, '0')}'
                  : '—',
              r.receipt.isEmpty ? '—' : r.receipt,
              r.student.isEmpty ? '—' : r.student,
              r.amount,
              r.method.isEmpty ? '—' : r.method,
              r.type.isEmpty ? '—' : r.type,
              r.generalShare,
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Encaissements_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Encaissements',
          title: 'Historique des encaissements',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>['Date', 'Reçu', 'Élève', 'Montant (FCFA)',
              'Méthode', 'Type', 'Part frais généraux (FCFA)'],
          rows: data,
          amountCol: 3,
          total: true,
          widths: <double>[19, 18, 30, 16, 14, 12, 22],
        ),
      ],
    );
  }

  /// Comptes élèves (web : exportStudentAccountsToExcel).
  static Future<bool> studentAccounts({
    required List<({String student, String matricule, String classe, num due,
        num paid, num arrears, num balance, String status})> rows,
    required String yearLabel,
  }) {
    const Map<String, String> statusLabels = <String, String>{
      'BLOCKED': 'Bloqué',
      'ACTIVE': 'Actif',
      'OVERDUE': 'En retard',
      'SETTLED': 'Soldé',
    };
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.student,
              r.matricule.isEmpty ? '—' : r.matricule,
              r.classe.isEmpty ? '—' : r.classe,
              r.due,
              r.paid,
              r.arrears,
              r.balance,
              statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Comptes_Eleves_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Comptes élèves',
          title: 'Comptes élèves',
          subtitle: 'Année scolaire : $yearLabel',
          headers: <String>['Élève', 'Matricule', 'Classe', 'Total dû (FCFA)',
              'Payé (FCFA)', 'Arriérés (FCFA)', 'Solde (FCFA)', 'Statut'],
          rows: data,
          amountCol: 3,
          total: true,
          widths: <double>[30, 16, 12, 15, 15, 15, 15, 12],
        ),
      ],
    );
  }

  /// Dépenses (web : exportExpensesToExcel).
  static Future<bool> expenses({
    required List<({String date, String categorie, String description,
        num amount, String status})> rows,
  }) {
    const Map<String, String> statusLabels = <String, String>{
      'APPROVED': 'Approuvé',
      'PENDING': 'En attente',
      'REJECTED': 'Rejeté',
      'PAID': 'Payé',
    };
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.date.isEmpty ? '—' : r.date,
              r.categorie.isEmpty ? '—' : r.categorie,
              r.description.isEmpty ? '—' : r.description,
              r.amount,
              statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Depenses_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Dépenses',
          title: 'Liste des dépenses',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: <String>['Date', 'Catégorie', 'Description',
              'Montant (FCFA)', 'Statut'],
          rows: data,
          amountCol: 3,
          total: true,
          widths: <double>[14, 22, 38, 16, 14],
        ),
      ],
    );
  }

  /// État des arriérés (web : exportArrearsStateToExcel).
  static Future<bool> arrears({
    required List<({String student, String classe, String annee, num due,
        num paid, num balance, String level, String status})> rows,
  }) {
    const Map<String, String> levelLabels = <String, String>{
      'LOW': 'Faible', 'MEDIUM': 'Moyen', 'HIGH': 'Élevé', 'CRITICAL': 'Critique',
    };
    const Map<String, String> statusLabels = <String, String>{
      'OPEN': 'Ouvert', 'PARTIALLY_PAID': 'Partiellement payé',
      'PAID': 'Soldé', 'WRITTEN_OFF': 'Abandonné', 'TRANSFERRED': 'Transféré',
    };
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.student,
              r.classe,
              r.annee,
              r.due,
              r.paid,
              r.balance,
              levelLabels[r.level] ?? (r.level.isEmpty ? '—' : r.level),
              statusLabels[r.status] ?? (r.status.isEmpty ? '—' : r.status),
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Etat_arrieres_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Arriérés',
          title: 'Liste des arriérés',
          subtitle: 'Restant dû par élève — export mobile Academia Helm',
          headers: <String>['Élève', 'Classe', 'Année', 'Total dû (FCFA)',
              'Payé (FCFA)', 'Solde (FCFA)', 'Niveau', 'Statut'],
          rows: data,
          amountCol: 3,
          total: true,
          widths: <double>[30, 12, 14, 15, 15, 15, 10, 18],
        ),
      ],
    );
  }

  /// Bilan périodique (web : exportBilanPeriodiqueToExcel).
  static Future<bool> bilanPeriodique({
    required num totalEncaissement,
    required num totalDepenses,
    required num soldeNet,
    required List<({String label, num total, int count})> parClasse,
    required List<({String label, num total, int count})> parCategorie,
    required String periode,
  }) {
    final List<List<Object?>> kpiRows = <List<Object?>>[
      <Object?>['Total encaissements', totalEncaissement],
      <Object?>['Total dépenses', totalDepenses],
      <Object?>['Solde net', soldeNet],
    ];
    final List<List<Object?>> classeRows = parClasse
        .map((r) => <Object?>[r.label, r.total, r.count])
        .toList();
    final List<List<Object?>> catRows = parCategorie
        .map((r) => <Object?>[r.label, r.total, r.count])
        .toList();
    return shareWorkbook(
      fileName: 'Bilan_periodique_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Synthèse',
          title: 'Bilan périodique — synthèse',
          subtitle: periode,
          headers: <String>['Indicateur', 'Montant (FCFA)'],
          rows: kpiRows,
          amountCol: 1,
          total: false,
          widths: <double>[32, 18],
        ),
        FinanceSheet(
          name: 'Par classe',
          title: 'Bilan périodique — encaissements par classe',
          subtitle: periode,
          headers: <String>['Classe', 'Montant (FCFA)', 'Nb transactions'],
          rows: classeRows,
          amountCol: 1,
          total: true,
          widths: <double>[24, 18, 16],
        ),
        FinanceSheet(
          name: 'Par catégorie',
          title: 'Bilan périodique — encaissements par catégorie',
          subtitle: periode,
          headers: <String>['Catégorie', 'Montant (FCFA)', 'Nb transactions'],
          rows: catRows,
          amountCol: 1,
          total: true,
          widths: <double>[24, 18, 16],
        ),
      ],
    );
  }

  /// Journal de caisse (web : exportCashJournalToExcel).
  static Future<bool> cashJournal({
    required List<({DateTime? date, String receipt, String student,
        String classe, String caisse, num amount, String type, String method,
        String cashier})> rows,
    required num totalIn,
    required num totalOut,
    required num netBalance,
    required String periode,
  }) {
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.date != null
                  ? '${r.date!.day.toString().padLeft(2, '0')}/'
                      '${r.date!.month.toString().padLeft(2, '0')}/'
                      '${r.date!.year} '
                      '${r.date!.hour.toString().padLeft(2, '0')}:'
                      '${r.date!.minute.toString().padLeft(2, '0')}'
                  : '—',
              r.receipt,
              r.student,
              r.classe,
              r.caisse,
              r.amount,
              r.type == 'REVERSAL' ? 'Annulation' : 'Paiement',
              r.method,
              r.cashier,
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Journal_caisse_${_stamp()}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Journal de caisse',
          title: 'Journal de caisse',
          subtitle: '$periode — Total entrées ${_fmt(totalIn)} · '
              'Total sorties ${_fmt(totalOut)} · Solde net ${_fmt(netBalance)}',
          headers: <String>['Date', 'Reçu', 'Élève', 'Classe', 'Caisse',
              'Montant (FCFA)', 'Type', 'Méthode', 'Caissier'],
          rows: data,
          amountCol: 5,
          total: true,
          widths: <double>[19, 18, 28, 12, 14, 15, 12, 14, 20],
        ),
      ],
    );
  }

  /// Bilan des encaissements (web : handleExportExcel de
  /// CollectionSummaryContent — 2 feuilles « Bilan détaillé » + « Récapitulatif »).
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
    // Feuille 1 — Bilan détaillé (une ligne par élève).
    final List<String> detailHeaders = <String>[
      'Noms et Prénoms', 'Classe', 'Arriéré (restant dû)', 'Inscription payée',
      'Réinscription payée', 'Scolarité (attendu)', 'Personnalisation',
      ...trancheLabels, 'Total dû', 'Total payé', 'Reste à payer',
    ];
    final List<List<Object?>> detailRows = students
        .map((r) => <Object?>[
              r.student,
              r.classe,
              r.arrearRemaining,
              r.inscriptionPaid,
              r.reinscriptionPaid,
              r.scolarite,
              r.personalisation,
              ...trancheLabels.map((String l) => r.tranches[l] ?? 0),
              r.totalDue,
              r.totalPaid,
              r.reste,
            ])
        .toList();
    // Feuille 2 — Récapitulatif (une ligne par classe).
    final List<String> recapHeaders = <String>[
      'Effectif', 'Classe', 'Arriérés (restant dû)', 'Inscription payée',
      'Réinscription payée', 'Scolarité (attendu)', 'Personnalisations',
      'Réduction totale', ...trancheLabels, 'Total dû', 'Total payé',
      'Reste à payer', 'Solde par classe',
    ];
    final List<List<Object?>> recapRows = recap
        .map((r) => <Object?>[
              r.effectif,
              r.classe,
              r.arrieres,
              r.inscriptionPaid,
              r.reinscriptionPaid,
              r.scolarite,
              r.personnalisations,
              r.reduction,
              ...trancheLabels.map((String l) => r.tranches[l] ?? 0),
              r.totalDue,
              r.totalPaid,
              r.reste,
              r.soldeParClasse,
            ])
        .toList();
    return shareWorkbook(
      fileName: 'bilan-encaissements-${_stamp(dateOnly: true)}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Bilan détaillé',
          title: 'Bilan des encaissements — détail par élève',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: detailHeaders,
          rows: detailRows,
          amountCol: 2,
          total: false,
          widths: <double>[30, 12, 16, 14, 16, 16, 18,
            ...List<double>.filled(trancheLabels.length, 12),
            12, 12, 14],
        ),
        FinanceSheet(
          name: 'Récapitulatif',
          title: 'Bilan des encaissements — récapitulatif par classe',
          subtitle: 'Année scolaire en cours — export mobile Academia Helm',
          headers: recapHeaders,
          rows: recapRows,
          amountCol: 2,
          total: false,
          widths: <double>[10, 12, 18, 16, 18, 18, 14, 16,
            ...List<double>.filled(trancheLabels.length, 12),
            12, 12, 14, 16],
        ),
      ],
    );
  }

  /// Rapport de contrôle & audit (web : exportAuditReportToExcel — 4 feuilles).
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
    final List<List<Object?>> synthRows = <List<Object?>>[
      <Object?>['Anomalies détectées', anomalyCount,
          '$unresolvedAnomalies non résolue(s)'],
      <Object?>['Annulations (30 jours)', reversalCount, '${_fmt(reversalTotal)} FCFA'],
      <Object?>['Transactions nocturnes', nocturnalCount, 'entre 21h et 6h'],
      <Object?>['Transactions à montant élevé', highValueCount,
          '${_fmt(highValueTotal)} FCFA'],
      <Object?>['Écarts de caisse', mismatchCount,
          mismatchCount > 0 ? 'vérification requise' : 'OK'],
      <Object?>['Taux clôtures manquées', '$missedRate%', '$missedCount manquante(s)'],
    ];
    final List<List<Object?>> anomalyRows = anomalies
        .map((a) => <Object?>[a.type, a.severite, a.reference, a.detecteeLe,
            a.resolu])
        .toList();
    final List<List<Object?>> mismatchRows = mismatches
        .map((m) => <Object?>[m.code, m.caisse, m.theorique, m.declare,
            m.ecart, m.statut])
        .toList();
    final List<List<Object?>> susRows = suspicious
        .map((s) => <Object?>[
              s.date != null
                  ? '${s.date!.day.toString().padLeft(2, '0')}/'
                      '${s.date!.month.toString().padLeft(2, '0')}/'
                      '${s.date!.year}'
                  : '—',
              s.receipt,
              s.student,
              s.amount,
              s.method,
              s.cashier,
              s.categorie,
            ])
        .toList();
    return shareWorkbook(
      fileName: 'Rapport_audit_${_stamp(dateOnly: true)}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Synthèse',
          title: 'Rapport de contrôle & audit financier',
          subtitle: 'Année scolaire : $yearLabel — période analysée : 30 derniers jours',
          headers: <String>['Indicateur', 'Valeur', 'Détail'],
          rows: synthRows,
          amountCol: 99,
          total: false,
          widths: <double>[36, 14, 36],
        ),
        FinanceSheet(
          name: 'Anomalies',
          title: 'Anomalies détectées',
          subtitle: 'Année scolaire : $yearLabel',
          headers: <String>['Type', 'Gravité', 'Référence', 'Détectée le',
              'Résolu'],
          rows: anomalyRows,
          amountCol: 99,
          total: false,
          widths: <double>[32, 14, 22, 16, 12],
        ),
        FinanceSheet(
          name: 'Écarts caisse',
          title: 'Écarts de caisse',
          subtitle: 'Année scolaire : $yearLabel',
          headers: <String>['Code', 'Caisse', 'Solde théorique (FCFA)',
              'Solde déclaré (FCFA)', 'Écart (FCFA)', 'Statut'],
          rows: mismatchRows,
          amountCol: 2,
          total: false,
          widths: <double>[14, 24, 20, 20, 15, 14],
        ),
        FinanceSheet(
          name: 'Transactions suspectes',
          title: 'Transactions suspectes',
          subtitle: 'Annulations, opérations nocturnes et montants élevés — 30 jours',
          headers: <String>['Date', 'Reçu', 'Élève', 'Montant (FCFA)',
              'Méthode', 'Caissier', 'Catégorie'],
          rows: susRows,
          amountCol: 3,
          total: true,
          widths: <double>[14, 18, 28, 15, 14, 20, 18],
        ),
      ],
    );
  }

  /// Multi-caisses (web : exportAllCashRegistersToExcel — une feuille par
  /// caisse + feuille Synthèse).
  static Future<bool> cashRegisters({
    required List<({String code, String nom, String responsable,
        String statut, num opening, num balance, int txCount})> registers,
    required Map<String, List<({DateTime? date, String receipt, String student,
        num amount, String method})>> transactionsByRegister,
  }) {
    final List<List<Object?>> synth = registers
        .map((r) => <Object?>[r.code, r.nom, r.responsable, r.statut,
            r.opening, r.balance, r.txCount])
        .toList();
    final List<FinanceSheet> sheets = <FinanceSheet>[
      FinanceSheet(
        name: 'Synthèse',
        title: 'Multi-caisses — synthèse',
        subtitle: 'Année scolaire en cours — export mobile Academia Helm',
        headers: <String>['Code', 'Caisse', 'Responsable', 'Statut',
            'Fond d\u2019ouverture (FCFA)', 'Solde (FCFA)', 'Nb transactions'],
        rows: synth,
        amountCol: 4,
        total: false,
        widths: <double>[12, 26, 22, 12, 22, 16, 16],
      ),
    ];
    transactionsByRegister.forEach((String code,
        List<({DateTime? date, String receipt, String student, num amount,
            String method})> txs) {
      sheets.add(FinanceSheet(
        name: code.length > 28 ? code.substring(0, 28) : (code.isEmpty ? 'Caisse' : code),
        title: 'Transactions — $code',
        subtitle: 'Export mobile Academia Helm',
        headers: <String>['Date', 'Reçu', 'Élève', 'Montant (FCFA)', 'Méthode'],
        rows: txs
            .map((t) => <Object?>[
                  t.date != null
                      ? '${t.date!.day.toString().padLeft(2, '0')}/'
                          '${t.date!.month.toString().padLeft(2, '0')}/'
                          '${t.date!.year} '
                          '${t.date!.hour.toString().padLeft(2, '0')}:'
                          '${t.date!.minute.toString().padLeft(2, '0')}'
                      : '—',
                  t.receipt,
                  t.student,
                  t.amount,
                  t.method,
                ])
            .toList(),
        amountCol: 3,
        total: true,
        widths: <double>[19, 18, 30, 16, 14],
      ));
    });
    return shareWorkbook(fileName: 'Multi_caisses_${_stamp()}.xlsx', sheets: sheets);
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /// Clôtures journalières de trésorerie (web : handleExportExcel de
  /// treasury/page.tsx L155-191 — feuille « Clôtures » : Date, Type,
  /// Encaissements, Dépenses, Solde, Montant physique, Écart, Anomalie,
  /// Validée par + ligne TOTAL).
  static Future<bool> treasuryDailyClosures({
    required List<({String date, String type, num income, num expense,
        num solde, String physique, String ecart, String anomalie,
        String statut, String validateur})> rows,
    String? yearLabel,
  }) {
    final num totalIncome =
        rows.fold<num>(0, (num s, r) => s + r.income);
    final num totalExpense =
        rows.fold<num>(0, (num s, r) => s + r.expense);
    final num totalSolde = rows.fold<num>(0, (num s, r) => s + r.solde);
    final List<List<Object?>> data = rows
        .map((r) => <Object?>[
              r.date,
              r.type,
              r.income,
              r.expense,
              r.solde,
              r.physique == '—' ? '' : r.physique,
              r.ecart == '—' ? '' : r.ecart,
              r.anomalie,
              r.statut,
              r.validateur,
            ])
        .toList();
    data.add(<Object?>[
      'TOTAL', '', totalIncome, totalExpense, totalSolde, '', '', '', '', '',
    ]);
    return shareWorkbook(
      fileName: 'clotures-${_stamp(dateOnly: true)}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Clôtures',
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
          widths: <double>[14, 10, 16, 16, 16, 16, 12, 10, 12, 18],
        ),
      ],
    );
  }

  /// Budget des dépenses par catégorie (web : handleExportBudgetExcel de
  /// expenses/page.tsx L540-578 — feuille « Budget » : Catégorie, Budget
  /// alloué, Dépensé, Restant, % utilisé, Statut + ligne TOTAL).
  static Future<bool> expenseBudgets({
    required List<({String categorie, num alloue, num depense, num restant,
        int pct, String statut})> rows,
    required String yearLabel,
  }) {
    final num totalAlloue =
        rows.fold<num>(0, (num s, r) => s + r.alloue);
    final num totalDepense =
        rows.fold<num>(0, (num s, r) => s + r.depense);
    final num totalRestant =
        rows.fold<num>(0, (num s, r) => s + r.restant);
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
    return shareWorkbook(
      fileName: 'budget-depenses-${_stamp(dateOnly: true)}.xlsx',
      sheets: <FinanceSheet>[
        FinanceSheet(
          name: 'Budget',
          title: 'Budget par catégorie',
          subtitle: yearLabel.isEmpty
              ? 'Année scolaire en cours — export mobile Academia Helm'
              : 'Année scolaire : $yearLabel — export mobile Academia Helm',
          headers: <String>[
            'Catégorie', 'Budget alloué', 'Dépensé', 'Restant',
            '% utilisé', 'Statut',
          ],
          rows: data,
          amountCol: 1,
          total: false,
          widths: <double>[24, 16, 14, 14, 12, 14],
        ),
      ],
    );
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

/// Une feuille du classeur — données neutres (headers + rows de scalaires).
class FinanceSheet {
  const FinanceSheet({
    required this.name,
    required this.title,
    required this.headers,
    required this.rows,
    this.subtitle,
    this.amountCol = 99,
    this.total = false,
    this.widths,
  });

  final String name;
  final String title;
  final String? subtitle;
  final List<String> headers;
  final List<List<Object?>> rows;
  final int amountCol;
  final bool total;
  final List<double>? widths;
}

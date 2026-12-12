import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Audit » (AcademicAuditLog web).
// Historique des opérations sensibles du module : validations de notes,
// déverrouillages, publications de bulletins, promotions…
//   • GET /institutional-exams/audit/logs
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kDateTime = DateFormat('dd/MM/yyyy à HH:mm');
final DateFormat _kCsvDate = DateFormat('dd/MM/yyyy HH:mm:ss');
final DateFormat _kCsvStamp = DateFormat('yyyyMMdd-HHmm');

const Map<String, IconData> _actionIcons = <String, IconData>{
  'VALIDATE': Icons.verified,
  'VALIDATED': Icons.verified,
  'LOCK': Icons.lock,
  'UNLOCK': Icons.lock_open,
  'PUBLISH': Icons.publish,
  'GENERATE': Icons.description,
  'PROMOTION': Icons.trending_up,
  'CANCEL': Icons.cancel_outlined,
  'CREATE': Icons.add_circle_outline,
  'UPDATE': Icons.edit,
  'DELETE': Icons.delete_outline,
};

class ExamsAuditTab extends ConsumerStatefulWidget {
  const ExamsAuditTab({super.key});

  @override
  ConsumerState<ExamsAuditTab> createState() => _ExamsAuditTabState();
}

class _ExamsAuditTabState extends ConsumerState<ExamsAuditTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<AuditLog> _logs = const <AuditLog>[];

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<AuditLog> logs = await _repo!.auditLogs(year);
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _loading = false;
        if (logs.isEmpty) _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  // ⭐ Export CSV de l'audit (miroir handleExportCsv web —
  //    exams/audit/page.tsx :126 ; séparateur « ; », valeurs citées
  //    uniquement si elles contiennent « ; », « " » ou un retour ligne).
  Future<void> _exportCsv() async {
    final List<AuditLog> rows = _logs;
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Aucune donnée à exporter'),
      ));
      return;
    }
    await ExportService.runWithLoader(
        context, 'Génération du CSV…', 'Fichier enregistré dans Téléchargements.', () async {
      String esc(String v) {
        const String quote = '"';
        if (v.contains(';') || v.contains(quote) || v.contains('\n')) {
          return '$quote${v.replaceAll(quote, "$quote$quote")}$quote';
        }
        return v;
      }

      final StringBuffer buf = StringBuffer();
      buf.writeln(<String>[
        'Date', 'Action', 'Utilisateur', 'Entité', 'Détails',
      ].map(esc).join(';'));
      for (final AuditLog l in rows) {
        final DateTime? d = DateTime.tryParse(l.createdAt);
        buf.writeln(<String>[
          d != null ? _kCsvDate.format(d) : '',
          l.action ?? '',
          (l.userId ?? '').isEmpty ? 'Système' : l.userId!,
          l.resource ?? '',
          l.details ?? '',
        ].map(esc).join(';'));
      }
      return ExportService.shareTextFile(
        fileName: 'Audit_academique_${_kCsvStamp.format(DateTime.now())}.csv',
        content: '\uFEFF${buf.toString()}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(
            title: 'Historique des opérations',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${_logs.length} entrée(s)',
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _exportCsv,
                  icon: const Icon(Icons.download_outlined,
                      size: 14, color: HelmPalette.navySite),
                  label: const Text(
                    'Exporter CSV',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navySite,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: HelmPalette.borderLight),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              ],
            ),
          ),
          if (_logs.isEmpty)
            const EmptyState(
              message:
                  'Aucune opération auditée pour cette année — chaque validation, '
                  'déverrouillage et publication est journalisé ici.',
              icon: Icons.history,
            )
          else
            ..._logs.map(_LogTile.new),
        ],
      ),
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile(this.log);

  final AuditLog log;

  @override
  Widget build(BuildContext context) {
    final String action = (log.action ?? '').toUpperCase();
    final IconData icon = _actionIcons[action] ?? Icons.info_outline;
    final DateTime? d = DateTime.tryParse(log.createdAt);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  action.isEmpty ? 'Opération' : action,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${log.resource != null && log.resource!.isNotEmpty ? '${log.resource} · ' : ''}'
                  '${d != null ? _kDateTime.format(d) : ''}',
                  style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (log.details != null && log.details!.length < 160)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      log.details!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: HelmPalette.graphite500,
                        fontStyle: FontStyle.italic,
                      ),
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

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ LOT 226 — ENVOI GROUPÉ BULLETINS : DIALOG DE PROGRESSION (miroir web).
//
// Exigence promoteur (21/12) : pendant l'envoi groupé des bulletins
// (évaluation, trimestriels, annuels — maternelle/primaire/secondaire), un
// modal affiche une barre de progression avec pourcentage en temps réel ; à
// la fin, le bilan distingue :
//   • les bulletins RÉELLEMENT envoyés (chaîne Cloud acceptée),
//   • les numéros détectés NON WhatsApp (pré-check contacts Meta — même
//     détection que l'onglet « Numéros non WhatsApp » du web),
//   • les écartés sans numéro configuré,
//   • les échecs (avec motif).
//
// Contrat backend (LOT 226) :
//   POST /institutional-exams/bulletins/whatsapp-send-cloud-group
//     → { success, status:'STARTED', jobId, started, excludedNoPhone[] }
//       ou { success:false, status:'QUOTA_INSUFFICIENT', error, excludedNoPhone[] }
//   GET  …/whatsapp-send-cloud-group/progress/:jobId  (poll 1,5 s)
//     → { status:'running'|'done', total, processed, percent, sent, failed,
//         invalidCount, invalid[], failedDetails[], excludedNoPhone[],
//         currentStudent, message }
// ═══════════════════════════════════════════════════════════════════════════

/// Ouvre le dialog de progression d'un envoi groupé WhatsApp Cloud.
///
/// [start] exécute le POST (retourne le corps JSON ou null si erreur
/// transport) ; [poll] interroge progress/:jobId. Le dialog gère : démarrage,
/// quota insuffisant, progression (barre + %), bilan final. Fermer pendant
/// l'exécution N'INTERROMPT PAS l'envoi (il continue côté serveur, visible
/// dans l'Historique des envois).
Future<void> showWhatsAppGroupSendProgress(
  BuildContext context, {
  required Future<Map<String, dynamic>?> Function() start,
  required Future<Map<String, dynamic>?> Function(String jobId) poll,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogCtx) {
      return _WhatsAppGroupSendDialog(start: start, poll: poll);
    },
  );
}

class _WhatsAppGroupSendDialog extends StatefulWidget {
  const _WhatsAppGroupSendDialog({required this.start, required this.poll});

  final Future<Map<String, dynamic>?> Function() start;
  final Future<Map<String, dynamic>?> Function(String jobId) poll;

  @override
  State<_WhatsAppGroupSendDialog> createState() => _WhatsAppGroupSendDialogState();
}

class _WhatsAppGroupSendDialogState extends State<_WhatsAppGroupSendDialog> {
  // ── États d'affichage ──
  bool _starting = true;          // POST en vol
  String? _errorText;             // erreur bloquante (transport / refus)
  Map<String, dynamic>? _quota;   // status QUOTA_INSUFFICIENT
  Map<String, dynamic>? _snap;    // dernier snapshot de progression

  Timer? _timer;
  int _consecutivePollFails = 0;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _launch();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _launch() async {
    final Map<String, dynamic>? data = await widget.start();
    if (_disposed || !mounted) return;
    if (data == null) {
      setState(() {
        _starting = false;
        _errorText = 'Erreur réseau — l\'envoi groupé n\'a pas pu démarrer.';
      });
      return;
    }
    final String status = '${data['status'] ?? ''}';
    if (status == 'QUOTA_INSUFFICIENT') {
      setState(() {
        _starting = false;
        _quota = data;
      });
      return;
    }
    final String? jobId = data['jobId']?.toString();
    if (data['success'] == true && jobId != null && jobId.isNotEmpty) {
      // Snapshot initial : total connu, progression 0.
      setState(() {
        _starting = false;
        _snap = <String, dynamic>{
          'status': 'running',
          'total': data['started'] ?? 0,
          'processed': 0,
          'percent': 0,
          'sent': 0,
          'failed': 0,
          'invalidCount': 0,
          'invalid': <dynamic>[],
          'failedDetails': <dynamic>[],
          'excludedNoPhone': data['excludedNoPhone'] ?? <dynamic>[],
          'currentStudent': null,
        };
      });
      _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _tick(jobId));
      return;
    }
    setState(() {
      _starting = false;
      _errorText = '${data['error'] ?? 'Erreur inconnue'}';
    });
  }

  Future<void> _tick(String jobId) async {
    final Map<String, dynamic>? snap = await widget.poll(jobId);
    if (_disposed || !mounted) return;
    if (snap == null) {
      _consecutivePollFails += 1;
      if (_consecutivePollFails >= 5) {
        _timer?.cancel();
        setState(() {
          _errorText = 'Suivi de progression perdu — l\'envoi continue en '
              'arrière-plan ; chaque message reste visible dans '
              'Paramètres → WhatsApp → Historique des envois.';
        });
      }
      return;
    }
    _consecutivePollFails = 0;
    setState(() => _snap = snap);
    if ('${snap['status'] ?? ''}' == 'done') {
      _timer?.cancel();
    }
  }

  // ── Lectures sûres du snapshot ──
  int _num(Map<String, dynamic>? s, String key) {
    if (s == null) return 0;
    final dynamic v = s[key];
    return v is num ? v.toInt() : (int.tryParse('$v') ?? 0);
  }

  List<dynamic> _list(Map<String, dynamic>? s, String key) {
    final dynamic v = s?[key];
    return v is List ? v : <dynamic>[];
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_starting) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(height: 24),
          const CircularProgressIndicator(strokeWidth: 2.4),
          const SizedBox(height: 14),
          Text(
            'Démarrage de l\'envoi groupé…',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 24),
        ],
      );
    } else if (_errorText != null) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.error_outline, color: HelmPalette.crimson600, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Échec de l\'envoi groupé',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: HelmPalette.crimson600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(_errorText!, style: const TextStyle(fontSize: 12, color: HelmPalette.graphite700)),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fermer', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      );
    } else if (_quota != null) {
      final List<dynamic> excluded = _list(_quota, 'excludedNoPhone');
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.warning_amber_rounded, color: HelmPalette.amber, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Quota WhatsApp insuffisant',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('${_quota!['error'] ?? ''}', style: const TextStyle(fontSize: 12, color: HelmPalette.graphite700)),
          if (excluded.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text('Parents sans numéro WhatsApp (écartés) : ${excluded.length}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
          ],
          const SizedBox(height: 6),
          Text(
            'Utilisez les boutons individuels d\'envoi par lien WhatsApp (icône '
            'verte), ou rechargez vos crédits dans Paramètres → WhatsApp.',
            style: TextStyle(fontSize: 11, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fermer', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      );
    } else {
      final Map<String, dynamic> s = _snap ?? <String, dynamic>{};
      final bool done = '${s['status'] ?? ''}' == 'done';
      final int total = _num(s, 'total');
      final int processed = _num(s, 'processed');
      final int percent = _num(s, 'percent');
      final int sent = _num(s, 'sent');
      final int invalidCount = _num(s, 'invalidCount');
      final int failed = _num(s, 'failed');
      final List<dynamic> invalid = _list(s, 'invalid');
      final List<dynamic> failedDetails = _list(s, 'failedDetails');
      final List<dynamic> excluded = _list(s, 'excludedNoPhone');
      final String? currentStudent = s['currentStudent']?.toString();

      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                done ? Icons.check_circle : Icons.cloud_upload_outlined,
                color: done ? HelmPalette.emeraldDeep : const Color(0xFF0284C7),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  done ? 'Envoi groupé terminé' : 'Envoi groupé WhatsApp en cours…',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: done ? HelmPalette.emeraldDeep : const Color(0xFF0369A1),
                  ),
                ),
              ),
              Text(
                '$percent %',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: HelmPalette.graphite900),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: total > 0 ? (processed / total).clamp(0.0, 1.0) : (done ? 1.0 : 0.0),
              minHeight: 10,
              backgroundColor: const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(
                done ? HelmPalette.emeraldDeep : const Color(0xFF0EA5E9),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('Traités : $processed / $total',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
              if (!done && currentStudent != null && currentStudent.isNotEmpty)
                Flexible(
                  child: Text(
                    '→ $currentStudent',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // ── Bilan : bulletins réellement envoyés / non WhatsApp / écartés / échecs ──
          Row(
            children: <Widget>[
              _StatTile(count: sent, label: 'Bulletins réellement\nenvoyés', bg: const Color(0xFFECFDF5), fg: HelmPalette.emeraldDeep, flex: 2),
              const SizedBox(width: 6),
              _StatTile(count: invalidCount, label: 'Numéros non\nWhatsApp', bg: const Color(0xFFFEF2F2), fg: HelmPalette.crimson600),
              const SizedBox(width: 6),
              _StatTile(count: excluded.length, label: 'Écartés (sans\nnuméro)', bg: const Color(0xFFFFFBEB), fg: const Color(0xFFB45309)),
              const SizedBox(width: 6),
              _StatTile(count: failed, label: 'Échecs', bg: const Color(0xFFF8FAFC), fg: HelmPalette.graphite700),
            ],
          ),
          // ── Détails : numéros non WhatsApp ──
          if (invalid.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text('Numéros non WhatsApp (${invalid.length}) — écartés de l\'envoi :',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.crimson600)),
            const SizedBox(height: 4),
            ...invalid.take(8).map((dynamic iv) {
              final String phone = '${iv is Map ? iv['phone'] ?? '' : ''}';
              final String? parentName = iv is Map ? iv['parentName']?.toString() : null;
              final String? studentName = iv is Map ? iv['studentName']?.toString() : null;
              final String who = <String>[
                if (parentName != null && parentName.isNotEmpty) parentName,
                if (studentName != null && studentName.isNotEmpty) '(élève : $studentName)',
              ].join(' ');
              return Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• $phone${who.isNotEmpty ? ' — $who' : ''}',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite700),
                ),
              );
            }),
            if (invalid.length > 8)
              Text('… et ${invalid.length - 8} autres',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
            const SizedBox(height: 4),
            Text('Ces numéros sont consignés dans Paramètres → WhatsApp → Numéros non WhatsApp.',
                style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500)),
          ],
          // ── Détails : écartés sans numéro ──
          if (excluded.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text('Écartés — ${excluded.length} parent(s) sans numéro configuré (envoyables par lien WhatsApp) :',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFFB45309))),
            const SizedBox(height: 4),
            ...excluded.take(8).map((dynamic e) {
              final String studentName = e is Map ? '${e['studentName'] ?? ''}' : '$e';
              final String? parentName = e is Map ? e['parentName']?.toString() : null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• $studentName${parentName != null && parentName.isNotEmpty ? ' — $parentName' : ''}',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite700),
                ),
              );
            }),
            if (excluded.length > 8)
              Text('… et ${excluded.length - 8} autres',
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500)),
          ],
          // ── Détails : échecs ──
          if (failedDetails.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text('Échecs (${failedDetails.length}) :',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
            const SizedBox(height: 4),
            ...failedDetails.take(5).map((dynamic fd) {
              final String studentName = fd is Map ? '${fd['studentName'] ?? ''}' : '$fd';
              final String error = fd is Map ? '${fd['error'] ?? ''}' : '';
              return Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• $studentName — $error',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
                ),
              );
            }),
          ],
          const SizedBox(height: 10),
          Text(
            done
                ? 'Chaque message est tracé dans Paramètres → WhatsApp → Historique des envois (crédits, statut Meta). Les échecs sont renvoyables depuis Messages bloqués.'
                : 'Vous pouvez fermer — l\'envoi continue en arrière-plan ; chaque message reste visible dans Paramètres → WhatsApp → Historique des envois.',
            style: TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                done ? 'OK' : 'Fermer',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: done ? HelmPalette.emeraldDeep : HelmPalette.graphite700,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
          maxWidth: 420,
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: SingleChildScrollView(child: body),
      ),
    );
  }
}

/// Tuile de bilan (bulletins envoyés / non WhatsApp / écartés / échecs).
class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.count,
    required this.label,
    required this.bg,
    required this.fg,
    this.flex = 1,
  });

  final int count;
  final String label;
  final Color bg;
  final Color fg;
  final int flex;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('$count', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: fg)),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 8.5, height: 1.15, color: HelmPalette.graphite500),
            ),
          ],
        ),
      ),
    );
  }
}
